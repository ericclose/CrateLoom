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
    var isBusy = false
    var busyLabel = ""
    var operationProgress = OperationProgress(percentage: 0)
    var operationStartDate: Date?
    private(set) var archiveFileSize: UInt64?
    private(set) var overallStatistics: ArchiveStatistics?
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    var pendingModifiedEdits: [TrackedEdit] = []
    var previewURL: URL?
    var passwordPrompt: PasswordPromptState?
    var conflictPrompt: ConflictPromptState?
    var integrityReport: IntegrityTestReport?
    var errorMessage: String?
    private(set) var searchFocusTrigger: UInt64 = 0
    private(set) var goToFolderTrigger: UInt64 = 0
    private(set) var showHiddenFiles = false

    func focusSearchField() {
        searchFocusTrigger &+= 1
    }

    func presentGoToFolderSheet() {
        goToFolderTrigger &+= 1
    }

    func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        refreshLocalDirectory()
    }

    var session: ArchiveSession?
    var activeOperationTask: Task<Void, Never>?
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

    var canGoBack: Bool {
        navigator.canGoBack
    }

    var canGoForward: Bool {
        navigator.canGoForward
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

    func openLocalDirectory(_ url: URL, recordHistory: Bool = true) async {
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
        navigator.enterLocalDirectory(url, recordHistory: recordHistory)
        loadLocalDirectory(url)
    }

    func goToUserPath(_ rawPath: String) async -> String? {
        guard !isBusy else {
            return "Another operation is currently in progress. Please wait for it to finish."
        }
        let resolved = LocalDirectoryListing.resolveUserPath(rawPath, homeDirectory: navigator.homeDirectory)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir) else {
            return "Folder does not exist: \(resolved.path)"
        }
        if isDir.boolValue {
            let dirURL = URL(fileURLWithPath: resolved.path, isDirectory: true).standardizedFileURL
            await openLocalDirectory(dirURL)
            return nil
        }
        let fileURL = URL(fileURLWithPath: resolved.path, isDirectory: false).standardizedFileURL
        if ArchiveFormat.detect(from: fileURL) != nil {
            await openArchive(at: fileURL)
            return nil
        }
        return "Path is not a folder or supported Archive: \(resolved.path)"
    }

    func goBack() async {
        guard let target = navigator.previewBack() else { return }
        await navigateHistory(to: target, isBack: true)
    }

    func goForward() async {
        guard let target = navigator.previewForward() else { return }
        await navigateHistory(to: target, isBack: false)
    }

    private func navigateHistory(to target: UnifiedBrowserLocation, isBack: Bool) async {
        guard !isBusy else {
            errorMessage = "Another operation is currently in progress. Please wait for it to finish."
            return
        }
        let generationBefore = navigationGeneration
        switch target {
        case .localDirectory(let url):
            if session != nil && !pendingModifiedEdits.isEmpty {
                let canProceed = await confirmUnappliedEditsBeforeSwitch()
                if !canProceed || generationBefore != navigationGeneration { return }
            }
            navigationGeneration &+= 1
            isLoading = false
            if session != nil || contents != nil {
                closeSession()
            }
            if isBack {
                navigator.commitGoBack()
            } else {
                navigator.commitGoForward()
            }
            loadLocalDirectory(url)

        case .archive(let archiveURL, let directoryPath):
            if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                if isBack {
                    navigator.commitGoBack()
                } else {
                    navigator.commitGoForward()
                }
                let validated = contents?.validatedDirectoryPath(directoryPath) ?? ""
                if validated != directoryPath {
                    navigator.navigateToArchiveDirectory(validated, recordHistory: false)
                }
            } else {
                await openArchive(
                    at: archiveURL,
                    navigation: .history(isBack: isBack, directoryPath: directoryPath)
                )
            }
        }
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
        let includeHidden = showHiddenFiles
        localListingTask = Task {
            do {
                let items = try await Task.detached(priority: .userInitiated) {
                    try LocalDirectoryListing.listItems(in: url, includeHidden: includeHidden)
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

    func openArchive(
        at url: URL,
        filenameEncoding: FilenameEncoding = .automatic,
        navigation: ArchiveNavigationBehavior = .push()
    ) async {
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
                await activateSession(candidateSession, loaded: loaded, navigation: navigation)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                guard token == navigationGeneration else {
                    if !reusingExisting {
                        await candidateSession.close()
                    }
                    return
                }
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .openArchive(
                        session: candidateSession,
                        encoding: filenameEncoding,
                        navigation: navigation,
                        generation: token
                    ),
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
            case .openArchive(let candidateSession, let encoding, let navigation, let generation):
                let loaded = try await candidateSession.open(
                    password: password,
                    filenameEncoding: encoding
                )
                guard generation == 0 || generation == navigationGeneration else {
                    if session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL {
                        await candidateSession.close()
                    }
                    passwordPrompt = nil
                    isUnlocking = false
                    return
                }
                await activateSession(candidateSession, loaded: loaded, navigation: navigation)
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
        let currentPrompt = passwordPrompt
        passwordPrompt = nil
        switch currentPrompt?.mode {
        case .batchPassword(let onResult):
            onResult(nil)
        case .openArchive(let candidateSession, _, _, _):
            if session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL {
                Task { await candidateSession.close() }
            }
        default:
            break
        }
    }

    func reload(with encoding: FilenameEncoding) async {
        guard let url = contents?.url else { return }
        await openArchive(
            at: url,
            filenameEncoding: encoding,
            navigation: .replace(directoryPath: currentArchiveDirectoryPath)
        )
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

    // MARK: - Session Activation & Lifecycle

    private func activateSession(
        _ candidateSession: ArchiveSession,
        loaded: ArchiveContents,
        navigation: ArchiveNavigationBehavior = .push()
    ) async {
        let isDifferentArchive = session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL
        if isDifferentArchive {
            resetSessionUIState()
            await session?.close()
            session = candidateSession
        }
        switch navigation {
        case .push(let directoryPath):
            if isDifferentArchive || !navigator.location.isArchive {
                let validated = loaded.validatedDirectoryPath(directoryPath)
                navigator.enterArchive(loaded.url, directoryPath: validated, recordHistory: true)
            }
        case .replace(let directoryPath):
            let validated = loaded.validatedDirectoryPath(directoryPath)
            navigator.enterArchive(loaded.url, directoryPath: validated, recordHistory: false)
        case .history(let isBack, let directoryPath):
            if isBack {
                navigator.commitGoBack()
            } else {
                navigator.commitGoForward()
            }
            let validated = loaded.validatedDirectoryPath(directoryPath)
            if validated != directoryPath {
                navigator.navigateToArchiveDirectory(validated, recordHistory: false)
            }
        }
        updateLoadedContents(loaded)
        RecentArchivesStore.shared.record(loaded.url)
        selectedEncoding = loaded.filenameEncoding
        isSessionUnlocked = await candidateSession.hasVerifiedPassword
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

    func cancelActiveOperation() {
        activeOperationTask?.cancel()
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

    func updateLoadedContents(_ loaded: ArchiveContents) {
        contents = loaded
        if case .archive(let activeURL, let dirPath) = navigator.location,
           activeURL.standardizedFileURL == loaded.url.standardizedFileURL {
            let validated = loaded.validatedDirectoryPath(dirPath)
            if validated != dirPath {
                navigator.navigateToArchiveDirectory(validated, recordHistory: false)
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
