import Foundation

/// Delivers Archive Entries to an external drop destination (`NSFilePromiseProvider` target URL)
/// using an isolated temporary staging directory that is unconditionally purged on completion,
/// cancellation, or error.
public enum ArchiveDragPromiseDeliverer {
    public static let stagingPrefix = "CrateLoom-Drag-"

    public static func deliver(
        entry: ArchiveEntry,
        from session: ArchiveSession,
        to destinationURL: URL,
        stagingRoot: URL = FileManager.default.temporaryDirectory
    ) async throws {
        if entry.containsEncryptedDescendant {
            let isUnlocked = await session.hasVerifiedPassword
            if !isUnlocked {
                throw ArchiveEngineError.passwordRequired(session.archiveURL)
            }
        }

        try Task.checkCancellation()

        let fm = FileManager.default
        let stagingDir = stagingRoot
            .appendingPathComponent("\(stagingPrefix)\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: stagingDir)
        }

        let extracted = try await session.extractEntries([entry], to: stagingDir)
        try Task.checkCancellation()

        guard let stagedItemURL = extracted.first, fm.fileExists(atPath: stagedItemURL.path) else {
            throw ArchiveEngineError.entryNotFound(entry.path)
        }

        let parentDir = destinationURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: stagedItemURL, to: destinationURL)
    }

    /// Sweeps any orphaned `CrateLoom-Drag-*` staging folders left behind by an abrupt process termination.
    public static func purgeStaleStagingDirectories(in root: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }
        for child in children where child.lastPathComponent.hasPrefix(stagingPrefix) {
            try? fm.removeItem(at: child)
        }
    }
}
