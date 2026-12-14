import Foundation

public actor ArchiveSession {
    public nonisolated let archiveURL: URL
    public nonisolated let engine: ArchiveEngine

    private var verifiedPassword: String?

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
            verifiedPassword = password
        }

        return loaded
    }

    public func verifyAndStorePassword(_ password: String) async throws {
        try await engine.verifyPassword(password, for: archiveURL)
        verifiedPassword = password
    }

    public func close() {
        verifiedPassword = nil
    }
}
