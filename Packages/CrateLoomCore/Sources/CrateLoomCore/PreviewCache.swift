import Foundation
import UniformTypeIdentifiers

/// Result of evaluating whether an Archive Entry should be extracted for Quick Look preview.
public enum PreviewEligibilityDecision: Sendable, Equatable {
    case allowed
    case requiresLargeFileConfirmation(uncompressedSize: UInt64)
    case unsupportedBinaryOrImage(fileExtension: String)
}

/// Pure classifier that gates Archive Entry Quick Look extraction before any bytes are written
/// to `PreviewCache`, preventing multi-GB disk writes for non-previewable binary/disk-image formats
/// and prompting confirmation for oversized previewable files (default > 4 GiB).
public enum PreviewEligibility {
    public static let defaultLargeFileThresholdBytes: UInt64 = 4 * 1024 * 1024 * 1024 // 4 GiB
    public static let defaultInspectorThumbnailMaxBytes: UInt64 = 10 * 1024 * 1024 // 10 MiB

    private static let nonPreviewableExtensions: Set<String> = [
        "img", "iso", "dmg", "vmdk", "qcow2", "vhd", "vhdx", "sparseimage", "sparsebundle",
        "bin", "exe", "dll", "dylib", "so", "o", "a", "lib", "elf", "sys", "ko", "drv",
        "apk", "ipa", "pkg", "mpkg", "deb", "rpm", "msi", "cab", "wim", "appimage",
        "class", "pyc", "pyo", "wasm", "rom", "fw", "dat", "raw", "db", "sqlite", "sqlite3",
    ]

    private static let explicitlyPreviewableExtensions: Set<String> = [
        "txt", "md", "markdown", "rst", "csv", "tsv", "log", "json", "jsonc", "yaml", "yml",
        "toml", "ini", "cfg", "conf", "env", "properties", "xml", "plist", "html", "htm", "css",
        "js", "mjs", "cjs", "ts", "tsx", "jsx", "swift", "c", "h", "cpp", "hpp", "m", "mm",
        "py", "rb", "go", "rs", "java", "kt", "kts", "sh", "zsh", "bash", "fish", "bat", "cmd", "ps1", "sql",
        "rtf", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "epub",
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif", "ico", "svg", "avif",
        "mp3", "m4a", "wav", "aac", "flac", "ogg", "mp4", "mov", "m4v", "webm", "mkv",
        "ttf", "otf", "woff", "woff2", "usdz", "obj", "stl",
    ]

    private static let previewableUTTypes: [UTType] = [
        .text,
        .plainText,
        .sourceCode,
        .json,
        .xml,
        .yaml,
        .propertyList,
        .html,
        .rtf,
        .rtfd,
        .image,
        .pdf,
        .audiovisualContent,
        .audio,
        .movie,
        .spreadsheet,
        .presentation,
        .epub,
        .font,
        .threeDContent,
    ]

    private static let previewableExtensionlessNames: Set<String> = [
        "readme", "license", "licence", "makefile", "dockerfile", "changelog",
        "authors", "notice", "copying", "todo", "podfile", "gemfile", "rakefile",
        "brewfile", "procfile", "justfile", "caddyfile", "jenkinsfile", "vagrantfile",
    ]

    public static func evaluate(
        entry: ArchiveEntry,
        thresholdBytes: UInt64 = defaultLargeFileThresholdBytes
    ) -> PreviewEligibilityDecision {
        let ext = (entry.name as NSString).pathExtension.lowercased()

        if !isPreviewableExtension(ext, fileName: entry.name) {
            return .unsupportedBinaryOrImage(fileExtension: ext)
        }

        if entry.uncompressedSize > thresholdBytes {
            return .requiresLargeFileConfirmation(uncompressedSize: entry.uncompressedSize)
        }

        return .allowed
    }

