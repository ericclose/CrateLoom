import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

enum AppPreferences {
    static let autoWritebackEnabled = "autoWritebackEnabled"
    static let quitWhenIdleEnabled = "quitWhenIdleEnabled"
}

@MainActor
@Observable
final class ArchiveBrowserViewModel {
    private(set) var navigator = UnifiedBrowserNavigator()
    private(set) var localItems: [LocalFileItem] = []
    private(set) var localDirectoryError: String?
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
    var integrityReport: IntegrityTestReport?
    var errorMessage: String?
    private(set) var searchFocusTrigger: UInt64 = 0

    func focusSearchField() {
        searchFocusTrigger &+= 1
    }

    private var session: ArchiveSession?
    private var activeOperationTask: Task<Void, Never>?
    private var localListingTask: Task<Void, Never>?
    private var navigationGeneration: UInt64 = 0
    private let engineProvider: () throws -> ArchiveEngine

    var isInArchiveMode: Bool {
        contents != nil
    }

    var currentArchiveDirectoryPath: String {
        navigator.location.archiveDirectoryPath ?? ""
    }

    var breadcrumbItems: [UnifiedBreadcrumbItem] {
        navigator.breadcrumbItems()
    }

    var canStepUp: Bool {
        navigator.canStepUp
    }

    var navigationTitle: String {
        switch navigator.location {
        case .archive(let archiveURL, _):
            return archiveURL.lastPathComponent
        case .localDirectory(let dirURL):
            if dirURL == navigator.homeDirectory {
                return "Home"
            }
            return dirURL.path == "/" ? "/" : dirURL.lastPathComponent
        }
    }

    init(
        loadInitialHome: Bool = true,
        engineProvider: @escaping () throws -> ArchiveEngine = {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            return ArchiveEngine(sevenZipURL: sevenZipURL)
        }
    ) {
        self.engineProvider = engineProvider
        if loadInitialHome {
            loadLocalDirectory(navigator.homeDirectory)
        }
    }

    // MARK: - Unified File Browser Navigation

    func openLocalDirectory(_ url: URL) async {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        if session != nil && !pendingModifiedEdits.isEmpty {
            let canProceed = await confirmUnappliedEditsBeforeSwitch()
            if !canProceed { return }
        }
        navigationGeneration &+= 1
        isLoading = false
        if session != nil || contents != nil {
            closeSession()
        }
        navigator.enterLocalDirectory(url)
        loadLocalDirectory(url)
    }

    func refreshLocalDirectory() {
        guard case .localDirectory(let url) = navigator.location else { return }
        loadLocalDirectory(url)
    }

    func navigateToArchiveDirectory(_ directoryPath: String) {
        navigator.navigateToArchiveDirectory(directoryPath)
    }

