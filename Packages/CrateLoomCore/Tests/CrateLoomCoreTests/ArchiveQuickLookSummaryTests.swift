import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Quick Look Summary Builder Tests")
struct ArchiveQuickLookSummaryTests {
    @Test("Builds summary metadata and Entry list for a normal Archive")
    func buildsNormalArchiveSummary() async throws {
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-Normal")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let srcDir = fixture.appendingPathComponent("project", isDirectory: true)
        let subDir = srcDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("hello world".utf8).write(to: srcDir.appendingPathComponent("main.swift"))
        try Data("# README\n".utf8).write(to: subDir.appendingPathComponent("README.md"))

        let request = CompressionRequest(
            sources: [srcDir],
            destinationDirectory: fixture,
            archiveName: "sample",
            format: .zip
        )
        let archiveURL = try await engine.compress(request)

        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: archiveURL, engine: engine)
        guard case .loaded(let summary) = state else {
            Issue.record("Expected .loaded state for unencrypted Archive, got \(state)")
            return
        }

        #expect(summary.archiveName == "sample.zip")
        #expect(summary.format == .zip)
        #expect(summary.isEditable == true)
        #expect(summary.hasEncryptedEntries == false)
        #expect(summary.fileCount == 2)
        #expect(summary.folderCount == 2)
        #expect(summary.totalEntryCount == 4)
        #expect(summary.uncompressedSize == 20)
        #expect(summary.truncatedCount == 0)
        #expect(summary.entries.count == 4)
        #expect(summary.entries.contains { $0.path == "project/main.swift" })
        #expect(summary.entries.contains { $0.path == "project/docs/README.md" })
    }

    @Test("Caps displayed Entries at 200 and reports accurate overflow count for large Archives")
    func capsEntriesAt200WithOverflowCount() {
        let entries: [ArchiveEntry] = (1...235).map { idx in
            ArchiveEntry(
                path: String(format: "files/item-%03d.txt", idx),
                name: String(format: "item-%03d.txt", idx),
                isDirectory: false,
                uncompressedSize: 100,
                compressedSize: 40,
                modifiedDate: nil
            )
        }
        let dir = ArchiveEntry(
            path: "files",
            name: "files",
            isDirectory: true,
            uncompressedSize: 0,
            compressedSize: nil,
            modifiedDate: nil,
            children: entries
        )
        let contents = ArchiveContents(
            url: URL(fileURLWithPath: "/tmp/large.7z"),
            format: .sevenZip,
            rootEntries: [dir]
        )

        let summary = ArchiveQuickLookSummaryBuilder.build(from: contents, archiveFileSize: 10_000)
        #expect(summary.totalEntryCount == 236)
        #expect(summary.fileCount == 235)
        #expect(summary.folderCount == 1)
        #expect(summary.entries.count == 200)
        #expect(summary.truncatedCount == 36)
        #expect(summary.uncompressedSize == 23_500)
        #expect(summary.compressedSize == 9_400)
        #expect(summary.compressionRatioPercentage == 40)
    }

    @Test("Returns locked Header Encryption state without prompting for password")
    func detectsHeaderEncryptedArchive() async throws {
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-Locked")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let secretFile = fixture.appendingPathComponent("secret.txt")
        try Data("top secret payload".utf8).write(to: secretFile)

        let request = CompressionRequest(
            sources: [secretFile],
            destinationDirectory: fixture,
            archiveName: "locked",
            format: .sevenZip,
            encryption: ArchiveEncryption(password: "correct-horse-battery", encryptHeaders: true)
        )
        let archiveURL = try await engine.compress(request)

        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: archiveURL, engine: engine)
        guard case .lockedHeaderEncrypted(let archiveName, let format, let fileSize) = state else {
            Issue.record("Expected .lockedHeaderEncrypted state, got \(state)")
            return
        }

        #expect(archiveName == "locked.7z")
        #expect(format == .sevenZip)
        #expect((fileSize ?? 0) > 0)
    }

    @Test("Resolves 7zz helper from containing app bundle when invoked inside an .appex PlugIn")
    func resolvesSevenZipFromEmbeddedAppex() throws {
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-Bundle")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let appURL = fixture.appendingPathComponent("CrateLoom.app", isDirectory: true)
        let helpersDir = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
        let appexURL = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("PlugIns", isDirectory: true)
            .appendingPathComponent("CrateLoomQuickLook.appex", isDirectory: true)

        try FileManager.default.createDirectory(at: helpersDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appexURL, withIntermediateDirectories: true)

        let fakeSevenZip = helpersDir.appendingPathComponent("7zz")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeSevenZip)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSevenZip.path)

        let resolved = try ArchiveEngine.resolveSevenZipURL(bundleURL: appexURL)
        #expect(resolved.standardizedFileURL == fakeSevenZip.standardizedFileURL)
    }

    @Test("Inspects ZIP Archives completely in-process without spawning 7zz and handles empty/zero-cap edge cases")
    func inspectsZipInProcessAndHandlesEdgeCases() async throws {
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-InProcessZip")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let fileURL = fixture.appendingPathComponent("hello.txt")
        try Data("in-process zip test".utf8).write(to: fileURL)

        let request = CompressionRequest(
            sources: [fileURL],
            destinationDirectory: fixture,
            archiveName: "inprocess",
            format: .zip
        )
        let archiveURL = try await engine.compress(request)

        // Passing engine: nil proves ZIP inspection runs 100% in-process (sandbox-safe).
        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: archiveURL, engine: nil)
        guard case .loaded(let summary) = state else {
            Issue.record("Expected in-process .loaded state for ZIP, got \(state)")
            return
        }
        #expect(summary.totalEntryCount == 1)
        #expect(summary.entries.first?.path == "hello.txt")
        #expect(summary.uncompressedSize == 19)

        // Edge cases: empty Archive and maxEntries == 0
        let emptyContents = ArchiveContents(url: URL(fileURLWithPath: "/tmp/empty.zip"), format: .zip, rootEntries: [])
        let emptySummary = ArchiveQuickLookSummaryBuilder.build(from: emptyContents)
        #expect(emptySummary.totalEntryCount == 0)
        #expect(emptySummary.entries.isEmpty)
        #expect(emptySummary.truncatedCount == 0)

        let zeroCapSummary = ArchiveQuickLookSummaryBuilder.build(
            from: ArchiveContents(
                url: URL(fileURLWithPath: "/tmp/one.zip"),
                format: .zip,
                rootEntries: [
                    ArchiveEntry(path: "a.txt", name: "a.txt", isDirectory: false, uncompressedSize: 10, compressedSize: 10, modifiedDate: nil),
                ]
            ),
            maxEntries: 0
        )
        #expect(zeroCapSummary.entries.isEmpty)
        #expect(zeroCapSummary.truncatedCount == 1)
    }
}
