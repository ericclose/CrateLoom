import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Structural In-Archive Editing Tests")
struct StructuralEditingTests {
    @Test(
        "Supports add, new folder, rename, delete, and duplicate conflicts (Replace, Keep Both, Skip + Apply to All) on Editable Archives",
        arguments: [EditableArchiveFormat.zip, EditableArchiveFormat.sevenZip]
    )
    func structuralEditingCRUDAndConflicts(format: EditableArchiveFormat) async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEditTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let initialFile = tempDir.appendingPathComponent("hello.txt")
        try Data("v1".utf8).write(to: initialFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let req = try CompressionRequest.makeDefault(for: [initialFile], format: format.asCompressionFormat)
        let archiveURL = try await engine.compress(req)

        let session = ArchiveSession(archiveURL: archiveURL, engine: engine)
        _ = try await session.open()

        // 1. Create empty folder
        let afterFolder = try await session.createFolder(named: "docs", in: "")
        let docsEntry = try #require(afterFolder.rootEntries.first { $0.name == "docs" })
        #expect(docsEntry.isDirectory == true)

        // 2. Add file into docs/
        let addedFile = tempDir.appendingPathComponent("guide.txt")
        try Data("guide-v1".utf8).write(to: addedFile)
        let afterAdd = try await session.addSources([addedFile], into: "docs")
        let docsAfterAdd = try #require(afterAdd.rootEntries.first { $0.name == "docs" })
        #expect(docsAfterAdd.children?.map(\.name) == ["guide.txt"])

        // 3. Add duplicate with Keep Both -> guide (2).txt
        try Data("guide-v2".utf8).write(to: addedFile)
        let afterKeepBoth = try await session.addSources([addedFile], into: "docs", onConflict: { _ in
            ConflictDecision(action: .keepBoth, applyToAll: false)
        })
        let docsAfterKeep = try #require(afterKeepBoth.rootEntries.first { $0.name == "docs" })
        #expect(docsAfterKeep.children?.map(\.name) == ["guide (2).txt", "guide.txt"])

        // 4. Add duplicate with Replace -> overwrites guide.txt content
        try Data("guide-v3".utf8).write(to: addedFile)
        _ = try await session.addSources([addedFile], into: "docs", onConflict: { _ in
            ConflictDecision(action: .replace, applyToAll: false)
        })
        let verifyDir = tempDir.appendingPathComponent("verify-\(format.rawValue)", isDirectory: true)
        _ = try await engine.extractEntries(["docs/guide.txt"], from: archiveURL, to: verifyDir)
        #expect(try Data(contentsOf: verifyDir.appendingPathComponent("guide.txt")) == Data("guide-v3".utf8))

        // 5. Add multiple duplicates with Skip + Apply to All -> prompts once and leaves guide.txt untouched
        let dup2 = tempDir.appendingPathComponent("guide (2).txt")
        try Data("should-skip-1".utf8).write(to: addedFile)
        try Data("should-skip-2".utf8).write(to: dup2)
        let skipCounter = SkipPromptCounter()
        _ = try await session.addSources([addedFile, dup2], into: "docs", onConflict: { _ in
            skipCounter.increment()
            return ConflictDecision(action: .skip, applyToAll: true)
        })
        #expect(skipCounter.value == 1)
        let verifySkipDir = tempDir.appendingPathComponent("verify-skip-\(format.rawValue)", isDirectory: true)
        _ = try await engine.extractEntries(["docs/guide.txt"], from: archiveURL, to: verifySkipDir)
        #expect(try Data(contentsOf: verifySkipDir.appendingPathComponent("guide.txt")) == Data("guide-v3".utf8))

        // 6. Rename docs/guide (2).txt -> docs/notes.txt
        let afterRename = try await session.renameEntry(at: "docs/guide (2).txt", to: "notes.txt")
        let docsAfterRename = try #require(afterRename.rootEntries.first { $0.name == "docs" })
        #expect(docsAfterRename.children?.map(\.name) == ["guide.txt", "notes.txt"])

        // 7. Delete docs/notes.txt
        let afterDelete = try await session.deleteEntries(["docs/notes.txt"])
        let docsAfterDelete = try #require(afterDelete.rootEntries.first { $0.name == "docs" })
        #expect(docsAfterDelete.children?.map(\.name) == ["guide.txt"])
    }

