import Foundation

public struct PreviewCache: Sendable {
    public let sessionDirectory: URL

    public static var defaultRootDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-PreviewCache", isDirectory: true)
    }

    public init(rootDirectory: URL = defaultRootDirectory) {
        self.sessionDirectory = rootDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    public func ensureDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        return sessionDirectory
    }

    public func existingFileURL(for entryPath: String) -> URL? {
        let candidate = sessionDirectory.appendingPathComponent(entryPath).standardizedFileURL
        let rootPrefix = sessionDirectory.standardizedFileURL.path + "/"
        guard candidate.path.hasPrefix(rootPrefix),
              FileManager.default.fileExists(atPath: candidate.path)
        else {
            return nil
        }
        return candidate
    }

    public func markReadOnly(_ fileURL: URL) {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o444],
            ofItemAtPath: fileURL.path
        )
    }

    public func cleanup() {
        Self.removeDirectoryForcefully(sessionDirectory)
    }

    public static func purgeStaleCaches(in rootDirectory: URL = defaultRootDirectory) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: nil
        ) else {
            return
        }
        for child in children {
            removeDirectoryForcefully(child)
        }
    }

    private static func removeDirectoryForcefully(_ directory: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        if let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil) {
            for case let fileURL as URL in enumerator {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fileURL.path)
            }
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try? fm.removeItem(at: directory)
    }
}
