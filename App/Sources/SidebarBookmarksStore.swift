import CrateLoomCore
import Foundation
import Observation

@MainActor
@Observable
final class SidebarBookmarksStore {
    static let shared = SidebarBookmarksStore()

    private static let storageKey = "sidebarBookmarkPaths"
    private var list: SidebarBookmarkList

    var urls: [URL] {
        list.urls
    }

    private init() {
        let savedPaths = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
        let savedURLs = savedPaths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        self.list = SidebarBookmarkList(urls: savedURLs)
    }

    @discardableResult
    func pin(_ url: URL) -> Bool {
        let added = list.pin(url)
        if added {
            persist()
        }
        return added
    }

    func unpin(_ url: URL) {
        list.unpin(url)
        persist()
    }

    func contains(_ url: URL) -> Bool {
        list.contains(url)
    }

    private func persist() {
        UserDefaults.standard.set(list.urls.map(\.path), forKey: Self.storageKey)
    }
}
