import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Expanded Format Matrix & Multi-Format Creation")
struct ExpandedFormatsTests {
    @Test("ArchiveFormat detects single-file streams, containers, and split volumes without breaking tar.* detection")
    func formatDetectionMatrix() {
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.tar.gz")) == .tarGz)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.tar.zst")) == .tarZst)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.tar.xz")) == .tarXz)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.tar.bz2")) == .tarBz2)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.gz")) == .gz)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.zst")) == .zst)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.xz")) == .xz)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.bz2")) == .bz2)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.lzma")) == .lzma)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.iso")) == .iso)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.dmg")) == .dmg)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.cab")) == .cab)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.xar")) == .xar)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.pkg")) == .pkg)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.deb")) == .deb)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.rpm")) == .rpm)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.cpio")) == .cpio)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/a.wim")) == .wim)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/archive.7z.001")) == .splitVolume)
        #expect(ArchiveFormat.detect(from: URL(fileURLWithPath: "/tmp/archive.zip.001")) == .splitVolume)

        #expect(ArchiveFormat.gz.isEditable == false)
        #expect(ArchiveFormat.zst.isEditable == false)
        #expect(ArchiveFormat.iso.isEditable == false)
        #expect(ArchiveFormat.splitVolume.isEditable == false)

        #expect(ArchiveFormat.stripArchiveExtension(from: "backup.7z.001") == "backup")
        #expect(ArchiveFormat.stripArchiveExtension(from: "backup.zip.001") == "backup")
        #expect(ArchiveFormat.stripArchiveExtension(from: "dump.sql.zst") == "dump.sql")
    }

    @Test("CompressionFormat capability gating matches specification")
    func compressionFormatCapabilities() throws {
        let dir = try TestSupport.makeTempDir(prefix: "FmtCaps")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileA = dir.appendingPathComponent("a.txt")
        let fileB = dir.appendingPathComponent("b.txt")
        let subDir = dir.appendingPathComponent("folder", isDirectory: true)
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        #expect(CompressionFormat.allCases.count == 11)
        #expect(CompressionFormat.zip.supportsEncryption == true)
        #expect(CompressionFormat.sevenZip.supportsEncryption == true)
        #expect(CompressionFormat.tarGz.supportsEncryption == false)
        #expect(CompressionFormat.tarZst.supportsEncryption == false)
        #expect(CompressionFormat.gz.supportsEncryption == false)
        #expect(CompressionFormat.zst.supportsEncryption == false)

        #expect(CompressionFormat.zip.supportsHeaderEncryption == false)
        #expect(CompressionFormat.sevenZip.supportsHeaderEncryption == true)
        #expect(CompressionFormat.tarZst.supportsHeaderEncryption == false)

        #expect(CompressionFormat.isSingleFileStreamEligible(for: [fileA]) == true)
        #expect(CompressionFormat.isSingleFileStreamEligible(for: [fileA, fileB]) == false)
        #expect(CompressionFormat.isSingleFileStreamEligible(for: [subDir]) == false)
        #expect(CompressionFormat.isSingleFileStreamEligible(for: []) == false)
    }

    @Test("All multi-file creatable formats (.zip, .7z, .tar, .tar.gz, .tar.bz2, .tar.xz, .tar.zst) round-trip cleanly")
    func multiFileFormatsRoundTrips() async throws {
        let dir = try TestSupport.makeTempDir(prefix: "MultiFileFormats")
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = dir.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        let originalData = Data("CrateLoom V1.2 multi-format payload\n".utf8)
        try originalData.write(to: payload.appendingPathComponent("readme.txt"))

        let engine = ArchiveEngine(
            sevenZipURL: try TestSupport.locateSevenZip(),
            zstdURL: try TestSupport.locateZstd()
        )

        let multiFormats: [CompressionFormat] = [.zip, .sevenZip, .tar, .tarGz, .tarBz2, .tarXz, .tarZst]
        for format in multiFormats {
            let outDir = dir.appendingPathComponent("out-\(format.rawValue)", isDirectory: true)
            let extractDir = dir.appendingPathComponent("ext-\(format.rawValue)", isDirectory: true)
            let request = CompressionRequest(
                sources: [payload],
                destinationDirectory: outDir,
                archiveName: "project",
                format: format,
                compressionLevel: .fast
            )

            let createdURL = try await engine.compress(request)
            #expect(createdURL.lastPathComponent == "project.\(format.fileExtension)")
            #expect(FileManager.default.fileExists(atPath: createdURL.path))

            let contents = try await engine.openArchive(at: createdURL)
            #expect(contents.isEditable == (format == .zip || format == .sevenZip))
            #expect(contents.rootEntries.contains(where: { $0.name == "project" }))

            let extracted = try await engine.extractAll(from: createdURL, to: extractDir)
            #expect(extracted.count == 1)
            let restored = try Data(contentsOf: extractDir.appendingPathComponent("project/readme.txt"))
            #expect(restored == originalData)
        }
    }

    @Test("Single-file stream formats (.gz, .zst, .xz, .bz2) round-trip cleanly and reject directories")
    func singleFileStreamRoundTrips() async throws {
        let dir = try TestSupport.makeTempDir(prefix: "SingleStream")
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceFile = dir.appendingPathComponent("backup.sql")
        let originalData = Data("SELECT * FROM archives; -- CrateLoom\n".utf8)
        try originalData.write(to: sourceFile)

        let subDir = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let engine = ArchiveEngine(
            sevenZipURL: try TestSupport.locateSevenZip(),
            zstdURL: try TestSupport.locateZstd()
        )

        // Reject directory for single-file format
        let invalidReq = CompressionRequest(
            sources: [subDir],
            destinationDirectory: dir,
            archiveName: "sub",
            format: .zst
        )
        await #expect(throws: ArchiveEngineError.singleFileFormatRequiresSingleFile) {
            _ = try await engine.compress(invalidReq)
        }

        let singleFormats: [CompressionFormat] = [.gz, .zst, .xz, .bz2]
        for format in singleFormats {
            let outDir = dir.appendingPathComponent("out-\(format.rawValue)", isDirectory: true)
            let extractDir = dir.appendingPathComponent("ext-\(format.rawValue)", isDirectory: true)
            let request = try CompressionRequest.makeDefault(for: [sourceFile], format: format)
            let movedRequest = CompressionRequest(
                sources: request.sources,
                destinationDirectory: outDir,
                archiveName: request.archiveName,
                format: format,
                compressionLevel: .fast
            )

            let createdURL = try await engine.compress(movedRequest)
            #expect(createdURL.lastPathComponent == "backup.sql.\(format.fileExtension)")

            let contents = try await engine.openArchive(at: createdURL)
            #expect(contents.rootEntries.count == 1)

            let extracted = try await engine.extractAll(from: createdURL, to: extractDir)
            #expect(extracted.count == 1)
            #expect(extracted[0].lastPathComponent == "backup.sql")
            let restored = try Data(contentsOf: extracted[0])
            #expect(restored == originalData)

            // Verify selective extractEntries also succeeds on single-file streams
            let selectiveDir = dir.appendingPathComponent("sel-\(format.rawValue)", isDirectory: true)
            let selective = try await engine.extractEntries([contents.rootEntries[0].path], from: createdURL, to: selectiveDir)
            #expect(selective.count == 1)
            #expect(try Data(contentsOf: selective[0]) == originalData)
        }
    }
}
