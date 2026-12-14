import Foundation

/// Active location in the Unified File Browser, seamlessly spanning local directories and Archive Entry trees.
public enum UnifiedBrowserLocation: Equatable, Hashable, Sendable {
    case localDirectory(URL)
    case archive(archiveURL: URL, directoryPath: String)

    public var isArchive: Bool {
        if case .archive = self { return true }
        return false
    }

    public var localDirectoryURL: URL? {
        if case .localDirectory(let url) = self { return url }
        return nil
    }

    public var archiveURL: URL? {
        if case .archive(let url, _) = self { return url }
        return nil
    }

    public var archiveDirectoryPath: String? {
        if case .archive(_, let path) = self { return path }
        return nil
    }
}

/// Clickable segment in the Unified File Browser breadcrumb bar.
public struct UnifiedBreadcrumbItem: Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: Equatable, Hashable, Sendable {
        case root
        case home
        case folder
        case archive
    }

    public var id: String {
        switch location {
        case .localDirectory(let url):
            return "local:\(url.path)"
        case .archive(let archiveURL, let directoryPath):
            return "archive:\(archiveURL.path)#\(directoryPath)"
        }
    }

    public let title: String
    public let kind: Kind
    public let location: UnifiedBrowserLocation

    public init(title: String, kind: Kind, location: UnifiedBrowserLocation) {
        self.title = title
        self.kind = kind
        self.location = location
    }
}

/// Outcome of stepping up one level (`⌘↑`) in the Unified File Browser.
public enum UnifiedStepUpResult: Equatable, Sendable {
    case movedToLocalDirectory(URL)
    case movedWithinArchive(String)
    case exitedArchiveToParentDirectory(URL)
    case atRoot
}

/// Pure navigation state machine for the Unified File Browser.
public struct UnifiedBrowserNavigator: Equatable, Sendable {
    public let homeDirectory: URL
    public private(set) var location: UnifiedBrowserLocation

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let normalizedHome = Self.normalizeDirectoryURL(homeDirectory)
        self.homeDirectory = normalizedHome
        self.location = .localDirectory(normalizedHome)
    }

    public var canStepUp: Bool {
        previewStepUp() != .atRoot
    }

    public mutating func enterLocalDirectory(_ url: URL) {
        location = .localDirectory(Self.normalizeDirectoryURL(url))
    }

    public mutating func enterArchive(_ archiveURL: URL, directoryPath: String = "") {
        let normalizedArchive = archiveURL.standardizedFileURL
        let normalizedDir = ArchiveContents.normalizeDirectoryPath(directoryPath)
        location = .archive(archiveURL: normalizedArchive, directoryPath: normalizedDir)
    }

    public mutating func navigateToArchiveDirectory(_ directoryPath: String) {
        guard case .archive(let archiveURL, _) = location else { return }
        let normalizedDir = ArchiveContents.normalizeDirectoryPath(directoryPath)
        location = .archive(archiveURL: archiveURL, directoryPath: normalizedDir)
    }

    public func previewStepUp() -> UnifiedStepUpResult {
        switch location {
        case .localDirectory(let url):
            let standardized = Self.normalizeDirectoryURL(url)
            if standardized.path == "/" {
                return .atRoot
            }
            let parent = Self.normalizeDirectoryURL(standardized.deletingLastPathComponent())
            if parent.path == standardized.path {
                return .atRoot
            }
            return .movedToLocalDirectory(parent)

        case .archive(let archiveURL, let directoryPath):
            if let parentDir = ArchiveContents.parentDirectory(of: directoryPath) {
                return .movedWithinArchive(parentDir)
            }
            let parentLocal = Self.normalizeDirectoryURL(archiveURL.deletingLastPathComponent())
            return .exitedArchiveToParentDirectory(parentLocal)
        }
    }

    @discardableResult
    public mutating func stepUp() -> UnifiedStepUpResult {
        let outcome = previewStepUp()
        switch outcome {
        case .movedToLocalDirectory(let parent):
            location = .localDirectory(parent)
        case .movedWithinArchive(let parentDir):
            if case .archive(let archiveURL, _) = location {
                location = .archive(archiveURL: archiveURL, directoryPath: parentDir)
            }
        case .exitedArchiveToParentDirectory(let parentLocal):
            location = .localDirectory(parentLocal)
        case .atRoot:
            break
        }
        return outcome
    }

    public func breadcrumbItems() -> [UnifiedBreadcrumbItem] {
        switch location {
        case .localDirectory(let directoryURL):
            return localBreadcrumbItems(for: directoryURL)

        case .archive(let archiveURL, let directoryPath):
            let parentLocal = Self.normalizeDirectoryURL(archiveURL.deletingLastPathComponent())
            var items = localBreadcrumbItems(for: parentLocal)
            items.append(
                UnifiedBreadcrumbItem(
                    title: archiveURL.lastPathComponent,
                    kind: .archive,
                    location: .archive(archiveURL: archiveURL, directoryPath: "")
                )
            )
            let normalizedDir = ArchiveContents.normalizeDirectoryPath(directoryPath)
            if !normalizedDir.isEmpty {
                var accumulated: [String] = []
                for component in normalizedDir.split(separator: "/") {
                    let name = String(component)
                    accumulated.append(name)
                    let subpath = accumulated.joined(separator: "/")
                    items.append(
                        UnifiedBreadcrumbItem(
                            title: name,
                            kind: .folder,
                            location: .archive(archiveURL: archiveURL, directoryPath: subpath)
                        )
                    )
                }
            }
            return items
        }
    }

    private func localBreadcrumbItems(for directoryURL: URL) -> [UnifiedBreadcrumbItem] {
        let target = Self.normalizeDirectoryURL(directoryURL)
        let targetPath = target.path
        let homePath = homeDirectory.path

        if targetPath == homePath || targetPath.hasPrefix(homePath + "/") {
            var items = [
                UnifiedBreadcrumbItem(
                    title: "Home",
                    kind: .home,
                    location: .localDirectory(homeDirectory)
                ),
            ]
            if targetPath.count > homePath.count {
                let relative = String(targetPath.dropFirst(homePath.count + 1))
                var running = homeDirectory
                for component in relative.split(separator: "/") {
                    let name = String(component)
                    running = Self.normalizeDirectoryURL(running.appendingPathComponent(name, isDirectory: true))
                    items.append(
                        UnifiedBreadcrumbItem(
                            title: name,
                            kind: .folder,
                            location: .localDirectory(running)
                        )
                    )
                }
            }
            return items
        }

        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        var items = [
            UnifiedBreadcrumbItem(
                title: "/",
                kind: .root,
                location: .localDirectory(rootURL)
            ),
        ]
        if targetPath != "/" {
            var running = rootURL
            for component in targetPath.split(separator: "/") {
                let name = String(component)
                running = Self.normalizeDirectoryURL(running.appendingPathComponent(name, isDirectory: true))
                items.append(
                    UnifiedBreadcrumbItem(
                        title: name,
                        kind: .folder,
                        location: .localDirectory(running)
                    )
                )
            }
        }
        return items
    }

    private static func normalizeDirectoryURL(_ url: URL) -> URL {
        let standardized = url.standardizedFileURL
        return URL(fileURLWithPath: standardized.path, isDirectory: true)
    }
}

