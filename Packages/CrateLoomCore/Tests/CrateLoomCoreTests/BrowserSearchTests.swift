import Foundation
import Testing
@testable import CrateLoomCore

@Suite("In-Archive Global Search & Local Filter Tests")
struct BrowserSearchTests {
    private func makeNestedArchiveContents() -> ArchiveContents {
        let engineFile = ArchiveEntry(
            path: "src/core/ArchiveEngine.swift",
            name: "ArchiveEngine.swift",
            isDirectory: false,
            uncompressedSize: 4096,
            compressedSize: 1200,
            modifiedDate: nil
        )
        let helperFile = ArchiveEntry(
            path: "src/core/helpers/PathHelper.swift",
            name: "PathHelper.swift",
            isDirectory: false,
            uncompressedSize: 1024,
            compressedSize: 500,
            modifiedDate: nil
        )
        let helpersDir = ArchiveEntry(
            path: "src/core/helpers",
            name: "helpers",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [helperFile]
        )
        let coreDir = ArchiveEntry(
            path: "src/core",
            name: "core",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [engineFile, helpersDir]
        )
        let srcDir = ArchiveEntry(
            path: "src",
            name: "src",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [coreDir]
        )
        let docsReadme = ArchiveEntry(
            path: "docs/README.md",
            name: "README.md",
            isDirectory: false,
            uncompressedSize: 512,
            compressedSize: 256,
            modifiedDate: nil
        )
        let docsDir = ArchiveEntry(
            path: "docs",
            name: "docs",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [docsReadme]
        )
        let rootReadme = ArchiveEntry(
            path: "README.md",
            name: "README.md",
            isDirectory: false,
            uncompressedSize: 256,
            compressedSize: 128,
            modifiedDate: nil
        )

        return ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/Sample.zip"),
            format: .zip,
            rootEntries: [docsDir, srcDir, rootReadme]
        )
    }

    @Test("Recursively searches nested Archive Entries by filename and relative path case-insensitively")
    func recursiveArchiveSearch() {
        let contents = makeNestedArchiveContents()

        // Case-insensitive filename match across root and nested folders
        let readmes = contents.searchEntries(matching: "readme")
        #expect(readmes.map(\.path) == ["docs/README.md", "README.md"])

        // Relative path match across nested directories
        let coreMatches = contents.searchEntries(matching: "CORE/HELPERS")
        #expect(coreMatches.map(\.path) == [
            "src/core/helpers",
            "src/core/helpers/PathHelper.swift",
        ])

        // Whitespace-only or empty query returns empty
        #expect(contents.searchEntries(matching: "   ").isEmpty)
        #expect(contents.searchEntries(matching: "nonexistent-xyz").isEmpty)
    }

    @Test("Filters local directory items non-recursively by name case-insensitively")
    func localNonRecursiveFilter() {
        let items = [
            LocalFileItem(
                url: URL(fileURLWithPath: "/Users/tester/Projects", isDirectory: true),
                name: "Projects",
                isDirectory: true,
                archiveFormat: nil,
                fileSize: nil,
                modifiedDate: nil
            ),
            LocalFileItem(
                url: URL(fileURLWithPath: "/Users/tester/project-notes.txt"),
                name: "project-notes.txt",
                isDirectory: false,
                archiveFormat: nil,
                fileSize: 120,
                modifiedDate: nil
            ),
            LocalFileItem(
                url: URL(fileURLWithPath: "/Users/tester/backup.tar.zst"),
                name: "backup.tar.zst",
                isDirectory: false,
                archiveFormat: .tarZst,
                fileSize: 4096,
                modifiedDate: nil
            ),
        ]

        // Empty / whitespace query returns all direct children unchanged
        #expect(LocalDirectoryListing.filterItems(items, matching: "").map(\.name) == [
            "Projects",
            "project-notes.txt",
            "backup.tar.zst",
        ])
        #expect(LocalDirectoryListing.filterItems(items, matching: "  ").count == 3)

        // Case-insensitive match only on direct children names (does not match parent path 'tester')
        #expect(LocalDirectoryListing.filterItems(items, matching: "PROJECT").map(\.name) == [
            "Projects",
            "project-notes.txt",
        ])
        #expect(LocalDirectoryListing.filterItems(items, matching: "tester").isEmpty)
    }
}
