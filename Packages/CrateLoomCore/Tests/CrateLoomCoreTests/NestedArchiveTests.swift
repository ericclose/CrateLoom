import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Nested Archive Drill-Down Tests")
struct NestedArchiveTests {
    @Test("Drills into Nested Archive via Preview Cache read-only, builds full breadcrumbs, steps up, and cleans up temp files")
    func drillsIntoNestedArchiveAndCleansUp() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-NestedArchive")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let homeDir = fixture.appendingPathComponent("Home", isDirectory: true)
        let downloadsDir = homeDir.appendingPathComponent("Downloads", isDirectory: true)
        let cacheRoot = fixture.appendingPathComponent("PreviewCache", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        // 1. Build inner.7z containing src/hello.txt
        let innerSourceRoot = fixture.appendingPathComponent("inner-src", isDirectory: true)
        let innerSrcDir = innerSourceRoot.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: innerSrcDir, withIntermediateDirectories: true)
        try Data("hello from nested archive".utf8).write(to: innerSrcDir.appendingPathComponent("hello.txt"))

        let innerArchiveURL = try await engine.compress(
            CompressionRequest(
                sources: [innerSrcDir],
                destinationDirectory: fixture,
                archiveName: "inner",
                format: .sevenZip
            )
        )

        // 2. Build outer.zip containing packages/inner.7z and README.md
        let outerStage = fixture.appendingPathComponent("outer-stage", isDirectory: true)
        let packagesDir = outerStage.appendingPathComponent("packages", isDirectory: true)
        try FileManager.default.createDirectory(at: packagesDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: innerArchiveURL, to: packagesDir.appendingPathComponent("inner.7z"))
        try Data("outer readme".utf8).write(to: outerStage.appendingPathComponent("README.md"))

        let outerArchiveURL = try await engine.compress(
            CompressionRequest(
                sources: [packagesDir, outerStage.appendingPathComponent("README.md")],
                destinationDirectory: downloadsDir,
                archiveName: "outer",
                format: .zip
            )
        )

        // 3. Open outer.zip (Editable Archive) and locate nested Entry packages/inner.7z
        let outerSession = ArchiveSession(archiveURL: outerArchiveURL, engine: engine, previewCacheRoot: cacheRoot)
        let outerContents = try await outerSession.open()
        #expect(outerContents.isEditable == true)

        let packagesEntries = outerContents.entries(inDirectory: "packages")
        let innerEntry = try #require(packagesEntries.first { $0.name == "inner.7z" })
        #expect(innerEntry.isNestedArchive == true)
        let readmeEntry = try #require(outerContents.entries(inDirectory: "").first { $0.name == "README.md" })
        #expect(readmeEntry.isNestedArchive == false)

        // 4. Drill into packages/inner.7z via Preview Cache as a Read-Only Nested Archive
        var stack = NestedArchiveSessionStack()
        stack.replaceRoot(with: NestedArchiveLayer(session: outerSession, contents: outerContents))

        let (extractedInnerURL, innerCache) = try await outerSession.extractNestedArchive(entry: innerEntry)
        #expect(FileManager.default.fileExists(atPath: extractedInnerURL.path))
        #expect(FileManager.default.fileExists(atPath: innerCache.sessionDirectory.path))

        let innerSession = ArchiveSession(
            archiveURL: extractedInnerURL,
            engine: engine,
            isReadOnlySession: true,
            previewCacheRoot: cacheRoot
        )
        let innerContents = try await innerSession.open()
        #expect(innerContents.format == .sevenZip)
        #expect(innerContents.isEditable == false)

