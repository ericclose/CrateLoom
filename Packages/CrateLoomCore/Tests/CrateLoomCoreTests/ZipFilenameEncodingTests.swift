import Foundation
import Testing
import zlib
@testable import CrateLoomCore

@Suite("Legacy ZIP Filename Encoding Tests")
struct ZipFilenameEncodingTests {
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
            .appendingPathComponent("CrateLoomEncodingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Creates a real stored `.zip` archive with exact raw filename bytes and explicit UTF-8 flag bit.
    private static func makeZip(entries: [(rawName: Data, utf8Flag: Bool, content: Data)]) -> Data {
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

        var localSection = Data()
        var centralSection = Data()

        for item in entries {
            let offset = UInt32(localSection.count)
            let flags: UInt16 = item.utf8Flag ? 0x0800 : 0x0000
            let crc = crc32(item.content)
            let size = UInt32(item.content.count)
            let nameLen = UInt16(item.rawName.count)

            // Local file header
            appendLE32(&localSection, 0x04034B50)
            appendLE16(&localSection, 20)
            appendLE16(&localSection, flags)
            appendLE16(&localSection, 0) // store
            appendLE16(&localSection, 0)
            appendLE16(&localSection, 0x5821)
            appendLE32(&localSection, crc)
            appendLE32(&localSection, size)
            appendLE32(&localSection, size)
            appendLE16(&localSection, nameLen)
            appendLE16(&localSection, 0)
            localSection.append(item.rawName)
            localSection.append(item.content)

            // Central directory file header
            appendLE32(&centralSection, 0x02014B50)
            appendLE16(&centralSection, 20)
            appendLE16(&centralSection, 20)
            appendLE16(&centralSection, flags)
            appendLE16(&centralSection, 0)
            appendLE16(&centralSection, 0)
            appendLE16(&centralSection, 0x5821)
            appendLE32(&centralSection, crc)
            appendLE32(&centralSection, size)
            appendLE32(&centralSection, size)
            appendLE16(&centralSection, nameLen)
            appendLE16(&centralSection, 0)
            appendLE16(&centralSection, 0)
            appendLE16(&centralSection, 0)
            appendLE16(&centralSection, 0)
            appendLE32(&centralSection, 0)
            appendLE32(&centralSection, offset)
            centralSection.append(item.rawName)
        }

        var zip = localSection
        let centralOffset = UInt32(zip.count)
        zip.append(centralSection)

        // End of central directory record
        appendLE32(&zip, 0x06054B50)
        appendLE16(&zip, 0)
        appendLE16(&zip, 0)
        appendLE16(&zip, UInt16(entries.count))
        appendLE16(&zip, UInt16(entries.count))
        appendLE32(&zip, UInt32(centralSection.count))
        appendLE32(&zip, centralOffset)
        appendLE16(&zip, 0)
        return zip
    }

    private static func encode(_ string: String, cfEncoding: CFStringEncodings) throws -> Data {
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEncoding.rawValue))
        guard let data = string.data(using: String.Encoding(rawValue: nsEncoding)) else {
            throw NSError(domain: "TestSetup", code: 2)
        }
        return data
    }

    @Test("Automatically decodes legacy GB18030 ZIP filenames without breaking UTF-8 ZIPs")
    func autoDecodesGB18030AndPreservesUTF8() async throws {
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gbkPath = try Self.encode("中文目录/测试文件.txt", cfEncoding: .GB_18030_2000)
        let gbkZipURL = tempDir.appendingPathComponent("windows-gbk.zip")
        try Self.makeZip(entries: [(gbkPath, false, Data("gbk content".utf8))]).write(to: gbkZipURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let gbkContents = try await engine.openArchive(at: gbkZipURL)

        #expect(gbkContents.filenameEncoding == .automatic)
        let folder = try #require(gbkContents.rootEntries.first { $0.name == "中文目录" })
        #expect(folder.isDirectory == true)
        let file = try #require(folder.children?.first { $0.name == "测试文件.txt" })
        #expect(file.path == "中文目录/测试文件.txt")
        #expect(file.uncompressedSize == 11)

        // Valid UTF-8 ZIP remains intact under .automatic
        let utf8ZipURL = tempDir.appendingPathComponent("modern-utf8.zip")
        let utf8Path = Data("文档/说明.txt".utf8)
        try Self.makeZip(entries: [(utf8Path, true, Data("utf8".utf8))]).write(to: utf8ZipURL)

        let utf8Contents = try await engine.openArchive(at: utf8ZipURL)
        let utf8Folder = try #require(utf8Contents.rootEntries.first { $0.name == "文档" })
        let utf8File = try #require(utf8Folder.children?.first { $0.name == "说明.txt" })
        #expect(utf8File.path == "文档/说明.txt")
    }

    @Test("Allows manual Shift-JIS encoding override when reloading a legacy ZIP")
    func supportsManualShiftJISOverride() async throws {
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sjisPath = try Self.encode("日本語/テスト.txt", cfEncoding: .shiftJIS)
        let sjisZipURL = tempDir.appendingPathComponent("legacy-sjis.zip")
        try Self.makeZip(entries: [(sjisPath, false, Data("sjis".utf8))]).write(to: sjisZipURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let contents = try await engine.openArchive(at: sjisZipURL, filenameEncoding: .shiftJIS)

        #expect(contents.filenameEncoding == .shiftJIS)
        let folder = try #require(contents.rootEntries.first { $0.name == "日本語" })
        let file = try #require(folder.children?.first { $0.name == "テスト.txt" })
        #expect(file.path == "日本語/テスト.txt")
        #expect(file.uncompressedSize == 4)
    }
}
