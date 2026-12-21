import Foundation
import Testing
@testable import CrateLoomCore

@Suite("IncomingURLRouter")
struct IncomingURLRouterTests {
    @Test("Returns nil for empty URL list")
    func emptyURLsReturnsNil() {
        #expect(IncomingURLRouter.resolve(urls: []) == nil)
        #expect(IncomingURLRouter.resolveDirectFiles(urls: []) == nil)
    }

    @Test("Routes a single non-directory supported Archive to openArchive and multi-item or non-Archive URLs to compressOptions")
    func resolvesDirectFiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-IncomingURLRouter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("sample.zip")
        let txtURL = dir.appendingPathComponent("notes.txt")
        let subDir = dir.appendingPathComponent("folder.zip", isDirectory: true)
        try Data("zip".utf8).write(to: zipURL)
        try Data("txt".utf8).write(to: txtURL)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        #expect(IncomingURLRouter.resolve(urls: [zipURL]) == .openArchive(zipURL))
        #expect(IncomingURLRouter.resolveDirectFiles(urls: [zipURL]) == .openArchive(zipURL))

        // Directory with .zip suffix must not open as an Archive
        if case .compressOptions(let req) = IncomingURLRouter.resolveDirectFiles(urls: [subDir]) {
            #expect(req.sources == [subDir])
        } else {
            Issue.record("Expected compressOptions for directory even with .zip extension")
        }

        // Single non-archive file -> compressOptions
        if case .compressOptions(let req) = IncomingURLRouter.resolve(urls: [txtURL]) {
            #expect(req.sources == [txtURL])
        } else {
            Issue.record("Expected compressOptions for single non-archive file")
        }

        // Multiple files including an archive -> compressOptions
        if case .compressOptions(let req) = IncomingURLRouter.resolve(urls: [zipURL, txtURL]) {
            #expect(req.sources == [zipURL, txtURL])
        } else {
            Issue.record("Expected compressOptions for multi-item selection")
        }
    }

    @Test("Prioritizes the first Finder handoff action over subsequent handoff and direct URLs")
    func prioritizesFirstFinderHandoffAction() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-IncomingHandoff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let archiveA = dir.appendingPathComponent("a.zip")
        let archiveB = dir.appendingPathComponent("b.7z")
        try Data("a".utf8).write(to: archiveA)
        try Data("b".utf8).write(to: archiveB)

        let extractHereURL = try FinderHandoff.makeExtractHereURL(for: [archiveA])
        let openBURL = try FinderHandoff.makeOpenURL(for: archiveB)

        // First handoff wins even when direct URLs and a second handoff URL follow
        let resolved = IncomingURLRouter.resolve(urls: [archiveB, extractHereURL, openBURL])
        #expect(resolved == .extractHere([archiveA]))

        let checksumURL = try FinderHandoff.makeChecksumURL(for: [archiveA], algorithm: .sha256)
        #expect(IncomingURLRouter.resolve(urls: [checksumURL]) == .checksum([archiveA], .sha256))

        let quickZipURL = try FinderHandoff.makeQuickCompressURL(for: [archiveA], format: .zip)
        if case .quickCompress(let request) = IncomingURLRouter.resolve(urls: [quickZipURL]) {
            #expect(request.format == .zip)
            #expect(request.sources == [archiveA])
        } else {
            Issue.record("Expected quickCompress route")
        }
    }
}
