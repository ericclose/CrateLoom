import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

enum AppPreferences {
    static let autoWritebackEnabled = "autoWritebackEnabled"
    static let quitWhenIdleEnabled = "quitWhenIdleEnabled"
    static let moveSourceToTrashAfterExtraction = "moveSourceToTrashAfterExtraction"
    static let revealOutputInFinder = "revealOutputInFinder"
    static let appearanceMode = AppAppearanceStore.storageKey
    static let browserViewMode = BrowserViewModeStore.storageKey
    static let progressHUDKeepOnTop = ProgressHUDPreferenceStore.keepOnTopStorageKey

    static var shouldMoveSourceToTrashAfterExtraction: Bool {
        UserDefaults.standard.bool(forKey: moveSourceToTrashAfterExtraction)
    }

    static var shouldRevealOutputInFinder: Bool {
        UserDefaults.standard.object(forKey: revealOutputInFinder) as? Bool ?? true
    }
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
    var isOperationPaused = false
    var operationPauseController = OperationPauseController()
    var busyLabel = ""
    var operationProgress = OperationProgress(percentage: 0)
    var operationStartDate: Date?
    var operationThroughputEstimator = ThroughputEstimator(totalBytes: 0)
    private(set) var archiveFileSize: UInt64?
    private(set) var archiveModifiedDate: Date?
    private(set) var overallStatistics: ArchiveStatistics?
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    var pendingModifiedEdits: [TrackedEdit] = []
    var previewURL: URL?
    var quickInfoEntry: ArchiveEntry?
    var pendingLargePreviewEntry: ArchiveEntry?
    var passwordPrompt: PasswordPromptState?
    var conflictPrompt: ConflictPromptState?
    var integrityReport: IntegrityTestReport?
    var errorMessage: String?
    private(set) var searchFocusTrigger: UInt64 = 0
    private(set) var goToFolderTrigger: UInt64 = 0
    private(set) var showHiddenFiles = false
    var isInspectorPresented = false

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

    func toggleInspector() {
        withAnimation(.easeInOut(duration: 0.18)) {
            isInspectorPresented.toggle()
        }
    }

    var session: ArchiveSession?
    private(set) var sessionStack = NestedArchiveSessionStack()
    var activeOperationTask: Task<Void, Never>?
    private var localListingTask: Task<Void, Never>?
    private var navigationGeneration: UInt64 = 0
    private let engineProvider: () throws -> ArchiveEngine

    var isInArchiveMode: Bool {
        contents != nil
    }

    var isViewingNestedArchive: Bool {
        sessionStack.isNested
    }

    var currentArchiveDirectoryPath: String {
        navigator.location.archiveDirectoryPath ?? ""
    }

    var breadcrumbItems: [UnifiedBreadcrumbItem] {
        if sessionStack.isNested {
            return sessionStack.breadcrumbItems(
                homeDirectory: navigator.homeDirectory,
                activeDirectoryPath: currentArchiveDirectoryPath
            )
        }
        return navigator.breadcrumbItems()
    }

    var canStepUp: Bool {
        sessionStack.isNested || navigator.canStepUp
    }

    var canGoBack: Bool {
        sessionStack.isNested || navigator.canGoBack
    }

    var canGoForward: Bool {
        !sessionStack.isNested && navigator.canGoForward
    }

