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

    @Test("Inspects TAR Archives (including long filenames) completely in-process with engine: nil")
    func inspectsTarInProcessIncludingLongFilenames() async throws {
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-InProcessTar")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let rootDir = fixture.appendingPathComponent("tar-project", isDirectory: true)
        let deepDir = rootDir
            .appendingPathComponent("very-long-directory-segment-for-ustar-and-gnu-longname-testing", isDirectory: true)
            .appendingPathComponent("another-deeply-nested-subdirectory-to-exceed-one-hundred-bytes", isDirectory: true)
        try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)

        let shortFile = rootDir.appendingPathComponent("notes.txt")
        let longFile = deepDir.appendingPathComponent("super-long-filename-exceeding-classic-tar-100-byte-limit-example.txt")
        try Data("short payload".utf8).write(to: shortFile)
        try Data("long filename tar payload!!".utf8).write(to: longFile)

        let request = CompressionRequest(
            sources: [rootDir],
            destinationDirectory: fixture,
            archiveName: "bundle",
            format: .tar
        )
        let tarURL = try await engine.compress(request)

        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: tarURL, engine: nil)
        guard case .loaded(let summary) = state else {
            Issue.record("Expected in-process .loaded state for TAR, got \(state)")
            return
        }

        #expect(summary.archiveName == "bundle.tar")
        #expect(summary.format == .tar)
        #expect(summary.isEditable == false)
        #expect(summary.fileCount == 2)
        #expect(summary.uncompressedSize == 40) // 13 + 27
        #expect(summary.entries.contains { $0.path == "tar-project/notes.txt" && !$0.isDirectory && $0.uncompressedSize == 13 })
        #expect(summary.entries.contains {
            $0.path.hasSuffix("super-long-filename-exceeding-classic-tar-100-byte-limit-example.txt")
                && $0.path.count > 120
                && !$0.isDirectory
                && $0.uncompressedSize == 27
        })
    }

    @Test("Parses TAR base-256 sizes, PAX path/size overrides, and rejects invalid TAR data")
    func parsesTarBase256AndPaxRecords() throws {
        // Base-256 12-byte big-endian size: 0x80 followed by 0x0000000000000002_00000000 (8 GiB)
        let base256Bytes = Data([0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00])
        #expect(InProcessTarReader.parseSize(base256Bytes, range: 0..<12) == 8_589_934_592)

        // PAX extended header records
        func paxRecord(_ key: String, _ value: String) -> Data {
            let body = " \(key)=\(value)\n"
            var length = body.utf8.count + 1
            while "\(length)".utf8.count + body.utf8.count != length {
                length = "\(length)".utf8.count + body.utf8.count
            }
            return Data("\(length)\(body)".utf8)
        }
        var paxPayload = Data()
        paxPayload.append(paxRecord("path", "docs/中文-long-name.txt"))
        paxPayload.append(paxRecord("size", "1234567890"))
        let parsedPax = InProcessTarReader.parsePaxRecords(paxPayload)
        #expect(parsedPax["path"] == "docs/中文-long-name.txt")
        #expect(parsedPax["size"] == "1234567890")

        // Malformed PAX records with Int.max or tiny length must fail safely without crashing
        let malformedPax = Data("10 a=b\n9223372036854775807 x=y\n".utf8)
        _ = InProcessTarReader.parsePaxRecords(malformedPax)
        let tinyPax = Data("1 a=b\n".utf8)
        #expect(InProcessTarReader.parsePaxRecords(tinyPax).isEmpty)

        // Malformed 7z kEncodedHeader with huge complex coder stream counts must return false without crashing
        let crafted7z = Data([
            0x17, // kEncodedHeader
            0x07, // kUnpackInfo
            0x0B, // kFolder
            0x01, // numFolders = 1
            0x00, // external = 0
            0x01, // numCoders = 1
            0x11, // isComplex = true, codecIDSize = 1
            0x00, // codecID = [0x00]
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, // inStreams = UInt64.max
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, // outStreams = UInt64.max
        ])
        #expect(InProcessSevenZipInspector.inspectNextHeader(crafted7z) == false)

        // Standard empty 1024-byte zero-block TAR returns empty ArchiveContents; corrupt data returns nil
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-BadTar")
        defer { try? FileManager.default.removeItem(at: fixture) }
        let emptyTar = fixture.appendingPathComponent("empty.tar")
        try Data(repeating: 0x00, count: 1024).write(to: emptyTar)
        let emptyContents = InProcessTarReader.readContents(at: emptyTar)
        #expect(emptyContents?.rootEntries.isEmpty == true)

        let badTar = fixture.appendingPathComponent("broken.tar")
        try Data(repeating: 0xAB, count: 1024).write(to: badTar)
        #expect(InProcessTarReader.readContents(at: badTar) == nil)
    }

    @Test("Detects Header-Encrypted 7z Archives in-process with engine: nil without false positives on unencrypted 7z")
    func detectsHeaderEncryptedSevenZipInProcess() async throws {
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-InProcess7z")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let sampleFile = fixture.appendingPathComponent("secret.txt")
        try Data("confidential content for 7z header encryption test".utf8).write(to: sampleFile)

        // 1. Header-Encrypted .7z (-mhe=on) -> MUST detect .lockedHeaderEncrypted with engine: nil
        let headerEncryptedURL = try await engine.compress(
            CompressionRequest(
                sources: [sampleFile],
                destinationDirectory: fixture,
                archiveName: "header-encrypted",
                format: .sevenZip,
                encryption: ArchiveEncryption(password: "s3cr3t!", encryptHeaders: true)
            )
        )
        let lockedState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: headerEncryptedURL, engine: nil)
        guard case .lockedHeaderEncrypted(let lockedName, let lockedFormat, let lockedSize) = lockedState else {
            Issue.record("Expected in-process .lockedHeaderEncrypted for -mhe=on .7z, got \(lockedState)")
            return
        }
        #expect(lockedName == "header-encrypted.7z")
        #expect(lockedFormat == .sevenZip)
        #expect((lockedSize ?? 0) > 0)

        // 2. Content-only encrypted .7z (-mhe=off) -> headers are NOT encrypted, must NOT false-positive
        let contentOnlyEncryptedURL = try await engine.compress(
            CompressionRequest(
                sources: [sampleFile],
                destinationDirectory: fixture,
                archiveName: "content-encrypted",
                format: .sevenZip,
                encryption: ArchiveEncryption(password: "s3cr3t!", encryptHeaders: false)
            )
        )
        #expect(InProcessSevenZipInspector.isHeaderEncrypted(at: contentOnlyEncryptedURL) == false)
        let contentOnlyState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: contentOnlyEncryptedURL, engine: nil)
        guard case .openInAppFallback = contentOnlyState else {
            Issue.record("Expected .openInAppFallback for -mhe=off .7z with engine: nil, got \(contentOnlyState)")
            return
        }

        // 3. Normal unencrypted .7z (often uses compressed kEncodedHeader) -> must NOT false-positive
        let normalSevenZipURL = try await engine.compress(
            CompressionRequest(
                sources: [sampleFile],
                destinationDirectory: fixture,
                archiveName: "normal",
                format: .sevenZip
            )
        )
        #expect(InProcessSevenZipInspector.isHeaderEncrypted(at: normalSevenZipURL) == false)
        let normalState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: normalSevenZipURL, engine: nil)
        guard case .openInAppFallback = normalState else {
            Issue.record("Expected .openInAppFallback for unencrypted .7z with engine: nil, got \(normalState)")
            return
        }
    }
}
