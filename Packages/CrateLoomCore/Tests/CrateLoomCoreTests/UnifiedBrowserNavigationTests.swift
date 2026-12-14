import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Unified File Browser Navigation Tests")
struct UnifiedBrowserNavigationTests {
    private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

    @Test("Initializes at Home directory and navigates local folders, Archives, nested Entries, and back to parent folder")
    func fullStateTransitionFlow() {
        var navigator = UnifiedBrowserNavigator(homeDirectory: home)
        #expect(navigator.location == .localDirectory(home))
        #expect(navigator.canStepUp == true)

        let docsURL = home.appendingPathComponent("Documents", isDirectory: true)
        navigator.enterLocalDirectory(docsURL)
        #expect(navigator.location == .localDirectory(docsURL))

        let archiveURL = docsURL.appendingPathComponent("bundle.7z")
        navigator.enterArchive(archiveURL)
        #expect(navigator.location == .archive(archiveURL: archiveURL, directoryPath: ""))

        navigator.navigateToArchiveDirectory("src/core")
        #expect(navigator.location == .archive(archiveURL: archiveURL, directoryPath: "src/core"))

        // Step up inside Archive: src/core -> src
        #expect(navigator.previewStepUp() == .movedWithinArchive("src"))
        let step1 = navigator.stepUp()
        #expect(step1 == .movedWithinArchive("src"))
        #expect(navigator.location == .archive(archiveURL: archiveURL, directoryPath: "src"))

        // Step up to Archive root: src -> ""
        let step2 = navigator.stepUp()
        #expect(step2 == .movedWithinArchive(""))
        #expect(navigator.location == .archive(archiveURL: archiveURL, directoryPath: ""))

        // Step up from Archive root -> parent local folder (Documents)
        #expect(navigator.previewStepUp() == .exitedArchiveToParentDirectory(docsURL))
        let step3 = navigator.stepUp()
        #expect(step3 == .exitedArchiveToParentDirectory(docsURL))
        #expect(navigator.location == .localDirectory(docsURL))

        // Step up from Documents -> Home
        let step4 = navigator.stepUp()
        #expect(step4 == .movedToLocalDirectory(home))
        #expect(navigator.location == .localDirectory(home))
    }

