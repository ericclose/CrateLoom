import Foundation
import Testing
@testable import CrateLoomCore

@Suite("BrowserInspectorModel")
struct BrowserInspectorModelTests {
    private func makeSampleArchive(
        format: ArchiveFormat = .zip,
        entries: [ArchiveEntry]
    ) -> ArchiveContents {
        ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/sample.\(format.rawValue)"),
            format: format,
            rootEntries: entries
        )
    }

    @Test("Derives all three local Unified File Browser Inspector Pane modes")
    func localInspectorModes() {
        let folderURL = URL(fileURLWithPath: "/Users/test/Projects", isDirectory: true)
        let subFolder = LocalFileItem(
            url: folderURL.appendingPathComponent("src", isDirectory: true),
            name: "src",
            isDirectory: true,
            archiveFormat: nil,
            fileSize: nil,
            modifiedDate: nil
        )
        let zipFile = LocalFileItem(
            url: folderURL.appendingPathComponent("release.zip"),
            name: "release.zip",
            isDirectory: false,
            archiveFormat: .zip,
            fileSize: 2048,
            modifiedDate: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let tarFile = LocalFileItem(
            url: folderURL.appendingPathComponent("backup.tar.gz"),
            name: "backup.tar.gz",
            isDirectory: false,
            archiveFormat: .tarGz,
            fileSize: 4096,
            modifiedDate: nil
        )
        let allItems = [subFolder, zipFile, tarFile]

        // 1. Local empty selection -> Folder Details
        let emptySnap = BrowserInspectorModel.localSnapshot(
            folderURL: folderURL,
            localItems: allItems,
            selectedItems: []
        )
        #expect(emptySnap.header == .folderDetails)
        #expect(emptySnap.hero == .localFolder)
        #expect(emptySnap.title == .literal("Projects"))
        #expect(emptySnap.subtitle == .localFolder)
        #expect(emptySnap.fields == [.items(3), .folders(1), .archives(2), .totalSize(6144)])
        #expect(emptySnap.actions.isEmpty)

        // 2. Local single Editable Archive -> Item Details + Editable pill + Checksum & Reveal
        let singleSnap = BrowserInspectorModel.localSnapshot(
            folderURL: folderURL,
            localItems: allItems,
            selectedItems: [zipFile]
        )
        #expect(singleSnap.header == .itemDetails)
        #expect(singleSnap.hero == .archiveFormat(.zip))
        #expect(singleSnap.subtitle == .archiveFormat(.zip))
        #expect(singleSnap.pills == [.editable])
        #expect(singleSnap.actions == [.checksum([zipFile.url]), .revealInFinder([zipFile.url])])

        // Read-Only local archive shows Read-Only pill
        let readOnlySnap = BrowserInspectorModel.localSnapshot(
            folderURL: folderURL,
            localItems: allItems,
            selectedItems: [tarFile]
        )
        #expect(readOnlySnap.pills == [.readOnly])

        // 3. Local multi-selection -> Selection Details, checksum only regular files
        let multiSnap = BrowserInspectorModel.localSnapshot(
            folderURL: folderURL,
            localItems: allItems,
            selectedItems: allItems
        )
        #expect(multiSnap.header == .selectionDetails)
        #expect(multiSnap.hero == .multiSelection)
        #expect(multiSnap.title == .localMultiSelection(3))
        #expect(multiSnap.subtitle == .byteCount(6144))
        #expect(multiSnap.fields == [.totalSize(6144), .folders(1), .archives(2)])
        #expect(multiSnap.actions == [
            .checksum([zipFile.url, tarFile.url]),
            .revealInFinder([subFolder.url, zipFile.url, tarFile.url]),
        ])
    }

    @Test("Derives Archive overview, single Entry, Nested Archive, encrypted/unlocked, and multi-Entry modes")
    func archiveInspectorModes() {
        let regularEntry = ArchiveEntry(
            path: "docs/readme.md",
            name: "readme.md",
            isDirectory: false,
            uncompressedSize: 1000,
            compressedSize: 400,
            modifiedDate: Date(timeIntervalSince1970: 1_700_000_000),
            isEncrypted: true
        )
        let nestedEntry = ArchiveEntry(
            path: "inner/bundle.7z",
            name: "bundle.7z",
            isDirectory: false,
            uncompressedSize: 5000,
            compressedSize: 2500,
            modifiedDate: nil,
            isEncrypted: false
        )
        let folderEntry = ArchiveEntry(
            path: "docs",
            name: "docs",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            isEncrypted: false,
            children: [regularEntry]
        )

        let editableContents = makeSampleArchive(format: .zip, entries: [folderEntry, nestedEntry])
        let readOnlyContents = makeSampleArchive(format: .tarZst, entries: [folderEntry, nestedEntry])

        // 4. Archive overview (locked vs unlocked, Editable vs Read-Only)
        let lockedOverview = BrowserInspectorModel.archiveSnapshot(
            contents: editableContents,
            selectedEntries: [],
            overallStatistics: nil,
            archiveFileSize: 3000,
            archiveModifiedDate: Date(timeIntervalSince1970: 1_700_000_000),
            isSessionUnlocked: false
        )
        #expect(lockedOverview.header == .archiveDetails)
        #expect(lockedOverview.hero == .archiveFormat(.zip))
        #expect(lockedOverview.pills == [.editable, .encrypted])
        #expect(lockedOverview.actions == [.checksum([editableContents.url])])

        let unlockedReadOnlyOverview = BrowserInspectorModel.archiveSnapshot(
            contents: readOnlyContents,
            selectedEntries: [],
            overallStatistics: nil,
            archiveFileSize: 3000,
            archiveModifiedDate: nil,
            isSessionUnlocked: true
        )
        #expect(unlockedReadOnlyOverview.pills == [.readOnly, .unlocked])

        // 5a. Single encrypted Entry in Editable Archive -> thumbnail, unlocked pill, ratio 40%, Edit action
        let singleEntrySnap = BrowserInspectorModel.archiveSnapshot(
            contents: editableContents,
            selectedEntries: [regularEntry],
            overallStatistics: nil,
            archiveFileSize: 3000,
            archiveModifiedDate: nil,
            isSessionUnlocked: true
        )
        #expect(singleEntrySnap.header == .entryDetails)
        #expect(singleEntrySnap.hero == .archiveEntryThumbnail(archiveURL: editableContents.url, entry: regularEntry))
        #expect(singleEntrySnap.subtitle == .fileExtension("MD"))
        #expect(singleEntrySnap.pills == [.unlocked])
        #expect(singleEntrySnap.fields.contains(.ratioPercentage(40)))
        #expect(singleEntrySnap.actions == [.editInDefaultApp(regularEntry)])

        // 5b. Single Nested Archive Entry in Read-Only Archive -> format badge hero & subtitle, no Edit action
        let nestedSnap = BrowserInspectorModel.archiveSnapshot(
            contents: readOnlyContents,
            selectedEntries: [nestedEntry],
            overallStatistics: nil,
            archiveFileSize: 3000,
            archiveModifiedDate: nil,
            isSessionUnlocked: false
        )
        #expect(nestedSnap.hero == .archiveFormat(.sevenZip))
        #expect(nestedSnap.subtitle == .archiveFormat(.sevenZip))
        #expect(nestedSnap.actions.isEmpty)

        // 6. Multi-Entry selection -> aggregate counts & sizes
        let multiEntrySnap = BrowserInspectorModel.archiveSnapshot(
            contents: editableContents,
            selectedEntries: [folderEntry, nestedEntry],
            overallStatistics: nil,
            archiveFileSize: 3000,
            archiveModifiedDate: nil,
            isSessionUnlocked: false
        )
        #expect(multiEntrySnap.header == .selectionDetails)
        #expect(multiEntrySnap.hero == .multiSelection)
        #expect(multiEntrySnap.title == .archiveMultiSelection(2))
        #expect(multiEntrySnap.subtitle == .byteCount(6000))
        #expect(multiEntrySnap.fields == [
            .files(2),
            .folders(1),
            .originalSize(6000),
            .compressedSize(2900),
        ])
    }

    @Test("Computes compression ratio percentages and handles zero/missing sizes safely")
    func ratioPercentageCalculation() {
        #expect(BrowserInspectorModel.ratioPercentage(compressed: 250, uncompressed: 1000) == 25)
        #expect(BrowserInspectorModel.ratioPercentage(compressed: 1030, uncompressed: 1000) == 103)
        #expect(BrowserInspectorModel.ratioPercentage(compressed: nil, uncompressed: 1000) == nil)
        #expect(BrowserInspectorModel.ratioPercentage(compressed: 500, uncompressed: 0) == nil)
    }

    @Test("Derives ArchiveInfoSnapshot and LocalItemInfoSnapshot consistently")
    func infoSheetSnapshots() {
        let entry = ArchiveEntry(
            path: "a.txt",
            name: "a.txt",
            isDirectory: false,
            uncompressedSize: 2000,
            compressedSize: 1000,
            modifiedDate: nil,
            isEncrypted: true
        )
        let contents = makeSampleArchive(format: .sevenZip, entries: [entry])
        let stats = contents.overallStatistics(archiveFileSize: 1000)
        let archiveInfo = BrowserInspectorModel.archiveInfoSnapshot(
            contents: contents,
            overallStatistics: stats,
            isSessionUnlocked: true
        )
        #expect(archiveInfo.title == "sample.7z")
        #expect(archiveInfo.modePill == .editable)
        #expect(archiveInfo.isEncrypted == true)
        #expect(archiveInfo.isSessionUnlocked == true)
        #expect(archiveInfo.ratioPercentage == 50)

        let localArchive = LocalFileItem(
            url: URL(fileURLWithPath: "/tmp/backup.tar.zst"),
            name: "backup.tar.zst",
            isDirectory: false,
            archiveFormat: .tarZst,
            fileSize: 4096,
            modifiedDate: nil
        )
        let localInfo = BrowserInspectorModel.localItemInfoSnapshot(for: localArchive)
        #expect(localInfo.title == "backup.tar.zst")
        #expect(localInfo.modePill == .readOnly)
        #expect(localInfo.supportsChecksums == true)
    }
}
