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
