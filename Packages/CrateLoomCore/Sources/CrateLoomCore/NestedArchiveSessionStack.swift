import Foundation

/// Represents one Archive layer in a Nested Archive drill-down stack.
/// Index 0 is the outermost Archive on disk; indices >= 1 are read-only Nested Archives
/// extracted ephemerally into their own `PreviewCache` directories.
public struct NestedArchiveLayer: Sendable {
    public let session: ArchiveSession
    public var contents: ArchiveContents
    public let displayName: String
    /// Path of the parent Archive folder containing this Nested Archive Entry (`nil` for the outermost Archive).
    public let parentDirectoryPath: String?
    /// Dedicated ephemeral `PreviewCache` holding this Nested Archive copy (`nil` for the outermost Archive).
    public let ephemeralCache: PreviewCache?

    public var isNested: Bool {
        ephemeralCache != nil
    }

    public init(
        session: ArchiveSession,
        contents: ArchiveContents,
        displayName: String? = nil,
        parentDirectoryPath: String? = nil,
        ephemeralCache: PreviewCache? = nil
    ) {
        self.session = session
        self.contents = contents
        self.displayName = displayName ?? contents.url.lastPathComponent
        self.parentDirectoryPath = parentDirectoryPath
        self.ephemeralCache = ephemeralCache
    }
}

/// Manages a stack of `ArchiveSession` layers for seamless read-only Nested Archive drill-down,
/// unified nested breadcrumbs, and deterministic `PreviewCache` cleanup on pop/close.
public struct NestedArchiveSessionStack: Sendable {
    public private(set) var layers: [NestedArchiveLayer] = []

    public init() {}

    public var isEmpty: Bool { layers.isEmpty }
    public var depth: Int { layers.count }
    public var isNested: Bool { layers.count > 1 }
    public var rootLayer: NestedArchiveLayer? { layers.first }
    public var activeLayer: NestedArchiveLayer? { layers.last }

    /// Replaces the entire stack with a new root layer, returning any previously open layers so callers can close and clean them up.
    @discardableResult
    public mutating func replaceRoot(with layer: NestedArchiveLayer) -> [NestedArchiveLayer] {
        let displaced = layers
        layers = [layer]
        return displaced
    }

    /// Updates `contents` on the currently active (innermost) layer.
    public mutating func updateActiveContents(_ contents: ArchiveContents) {
        guard !layers.isEmpty else { return }
        layers[layers.count - 1].contents = contents
    }

    /// Updates `contents` on the outermost (root) layer without disturbing deeper nested layers.
    public mutating func updateRootContents(_ contents: ArchiveContents) {
        guard !layers.isEmpty else { return }
        layers[0].contents = contents
    }

    /// Pushes a read-only Nested Archive layer onto the stack.
    public mutating func push(_ layer: NestedArchiveLayer) {
        layers.append(layer)
    }

    /// Pops the innermost Nested Archive layer if nested, returning the popped layer and the parent directory to restore.
    public mutating func popNested() -> (popped: NestedArchiveLayer, restoredParentDirectory: String)? {
        guard layers.count > 1, let popped = layers.popLast() else {
            return nil
        }
        return (popped, popped.parentDirectoryPath ?? "")
    }

    /// Pops all layers strictly deeper than `targetArchiveURL`, returning the popped layers for cleanup.
    /// Returns `nil` if `targetArchiveURL` is not present in the stack.
    public mutating func popToArchive(matching targetArchiveURL: URL) -> [NestedArchiveLayer]? {
        let targetStd = targetArchiveURL.standardizedFileURL
        guard let index = layers.firstIndex(where: { $0.session.archiveURL.standardizedFileURL == targetStd }) else {
            return nil
        }
        let popped = Array(layers[(index + 1)...])
        layers.removeSubrange((index + 1)...)
        return popped
    }

    /// Clears all layers and returns them so callers can close sessions and clean up Preview Caches.
    public mutating func removeAll() -> [NestedArchiveLayer] {
        let removed = layers
        layers.removeAll()
        return removed
    }

    /// Builds unified breadcrumbs spanning the outermost Archive's local ancestors, every Nested Archive
    /// in the stack (including intermediate folders), and the active directory inside the innermost Archive.
    public func breadcrumbItems(
        homeDirectory: URL,
        activeDirectoryPath: String
    ) -> [UnifiedBreadcrumbItem] {
        guard let root = layers.first else { return [] }
        let rootArchiveURL = root.session.archiveURL.standardizedFileURL
        var tempNav = UnifiedBrowserNavigator(homeDirectory: homeDirectory)
        tempNav.enterLocalDirectory(rootArchiveURL.deletingLastPathComponent(), recordHistory: false)
        var items = tempNav.breadcrumbItems()

        for index in layers.indices {
            let layer = layers[index]
            let layerURL = layer.session.archiveURL.standardizedFileURL
            items.append(
                UnifiedBreadcrumbItem(
                    title: layer.displayName,
                    kind: .archive,
                    location: .archive(archiveURL: layerURL, directoryPath: "")
                )
            )

            let folderPath: String
            if index + 1 < layers.count {
                folderPath = ArchiveContents.normalizeDirectoryPath(layers[index + 1].parentDirectoryPath ?? "")
            } else {
                folderPath = ArchiveContents.normalizeDirectoryPath(activeDirectoryPath)
            }

            if !folderPath.isEmpty {
                var accumulated: [String] = []
                for component in folderPath.split(separator: "/") {
                    let name = String(component)
                    accumulated.append(name)
                    items.append(
                        UnifiedBreadcrumbItem(
                            title: name,
                            kind: .folder,
                            location: .archive(
                                archiveURL: layerURL,
                                directoryPath: accumulated.joined(separator: "/")
                            )
                        )
                    )
                }
            }
        }

        return items
    }

    /// Closes every session in `layers` (innermost first) and deletes their ephemeral `PreviewCache` directories.
    public static func closeAndCleanup(_ layers: [NestedArchiveLayer]) async {
        for layer in layers.reversed() {
            await layer.session.close()
            layer.ephemeralCache?.cleanup()
        }
    }
}
