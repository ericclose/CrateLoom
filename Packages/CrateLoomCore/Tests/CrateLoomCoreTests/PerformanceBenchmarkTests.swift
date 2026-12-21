import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Hot-Path Performance Benchmarks")
struct PerformanceBenchmarkTests {
    @Test("Measures SevenZipListingParser, QuickLookSummaryBuilder, BrowserListingEngine, InProcessZipReader, InProcessZipRenamer, and EditWorkspace streaming digest")
    func hotPathBenchmarks() async throws {
        let clock = ContinuousClock()

        // 1. SevenZipListingParser on 10,000 entries with timestamps.
        var sltLines = ["----------"]
        sltLines.reserveCapacity(80_005)
        for idx in 0..<10_000 {
            sltLines.append("Path = folder_\(idx % 50)/sub_\(idx % 20)/file_\(idx).txt")
            sltLines.append("Folder = -")
            sltLines.append("Size = \(1024 + idx)")
            sltLines.append("Packed Size = \(512 + idx)")
            sltLines.append("Modified = 2026-08-21 14:20:\(String(format: "%02d", idx % 60))")
            sltLines.append("Encrypted = -")
            sltLines.append("")
        }
        let sltOutput = sltLines.joined(separator: "\n")
        var parsedEntries: [ArchiveEntry] = []
        let tParse = clock.measure {
            parsedEntries = SevenZipListingParser.parse(sltOutput)
        }
        #expect(parsedEntries.count == 10_000)

        // 2. Build 20,000-entry ArchiveContents for QuickLook summary & listing benchmarks.
        var flatEntries: [ArchiveEntry] = []
        flatEntries.reserveCapacity(20_000)
        for idx in 0..<20_000 {
            let folder = "dir_\(idx % 40)"
            let path = "\(folder)/item_\(idx).txt"
            flatEntries.append(ArchiveEntry(
                path: path,
                name: "item_\(idx).txt",
                isDirectory: false,
                uncompressedSize: UInt64(1000 + idx),
                compressedSize: UInt64(500 + idx),
                modifiedDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(idx))
            ))
        }
        let tree = EntryTreeBuilder.build(from: flatEntries)
        let contents = ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/bench.zip"),
            format: .zip,
            rootEntries: tree
        )

        var summaryCount = 0
        let tQuickLook = clock.measure {
            for _ in 0..<20 {
                let summary = ArchiveQuickLookSummaryBuilder.build(from: contents, maxEntries: 200)
                summaryCount = summary.entries.count
            }
        }
        #expect(summaryCount == 200)

        var derivedCount = 0
        let tListingDefault = clock.measure {
            for _ in 0..<20 {
                let derived = BrowserListingEngine.deriveArchiveListing(
                    contents: contents,
                    directoryPath: "dir_0",
                    searchQuery: "",
                    sortSpec: BrowserSortSpec(),
                    currentSelection: []
                )
                derivedCount = derived.entries.count
            }
        }
        #expect(derivedCount == 500)

        var searchCount = 0
        let tSearch = clock.measure {
            for _ in 0..<10 {
                let derived = BrowserListingEngine.deriveArchiveListing(
                    contents: contents,
                    directoryPath: "",
                    searchQuery: "item_1",
                    sortSpec: BrowserSortSpec(),
                    currentSelection: []
                )
                searchCount = derived.entries.count
            }
        }
        #expect(searchCount > 0)

        var encryptedChecks = 0
        let tEncrypted = clock.measure {
            for _ in 0..<10_000 {
                if !contents.hasEncryptedEntries {
                    encryptedChecks += 1
                }
            }
        }
        #expect(encryptedChecks == 10_000)

        // 3. InProcessZipReader + InProcessZipRenamer + EditWorkspace streaming digest benchmarks.
        let tempDir = try TestSupport.makeTempDir(prefix: "HotPathBench")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zipSrcDir = tempDir.appendingPathComponent("zipsrc", isDirectory: true)
        try FileManager.default.createDirectory(at: zipSrcDir, withIntermediateDirectories: true)
        for idx in 0..<200 {
            let fileURL = zipSrcDir.appendingPathComponent("entry_\(String(format: "%04d", idx)).txt")
            try Data("payload-\(idx)".utf8).write(to: fileURL)
        }
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
        let zipURL = try await engine.compress(
            CompressionRequest(sources: [zipSrcDir], destinationDirectory: tempDir, archiveName: "bench", format: .zip)
        )

        var zipEntryCount = 0
        let tZipRead = clock.measure {
            for _ in 0..<10 {
                if let parsed = InProcessZipReader.readContents(at: zipURL) {
                    zipEntryCount = parsed.overallStatistics().totalEntryCount
                }
            }
        }
        #expect(zipEntryCount >= 200)

        let tempRenameCopy = tempDir.appendingPathComponent("bench_rename.zip")
        try FileManager.default.copyItem(at: zipURL, to: tempRenameCopy)
        var renameOK = false
        let tZipRename = clock.measure {
            renameOK = (try? InProcessZipRenamer.tryRename(
                from: "zipsrc/entry_0199.txt",
                to: "zipsrc/entry_9999.txt",
                sourceArchiveURL: zipURL,
                tempArchiveURL: tempRenameCopy
            )) ?? false
        }
        #expect(renameOK)

        let digestFile = tempDir.appendingPathComponent("digest_2mb.bin")
        try Data(repeating: 0x5A, count: 2 * 1024 * 1024).write(to: digestFile)
        let workspace = EditWorkspace(rootDirectory: tempDir.appendingPathComponent("editws", isDirectory: true))
        defer { workspace.cleanup() }
        workspace.track(entryPath: "digest_2mb.bin", localURL: digestFile) { _ in }
        var digestLen = 0
        let tDigest = clock.measure {
            digestLen = workspace.snapshotDigest(for: "digest_2mb.bin")?.count ?? 0
        }
        #expect(digestLen == 32)

        print("BENCH SevenZipListingParser(10k): \(tParse)")
        print("BENCH QuickLookSummaryBuilder(20k x 20): \(tQuickLook)")
        print("BENCH BrowserListingEngine.defaultSort(500 x 20): \(tListingDefault)")
        print("BENCH BrowserListingEngine.search(20k x 10): \(tSearch)")
        print("BENCH hasEncryptedEntries(20k x 10k): \(tEncrypted)")
        print("BENCH InProcessZipReader(200 x 10): \(tZipRead)")
        print("BENCH InProcessZipRenamer(200, same-len): \(tZipRename)")
        print("BENCH EditWorkspace.snapshotDigest(2MB): \(tDigest)")
    }
}
