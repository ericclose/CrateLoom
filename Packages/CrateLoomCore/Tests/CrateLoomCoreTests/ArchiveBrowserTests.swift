import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Archive Browser Integration Tests")
struct ArchiveBrowserTests {
    private static func locateSevenZip() throws -> URL {
        let candidates = [
            "/opt/homebrew/Cellar/sevenzip/26.06_1/libexec/7zz",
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
        #expect(contents.isEditable == true)

        // Root nodes: directories sorted before files alphabetically
        #expect(contents.rootNodes.map(\.name) == ["docs", "README.md"])

        let docsNode = try #require(contents.rootNodes.first { $0.name == "docs" })
        #expect(docsNode.isDirectory == true)
        let guidesNode = try #require(docsNode.children?.first { $0.name == "guides" })
        #expect(guidesNode.isDirectory == true)
        let introNode = try #require(guidesNode.children?.first { $0.name == "intro.txt" })
        #expect(introNode.isDirectory == false)
        #expect(introNode.path == "docs/guides/intro.txt")
        #expect(introNode.uncompressedSize == 2048)
        #expect(introNode.compressedSize != nil)
        #expect(introNode.modifiedDate != nil)

        let readmeNode = try #require(contents.rootNodes.first { $0.name == "README.md" })
        #expect(readmeNode.isDirectory == false)
        #expect(readmeNode.uncompressedSize == 15)
        #expect(readmeNode.modifiedDate != nil)
    }

    @Test("Opens a nested .7z Archive and preserves Entry hierarchy and metadata")
    func opensNestedSevenZipArchive() async throws {
        let sevenZipURL = try Self.locateSevenZip()
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("let a = 1\n".utf8).write(to: srcDir.appendingPathComponent("main.swift"))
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
        #expect(contents.isEditable == true)
        #expect(contents.rootNodes.map(\.name) == ["src"])

        let srcNode = try #require(contents.rootNodes.first)
        #expect(srcNode.isDirectory == true)
        #expect(srcNode.children?.map(\.name) == ["helper.swift", "main.swift"])
        #expect(srcNode.children?.allSatisfy { $0.uncompressedSize == 10 && $0.modifiedDate != nil } == true)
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