/// A direct child item displayed in a local directory within the Unified File Browser.
public struct LocalFileItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let archiveFormat: ArchiveFormat?
    public let fileSize: UInt64?
    public let modifiedDate: Date?

    public var isRegularFile: Bool {
        !isDirectory && !isPackage
    }

    public var isArchive: Bool {
        isRegularFile && archiveFormat != nil
    }

    public var kindDescription: String {
        if isDirectory {
            return "Folder"
        }
        if isPackage {
            return url.pathExtension.lowercased() == "app" ? "Application" : "Package"
        }
        if let archiveFormat {
            return "\(archiveFormat.rawValue.uppercased()) Archive"
        }
        let ext = url.pathExtension
        if ext.isEmpty {
            return "File"
        }
        return "\(ext.uppercased()) File"
    }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        isPackage: Bool = false,
        archiveFormat: ArchiveFormat?,
        fileSize: UInt64?,
        modifiedDate: Date?
    ) {
        self.url = url.standardizedFileURL
        self.name = name
        self.isDirectory = isDirectory && !isPackage
        self.isPackage = isPackage
        self.archiveFormat = (isDirectory || isPackage) ? nil : archiveFormat
        self.fileSize = (isDirectory || isPackage) ? nil : fileSize
        self.modifiedDate = modifiedDate
    }
}

/// Enumerates direct children of a local directory for the Unified File Browser.
public enum LocalDirectoryListing {
    public static func listItems(in directory: URL, includeHidden: Bool = false) throws -> [LocalFileItem] {
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey,
        ]
        var options: FileManager.DirectoryEnumerationOptions = []
        if !includeHidden {
            options.insert(.skipsHiddenFiles)
        }

        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: options
        )

        let items: [LocalFileItem] = urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isSymlink = values?.isSymbolicLink ?? false

            let effectiveValues: URLResourceValues?
            let targetExists: Bool
            if isSymlink {
                let resolved = url.resolvingSymlinksInPath()
                targetExists = FileManager.default.fileExists(atPath: resolved.path)
                effectiveValues = targetExists ? (try? resolved.resourceValues(forKeys: Set(keys))) : nil
            } else {
                targetExists = true
                effectiveValues = values
            }

            let isPackage = effectiveValues?.isPackage ?? false
            let isDir = (effectiveValues?.isDirectory ?? false) && !isPackage
            let isRegular = targetExists && !isDir && !isPackage
            let archiveFormat = isRegular ? ArchiveFormat.detect(from: url) : nil
            let size = isRegular ? effectiveValues?.fileSize.map { UInt64(max(0, $0)) } : nil
            return LocalFileItem(
                url: url,
                name: url.lastPathComponent,
                isDirectory: isDir,
                isPackage: isPackage,
                archiveFormat: archiveFormat,
                fileSize: size,
                modifiedDate: values?.contentModificationDate ?? effectiveValues?.contentModificationDate
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

/// Ordered, deduplicated list of recently opened Archive URLs.
public struct RecentArchiveList: Equatable, Sendable {
    public let maxCount: Int
    public private(set) var urls: [URL]

    public init(urls: [URL] = [], maxCount: Int = 10) {
        self.maxCount = max(1, maxCount)
        var deduped: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            if !deduped.contains(standardized) {
                deduped.append(standardized)
            }
            if deduped.count >= self.maxCount {
                break
            }
        }
        self.urls = deduped
    }

    public mutating func record(_ url: URL) {
        let standardized = url.standardizedFileURL
        urls.removeAll { $0 == standardized }
        urls.insert(standardized, at: 0)
        if urls.count > maxCount {
            urls = Array(urls.prefix(maxCount))
        }
    }

    public mutating func remove(_ url: URL) {
        let standardized = url.standardizedFileURL
        urls.removeAll { $0 == standardized }
    }

    public mutating func clear() {
        urls.removeAll()
    }
}
