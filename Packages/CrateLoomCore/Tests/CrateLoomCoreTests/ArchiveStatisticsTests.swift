import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Archive Statistics Tests")
struct ArchiveStatisticsTests {
    @Test("Computes overall and selection statistics including compression ratio")
    func computesOverallAndSelectionStatistics() {
        let fileA = ArchiveEntry(
            path: "docs/guide.md",
            name: "guide.md",
            isDirectory: false,
            uncompressedSize: 2000,
            compressedSize: 500,
            modifiedDate: nil
        )
        let fileB = ArchiveEntry(
            path: "docs/notes.txt",
            name: "notes.txt",
            isDirectory: false,
            uncompressedSize: 1000,
            compressedSize: 500,
            modifiedDate: nil
        )
        let docsDir = ArchiveEntry(
            path: "docs",
            name: "docs",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: [fileA, fileB]
        )
        let topFile = ArchiveEntry(
            path: "README.md",
            name: "README.md",
            isDirectory: false,
            uncompressedSize: 1000,
            compressedSize: 1000,
            modifiedDate: nil
        )

        let contents = ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/Sample.zip"),
            format: .zip,
            rootEntries: [docsDir, topFile]
        )

        let overall = contents.overallStatistics()
        #expect(overall.fileCount == 3)
        #expect(overall.folderCount == 1)
        #expect(overall.totalEntryCount == 4)
        #expect(overall.uncompressedSize == 4000)
        #expect(overall.compressedSize == 2000)
        #expect(overall.compressionRatioPercentage == 50)

        // Selecting a folder accumulates its descendants without double-counting if child is also in set
        let folderSelection = contents.selectionStatistics(for: ["docs", "docs/guide.md"])
        #expect(folderSelection.fileCount == 2)
        #expect(folderSelection.folderCount == 1)
        #expect(folderSelection.uncompressedSize == 3000)
        #expect(folderSelection.compressedSize == 1000)
        #expect(folderSelection.compressionRatioPercentage == 33)

        let emptySelection = contents.selectionStatistics(for: [])
        #expect(emptySelection.totalEntryCount == 0)
        #expect(emptySelection.compressionRatioPercentage == nil)
    }

    @Test("Falls back to on-disk archiveFileSize for solid or tar Archives lacking per-Entry compressed size")
    func fallsBackToArchiveFileSize() {
        let entry = ArchiveEntry(
            path: "data.bin",
            name: "data.bin",
            isDirectory: false,
            uncompressedSize: 10_000,
            compressedSize: nil,
            modifiedDate: nil
        )
        let contents = ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/solid.tar.gz"),
            format: .tarGz,
            rootEntries: [entry]
        )

        let withoutDiskSize = contents.overallStatistics()
        #expect(withoutDiskSize.compressedSize == nil)
        #expect(withoutDiskSize.compressionRatioPercentage == nil)

        let withDiskSize = contents.overallStatistics(archiveFileSize: 2500)
        #expect(withDiskSize.compressedSize == 2500)
        #expect(withDiskSize.compressionRatioPercentage == 25)
    }

    @Test("Handles zero-byte Archives and incompressible >100% ratios safely")
    func handlesZeroByteAndExpandedRatios() {
        let zeroStats = ArchiveStatistics(fileCount: 1, folderCount: 0, uncompressedSize: 0, compressedSize: 20)
        #expect(zeroStats.compressionRatioPercentage == nil)

        let expandedStats = ArchiveStatistics(fileCount: 1, folderCount: 0, uncompressedSize: 100, compressedSize: 112)
        #expect(expandedStats.compressionRatioPercentage == 112)
    }
}
