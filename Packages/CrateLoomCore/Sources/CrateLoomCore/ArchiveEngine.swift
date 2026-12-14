import Foundation

public enum ArchiveFormat: String, Sendable, Equatable, CaseIterable {
    case zip
    case sevenZip = "7z"

    public static func detect(from url: URL) -> ArchiveFormat? {
        switch url.pathExtension.lowercased() {
        case "zip":
            return .zip
        case "7z":
            return .sevenZip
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
}

public struct ArchiveContents: Sendable, Equatable {
    public let url: URL
    public let format: ArchiveFormat
    public let rootEntries: [ArchiveEntry]

    public init(
        url: URL,
        format: ArchiveFormat,
        rootEntries: [ArchiveEntry]
    ) {
        self.url = url
        self.format = format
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

    public func openArchive(at url: URL) async throws -> ArchiveContents {
        guard let format = ArchiveFormat.detect(from: url) else {
            throw ArchiveEngineError.unsupportedFormat(url)
        }

        let result = try await SevenZipRunner.run(
            executableURL: sevenZipURL,
            arguments: ["l", "-slt", url.path]
        )

        guard result.exitCode == 0 else {
            let stderr = String(data: result.stderr, encoding: .utf8)
                ?? String(data: result.stdout, encoding: .utf8)
                ?? ""
            throw ArchiveEngineError.processFailed(exitCode: result.exitCode, stderr: stderr)
        }

        let output = String(decoding: result.stdout, as: UTF8.self)
        let flatEntries = SevenZipListingParser.parse(output)
        let rootEntries = EntryTreeBuilder.build(from: flatEntries)

        return ArchiveContents(
            url: url,
            format: format,
            rootEntries: rootEntries
        )
    }
}
