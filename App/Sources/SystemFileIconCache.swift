import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

/// In-memory cache of authentic macOS colored system file icons backed by
/// `NSWorkspace.shared.icon(for:)` and `NSWorkspace.shared.icon(forFile:)`.
///
/// Regular files and Archive Entries are cached synchronously by lowercase extension (`UTType`)
/// in O(1) time. Local directories and macOS packages (`.app`, `.bundle`, etc.) immediately return
/// a fast placeholder on cache miss and resolve their custom filesystem icon asynchronously off
/// the main thread so `Table` scrolling never stalls on disk or LaunchServices I/O.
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

    /// Returns a fast, non-blocking cached icon for a local filesystem item.
    /// For local directories and packages whose custom icon is not yet cached, returns
    /// an immediate `UTType` / folder placeholder; call `resolveCustomIcon(for:)` asynchronously
    /// to fetch the exact filesystem icon off the main thread.
    func cachedIcon(for item: LocalFileItem) -> (image: NSImage, needsAsyncResolve: Bool) {
        if item.isDirectory || !item.isRegularFile {
            let key = item.url.standardizedFileURL.path as NSString
            if let cached = pathCache.object(forKey: key) {
                return (cached, false)
            }
            let placeholder = item.isDirectory
                ? folderIcon
                : iconForExtension(item.url.pathExtension.lowercased())
            return (placeholder, true)
        }

        let ext = item.url.pathExtension.lowercased()
        return (iconForExtension(ext), false)
    }

    /// Resolves the custom filesystem icon for a local directory or package off the main thread
    /// and stores it in `pathCache`.
    func resolveCustomIcon(for url: URL) async -> NSImage {
        let path = url.standardizedFileURL.path
        let key = path as NSString
        if let cached = pathCache.object(forKey: key) {
            return cached
        }

        // Fetch on a background utility task so LaunchServices/disk I/O never blocks the main thread.
        let tiffData: Data? = await Task.detached(priority: .utility) {
            let raw = NSWorkspace.shared.icon(forFile: path)
            raw.size = NSSize(width: 32, height: 32)
            return raw.tiffRepresentation
        }.value

        if let tiffData, let image = NSImage(data: tiffData) {
            image.size = NSSize(width: 32, height: 32)
            pathCache.setObject(image, forKey: key)
            return image
        }
        return folderIcon
    }

    /// Returns a cached authentic macOS icon for an Archive Entry based on its directory flag or filename extension.
    func icon(for entry: ArchiveEntry) -> NSImage {
        if entry.isDirectory {
            return folderIcon
        }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        return iconForExtension(ext)
    }

    /// Returns a cached authentic macOS icon for a file URL by its extension (used in sidebar Recent Archives).
    func icon(forFileURL url: URL) -> NSImage {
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
                            .strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: 1)
                    )
                    .offset(x: 1, y: 1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Local-item icon view that renders an immediate cached placeholder and asynchronously upgrades
/// custom folder/package icons off the main thread without stalling `Table` scrolling.
struct LocalSystemFileIconView: View {
    let item: LocalFileItem
    let size: CGFloat
    @State private var resolvedImage: NSImage?

    init(item: LocalFileItem, size: CGFloat = 18) {
        self.item = item
        self.size = size
    }

    var body: some View {
        let lookup = SystemFileIconCache.shared.cachedIcon(for: item)
        SystemFileIconView(
            image: resolvedImage ?? lookup.image,
            isArchive: item.isArchive,
            size: size
        )
        .task(id: item.url) {
            guard lookup.needsAsyncResolve else { return }
            resolvedImage = await SystemFileIconCache.shared.resolveCustomIcon(for: item.url)
        }
    }
}
