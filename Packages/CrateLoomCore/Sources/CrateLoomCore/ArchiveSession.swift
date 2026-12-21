import Foundation

public actor ArchiveSession {
    public nonisolated let archiveURL: URL
    public nonisolated let engine: ArchiveEngine
    public nonisolated let isReadOnlySession: Bool

    private let previewCacheRoot: URL
    private let editWorkspaceRoot: URL
    private var previewCache: PreviewCache?
    private var editWorkspace: EditWorkspace?
    private var verifiedPassword: String?
    private var lastHasEncryptedEntries = false

    public var hasVerifiedPassword: Bool {
        verifiedPassword != nil
    }

    public init(
        archiveURL: URL,
        engine: ArchiveEngine,
        isReadOnlySession: Bool = false,
        previewCacheRoot: URL = PreviewCache.defaultRootDirectory,
        editWorkspaceRoot: URL = EditWorkspace.defaultRootDirectory
    ) {
        self.archiveURL = archiveURL
        self.engine = engine
        self.isReadOnlySession = isReadOnlySession
        self.previewCacheRoot = previewCacheRoot
        self.editWorkspaceRoot = editWorkspaceRoot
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

        if isReadOnlySession {
            return ArchiveContents(
                url: loaded.url,
                format: loaded.format,
                filenameEncoding: loaded.filenameEncoding,
                rootEntries: loaded.rootEntries,
                isReadOnlyOverride: true
            )
        }
        return loaded
    }

    public func verifyAndStorePassword(_ password: String) async throws {
        try await engine.verifyPassword(password, for: archiveURL)
        verifiedPassword = password
    }

    public func cachedPreviewURL(for entry: ArchiveEntry) -> URL? {
        guard !entry.isDirectory else { return nil }
        return previewCache?.existingFileURL(for: entry.path)
    }

    public func extractForPreview(
        entry: ArchiveEntry,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> URL {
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
        do {
            let extractedURL = try await engine.extractSingleEntry(
                entry.path,
                from: archiveURL,
                to: cacheDir,
                password: verifiedPassword,
                onProgress: onProgress
            )
            cache.markReadOnly(extractedURL)
            return extractedURL
        } catch {
            cache.removePartialFile(for: entry.path)
            throw error
        }
    }

    /// Extracts a Nested Archive Entry into a dedicated ephemeral `PreviewCache` so it can be opened read-only
    /// and cleaned up immediately when popped from the Nested Archive session stack.
    public func extractNestedArchive(
        entry: ArchiveEntry,
        previewCacheRoot customRoot: URL? = nil
    ) async throws -> (extractedURL: URL, ephemeralCache: PreviewCache) {
        guard !entry.isDirectory else {
            throw ArchiveEngineError.cannotPreviewDirectory(entry.path)
        }
        if entry.isEncrypted && verifiedPassword == nil {
            throw ArchiveEngineError.passwordRequired(archiveURL)
        }

        let cache = PreviewCache(rootDirectory: customRoot ?? previewCacheRoot)
        do {
            let cacheDir = try cache.ensureDirectory()
            let extractedURL = try await engine.extractSingleEntry(
                entry.path,
                from: archiveURL,
                to: cacheDir,
                password: verifiedPassword
            )
            cache.markReadOnly(extractedURL)
            return (extractedURL, cache)
        } catch {
            cache.cleanup()
            throw error
        }
    }

    public func testIntegrity(
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> ArchiveIntegrityTestResult {
        try requireUnlockedIfEncrypted()
        return try await engine.testArchive(
            at: archiveURL,
            password: verifiedPassword,
            onProgress: onProgress
        )
    }

    public func extractAll(
        to destinationDirectory: URL,
        strategy: ExtractionStrategy = .smart,
        onProgress: (@Sendable (CompressionProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        if lastHasEncryptedEntries && verifiedPassword == nil {
            throw ArchiveEngineError.passwordRequired(archiveURL)
        }
        return try await engine.extractAll(
            from: archiveURL,
            to: destinationDirectory,
            strategy: strategy,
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
        guard !isReadOnlySession else {
            throw ArchiveEngineError.readOnlyArchive(archiveURL)
        }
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
        guard !isReadOnlySession else {
            throw ArchiveEngineError.readOnlyArchive(archiveURL)
        }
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
        guard !isReadOnlySession else {
            throw ArchiveEngineError.readOnlyArchive(archiveURL)
        }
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
        guard !isReadOnlySession else {
            throw ArchiveEngineError.readOnlyArchive(archiveURL)
        }
        try requireUnlockedIfEncrypted()
        try await engine.createFolder(
            named: folderName,
            in: targetDirectoryPath,
            of: archiveURL,
            password: verifiedPassword
        )
        return try await open(filenameEncoding: filenameEncoding)
    }

    public func openForEditing(
        entry: ArchiveEntry,
        onModified: (@Sendable (TrackedEdit) -> Void)? = nil
    ) async throws -> TrackedEdit {
        guard !isReadOnlySession,
              let format = ArchiveFormat.detect(from: archiveURL),
              format.isEditable
        else {
            throw ArchiveEngineError.readOnlyArchive(archiveURL)
        }
        guard !entry.isDirectory else {
            throw ArchiveEngineError.cannotEditDirectory(entry.path)
        }
        try requireUnlockedIfEncrypted()

        let workspace = activeEditWorkspace()
        let workspaceDir = try workspace.ensureDirectory()
        let extractedURL = try await engine.extractSingleEntry(
            entry.path,
            from: archiveURL,
            to: workspaceDir,
            password: verifiedPassword
        )
        workspace.track(entryPath: entry.path, localURL: extractedURL, onModified: onModified)
        return TrackedEdit(entryPath: entry.path, localURL: extractedURL)
    }

    public func writeBackEdit(
        for entryPath: String,
        filenameEncoding: FilenameEncoding = .automatic,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> ArchiveContents {
        guard !isReadOnlySession else {
            throw ArchiveEngineError.readOnlyArchive(archiveURL)
        }
        try requireUnlockedIfEncrypted()
        guard let workspace = editWorkspace,
              let tracked = workspace.trackedEdit(for: entryPath)
        else {
            throw ArchiveEngineError.entryNotFound(entryPath)
        }

        let digestBeforeWrite = workspace.snapshotDigest(for: entryPath)
        try await engine.updateEntry(
            at: tracked.entryPath,
            from: tracked.localURL,
            in: archiveURL,
            password: verifiedPassword,
            onProgress: onProgress
        )
        workspace.markSynced(entryPath: entryPath, expectedDigest: digestBeforeWrite)
        return try await open(filenameEncoding: filenameEncoding)
    }

    public func hasUnappliedEdit(for entryPath: String) -> Bool {
        editWorkspace?.hasUnappliedChanges(for: entryPath) ?? false
    }

    func editWorkspaceSnapshotDigest(for entryPath: String) -> Data? {
        editWorkspace?.snapshotDigest(for: entryPath)
    }

    func markEditSynced(for entryPath: String, expectedDigest: Data?) {
        editWorkspace?.markSynced(entryPath: entryPath, expectedDigest: expectedDigest)
    }

    public func ignoreEdit(for entryPath: String) {
        editWorkspace?.markSynced(entryPath: entryPath)
    }

    public func hasUnappliedEdits() -> Bool {
        editWorkspace?.hasUnappliedChanges() ?? false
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
        editWorkspace?.cleanup()
        editWorkspace = nil
    }

    private func activePreviewCache() -> PreviewCache {
        if let existing = previewCache {
            return existing
        }
        let created = PreviewCache(rootDirectory: previewCacheRoot)
        previewCache = created
        return created
    }

    private func activeEditWorkspace() -> EditWorkspace {
        if let existing = editWorkspace {
            return existing
        }
        let created = EditWorkspace(rootDirectory: editWorkspaceRoot)
        editWorkspace = created
        return created
    }
}
