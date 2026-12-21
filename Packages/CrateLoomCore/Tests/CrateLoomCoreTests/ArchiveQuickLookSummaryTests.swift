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

        // 2. Content-only encrypted .7z (-mhe=off) -> headers are NOT encrypted, lists Entries in-process with isEncrypted == true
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
        guard case .loaded(let contentOnlySummary) = contentOnlyState else {
            Issue.record("Expected in-process .loaded for -mhe=off .7z with engine: nil, got \(contentOnlyState)")
            return
        }
        #expect(contentOnlySummary.hasEncryptedEntries == true)
        #expect(contentOnlySummary.entries.contains { $0.path == "secret.txt" && $0.isEncrypted && $0.uncompressedSize == 50 })

        // 3. Normal unencrypted .7z (multi-file nested folder triggering LZMA-compressed kEncodedHeader) -> .loaded in-process
        let multiDir = fixture.appendingPathComponent("sevenzip-tree", isDirectory: true)
        let subDir = multiDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        for i in 1...12 {
            try Data("file payload number \(i) for 7z encoded header".utf8)
                .write(to: subDir.appendingPathComponent("note-\(i).txt"))
        }
        let normalSevenZipURL = try await engine.compress(
            CompressionRequest(
                sources: [multiDir],
                destinationDirectory: fixture,
                archiveName: "normal",
                format: .sevenZip
            )
        )
        #expect(InProcessSevenZipInspector.isHeaderEncrypted(at: normalSevenZipURL) == false)
        let normalState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: normalSevenZipURL, engine: nil)
        guard case .loaded(let normalSummary) = normalState else {
            Issue.record("Expected in-process .loaded for unencrypted .7z with engine: nil, got \(normalState)")
            return
        }
        #expect(normalSummary.format == .sevenZip)
        #expect(normalSummary.hasEncryptedEntries == false)
        #expect(normalSummary.fileCount == 12)
        #expect(normalSummary.entries.contains { $0.path == "sevenzip-tree/docs/note-1.txt" })
        #expect(normalSummary.entries.contains { $0.path == "sevenzip-tree/docs/note-12.txt" })
    }

    @Test("Inspects ZIP64 Archives in-process with engine: nil including 64-bit sizes")
    func inspectsZip64InProcessWithEngineNil() async throws {
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-Zip64")
        defer { try? FileManager.default.removeItem(at: fixture) }

        func appendLE16(_ data: inout Data, _ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE32(_ data: inout Data, _ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE64(_ data: inout Data, _ value: UInt64) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        // Build a synthetic ZIP64 with a 5 GB uncompressed / 1 GB compressed Central Directory entry.
        var zip = Data()
        let cdOffset = UInt64(zip.count)

        let entryName = Data("videos/4k-master.mov".utf8)
        var zip64Extra = Data()
        appendLE16(&zip64Extra, 0x0001) // ZIP64 Extended Information Extra Field
        appendLE16(&zip64Extra, 16)     // 8-byte uncompressed + 8-byte compressed
        appendLE64(&zip64Extra, 5_000_000_000)
        appendLE64(&zip64Extra, 1_000_000_000)

        var cd = Data()
        appendLE32(&cd, 0x02014b50) // Central Directory File Header signature
        appendLE16(&cd, 45)         // version made by
        appendLE16(&cd, 45)         // version needed (4.5 for ZIP64)
        appendLE16(&cd, 0x0800)     // UTF-8 flag
        appendLE16(&cd, 0)          // method: Store
        appendLE16(&cd, 0)          // mod time
        appendLE16(&cd, 0)          // mod date
        appendLE32(&cd, 0)          // CRC-32
        appendLE32(&cd, 0xFFFF_FFFF) // 32-bit compressed size sentinel
        appendLE32(&cd, 0xFFFF_FFFF) // 32-bit uncompressed size sentinel
        appendLE16(&cd, UInt16(entryName.count))
        appendLE16(&cd, UInt16(zip64Extra.count))
        appendLE16(&cd, 0)          // comment len
        appendLE16(&cd, 0)          // disk number
        appendLE16(&cd, 0)          // internal attrs
        appendLE32(&cd, 0)          // external attrs
        appendLE32(&cd, 0)          // local header offset
        cd.append(entryName)
        cd.append(zip64Extra)

        let cdSize = UInt64(cd.count)
        zip.append(cd)

        let zip64EOCDOffset = UInt64(zip.count)
        appendLE32(&zip, 0x06064b50) // ZIP64 EOCD signature
        appendLE64(&zip, 44)         // size of remaining ZIP64 EOCD record
        appendLE16(&zip, 45)
        appendLE16(&zip, 45)
        appendLE32(&zip, 0)
        appendLE32(&zip, 0)
        appendLE64(&zip, 1)          // entries on this disk
        appendLE64(&zip, 1)          // total entries
        appendLE64(&zip, cdSize)
        appendLE64(&zip, cdOffset)

        // ZIP64 EOCD Locator (20 bytes)
        appendLE32(&zip, 0x07064b50)
        appendLE32(&zip, 0)
        appendLE64(&zip, zip64EOCDOffset)
        appendLE32(&zip, 1)

        // Classic EOCD (22 bytes) with ZIP64 sentinels
        appendLE32(&zip, 0x06054b50)
        appendLE16(&zip, 0)
        appendLE16(&zip, 0)
        appendLE16(&zip, 0xFFFF)
        appendLE16(&zip, 0xFFFF)
        appendLE32(&zip, 0xFFFF_FFFF)
        appendLE32(&zip, 0xFFFF_FFFF)
        appendLE16(&zip, 0)

        let zip64URL = fixture.appendingPathComponent("huge-video.zip")
        try zip.write(to: zip64URL)

        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: zip64URL, engine: nil)
        guard case .loaded(let summary) = state else {
            Issue.record("Expected in-process .loaded for ZIP64, got \(state)")
            return
        }
        #expect(summary.fileCount == 1)
        #expect(summary.uncompressedSize == 5_000_000_000)
        #expect(summary.entries.contains { $0.path == "videos/4k-master.mov" && $0.uncompressedSize == 5_000_000_000 })
    }

    @Test("Inspects RAR5 and RAR4 Archives (normal, Header-Encrypted, and malformed) in-process with engine: nil")
    func inspectsRar5AndRar4InProcessIncludingHeaderEncryption() async throws {
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-RAR")
        defer { try? FileManager.default.removeItem(at: fixture) }

        func encodeVInt(_ value: UInt64) -> Data {
            var v = value
            var out = Data()
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                out.append(byte)
            } while v != 0
            return out
        }

        func makeRar5Block(type: UInt64, flags: UInt64 = 0, dataSize: UInt64? = nil, body: Data = Data()) -> Data {
            var headerBody = Data()
            headerBody.append(encodeVInt(type))
            var effectiveFlags = flags
            if dataSize != nil { effectiveFlags |= 0x0002 }
            headerBody.append(encodeVInt(effectiveFlags))
            if let dataSize {
                headerBody.append(encodeVInt(dataSize))
            }
            headerBody.append(body)

            var block = Data([0, 0, 0, 0]) // CRC32 placeholder
            block.append(encodeVInt(UInt64(headerBody.count)))
            block.append(headerBody)
            return block
        }

        // 1. Unencrypted RAR5 with 1 directory and 1 file
        var rar5 = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
        rar5.append(makeRar5Block(type: 1, body: encodeVInt(0))) // Main header

        var dirBody = Data()
        dirBody.append(encodeVInt(0x0001)) // fileFlags: directory
        dirBody.append(encodeVInt(0))      // unpackedSize
        dirBody.append(encodeVInt(0))      // attributes
        dirBody.append(encodeVInt(0))      // compressionInfo
        dirBody.append(encodeVInt(0))      // hostOS
        let dirName = Data("docs".utf8)
        dirBody.append(encodeVInt(UInt64(dirName.count)))
        dirBody.append(dirName)
        rar5.append(makeRar5Block(type: 2, body: dirBody))

        var fileBody = Data()
        fileBody.append(encodeVInt(0))     // fileFlags: regular file
        fileBody.append(encodeVInt(42))    // unpackedSize = 42
        fileBody.append(encodeVInt(0))     // attributes
        fileBody.append(encodeVInt(0))     // compressionInfo
        fileBody.append(encodeVInt(0))     // hostOS
        let fileName = Data("docs/readme.txt".utf8)
        fileBody.append(encodeVInt(UInt64(fileName.count)))
        fileBody.append(fileName)
        let packedPayload = Data(repeating: 0xAA, count: 16)
        rar5.append(makeRar5Block(type: 2, dataSize: UInt64(packedPayload.count), body: fileBody))
        rar5.append(packedPayload)
        rar5.append(makeRar5Block(type: 5, body: encodeVInt(0))) // End of archive

        let rar5URL = fixture.appendingPathComponent("sample-v5.rar")
        try rar5.write(to: rar5URL)

        let rar5State = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: rar5URL, engine: nil)
        guard case .loaded(let rar5Summary) = rar5State else {
            Issue.record("Expected in-process .loaded for RAR5, got \(rar5State)")
            return
        }
        #expect(rar5Summary.format == .rar)
        #expect(rar5Summary.fileCount == 1)
        #expect(rar5Summary.folderCount == 1)
        #expect(rar5Summary.uncompressedSize == 42)
        #expect(rar5Summary.entries.contains { $0.path == "docs/readme.txt" && $0.uncompressedSize == 42 })

        // 2. Header-Encrypted RAR5 (Archive Encryption Header type == 4)
        var rar5Encrypted = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
        rar5Encrypted.append(makeRar5Block(type: 4, body: encodeVInt(0)))
        let rar5EncURL = fixture.appendingPathComponent("locked-v5.rar")
        try rar5Encrypted.write(to: rar5EncURL)

        let rar5EncState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: rar5EncURL, engine: nil)
        guard case .lockedHeaderEncrypted(let encName, let encFormat, _) = rar5EncState else {
            Issue.record("Expected .lockedHeaderEncrypted for RAR5 type 4, got \(rar5EncState)")
            return
        }
        #expect(encName == "locked-v5.rar")
        #expect(encFormat == .rar)

        // 3. Unencrypted RAR4
        func appendLE16(_ data: inout Data, _ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE32(_ data: inout Data, _ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        var rar4 = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
        // Main header (0x73), 13 bytes
        appendLE16(&rar4, 0)      // CRC
        rar4.append(0x73)         // HEAD_TYPE = MAIN
        appendLE16(&rar4, 0x0000) // flags
        appendLE16(&rar4, 13)     // head size
        rar4.append(Data(repeating: 0, count: 6))

        // File header (0x74)
        let rar4Name = Data("legacy/hello.txt".utf8)
        let rar4HeadSize = UInt16(32 + rar4Name.count)
        appendLE16(&rar4, 0)            // CRC
        rar4.append(0x74)               // HEAD_TYPE = FILE
        appendLE16(&rar4, 0x8000)       // LONG_BLOCK
        appendLE16(&rar4, rar4HeadSize) // head size
        appendLE32(&rar4, 5)            // packSize
        appendLE32(&rar4, 128)          // unpSize
        rar4.append(0)                  // hostOS
        appendLE32(&rar4, 0)            // fileCRC
        appendLE32(&rar4, 0)            // dosTime
        rar4.append(29)                 // unpVer
        rar4.append(0x30)               // method
        appendLE16(&rar4, UInt16(rar4Name.count))
        appendLE32(&rar4, 0)            // fileAttrs
        rar4.append(rar4Name)
        rar4.append(Data(repeating: 0x01, count: 5)) // packed payload

        // End header (0x7B), 7 bytes
        appendLE16(&rar4, 0)
        rar4.append(0x7B)
        appendLE16(&rar4, 0)
        appendLE16(&rar4, 7)

        let rar4URL = fixture.appendingPathComponent("sample-v4.rar")
        try rar4.write(to: rar4URL)

        let rar4State = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: rar4URL, engine: nil)
        guard case .loaded(let rar4Summary) = rar4State else {
            Issue.record("Expected in-process .loaded for RAR4, got \(rar4State)")
            return
        }
        #expect(rar4Summary.fileCount == 1)
        #expect(rar4Summary.uncompressedSize == 128)
        #expect(rar4Summary.entries.contains { $0.path == "legacy/hello.txt" && $0.uncompressedSize == 128 })

        // 4. Header-Encrypted RAR4 (MHD_PASSWORD = 0x0080)
        var rar4Enc = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
        appendLE16(&rar4Enc, 0)
        rar4Enc.append(0x73)
        appendLE16(&rar4Enc, 0x0080)
        appendLE16(&rar4Enc, 13)
        rar4Enc.append(Data(repeating: 0, count: 6))
        let rar4EncURL = fixture.appendingPathComponent("locked-v4.rar")
        try rar4Enc.write(to: rar4EncURL)

        let rar4EncState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: rar4EncURL, engine: nil)
        guard case .lockedHeaderEncrypted = rar4EncState else {
            Issue.record("Expected .lockedHeaderEncrypted for RAR4 MHD_PASSWORD, got \(rar4EncState)")
            return
        }

        // 5. Malformed RAR falls back gracefully without crashing
        let badRarURL = fixture.appendingPathComponent("corrupt.rar")
        try Data([0x52, 0x61, 0x72, 0x21, 0x00, 0x00]).write(to: badRarURL)
        let badRarState = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: badRarURL, engine: nil)
        guard case .openInAppFallback = badRarState else {
            Issue.record("Expected .openInAppFallback for corrupt RAR, got \(badRarState)")
            return
        }
    }

    @Test("Inspects .tar.gz, .tar.bz2, .tar.xz, and .tar.zst completely in-process with streaming early-stop budget")
    func inspectsCompressedTarFormatsInProcessWithStreamingBudget() async throws {
        let engine = ArchiveEngine(
            sevenZipURL: try TestSupport.locateSevenZip(),
            zstdURL: try TestSupport.locateZstd()
        )
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-CompressedTar")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let srcDir = fixture.appendingPathComponent("pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        for idx in 1...12 {
            try Data("streaming compressed tar payload #\(idx)\n".utf8)
                .write(to: srcDir.appendingPathComponent(String(format: "file-%02d.txt", idx)))
        }

        let formatPairs: [(CompressionFormat, ArchiveFormat)] = [
            (.tarGz, .tarGz),
            (.tarBz2, .tarBz2),
            (.tarXz, .tarXz),
            (.tarZst, .tarZst),
        ]
        for (compressionFormat, expectedFormat) in formatPairs {
            let archiveURL = try await engine.compress(
                CompressionRequest(
                    sources: [srcDir],
                    destinationDirectory: fixture,
                    archiveName: "archive-\(expectedFormat.rawValue)",
                    format: compressionFormat
                )
            )

            // Full in-process inspection with engine: nil
            let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: archiveURL, engine: nil)
            guard case .loaded(let summary) = state else {
                Issue.record("Expected in-process .loaded for \(expectedFormat.rawValue), got \(state)")
                return
            }
            #expect(summary.format == expectedFormat)
            #expect(summary.fileCount == 12)
            #expect(summary.isPartialPreview == false)
            #expect(summary.entries.contains { $0.path == "pkg/file-01.txt" })
            #expect(summary.entries.contains { $0.path == "pkg/file-12.txt" })

            // Streaming early-stop budget test (maxEntries: 5 -> stops early and marks isPartialPreview == true)
            let partialState = try await ArchiveQuickLookSummaryBuilder.inspect(
                archiveURL: archiveURL,
                engine: nil,
                maxEntries: 5
            )
            guard case .loaded(let partialSummary) = partialState else {
                Issue.record("Expected partial .loaded for \(expectedFormat.rawValue), got \(partialState)")
                return
            }
            #expect(partialSummary.entries.count == 5)
            #expect(partialSummary.isPartialPreview == true)
        }
    }

    @Test("Drains trailing decompressed output beyond 64 KB chunk boundary and rejects corrupt/overflow inputs")
    func drainsLargeCompressedTarOutputAndRejectsMalformedInputs() async throws {
        let engine = ArchiveEngine(
            sevenZipURL: try TestSupport.locateSevenZip(),
            zstdURL: try TestSupport.locateZstd()
        )
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-QL-Hardening")
        defer { try? FileManager.default.removeItem(at: fixture) }

        // 1. Highly compressible TAR (> 160 KB uncompressed, < 4 KB compressed) ensures gzip/bzip2/xz/zstd
        //    all drain buffered output beyond the 64 KB chunk boundary so the final Entry is never dropped.
        let drainDir = fixture.appendingPathComponent("drain", isDirectory: true)
        try FileManager.default.createDirectory(at: drainDir, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 160 * 1024).write(to: drainDir.appendingPathComponent("01-big-zeros.bin"))
        try Data("tail marker".utf8).write(to: drainDir.appendingPathComponent("02-tail-entry.txt"))

        for (compFmt, expectedFmt) in [
            (CompressionFormat.tarGz, ArchiveFormat.tarGz),
            (CompressionFormat.tarBz2, ArchiveFormat.tarBz2),
            (CompressionFormat.tarXz, ArchiveFormat.tarXz),
            (CompressionFormat.tarZst, ArchiveFormat.tarZst),
        ] {
            let url = try await engine.compress(
                CompressionRequest(
                    sources: [drainDir],
                    destinationDirectory: fixture,
                    archiveName: "drain-\(expectedFmt.rawValue)",
                    format: compFmt
                )
            )
            let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: url, engine: nil)
            guard case .loaded(let summary) = state else {
                Issue.record("Expected .loaded for >64KB uncompressed \(expectedFmt.rawValue), got \(state)")
                return
            }
            #expect(summary.isPartialPreview == false)
            #expect(summary.entries.contains { $0.path == "drain/01-big-zeros.bin" && $0.uncompressedSize == 160 * 1024 })
            #expect(summary.entries.contains { $0.path == "drain/02-tail-entry.txt" && $0.uncompressedSize == 11 })
        }

        // 2. Corrupt compressed TAR files must return .openInAppFallback cleanly (never false .loaded)
        for ext in ["tar.gz", "tar.bz2", "tar.xz", "tar.zst"] {
            let badURL = fixture.appendingPathComponent("corrupt.\(ext)")
            try Data([0x1F, 0x8B, 0x08, 0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0xFF, 0xFF]).write(to: badURL)
            let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: badURL, engine: nil)
            guard case .openInAppFallback = state else {
                Issue.record("Expected .openInAppFallback for corrupt .\(ext), got \(state)")
                return
            }
        }

        // 3. Crafted ZIP64 with zip64EOCDOffset = UInt64.max - 10 must not overflow/crash
        func appendLE16(_ data: inout Data, _ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE32(_ data: inout Data, _ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE64(_ data: inout Data, _ value: UInt64) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        var craftedZip64 = Data()
        appendLE32(&craftedZip64, 0x07064b50) // ZIP64 EOCD Locator
        appendLE32(&craftedZip64, 0)
        appendLE64(&craftedZip64, UInt64.max - 10) // Overflowing offset
        appendLE32(&craftedZip64, 1)
        appendLE32(&craftedZip64, 0x06054b50) // Classic EOCD
        appendLE16(&craftedZip64, 0)
        appendLE16(&craftedZip64, 0)
        appendLE16(&craftedZip64, 0xFFFF)
        appendLE16(&craftedZip64, 0xFFFF)
        appendLE32(&craftedZip64, 0xFFFF_FFFF)
        appendLE32(&craftedZip64, 0xFFFF_FFFF)
        appendLE16(&craftedZip64, 0)
        let badZip64URL = fixture.appendingPathComponent("overflow-zip64.zip")
        try craftedZip64.write(to: badZip64URL)
        let badZip64State = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: badZip64URL, engine: nil)
        guard case .openInAppFallback = badZip64State else {
            Issue.record("Expected .openInAppFallback for overflowing ZIP64, got \(badZip64State)")
            return
        }
    }

    @Test("Extracts single Entry from compressed TAR (.tar.zst / .tar.gz) via early-stop streaming without scanning to EOF")
    func extractsSingleEntryFromCompressedTarStreamingEarlyStop() async throws {
        let engine = ArchiveEngine(
            sevenZipURL: try TestSupport.locateSevenZip(),
            zstdURL: try TestSupport.locateZstd()
        )
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-EarlyStop-Extract")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let srcDir = fixture.appendingPathComponent("rom", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let targetContent = Data("quick-preview-target-content\n".utf8)
        try targetContent.write(to: srcDir.appendingPathComponent("00-readme.txt"))
        try Data(repeating: 0x55, count: 512 * 1024).write(to: srcDir.appendingPathComponent("99-large-blob.bin"))

        for compFmt in [CompressionFormat.tarZst, CompressionFormat.tarGz] {
            let archiveURL = try await engine.compress(
                CompressionRequest(
                    sources: [srcDir],
                    destinationDirectory: fixture,
                    archiveName: "bundle-\(compFmt.rawValue)",
                    format: compFmt
                )
            )
            let outDir = fixture.appendingPathComponent("out-\(compFmt.rawValue)", isDirectory: true)
            let extractedURL = try await engine.extractSingleEntry(
                "rom/00-readme.txt",
                from: archiveURL,
                to: outDir
            )
            #expect(try Data(contentsOf: extractedURL) == targetContent)
            // Verify trailing file was NOT extracted
            #expect(!FileManager.default.fileExists(atPath: outDir.appendingPathComponent("rom/99-large-blob.bin").path))
        }
    }

    @Test("Builds sorted folder-first Quick Look tree and expands visible rows")
    func buildsQuickLookEntryTreeAndVisibleRows() {
        let entries = [
            QuickLookEntry(path: "z-file.txt", name: "z-file.txt", isDirectory: false, uncompressedSize: 120, isEncrypted: false),
            QuickLookEntry(path: "docs/guide/intro.md", name: "intro.md", isDirectory: false, uncompressedSize: 450, isEncrypted: true),
            QuickLookEntry(path: "a-file.txt", name: "a-file.txt", isDirectory: false, uncompressedSize: 80, isEncrypted: false),
            QuickLookEntry(path: "assets", name: "assets", isDirectory: true, uncompressedSize: 0, isEncrypted: false),
        ]

        let tree = QuickLookTreeBuilder.build(from: entries)
        #expect(tree.map(\.name) == ["assets", "docs", "a-file.txt", "z-file.txt"])
        #expect(tree[0].isDirectory == true)
        #expect(tree[0].hasChildren == false)
        #expect(tree[1].isDirectory == true)
        #expect(tree[1].hasChildren == true)
        #expect(tree[1].children.map(\.name) == ["guide"])
        #expect(tree[1].children[0].children.map(\.name) == ["intro.md"])
        #expect(tree[1].children[0].children[0].isEncrypted == true)

        let collapsed = QuickLookTreeBuilder.visibleRows(from: tree, expandedPaths: [])
        #expect(collapsed.map(\.node.path) == ["assets", "docs", "a-file.txt", "z-file.txt"])
        #expect(collapsed.allSatisfy { $0.depth == 0 })

        let expanded = QuickLookTreeBuilder.visibleRows(from: tree, expandedPaths: ["docs", "docs/guide"])
        #expect(expanded.map(\.node.path) == ["assets", "docs", "docs/guide", "docs/guide/intro.md", "a-file.txt", "z-file.txt"])
        #expect(expanded.map(\.depth) == [0, 0, 1, 2, 0, 0])
    }
}