        // Confirm read-only enforcement on Nested Archive session
        await #expect(throws: ArchiveEngineError.readOnlyArchive(extractedInnerURL)) {
            _ = try await innerSession.createFolder(named: "forbidden")
        }

        let innerFiles = innerContents.entries(inDirectory: "src")
        #expect(innerFiles.map(\.name) == ["hello.txt"])

        stack.push(
            NestedArchiveLayer(
                session: innerSession,
                contents: innerContents,
                displayName: innerEntry.name,
                parentDirectoryPath: "packages",
                ephemeralCache: innerCache
            )
        )
        #expect(stack.depth == 2)
        #expect(stack.isNested == true)

        // 5. Verify unified breadcrumbs span Home > Downloads > outer.zip > packages > inner.7z > src
        let crumbs = stack.breadcrumbItems(homeDirectory: homeDir, activeDirectoryPath: "src")
        #expect(crumbs.map(\.title) == ["Home", "Downloads", "outer.zip", "packages", "inner.7z", "src"])
        #expect(crumbs.map(\.kind) == [.home, .folder, .archive, .folder, .archive, .folder])

        // 6. Step back up: pops inner layer, restores parentDirectoryPath == "packages", deletes Preview Cache copy
        let rawPopResult = stack.popNested()
        let popResult = try #require(rawPopResult)
        #expect(popResult.restoredParentDirectory == "packages")
        #expect(stack.depth == 1)
        #expect(stack.isNested == false)

        await NestedArchiveSessionStack.closeAndCleanup([popResult.popped])
        #expect(!FileManager.default.fileExists(atPath: extractedInnerURL.path))
        #expect(!FileManager.default.fileExists(atPath: innerCache.sessionDirectory.path))
        #expect(FileManager.default.fileExists(atPath: outerArchiveURL.path))

        // Clean up root session
        let remaining = stack.removeAll()
        await NestedArchiveSessionStack.closeAndCleanup(remaining)
    }

    @Test("Jumping to an outer breadcrumb pops and cleans up multiple deeper Nested Archive layers")
    func poppingToOuterBreadcrumbCleansUpAllDeeperLayers() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-MultiNested")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let cacheRoot = fixture.appendingPathComponent("PreviewCache", isDirectory: true)
        let leafFile = fixture.appendingPathComponent("leaf.txt")
        try Data("deep leaf".utf8).write(to: leafFile)

        let level2URL = try await engine.compress(
            CompressionRequest(sources: [leafFile], destinationDirectory: fixture, archiveName: "leaf", format: .zip)
        )
        let level1URL = try await engine.compress(
            CompressionRequest(sources: [level2URL], destinationDirectory: fixture, archiveName: "mid", format: .tar)
        )
        let rootURL = try await engine.compress(
            CompressionRequest(sources: [level1URL], destinationDirectory: fixture, archiveName: "outer", format: .zip)
        )

        let rootSession = ArchiveSession(archiveURL: rootURL, engine: engine, previewCacheRoot: cacheRoot)
        let rootContents = try await rootSession.open()
        var stack = NestedArchiveSessionStack()
        stack.replaceRoot(with: NestedArchiveLayer(session: rootSession, contents: rootContents))

        // Level 1: mid.tar
        let midEntry = try #require(rootContents.entries(inDirectory: "").first { $0.name == "mid.tar" })
        let (midURL, midCache) = try await rootSession.extractNestedArchive(entry: midEntry)
        let midSession = ArchiveSession(archiveURL: midURL, engine: engine, isReadOnlySession: true, previewCacheRoot: cacheRoot)
        let midContents = try await midSession.open()
        stack.push(NestedArchiveLayer(session: midSession, contents: midContents, displayName: "mid.tar", parentDirectoryPath: "", ephemeralCache: midCache))

        // Level 2: leaf.zip
        let leafEntry = try #require(midContents.entries(inDirectory: "").first { $0.name == "leaf.zip" })
        let (leafURL, leafCache) = try await midSession.extractNestedArchive(entry: leafEntry)
        let leafSession = ArchiveSession(archiveURL: leafURL, engine: engine, isReadOnlySession: true, previewCacheRoot: cacheRoot)
        let leafContents = try await leafSession.open()
        stack.push(NestedArchiveLayer(session: leafSession, contents: leafContents, displayName: "leaf.zip", parentDirectoryPath: "", ephemeralCache: leafCache))

        #expect(stack.depth == 3)
        #expect(FileManager.default.fileExists(atPath: midCache.sessionDirectory.path))
        #expect(FileManager.default.fileExists(atPath: leafCache.sessionDirectory.path))

        // Jump straight back to outer.zip
        let rawPopped = stack.popToArchive(matching: rootURL)
        let popped = try #require(rawPopped)
        #expect(popped.count == 2)
        #expect(stack.depth == 1)

        await NestedArchiveSessionStack.closeAndCleanup(popped)
        #expect(!FileManager.default.fileExists(atPath: midCache.sessionDirectory.path))
        #expect(!FileManager.default.fileExists(atPath: leafCache.sessionDirectory.path))

        let remaining = stack.removeAll()
        await NestedArchiveSessionStack.closeAndCleanup(remaining)
    }
}
