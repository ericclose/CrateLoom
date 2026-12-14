import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Archive Directory Navigation Tests")
struct ArchiveNavigationTests {
    private func makeSampleContents() -> ArchiveContents {
        let leafFile = ArchiveEntry(
            path: "src/core/engine.swift",
            name: "engine.swift",
            isDirectory: false,
            uncompressedSize: 2048,
            compressedSize: 900,
            modifiedDate: nil
        )
        let coreDir = ArchiveEntry(
            path: "src/core",
            name: "core",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [leafFile]
        )
        let readme = ArchiveEntry(
            path: "src/README.md",
            name: "README.md",
            isDirectory: false,
            uncompressedSize: 512,
            compressedSize: 256,
            modifiedDate: nil
        )
        let srcDir = ArchiveEntry(
            path: "src",
            name: "src",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [coreDir, readme]
        )
        let emptyDir = ArchiveEntry(
            path: "empty",
            name: "empty",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: []
        )
        let topFile = ArchiveEntry(
            path: "LICENSE",
            name: "LICENSE",
            isDirectory: false,
            uncompressedSize: 1024,
            compressedSize: 500,
            modifiedDate: nil
        )

        return ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/CrateLoom.zip"),
            format: .zip,
            rootEntries: [emptyDir, srcDir, topFile]
        )
    }

    @Test("Lists direct child Entries at root and nested directories")
    func listsDirectChildren() {
        let contents = makeSampleContents()

        #expect(contents.entries(inDirectory: "").map(\.name) == ["empty", "src", "LICENSE"])
        #expect(contents.entries(inDirectory: "/").map(\.name) == ["empty", "src", "LICENSE"])
        #expect(contents.entries(inDirectory: "src").map(\.name) == ["core", "README.md"])
        #expect(contents.entries(inDirectory: "/src/core/").map(\.name) == ["engine.swift"])
        #expect(contents.entries(inDirectory: "empty").isEmpty)
        #expect(contents.entries(inDirectory: "src/README.md").isEmpty)
        #expect(contents.entries(inDirectory: "does/not/exist").isEmpty)
    }

    @Test("Builds clickable breadcrumb segments from Archive root to active folder")
    func buildsBreadcrumbSegments() {
        let contents = makeSampleContents()

        #expect(contents.breadcrumbSegments(for: "") == [
            BreadcrumbSegment(path: "", title: "CrateLoom.zip"),
        ])

        #expect(contents.breadcrumbSegments(for: "src/core") == [
            BreadcrumbSegment(path: "", title: "CrateLoom.zip"),
            BreadcrumbSegment(path: "src", title: "src"),
            BreadcrumbSegment(path: "src/core", title: "core"),
        ])
    }

    @Test("Computes parent directory paths and clamps stale paths after edits")
    func computesParentAndValidatesStalePaths() {
        let contents = makeSampleContents()

        #expect(ArchiveContents.parentDirectory(of: "") == nil)
        #expect(ArchiveContents.parentDirectory(of: "src") == "")
        #expect(ArchiveContents.parentDirectory(of: "src/core") == "src")

        #expect(contents.validatedDirectoryPath("src/core") == "src/core")
        #expect(contents.validatedDirectoryPath("src/core/deleted-subfolder") == "src/core")
        #expect(contents.validatedDirectoryPath("removed/branch") == "")
    }

    @Test("Normalizes dot-dot segments and preserves spaces in folder names")
    func normalizesDotDotAndPreservesSpaces() {
        #expect(ArchiveContents.normalizeDirectoryPath("src/core/..") == "src")
        #expect(ArchiveContents.normalizeDirectoryPath("src/..") == "")
        #expect(ArchiveContents.normalizeDirectoryPath("../src/./core/") == "src/core")
        #expect(ArchiveContents.normalizeDirectoryPath("/drafts /") == "drafts ")

        let spacedFile = ArchiveEntry(
            path: "drafts /note.txt",
            name: "note.txt",
            isDirectory: false,
            uncompressedSize: 10,
            compressedSize: 10,
            modifiedDate: nil
        )
        let spacedDir = ArchiveEntry(
            path: "drafts ",
            name: "drafts ",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [spacedFile]
        )
        let contents = ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/Spaced.zip"),
            format: .zip,
            rootEntries: [spacedDir]
        )
        #expect(contents.entries(inDirectory: "drafts ").map(\.name) == ["note.txt"])
        #expect(contents.validatedDirectoryPath("drafts ") == "drafts ")
    }
}
