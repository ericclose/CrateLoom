import Foundation
import Testing
@testable import CrateLoomCore

@Suite("NSFilePromiseProvider Drag-Out Staging & Cleanup Tests")
struct DragPromiseDeliveryTests {

    @Test("Delivers multiple selected Entries (file and folder) and cleans up staging directories unconditionally")
    func deliversMultipleEntriesAndPurgesStaging() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "DragPromise")
        defer { try? fm.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        let nestedDir = srcDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let fileA = srcDir.appendingPathComponent("readme.txt")
        let fileB = nestedDir.appendingPathComponent("logo.txt")
        try Data("hello drag".utf8).write(to: fileA)
        try Data("nested asset".utf8).write(to: fileB)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let zipURL = try await engine.compress(
            CompressionRequest(
                sources: [fileA, nestedDir],
                destinationDirectory: tempDir,
                archiveName: "drag-pack",
                format: .zip
            )
        )

        let session = ArchiveSession(archiveURL: zipURL, engine: engine)
        defer { Task { await session.close() } }
        let contents = try await session.open()
        let readmeEntry = try #require(contents.entry(for: "readme.txt"))
        let assetsEntry = try #require(contents.entry(for: "assets"))

        let stagingRoot = tempDir.appendingPathComponent("staging-root", isDirectory: true)
        let dropTarget = tempDir.appendingPathComponent("drop-target", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: dropTarget, withIntermediateDirectories: true)

        // Simulate Finder pre-creating a placeholder at destination for readme.txt.
        let readmeDest = dropTarget.appendingPathComponent("readme.txt")
        try Data().write(to: readmeDest)
        let assetsDest = dropTarget.appendingPathComponent("assets")

        try await ArchiveDragPromiseDeliverer.deliver(
            entry: readmeEntry,
            from: session,
            to: readmeDest,
            stagingRoot: stagingRoot
        )
        try await ArchiveDragPromiseDeliverer.deliver(
            entry: assetsEntry,
            from: session,
            to: assetsDest,
            stagingRoot: stagingRoot
        )

        #expect(try String(contentsOf: readmeDest, encoding: .utf8) == "hello drag")
        #expect(try String(contentsOf: assetsDest.appendingPathComponent("logo.txt"), encoding: .utf8) == "nested asset")

        // Staging root must be completely empty after delivery.
        let leftover = try fm.contentsOfDirectory(atPath: stagingRoot.path)
        #expect(leftover.isEmpty)
    }

    @Test("Throws passwordRequired for locked encrypted Entry and leaves zero staging artifacts")
    func lockedEncryptedEntryThrowsAndLeavesNoStaging() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "DragLocked")
        defer { try? fm.removeItem(at: tempDir) }

        let secretFile = tempDir.appendingPathComponent("secret.txt")
        try Data("top-secret".utf8).write(to: secretFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let zipURL = try await engine.compress(
            CompressionRequest(
                sources: [secretFile],
                destinationDirectory: tempDir,
                archiveName: "locked",
                format: .zip,
                encryption: ArchiveEncryption(password: "pass123")
            )
        )

        let session = ArchiveSession(archiveURL: zipURL, engine: engine)
        defer { Task { await session.close() } }
        let contents = try await session.open()
        let secretEntry = try #require(contents.entry(for: "secret.txt"))
        #expect(secretEntry.isEncrypted)

        let stagingRoot = tempDir.appendingPathComponent("staging-root", isDirectory: true)
        let dropTarget = tempDir.appendingPathComponent("drop-target", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: dropTarget, withIntermediateDirectories: true)

        await #expect(throws: ArchiveEngineError.passwordRequired(zipURL)) {
            try await ArchiveDragPromiseDeliverer.deliver(
                entry: secretEntry,
                from: session,
                to: dropTarget.appendingPathComponent("secret.txt"),
                stagingRoot: stagingRoot
            )
        }

        let leftover = try fm.contentsOfDirectory(atPath: stagingRoot.path)
        #expect(leftover.isEmpty)
    }

    @Test("purgeStaleStagingDirectories removes only CrateLoom-Drag-* directories")
    func purgesStaleStagingDirectories() throws {
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "DragPurge")
        defer { try? fm.removeItem(at: tempDir) }

        let staleDir = tempDir.appendingPathComponent("\(ArchiveDragPromiseDeliverer.stagingPrefix)old", isDirectory: true)
        let unrelatedDir = tempDir.appendingPathComponent("keep-me", isDirectory: true)
        try fm.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)

        ArchiveDragPromiseDeliverer.purgeStaleStagingDirectories(in: tempDir)

        #expect(!fm.fileExists(atPath: staleDir.path))
        #expect(fm.fileExists(atPath: unrelatedDir.path))
    }
}