    /// Evaluates whether an Archive Entry can be silently extracted on demand for an Inspector
    /// thumbnail without blocking the UI or streaming an entire compressed tarball.
    public static func supportsInspectorThumbnail(
        entry: ArchiveEntry,
        archiveFormat: ArchiveFormat,
        isSessionUnlocked: Bool,
        maxBytes: UInt64 = defaultInspectorThumbnailMaxBytes
    ) -> Bool {
        guard !entry.isDirectory,
              !entry.isNestedArchive,
              !archiveFormat.isCompressedTar,
              !entry.isEncrypted || isSessionUnlocked,
              entry.uncompressedSize > 0,
              evaluate(entry: entry, thresholdBytes: maxBytes) == .allowed else {
            return false
        }
        return true
    }

    private static func isPreviewableExtension(_ ext: String, fileName: String) -> Bool {
        if ext.isEmpty {
            return previewableExtensionlessNames.contains(fileName.lowercased())
        }
        if nonPreviewableExtensions.contains(ext) {
            return false
        }
        if explicitlyPreviewableExtensions.contains(ext) {
            return true
        }
        if let utType = UTType(filenameExtension: ext) {
            return previewableUTTypes.contains { utType.conforms(to: $0) }
        }
        return false
    }
}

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
        ActivePreviewSessionRegistry.shared.register(sessionDirectory)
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

    /// Immediately removes any partially extracted fragment at `entryPath` inside this session cache.
    public func removePartialFile(for entryPath: String) {
        let candidate = sessionDirectory.appendingPathComponent(entryPath).standardizedFileURL
        let rootPrefix = sessionDirectory.standardizedFileURL.path + "/"
        guard candidate.path.hasPrefix(rootPrefix),
              FileManager.default.fileExists(atPath: candidate.path)
        else {
            return
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: candidate.path)
        try? FileManager.default.removeItem(at: candidate)
    }

    public func markReadOnly(_ fileURL: URL) {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o444],
            ofItemAtPath: fileURL.path
        )
    }

    public func cleanup() {
        ActivePreviewSessionRegistry.shared.unregister(sessionDirectory)
        Self.removeDirectoryForcefully(sessionDirectory)
    }

    public func cachedByteSize() -> UInt64 {
        Self.directoryByteSize(sessionDirectory)
    }

    public static func totalGlobalCachedBytes(in rootDirectory: URL = defaultRootDirectory) -> UInt64 {
        directoryByteSize(rootDirectory)
    }

    public static func purgeStaleCaches(
        in rootDirectory: URL = defaultRootDirectory,
        excluding protectedDirectories: Set<URL> = [],
        minimumAgeSeconds: TimeInterval = 0
    ) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: [.creationDateKey]
        ) else {
            return
        }
        var protectedPaths = Set(protectedDirectories.map { $0.standardizedFileURL.path })
        protectedPaths.formUnion(ActivePreviewSessionRegistry.shared.snapshot())
        let now = Date()
        for child in children {
            let childPath = child.standardizedFileURL.path
            if protectedPaths.contains(childPath) {
                continue
            }
            if minimumAgeSeconds > 0,
               let created = (try? child.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
               now.timeIntervalSince(created) < minimumAgeSeconds
            {
                continue
            }
            removeDirectoryForcefully(child)
        }
    }

    private static func directoryByteSize(_ directory: URL) -> UInt64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let enumerator = fm.enumerator(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                  options: [.skipsPackageDescendants]
              )
        else {
            return 0
        }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize,
                  size > 0
            else {
                continue
            }
            total += UInt64(size)
        }
        return total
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

private final class ActivePreviewSessionRegistry: @unchecked Sendable {
    static let shared = ActivePreviewSessionRegistry()

    private let lock = NSLock()
    private var paths = Set<String>()

    func register(_ directory: URL) {
        lock.lock()
        paths.insert(directory.standardizedFileURL.path)
        lock.unlock()
    }

    func unregister(_ directory: URL) {
        lock.lock()
        paths.remove(directory.standardizedFileURL.path)
        lock.unlock()
    }

    func snapshot() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }
}
