import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Smart Extraction & Conflict Resolution Tests")
struct ExtractionTests {
    @Test("Smart Extraction unpacks single top-level Entry directly and wraps multi-root Archives in a folder")
    func smartExtractionSingleVsMultiRoot() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomSmartExtract")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        let singleRootDir = srcDir.appendingPathComponent("MyApp", isDirectory: true)
        try FileManager.default.createDirectory(at: singleRootDir, withIntermediateDirectories: true)
        try Data("single root".utf8).write(to: singleRootDir.appendingPathComponent("app.txt"))

        let singleZip = tempDir.appendingPathComponent("single-root.zip")
        try TestSupport.runTool(sevenZipURL.path, args: ["a", "-tzip", singleZip.path, "MyApp"], cwd: srcDir)

        let multiSrc = tempDir.appendingPathComponent("multisrc", isDirectory: true)
        try FileManager.default.createDirectory(at: multiSrc, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: multiSrc.appendingPathComponent("a.txt"))
        try Data("two".utf8).write(to: multiSrc.appendingPathComponent("b.txt"))

        let multiTarGz = tempDir.appendingPathComponent("loose-files.tar.gz")
        try TestSupport.runTool(
            "/usr/bin/tar",
            args: ["-czf", multiTarGz.path, "-C", multiSrc.path, "a.txt", "b.txt"],
            env: ["COPYFILE_DISABLE": "1"]
        )

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

        // 1. Single top-level Entry -> extracted directly into destSingle/MyApp/app.txt (no double folder)
        let destSingle = tempDir.appendingPathComponent("dest-single", isDirectory: true)
        let singleExtracted = try await engine.extractAll(from: singleZip, to: destSingle)
        #expect(singleExtracted.map(\.lastPathComponent) == ["MyApp"])
        #expect(FileManager.default.fileExists(atPath: destSingle.appendingPathComponent("MyApp/app.txt").path))
        #expect(!FileManager.default.fileExists(atPath: destSingle.appendingPathComponent("single-root").path))

