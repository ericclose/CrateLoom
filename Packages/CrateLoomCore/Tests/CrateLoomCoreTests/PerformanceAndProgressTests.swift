import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Performance, In-Process Opening & Streaming Progress Tests")
struct PerformanceAndProgressTests {

    @Test("Opens unencrypted .zip and .tar Archives completely in-process without spawning 7zz and preserves modifiedDate")
    func opensUnencryptedZipAndTarInProcess() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "InProcessOpen")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let folder = tempDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let noteURL = folder.appendingPathComponent("notes.txt")
        try Data("hello crateloom fast open".utf8).write(to: noteURL)

        let buildEngine = ArchiveEngine(sevenZipURL: sevenZip)
        let zipURL = try await buildEngine.compress(
            CompressionRequest(
                sources: [folder],
                destinationDirectory: tempDir,
                archiveName: "sample",
                format: .zip
            )
        )
        let tarURL = try await buildEngine.compress(
            CompressionRequest(
                sources: [folder],
                destinationDirectory: tempDir,
                archiveName: "sample",
                format: .tar
            )
        )

        // Point ArchiveEngine at a nonexistent 7zz path to prove openArchive never spawns 7zz.
        let offlineEngine = ArchiveEngine(sevenZipURL: URL(fileURLWithPath: "/nonexistent/7zz"))

        let zipContents = try await offlineEngine.openArchive(at: zipURL)
        #expect(zipContents.format == .zip)
        let zipNote = zipContents.entry(for: "docs/notes.txt")
        #expect(zipNote != nil)
        #expect(zipNote?.uncompressedSize == 25)
        #expect(zipNote?.modifiedDate != nil)
        #expect(zipContents.entry(for: "docs")?.isDirectory == true)

        let tarContents = try await offlineEngine.openArchive(at: tarURL)
        #expect(tarContents.format == .tar)
        let tarNote = tarContents.entry(for: "docs/notes.txt")
        #expect(tarNote != nil)
        #expect(tarNote?.uncompressedSize == 25)
        #expect(tarNote?.modifiedDate != nil)
    }

    @Test("ArchiveContents builds an O(1) Entry ID index covering nested hierarchies")
    func archiveContentsIndexedEntryLookup() {
        var flatEntries: [ArchiveEntry] = []
        flatEntries.reserveCapacity(1200)
        for dirIndex in 0..<20 {
            for fileIndex in 0..<60 {
                let path = "dir_\(dirIndex)/sub/file_\(fileIndex).txt"
                flatEntries.append(
                    ArchiveEntry(
                        path: path,
                        name: "file_\(fileIndex).txt",
                        isDirectory: false,
                        uncompressedSize: UInt64(fileIndex * 10),
                        compressedSize: UInt64(fileIndex * 5),
                        modifiedDate: nil
                    )
                )
            }
        }

        let tree = EntryTreeBuilder.build(from: flatEntries)
        let url = URL(fileURLWithPath: "/tmp/indexed.zip")
        let contents = ArchiveContents(url: url, format: .zip, rootEntries: tree)

        #expect(contents.entry(for: "dir_0")?.isDirectory == true)
        #expect(contents.entry(for: "dir_19/sub")?.isDirectory == true)
        #expect(contents.entry(for: "dir_19/sub/file_59.txt")?.uncompressedSize == 590)
        #expect(contents.entry(for: "dir_10/sub/file_0.txt")?.name == "file_0.txt")
        #expect(contents.entry(for: "nonexistent/file.txt") == nil)

        let copy = ArchiveContents(url: url, format: .zip, rootEntries: tree)
        #expect(contents == copy)
    }

    @Test("Streams progress updates for .tar.zst and .zst compression and compressed TAR integrity tests")
    func streamsProgressForZstdAndCompressedTar() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let zstd = try TestSupport.locateZstd()
        let tempDir = try TestSupport.makeTempDir(prefix: "StreamProgress")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let payloadDir = tempDir.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        let dataFile = payloadDir.appendingPathComponent("sample.txt")
        let content = String(repeating: "CrateLoom streaming progress test line.\n", count: 4000)
        try Data(content.utf8).write(to: dataFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZip, zstdURL: zstd)

        // 1. .tar.zst compression progress
        let tarZstUpdates = ProgressCollector()
        let tarZstURL = try await engine.compress(
            CompressionRequest(
                sources: [payloadDir],
                destinationDirectory: tempDir,
                archiveName: "streamed",
                format: .tarZst
            ),
            onProgress: { tarZstUpdates.append($0) }
        )
        let tarZstProgress = tarZstUpdates.snapshot()
        #expect(!tarZstProgress.isEmpty)
        #expect(tarZstProgress.last?.percentage == 100)

        // 2. .zst single-file compression progress
        let zstUpdates = ProgressCollector()
        let zstURL = try await engine.compress(
            CompressionRequest(
                sources: [dataFile],
                destinationDirectory: tempDir,
                archiveName: "sample.txt",
                format: .zst
            ),
            onProgress: { zstUpdates.append($0) }
        )
        #expect(FileManager.default.fileExists(atPath: zstURL.path))
        let zstProgress = zstUpdates.snapshot()
        #expect(!zstProgress.isEmpty)
        #expect(zstProgress.last?.percentage == 100)
        #expect(zstProgress.contains { $0.currentEntry == "sample.txt" })

        // 3. Compressed TAR (.tar.zst and .tar.gz) integrity test progress
        let tarZstTestUpdates = ProgressCollector()
        let tarZstResult = try await engine.testArchive(at: tarZstURL) {
            tarZstTestUpdates.append($0)
        }
        #expect(tarZstResult.passed)
        #expect(tarZstResult.verifiedEntryCount >= 1)
        let testProgress = tarZstTestUpdates.snapshot()
        #expect(testProgress.count >= 2)
        #expect(testProgress.last?.percentage == 100)
        #expect(testProgress.contains { $0.currentEntry?.contains("sample.txt") == true })

        let tarGzURL = try await engine.compress(
            CompressionRequest(
                sources: [payloadDir],
                destinationDirectory: tempDir,
                archiveName: "streamed-gz",
                format: .tarGz
            )
        )
        let tarGzTestUpdates = ProgressCollector()
        let tarGzResult = try await engine.testArchive(at: tarGzURL) {
            tarGzTestUpdates.append($0)
        }
        #expect(tarGzResult.passed)
        #expect(tarGzTestUpdates.snapshot().last?.percentage == 100)

        // 4. Single-pass ArchiveSession.extractAll on compressed TAR without pre-calling session.open()
        let extractDest = tempDir.appendingPathComponent("extracted", isDirectory: true)
        let session = ArchiveSession(archiveURL: tarZstURL, engine: engine)
        let extractUpdates = ProgressCollector()
        let extracted = try await session.extractAll(
            to: extractDest,
            strategy: .smart,
            onProgress: { extractUpdates.append($0) }
        )
        await session.close()
        #expect(extracted.count == 1)
        let extractedFile = extractDest.appendingPathComponent("payload/sample.txt")
        #expect(FileManager.default.fileExists(atPath: extractedFile.path))
        #expect(extractUpdates.snapshot().last?.percentage == 100)
    }

    @Test("ZstdProgressTracker parses incremental percentages and ignores final compression-ratio lines")
    func zstdProgressTrackerParsing() {
        let updates = ProgressCollector()
        let tracker = ZstdProgressTracker(entryName: "backup.bin") {
            updates.append($0)
        }

        tracker.consume("\rRead:     0   B /  16.0 MiB ==>  0%\r")
        tracker.consume("Read:  4.00 MiB /  16.0 MiB ==> 25%\r")
        tracker.consume("Read:  4.00 MiB /  16.0 MiB ==> 25%\r") // duplicate should be ignored
        tracker.consume("Read: 12.00 MiB /  16.0 MiB ==> 75%\r")
        // Final summary line contains a compression ratio (12.34%) which must NOT regress progress.
        tracker.consume("/tmp/backup.bin : 12.34%   ( 16.0 MiB =>  1.97 MiB, /tmp/backup.bin.zst) \n")
        tracker.finish()

        let percentages = updates.snapshot().map(\.percentage)
        #expect(percentages == [0, 25, 75, 100])
        #expect(updates.snapshot().allSatisfy { $0.currentEntry == "backup.bin" })
    }

    @Test("SevenZipProgressTracker isolates concurrent stdout and stderr streams and parses T entries")
    func sevenZipProgressTrackerMultiStreamIsolation() {
        let updates = ProgressCollector()
        let tracker = SevenZipProgressTracker { updates.append($0) }

        // Interleave partial chunks across streamID 0 (stdout) and streamID 1 (stderr).
        tracker.consume("T docs/", streamID: 0)
        tracker.consume(" 4", streamID: 1)
        tracker.consume("readme.md\n", streamID: 0)
        tracker.consume("2%\u{08}", streamID: 1)
        tracker.finish()

        let snapshot = updates.snapshot()
        #expect(snapshot.contains { $0.currentEntry == "docs/readme.md" })
        #expect(snapshot.contains { $0.percentage == 42 })
        #expect(snapshot.last?.percentage == 100)
    }
}

private final class ProgressCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [OperationProgress] = []

    func append(_ progress: OperationProgress) {
        lock.lock()
        items.append(progress)
        lock.unlock()
    }

    func snapshot() -> [OperationProgress] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
