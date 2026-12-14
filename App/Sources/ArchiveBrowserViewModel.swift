import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

enum AppPreferences {
    static let autoWritebackEnabled = "autoWritebackEnabled"
}

@MainActor
@Observable
final class ArchiveBrowserViewModel {
    private(set) var contents: ArchiveContents?
    private(set) var isLoading = false
    private(set) var isUnlocking = false
    private(set) var isBusy = false
    private(set) var busyLabel = ""
    private(set) var operationProgress = OperationProgress(percentage: 0)
    private(set) var operationStartDate: Date?
    private(set) var archiveFileSize: UInt64?
    private(set) var overallStatistics: ArchiveStatistics?
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    private(set) var pendingModifiedEdits: [TrackedEdit] = []
    var previewURL: URL?
    var passwordPrompt: PasswordPromptState?
    var conflictPrompt: ConflictPromptState?
    var checksumReport: ChecksumReport?
    var integrityReport: IntegrityTestReport?
    var errorMessage: String?

    private var session: ArchiveSession?
    private var activeOperationTask: Task<Void, Never>?
    private let engineProvider: () throws -> ArchiveEngine

    init(engineProvider: @escaping () throws -> ArchiveEngine = {
        let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
        return ArchiveEngine(sevenZipURL: sevenZipURL)
    }) {
        self.engineProvider = engineProvider
    }

