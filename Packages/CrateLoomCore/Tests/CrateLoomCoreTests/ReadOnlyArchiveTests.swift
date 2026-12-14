import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Read-Only Archive Browsing Tests")
struct ReadOnlyArchiveTests {
    /// Builds a valid minimal RAR 4.x archive containing one stored file at `relativePath`.
    private static func makeMinimalRar4Archive(relativePath: String, content: Data) -> Data {
        var archive = Data()
        archive.append(contentsOf: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])

        var mainBody = Data()
        mainBody.append(0x73)
        TestSupport.appendLE16(&mainBody, 0x0000)
        TestSupport.appendLE16(&mainBody, 13)
        TestSupport.appendLE16(&mainBody, 0)
        TestSupport.appendLE32(&mainBody, 0)
        TestSupport.appendLE16(&archive, UInt16(TestSupport.crc32(mainBody) & 0xFFFF))
        archive.append(mainBody)

        let nameBytes = Data(relativePath.utf8)
        let headerSize = UInt16(32 + nameBytes.count)
        var fileBody = Data()
        fileBody.append(0x74)
        TestSupport.appendLE16(&fileBody, 0x8000)
        TestSupport.appendLE16(&fileBody, headerSize)
        TestSupport.appendLE32(&fileBody, UInt32(content.count))
        TestSupport.appendLE32(&fileBody, UInt32(content.count))
        fileBody.append(3)
        TestSupport.appendLE32(&fileBody, TestSupport.crc32(content))
        TestSupport.appendLE32(&fileBody, 0x5821_0000)
        fileBody.append(20)
        fileBody.append(0x30)
        TestSupport.appendLE16(&fileBody, UInt16(nameBytes.count))
        TestSupport.appendLE32(&fileBody, 0o100644)
        fileBody.append(nameBytes)
        TestSupport.appendLE16(&archive, UInt16(TestSupport.crc32(fileBody) & 0xFFFF))
        archive.append(fileBody)
        archive.append(content)

        var endBody = Data()
        endBody.append(0x7B)
        TestSupport.appendLE16(&endBody, 0x4000)
        TestSupport.appendLE16(&endBody, 7)
        TestSupport.appendLE16(&archive, UInt16(TestSupport.crc32(endBody) & 0xFFFF))
        archive.append(endBody)

        return archive
    }

    @Test(
        "Opens Read-Only tar-based Archives with complete nested Entry hierarchy",
        arguments: [
            ("bundle.tar", ArchiveFormat.tar, nil as String?),
            ("bundle.tar.gz", ArchiveFormat.tarGz, "gzip"),
            ("bundle.tgz", ArchiveFormat.tarGz, "gzip"),
            ("bundle.tar.bz2", ArchiveFormat.tarBz2, "bzip2"),
            ("bundle.tar.xz", ArchiveFormat.tarXz, "xz"),
            ("bundle.tar.zst", ArchiveFormat.tarZst, "zstd"),
        ]
    )
    func opensTarReadOnlyArchives(filename: String, expectedFormat: ArchiveFormat, compressor: String?) async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomReadOnlyTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nestedDir = tempDir.appendingPathComponent("pkg/sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let fileURL = nestedDir.appendingPathComponent("data.txt")
        try Data("hello tar world".utf8).write(to: fileURL)

        let tarURL = tempDir.appendingPathComponent("intermediate.tar")
        try TestSupport.runTool(
            "/usr/bin/tar",
            args: ["-cf", tarURL.path, "-C", tempDir.path, "pkg"],
            env: ["COPYFILE_DISABLE": "1"]
        )

        let archiveURL = tempDir.appendingPathComponent(filename)
        if let compressor {
            if compressor == "zstd" {
                try TestSupport.runTool("/usr/bin/tar", args: ["--zstd", "-cf", archiveURL.path, "-C", tempDir.path, "pkg"], env: ["COPYFILE_DISABLE": "1"])
            } else {
                try TestSupport.runTool(sevenZipURL.path, args: ["a", "-t\(compressor)", archiveURL.path, tarURL.path])
            }
        } else {
            try FileManager.default.copyItem(at: tarURL, to: archiveURL)
        }

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let contents = try await engine.openArchive(at: archiveURL)

        #expect(contents.format == expectedFormat)
        #expect(contents.isEditable == false)
        #expect(contents.rootEntries.map(\.name) == ["pkg"])

        let pkgEntry = try #require(contents.rootEntries.first)
        let subEntry = try #require(pkgEntry.children?.first { $0.name == "sub" })
        let dataEntry = try #require(subEntry.children?.first { $0.name == "data.txt" })
        #expect(dataEntry.path == "pkg/sub/data.txt")
        #expect(dataEntry.uncompressedSize == 15)
        #expect(dataEntry.isDirectory == false)
    }

    @Test("Opens a .rar Read-Only Archive and builds nested Entry hierarchy")
    func opensRarReadOnlyArchive() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomReadOnlyTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let rarURL = tempDir.appendingPathComponent("sample.rar")
        let rarData = Self.makeMinimalRar4Archive(relativePath: "folder/notes.txt", content: Data("rar payload".utf8))
        try rarData.write(to: rarURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let contents = try await engine.openArchive(at: rarURL)

        #expect(contents.format == .rar)
        #expect(contents.isEditable == false)
        #expect(contents.rootEntries.map(\.name) == ["folder"])
        let folderEntry = try #require(contents.rootEntries.first)
        #expect(folderEntry.isDirectory == true)
        let notesEntry = try #require(folderEntry.children?.first { $0.name == "notes.txt" })
        #expect(notesEntry.path == "folder/notes.txt")
        #expect(notesEntry.uncompressedSize == 11)
    }
}
