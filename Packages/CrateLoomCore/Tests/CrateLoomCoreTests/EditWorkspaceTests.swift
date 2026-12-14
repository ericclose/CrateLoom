import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Edit Workspace & External Writeback Tests")
struct EditWorkspaceTests {
    @Test(
        "Detects external edits in Edit Workspace, writes back into .zip/.7z, and stays isolated from Preview Cache",
        arguments: [EditableArchiveFormat.zip, EditableArchiveFormat.sevenZip]
    )
    func detectsExternalEditAndWritesBack(format: EditableArchiveFormat) async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEditWS")
        let previewRoot = try TestSupport.makeTempDir(prefix: "CrateLoomPrevRoot")
        let editRoot = try TestSupport.makeTempDir(prefix: "CrateLoomEditRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: previewRoot)
            try? FileManager.default.removeItem(at: editRoot)
        }

        let docsDir = tempDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try Data("original text".utf8).write(to: docsDir.appendingPathComponent("note.txt"))

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let req = try CompressionRequest.makeDefault(for: [docsDir], format: format.asCompressionFormat)
        let archiveURL = try await engine.compress(req)

        let session = ArchiveSession(
            archiveURL: archiveURL,
            engine: engine,
            previewCacheRoot: previewRoot,
            editWorkspaceRoot: editRoot
        )
        let contents = try await session.open()
        let docsEntry = try #require(contents.rootEntries.first { $0.name == "docs" })
        let noteEntry = try #require(docsEntry.children?.first { $0.name == "note.txt" })

        // Preview Cache and Edit Workspace live in strictly separate directories
        let previewURL = try await session.extractForPreview(entry: noteEntry)
        let changeRecorder = EditChangeRecorder()
        let tracked = try await session.openForEditing(entry: noteEntry) { modified in
            changeRecorder.record(modified)
        }
        #expect(tracked.localURL.standardizedFileURL != previewURL.standardizedFileURL)
        #expect(tracked.localURL.path.hasPrefix(editRoot.standardizedFileURL.path))
        #expect(previewURL.path.hasPrefix(previewRoot.standardizedFileURL.path))

        // Simulate external editor saving updated contents via atomic write (like TextEdit/VS Code)
        try Data("edited by external app!".utf8).write(to: tracked.localURL, options: .atomic)

        // Wait briefly for DispatchSource watcher debounce
        try await changeRecorder.waitForChange(timeout: .seconds(2))
        #expect(changeRecorder.events.last?.entryPath == "docs/note.txt")
        #expect(await session.hasUnappliedEdits() == true)

        // Write back atomically into the Editable Archive
        let refreshed = try await session.writeBackEdit(for: "docs/note.txt")
        #expect(await session.hasUnappliedEdits() == false)
        let updatedDocs = try #require(refreshed.rootEntries.first { $0.name == "docs" })
        let updatedNote = try #require(updatedDocs.children?.first { $0.name == "note.txt" })
        #expect(updatedNote.uncompressedSize == UInt64("edited by external app!".utf8.count))

        // Verify the actual bytes inside the Archive on disk
        let verifyDir = tempDir.appendingPathComponent("verify-\(format.rawValue)", isDirectory: true)
        _ = try await engine.extractEntries(["docs/note.txt"], from: archiveURL, to: verifyDir)
        #expect(try Data(contentsOf: verifyDir.appendingPathComponent("note.txt")) == Data("edited by external app!".utf8))

