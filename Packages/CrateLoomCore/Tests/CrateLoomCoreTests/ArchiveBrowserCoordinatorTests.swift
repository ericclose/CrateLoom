import Foundation
import Testing
@testable import CrateLoomCore

@MainActor
private final class FakeBrowserDialogAdapter: ArchiveBrowserDialogAdapter {
    var passwordResponses: [String?]
    var unappliedResolution: UnappliedEditsResolution = .discardAndContinue
    var onPromptPassword: (@MainActor (URL, String?) async -> String?)?

    private(set) var passwordPrompts: [(url: URL, errorMessage: String?)] = []
    private(set) var unappliedPromptCount = 0

    init(passwordResponses: [String?] = [], unappliedResolution: UnappliedEditsResolution = .discardAndContinue) {
        self.passwordResponses = passwordResponses
        self.unappliedResolution = unappliedResolution
    }

    func promptPassword(for archiveURL: URL, errorMessage: String?) async -> String? {
        passwordPrompts.append((archiveURL, errorMessage))
        if let onPromptPassword {
            return await onPromptPassword(archiveURL, errorMessage)
        }
        guard !passwordResponses.isEmpty else { return nil }
        return passwordResponses.removeFirst()
    }

    func confirmUnappliedEdits() async -> UnappliedEditsResolution {
        unappliedPromptCount += 1
        return unappliedResolution
    }
}

