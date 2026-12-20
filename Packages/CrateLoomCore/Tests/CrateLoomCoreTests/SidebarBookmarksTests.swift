import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Sidebar Bookmarks Tests")
struct SidebarBookmarksTests {

    @Test("Pins, deduplicates, checks containment, and unpins Sidebar Bookmarks preserving order")
    func pinsDeduplicatesAndUnpins() {
        let projects = URL(fileURLWithPath: "/tmp/Projects", isDirectory: true)
        let projectsAlt = URL(fileURLWithPath: "/tmp/./Projects/", isDirectory: true)
        let builds = URL(fileURLWithPath: "/tmp/Builds", isDirectory: true)

        var list = SidebarBookmarkList(urls: [projects, projectsAlt])
        #expect(list.urls.count == 1)
        #expect(list.contains(projects))
        #expect(list.contains(projectsAlt))
        #expect(!list.contains(builds))

        // Duplicate pin returns false and does not duplicate.
        #expect(list.pin(projectsAlt) == false)
        #expect(list.urls.count == 1)

        // New pin returns true and preserves insertion order.
        #expect(list.pin(builds) == true)
        #expect(list.urls.map(\.lastPathComponent) == ["Projects", "Builds"])
        #expect(list.contains(builds))

        // Unpin removes matching standardized path.
        list.unpin(projectsAlt)
        #expect(!list.contains(projects))
        #expect(list.urls.map(\.lastPathComponent) == ["Builds"])
    }
}
