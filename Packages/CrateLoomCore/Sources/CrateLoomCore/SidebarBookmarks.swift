import Foundation

/// Ordered, deduplicated list of user-pinned local folder Sidebar Bookmarks.
public struct SidebarBookmarkList: Sendable, Equatable {
    public private(set) var urls: [URL]

    public init(urls: [URL] = []) {
        var seen = Set<String>()
        var deduplicated: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            if seen.insert(standardized.path).inserted {
                deduplicated.append(standardized)
            }
        }
        self.urls = deduplicated
    }

    @discardableResult
    public mutating func pin(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        guard !urls.contains(where: { $0.standardizedFileURL.path == standardized.path }) else {
            return false
        }
        urls.append(standardized)
        return true
    }

    public mutating func unpin(_ url: URL) {
        let targetPath = url.standardizedFileURL.path
        urls.removeAll { $0.standardizedFileURL.path == targetPath }
    }

    public func contains(_ url: URL) -> Bool {
        let targetPath = url.standardizedFileURL.path
        return urls.contains { $0.standardizedFileURL.path == targetPath }
    }
}
