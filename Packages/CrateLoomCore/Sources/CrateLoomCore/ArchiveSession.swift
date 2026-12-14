import Foundation

public actor ArchiveSession {
    public nonisolated let archiveURL: URL
    public nonisolated let engine: ArchiveEngine

    private let previewCacheRoot: URL
    private var previewCache: PreviewCache?
    private var verifiedPassword: String?
    private var lastHasEncryptedEntries = false

    public var hasVerifiedPassword: Bool {
        verifiedPassword != nil
    }

    public init(
        archiveURL: URL,
        engine: ArchiveEngine,
        previewCacheRoot: URL = PreviewCache.defaultRootDirectory
    ) {
        self.archiveURL = archiveURL
        self.engine = engine
        self.previewCacheRoot = previewCacheRoot
    }

    public func currentPassword() -> String? {
        verifiedPassword
    }

    @discardableResult
    public func open(
        password: String? = nil,
        filenameEncoding: FilenameEncoding = .automatic
    ) async throws -> ArchiveContents {
        let effectivePassword = password ?? verifiedPassword
        let loaded = try await engine.openArchive(
            at: archiveURL,
            filenameEncoding: filenameEncoding,
            password: effectivePassword
        )

        if let password, !password.isEmpty {
            verifiedPassword = password
        }
        lastHasEncryptedEntries = loaded.hasEncryptedEntries

        return loaded
    }

    public func verifyAndStorePassword(_ password: String) async throws {
        try await engine.verifyPassword(password, for: archiveURL)
        verifiedPassword = password
    }

    public func extractForPreview(entry: ArchiveEntry) async throws -> URL {
        guard !entry.isDirectory else {
            throw ArchiveEngineError.cannotPreviewDirectory(entry.path)
        }
        if entry.isEncrypted && verifiedPassword == nil {
            throw ArchiveEngineError.passwordRequired(archiveURL)
        }

        let cache = activePreviewCache()
        if let cached = cache.existingFileURL(for: entry.path) {
            return cached
        }

        let cacheDir = try cache.ensureDirectory()
        let extractedURL = try await engine.extractSingleEntry(
            entry.path,
            from: archiveURL,
            to: cacheDir,
            password: verifiedPassword
        )
        cache.markReadOnly(extractedURL)
        return extractedURL
    }

    public func extractAll(
        to destinationDirectory: URL,
        onProgress: (@Sendable (CompressionProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        if lastHasEncryptedEntries && verifiedPassword == nil {
            throw ArchiveEngineError.passwordRequired(archiveURL)
        }
        return try await engine.extractAll(
            from: archiveURL,
            to: destinationDirectory,
            password: verifiedPassword,
            onProgress: onProgress,
            onConflict: onConflict
        )
    }

    public func extractEntries(
        _ entries: [ArchiveEntry],
        to destinationDirectory: URL,
        onProgress: (@Sendable (CompressionProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        if entries.contains(where: \.containsEncryptedDescendant) && verifiedPassword == nil {
            throw ArchiveEngineError.passwordRequired(archiveURL)
        }
        return try await engine.extractEntries(
            entries.map(\.path),
            from: archiveURL,
            to: destinationDirectory,
            password: verifiedPassword,
            onProgress: onProgress,
            onConflict: onConflict
        )
    }

    public func addSources(
        _ sources: [URL],
        into targetDirectoryPath: String = "",
        filenameEncoding: FilenameEncoding = .automatic,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> ArchiveContents {
        try requireUnlockedIfEncrypted()
        try await engine.addSources(
            sources,
            into: targetDirectoryPath,
            in: archiveURL,
            password: verifiedPassword,
            onProgress: onProgress,
            onConflict: onConflict
        )
        return try await open(filenameEncoding: filenameEncoding)
    }

    public func deleteEntries(
        _ entryPaths: [String],
        filenameEncoding: FilenameEncoding = .automatic,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> ArchiveContents {
        try requireUnlockedIfEncrypted()
        try await engine.deleteEntries(
            entryPaths,
            from: archiveURL,
            password: verifiedPassword,
            onProgress: onProgress
        )
        return try await open(filenameEncoding: filenameEncoding)
    }

    public func renameEntry(
        at oldPath: String,
        to newName: String,
        filenameEncoding: FilenameEncoding = .automatic
    ) async throws -> ArchiveContents {
        try requireUnlockedIfEncrypted()
        try await engine.renameEntry(
            at: oldPath,
            to: newName,
            in: archiveURL,
            password: verifiedPassword
        )
        return try await open(filenameEncoding: filenameEncoding)
    }

    public func createFolder(
        named folderName: String,
        in targetDirectoryPath: String = "",
        filenameEncoding: FilenameEncoding = .automatic
    ) async throws -> ArchiveContents {
        try requireUnlockedIfEncrypted()
        try await engine.createFolder(
            named: folderName,
            in: targetDirectoryPath,
            of: archiveURL,
            password: verifiedPassword
        )
        return try await open(filenameEncoding: filenameEncoding)
    }

    private func requireUnlockedIfEncrypted() throws {
        if lastHasEncryptedEntries && verifiedPassword == nil {
            throw ArchiveEngineError.passwordRequired(archiveURL)
        }
    }

    public func close() {
        verifiedPassword = nil
        lastHasEncryptedEntries = false
        previewCache?.cleanup()
        previewCache = nil
    }

    private func activePreviewCache() -> PreviewCache {
        if let existing = previewCache {
            return existing
        }
        let created = PreviewCache(rootDirectory: previewCacheRoot)
        previewCache = created
        return created
    }
}
