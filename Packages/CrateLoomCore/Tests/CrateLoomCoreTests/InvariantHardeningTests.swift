import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Security & Concurrency Invariant Hardening Tests (#51)")
struct InvariantHardeningTests {

    @Test("Selective extractEntries rejects nested relative symlink that would escape destination when flattened")
    func selectiveExtractRejectsFlattenedRelativeSymlinkEscape() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "FlattenedSymlink")
        defer { try? fm.removeItem(at: tempDir) }

        // Counterexample #1: `a/b/escape -> ..` is inside payloadDir (`payloadDir/a`),
        // but flattening `a/b/escape` into `dest/escape` would point to `dest`'s parent!
        let tarURL = tempDir.appendingPathComponent("nested-link.tar")
        try TestSupport.runTool(
            "/usr/bin/python3",
            args: [
                "-c",
                """
                import io, tarfile
                with tarfile.open("\(tarURL.path)", "w") as tf:
                    data = b"ok"
                    f = tarfile.TarInfo("a/good.txt")
                    f.size = len(data)
                    tf.addfile(f, io.BytesIO(data))
                    link = tarfile.TarInfo("a/b/escape")
                    link.type = tarfile.SYMTYPE
                    link.linkname = ".."
                    tf.addfile(link)
                """
            ]
        )

        let destDir = tempDir.appendingPathComponent("dest", isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        await #expect(throws: ArchiveEngineError.self) {
            _ = try await engine.extractEntries(["a/good.txt", "a/b/escape"], from: tarURL, to: destDir)
        }

        // All-or-nothing: zero files placed in destination.
        #expect(try fm.contentsOfDirectory(atPath: destDir.path).isEmpty)
    }

    @Test("extractSingleEntry (Quick Look preview path) rejects escaping symlinks and leaves zero preview artifacts")
    func extractSingleEntryRejectsEscapingSymlink() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "PreviewSymlink")
        defer { try? fm.removeItem(at: tempDir) }

        let tarURL = tempDir.appendingPathComponent("preview-evil.tar")
        try TestSupport.runTool(
            "/usr/bin/python3",
            args: [
                "-c",
                """
                import tarfile
                with tarfile.open("\(tarURL.path)", "w") as tf:
                    link = tarfile.TarInfo("secret_link.txt")
                    link.type = tarfile.SYMTYPE
                    link.linkname = "/etc/passwd"
                    tf.addfile(link)
                """
            ]
        )

        let cacheDir = tempDir.appendingPathComponent("preview-cache", isDirectory: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        do {
            _ = try await engine.extractSingleEntry("secret_link.txt", from: tarURL, to: cacheDir)
            Issue.record("Expected unsafeExtractionPath for escaping symlink in extractSingleEntry")
        } catch let error as ArchiveEngineError {
            guard case .unsafeExtractionPath = error else {
                Issue.record("Expected unsafeExtractionPath, got: \(error)")
                return
            }
        }

        // No symlink or partial file left in preview cache.
        #expect(try fm.contentsOfDirectory(atPath: cacheDir.path).isEmpty)
    }

    @Test("ArchiveWriteCoordinator serializes concurrent writes accessed via real path and symlink alias")
    func writeCoordinatorSerializesSymlinkAliases() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "AliasLock")
        defer { try? fm.removeItem(at: tempDir) }

        let baseFile = tempDir.appendingPathComponent("base.txt")
        let addA = tempDir.appendingPathComponent("a.txt")
        let addB = tempDir.appendingPathComponent("b.txt")
        try Data("base".utf8).write(to: baseFile)
        try Data("alpha".utf8).write(to: addA)
        try Data("beta".utf8).write(to: addB)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let realZip = try await engine.compress(
            CompressionRequest(sources: [baseFile], destinationDirectory: tempDir, archiveName: "real", format: .zip)
        )
        let aliasZip = tempDir.appendingPathComponent("alias.zip")
        try fm.createSymbolicLink(at: aliasZip, withDestinationURL: realZip)

        // Concurrently mutate the same archive through realZip and aliasZip.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await engine.addSources([addA], in: realZip)
            }
            group.addTask {
                try await engine.addSources([addB], in: aliasZip)
            }
            try await group.waitForAll()
        }

        let contents = try await engine.openArchive(at: realZip)
        #expect(contents.entry(for: "base.txt") != nil)
        #expect(contents.entry(for: "a.txt") != nil)
        #expect(contents.entry(for: "b.txt") != nil)
    }

    @Test("PreviewCache active session registry and minimumAgeSeconds protect live caches from concurrent purge")
    func previewCacheProtectsActiveAndFreshSessionsFromPurge() throws {
        let fm = FileManager.default
        let cacheRoot = try TestSupport.makeTempDir(prefix: "CacheTOCTOU")
        defer { try? fm.removeItem(at: cacheRoot) }

        // Active session registered via ensureDirectory() must survive purge even without being in `excluding`.
        let activeCache = PreviewCache(rootDirectory: cacheRoot)
        let activeDir = try activeCache.ensureDirectory()
        defer { activeCache.cleanup() }
        try Data("live".utf8).write(to: activeDir.appendingPathComponent("nested.zip"))

        // Unregistered fresh directory must survive purge when minimumAgeSeconds > 0, and be removed when 0.
        let orphanDir = cacheRoot.appendingPathComponent("orphan-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: orphanDir, withIntermediateDirectories: true)

        PreviewCache.purgeStaleCaches(in: cacheRoot, excluding: [], minimumAgeSeconds: 60)
        #expect(fm.fileExists(atPath: activeDir.path))
        #expect(fm.fileExists(atPath: orphanDir.path))

        PreviewCache.purgeStaleCaches(in: cacheRoot, excluding: [], minimumAgeSeconds: 0)
        #expect(fm.fileExists(atPath: activeDir.path))
        #expect(!fm.fileExists(atPath: orphanDir.path))
    }
}