        // Closing the ArchiveSession cleans up the Edit Workspace directory
        let workspaceFile = tracked.localURL
        await session.close()
        #expect(!FileManager.default.fileExists(atPath: workspaceFile.path))
    }

    @Test(
        "Re-encrypts written-back content in an encrypted .zip or .7z Archive using the ArchiveSession password",
        arguments: [EditableArchiveFormat.zip, EditableArchiveFormat.sevenZip]
    )
    func writesBackEncryptedArchive(format: EditableArchiveFormat) async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncEditWS")
        let editRoot = try TestSupport.makeTempDir(prefix: "CrateLoomEncEditRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: editRoot)
        }

        let secretFile = tempDir.appendingPathComponent("secret.txt")
        try Data("v1 secret".utf8).write(to: secretFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        var req = try CompressionRequest.makeDefault(for: [secretFile], format: format.asCompressionFormat)
        req.encryption = ArchiveEncryption(password: "WritebackPass!", encryptHeaders: false)
        let encArchive = try await engine.compress(req)

        let session = ArchiveSession(archiveURL: encArchive, engine: engine, editWorkspaceRoot: editRoot)
        let contents = try await session.open()
        let entry = try #require(contents.rootEntries.first { $0.name == "secret.txt" })

        // Locked session requires password before opening for edit
        await #expect(throws: ArchiveEngineError.passwordRequired(encArchive)) {
            _ = try await session.openForEditing(entry: entry)
        }

        try await session.verifyAndStorePassword("WritebackPass!")
        let tracked = try await session.openForEditing(entry: entry)
        try Data("v2 updated secret".utf8).write(to: tracked.localURL, options: .atomic)

        let afterWriteback = try await session.writeBackEdit(for: "secret.txt")
        let updatedEntry = try #require(afterWriteback.rootEntries.first { $0.name == "secret.txt" })
        #expect(updatedEntry.isEncrypted == true)
        #expect(updatedEntry.uncompressedSize == UInt64("v2 updated secret".utf8.count))

        // Verify encrypted content decodes with original password
        let verifyDir = tempDir.appendingPathComponent("verify-enc-\(format.rawValue)", isDirectory: true)
        _ = try await engine.extractEntries(["secret.txt"], from: encArchive, to: verifyDir, password: "WritebackPass!")
        #expect(try Data(contentsOf: verifyDir.appendingPathComponent("secret.txt")) == Data("v2 updated secret".utf8))

        await session.close()
        #expect(!FileManager.default.fileExists(atPath: tracked.localURL.path))
    }

    @Test("Supports automatic callback-triggered writeback on external file save")
    func supportsAutoWritebackOnExternalSave() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomAutoWB")
        let editRoot = try TestSupport.makeTempDir(prefix: "CrateLoomAutoWBRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: editRoot)
        }

        let fileURL = tempDir.appendingPathComponent("auto.txt")
        try Data("before".utf8).write(to: fileURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let req = try CompressionRequest.makeDefault(for: [fileURL], format: .zip)
        let zipURL = try await engine.compress(req)

        let session = ArchiveSession(archiveURL: zipURL, engine: engine, editWorkspaceRoot: editRoot)
        let contents = try await session.open()
        let entry = try #require(contents.rootEntries.first { $0.name == "auto.txt" })

        let writebackCompleted = EditChangeRecorder()
        let tracked = try await session.openForEditing(entry: entry) { modified in
            Task {
                _ = try? await session.writeBackEdit(for: modified.entryPath)
                writebackCompleted.record(modified)
            }
        }

        try Data("auto-synced content".utf8).write(to: tracked.localURL, options: .atomic)
        try await writebackCompleted.waitForChange(timeout: .seconds(3))

        #expect(await session.hasUnappliedEdits() == false)
        let verifyDir = tempDir.appendingPathComponent("verify-auto", isDirectory: true)
        _ = try await engine.extractEntries(["auto.txt"], from: zipURL, to: verifyDir)
        #expect(try Data(contentsOf: verifyDir.appendingPathComponent("auto.txt")) == Data("auto-synced content".utf8))
        await session.close()
    }

    @Test("Ignoring an edit clears unapplied status without modifying the Archive")
    func ignoreEditLeavesArchiveUntouched() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomIgnoreEdit")
        let editRoot = try TestSupport.makeTempDir(prefix: "CrateLoomIgnoreRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: editRoot)
        }

        let fileURL = tempDir.appendingPathComponent("keep.txt")
        try Data("original".utf8).write(to: fileURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let req = try CompressionRequest.makeDefault(for: [fileURL], format: .zip)
        let zipURL = try await engine.compress(req)

        let session = ArchiveSession(archiveURL: zipURL, engine: engine, editWorkspaceRoot: editRoot)
        let contents = try await session.open()
        let entry = try #require(contents.rootEntries.first { $0.name == "keep.txt" })

        let tracked = try await session.openForEditing(entry: entry)
        try Data("ignored change".utf8).write(to: tracked.localURL)
        #expect(await session.hasUnappliedEdits() == true)

        await session.ignoreEdit(for: "keep.txt")
        #expect(await session.hasUnappliedEdits() == false)

        let verifyDir = tempDir.appendingPathComponent("verify-ignore", isDirectory: true)
        _ = try await engine.extractEntries(["keep.txt"], from: zipURL, to: verifyDir)
        #expect(try Data(contentsOf: verifyDir.appendingPathComponent("keep.txt")) == Data("original".utf8))
        await session.close()
    }
}

private final class EditChangeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TrackedEdit] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var events: [TrackedEdit] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ edit: TrackedEdit) {
        lock.lock()
        recorded.append(edit)
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending {
            waiter.resume()
        }
    }

    func waitForChange(timeout: Duration) async throws {
        if !events.isEmpty { return }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    self.lock.lock()
                    if !self.recorded.isEmpty {
                        self.lock.unlock()
                        continuation.resume()
                    } else {
                        self.waiters.append(continuation)
                        self.lock.unlock()
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw NSError(domain: "EditWorkspaceTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for file change"])
            }
            _ = try await group.next()
            group.cancelAll()
        }
    }
}