    @Test("Builds unified breadcrumbs spanning Home, local ancestors, Archive, and nested Entry folders")
    func buildsUnifiedBreadcrumbs() {
        var navigator = UnifiedBrowserNavigator(homeDirectory: home)
        let docsURL = home.appendingPathComponent("Documents", isDirectory: true)
        let archiveURL = docsURL.appendingPathComponent("CrateLoom.zip")

        // Home directory breadcrumb
        #expect(navigator.breadcrumbItems() == [
            UnifiedBreadcrumbItem(title: "Home", kind: .home, location: .localDirectory(home)),
        ])

        // Nested local folder under Home
        navigator.enterLocalDirectory(docsURL)
        #expect(navigator.breadcrumbItems() == [
            UnifiedBreadcrumbItem(title: "Home", kind: .home, location: .localDirectory(home)),
            UnifiedBreadcrumbItem(title: "Documents", kind: .folder, location: .localDirectory(docsURL)),
        ])

        // Inside Archive nested directory
        navigator.enterArchive(archiveURL, directoryPath: "src/core")
        #expect(navigator.breadcrumbItems() == [
            UnifiedBreadcrumbItem(title: "Home", kind: .home, location: .localDirectory(home)),
            UnifiedBreadcrumbItem(title: "Documents", kind: .folder, location: .localDirectory(docsURL)),
            UnifiedBreadcrumbItem(title: "CrateLoom.zip", kind: .archive, location: .archive(archiveURL: archiveURL, directoryPath: "")),
            UnifiedBreadcrumbItem(title: "src", kind: .folder, location: .archive(archiveURL: archiveURL, directoryPath: "src")),
            UnifiedBreadcrumbItem(title: "core", kind: .folder, location: .archive(archiveURL: archiveURL, directoryPath: "src/core")),
        ])
    }

    @Test("Builds filesystem root breadcrumbs for paths outside Home and stops at filesystem root")
    func handlesPathsOutsideHomeAndFilesystemRoot() {
        var navigator = UnifiedBrowserNavigator(homeDirectory: home)
        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        let tmpURL = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let subURL = URL(fileURLWithPath: "/tmp/work", isDirectory: true)

        navigator.enterLocalDirectory(subURL)
        #expect(navigator.breadcrumbItems() == [
            UnifiedBreadcrumbItem(title: "/", kind: .root, location: .localDirectory(rootURL)),
            UnifiedBreadcrumbItem(title: "tmp", kind: .folder, location: .localDirectory(tmpURL)),
            UnifiedBreadcrumbItem(title: "work", kind: .folder, location: .localDirectory(subURL)),
        ])

        navigator.enterLocalDirectory(rootURL)
        #expect(navigator.canStepUp == false)
        #expect(navigator.stepUp() == .atRoot)
        #expect(navigator.location == .localDirectory(rootURL))
    }

    @Test("Lists local directory items with folders first, detects Archives, and skips hidden files by default")
    func listsLocalDirectoryItems() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-LocalList-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("beta-folder", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("Alpha-Folder", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("zip-bytes".utf8).write(to: tempDir.appendingPathComponent("demo.tar.zst"))
        try Data("hello".utf8).write(to: tempDir.appendingPathComponent("notes.txt"))
        try Data("secret".utf8).write(to: tempDir.appendingPathComponent(".hidden"))

        let items = try LocalDirectoryListing.listItems(in: tempDir)
        #expect(items.map(\.name) == ["Alpha-Folder", "beta-folder", "demo.tar.zst", "notes.txt"])
        #expect(items[0].isDirectory == true)
        #expect(items[0].isArchive == false)
        #expect(items[2].isArchive == true)
        #expect(items[2].archiveFormat == .tarZst)
        #expect(items[3].isArchive == false)
        #expect(items[3].fileSize == 5)
    }

    @Test("RecentArchiveList deduplicates, promotes newest to front, and enforces max limit")
    func recentArchiveListBehavior() {
        var list = RecentArchiveList(maxCount: 3)
        let a = URL(fileURLWithPath: "/tmp/a.zip")
        let b = URL(fileURLWithPath: "/tmp/b.7z")
        let c = URL(fileURLWithPath: "/tmp/c.tar.gz")
        let d = URL(fileURLWithPath: "/tmp/d.rar")

        list.record(a)
        list.record(b)
        list.record(c)
        #expect(list.urls == [c, b, a])

        // Re-opening 'a' moves it to front without duplicating
        list.record(a)
        #expect(list.urls == [a, c, b])

        // Adding 'd' evicts oldest ('b')
        list.record(d)
        #expect(list.urls == [d, a, c])

        list.remove(a)
        #expect(list.urls == [d, c])
    }

    @Test("Classifies directory symlinks as folders and macOS packages as non-regular, non-Archive items")
    func classifiesSymlinksAndPackages() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-SymlinkPkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let targetDir = tempDir.appendingPathComponent("real-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: tempDir.appendingPathComponent("dir-link"),
            withDestinationURL: targetDir
        )

        let appBundle = tempDir.appendingPathComponent("Sample.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)

        let items = try LocalDirectoryListing.listItems(in: tempDir)
        let dirLink = try #require(items.first { $0.name == "dir-link" })
        #expect(dirLink.isDirectory == true)
        #expect(dirLink.isRegularFile == false)

        let sampleApp = try #require(items.first { $0.name == "Sample.app" })
        #expect(sampleApp.isPackage == true)
        #expect(sampleApp.isDirectory == false)
        #expect(sampleApp.isRegularFile == false)
        #expect(sampleApp.isArchive == false)
    }
}