        // 2. Multiple top-level Entries -> auto-wrapped in destMulti/loose-files/{a.txt, b.txt}
        let destMulti = tempDir.appendingPathComponent("dest-multi", isDirectory: true)
        let multiExtracted = try await engine.extractAll(from: multiTarGz, to: destMulti)
        #expect(multiExtracted.map(\.lastPathComponent) == ["loose-files"])
        #expect(FileManager.default.fileExists(atPath: destMulti.appendingPathComponent("loose-files/a.txt").path))
        #expect(FileManager.default.fileExists(atPath: destMulti.appendingPathComponent("loose-files/b.txt").path))
    }

    @Test("Selectively extracts chosen Entries directly into destination without unpacking full Archive")
    func selectiveExtraction() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomSelectExtract")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let docsDir = tempDir.appendingPathComponent("docs/guides", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try Data("wanted".utf8).write(to: docsDir.appendingPathComponent("intro.txt"))
        try Data("unwanted".utf8).write(to: tempDir.appendingPathComponent("docs/other.txt"))

        let zipURL = tempDir.appendingPathComponent("bundle.zip")
        try TestSupport.runTool(sevenZipURL.path, args: ["a", "-tzip", zipURL.path, "docs"], cwd: tempDir)

        let dest = tempDir.appendingPathComponent("out", isDirectory: true)
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let extracted = try await engine.extractEntries(["docs/guides/intro.txt"], from: zipURL, to: dest)

        #expect(extracted.map(\.lastPathComponent) == ["intro.txt"])
        #expect(try Data(contentsOf: dest.appendingPathComponent("intro.txt")) == Data("wanted".utf8))
        #expect(!FileManager.default.fileExists(atPath: dest.appendingPathComponent("other.txt").path))
        #expect(!FileManager.default.fileExists(atPath: dest.appendingPathComponent("docs").path))
    }

    @Test("Handles Replace, Keep Both, and Skip conflicts including Apply to All")
    func conflictResolutionModesAndApplyToAll() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomConflicts")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let src = tempDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try Data("new-a".utf8).write(to: src.appendingPathComponent("a.txt"))
        try Data("new-b".utf8).write(to: src.appendingPathComponent("b.txt"))

        let zipURL = tempDir.appendingPathComponent("updates.zip")
        try TestSupport.runTool(sevenZipURL.path, args: ["a", "-tzip", zipURL.path, "a.txt", "b.txt"], cwd: src)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

        // 1. Replace (Apply to All -> prompts once for 2 conflicts)
        let replaceDest = tempDir.appendingPathComponent("replace", isDirectory: true)
        try FileManager.default.createDirectory(at: replaceDest, withIntermediateDirectories: true)
        try Data("old-a".utf8).write(to: replaceDest.appendingPathComponent("a.txt"))
        try Data("old-b".utf8).write(to: replaceDest.appendingPathComponent("b.txt"))

        let replacePromptCount = CounterBox()
        _ = try await engine.extractEntries(["a.txt", "b.txt"], from: zipURL, to: replaceDest, onConflict: { _ in
            replacePromptCount.increment()
            return ConflictDecision(action: .replace, applyToAll: true)
        })
        #expect(replacePromptCount.value == 1)
        #expect(try Data(contentsOf: replaceDest.appendingPathComponent("a.txt")) == Data("new-a".utf8))
        #expect(try Data(contentsOf: replaceDest.appendingPathComponent("b.txt")) == Data("new-b".utf8))

        // 2. Keep Both (auto-numbered)
        let keepDest = tempDir.appendingPathComponent("keep", isDirectory: true)
        try FileManager.default.createDirectory(at: keepDest, withIntermediateDirectories: true)
        try Data("old-a".utf8).write(to: keepDest.appendingPathComponent("a.txt"))

        _ = try await engine.extractEntries(["a.txt"], from: zipURL, to: keepDest, onConflict: { _ in
            ConflictDecision(action: .keepBoth, applyToAll: false)
        })
        #expect(try Data(contentsOf: keepDest.appendingPathComponent("a.txt")) == Data("old-a".utf8))
        #expect(try Data(contentsOf: keepDest.appendingPathComponent("a (2).txt")) == Data("new-a".utf8))

        // 3. Skip
        let skipDest = tempDir.appendingPathComponent("skip", isDirectory: true)
        try FileManager.default.createDirectory(at: skipDest, withIntermediateDirectories: true)
        try Data("old-a".utf8).write(to: skipDest.appendingPathComponent("a.txt"))

        let skippedResult = try await engine.extractEntries(["a.txt"], from: zipURL, to: skipDest, onConflict: { _ in
            ConflictDecision(action: .skip, applyToAll: false)
        })
        #expect(skippedResult.isEmpty)
        #expect(try Data(contentsOf: skipDest.appendingPathComponent("a.txt")) == Data("old-a".utf8))
    }

    @Test("Extracts encrypted Archive via ArchiveSession password and cleans up staging on cancellation")
    func encryptedExtractionAndCancellationCleanup() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncExtract")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secretURL = tempDir.appendingPathComponent("secret.txt")
        try Data("classified".utf8).write(to: secretURL)

        var req = try CompressionRequest.makeDefault(for: [secretURL], format: .zip)
        req.encryption = ArchiveEncryption(password: "ExtractPass!")
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let encZip = try await engine.compress(req)

        let session = ArchiveSession(archiveURL: encZip, engine: engine)
        _ = try await session.open()
        let dest = tempDir.appendingPathComponent("unlocked-out", isDirectory: true)

        await #expect(throws: ArchiveEngineError.passwordRequired(encZip)) {
            _ = try await session.extractAll(to: dest)
        }

        try await session.verifyAndStorePassword("ExtractPass!")
        let extracted = try await session.extractAll(to: dest)
        #expect(extracted.map(\.lastPathComponent) == ["secret.txt"])
        #expect(try Data(contentsOf: dest.appendingPathComponent("secret.txt")) == Data("classified".utf8))

        // Cancellation cleanup: pre-cancelled task leaves destination untouched with no staging residue
        let cancelDest = tempDir.appendingPathComponent("cancel-out", isDirectory: true)
        try FileManager.default.createDirectory(at: cancelDest, withIntermediateDirectories: true)
        let cancelledTask = Task {
            try await Task.sleep(for: .milliseconds(50))
            return try await session.extractAll(to: cancelDest)
        }
        cancelledTask.cancel()
        do {
            _ = try await cancelledTask.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected
        }
        let leftover = try FileManager.default.contentsOfDirectory(atPath: cancelDest.path)
        #expect(leftover.isEmpty)
    }
}

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
