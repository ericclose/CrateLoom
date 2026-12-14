import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Legacy ZIP Filename Encoding Tests")
struct ZipFilenameEncodingTests {
    private static func makeZip(entries: [(rawName: Data, utf8Flag: Bool, content: Data)]) -> Data {
        var localSection = Data()
        var centralSection = Data()

        for entry in entries {
            let offset = UInt32(localSection.count)
            let flags: UInt16 = entry.utf8Flag ? 0x0800 : 0x0000
            let crc = TestSupport.crc32(entry.content)
            let size = UInt32(entry.content.count)
            let nameLen = UInt16(entry.rawName.count)

            TestSupport.appendLE32(&localSection, 0x04034B50)
            TestSupport.appendLE16(&localSection, 20)
            TestSupport.appendLE16(&localSection, flags)
            TestSupport.appendLE16(&localSection, 0)
            TestSupport.appendLE16(&localSection, 0)
            TestSupport.appendLE16(&localSection, 0x5821)
            TestSupport.appendLE32(&localSection, crc)
            TestSupport.appendLE32(&localSection, size)
            TestSupport.appendLE32(&localSection, size)
            TestSupport.appendLE16(&localSection, nameLen)
            TestSupport.appendLE16(&localSection, 0)
            localSection.append(entry.rawName)
            localSection.append(entry.content)

            TestSupport.appendLE32(&centralSection, 0x02014B50)
            TestSupport.appendLE16(&centralSection, 20)
            TestSupport.appendLE16(&centralSection, 20)
            TestSupport.appendLE16(&centralSection, flags)
            TestSupport.appendLE16(&centralSection, 0)
            TestSupport.appendLE16(&centralSection, 0)
            TestSupport.appendLE16(&centralSection, 0x5821)
            TestSupport.appendLE32(&centralSection, crc)
            TestSupport.appendLE32(&centralSection, size)
            TestSupport.appendLE32(&centralSection, size)
            TestSupport.appendLE16(&centralSection, nameLen)
            TestSupport.appendLE16(&centralSection, 0)
            TestSupport.appendLE16(&centralSection, 0)
            TestSupport.appendLE16(&centralSection, 0)
            TestSupport.appendLE16(&centralSection, 0)
            TestSupport.appendLE32(&centralSection, 0)
            TestSupport.appendLE32(&centralSection, offset)
            centralSection.append(entry.rawName)
        }

        var zip = localSection
        let centralOffset = UInt32(zip.count)
        zip.append(centralSection)

        TestSupport.appendLE32(&zip, 0x06054B50)
        TestSupport.appendLE16(&zip, 0)
        TestSupport.appendLE16(&zip, 0)
        TestSupport.appendLE16(&zip, UInt16(entries.count))
        TestSupport.appendLE16(&zip, UInt16(entries.count))
        TestSupport.appendLE32(&zip, UInt32(centralSection.count))
        TestSupport.appendLE32(&zip, centralOffset)
        TestSupport.appendLE16(&zip, 0)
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
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncodingTests")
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

        // Manual GB18030 override produces the same legible Chinese path
        let explicitGBK = try await engine.openArchive(at: gbkZipURL, filenameEncoding: .gb18030)
        #expect(explicitGBK.filenameEncoding == .gb18030)
        #expect(explicitGBK.rootEntries.first?.name == "中文目录")

        // Valid UTF-8 ZIP remains intact under both .automatic and manual .utf8
        let utf8ZipURL = tempDir.appendingPathComponent("modern-utf8.zip")
        let utf8Path = Data("文档/说明.txt".utf8)
        try Self.makeZip(entries: [(utf8Path, true, Data("utf8".utf8))]).write(to: utf8ZipURL)

        for mode in [FilenameEncoding.automatic, FilenameEncoding.utf8] {
            let utf8Contents = try await engine.openArchive(at: utf8ZipURL, filenameEncoding: mode)
            #expect(utf8Contents.filenameEncoding == mode)
            let utf8Folder = try #require(utf8Contents.rootEntries.first { $0.name == "文档" })
            let utf8File = try #require(utf8Folder.children?.first { $0.name == "说明.txt" })
            #expect(utf8File.path == "文档/说明.txt")
        }
    }

    @Test("Allows manual Shift-JIS encoding override when reloading a legacy ZIP")
    func supportsManualShiftJISOverride() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncodingTests")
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
