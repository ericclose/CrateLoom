import AppKit
import CrateLoomCore
import Foundation
import UniformTypeIdentifiers

extension ArchiveBrowserViewModel {
    // MARK: - Extraction

    func presentExtractAllPanel() {
        guard let destination = chooseDestinationDirectory(prompt: String(localized: "Extract Here")) else { return }
        startExtractAll(to: destination)
    }

    func presentExtractSelectedPanel(entryIDs: Set<ArchiveEntry.ID>) {
        let selected = entries(for: entryIDs)
        guard !selected.isEmpty,
              let destination = chooseDestinationDirectory(prompt: String(localized: "Extract Selected"))
        else { return }
        startExtractEntries(selected, to: destination)
    }

    func startExtractAll(to destination: URL, strategy: ExtractionStrategy = .smart) {
        guard !isBusy, let activeSession = session else { return }
        let uncompressed = overallStatistics?.uncompressedSize ?? 0
        let expectedBytes = uncompressed > 0 ? uncompressed : (archiveFileSize ?? 0)
        runBusyOperation(label: String(localized: "Extracting…"), expectedBytes: expectedBytes) { [weak self] in
            guard let self else { return }
            do {
                let extracted = try await activeSession.extractAll(
                    to: destination,
                    strategy: strategy,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.updateOperationProgress(update)
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
                if AppPreferences.shouldMoveSourceToTrashAfterExtraction,
                   !extracted.isEmpty,
                   !self.isViewingNestedArchive
                {
                    let sourceURL = activeSession.archiveURL
                    let parentDir = sourceURL.deletingLastPathComponent()
                    self.closeSession()
                    try? FileManager.default.trashItem(at: sourceURL, resultingItemURL: nil)
                    await self.openLocalDirectory(parentDir)
                }
                if AppPreferences.shouldRevealOutputInFinder, let first = extracted.first {
                    NSWorkspace.shared.activateFileViewerSelecting([first])
                }
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndExtractAll(destination: destination, strategy: strategy),
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func startExtractEntries(_ selectedEntries: [ArchiveEntry], to destination: URL) {
        guard !isBusy, !selectedEntries.isEmpty, let activeSession = session else { return }
        let expectedBytes = Self.recursiveUncompressedBytes(of: selectedEntries)
        runBusyOperation(label: String(localized: "Extracting…"), expectedBytes: expectedBytes) { [weak self] in
            guard let self else { return }
            do {
                let extracted = try await activeSession.extractEntries(
                    selectedEntries,
                    to: destination,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.updateOperationProgress(update)
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
                if AppPreferences.shouldRevealOutputInFinder && !extracted.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(extracted)
                }
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndExtractEntries(entries: selectedEntries, destination: destination),
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Structural Editing (Editable Archives only)

    func presentAddFilesPanel(targetDirectory: String) {
        guard contents?.isEditable == true else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add to Archive")

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            addSources(panel.urls, into: targetDirectory)
        }
    }

    func addSources(_ sources: [URL], into targetDirectory: String) {
        guard !sources.isEmpty else { return }
        let encoding = selectedEncoding
        runEditableOperation(
            label: String(localized: "Adding to Archive…"),
            unlockMode: .unlockAndAddSources(sources: sources, targetDirectory: targetDirectory)
        ) { activeSession in
            let sourceBytes = await ThroughputEstimator.computeTotalByteSize(of: sources)
            try Task.checkCancellation()
            self.setOperationExpectedBytes(sourceBytes)
            return try await activeSession.addSources(
                sources,
                into: targetDirectory,
                filenameEncoding: encoding,
                onProgress: { update in
                    Task { @MainActor [weak self] in
                        self?.updateOperationProgress(update)
                    }
                },
                onConflict: { conflict in
                    await self.promptForConflict(conflict)
                }
            )
        }
    }

    func deleteEntries(_ entryPaths: [String]) {
        guard !entryPaths.isEmpty else { return }
        let encoding = selectedEncoding
        runEditableOperation(
            label: String(localized: "Deleting Entries…"),
            unlockMode: .unlockAndDeleteEntries(paths: entryPaths)
        ) { activeSession in
            try await activeSession.deleteEntries(
                entryPaths,
                filenameEncoding: encoding,
                onProgress: { update in
                    Task { @MainActor [weak self] in
                        self?.operationProgress = update
                    }
                }
            )
        }
    }

    func renameEntry(at oldPath: String, to newName: String) {
        let encoding = selectedEncoding
        runEditableOperation(
            label: String(localized: "Renaming Entry…"),
            unlockMode: .unlockAndRenameEntry(oldPath: oldPath, newName: newName)
        ) { activeSession in
            try await activeSession.renameEntry(
                at: oldPath,
                to: newName,
                filenameEncoding: encoding
            )
        }
    }

    func createFolder(named name: String, in targetDirectory: String) {
        let encoding = selectedEncoding
        runEditableOperation(
            label: String(localized: "Creating Folder…"),
            unlockMode: .unlockAndCreateFolder(name: name, targetDirectory: targetDirectory)
        ) { activeSession in
            try await activeSession.createFolder(
                named: name,
                in: targetDirectory,
                filenameEncoding: encoding
            )
        }
    }

    // MARK: - External-App Content Editing (Edit Workspace)

    func openEntryForEditing(_ entry: ArchiveEntry) async {
        guard contents?.isEditable == true, !entry.isDirectory, let activeSession = session else { return }
        errorMessage = nil

        do {
            let tracked = try await activeSession.openForEditing(entry: entry) { [weak self] modified in
                Task { @MainActor [weak self] in
                    self?.handleExternalEditDetected(modified)
                }
            }
            NSWorkspace.shared.open(tracked.localURL)
        } catch ArchiveEngineError.passwordRequired(let lockedURL) {
            passwordPrompt = PasswordPromptState(
                archiveURL: lockedURL,
                mode: .unlockAndEditEntry(entry: entry),
                errorMessage: nil
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func writeBackEdit(for entryPath: String) {
        guard !isBusy, let targetSession = sessionStack.rootLayer?.session ?? session else { return }
        let encoding = sessionStack.rootLayer?.contents.filenameEncoding ?? selectedEncoding
        runBusyOperation(label: String(localized: "Updating Archive…")) { [weak self] in
            guard let self else { return }
            do {
                let updated = try await targetSession.writeBackEdit(
                    for: entryPath,
                    filenameEncoding: encoding,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.operationProgress = update
                        }
                    }
                )
                self.pendingModifiedEdits.removeAll { $0.entryPath == entryPath }
                self.updateRootLoadedContents(updated)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockCurrent,
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func ignoreEdit(for entryPath: String) {
        pendingModifiedEdits.removeAll { $0.entryPath == entryPath }
        guard let targetSession = sessionStack.rootLayer?.session ?? session else { return }
        Task {
            await targetSession.ignoreEdit(for: entryPath)
        }
    }

    func writeBackAllPendingEdits() async -> Bool {
        guard let targetSession = sessionStack.rootLayer?.session ?? session else { return true }
        isBusy = true
        busyLabel = String(localized: "Updating Archive…")
        defer {
            isBusy = false
            busyLabel = ""
            AppIdleQuitCoordinator.shared.evaluate()
        }
        let encoding = sessionStack.rootLayer?.contents.filenameEncoding ?? selectedEncoding
        let paths = pendingModifiedEdits.map(\.entryPath)
        for path in paths {
            do {
                let updated = try await targetSession.writeBackEdit(for: path, filenameEncoding: encoding)
                updateRootLoadedContents(updated)
                pendingModifiedEdits.removeAll { $0.entryPath == path }
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
        return true
    }

    func handleExternalEditDetected(_ modified: TrackedEdit) {
        if !pendingModifiedEdits.contains(where: { $0.entryPath == modified.entryPath }) {
            pendingModifiedEdits.append(modified)
        }
        if UserDefaults.standard.bool(forKey: AppPreferences.autoWritebackEnabled) && !isBusy {
            writeBackEdit(for: modified.entryPath)
        }
    }

    func drainAutoWritebackIfNeeded() {
        guard UserDefaults.standard.bool(forKey: AppPreferences.autoWritebackEnabled),
              !isBusy,
              let next = pendingModifiedEdits.first
        else {
            return
        }
        writeBackEdit(for: next.entryPath)
    }

    func runEditableOperation(
        label: String,
        unlockMode: PasswordPromptMode,
        operation: @escaping @MainActor (ArchiveSession) async throws -> ArchiveContents
    ) {
        guard !isBusy, contents?.isEditable == true, let activeSession = session else { return }
        runBusyOperation(label: label) { [weak self] in
            guard let self else { return }
            do {
                let updated = try await operation(activeSession)
                self.updateLoadedContents(updated)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: unlockMode,
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func makeFilePromiseProvider(
        for entry: ArchiveEntry,
        delegate: NSFilePromiseProviderDelegate
    ) -> ArchiveFilePromiseProvider? {
        guard let activeSession = session else { return nil }
        return ArchiveFilePromiseProvider(entry: entry, session: activeSession, delegate: delegate)
    }

    func reportDragOutError(entry: ArchiveEntry, error: Error) {
        if case ArchiveEngineError.passwordRequired = error {
            self.errorMessage = String(
                localized: "Cannot drag \"\(entry.name)\" out of a locked encrypted Archive. Unlock the Archive first."
            )
        } else if !(error is CancellationError) {
            self.errorMessage = error.localizedDescription
        }
    }

    func updateOperationProgress(_ update: OperationProgress) {
        operationProgress = update
        if let start = operationStartDate {
            operationThroughputEstimator.update(
                percentage: update.percentage,
                elapsedSeconds: operationPauseController.activeElapsedSeconds(since: start)
            )
        }
    }

    func setOperationExpectedBytes(_ bytes: UInt64) {
        let now = Date()
        operationStartDate = now
        operationPauseController.resetElapsedClock(at: now)
        operationThroughputEstimator = ThroughputEstimator(totalBytes: bytes)
    }

    func runBusyOperation(
        label: String,
        expectedBytes: UInt64 = 0,
        _ operation: @escaping @MainActor () async -> Void
    ) {
        let controller = OperationPauseController()
        operationPauseController = controller
        isOperationPaused = false
        isBusy = true
        busyLabel = label
        errorMessage = nil
        operationProgress = OperationProgress(percentage: 0)
        operationStartDate = Date()
        operationThroughputEstimator = ThroughputEstimator(totalBytes: expectedBytes)
        activeOperationTask = Task {
            defer {
                isBusy = false
                isOperationPaused = false
                busyLabel = ""
                operationStartDate = nil
                operationThroughputEstimator = ThroughputEstimator(totalBytes: 0)
                activeOperationTask = nil
                drainAutoWritebackIfNeeded()
                AppIdleQuitCoordinator.shared.evaluate()
            }
            await OperationPauseController.withController(controller) {
                await operation()
            }
        }
    }

    private static func recursiveUncompressedBytes(of entries: [ArchiveEntry]) -> UInt64 {
        var total: UInt64 = 0
        for entry in entries {
            if entry.isDirectory {
                if let children = entry.children {
                    let (next, overflow) = total.addingReportingOverflow(recursiveUncompressedBytes(of: children))
                    total = overflow ? UInt64.max : next
                }
            } else {
                let (next, overflow) = total.addingReportingOverflow(entry.uncompressedSize)
                total = overflow ? UInt64.max : next
            }
        }
        return total
    }

    func promptForConflict(_ conflict: FileConflict) async -> ConflictDecision {
        await withCheckedContinuation { continuation in
            conflictPrompt = ConflictPromptState(conflict: conflict) { [weak self] decision in
                self?.conflictPrompt = nil
                continuation.resume(returning: decision)
            }
        }
    }

    func chooseDestinationDirectory(prompt: String, initialDirectory: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory
            ?? sessionStack.rootLayer?.session.archiveURL.deletingLastPathComponent()
            ?? contents?.url.deletingLastPathComponent()
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