    func openArchive(at url: URL, filenameEncoding: FilenameEncoding = .automatic) async {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let engine = try engineProvider()
            let reusingExisting = session?.archiveURL.standardizedFileURL == url.standardizedFileURL
            if !reusingExisting && !pendingModifiedEdits.isEmpty {
                let canProceed = await confirmUnappliedEditsBeforeSwitch()
                if !canProceed { return }
            }
            let candidateSession = reusingExisting ? session! : ArchiveSession(archiveURL: url, engine: engine)

            do {
                let loaded = try await candidateSession.open(filenameEncoding: filenameEncoding)
                await activateSession(candidateSession, loaded: loaded)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .openArchive(session: candidateSession, encoding: filenameEncoding),
                    errorMessage: nil
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestUnlockForCurrentArchive() {
        guard let url = contents?.url else { return }
        passwordPrompt = PasswordPromptState(
            archiveURL: url,
            mode: .unlockCurrent,
            errorMessage: nil
        )
    }

    func submitPassword(_ password: String) async {
        guard var prompt = passwordPrompt else { return }
        isUnlocking = true

        let postMode = prompt.mode
        do {
            switch prompt.mode {
            case .openArchive(let candidateSession, let encoding):
                let loaded = try await candidateSession.open(
                    password: password,
                    filenameEncoding: encoding
                )
                await activateSession(candidateSession, loaded: loaded)
            case .openAndExtractAll(let candidateSession, _, _):
                let loaded = try await candidateSession.open(
                    password: password,
                    filenameEncoding: .automatic
                )
                await activateSession(candidateSession, loaded: loaded)
            case .unlockCurrent,
                 .unlockAndPreview,
                 .unlockAndExtractAll,
                 .unlockAndExtractEntries,
                 .unlockAndAddSources,
                 .unlockAndDeleteEntries,
                 .unlockAndRenameEntry,
                 .unlockAndCreateFolder,
                 .unlockAndEditEntry,
                 .unlockAndTestIntegrity:
                try await unlockActiveSession(with: password)
            case .batchPassword(let onResult):
                passwordPrompt = nil
                isUnlocking = false
                onResult(password)
                return
            }
            passwordPrompt = nil
            isUnlocking = false
        } catch ArchiveEngineError.wrongPassword {
            isUnlocking = false
            prompt.errorMessage = "Incorrect password. Please try again."
            passwordPrompt = prompt
            return
        } catch {
            isUnlocking = false
            prompt.errorMessage = error.localizedDescription
            passwordPrompt = prompt
            return
        }

        switch postMode {
        case .openArchive, .unlockCurrent:
            break
        case .openAndExtractAll(_, let destination, let strategy):
            startExtractAll(to: destination, strategy: strategy)
        case .unlockAndPreview(let entry):
            await previewEntry(entry)
        case .unlockAndExtractAll(let destination, let strategy):
            startExtractAll(to: destination, strategy: strategy)
        case .unlockAndExtractEntries(let entries, let destination):
            startExtractEntries(entries, to: destination)
        case .unlockAndAddSources(let sources, let targetDirectory):
            addSources(sources, into: targetDirectory)
        case .unlockAndDeleteEntries(let paths):
            deleteEntries(paths)
        case .unlockAndRenameEntry(let oldPath, let newName):
            renameEntry(at: oldPath, to: newName)
        case .unlockAndCreateFolder(let name, let targetDirectory):
            createFolder(named: name, in: targetDirectory)
        case .unlockAndEditEntry(let entry):
            await openEntryForEditing(entry)
        case .unlockAndTestIntegrity:
            testCurrentArchive()
        case .batchPassword:
            break
        }
    }

    func cancelPasswordPrompt() {
        if case .batchPassword(let onResult) = passwordPrompt?.mode {
            passwordPrompt = nil
            onResult(nil)
            return
        }
        passwordPrompt = nil
    }

    func reload(with encoding: FilenameEncoding) async {
        guard let url = contents?.url else { return }
        await openArchive(at: url, filenameEncoding: encoding)
    }

    func entry(for id: ArchiveEntry.ID?) -> ArchiveEntry? {
        guard let id else { return nil }
        return contents?.entry(for: id)
    }

    func entries(for ids: Set<ArchiveEntry.ID>) -> [ArchiveEntry] {
        ids.compactMap { contents?.entry(for: $0) }
    }

    func previewEntry(_ entry: ArchiveEntry) async {
        guard !entry.isDirectory, let activeSession = session else { return }
        errorMessage = nil

        do {
            previewURL = try await activeSession.extractForPreview(entry: entry)
        } catch ArchiveEngineError.passwordRequired(let lockedURL) {
            passwordPrompt = PasswordPromptState(
                archiveURL: lockedURL,
                mode: .unlockAndPreview(entry: entry),
                errorMessage: nil
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Archive Integrity Test & Checksum

    func testCurrentArchive() {
        guard !isBusy, let activeSession = session else { return }
        runBusyOperation(label: "Testing Archive Integrity…") { [weak self] in
            guard let self else { return }
            do {
                let result = try await activeSession.testIntegrity { update in
                    Task { @MainActor [weak self] in
                        self?.operationProgress = update
                    }
                }
                self.integrityReport = IntegrityTestReport(results: [result])
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndTestIntegrity,
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func testArchivesFromFinder(_ archiveURLs: [URL]) {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        var seenPaths = Set<String>()
        let supportedArchives = archiveURLs.filter { url in
            guard !url.hasDirectoryPath, ArchiveFormat.detect(from: url) != nil else { return false }
            return seenPaths.insert(url.standardizedFileURL.path).inserted
        }
        guard !supportedArchives.isEmpty else { return }

        let label = supportedArchives.count == 1
            ? "Testing \(supportedArchives[0].lastPathComponent)…"
            : "Testing \(supportedArchives.count) Archives…"
        runBusyOperation(label: label) { [weak self] in
            guard let self else { return }
            var results: [ArchiveIntegrityTestResult] = []
            do {
                let engine = try self.engineProvider()
                for archiveURL in supportedArchives {
                    try Task.checkCancellation()
                    if let result = try await self.testSingleArchiveWithPrompt(at: archiveURL, engine: engine) {
                        results.append(result)
                    }
                }
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
            if !results.isEmpty {
                self.integrityReport = IntegrityTestReport(results: results)
            }
        }
    }

    private func testSingleArchiveWithPrompt(
        at archiveURL: URL,
        engine: ArchiveEngine
    ) async throws -> ArchiveIntegrityTestResult? {
        var passwordError: String?
        var enteredPassword: String?

        while true {
            do {
                return try await engine.testArchive(
                    at: archiveURL,
                    password: enteredPassword,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.operationProgress = update
                        }
                    }
                )
            } catch ArchiveEngineError.passwordRequired {
                guard let supplied = await promptForBatchPassword(for: archiveURL, errorMessage: passwordError) else {
                    return nil
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                passwordError = "Incorrect password. Please try again."
                guard let supplied = await promptForBatchPassword(for: archiveURL, errorMessage: passwordError) else {
                    return nil
                }
                enteredPassword = supplied
            }
        }
    }

    func computeChecksumsFromFinder(_ urls: [URL], algorithm: ChecksumAlgorithm) {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        guard !urls.isEmpty else { return }

        let progressLabel = algorithm == .all
            ? "Computing Checksums…"
            : "Computing \(algorithm.displayName) Checksum…"
        runBusyOperation(label: progressLabel) { [weak self] in
            guard let self else { return }
            do {
                let results = try await ArchiveEngine.computeChecksums(
                    for: urls,
                    algorithm: algorithm,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.operationProgress = update
                        }
                    }
                )
                self.checksumReport = ChecksumReport(algorithm: algorithm, results: results)
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Quick Compression

    func runQuickCompression(_ request: CompressionRequest) {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        let displayName = "\(request.archiveName).\(request.format.fileExtension)"
        runBusyOperation(label: "Compressing \(displayName)…") { [weak self] in
            guard let self else { return }
            do {
                let engine = try self.engineProvider()
                let createdURL = try await engine.compress(request) { update in
                    Task { @MainActor [weak self] in
                        self?.operationProgress = update
                    }
                }
                NSWorkspace.shared.activateFileViewerSelecting([createdURL])
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Extraction

    func extractArchivesFromFinder(
        _ archiveURLs: [URL],
        promptForDestination: Bool,
        strategy: ExtractionStrategy = .smart
    ) async {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        let supportedArchives = archiveURLs.filter { !$0.hasDirectoryPath && ArchiveFormat.detect(from: $0) != nil }
        guard let firstArchive = supportedArchives.first else { return }

        let chosenDestination: URL?
        if promptForDestination {
            guard let picked = chooseDestinationDirectory(
                prompt: "Extract",
                initialDirectory: firstArchive.deletingLastPathComponent()
            ) else { return }
            chosenDestination = picked
        } else {
            chosenDestination = nil
        }

        if supportedArchives.count == 1 {
            let destination = chosenDestination ?? firstArchive.deletingLastPathComponent()
            await openAndExtractArchive(at: firstArchive, to: destination, strategy: strategy)
            return
        }

        // Batch extraction for multiple selected archives
        runBusyOperation(label: "Extracting \(supportedArchives.count) Archives…") { [weak self] in
            guard let self else { return }
            var extractedRoots: [URL] = []
            do {
                let engine = try self.engineProvider()
                for archiveURL in supportedArchives {
                    let destination = chosenDestination ?? archiveURL.deletingLastPathComponent()
                    let batchSession = ArchiveSession(archiveURL: archiveURL, engine: engine)
                    do {
                        let extracted = try await self.extractBatchArchive(
                            session: batchSession,
                            archiveURL: archiveURL,
                            to: destination,
                            strategy: strategy
                        )
                        extractedRoots.append(contentsOf: extracted)
                        await batchSession.close()
                    } catch {
                        await batchSession.close()
                        throw error
                    }
                }
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
            if !extractedRoots.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(extractedRoots)
            }
        }
    }

    private func extractBatchArchive(
        session batchSession: ArchiveSession,
        archiveURL: URL,
        to destination: URL,
        strategy: ExtractionStrategy
    ) async throws -> [URL] {
        var passwordError: String?
        var enteredPassword: String?

        while true {
            do {
                _ = try await batchSession.open(password: enteredPassword, filenameEncoding: .automatic)
                return try await batchSession.extractAll(
                    to: destination,
                    strategy: strategy,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.operationProgress = update
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
            } catch ArchiveEngineError.passwordRequired {
                guard let supplied = await promptForBatchPassword(for: archiveURL, errorMessage: passwordError) else {
                    return []
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                passwordError = "Incorrect password. Please try again."
                guard let supplied = await promptForBatchPassword(for: archiveURL, errorMessage: passwordError) else {
                    return []
                }
                enteredPassword = supplied
            }
        }
    }

    private func promptForBatchPassword(for archiveURL: URL, errorMessage: String?) async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                passwordPrompt = PasswordPromptState(
                    archiveURL: archiveURL,
                    mode: .batchPassword { password in
                        continuation.resume(returning: password)
                    },
                    errorMessage: errorMessage
                )
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelPasswordPrompt()
            }
        }
    }

    private func openAndExtractArchive(
        at url: URL,
        to destination: URL,
        strategy: ExtractionStrategy
    ) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let engine = try engineProvider()
            let reusingExisting = session?.archiveURL.standardizedFileURL == url.standardizedFileURL
            if !reusingExisting && !pendingModifiedEdits.isEmpty {
                let canProceed = await confirmUnappliedEditsBeforeSwitch()
                if !canProceed { return }
            }
            let candidateSession = reusingExisting ? session! : ArchiveSession(archiveURL: url, engine: engine)

            do {
                let loaded = try await candidateSession.open(filenameEncoding: .automatic)
                await activateSession(candidateSession, loaded: loaded)
                startExtractAll(to: destination, strategy: strategy)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .openAndExtractAll(session: candidateSession, destination: destination, strategy: strategy),
                    errorMessage: nil
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func activateSession(_ candidateSession: ArchiveSession, loaded: ArchiveContents) async {
        if session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL {
            resetSessionUIState()
            await session?.close()
            session = candidateSession
        }
        updateLoadedContents(loaded)
        selectedEncoding = loaded.filenameEncoding
        isSessionUnlocked = await candidateSession.hasVerifiedPassword
    }

    func presentExtractAllPanel() {
        guard let destination = chooseDestinationDirectory(prompt: "Extract Here") else { return }
        startExtractAll(to: destination)
    }

    func presentExtractSelectedPanel(entryIDs: Set<ArchiveEntry.ID>) {
        let selected = entries(for: entryIDs)
        guard !selected.isEmpty,
              let destination = chooseDestinationDirectory(prompt: "Extract Selected")
        else { return }
        startExtractEntries(selected, to: destination)
    }

    func startExtractAll(to destination: URL, strategy: ExtractionStrategy = .smart) {
        guard !isBusy, let activeSession = session else { return }
        runBusyOperation(label: "Extracting…") { [weak self] in
            guard let self else { return }
            do {
                let extracted = try await activeSession.extractAll(
                    to: destination,
                    strategy: strategy,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.operationProgress = update
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
                if let first = extracted.first {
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
        runBusyOperation(label: "Extracting…") { [weak self] in
            guard let self else { return }
            do {
                let extracted = try await activeSession.extractEntries(
                    selectedEntries,
                    to: destination,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.operationProgress = update
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
                if !extracted.isEmpty {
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
        panel.prompt = "Add to Archive"

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            addSources(panel.urls, into: targetDirectory)
        }
    }

    func addSources(_ sources: [URL], into targetDirectory: String) {
        guard !sources.isEmpty else { return }
        let encoding = selectedEncoding
        runEditableOperation(
            label: "Adding to Archive…",
            unlockMode: .unlockAndAddSources(sources: sources, targetDirectory: targetDirectory)
        ) { activeSession in
            try await activeSession.addSources(
                sources,
                into: targetDirectory,
                filenameEncoding: encoding,
                onProgress: { update in
                    Task { @MainActor [weak self] in
                        self?.operationProgress = update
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
            label: "Deleting Entries…",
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
            label: "Renaming Entry…",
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
            label: "Creating Folder…",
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
        let encoding = selectedEncoding
        runEditableOperation(
            label: "Updating Archive…",
            unlockMode: .unlockCurrent
        ) { activeSession in
            let updated = try await activeSession.writeBackEdit(
                for: entryPath,
                filenameEncoding: encoding,
                onProgress: { update in
                    Task { @MainActor [weak self] in
                        self?.operationProgress = update
                    }
                }
            )
            self.pendingModifiedEdits.removeAll { $0.entryPath == entryPath }
            return updated
        }
    }

    func ignoreEdit(for entryPath: String) {
        pendingModifiedEdits.removeAll { $0.entryPath == entryPath }
        guard let activeSession = session else { return }
        Task {
            await activeSession.ignoreEdit(for: entryPath)
        }
    }

    func writeBackAllPendingEdits() async -> Bool {
        guard let activeSession = session else { return true }
        let encoding = selectedEncoding
        let paths = pendingModifiedEdits.map(\.entryPath)
        for path in paths {
            do {
                let updated = try await activeSession.writeBackEdit(for: path, filenameEncoding: encoding)
                updateLoadedContents(updated)
                pendingModifiedEdits.removeAll { $0.entryPath == path }
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
        return true
    }

    private func handleExternalEditDetected(_ modified: TrackedEdit) {
        if !pendingModifiedEdits.contains(where: { $0.entryPath == modified.entryPath }) {
            pendingModifiedEdits.append(modified)
        }
        if UserDefaults.standard.bool(forKey: AppPreferences.autoWritebackEnabled) && !isBusy {
            writeBackEdit(for: modified.entryPath)
        }
    }

    private func drainAutoWritebackIfNeeded() {
        guard UserDefaults.standard.bool(forKey: AppPreferences.autoWritebackEnabled),
              !isBusy,
              let next = pendingModifiedEdits.first
        else {
            return
        }
        writeBackEdit(for: next.entryPath)
    }

    private func confirmUnappliedEditsBeforeSwitch() async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Unapplied Edits in Edit Workspace"
        alert.informativeText = "Opening another Archive will close the current Archive Session and discard unapplied external edits."
        alert.addButton(withTitle: "Update Archive & Continue")
        alert.addButton(withTitle: "Discard & Continue")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return await writeBackAllPendingEdits()
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func resetSessionUIState() {
        previewURL = nil
        pendingModifiedEdits = []
    }

    private func runEditableOperation(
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

    func cancelActiveOperation() {
        activeOperationTask?.cancel()
    }

    func makeDragItemProvider(for entry: ArchiveEntry) -> NSItemProvider {
        let provider = NSItemProvider()
        guard let activeSession = session else { return provider }

        provider.suggestedName = entry.name
        let typeIdentifier = entry.isDirectory ? UTType.folder.identifier : UTType.data.identifier
        provider.registerFileRepresentation(
            forTypeIdentifier: typeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            let dragDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("CrateLoom-Drag-\(UUID().uuidString)", isDirectory: true)
            let task = Task {
                do {
                    let extracted = try await activeSession.extractEntries([entry], to: dragDir)
                    if let url = extracted.first {
                        completion(url, false, nil)
                    } else {
                        completion(nil, false, ArchiveEngineError.entryNotFound(entry.path))
                    }
                } catch {
                    try? FileManager.default.removeItem(at: dragDir)
                    completion(nil, false, error)
                }
            }
            let progress = Progress(totalUnitCount: 1)
            progress.cancellationHandler = { task.cancel() }
            return progress
        }
        return provider
    }

    func closeSession() {
        activeOperationTask?.cancel()
        activeOperationTask = nil
        resetSessionUIState()
        let current = session
        session = nil
        archiveFileSize = nil
        overallStatistics = nil
        isSessionUnlocked = false
        Task {
            await current?.close()
        }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.supportedContentTypes
        panel.prompt = "Open"

        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await openArchive(at: url)
            }
        }
    }

    private func runBusyOperation(label: String, _ operation: @escaping @MainActor () async -> Void) {
        isBusy = true
        busyLabel = label
        errorMessage = nil
        operationProgress = OperationProgress(percentage: 0)
        operationStartDate = Date()
        activeOperationTask = Task {
            defer {
                isBusy = false
                busyLabel = ""
                operationStartDate = nil
                activeOperationTask = nil
                drainAutoWritebackIfNeeded()
            }
            await operation()
        }
    }

    private func updateLoadedContents(_ loaded: ArchiveContents) {
        contents = loaded
        let fileSize = Self.readFileSize(at: loaded.url)
        archiveFileSize = fileSize
        overallStatistics = loaded.overallStatistics(archiveFileSize: fileSize)
    }

    private static func readFileSize(at url: URL) -> UInt64? {
        let resolvedPath = url.resolvingSymlinksInPath().path
        return (try? FileManager.default.attributesOfItem(atPath: resolvedPath)[.size] as? NSNumber)?.uint64Value
    }

    private func promptForConflict(_ conflict: FileConflict) async -> ConflictDecision {
        await withCheckedContinuation { continuation in
            conflictPrompt = ConflictPromptState(conflict: conflict) { [weak self] decision in
                self?.conflictPrompt = nil
                continuation.resume(returning: decision)
            }
        }
    }

    private func chooseDestinationDirectory(prompt: String, initialDirectory: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory ?? contents?.url.deletingLastPathComponent()
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func unlockActiveSession(with password: String) async throws {
        guard let activeSession = session else { return }
        try await activeSession.verifyAndStorePassword(password)
        isSessionUnlocked = await activeSession.hasVerifiedPassword
    }

    private static let supportedContentTypes: [UTType] = {
        var types: [UTType] = [.zip, .gzip, .archive]
        for ext in ArchiveFormat.supportedFileExtensions {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }()
}
