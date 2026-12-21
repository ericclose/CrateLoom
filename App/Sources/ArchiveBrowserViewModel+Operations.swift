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
        var pendingParentDirToOpen: URL?
        runBusyOperation(
            label: String(localized: "Extracting…"),
            onFinished: { [weak self] in
                guard let self, let parentDir = pendingParentDirToOpen else { return }
                await self.openLocalDirectory(parentDir)
            }
        ) { [weak self] context in
            guard let self else { return }
            guard let extracted = try await self.coordinator.withActiveSessionUnlockRetry(targetSession: activeSession, { session in
                let onProgress = context.beginAttempt(expectedBytes: expectedBytes)
                return try await session.extractAll(
                    to: destination,
                    strategy: strategy,
                    onProgress: onProgress,
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
            }) else {
                return
            }
            if AppPreferencesStore.shared.moveSourceToTrashAfterExtraction,
               !extracted.isEmpty,
               !self.isViewingNestedArchive
            {
                let sourceURL = activeSession.archiveURL
                let parentDir = sourceURL.deletingLastPathComponent()
                self.closeSession()
                try? FileManager.default.trashItem(at: sourceURL, resultingItemURL: nil)
                pendingParentDirToOpen = parentDir
            }
            if AppPreferencesStore.shared.revealOutputInFinder, let first = extracted.first {
                NSWorkspace.shared.activateFileViewerSelecting([first])
            }
        }
    }

    func startExtractEntries(_ selectedEntries: [ArchiveEntry], to destination: URL) {
        guard !isBusy, !selectedEntries.isEmpty, let activeSession = session else { return }
        let expectedBytes = Self.recursiveUncompressedBytes(of: selectedEntries)
        runBusyOperation(label: String(localized: "Extracting…")) { [weak self] context in
            guard let self else { return }
            guard let extracted = try await self.coordinator.withActiveSessionUnlockRetry(targetSession: activeSession, { session in
                let onProgress = context.beginAttempt(expectedBytes: expectedBytes)
                return try await session.extractEntries(
                    selectedEntries,
                    to: destination,
                    onProgress: onProgress,
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
            }) else {
                return
            }
            if AppPreferencesStore.shared.revealOutputInFinder && !extracted.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(extracted)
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
        runEditableOperation(label: String(localized: "Adding to Archive…")) { activeSession, context in
            let sourceBytes = await ThroughputEstimator.computeTotalByteSize(of: sources)
            try Task.checkCancellation()
            let onProgress = context.beginAttempt(expectedBytes: sourceBytes)
            return try await activeSession.addSources(
                sources,
                into: targetDirectory,
                filenameEncoding: encoding,
                onProgress: onProgress,
                onConflict: { conflict in
                    await self.promptForConflict(conflict)
                }
            )
        }
    }

    func deleteEntries(_ entryPaths: [String]) {
        guard !entryPaths.isEmpty else { return }
        let encoding = selectedEncoding
        runEditableOperation(label: String(localized: "Deleting Entries…")) { activeSession, context in
            let onProgress = context.beginAttempt(expectedBytes: 0)
            return try await activeSession.deleteEntries(
                entryPaths,
                filenameEncoding: encoding,
                onProgress: onProgress
            )
        }
    }

    func renameEntry(at oldPath: String, to newName: String) {
        let encoding = selectedEncoding
        runEditableOperation(label: String(localized: "Renaming Entry…")) { activeSession, _ in
            try await activeSession.renameEntry(
                at: oldPath,
                to: newName,
                filenameEncoding: encoding
            )
        }
    }

    func createFolder(named name: String, in targetDirectory: String) {
        let encoding = selectedEncoding
        runEditableOperation(label: String(localized: "Creating Folder…")) { activeSession, _ in
            try await activeSession.createFolder(
                named: name,
                in: targetDirectory,
                filenameEncoding: encoding
            )
        }
    }

    // MARK: - External-App Content Editing (Edit Workspace)

    func openEntryForEditing(_ entry: ArchiveEntry) async {
        guard contents?.isEditable == true, !entry.isDirectory, session != nil else { return }
        errorMessage = nil

        do {
            if let tracked = try await coordinator.withActiveSessionUnlockRetry({ activeSession in
                try await activeSession.openForEditing(entry: entry) { [weak self] modified in
                    Task { @MainActor [weak self] in
                        self?.handleExternalEditDetected(modified)
                    }
                }
            }) {
                NSWorkspace.shared.open(tracked.localURL)
            }
        } catch is CancellationError {
            // Cancelled by user
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func writeBackEdit(for entryPath: String) {
        guard !isBusy, sessionStack.rootLayer?.session != nil || session != nil else { return }
        runBusyOperation(label: String(localized: "Updating Archive…")) { [weak self] context in
            guard let self else { return }
            _ = try await self.coordinator.writeBackEdit(for: entryPath) {
                context.beginAttempt(expectedBytes: 0)
            }
        }
    }

    func ignoreEdit(for entryPath: String) {
        Task {
            await coordinator.ignoreEdit(for: entryPath)
        }
    }

    func writeBackAllPendingEdits() async -> Bool {
        guard sessionStack.rootLayer?.session != nil || session != nil else { return true }
        do {
            return try await coordinator.writeBackAllPendingEdits()
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func handleExternalEditDetected(_ modified: TrackedEdit) {
        if let entryPathToWriteBack = coordinator.recordExternalEdit(modified, isBusy: isBusy) {
            writeBackEdit(for: entryPathToWriteBack)
        }
    }

    func drainAutoWritebackIfNeeded() {
        if let nextPath = coordinator.nextPendingAutoWritebackEntryPath(isBusy: isBusy) {
            writeBackEdit(for: nextPath)
        }
    }

    func runEditableOperation(
        label: String,
        operation: @escaping @MainActor (ArchiveSession, BatchItemContext) async throws -> ArchiveContents
    ) {
        guard !isBusy, contents?.isEditable == true, let activeSession = session else { return }
        runBusyOperation(label: label) { [weak self] context in
            guard let self else { return }
            if let updated = try await self.coordinator.withActiveSessionUnlockRetry(targetSession: activeSession, { session in
                try await operation(session, context)
            }) {
                self.updateLoadedContents(updated)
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

    func runBusyOperation(
        label: String,
        onFinished: (@MainActor () async -> Void)? = nil,
        _ operation: @escaping @MainActor (BatchItemContext) async throws -> Void
    ) {
        isBusy = true
        busyLabel = label
        errorMessage = nil
        operationRunner.onSnapshotChange = { [weak self] updated in
            self?.operationSnapshot = updated
        }
        activeOperationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isBusy = false
                self.busyLabel = ""
                self.activeOperationTask = nil
                if let onFinished {
                    Task { @MainActor in
                        await onFinished()
                    }
                }
                self.drainAutoWritebackIfNeeded()
                AppIdleQuitCoordinator.shared.evaluate()
            }
            let outcome = await self.operationRunner.run(
                items: [label],
                itemLabel: { $0 },
                activityObserver: AppIdleQuitActivityObserver()
            ) { _, context in
                try await operation(context)
                return ()
            }
            switch outcome {
            case .completed, .cancelled:
                break
            case .failed(_, let error):
                self.errorMessage = error.localizedDescription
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
        await conflictPromptCoordinator.prompt(for: conflict)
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
