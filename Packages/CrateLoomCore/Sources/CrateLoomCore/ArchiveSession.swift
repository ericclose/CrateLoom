import Foundation

public actor ArchiveSession {
    public nonisolated let archiveURL: URL
    public nonisolated let engine: ArchiveEngine

    private let previewCacheRoot: URL
    private var previewCacheDirectory: URL?
    private var verifiedPassword: String?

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

        let cacheDir = try ensurePreviewCacheDirectory()
        let extractedURL = try await engine.extractSingleEntry(
            entry.path,
            from: archiveURL,
            to: cacheDir,
            password: verifiedPassword
        )

        // Mark extracted preview copy read-only so external viewers cannot mutate it
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o444],
            ofItemAtPath: extractedURL.path
        )
        return extractedURL
    }

    public func close() {
        verifiedPassword = nil
        if let cacheDir = previewCacheDirectory {
            previewCacheDirectory = nil
            // Restore write permission on files inside the cache dir before removal
            makeWritableRecursively(at: cacheDir)
            try? FileManager.default.removeItem(at: cacheDir)
        }
    }

    private func ensurePreviewCacheDirectory() throws -> URL {
        if let existing = previewCacheDirectory {
            return existing
        }
        let sessionDir = previewCacheRoot
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        previewCacheDirectory = sessionDir
        return sessionDir
    }

    private func makeWritableRecursively(at directory: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil) else { return }
        for case let fileURL as URL in enumerator {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fileURL.path)
        }
    }
}
