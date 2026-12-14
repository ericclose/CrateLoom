import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Archive Browser Integration Tests")
struct ArchiveBrowserTests {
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
            .appendingPathComponent("CrateLoomTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func createArchive(
        sevenZipURL: URL,
        archiveURL: URL,
        typeFlag: String,
        sourceItems: [URL],
        workingDirectory: URL
    ) throws {
        let process = Process()
        process.executableURL = sevenZipURL
        process.currentDirectoryURL = workingDirectory
        process.arguments = ["a", "-t\(typeFlag)", archiveURL.path] + sourceItems.map(\.lastPathComponent)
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

    @Test("Opens a nested .zip Archive and builds hierarchical Entry tree with metadata")
    func opensNestedZipArchive() async throws {
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let docsDir = tempDir.appendingPathComponent("docs", isDirectory: true)
        let nestedDir = docsDir.appendingPathComponent("guides", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let readmeURL = tempDir.appendingPathComponent("README.md")
        try Data("Hello CrateLoom".utf8).write(to: readmeURL)
        let guideURL = nestedDir.appendingPathComponent("intro.txt")
        try Data(repeating: 0x41, count: 2048).write(to: guideURL)

        let zipURL = tempDir.appendingPathComponent("sample.zip")
        try Self.createArchive(
            sevenZipURL: sevenZipURL,
            archiveURL: zipURL,
            typeFlag: "zip",
            sourceItems: [docsDir, readmeURL],
            workingDirectory: tempDir
        )

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let contents = try await engine.openArchive(at: zipURL)

        #expect(contents.format == .zip)
        #expect(contents.rootEntries.map(\.name) == ["docs", "README.md"])

        let docsEntry = try #require(contents.rootEntries.first { $0.name == "docs" })
        #expect(docsEntry.isDirectory == true)
        let guidesEntry = try #require(docsEntry.children?.first { $0.name == "guides" })
        #expect(guidesEntry.isDirectory == true)
        let introEntry = try #require(guidesEntry.children?.first { $0.name == "intro.txt" })
        #expect(introEntry.isDirectory == false)
        #expect(introEntry.path == "docs/guides/intro.txt")
        #expect(introEntry.uncompressedSize == 2048)
        #expect(introEntry.compressedSize != nil)
        #expect(introEntry.modifiedDate != nil)

        let readmeEntry = try #require(contents.rootEntries.first { $0.name == "README.md" })
        #expect(readmeEntry.isDirectory == false)
        #expect(readmeEntry.uncompressedSize == 15)
        #expect(readmeEntry.modifiedDate != nil)
    }

    @Test("Opens a nested .7z Archive and preserves Entry hierarchy and metadata")
    func opensNestedSevenZipArchive() async throws {
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        let coreDir = srcDir.appendingPathComponent("core", isDirectory: true)
        try FileManager.default.createDirectory(at: coreDir, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 1024).write(to: coreDir.appendingPathComponent("main.swift"))
        try Data("let b = 2\n".utf8).write(to: srcDir.appendingPathComponent("helper.swift"))

        let sevenZipArchiveURL = tempDir.appendingPathComponent("project.7z")
        try Self.createArchive(
            sevenZipURL: sevenZipURL,
            archiveURL: sevenZipArchiveURL,
            typeFlag: "7z",
            sourceItems: [srcDir],
            workingDirectory: tempDir
        )

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let contents = try await engine.openArchive(at: sevenZipArchiveURL)

        #expect(contents.format == .sevenZip)
        #expect(contents.rootEntries.map(\.name) == ["src"])

        let srcEntry = try #require(contents.rootEntries.first)
        #expect(srcEntry.isDirectory == true)
        #expect(srcEntry.children?.map(\.name) == ["core", "helper.swift"])

        let coreEntry = try #require(srcEntry.children?.first { $0.name == "core" })
        #expect(coreEntry.isDirectory == true)
        let mainEntry = try #require(coreEntry.children?.first { $0.name == "main.swift" })
        #expect(mainEntry.path == "src/core/main.swift")
        #expect(mainEntry.uncompressedSize == 1024)
        #expect(mainEntry.modifiedDate != nil)

        let helperEntry = try #require(srcEntry.children?.first { $0.name == "helper.swift" })
        #expect(helperEntry.uncompressedSize == 10)
        #expect(helperEntry.modifiedDate != nil)

        // In solid .7z archives, 7zz reports Packed Size on the first file of the solid block
        let hasCompressedSize = [mainEntry, helperEntry].contains { $0.compressedSize != nil }
        #expect(hasCompressedSize == true)
    }

    @Test("Throws unsupportedFormat for non-archive files and sevenZipNotFound for missing helper")
    func reportsInvalidFormatAndMissingHelper() async throws {
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let textFile = tempDir.appendingPathComponent("notes.txt")
        try Data("plain text".utf8).write(to: textFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        await #expect(throws: ArchiveEngineError.unsupportedFormat(textFile)) {
            _ = try await engine.openArchive(at: textFile)
        }

        let missingHelper = tempDir.appendingPathComponent("no-such-7zz")
        let brokenEngine = ArchiveEngine(sevenZipURL: missingHelper)
        let fakeZip = tempDir.appendingPathComponent("fake.zip")
        try Data().write(to: fakeZip)
        await #expect(throws: ArchiveEngineError.sevenZipNotFound(missingHelper)) {
            _ = try await brokenEngine.openArchive(at: fakeZip)
        }
    }

    @Test("Resolves bundled 7zz helper URL inside app bundle Contents/Helpers/7zz")
    func locatesBundledSevenZip() throws {
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeAppURL = tempDir.appendingPathComponent("Fake.app", isDirectory: true)
        let helpersDir = fakeAppURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpersDir, withIntermediateDirectories: true)

        let helperURL = helpersDir.appendingPathComponent("7zz")
        try Data("#!/bin/sh\n".utf8).write(to: helperURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperURL.path)

        let resolved = try ArchiveEngine.resolveSevenZipURL(bundleURL: fakeAppURL)
        #expect(resolved.standardizedFileURL == helperURL.standardizedFileURL)
    }
}
