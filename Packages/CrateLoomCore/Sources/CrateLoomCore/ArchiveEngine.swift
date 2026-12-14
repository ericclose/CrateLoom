import Foundation

public enum ArchiveFormat: String, Sendable, Equatable, CaseIterable {
    case zip
    case sevenZip = "7z"
    case tar
    case tarGz = "tar.gz"
    case tarBz2 = "tar.bz2"
    case tarXz = "tar.xz"
    case tarZst = "tar.zst"
    case rar

    public var isEditable: Bool {
        switch self {
        case .zip, .sevenZip:
            return true
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst, .rar:
            return false
        }
    }

    var isCompressedTar: Bool {
        switch self {
        case .tarGz, .tarBz2, .tarXz, .tarZst:
            return true
        case .zip, .sevenZip, .tar, .rar:
            return false
        }
    }

    public static var supportedFileExtensions: [String] {
        ["zip", "7z", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "zst", "tzst", "rar"]
    }

    public static func detect(from url: URL) -> ArchiveFormat? {
        let lowerName = url.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") {
            return .tarGz
        }
        if lowerName.hasSuffix(".tar.bz2") || lowerName.hasSuffix(".tbz2") {
            return .tarBz2
        }
        if lowerName.hasSuffix(".tar.xz") || lowerName.hasSuffix(".txz") {
            return .tarXz
        }
        if lowerName.hasSuffix(".tar.zst") || lowerName.hasSuffix(".tzst") {
            return .tarZst
        }
        switch url.pathExtension.lowercased() {
        case "zip":
            return .zip
        case "7z":
            return .sevenZip
        case "tar":
            return .tar
        case "rar":
            return .rar
        default:
            return nil
        }
    }
}

public struct ArchiveEntry: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let uncompressedSize: UInt64
    public let compressedSize: UInt64?
    public let modifiedDate: Date?
    public let children: [ArchiveEntry]?

    public init(
        path: String,
        name: String,
        isDirectory: Bool,
        uncompressedSize: UInt64,
        compressedSize: UInt64?,
        modifiedDate: Date?,
        children: [ArchiveEntry]? = nil
    ) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.uncompressedSize = uncompressedSize
        self.compressedSize = compressedSize
        self.modifiedDate = modifiedDate
        self.children = children
    }

    func replacingPath(_ newPath: String) -> ArchiveEntry {
        ArchiveEntry(
            path: newPath,
            name: (newPath as NSString).lastPathComponent,
            isDirectory: isDirectory,
            uncompressedSize: uncompressedSize,
            compressedSize: compressedSize,
            modifiedDate: modifiedDate,
            children: children
        )
    }
}

public struct ArchiveContents: Sendable, Equatable {
    public let url: URL
    public let format: ArchiveFormat
    public let filenameEncoding: FilenameEncoding
    public let rootEntries: [ArchiveEntry]

    public var isEditable: Bool { format.isEditable }

    public init(
        url: URL,
        format: ArchiveFormat,
        filenameEncoding: FilenameEncoding = .automatic,
        rootEntries: [ArchiveEntry]
    ) {
        self.url = url
        self.format = format
        self.filenameEncoding = filenameEncoding
        self.rootEntries = rootEntries
    }
}

public enum ArchiveEngineError: Error, Equatable, LocalizedError {
    case sevenZipNotFound(URL)
    case unsupportedFormat(URL)
    case processFailed(exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .sevenZipNotFound(let url):
            return "7zz helper not found at \(url.path)"
        case .unsupportedFormat(let url):
            return "Unsupported archive format: \(url.lastPathComponent)"
        case .processFailed(let exitCode, let stderr):
            return "7zz exited with code \(exitCode): \(stderr)"
        }
    }
}

public struct ArchiveEngine: Sendable {
    public let sevenZipURL: URL

    public init(sevenZipURL: URL) {
        self.sevenZipURL = sevenZipURL
    }

    public static func resolveSevenZipURL(bundleURL: URL = Bundle.main.bundleURL) throws -> URL {
        let bundled = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("7zz", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        throw ArchiveEngineError.sevenZipNotFound(bundled)
    }

    public func openArchive(
        at url: URL,
        filenameEncoding: FilenameEncoding = .automatic
    ) async throws -> ArchiveContents {
        guard let format = ArchiveFormat.detect(from: url) else {
            throw ArchiveEngineError.unsupportedFormat(url)
        }

        let result: SevenZipProcessResult
        if format.isCompressedTar {
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: ["x", "-so", url.path],
                secondArguments: ["l", "-slt", "-si", "-ttar"]
            )
        } else {
            result = try await SevenZipRunner.run(
                executableURL: sevenZipURL,
                arguments: ["l", "-slt", url.path]
            )
        }

        guard result.exitCode == 0 else {
            let stderr = String(data: result.stderr, encoding: .utf8)
                ?? String(data: result.stdout, encoding: .utf8)
                ?? ""
            throw ArchiveEngineError.processFailed(exitCode: result.exitCode, stderr: stderr)
        }

        let output = String(decoding: result.stdout, as: UTF8.self)
        var flatEntries = SevenZipListingParser.parse(output)
        if format == .zip {
            flatEntries = ZipFilenameDecoder.apply(encoding: filenameEncoding, to: flatEntries, zipURL: url)
        }
        let rootEntries = EntryTreeBuilder.build(from: flatEntries)

        return ArchiveContents(
            url: url,
            format: format,
            filenameEncoding: filenameEncoding,
            rootEntries: rootEntries
        )
    }
}
