import Foundation

struct SevenZipProcessResult: Sendable {
    let exitCode: Int32
    let stdout: Data
    let stderr: Data
}

enum SevenZipRunner {
    static func run(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL? = nil
    ) async throws -> SevenZipProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ArchiveEngineError.sevenZipNotFound(executableURL)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments
            if let currentDirectoryURL {
                process.currentDirectoryURL = currentDirectoryURL
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let stdoutBuffer = LockedDataBox()
            let stderrBuffer = LockedDataBox()

            let readGroup = DispatchGroup()

            readGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                stdoutBuffer.set(data)
                readGroup.leave()
            }

            readGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                stderrBuffer.set(data)
                readGroup.leave()
            }

            process.terminationHandler = { proc in
                readGroup.notify(queue: .global(qos: .userInitiated)) {
                    continuation.resume(returning: SevenZipProcessResult(
                        exitCode: proc.terminationStatus,
                        stdout: stdoutBuffer.get(),
                        stderr: stderrBuffer.get()
                    ))
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.closeFile()
                stderrPipe.fileHandleForReading.closeFile()
                continuation.resume(throwing: error)
            }
        }
    }
}

private final class LockedDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newData: Data) {
        lock.lock()
        data = newData
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
