import Foundation

public actor ArchiveSession {
    public nonisolated let archiveURL: URL
    public nonisolated let engine: ArchiveEngine

    private var verifiedPassword: String?
    public private(set) var contents: ArchiveContents?

    public var hasVerifiedPassword: Bool {
        verifiedPassword != nil
    }

    public init(archiveURL: URL, engine: ArchiveEngine) {
        self.archiveURL = archiveURL
        self.engine = engine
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
            if loaded.hasEncryptedEntries {
                // Header-encrypted archives already verified the password during openArchive;
                // for content-only encrypted archives, verify before caching.
                try await engine.verifyPassword(password, for: archiveURL)
            }
            verifiedPassword = password
        }

        contents = loaded
        return loaded
    }

    public func verifyAndStorePassword(_ password: String) async throws {
        try await engine.verifyPassword(password, for: archiveURL)
        verifiedPassword = password
    }

    public func close() {
        verifiedPassword = nil
        contents = nil
    }
}