    @Test(
        "Re-encrypts added Entries using the ArchiveSession password on .zip and .7z, and rejects Read-Only edits",
        arguments: [EditableArchiveFormat.zip, EditableArchiveFormat.sevenZip]
    )
    func reencryptsAdditionsAndRejectsReadOnly(format: EditableArchiveFormat) async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncEdit")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileA = tempDir.appendingPathComponent("a.txt")
        let fileB = tempDir.appendingPathComponent("b.txt")
        try Data("secret-a".utf8).write(to: fileA)
        try Data("secret-b".utf8).write(to: fileB)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        var encReq = try CompressionRequest.makeDefault(for: [fileA], format: format.asCompressionFormat)
        encReq.encryption = ArchiveEncryption(password: "EditSecret99", encryptHeaders: false)
        let encArchive = try await engine.compress(encReq)

        let session = ArchiveSession(archiveURL: encArchive, engine: engine)
        _ = try await session.open()

        // Locked session requires password before editing
        await #expect(throws: ArchiveEngineError.passwordRequired(encArchive)) {
            _ = try await session.addSources([fileB], into: "")
        }

        // After unlocking, added Entry is automatically encrypted with the session password
        try await session.verifyAndStorePassword("EditSecret99")
        let updated = try await session.addSources([fileB], into: "")
        let entryB = try #require(updated.rootEntries.first { $0.name == "b.txt" })
        #expect(entryB.isEncrypted == true)

        // Read-Only Archive (.tar.gz) rejects structural edits
        let tgz = tempDir.appendingPathComponent("ro.tar.gz")
        try TestSupport.runTool("/usr/bin/tar", args: ["-czf", tgz.path, "-C", tempDir.path, "a.txt"], env: ["COPYFILE_DISABLE": "1"])
        await #expect(throws: ArchiveEngineError.readOnlyArchive(tgz)) {
            try await engine.deleteEntries(["a.txt"], from: tgz)
        }
    }

    @Test(
        "Serializes concurrent writes to the same .zip or .7z Archive without corruption",
        arguments: [EditableArchiveFormat.zip, EditableArchiveFormat.sevenZip]
    )
    func serializesConcurrentWritesToSameArchive(format: EditableArchiveFormat) async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomSerialWrite")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let seed = tempDir.appendingPathComponent("seed.txt")
        try Data("seed".utf8).write(to: seed)
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let req = try CompressionRequest.makeDefault(for: [seed], format: format.asCompressionFormat)
        let archiveURL = try await engine.compress(req)

        let files: [URL] = try (1...4).map { idx in
            let url = tempDir.appendingPathComponent("file-\(idx).txt")
            try Data("payload-\(idx)".utf8).write(to: url)
            return url
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for file in files {
                group.addTask {
                    try await engine.addSources([file], into: "", in: archiveURL)
                }
            }
            try await group.waitForAll()
        }

        let finalContents = try await engine.openArchive(at: archiveURL)
        let names = Set(finalContents.rootEntries.map(\.name))
        #expect(names == Set(["seed.txt", "file-1.txt", "file-2.txt", "file-3.txt", "file-4.txt"]))
    }

    @Test("Fast in-process ZIP rename handles same-length, length-changing, nested folder, and Unicode renames without spawning 7zz and passes 7zz integrity check")
    func fastInProcessZipRenameWithoutSevenZip() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "FastZipRename")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let docsDir = tempDir.appendingPathComponent("docs", isDirectory: true)
        let subDir = docsDir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let alphaPayload = Data("alpha payload content".utf8)
        let betaPayload = Data((0..<131_072).map { UInt8($0 & 0xFF) })
        let keepPayload = Data("untouched sibling file".utf8)

        try alphaPayload.write(to: subDir.appendingPathComponent("alpha.txt"))
        try betaPayload.write(to: docsDir.appendingPathComponent("beta.bin"))
        try keepPayload.write(to: tempDir.appendingPathComponent("keep.txt"))

        let realEngine = ArchiveEngine(sevenZipURL: sevenZip)
        let zipURL = try await realEngine.compress(
            CompressionRequest(
                sources: [docsDir, tempDir.appendingPathComponent("keep.txt")],
                destinationDirectory: tempDir,
                archiveName: "fastrename",
                format: .zip
            )
        )

        // Point engine at a nonexistent 7zz path to prove all three renames execute 100% in-process.
        let offlineEngine = ArchiveEngine(sevenZipURL: URL(fileURLWithPath: "/nonexistent/7zz"))

        // 1. Same-length in-place rename
        try await offlineEngine.renameEntry(at: "docs/sub/alpha.txt", to: "omega.txt", in: zipURL)
        // 2. Longer multi-byte Unicode rename
        try await offlineEngine.renameEntry(at: "docs/sub/omega.txt", to: "文档_重命名_🚀.txt", in: zipURL)
        // 3. Shorter nested folder rename (updates folder + all descendants)
        try await offlineEngine.renameEntry(at: "docs", to: "d", in: zipURL)

        // Verify with real 7zz integrity check!
        let integrity = try await realEngine.testArchive(at: zipURL)
        #expect(integrity.passed)

        let opened = try await realEngine.openArchive(at: zipURL)
        #expect(opened.entry(for: "d/sub/文档_重命名_🚀.txt") != nil)
        #expect(opened.entry(for: "d/beta.bin") != nil)
        #expect(opened.entry(for: "keep.txt") != nil)
        #expect(opened.entry(for: "docs") == nil)

        // Extract and verify byte-for-byte payload integrity.
        let outDir = tempDir.appendingPathComponent("out", isDirectory: true)
        let extractedRoots = try await realEngine.extractAll(from: zipURL, to: outDir, strategy: .smart)
        let extractedBase = try #require(extractedRoots.first)
        #expect(try Data(contentsOf: extractedBase.appendingPathComponent("d/sub/文档_重命名_🚀.txt")) == alphaPayload)
        #expect(try Data(contentsOf: extractedBase.appendingPathComponent("d/beta.bin")) == betaPayload)
        #expect(try Data(contentsOf: extractedBase.appendingPathComponent("keep.txt")) == keepPayload)
    }

    @Test("Encrypted and ZIP64 ZIPs fall back cleanly to 7zz without mutating the archive on bailout")
    func encryptedAndZip64Fallback() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "ZipRenameFallback")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let noteURL = tempDir.appendingPathComponent("secret.txt")
        let notePayload = Data("top secret text".utf8)
        try notePayload.write(to: noteURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let encryptedZip = try await engine.compress(
            CompressionRequest(
                sources: [noteURL],
                destinationDirectory: tempDir,
                archiveName: "encrypted",
                format: .zip,
                encryption: ArchiveEncryption(password: "pass123", encryptHeaders: false)
            )
        )

        // Direct in-process renamer must decline encrypted ZIPs cleanly.
        let probeCopy = tempDir.appendingPathComponent("probe.zip")
        try FileManager.default.copyItem(at: encryptedZip, to: probeCopy)
        let handled = try InProcessZipRenamer.tryRename(
            from: "secret.txt",
            to: "renamed.txt",
            sourceArchiveURL: encryptedZip,
            tempArchiveURL: probeCopy
        )
        #expect(!handled)

        // Full renameEntry transparently falls back to 7zz and succeeds.
        try await engine.renameEntry(at: "secret.txt", to: "renamed.txt", in: encryptedZip, password: "pass123")
        let integrity = try await engine.testArchive(at: encryptedZip, password: "pass123")
        #expect(integrity.passed)
        let contents = try await engine.openArchive(at: encryptedZip, password: "pass123")
        #expect(contents.entry(for: "renamed.txt") != nil)

        // Synthetic ZIP64 EOCD sentinel (entryCount == 0xFFFF) must also decline cleanly without mutating file.
        var zip64Stub = Data(repeating: 0, count: 42)
        zip64Stub[20] = 0x50; zip64Stub[21] = 0x4B; zip64Stub[22] = 0x05; zip64Stub[23] = 0x06 // EOCD
        zip64Stub[28] = 0xFF; zip64Stub[29] = 0xFF // disk entries sentinel
        zip64Stub[30] = 0xFF; zip64Stub[31] = 0xFF // total entries sentinel
        let zip64URL = tempDir.appendingPathComponent("zip64.zip")
        let zip64Temp = tempDir.appendingPathComponent("zip64-temp.zip")
        try zip64Stub.write(to: zip64URL)
        try zip64Stub.write(to: zip64Temp)
        let handledZip64 = try InProcessZipRenamer.tryRename(
            from: "a.txt",
            to: "b.txt",
            sourceArchiveURL: zip64URL,
            tempArchiveURL: zip64Temp
        )
        #expect(!handledZip64)
        #expect(try Data(contentsOf: zip64Temp) == zip64Stub)
    }
}

private final class SkipPromptCounter: @unchecked Sendable {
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
