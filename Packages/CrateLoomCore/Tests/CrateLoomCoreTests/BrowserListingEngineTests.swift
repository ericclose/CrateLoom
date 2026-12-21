import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Browser Listing Engine Tests")
struct BrowserListingEngineTests {
    private func sampleContents() -> ArchiveContents {
        let nested = ArchiveEntry(
            path: "bundle.zip",
            name: "bundle.zip",
            isDirectory: false,
            uncompressedSize: 512,
            compressedSize: 400,
            modifiedDate: nil
        )
        let readme = ArchiveEntry(
            path: "docs/readme.md",
            name: "readme.md",
            isDirectory: false,
            uncompressedSize: 120,
            compressedSize: 80,
            modifiedDate: nil
        )
        let docsDir = ArchiveEntry(
            path: "docs",
            name: "docs",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [readme]
        )
        let appFile = ArchiveEntry(
            path: "app.txt",
            name: "app.txt",
            isDirectory: false,
            uncompressedSize: 64,
            compressedSize: 32,
            modifiedDate: nil
        )
        return ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/sample.zip"),
            format: .zip,
            rootEntries: [docsDir, nested, appFile]
        )
    }

    @Test("Derives Archive listing, reconciles stale selection on search, and sorts consistently")
    func derivesArchiveListingAndReconcilesSelection() {
        let contents = sampleContents()
        let initial = BrowserListingEngine.deriveArchiveListing(
            contents: contents,
            directoryPath: "",
            searchQuery: "",
            sortSpec: BrowserSortSpec(field: .name, direction: .ascending),
            currentSelection: ["docs", "nonexistent"]
        )
        #expect(initial.isSearching == false)
        #expect(initial.entries.map(\.name) == ["docs", "app.txt", "bundle.zip"])
        #expect(initial.reconciledSelection == ["docs"])

        let searched = BrowserListingEngine.deriveArchiveListing(
            contents: contents,
            directoryPath: "",
            searchQuery: "readme",
            sortSpec: BrowserSortSpec(field: .name, direction: .ascending),
            currentSelection: ["docs", "docs/readme.md"]
        )
        #expect(searched.isSearching == true)
        #expect(searched.entries.map(\.path) == ["docs/readme.md"])
        #expect(searched.reconciledSelection == ["docs/readme.md"])
    }

    @Test("Resolves Archive shortcuts consistently: Return extracts all when empty, opens single item, Space previews, Cmd+Delete guards editable")
    func resolvesArchiveShortcuts() {
        let contents = sampleContents()
        let entries = contents.entries(inDirectory: "")

        // Return with empty selection -> Extract All (unless busy or empty archive)
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .returnKey,
                selection: [],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: true,
                isPreviewOpen: false,
                isBusy: false
            ) == .extractAll
        )
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .returnKey,
                selection: [],
                visibleEntries: entries,
                hasRootEntries: false,
                isEditable: true,
                isPreviewOpen: false,
                isBusy: false
            ) == .none
        )
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .returnKey,
                selection: [],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: true,
                isPreviewOpen: false,
                isBusy: true
            ) == .none
        )

        // Return on directory -> openDirectory; on nested archive -> openNestedArchive; on editable file -> editEntry
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .returnKey,
                selection: ["docs"],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: true,
                isPreviewOpen: false,
                isBusy: false
            ) == .openDirectory("docs")
        )
        if case .openNestedArchive(let nested) = BrowserListingEngine.resolveArchiveShortcut(
            .commandDown,
            selection: ["bundle.zip"],
            visibleEntries: entries,
            hasRootEntries: true,
            isEditable: true,
            isPreviewOpen: false,
            isBusy: false
        ) {
            #expect(nested.path == "bundle.zip")
        } else {
            Issue.record("Expected .openNestedArchive for bundle.zip")
        }
        if case .editEntry(let appFile) = BrowserListingEngine.resolveArchiveShortcut(
            .returnKey,
            selection: ["app.txt"],
            visibleEntries: entries,
            hasRootEntries: true,
            isEditable: true,
            isPreviewOpen: false,
            isBusy: false
        ) {
            #expect(appFile.path == "app.txt")
        } else {
            Issue.record("Expected .editEntry for editable regular file")
        }
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .returnKey,
                selection: ["app.txt"],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: false,
                isPreviewOpen: false,
                isBusy: false
            ) == .none
        )

        // Space dismisses preview if open, previews file, ignores directory
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .space,
                selection: ["docs"],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: true,
                isPreviewOpen: true,
                isBusy: false
            ) == .dismissPreview
        )
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .space,
                selection: ["docs"],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: true,
                isPreviewOpen: false,
                isBusy: false
            ) == .none
        )

        // Cmd+Delete requires Editable Archive and non-busy state
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .commandDelete,
                selection: ["app.txt"],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: false,
                isPreviewOpen: false,
                isBusy: false
            ) == .none
        )
        #expect(
            BrowserListingEngine.resolveArchiveShortcut(
                .commandDelete,
                selection: ["app.txt"],
                visibleEntries: entries,
                hasRootEntries: true,
                isEditable: true,
                isPreviewOpen: false,
                isBusy: false
            ) == .deleteEntries(["app.txt"])
        )
    }

    @Test("Resolves Archive context-menu capabilities for single vs multi-selection and read-only Archives")
    func resolvesArchiveContextCapabilities() {
        let contents = sampleContents()
        let entries = contents.entries(inDirectory: "")
        let docs = entries.first { $0.path == "docs" }!
        let app = entries.first { $0.path == "app.txt" }!

        let editableDir = BrowserListingEngine.archiveContextCapabilities(
            clickedEntry: docs,
            selection: ["docs"],
            visibleEntries: entries,
            isEditable: true
        )
        #expect(editableDir.canOpenFolder == true)
        #expect(editableDir.canCreateFolderInside == true)
        #expect(editableDir.canRename == true)
        #expect(editableDir.canDelete == true)
        #expect(editableDir.canQuickLook == false)
        #expect(editableDir.canEditInDefaultApp == false)

        let multiReadOnly = BrowserListingEngine.archiveContextCapabilities(
            clickedEntry: app,
            selection: ["docs", "app.txt"],
            visibleEntries: entries,
            isEditable: false
        )
        #expect(multiReadOnly.targetEntries.count == 2)
        #expect(multiReadOnly.canExtract == true)
        #expect(multiReadOnly.canDelete == false)
        #expect(multiReadOnly.canRename == false)
        #expect(multiReadOnly.canQuickLook == false)
    }

    @Test("Resolves Local shortcuts for directories, Archives, external files, and trash")
    func resolvesLocalShortcuts() {
        let dir = LocalFileItem(
            url: URL(fileURLWithPath: "/tmp/folder", isDirectory: true),
            name: "folder",
            isDirectory: true,
            archiveFormat: nil,
            fileSize: nil,
            modifiedDate: nil
        )
        let zip = LocalFileItem(
            url: URL(fileURLWithPath: "/tmp/a.zip"),
            name: "a.zip",
            isDirectory: false,
            archiveFormat: .zip,
            fileSize: 100,
            modifiedDate: nil
        )
        let txt = LocalFileItem(
            url: URL(fileURLWithPath: "/tmp/note.txt"),
            name: "note.txt",
            isDirectory: false,
            archiveFormat: nil,
            fileSize: 20,
            modifiedDate: nil
        )
        let items = [dir, zip, txt]

        #expect(BrowserListingEngine.resolveLocalShortcut(.returnKey, selection: [dir.id], visibleItems: items, isPreviewOpen: false) == .openDirectory(dir.url))
        #expect(BrowserListingEngine.resolveLocalShortcut(.returnKey, selection: [zip.id], visibleItems: items, isPreviewOpen: false) == .openArchive(zip.url))
        #expect(BrowserListingEngine.resolveLocalShortcut(.commandDown, selection: [txt.id], visibleItems: items, isPreviewOpen: false) == .openExternally(txt.url))
        #expect(BrowserListingEngine.resolveLocalShortcut(.space, selection: [txt.id], visibleItems: items, isPreviewOpen: false) == .previewURL(txt.url))
        #expect(BrowserListingEngine.resolveLocalShortcut(.commandDelete, selection: [zip.id, txt.id], visibleItems: items, isPreviewOpen: false) == .requestTrash([zip, txt]))

        let derived = BrowserListingEngine.deriveLocalListing(
            items: items,
            searchQuery: "note",
            sortSpec: BrowserSortSpec(field: .name, direction: .ascending),
            currentSelection: [dir.id, txt.id]
        )
        #expect(derived.isFiltering == true)
        #expect(derived.items.map(\.name) == ["note.txt"])
        #expect(derived.reconciledSelection == [txt.id])
    }
}
