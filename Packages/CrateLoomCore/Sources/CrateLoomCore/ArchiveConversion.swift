import Foundation

public struct ArchiveConversionRequest: Sendable, Equatable {
    public let sourceArchiveURL: URL
    public let destinationDirectory: URL
    public let targetFormat: CompressionFormat
    public let compressionLevel: CompressionLevel
    public let encryption: ArchiveEncryption?
    public let sourcePassword: String?
    public let moveSourceToTrash: Bool
    public let stagingRoot: URL

    public init(
        sourceArchiveURL: URL,
        destinationDirectory: URL,
        targetFormat: CompressionFormat,
        compressionLevel: CompressionLevel = .normal,
        encryption: ArchiveEncryption? = nil,
        sourcePassword: String? = nil,
        moveSourceToTrash: Bool = false,
        stagingRoot: URL = FileManager.default.temporaryDirectory
    ) {
        self.sourceArchiveURL = sourceArchiveURL
        self.destinationDirectory = destinationDirectory
        self.targetFormat = targetFormat
        self.compressionLevel = compressionLevel
        self.encryption = encryption
        self.sourcePassword = sourcePassword
        self.moveSourceToTrash = moveSourceToTrash
        self.stagingRoot = stagingRoot
    }
}

public struct ArchiveConversionResult: Sendable, Equatable {
    public let sourceArchiveURL: URL
    public let outputArchiveURL: URL
    public let trashedSource: Bool

    public init(
        sourceArchiveURL: URL,
        outputArchiveURL: URL,
        trashedSource: Bool
    ) {
        self.sourceArchiveURL = sourceArchiveURL
        self.outputArchiveURL = outputArchiveURL
        self.trashedSource = trashedSource
    }
}

public extension ArchiveEngine {
    static let conversionStagingPrefix = "CrateLoom-Convert-"

    /// All multi-entry container formats eligible as Archive Conversion targets.
    static var convertibleTargetFormats: [CompressionFormat] {
        [.zip, .sevenZip, .tarZst, .tarGz, .tarBz2, .tarXz, .tar]
    }

    func convertArchive(
        _ request: ArchiveConversionRequest,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> ArchiveConversionResult {
        guard ArchiveFormat.detect(from: request.sourceArchiveURL) != nil else {
            throw ArchiveEngineError.unsupportedFormat(request.sourceArchiveURL)
        }
        guard !request.targetFormat.isSingleFileStream else {
            throw ArchiveEngineError.unsupportedFormat(request.sourceArchiveURL)
        }

        try Task.checkCancellation()

        let fm = FileManager.default
        let stagingDir = request.stagingRoot
            .appendingPathComponent("\(Self.conversionStagingPrefix)\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: stagingDir)
        }

        // Phase 1 (0% -> 50%): Extract source Archive into isolated staging (with full Zip-Slip validation).
        let extractedItems = try await extractAll(
            from: request.sourceArchiveURL,
            to: stagingDir,
            strategy: .smart,
            password: request.sourcePassword,
            onProgress: { update in
                onProgress?(OperationProgress(
                    percentage: max(0, min(50, update.percentage / 2)),
                    currentEntry: update.currentEntry
                ))
            }
        )

        try Task.checkCancellation()

        let sourcesToRepack: [URL]
        if !extractedItems.isEmpty {
            sourcesToRepack = extractedItems
        } else {
            sourcesToRepack = (try? fm.contentsOfDirectory(
                at: stagingDir,
                includingPropertiesForKeys: nil,
                options: []
            )) ?? []
        }
        guard !sourcesToRepack.isEmpty else {
            throw ArchiveEngineError.emptySources
        }

        // Phase 2 (50% -> 100%): Repack into target format, compression level, and optional encryption.
        let baseName = ArchiveFormat.stripArchiveExtension(from: request.sourceArchiveURL.lastPathComponent)
        let effectiveEncryption = request.targetFormat.supportsEncryption ? request.encryption : nil
        let compressionRequest = CompressionRequest(
            sources: sourcesToRepack,
            destinationDirectory: request.destinationDirectory,
            archiveName: baseName,
            format: request.targetFormat,
            compressionLevel: request.compressionLevel,
            excludeMacOSMetadata: false,
            encryption: effectiveEncryption
        )

        let outputURL = try await compress(
            compressionRequest,
            onProgress: { update in
                onProgress?(OperationProgress(
                    percentage: max(50, min(100, 50 + (update.percentage / 2))),
                    currentEntry: update.currentEntry
                ))
            }
        )

        try Task.checkCancellation()

        var trashedSource = false
        if request.moveSourceToTrash,
           outputURL.standardizedFileURL.path != request.sourceArchiveURL.standardizedFileURL.path
        {
            try fm.trashItem(at: request.sourceArchiveURL, resultingItemURL: nil)
            trashedSource = true
        }

        onProgress?(OperationProgress(percentage: 100, currentEntry: outputURL.lastPathComponent))
        return ArchiveConversionResult(
            sourceArchiveURL: request.sourceArchiveURL,
            outputArchiveURL: outputURL,
            trashedSource: trashedSource
        )
    }

    static func purgeStaleConversionStagingDirectories(in root: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }
        for child in children where child.lastPathComponent.hasPrefix(conversionStagingPrefix) {
            try? fm.removeItem(at: child)
        }
    }
}
