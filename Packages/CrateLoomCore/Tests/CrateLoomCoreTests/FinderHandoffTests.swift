import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Finder Handoff Serialization Tests")
struct FinderHandoffTests {
    @Test("Round-trips single and multiple file/folder URLs with spaces and Unicode characters")
    func roundTripsMultipleURLs() throws {
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomFinderHandoff")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let folderURL = tempDir.appendingPathComponent("项目 文档 & Assets", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("report #1 (final).txt")
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try Data("hi".utf8).write(to: fileURL)

        let handoffURL = try FinderHandoff.makeCompressURL(for: [folderURL, fileURL])
        #expect(handoffURL.scheme == FinderHandoff.scheme)
        #expect(handoffURL.host == FinderHandoff.compressHost)

        let parsed = try #require(FinderHandoff.parseCompressURL(handoffURL))
        #expect(parsed.map(\.standardizedFileURL.path) == [
            folderURL.standardizedFileURL.path,
            fileURL.standardizedFileURL.path,
        ])

        let request = try #require(try FinderHandoff.makeCompressionRequest(from: handoffURL))
        #expect(request.sources.count == 2)
        #expect(request.destinationDirectory.standardizedFileURL == tempDir.standardizedFileURL)
        #expect(request.archiveName == tempDir.lastPathComponent)
    }

    @Test("Round-trips Open, Extract Here, Extract to Folder, and Extract To handoff URLs")
    func roundTripsExtractActions() throws {
        let archiveA = URL(fileURLWithPath: "/tmp/归档 1.7z")
        let archiveB = URL(fileURLWithPath: "/tmp/bundle.tar.gz")

        let openURL = try FinderHandoff.makeOpenURL(for: archiveA)
        #expect(openURL.host == FinderHandoff.openHost)
        #expect(FinderHandoff.parseAction(from: openURL) == .open(archiveA))

        let extractHereURL = try FinderHandoff.makeExtractHereURL(for: [archiveA, archiveB])
        #expect(extractHereURL.host == FinderHandoff.extractHereHost)
        #expect(FinderHandoff.parseAction(from: extractHereURL) == .extractHere([archiveA, archiveB]))
        #expect(FinderHandoff.parseCompressURL(extractHereURL) == nil)

        let extractToFolderURL = try FinderHandoff.makeExtractToFolderURL(for: [archiveA, archiveB])
        #expect(extractToFolderURL.host == FinderHandoff.extractToFolderHost)
        #expect(FinderHandoff.parseAction(from: extractToFolderURL) == .extractToFolder([archiveA, archiveB]))

        let extractToURL = try FinderHandoff.makeExtractToURL(for: [archiveA])
        #expect(extractToURL.host == FinderHandoff.extractToHost)
        #expect(FinderHandoff.parseAction(from: extractToURL) == .extractTo([archiveA]))

        let testURL = try FinderHandoff.makeTestURL(for: [archiveA, archiveB])
        #expect(testURL.host == FinderHandoff.testHost)
        #expect(FinderHandoff.parseAction(from: testURL) == .testArchives([archiveA, archiveB]))

        for alg in ChecksumAlgorithm.allCases {
            let checksumURL = try FinderHandoff.makeChecksumURL(for: [archiveA], algorithm: alg)
            #expect(checksumURL.host == FinderHandoff.checksumHost)
            #expect(FinderHandoff.parseAction(from: checksumURL) == .checksum([archiveA], alg))
        }
    }

    @Test("Round-trips Quick Compression URLs for .zip and .7z with collision-safe naming")
    func roundTripsQuickCompressionActions() throws {
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomQuickCompress")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let noteURL = tempDir.appendingPathComponent("notes.md")
        try Data("hello".utf8).write(to: noteURL)
        // Pre-create collision file notes.zip to verify incrementing suffix
        try Data("existing".utf8).write(to: tempDir.appendingPathComponent("notes.zip"))

        #expect(CompressionRequest.suggestedArchiveFilename(for: [noteURL], format: .zip) == "notes.zip")
        #expect(CompressionRequest.suggestedArchiveFilename(for: [noteURL], format: .sevenZip) == "notes.7z")

        let quickZipURL = try FinderHandoff.makeQuickCompressURL(for: [noteURL], format: .zip)
        #expect(quickZipURL.host == FinderHandoff.quickCompressZipHost)
        #expect(FinderHandoff.parseAction(from: quickZipURL) == .quickCompress([noteURL.standardizedFileURL], .zip))

        let zipReq = try #require(try FinderHandoff.makeQuickCompressionRequest(from: quickZipURL))
        #expect(zipReq.format == .zip)
        #expect(zipReq.compressionLevel == .normal)
        #expect(zipReq.excludeMacOSMetadata == true)
        #expect(zipReq.encryption == nil)
        #expect(zipReq.archiveName == "notes (2)")

        let quick7zURL = try FinderHandoff.makeQuickCompressURL(for: [noteURL], format: .sevenZip)
        #expect(quick7zURL.host == FinderHandoff.quickCompressSevenZipHost)
        let sevenZipReq = try #require(try FinderHandoff.makeQuickCompressionRequest(from: quick7zURL))
        #expect(sevenZipReq.format == .sevenZip)
        #expect(sevenZipReq.archiveName == "notes")
    }

    @Test("Detects when all selected URLs are supported Archives")
    func detectsAllSupportedArchives() {
        let zip = URL(fileURLWithPath: "/tmp/a.zip")
        let sevenZip = URL(fileURLWithPath: "/tmp/b.7z")
        let tarGz = URL(fileURLWithPath: "/tmp/c.tar.gz")
        let text = URL(fileURLWithPath: "/tmp/readme.txt")
        let archiveNamedDir = URL(fileURLWithPath: "/tmp/backup.zip", isDirectory: true)

        #expect(FinderHandoff.areAllSupportedArchives([]) == false)
        #expect(FinderHandoff.areAllSupportedArchives([zip, sevenZip, tarGz]) == true)
        #expect(FinderHandoff.areAllSupportedArchives([zip, text]) == false)
        #expect(FinderHandoff.areAllSupportedArchives([archiveNamedDir]) == false)
    }

    @Test("Rejects empty source list and ignores unrelated URLs")
    func rejectsEmptyAndUnrelatedURLs() throws {
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeCompressURL(for: [])
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeQuickCompressURL(for: [], format: .zip)
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeQuickCompressURL(for: [], format: .sevenZip)
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeExtractHereURL(for: [])
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeExtractToFolderURL(for: [])
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeExtractToURL(for: [])
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeTestURL(for: [])
        }
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeChecksumURL(for: [])
        }

        let unrelated = URL(string: "https://example.com/compress?path=/tmp/a")!
        #expect(FinderHandoff.parseAction(from: unrelated) == nil)

        let wrongHost = URL(string: "crateloom://unknown?path=/tmp/a")!
        #expect(FinderHandoff.parseAction(from: wrongHost) == nil)

        let noPaths = URL(string: "crateloom://extract-here")!
        #expect(FinderHandoff.parseAction(from: noPaths) == nil)
    }
}