    var navigationTitle: String {
        if let active = sessionStack.activeLayer {
            return active.displayName
        }
        switch navigator.location {
        case .archive(let archiveURL, _):
            return archiveURL.lastPathComponent
        case .localDirectory(let dirURL):
            if dirURL == navigator.homeDirectory {
                return String(localized: "Home")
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
            errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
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
        if sessionStack.isNested {
            await popNestedArchiveLayer()
            return
        }
        guard let target = navigator.previewBack() else { return }
        await navigateHistory(to: target, isBack: true)
    }

    func goForward() async {
        guard !sessionStack.isNested, let target = navigator.previewForward() else { return }
        await navigateHistory(to: target, isBack: false)
    }

    private func navigateHistory(to target: UnifiedBrowserLocation, isBack: Bool) async {
        guard !isBusy else {
            errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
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
        navigator.navigateToArchiveDirectory(directoryPath, recordHistory: !sessionStack.isNested)
    }

    func navigateToBreadcrumb(_ item: UnifiedBreadcrumbItem) async {
        switch item.location {
        case .localDirectory(let url):
            await openLocalDirectory(url)
        case .archive(let archiveURL, let directoryPath):
            if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                navigator.navigateToArchiveDirectory(directoryPath, recordHistory: !sessionStack.isNested)
            } else if sessionStack.layers.contains(where: { $0.session.archiveURL.standardizedFileURL == archiveURL.standardizedFileURL }) {
                guard !isBusy else {
                    errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
                    return
                }
                guard let popped = sessionStack.popToArchive(matching: archiveURL),
                      let active = sessionStack.activeLayer
                else {
                    return
                }
                navigationGeneration &+= 1
                isLoading = false
                await restoreActiveStackLayer(active, directoryPath: directoryPath, cleanup: popped)
            } else {
                await openArchive(at: archiveURL)
                if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                    navigator.navigateToArchiveDirectory(directoryPath, recordHistory: !sessionStack.isNested)
                }
            }
        }
    }

    func stepUp() async {
        switch navigator.previewStepUp() {
        case .atRoot:
            return
        case .movedWithinArchive(let parentDir):
            navigator.navigateToArchiveDirectory(parentDir, recordHistory: !sessionStack.isNested)
        case .exitedArchiveToParentDirectory(let parentURL):
            if sessionStack.isNested {
                await popNestedArchiveLayer()
            } else {
                await openLocalDirectory(parentURL)
            }
        case .movedToLocalDirectory(let parentURL):
            await openLocalDirectory(parentURL)
        }
    }

    func openNestedArchive(_ entry: ArchiveEntry) async {
        guard !isBusy else {
            errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
            return
        }
        guard entry.isNestedArchive, let parentSession = session else { return }

        let parentDir = ArchiveContents.parentDirectory(of: entry.path) ?? ""
        navigationGeneration &+= 1
        let token = navigationGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if token == navigationGeneration {
                isLoading = false
            }
        }

        do {
            let (extractedURL, ephemeralCache) = try await parentSession.extractNestedArchive(entry: entry)
            guard token == navigationGeneration else {
                ephemeralCache.cleanup()
                return
            }

            let nestedSession = ArchiveSession(
                archiveURL: extractedURL,
                engine: parentSession.engine,
                isReadOnlySession: true
            )
            do {
                let loaded = try await nestedSession.open()
                guard token == navigationGeneration else {
                    await nestedSession.close()
                    ephemeralCache.cleanup()
                    return
                }
                let layer = NestedArchiveLayer(
                    session: nestedSession,
                    contents: loaded,
                    displayName: entry.name,
                    parentDirectoryPath: parentDir,
                    ephemeralCache: ephemeralCache
                )
                await pushNestedLayer(layer)
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                guard token == navigationGeneration else {
                    await nestedSession.close()
                    ephemeralCache.cleanup()
                    return
                }
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .openNestedArchive(
                        session: nestedSession,
                        displayName: entry.name,
                        parentDirectoryPath: parentDir,
                        ephemeralCache: ephemeralCache,
                        generation: token
                    ),
                    errorMessage: nil
                )
            } catch {
                await nestedSession.close()
                ephemeralCache.cleanup()
                throw error
            }
        } catch ArchiveEngineError.passwordRequired(let lockedURL) {
            if token == navigationGeneration {
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndOpenNestedArchive(entry: entry),
                    errorMessage: nil
                )
            }
        } catch {
            if token == navigationGeneration {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func popNestedArchiveLayer() async {
        guard !isBusy else {
            errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
            return
        }
        guard let (popped, restoredParentDir) = sessionStack.popNested(),
              let active = sessionStack.activeLayer
        else {
            return
        }
        navigationGeneration &+= 1
        isLoading = false
        await restoreActiveStackLayer(active, directoryPath: restoredParentDir, cleanup: [popped])
    }

    private func pushNestedLayer(_ layer: NestedArchiveLayer) async {
        sessionStack.push(layer)
        previewURL = nil
        session = layer.session
        navigator.enterArchive(layer.session.archiveURL, directoryPath: "", recordHistory: false)
        updateLoadedContents(layer.contents)
        selectedEncoding = layer.contents.filenameEncoding
        isSessionUnlocked = await layer.session.hasVerifiedPassword
    }

    private func restoreActiveStackLayer(
        _ active: NestedArchiveLayer,
        directoryPath: String,
        cleanup poppedLayers: [NestedArchiveLayer]
    ) async {
        previewURL = nil
        session = active.session
        let validated = active.contents.validatedDirectoryPath(directoryPath)
        navigator.enterArchive(active.session.archiveURL, directoryPath: validated, recordHistory: false)
        updateLoadedContents(active.contents)
        selectedEncoding = active.contents.filenameEncoding
        isSessionUnlocked = await active.session.hasVerifiedPassword
        await NestedArchiveSessionStack.closeAndCleanup(poppedLayers)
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
            errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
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
            case .openNestedArchive(let nestedSession, let displayName, let parentDir, let ephemeralCache, let generation):
                let loaded = try await nestedSession.open(password: password)
                guard generation == 0 || generation == navigationGeneration else {
                    await nestedSession.close()
                    ephemeralCache.cleanup()
                    passwordPrompt = nil
                    isUnlocking = false
                    return
                }
                let layer = NestedArchiveLayer(
                    session: nestedSession,
                    contents: loaded,
                    displayName: displayName,
                    parentDirectoryPath: parentDir,
                    ephemeralCache: ephemeralCache
                )
                await pushNestedLayer(layer)
            case .unlockCurrent,
                 .unlockAndPreview,
                 .unlockAndOpenNestedArchive,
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
            prompt.errorMessage = String(localized: "Incorrect password. Please try again.")
            passwordPrompt = prompt
            return
        } catch {
            isUnlocking = false
            prompt.errorMessage = error.localizedDescription
            passwordPrompt = prompt
            return
        }

        switch postMode {
        case .openArchive, .openNestedArchive, .unlockCurrent:
            break
        case .unlockAndPreview(let entry):
            await previewEntry(entry, forceLargeFile: true)
        case .unlockAndOpenNestedArchive(let entry):
            await openNestedArchive(entry)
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
        case .openNestedArchive(let nestedSession, _, _, let ephemeralCache, _):
            Task {
                await nestedSession.close()
                ephemeralCache.cleanup()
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

    func previewableEntry(for selection: Set<ArchiveEntry.ID>) -> ArchiveEntry? {
        guard selection.count == 1,
              let onlyID = selection.first,
              let selectedEntry = entry(for: onlyID),
              !selectedEntry.isDirectory else {
            return nil
        }
        return selectedEntry
    }

    func previewEntry(_ entry: ArchiveEntry, forceLargeFile: Bool = false) async {
        guard !entry.isDirectory, !isBusy, let activeSession = session else { return }
        errorMessage = nil

        // Fast path: already extracted into PreviewCache -> open immediately without showing busy bar.
        if let cached = await activeSession.cachedPreviewURL(for: entry) {
            previewURL = cached
            return
        }

        // Pre-extraction gate: avoid extracting unsupported binary/disk-image formats,
        // and prompt before extracting previewable files larger than 4 GiB.
        switch PreviewEligibility.evaluate(entry: entry) {
        case .unsupportedBinaryOrImage:
            quickInfoEntry = entry
            return
        case .requiresLargeFileConfirmation:
            if !forceLargeFile {
                pendingLargePreviewEntry = entry
                return
            }
        case .allowed:
            break
        }

        let expectedBytes: UInt64
        if contents?.format.isCompressedTar == true {
            expectedBytes = archiveFileSize ?? entry.uncompressedSize
        } else {
            expectedBytes = entry.uncompressedSize > 0 ? entry.uncompressedSize : (archiveFileSize ?? 0)
        }

        runBusyOperation(
            label: String(localized: "Preparing Quick Look…"),
            expectedBytes: expectedBytes
        ) { [weak self] in
            guard let self else { return }
            do {
                let extractedURL = try await activeSession.extractForPreview(
                    entry: entry,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.updateOperationProgress(update)
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                self.previewURL = extractedURL
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndPreview(entry: entry),
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled by user
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Archive Integrity Test & Checksum

    func testCurrentArchive() {
        guard !isBusy, let activeSession = session else { return }
        let expectedBytes = archiveFileSize ?? overallStatistics?.uncompressedSize ?? 0
        runBusyOperation(label: String(localized: "Testing Archive Integrity…"), expectedBytes: expectedBytes) { [weak self] in
            guard let self else { return }
            do {
                let result = try await activeSession.testIntegrity { update in
                    Task { @MainActor [weak self] in
                        self?.updateOperationProgress(update)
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
        var displacedLayers: [NestedArchiveLayer] = []
        if isDifferentArchive {
            resetSessionUIState()
            displacedLayers = sessionStack.replaceRoot(
                with: NestedArchiveLayer(session: candidateSession, contents: loaded)
            )
            session = candidateSession
        } else {
            sessionStack.updateActiveContents(loaded)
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
        if !sessionStack.isNested {
            RecentArchivesStore.shared.record(loaded.url)
        }
        selectedEncoding = loaded.filenameEncoding
        isSessionUnlocked = await candidateSession.hasVerifiedPassword
        if !displacedLayers.isEmpty {
            await NestedArchiveSessionStack.closeAndCleanup(displacedLayers)
        }
    }

    private func confirmUnappliedEditsBeforeSwitch() async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Unapplied Edits in Edit Workspace")
        alert.informativeText = String(localized: "Leaving this Archive will close the current Archive Session and discard unapplied external edits.")
        alert.addButton(withTitle: String(localized: "Update Archive & Continue"))
        alert.addButton(withTitle: String(localized: "Discard & Continue"))
        alert.addButton(withTitle: String(localized: "Cancel"))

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
        cancelPasswordPrompt()
        previewURL = nil
        pendingModifiedEdits = []
    }

    func toggleOperationPause() {
        guard isBusy else { return }
        if isOperationPaused {
            operationPauseController.resume()
            isOperationPaused = false
        } else {
            operationPauseController.pause()
            isOperationPaused = true
        }
    }

    func cancelActiveOperation() {
        operationPauseController.resumeAllForCancellation()
        isOperationPaused = false
        activeOperationTask?.cancel()
    }

    func closeSession() {
        navigationGeneration &+= 1
        operationPauseController.resumeAllForCancellation()
        isOperationPaused = false
        activeOperationTask?.cancel()
        activeOperationTask = nil
        localListingTask?.cancel()
        localListingTask = nil
        resetSessionUIState()
        let current = session
        let allLayers = sessionStack.removeAll()
        session = nil
        contents = nil
        archiveFileSize = nil
        archiveModifiedDate = nil
        overallStatistics = nil
        isSessionUnlocked = false
        Task {
            await NestedArchiveSessionStack.closeAndCleanup(allLayers)
            if let current, !allLayers.contains(where: { $0.session === current }) {
                await current.close()
            }
        }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.supportedContentTypes
        panel.prompt = String(localized: "Open")

        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await openArchive(at: url)
            }
        }
    }

    func updateLoadedContents(_ loaded: ArchiveContents) {
        contents = loaded
        sessionStack.updateActiveContents(loaded)
        if case .archive(let activeURL, let dirPath) = navigator.location,
           activeURL.standardizedFileURL == loaded.url.standardizedFileURL {
            let validated = loaded.validatedDirectoryPath(dirPath)
            if validated != dirPath {
                navigator.navigateToArchiveDirectory(validated, recordHistory: false)
            }
        }
        let metadata = Self.readFileMetadata(at: loaded.url)
        archiveFileSize = metadata.size
        archiveModifiedDate = metadata.modifiedDate
        overallStatistics = loaded.overallStatistics(archiveFileSize: metadata.size)
    }

    func updateRootLoadedContents(_ loaded: ArchiveContents) {
        if sessionStack.isNested {
            sessionStack.updateRootContents(loaded)
        } else {
            updateLoadedContents(loaded)
        }
    }

    private static func readFileMetadata(at url: URL) -> (size: UInt64?, modifiedDate: Date?) {
        let resolvedPath = url.resolvingSymlinksInPath().path
        let attrs = try? FileManager.default.attributesOfItem(atPath: resolvedPath)
        let size = (attrs?[.size] as? NSNumber)?.uint64Value
        let modifiedDate = attrs?[.modificationDate] as? Date
        return (size, modifiedDate)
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
