import CryptoKit
import Foundation
import zlib

public struct ArchiveIntegrityTestResult: Sendable, Equatable, Identifiable {
    public var id: String { archiveURL.standardizedFileURL.path }
    public let archiveURL: URL
    public let passed: Bool
    public let verifiedEntryCount: Int
    public let errorDetails: String?

    public init(
        archiveURL: URL,
        passed: Bool,
        verifiedEntryCount: Int,
        errorDetails: String? = nil
    ) {
        self.archiveURL = archiveURL
        self.passed = passed
        self.verifiedEntryCount = verifiedEntryCount
        self.errorDetails = errorDetails
    }
}

public enum ChecksumAlgorithm: String, Sendable, Equatable, CaseIterable, Identifiable {
    case sha256
    case sha1
    case crc32
    case all

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sha256: return "SHA-256"
        case .sha1: return "SHA-1"
        case .crc32: return "CRC-32"
        case .all: return "All"
        }
    }

    public var expandedAlgorithms: [ChecksumAlgorithm] {
        switch self {
        case .all:
            return [.sha256, .sha1, .crc32]
        case .sha256, .sha1, .crc32:
            return [self]
        }
    }
}

public struct ChecksumDigest: Sendable, Equatable, Identifiable {
    public var id: String { algorithm.rawValue }
    public let algorithm: ChecksumAlgorithm
    public let value: String

    public init(algorithm: ChecksumAlgorithm, value: String) {
        self.algorithm = algorithm
        self.value = value
    }
}

public struct FileChecksumResult: Sendable, Equatable, Identifiable {
    public var id: String { fileURL.standardizedFileURL.path }
    public let fileURL: URL
    public let fileSize: UInt64
    public let digests: [ChecksumDigest]

    public init(fileURL: URL, fileSize: UInt64, digests: [ChecksumDigest]) {
        self.fileURL = fileURL
        self.fileSize = fileSize
        self.digests = digests
    }
}

private final class AtomicCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

public extension ArchiveEngine {
    func testArchive(
        at url: URL,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> ArchiveIntegrityTestResult {
        guard let format = ArchiveFormat.detect(from: url) else {
            throw ArchiveEngineError.unsupportedFormat(url)
        }

        let passwordArg = "-p\(password ?? "")"
        let progressTracker = SevenZipProgressTracker(onProgress: onProgress)
        let stdoutChunkHandler: (@Sendable (String) -> Void)?
        let stderrChunkHandler: (@Sendable (String) -> Void)?
        if onProgress != nil {
            stdoutChunkHandler = { chunk in
                progressTracker.consume(chunk, streamID: 0)
            }
            stderrChunkHandler = { chunk in
                progressTracker.consume(chunk, streamID: 1)
            }
        } else {
            stdoutChunkHandler = nil
            stderrChunkHandler = nil
        }
        let result: SevenZipProcessResult

        if format.isCompressedTar {
            var firstArgs = ["x", "-so", "-mmt=on"]
            if onProgress != nil {
                firstArgs.append("-bsp2")
            }
            firstArgs.append(contentsOf: [passwordArg, url.path])
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: firstArgs,
                secondArguments: ["t", "-mmt=on", "-bb1", "-si", "-ttar"],
                onOutputChunk: stdoutChunkHandler,
                onFirstStderrChunk: stderrChunkHandler
            )
        } else {
            result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: ["t", "-mmt=on", "-bsp1", "-bb1", passwordArg, url.path],
                onOutputChunk: stdoutChunkHandler
            )
        }

        try Task.checkCancellation()

        let stdout = String(decoding: result.stdout, as: UTF8.self)
        let stderr = String(decoding: result.stderr, as: UTF8.self)
        let verifiedCount = Self.parseTestedEntryCount(from: stdout)

        if result.exitCode == 0 {
            progressTracker.finish()
            return ArchiveIntegrityTestResult(
                archiveURL: url,
                passed: true,
                verifiedEntryCount: verifiedCount
            )
        }

