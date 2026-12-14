import Foundation
import Testing
import zlib
@testable import CrateLoomCore

@Suite("Read-Only Archive Browsing Tests")
struct ReadOnlyArchiveTests {
    private static func locateSevenZip() throws -> URL {
        let candidates = [
            "/opt/homebrew/opt/sevenzip/libexec/7zz",
            "/opt/homebrew/bin/7zz",
            "/usr/local/bin/7zz",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        throw NSError(domain: "TestSetup", code: 1, userInfo: [NSLocalizedDescriptionKey: "7zz not found"])
    }

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoomReadOnlyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func runTool(_ executable: String, args: [String], cwd: URL? = nil, env: [String: String]? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = cwd
        if let env {
            process.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "TestSetup", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: output])
        }
    }

    /// Builds a valid minimal RAR 4.x archive containing one stored file at `relativePath`.
    private static func makeMinimalRar4Archive(relativePath: String, content: Data) -> Data {
        func crc32(_ data: Data) -> UInt32 {
            data.withUnsafeBytes { raw in
                let ptr = raw.bindMemory(to: Bytef.self).baseAddress
                return UInt32(zlib.crc32(0, ptr, uInt(data.count)))
            }
        }
        func appendLE16(_ data: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            data.append(Data(bytes: &le, count: 2))
        }
        func appendLE32(_ data: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            data.append(Data(bytes: &le, count: 4))
        }

        var archive = Data()
        // 1. RAR4 Marker Block (7 bytes)
        archive.append(contentsOf: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])

        // 2. Archive Header (type 0x73, size 13)
        var mainBody = Data()
        mainBody.append(0x73) // HEAD_TYPE = MAIN_HEAD
        appendLE16(&mainBody, 0x0000) // HEAD_FLAGS
        appendLE16(&mainBody, 13) // HEAD_SIZE
        appendLE16(&mainBody, 0) // reserved1
        appendLE32(&mainBody, 0) // reserved2
        appendLE16(&archive, UInt16(crc32(mainBody) & 0xFFFF))
        archive.append(mainBody)

        // 3. File Header (type 0x74, method 0x30 = Store)
        let nameBytes = Data(relativePath.utf8)
        let headerSize = UInt16(32 + nameBytes.count)
        var fileBody = Data()
        fileBody.append(0x74) // HEAD_TYPE = FILE_HEAD
        appendLE16(&fileBody, 0x8000) // HEAD_FLAGS (LONG_BLOCK)
        appendLE16(&fileBody, headerSize)
        appendLE32(&fileBody, UInt32(content.count)) // PACK_SIZE
        appendLE32(&fileBody, UInt32(content.count)) // UNP_SIZE
        fileBody.append(3) // HOST_OS = Unix
        appendLE32(&fileBody, crc32(content)) // FILE_CRC
        appendLE32(&fileBody, 0x5821_0000) // FTIME (DOS date/time)
        fileBody.append(20) // UNP_VER = 2.0
        fileBody.append(0x30) // METHOD = Store
        appendLE16(&fileBody, UInt16(nameBytes.count)) // NAME_SIZE
        appendLE32(&fileBody, 0o100644) // ATTR
        fileBody.append(nameBytes)
        appendLE16(&archive, UInt16(crc32(fileBody) & 0xFFFF))
        archive.append(fileBody)
        archive.append(content)

        // 4. End of Archive Block (type 0x7B, size 7)
        var endBody = Data()
        endBody.append(0x7B)
        appendLE16(&endBody, 0x4000)
        appendLE16(&endBody, 7)
        appendLE16(&archive, UInt16(crc32(endBody) & 0xFFFF))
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
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nestedDir = tempDir.appendingPathComponent("pkg/sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let fileURL = nestedDir.appendingPathComponent("data.txt")
        try Data("hello tar world".utf8).write(to: fileURL)

        let tarURL = tempDir.appendingPathComponent("intermediate.tar")
        try Self.runTool(
            "/usr/bin/tar",
            args: ["-cf", tarURL.path, "-C", tempDir.path, "pkg"],
            env: ["COPYFILE_DISABLE": "1"]
        )

        let archiveURL = tempDir.appendingPathComponent(filename)
        if let compressor {
            if compressor == "zstd" {
                try Self.runTool("/usr/bin/tar", args: ["--zstd", "-cf", archiveURL.path, "-C", tempDir.path, "pkg"], env: ["COPYFILE_DISABLE": "1"])
            } else {
                try Self.runTool(sevenZipURL.path, args: ["a", "-t\(compressor)", archiveURL.path, tarURL.path])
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
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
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
