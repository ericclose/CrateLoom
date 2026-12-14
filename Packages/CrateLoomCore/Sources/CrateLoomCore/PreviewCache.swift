import Foundation

public enum PreviewCache {
    public static var defaultRootDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-PreviewCache", isDirectory: true)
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
            try? fm.removeItem(at: child)
        }
    }
}