        let classified = classifyFailure(
            result: result,
            archiveURL: url,
            passwordProvided: password != nil
        )
        switch classified {
        case .passwordRequired, .wrongPassword:
            throw classified
        default:
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                : stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return ArchiveIntegrityTestResult(
                archiveURL: url,
                passed: false,
                verifiedEntryCount: verifiedCount,
                errorDetails: detail.isEmpty ? "Archive Integrity Test failed (exit code \(result.exitCode))." : detail
            )
        }
    }

    static func computeChecksums(
        for urls: [URL],
        algorithm: ChecksumAlgorithm = .all,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> [FileChecksumResult] {
        let cancelFlag = AtomicCancellationFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let results = try Self.computeChecksumsSync(
                            for: urls,
                            algorithm: algorithm,
                            cancelFlag: cancelFlag,
                            onProgress: onProgress
                        )
                        continuation.resume(returning: results)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }

    private static func computeChecksumsSync(
        for urls: [URL],
        algorithm: ChecksumAlgorithm,
        cancelFlag: AtomicCancellationFlag,
        onProgress: (@Sendable (OperationProgress) -> Void)?
    ) throws -> [FileChecksumResult] {
        let fm = FileManager.default
        let targetFiles = collectRegularFiles(from: urls)
        guard !targetFiles.isEmpty else {
            throw ArchiveEngineError.emptySources
        }

        let algorithms = algorithm.expandedAlgorithms
        let totalBytes: UInt64 = targetFiles.reduce(0) { sum, fileURL in
            let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.uint64Value ?? 0
            return sum + size
        }

        var processedBytes: UInt64 = 0
        var lastReportedPercentage = -1
        var lastReportedEntry: String?
        var results: [FileChecksumResult] = []
        let chunkSize = 256 * 1024

        for fileURL in targetFiles {
            if cancelFlag.isCancelled { throw CancellationError() }
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }

            var sha256 = algorithms.contains(.sha256) ? SHA256() : nil
            var sha1 = algorithms.contains(.sha1) ? Insecure.SHA1() : nil
            var crc: uLong = algorithms.contains(.crc32) ? crc32(0, nil, 0) : 0
            var fileBytes: UInt64 = 0
            let entryName = fileURL.lastPathComponent

            while true {
                if cancelFlag.isCancelled { throw CancellationError() }
                let data = try handle.read(upToCount: chunkSize) ?? Data()
                if data.isEmpty { break }

                sha256?.update(data: data)
                sha1?.update(data: data)
                if algorithms.contains(.crc32) {
                    crc = data.withUnsafeBytes { rawBuffer in
                        guard let base = rawBuffer.bindMemory(to: Bytef.self).baseAddress else { return crc }
                        return crc32(crc, base, uInt(data.count))
                    }
                }

                fileBytes += UInt64(data.count)
                processedBytes += UInt64(data.count)
                if let onProgress {
                    let pct = totalBytes > 0 ? Int((Double(processedBytes) / Double(totalBytes)) * 100.0) : 100
                    if pct != lastReportedPercentage || entryName != lastReportedEntry {
                        lastReportedPercentage = pct
                        lastReportedEntry = entryName
                        onProgress(OperationProgress(percentage: pct, currentEntry: entryName))
                    }
                }
            }

            var digests: [ChecksumDigest] = []
            for alg in algorithms {
                switch alg {
                case .sha256:
                    if let digest = sha256?.finalize() {
                        let hex = digest.map { String(format: "%02x", $0) }.joined()
                        digests.append(ChecksumDigest(algorithm: .sha256, value: hex))
                    }
                case .sha1:
                    if let digest = sha1?.finalize() {
                        let hex = digest.map { String(format: "%02x", $0) }.joined()
                        digests.append(ChecksumDigest(algorithm: .sha1, value: hex))
                    }
                case .crc32:
                    let hex = String(format: "%08x", UInt32(truncatingIfNeeded: crc))
                    digests.append(ChecksumDigest(algorithm: .crc32, value: hex))
                case .all:
                    break
                }
            }

            results.append(FileChecksumResult(fileURL: fileURL, fileSize: fileBytes, digests: digests))
        }

        onProgress?(OperationProgress(percentage: 100, currentEntry: nil))
        return results
    }

    private static func collectRegularFiles(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var targetFiles: [URL] = []
        var seenPaths = Set<String>()

        func appendIfUnique(_ candidate: URL) {
            let key = candidate.standardizedFileURL.path
            if seenPaths.insert(key).inserted {
                targetFiles.append(candidate)
            }
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    var nested: [URL] = []
                    for case let child as URL in enumerator {
                        let values = try? child.resourceValues(forKeys: [.isRegularFileKey])
                        if values?.isRegularFile == true {
                            nested.append(child)
                        }
                    }
                    nested.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                    for child in nested {
                        appendIfUnique(child)
                    }
                }
            } else {
                appendIfUnique(url)
            }
        }

        return targetFiles
    }

    private static func parseTestedEntryCount(from stdout: String) -> Int {
        var testedLines = 0
        var filesCount: Int?
        var foldersCount: Int?
        var reportedSize: UInt64 = 0

        let normalized = stdout.replacingOccurrences(of: "\r", with: "\n")
        for rawLine in normalized.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("T ") {
                testedLines += 1
            } else if line.hasPrefix("Files:") {
                let value = line.dropFirst("Files:".count).trimmingCharacters(in: .whitespaces)
                filesCount = Int(value)
            } else if line.hasPrefix("Folders:") {
                let value = line.dropFirst("Folders:".count).trimmingCharacters(in: .whitespaces)
                foldersCount = Int(value)
            } else if line.hasPrefix("Size:") {
                let value = line.dropFirst("Size:".count).trimmingCharacters(in: .whitespaces)
                reportedSize = UInt64(value) ?? 0
            }
        }

        if let files = filesCount {
            return files + (foldersCount ?? 0)
        }
        if testedLines > 0 {
            return testedLines
        }
        return reportedSize > 0 ? 1 : 0
    }
}
