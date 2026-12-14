import CrateLoomCore
import Foundation
import Observation

@MainActor
@Observable
final class RecentArchivesStore {
    static let shared = RecentArchivesStore()

    private static let storageKey = "recentArchivePaths"
    private var list: RecentArchiveList

    var urls: [URL] {
        list.urls
    }

    private init() {
        let savedPaths = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
        let savedURLs = savedPaths.map { URL(fileURLWithPath: $0) }
        self.list = RecentArchiveList(urls: savedURLs, maxCount: 10)
    }

    func record(_ url: URL) {
        list.record(url)
        persist()
    }

    func remove(_ url: URL) {
        list.remove(url)
        persist()
    }

    func clear() {
        list.clear()
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(list.urls.map(\.path), forKey: Self.storageKey)
    }
}
