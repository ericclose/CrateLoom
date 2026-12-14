import Foundation

public enum EditableArchiveFormat: String, Sendable, Equatable, CaseIterable, Identifiable {
    case zip
    case sevenZip = "7z"

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }
    public var sevenZipTypeFlag: String { rawValue }
    public var supportsHeaderEncryption: Bool { self == .sevenZip }

    public var displayName: String {
        switch self {
        case .zip:
            return "ZIP (.zip)"
        case .sevenZip:
            return "7-Zip (.7z)"
        }
    }
}

public enum CompressionLevel: String, Sendable, Equatable, CaseIterable, Identifiable {
    case store
    case fast
    case normal
    case maximum

    public var id: String { rawValue }

    public var sevenZipFlag: String {
        switch self {
        case .store:
            return "-mx=0"
        case .fast:
            return "-mx=1"
        case .normal:
            return "-mx=5"
        case .maximum:
            return "-mx=7"
        }
    }

    public var displayName: String {
        switch self {
        case .store:
            return "Store"
        case .fast:
            return "Fast"
        case .normal:
            return "Normal"
        case .maximum:
            return "Maximum"
        }
    }
}

public struct OperationProgress: Sendable, Equatable {
    public let percentage: Int
    public let currentEntry: String?

    public init(percentage: Int, currentEntry: String? = nil) {
        self.percentage = max(0, min(100, percentage))
        self.currentEntry = currentEntry
    }
}

public typealias CompressionProgress = OperationProgress

public struct ArchiveEncryption: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var password: String
    /// Applies to `.7z` archives (encrypts entry filenames as well as contents). Default is `true`.
    public var encryptHeaders: Bool

    public init(password: String, encryptHeaders: Bool = true) {
        self.password = password
        self.encryptHeaders = encryptHeaders
    }

    public var description: String {
        "ArchiveEncryption(password: <redacted>, encryptHeaders: \(encryptHeaders))"
    }

    public var debugDescription: String { description }
}

public struct CompressionRequest: Sendable, Equatable {
    public let sources: [URL]
    public var destinationDirectory: URL
    public var archiveName: String
    public var format: EditableArchiveFormat
    public var compressionLevel: CompressionLevel
    public var excludeMacOSMetadata: Bool
    public var encryption: ArchiveEncryption?

    public var outputURL: URL {
        Self.archiveURL(name: archiveName, format: format, in: destinationDirectory)
    }

    public static func archiveURL(
        name: String,
        format: EditableArchiveFormat,
        in directory: URL
    ) -> URL {
        directory.appendingPathComponent("\(name).\(format.fileExtension)")
    }

    public init(
        sources: [URL],
        destinationDirectory: URL,
        archiveName: String,
        format: EditableArchiveFormat = .zip,
        compressionLevel: CompressionLevel = .normal,
        excludeMacOSMetadata: Bool = true,
        encryption: ArchiveEncryption? = nil
    ) {
        self.sources = sources
        self.destinationDirectory = destinationDirectory
        self.archiveName = archiveName
        self.format = format
        self.compressionLevel = compressionLevel
        self.excludeMacOSMetadata = excludeMacOSMetadata
        self.encryption = encryption
    }

    public static func makeDefault(
        for sources: [URL],
        format: EditableArchiveFormat = .zip,
        compressionLevel: CompressionLevel = .normal,
        excludeMacOSMetadata: Bool = true
    ) throws -> CompressionRequest {
        guard let first = sources.first else {
            throw ArchiveEngineError.emptySources
        }

        let destination = defaultDestinationDirectory(for: sources, fallback: first.deletingLastPathComponent())
        let baseName = defaultBaseName(for: sources, destinationDirectory: destination)
        let uniqueName = uniqueArchiveName(base: baseName, format: format, in: destination)

        return CompressionRequest(
            sources: sources,
            destinationDirectory: destination,
            archiveName: uniqueName,
            format: format,
            compressionLevel: compressionLevel,
            excludeMacOSMetadata: excludeMacOSMetadata
        )
    }

    public static func suggestedArchiveFilename(
        for sources: [URL],
        format: EditableArchiveFormat
    ) -> String {
        guard let first = sources.first else {
            return "Archive.\(format.fileExtension)"
        }
        let destination = defaultDestinationDirectory(for: sources, fallback: first.deletingLastPathComponent())
        let baseName = defaultBaseName(for: sources, destinationDirectory: destination)
        let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = trimmed.isEmpty ? "Archive" : trimmed
        return "\(sanitized).\(format.fileExtension)"
    }

    public static func uniqueArchiveName(
        base: String,
        format: EditableArchiveFormat,
        in directory: URL
    ) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = trimmed.isEmpty ? "Archive" : trimmed
        let fm = FileManager.default

        let initialURL = archiveURL(name: sanitized, format: format, in: directory)
        if !fm.fileExists(atPath: initialURL.path) {
            return sanitized
        }

        var counter = 2
        while true {
            let candidate = "\(sanitized) (\(counter))"
            let candidateURL = archiveURL(name: candidate, format: format, in: directory)
            if !fm.fileExists(atPath: candidateURL.path) {
                return candidate
            }
            counter += 1
        }
    }

    private static func defaultDestinationDirectory(for sources: [URL], fallback: URL) -> URL {
        let parents = Set(sources.map { $0.standardizedFileURL.deletingLastPathComponent() })
        if parents.count == 1, let shared = parents.first {
            return shared
        }
        return fallback.standardizedFileURL
    }

    private static func defaultBaseName(for sources: [URL], destinationDirectory: URL) -> String {
        if sources.count == 1, let only = sources.first {
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: only.path, isDirectory: &isDir)
            if (exists && isDir.boolValue) || only.hasDirectoryPath {
                return only.lastPathComponent
            }
            let stem = only.deletingPathExtension().lastPathComponent
            return stem.isEmpty ? only.lastPathComponent : stem
        }

        let parentName = destinationDirectory.lastPathComponent
        if parentName.isEmpty || parentName == "/" {
            return "Archive"
        }
        return parentName
    }
}
