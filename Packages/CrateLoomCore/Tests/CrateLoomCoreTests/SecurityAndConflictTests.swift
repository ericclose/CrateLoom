import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Symlink Hardening, Smart Extraction Noise Filter & Enriched Conflict Tests")
struct SecurityAndConflictTests {

    @Test("Rejects Archives containing escaping symlinks with unsafeExtractionPath and leaves zero files in destination")
    func rejectsEscapingSymlinkArchiveAndLeavesDestinationEmpty() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "ZipSlipArchive")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let evilTar = tempDir.appendingPathComponent("evil.tar")
        try TestSupport.runTool(
            "/usr/bin/python3",
            args: [
                "-c",
                """
                import io, tarfile
                with tarfile.open("\(evilTar.path)", "w") as tf:
                    data = b"harmless payload"
                    info = tarfile.TarInfo("good.txt")
                    info.size = len(data)
                    tf.addfile(info, io.BytesIO(data))
                    link = tarfile.TarInfo("sub/escape_link")
                    link.type = tarfile.SYMTYPE
                    link.linkname = "../../../etc/passwd"
                    tf.addfile(link)
                """
            ]
        )

        let destDir = tempDir.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        do {
            _ = try await engine.extractAll(from: evilTar, to: destDir, strategy: .smart)
            Issue.record("Expected unsafeExtractionPath error for escaping symlink archive")
        } catch let error as ArchiveEngineError {
            guard case .unsafeExtractionPath(let entryPath, _) = error else {
                Issue.record("Expected unsafeExtractionPath, got: \(error)")
                return
            }
            #expect(entryPath.contains("escape_link"))
        }

        // Destination must remain completely empty (staging purged, zero files placed).
        let remaining = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
        #expect(remaining.isEmpty)
    }

    @Test("validateExtractedLinks allows internal links and rejects escaping relative/absolute symlinks and external hardlinks")
    func validatesSymlinksAndHardlinksInStaging() throws {
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "LinkValidation")
        defer { try? fm.removeItem(at: tempDir) }

        let outsideFile = tempDir.appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outsideFile)

        // 1. Safe internal relative symlink + safe internal hardlink -> should pass.
        let safePayload = tempDir.appendingPathComponent("safe", isDirectory: true)
        let subDir = safePayload.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        let targetFile = safePayload.appendingPathComponent("target.txt")
        try Data("internal".utf8).write(to: targetFile)
        try fm.createSymbolicLink(
            atPath: subDir.appendingPathComponent("good_link").path,
            withDestinationPath: "../target.txt"
        )
        try fm.linkItem(at: targetFile, to: subDir.appendingPathComponent("good_hardlink"))
        try ArchiveEngine.validateExtractedLinks(in: safePayload)

        // 2. Escaping relative symlink -> must throw unsafeExtractionPath.
        let relPayload = tempDir.appendingPathComponent("rel_escape", isDirectory: true)
        let relSub = relPayload.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: relSub, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            atPath: relSub.appendingPathComponent("bad_rel").path,
            withDestinationPath: "../../outside.txt"
        )
        #expect(throws: ArchiveEngineError.self) {
            try ArchiveEngine.validateExtractedLinks(in: relPayload)
        }

        // 3. Escaping absolute symlink -> must throw unsafeExtractionPath.
        let absPayload = tempDir.appendingPathComponent("abs_escape", isDirectory: true)
        try fm.createDirectory(at: absPayload, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            atPath: absPayload.appendingPathComponent("bad_abs").path,
            withDestinationPath: "/etc/passwd"
        )
        #expect(throws: ArchiveEngineError.self) {
            try ArchiveEngine.validateExtractedLinks(in: absPayload)
        }

        // 4. External hardlink -> must throw unsafeExtractionPath.
        let hardPayload = tempDir.appendingPathComponent("hard_escape", isDirectory: true)
        try fm.createDirectory(at: hardPayload, withIntermediateDirectories: true)
        try fm.linkItem(at: outsideFile, to: hardPayload.appendingPathComponent("bad_hardlink"))
        #expect(throws: ArchiveEngineError.self) {
            try ArchiveEngine.validateExtractedLinks(in: hardPayload)
        }
    }

    @Test("Smart Extraction ignores top-level .DS_Store and __MACOSX noise when unwrapping a single folder")
    func smartExtractionFiltersMacOSNoise() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "SmartNoise")
        defer { try? fm.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        let projectDir = srcDir.appendingPathComponent("MyProject", isDirectory: true)
        let macosxDir = srcDir.appendingPathComponent("__MACOSX", isDirectory: true)
        try fm.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: macosxDir, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: projectDir.appendingPathComponent("readme.txt"))
        try Data("dsstore".utf8).write(to: srcDir.appendingPathComponent(".DS_Store"))
        try Data("appledouble".utf8).write(to: macosxDir.appendingPathComponent("._MyProject"))

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let archiveURL = try await engine.compress(
            CompressionRequest(
                sources: [projectDir, macosxDir, srcDir.appendingPathComponent(".DS_Store")],
                destinationDirectory: tempDir,
                archiveName: "wrapper-test",
                format: .zip,
                excludeMacOSMetadata: false
            )
        )

        let destDir = tempDir.appendingPathComponent("dest", isDirectory: true)
        let extracted = try await engine.extractAll(from: archiveURL, to: destDir, strategy: .smart)

        #expect(extracted.count == 1)
        #expect(extracted.first?.lastPathComponent == "MyProject")
        #expect(fm.fileExists(atPath: destDir.appendingPathComponent("MyProject/readme.txt").path))
        #expect(!fm.fileExists(atPath: destDir.appendingPathComponent("wrapper-test").path))
        #expect(!fm.fileExists(atPath: destDir.appendingPathComponent(".DS_Store").path))
        #expect(!fm.fileExists(atPath: destDir.appendingPathComponent("__MACOSX").path))
    }

    @Test("Conflict resolution carries size/date metadata and honors Overwrite if Newer with Apply to all")
    func overwriteIfNewerWithApplyToAllAndMetadata() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "ConflictNewer")
        defer { try? fm.removeItem(at: tempDir) }

        let oldDate = Date(timeIntervalSince1970: 1_600_000_000) // 2020-09-13
        let newDate = Date(timeIntervalSince1970: 1_750_000_000) // 2025-06-15

        // Build archive containing two files with distinct timestamps.
        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let incomingOlderURL = srcDir.appendingPathComponent("a_incoming_older.txt")
        let incomingNewerURL = srcDir.appendingPathComponent("b_incoming_newer.txt")
        try Data("incoming-old".utf8).write(to: incomingOlderURL)
        try Data("incoming-brand-new-content".utf8).write(to: incomingNewerURL)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: incomingOlderURL.path)
        try fm.setAttributes([.modificationDate: newDate], ofItemAtPath: incomingNewerURL.path)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let zipURL = try await engine.compress(
            CompressionRequest(
                sources: [incomingOlderURL, incomingNewerURL],
                destinationDirectory: tempDir,
                archiveName: "conflict-pack",
                format: .zip
            )
        )

        // Prepare destination with pre-existing conflicting files.
        let destDir = tempDir.appendingPathComponent("dest", isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let existingNewerURL = destDir.appendingPathComponent("a_incoming_older.txt")
        let existingOlderURL = destDir.appendingPathComponent("b_incoming_newer.txt")
        try Data("keep-existing-newer".utf8).write(to: existingNewerURL)
        try Data("stale".utf8).write(to: existingOlderURL)
        try fm.setAttributes([.modificationDate: newDate], ofItemAtPath: existingNewerURL.path)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: existingOlderURL.path)

        let recorder = ConflictRecorder()
        _ = try await engine.extractEntries(
            ["a_incoming_older.txt", "b_incoming_newer.txt"],
            from: zipURL,
            to: destDir,
            onConflict: { conflict in
                recorder.record(conflict)
                return ConflictDecision(action: .overwriteIfNewer, applyToAll: true)
            }
        )

        let captured = recorder.snapshot()
        #expect(captured.count == 1) // Apply to all prevented prompting a second time
        let firstConflict = try #require(captured.first)
        #expect(firstConflict.existingSize != nil)
        #expect(firstConflict.incomingSize != nil)
        #expect(firstConflict.existingModifiedDate != nil)
        #expect(firstConflict.incomingModifiedDate != nil)

        // a_incoming_older.txt was older than existing -> preserved existing content.
        #expect(try String(contentsOf: existingNewerURL, encoding: .utf8) == "keep-existing-newer")
        // b_incoming_newer.txt was newer than existing -> overwritten with incoming content.
        #expect(try String(contentsOf: existingOlderURL, encoding: .utf8) == "incoming-brand-new-content")
    }
}

private final class ConflictRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var conflicts: [FileConflict] = []

    func record(_ conflict: FileConflict) {
        lock.lock()
        conflicts.append(conflict)
        lock.unlock()
    }

    func snapshot() -> [FileConflict] {
        lock.lock()
        defer { lock.unlock() }
        return conflicts
    }
}