@Suite("Archive Browser Coordinator Tests")
struct ArchiveBrowserCoordinatorTests {
    private func makeEngine() throws -> ArchiveEngine {
        ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())
    }

    @Test("Opens Header-Encrypted .7z Archive after wrong-password retry and marks session unlocked")
    @MainActor
    func opensHeaderEncryptedArchiveWithRetry() async throws {
        let engine = try makeEngine()
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-Coord-Enc")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let fileURL = fixture.appendingPathComponent("secret.txt")
        try Data("top secret".utf8).write(to: fileURL)
        let archiveURL = try await engine.compress(
            CompressionRequest(
                sources: [fileURL],
                destinationDirectory: fixture,
                archiveName: "vault",
                format: .sevenZip,
                encryption: ArchiveEncryption(password: "open-sesame", encryptHeaders: true)
            )
        )

        let dialog = FakeBrowserDialogAdapter(passwordResponses: ["wrong-pass", "open-sesame"])
        let coordinator = ArchiveBrowserCoordinator(
            engineProvider: { engine },
            dialogAdapter: dialog,
            wrongPasswordMessage: "Incorrect password."
        )
        defer { coordinator.closeSession() }

        try await coordinator.openArchive(at: archiveURL)

        #expect(coordinator.isInArchiveMode == true)
        #expect(coordinator.isSessionUnlocked == true)
        #expect(coordinator.contents?.rootEntries.map(\.name) == ["secret.txt"])
        #expect(dialog.passwordPrompts.count == 2)
        #expect(dialog.passwordPrompts[0].errorMessage == nil)
        #expect(dialog.passwordPrompts[1].errorMessage == "Incorrect password.")
    }

    @Test("Cancelling password prompt leaves coordinator outside Archive mode")
    @MainActor
    func cancellingPasswordPromptDoesNotActivateSession() async throws {
        let engine = try makeEngine()
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-Coord-Cancel")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let fileURL = fixture.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: fileURL)
        let archiveURL = try await engine.compress(
            CompressionRequest(
                sources: [fileURL],
                destinationDirectory: fixture,
                archiveName: "locked",
                format: .sevenZip,
                encryption: ArchiveEncryption(password: "pw123", encryptHeaders: true)
            )
        )

        let dialog = FakeBrowserDialogAdapter(passwordResponses: [nil])
        let coordinator = ArchiveBrowserCoordinator(engineProvider: { engine }, dialogAdapter: dialog)
        defer { coordinator.closeSession() }

        try await coordinator.openArchive(at: archiveURL)

        #expect(coordinator.isInArchiveMode == false)
        #expect(coordinator.session == nil)
        #expect(dialog.passwordPrompts.count == 1)
    }

    @Test("Unlocks encrypted ZIP on demand via withActiveSessionUnlockRetry and retries operation")
    @MainActor
    func unlocksEncryptedZipOnDemandAndRetriesOperation() async throws {
        let engine = try makeEngine()
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-Coord-ZipRetry")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let fileURL = fixture.appendingPathComponent("report.txt")
        try Data("quarterly numbers".utf8).write(to: fileURL)
        let zipURL = try await engine.compress(
            CompressionRequest(
                sources: [fileURL],
                destinationDirectory: fixture,
                archiveName: "reports",
                format: .zip,
                encryption: ArchiveEncryption(password: "zip-secret", encryptHeaders: false)
            )
        )

        let dialog = FakeBrowserDialogAdapter(passwordResponses: ["nope", "zip-secret"])
        let coordinator = ArchiveBrowserCoordinator(engineProvider: { engine }, dialogAdapter: dialog)
        defer { coordinator.closeSession() }

        // ZIP listing succeeds without password; content extraction triggers passwordRequired.
        try await coordinator.openArchive(at: zipURL)
        #expect(coordinator.isInArchiveMode == true)
        #expect(coordinator.isSessionUnlocked == false)

        let entry = try #require(coordinator.contents?.rootEntries.first)
        let previewURL: URL? = try await coordinator.withActiveSessionUnlockRetry { session in
            try await session.extractForPreview(entry: entry)
        }

        let extracted = try #require(previewURL)
        #expect(try Data(contentsOf: extracted) == Data("quarterly numbers".utf8))
        #expect(coordinator.isSessionUnlocked == true)
        #expect(dialog.passwordPrompts.count == 2)
    }

    @Test("Drills into Nested Archive and pops cleanly back to parent Archive Session")
    @MainActor
    func drillsIntoNestedArchiveAndPopsBack() async throws {
        let engine = try makeEngine()
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-Coord-Nested")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let innerFile = fixture.appendingPathComponent("inside.txt")
        try Data("deep payload".utf8).write(to: innerFile)
        let innerZip = try await engine.compress(
            CompressionRequest(
                sources: [innerFile],
                destinationDirectory: fixture,
                archiveName: "inner",
                format: .zip
            )
        )
        let outerZip = try await engine.compress(
            CompressionRequest(
                sources: [innerZip],
                destinationDirectory: fixture,
                archiveName: "outer",
                format: .zip
            )
        )

        let dialog = FakeBrowserDialogAdapter()
        let coordinator = ArchiveBrowserCoordinator(engineProvider: { engine }, dialogAdapter: dialog)
        defer { coordinator.closeSession() }

        try await coordinator.openArchive(at: outerZip)
        #expect(coordinator.isViewingNestedArchive == false)
        let nestedEntry = try #require(coordinator.contents?.rootEntries.first)
        #expect(nestedEntry.isNestedArchive == true)

        try await coordinator.openNestedArchive(nestedEntry)
        #expect(coordinator.isViewingNestedArchive == true)
        #expect(coordinator.contents?.rootEntries.map(\.name) == ["inside.txt"])

        await coordinator.popNestedArchiveLayer()
        #expect(coordinator.isViewingNestedArchive == false)
        #expect(coordinator.contents?.url.standardizedFileURL == outerZip.standardizedFileURL)
    }

    @Test("Honors unapplied Edit Workspace confirmation (cancel vs discard) and drops superseded Archive opens")
    @MainActor
    func honorsUnappliedEditsAndGenerationCancellation() async throws {
        let engine = try makeEngine()
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-Coord-Gen")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let fileURL = fixture.appendingPathComponent("doc.txt")
        try Data("v1".utf8).write(to: fileURL)
        let plainZip = try await engine.compress(
            CompressionRequest(sources: [fileURL], destinationDirectory: fixture, archiveName: "plain", format: .zip)
        )
        let locked7z = try await engine.compress(
            CompressionRequest(
                sources: [fileURL],
                destinationDirectory: fixture,
                archiveName: "locked",
                format: .sevenZip,
                encryption: ArchiveEncryption(password: "secret", encryptHeaders: true)
            )
        )

        let dialog = FakeBrowserDialogAdapter(unappliedResolution: .cancel)
        let coordinator = ArchiveBrowserCoordinator(engineProvider: { engine }, dialogAdapter: dialog)
        defer { coordinator.closeSession() }

        try await coordinator.openArchive(at: plainZip)
        coordinator.recordExternalEdit(
            TrackedEdit(entryPath: "doc.txt", localURL: fileURL),
            isBusy: false
        )

        // Cancel keeps the active Archive Session open.
        let leftWhenCancelled = try await coordinator.enterLocalDirectory(fixture)
        #expect(leftWhenCancelled == false)
        #expect(coordinator.isInArchiveMode == true)
        #expect(dialog.unappliedPromptCount == 1)

        // Discard closes the Archive Session and switches to local directory.
        dialog.unappliedResolution = .discardAndContinue
        let leftWhenDiscarded = try await coordinator.enterLocalDirectory(fixture)
        #expect(leftWhenDiscarded == true)
        #expect(coordinator.isInArchiveMode == false)

        // Stale generation: start opening locked7z, then navigate locally while prompt is suspended.
        var releasePrompt: CheckedContinuation<String?, Never>?
        var promptStarted: CheckedContinuation<Void, Never>?
        let waitPrompt = Task { @MainActor in
            await withCheckedContinuation { continuation in
                promptStarted = continuation
            }
        }
        dialog.onPromptPassword = { _, _ in
            promptStarted?.resume()
            promptStarted = nil
            return await withCheckedContinuation { continuation in
                releasePrompt = continuation
            }
        }

        let staleOpenTask = Task { @MainActor in
            try? await coordinator.openArchive(at: locked7z)
        }
        await waitPrompt.value

        // Supersede by entering local directory, then resolve the stale prompt with the valid password.
        _ = try await coordinator.enterLocalDirectory(fixture)
        releasePrompt?.resume(returning: "secret")
        await staleOpenTask.value

        // Active location must remain the local directory, not the superseded Archive.
        #expect(coordinator.isInArchiveMode == false)
        #expect(coordinator.session == nil)
    }

    @Test("Manages Edit Workspace auto-writeback queueing, idle draining, write-back, and ignore")
    @MainActor
    func managesEditWorkspaceAutoWritebackAndDrain() async throws {
        let engine = try makeEngine()
        let fixture = try TestSupport.makeTempDir(prefix: "CrateLoom-Coord-AutoWB")
        defer { try? FileManager.default.removeItem(at: fixture) }

        let fileURL = fixture.appendingPathComponent("note.txt")
        try Data("v1".utf8).write(to: fileURL)
        let zipURL = try await engine.compress(
            CompressionRequest(sources: [fileURL], destinationDirectory: fixture, archiveName: "notes", format: .zip)
        )

        let autoWritebackFlag = Locked<Bool>(false)
        let dialog = FakeBrowserDialogAdapter()
        let coordinator = ArchiveBrowserCoordinator(
            engineProvider: { engine },
            dialogAdapter: dialog,
            isAutoWritebackEnabled: { autoWritebackFlag.value }
        )
        defer { coordinator.closeSession() }

        try await coordinator.openArchive(at: zipURL)
        let entry = try #require(coordinator.contents?.rootEntries.first { $0.name == "note.txt" })
        let tracked = try await coordinator.session!.openForEditing(entry: entry) { _ in }
        try Data("v2-updated".utf8).write(to: tracked.localURL)

        // Manual mode (auto-writeback disabled): queues edit without scheduling auto-writeback.
        let manualTarget = coordinator.recordExternalEdit(tracked, isBusy: false)
        #expect(manualTarget == nil)
        #expect(coordinator.pendingModifiedEdits.map(\.entryPath) == ["note.txt"])
        #expect(coordinator.nextPendingAutoWritebackEntryPath(isBusy: false) == nil)

        // Duplicate notifications do not duplicate the pending edit.
        _ = coordinator.recordExternalEdit(tracked, isBusy: false)
        #expect(coordinator.pendingModifiedEdits.count == 1)

        // Auto-writeback enabled while busy: holds in queue until idle.
        autoWritebackFlag.value = true
        #expect(coordinator.recordExternalEdit(tracked, isBusy: true) == nil)
        #expect(coordinator.nextPendingAutoWritebackEntryPath(isBusy: true) == nil)
        #expect(coordinator.nextPendingAutoWritebackEntryPath(isBusy: false) == "note.txt")

        // Writing back clears pendingModifiedEdits and updates the Archive on disk.
        let wroteBack = try await coordinator.writeBackEdit(for: "note.txt")
        #expect(wroteBack == true)
        #expect(coordinator.pendingModifiedEdits.isEmpty)
        #expect(coordinator.nextPendingAutoWritebackEntryPath(isBusy: false) == nil)

        // Ignoring removes the pending edit without writing back.
        let secondEdit = TrackedEdit(entryPath: "note.txt", localURL: tracked.localURL)
        #expect(coordinator.recordExternalEdit(secondEdit, isBusy: false) == "note.txt")
        await coordinator.ignoreEdit(for: "note.txt")
        #expect(coordinator.pendingModifiedEdits.isEmpty)

        // Task cancellation during writeBackEdit preserves pendingModifiedEdits cleanly.
        let thirdEdit = TrackedEdit(entryPath: "note.txt", localURL: tracked.localURL)
        _ = coordinator.recordExternalEdit(thirdEdit, isBusy: true)
        let cancelledTask = Task { @MainActor in
            try await coordinator.writeBackEdit(for: "note.txt")
        }
        cancelledTask.cancel()
        let result = await cancelledTask.result
        if case .failure(let error) = result {
            #expect(error is CancellationError)
        }
        #expect(coordinator.pendingModifiedEdits.map(\.entryPath) == ["note.txt"])
    }
}