    func navigateToBreadcrumb(_ item: UnifiedBreadcrumbItem) async {
        switch item.location {
        case .localDirectory(let url):
            await openLocalDirectory(url)
        case .archive(let archiveURL, let directoryPath):
            if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                navigator.navigateToArchiveDirectory(directoryPath)
            } else {
                await openArchive(at: archiveURL)
                if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                    navigator.navigateToArchiveDirectory(directoryPath)
                }
            }
        }
    }

    func stepUp() async {
        switch navigator.previewStepUp() {
        case .atRoot:
            return
        case .movedWithinArchive(let parentDir):
            navigator.navigateToArchiveDirectory(parentDir)
        case .movedToLocalDirectory(let parentURL),
             .exitedArchiveToParentDirectory(let parentURL):
            await openLocalDirectory(parentURL)
        }
    }

    func localItem(for id: LocalFileItem.ID?) -> LocalFileItem? {
        guard let id else { return nil }
        return localItems.first { $0.id == id }
    }

    func localItems(for ids: Set<LocalFileItem.ID>) -> [LocalFileItem] {
        localItems.filter { ids.contains($0.id) }
    }

    func trashLocalItems(_ items: [LocalFileItem]) {
        guard !items.isEmpty else { return }
        let urls = items.map(\.url)
        Task {
            let firstError: Error? = await Task.detached(priority: .userInitiated) {
                var capturedError: Error?
                for url in urls {
                    do {
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    } catch {
                        if capturedError == nil {
                            capturedError = error
                        }
                    }
                }
                return capturedError
            }.value
            refreshLocalDirectory()
            if let firstError {
                errorMessage = firstError.localizedDescription
            }
        }
    }

    private func loadLocalDirectory(_ url: URL) {
        localListingTask?.cancel()
        localDirectoryError = nil
        let token = navigationGeneration
        localListingTask = Task {
            do {
                let items = try await Task.detached(priority: .userInitiated) {
                    try LocalDirectoryListing.listItems(in: url)
                }.value
                guard !Task.isCancelled, token == self.navigationGeneration else { return }
                self.localItems = items
            } catch is CancellationError {
                // Superseded by newer navigation
            } catch {
                guard !Task.isCancelled, token == self.navigationGeneration else { return }
                self.localItems = []
                self.localDirectoryError = error.localizedDescription
            }
        }
    }

    func openArchive(at url: URL, filenameEncoding: FilenameEncoding = .automatic) async {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }

        let reusingExisting = session?.archiveURL.standardizedFileURL == url.standardizedFileURL
        if !reusingExisting && !pendingModifiedEdits.isEmpty {
            let canProceed = await confirmUnappliedEditsBeforeSwitch()
            if !canProceed { return }
        }

        navigationGeneration &+= 1
        let token = navigationGeneration
        localListingTask?.cancel()
        isLoading = true
        errorMessage = nil
        defer {
            if token == navigationGeneration {
                isLoading = false
            }
        }

        do {
            let engine = try engineProvider()
            let candidateSession = reusingExisting ? session! : ArchiveSession(archiveURL: url, engine: engine)

            do {
                let loaded = try await candidateSession.open(filenameEncoding: filenameEncoding)
                guard token == navigationGeneration else {
                    if !reusingExisting {
                        await candidateSession.close()
                    }
                    return
                }
                await activateSession(candidateSession, loaded: loaded)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                guard token == navigationGeneration else {
                    if !reusingExisting {
                        await candidateSession.close()
                    }
                    return
                }
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .openArchive(session: candidateSession, encoding: filenameEncoding),
                    errorMessage: nil
                )
            }
        } catch {
            if token == navigationGeneration {
                errorMessage = error.localizedDescription
            }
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

    // MARK: - Extraction

    private func activateSession(_ candidateSession: ArchiveSession, loaded: ArchiveContents) async {
        let isDifferentArchive = session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL
        if isDifferentArchive {
            resetSessionUIState()
            await session?.close()
            session = candidateSession
        }
        updateLoadedContents(loaded)
        if isDifferentArchive || !navigator.location.isArchive {
            navigator.enterArchive(loaded.url, directoryPath: "")
        }
        RecentArchivesStore.shared.record(loaded.url)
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
        isBusy = true
        busyLabel = "Updating Archive…"
        defer {
            isBusy = false
            busyLabel = ""
            AppIdleQuitCoordinator.shared.evaluate()
        }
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
        alert.informativeText = "Leaving this Archive will close the current Archive Session and discard unapplied external edits."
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
        localListingTask?.cancel()
        localListingTask = nil
        resetSessionUIState()
        let current = session
        session = nil
        contents = nil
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
                AppIdleQuitCoordinator.shared.evaluate()
            }
            await operation()
        }
    }

    private func updateLoadedContents(_ loaded: ArchiveContents) {
        contents = loaded
        if case .archive(let activeURL, let dirPath) = navigator.location,
           activeURL.standardizedFileURL == loaded.url.standardizedFileURL {
            let validated = loaded.validatedDirectoryPath(dirPath)
            if validated != dirPath {
                navigator.navigateToArchiveDirectory(validated)
            }
        }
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
