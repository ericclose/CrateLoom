import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

/// In-memory cache of authentic macOS colored system file icons backed by
/// `NSWorkspace.shared.icon(for:)` and `NSWorkspace.shared.icon(forFile:)`.
///
/// Regular files and Archive Entries are cached by lowercase extension (`UTType`) for O(1)
/// lookups during fast scrolling; local folders and macOS packages (`.app`, `.bundle`, etc.)
/// are cached by path so custom folder icons (Desktop, Downloads, Documents, apps) render authentically.
@MainActor
final class SystemFileIconCache {
    static let shared = SystemFileIconCache()

    private let extensionCache = NSCache<NSString, NSImage>()
    private let pathCache = NSCache<NSString, NSImage>()
    private let folderIcon: NSImage
    private let genericDocumentIcon: NSImage

    private init() {
        extensionCache.countLimit = 512
        pathCache.countLimit = 512

        let folder = NSWorkspace.shared.icon(for: .folder)
        folder.size = NSSize(width: 32, height: 32)
        self.folderIcon = folder

        let generic = NSWorkspace.shared.icon(for: .data)
        generic.size = NSSize(width: 32, height: 32)
        self.genericDocumentIcon = generic
    }

    /// Returns a cached authentic macOS icon for a local filesystem item.
    func icon(for item: LocalFileItem) -> NSImage {
        // Local directories and macOS bundles/packages may have custom icons (Home, Desktop, .app, etc.).
        if item.isDirectory || !item.isRegularFile {
            let key = item.url.standardizedFileURL.path as NSString
            if let cached = pathCache.object(forKey: key) {
                return cached
            }
            let image = NSWorkspace.shared.icon(forFile: item.url.path)
            image.size = NSSize(width: 32, height: 32)
            pathCache.setObject(image, forKey: key)
            return image
        }

        let ext = item.url.pathExtension.lowercased()
        return iconForExtension(ext)
    }

    /// Returns a cached authentic macOS icon for an Archive Entry based on its directory flag or filename extension.
    func icon(for entry: ArchiveEntry) -> NSImage {
        if entry.isDirectory {
            return folderIcon
        }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        return iconForExtension(ext)
    }

    /// Returns a cached authentic macOS icon for a file URL (used in sidebar Recent Archives and breadcrumbs).
    func icon(forFileURL url: URL, isDirectory: Bool = false) -> NSImage {
        if isDirectory {
            let key = url.standardizedFileURL.path as NSString
            if let cached = pathCache.object(forKey: key) {
                return cached
            }
            let image = NSWorkspace.shared.icon(forFile: url.path)
            image.size = NSSize(width: 32, height: 32)
            pathCache.setObject(image, forKey: key)
            return image
        }
        let ext = url.pathExtension.lowercased()
        return iconForExtension(ext)
    }

    private func iconForExtension(_ ext: String) -> NSImage {
        guard !ext.isEmpty else { return genericDocumentIcon }
        let key = ext as NSString
        if let cached = extensionCache.object(forKey: key) {
            return cached
        }
        let utType = UTType(filenameExtension: ext) ?? .data
        let image = NSWorkspace.shared.icon(for: utType)
        image.size = NSSize(width: 32, height: 32)
        extensionCache.setObject(image, forKey: key)
        return image
    }
}

/// Renders an authentic macOS colored system file icon with an optional subtle Archive badge.
struct SystemFileIconView: View {
    let image: NSImage
    let isArchive: Bool
    let size: CGFloat

    init(image: NSImage, isArchive: Bool = false, size: CGFloat = 18) {
        self.image = image
        self.isArchive = isArchive
        self.size = size
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)

            if isArchive {
                Circle()
                    .fill(CrateLoomTheme.brandPrimary)
                    .frame(width: 7, height: 7)
                    .overlay(
                        Circle()
                            .strokeBorder(CrateLoomTheme.cardBackground, lineWidth: 1)
                    )
                    .offset(x: 1, y: 1)
            }
        }
        .frame(width: size, height: size)
    }
}
