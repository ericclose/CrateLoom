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

    @Test("Rejects empty source list and ignores unrelated URLs")
    func rejectsEmptyAndUnrelatedURLs() throws {
        #expect(throws: ArchiveEngineError.emptySources) {
            _ = try FinderHandoff.makeCompressURL(for: [])
        }

        let unrelated = URL(string: "https://example.com/compress?path=/tmp/a")!
        #expect(FinderHandoff.parseCompressURL(unrelated) == nil)

        let wrongHost = URL(string: "crateloom://open?path=/tmp/a")!
        #expect(FinderHandoff.parseCompressURL(wrongHost) == nil)

        let noPaths = URL(string: "crateloom://compress")!
        #expect(FinderHandoff.parseCompressURL(noPaths) == nil)
    }
}
