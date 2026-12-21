import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

/// AppKit dialog adapter bridging `ArchiveBrowserCoordinator` to the shared cancellation-safe
/// `BatchPasswordPromptCoordinator` and `NSAlert` for unapplied Edit Workspace confirmation.
@MainActor
private final class AppKitBrowserDialogAdapter: ArchiveBrowserDialogAdapter {
    private let passwordCoordinator: BatchPasswordPromptCoordinator

    init(passwordCoordinator: BatchPasswordPromptCoordinator) {
        self.passwordCoordinator = passwordCoordinator
    }

    func promptPassword(for archiveURL: URL, errorMessage: String?) async -> String? {
        await passwordCoordinator.prompt(for: archiveURL, errorMessage: errorMessage)
    }

    func confirmUnappliedEdits() async -> UnappliedEditsResolution {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Unapplied Edits in Edit Workspace")
        alert.informativeText = String(localized: "Leaving this Archive will close the current Archive Session and discard unapplied external edits.")
        alert.addButton(withTitle: String(localized: "Update Archive & Continue"))
        alert.addButton(withTitle: String(localized: "Discard & Continue"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .updateAndContinue
        case .alertSecondButtonReturn:
            return .discardAndContinue
        default:
            return .cancel
        }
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
    var busyLabel = ""
    let operationRunner = BatchOperationRunner()
    var operationSnapshot = BatchOperationSnapshot()
    private(set) var archiveFileSize: UInt64?
    private(set) var archiveModifiedDate: Date?
    private(set) var overallStatistics: ArchiveStatistics?
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    private(set) var pendingModifiedEdits: [TrackedEdit] = []
    var previewURL: URL?
    var quickInfoEntry: ArchiveEntry?
    var pendingLargePreviewEntry: ArchiveEntry?
    let passwordPromptCoordinator = BatchPasswordPromptCoordinator()
    let conflictPromptCoordinator = BatchConflictPromptCoordinator()
    var integrityReport: IntegrityTestReport?
    var errorMessage: String?
    private(set) var searchFocusTrigger: UInt64 = 0
    private(set) var goToFolderTrigger: UInt64 = 0
    private(set) var showHiddenFiles = false
    var isInspectorPresented = false

    let coordinator: ArchiveBrowserCoordinator
    var session: ArchiveSession?
    private(set) var sessionStack = NestedArchiveSessionStack()
    var activeOperationTask: Task<Void, Never>?
    private var localListingTask: Task<Void, Never>?
    private var lastSyncedContentsRevision: UInt64 = .max

    var isOperationPaused: Bool { operationSnapshot.isPaused }
    var operationPauseController: OperationPauseController { operationRunner.pauseController }
    var operationProgress: OperationProgress { operationSnapshot.progress }
    var operationStartDate: Date? { isBusy ? operationSnapshot.startDate : nil }
    var operationThroughputEstimator: ThroughputEstimator { operationSnapshot.throughputEstimator }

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
        coordinator.breadcrumbItems
    }

    var canStepUp: Bool {
        coordinator.canStepUp
    }

    var canGoBack: Bool {
        coordinator.canGoBack
    }

    var canGoForward: Bool {
        coordinator.canGoForward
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
        engineProvider: @escaping @Sendable () throws -> ArchiveEngine = {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            let zstdURL = try? ArchiveEngine.resolveZstdURL()
            return ArchiveEngine(sevenZipURL: sevenZipURL, zstdURL: zstdURL)
        }
    ) {
        let adapter = AppKitBrowserDialogAdapter(passwordCoordinator: passwordPromptCoordinator)
        self.coordinator = ArchiveBrowserCoordinator(
            engineProvider: engineProvider,
            dialogAdapter: adapter,
            wrongPasswordMessage: String(localized: "Incorrect password. Please try again.")
        )
        self.coordinator.onStateChange = { [weak self] in
            self?.syncFromCoordinator()
        }
        self.coordinator.onArchiveActivated = { url in
            RecentArchivesStore.shared.record(url)
        }
        self.coordinator.onSessionReset = { [weak self] in
            self?.passwordPromptCoordinator.resolve(nil)
            self?.conflictPromptCoordinator.resolve(ConflictDecision(action: .skip, applyToAll: true))
            self?.previewURL = nil
        }
        self.coordinator.onWriteBackBusyChange = { [weak self] active in
            guard let self else { return }
            self.isBusy = active
            self.busyLabel = active ? String(localized: "Updating Archive…") : ""
            if !active {
                AppIdleQuitCoordinator.shared.evaluate()
            }
        }
        syncFromCoordinator()
        if loadInitialHome {
            loadLocalDirectory(navigator.homeDirectory)
        }
    }

    private func syncFromCoordinator() {
        navigator = coordinator.navigator
        sessionStack = coordinator.sessionStack
        session = coordinator.session
        contents = coordinator.contents
        selectedEncoding = coordinator.selectedEncoding
        isSessionUnlocked = coordinator.isSessionUnlocked
        isLoading = coordinator.isLoading
        if pendingModifiedEdits != coordinator.pendingModifiedEdits {
            pendingModifiedEdits = coordinator.pendingModifiedEdits
        }

        guard lastSyncedContentsRevision != coordinator.contentsRevision else { return }
        lastSyncedContentsRevision = coordinator.contentsRevision

        if let loaded = coordinator.contents {
            let metadata = Self.readFileMetadata(at: loaded.url)
            archiveFileSize = metadata.size
            archiveModifiedDate = metadata.modifiedDate
            overallStatistics = loaded.overallStatistics(archiveFileSize: metadata.size)
        } else {
            archiveFileSize = nil
            archiveModifiedDate = nil
            overallStatistics = nil
        }
    }

    // MARK: - Unified File Browser Navigation

    func openLocalDirectory(_ url: URL, recordHistory: Bool = true) async {
        guard !isBusy else {
            errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
            return
        }
        do {
            let moved = try await coordinator.enterLocalDirectory(url, recordHistory: recordHistory)
            if moved {
                loadLocalDirectory(url)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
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
            guard !isBusy else {
                errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
                return
            }
            previewURL = nil
            await coordinator.popNestedArchiveLayer()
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
        do {
            if let localURL = try await coordinator.navigateHistory(to: target, isBack: isBack) {
                loadLocalDirectory(localURL)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshLocalDirectory() {
        guard case .localDirectory(let url) = navigator.location else { return }
        loadLocalDirectory(url)
    }

    func navigateToArchiveDirectory(_ directoryPath: String) {
        coordinator.navigateToArchiveDirectory(directoryPath)
    }

    func navigateToBreadcrumb(_ item: UnifiedBreadcrumbItem) async {
        switch item.location {
        case .localDirectory(let url):
            await openLocalDirectory(url)
        case .archive(let archiveURL, let directoryPath):
            if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                coordinator.navigateToArchiveDirectory(directoryPath)
            } else if sessionStack.layers.contains(where: { $0.session.archiveURL.standardizedFileURL == archiveURL.standardizedFileURL }) {
                guard !isBusy else {
                    errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
                    return
                }
                previewURL = nil
                await coordinator.popToNestedArchive(matching: archiveURL, directoryPath: directoryPath)
            } else {
                await openArchive(at: archiveURL)
                if contents?.url.standardizedFileURL == archiveURL.standardizedFileURL {
                    coordinator.navigateToArchiveDirectory(directoryPath)
                }
            }
        }
    }

    func stepUp() async {
        switch navigator.previewStepUp() {
        case .atRoot:
            return
        case .movedWithinArchive(let parentDir):
            coordinator.navigateToArchiveDirectory(parentDir)
        case .exitedArchiveToParentDirectory(let parentURL):
            if sessionStack.isNested {
                guard !isBusy else {
                    errorMessage = String(localized: "Another operation is currently in progress. Please wait for it to finish.")
                    return
                }
                previewURL = nil
                await coordinator.popNestedArchiveLayer()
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
        errorMessage = nil
        previewURL = nil
        do {
            try await coordinator.openNestedArchive(entry)
        } catch is CancellationError {
            // Cancelled by user
        } catch {
            errorMessage = error.localizedDescription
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
        let token = coordinator.navigationGeneration
        let includeHidden = showHiddenFiles
        localListingTask = Task {
            do {
                let items = try await Task.detached(priority: .userInitiated) {
                    try LocalDirectoryListing.listItems(in: url, includeHidden: includeHidden)
                }.value
                guard !Task.isCancelled, token == self.coordinator.navigationGeneration else { return }
                self.localItems = items
            } catch is CancellationError {
                // Superseded by newer navigation
            } catch {
                guard !Task.isCancelled, token == self.coordinator.navigationGeneration else { return }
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
        localListingTask?.cancel()
        errorMessage = nil
        do {
            try await coordinator.openArchive(
                at: url,
                filenameEncoding: filenameEncoding,
                navigation: navigation
            )
        } catch is CancellationError {
            // Cancelled by user
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestUnlockForCurrentArchive() {
        guard session != nil, !isBusy, !isUnlocking, passwordPromptCoordinator.promptState == nil else { return }
        Task {
            isUnlocking = true
            defer { isUnlocking = false }
            do {
                _ = try await coordinator.unlockSessionInteractive()
            } catch is CancellationError {
                // Cancelled
            } catch {
                errorMessage = error.localizedDescription
            }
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

    /// Returns a local file URL suitable for generating an Inspector thumbnail for an Archive Entry.
    /// Always reuses an existing `PreviewCache` file; otherwise silently extracts lightweight,
    /// non-streamed-TAR, unlocked media/document entries without triggering HUD or password prompts.
    func inspectorThumbnailURL(for entry: ArchiveEntry) async -> URL? {
        guard !entry.isDirectory, !entry.isNestedArchive, let activeSession = session else {
            return nil
        }
        if let cached = await activeSession.cachedPreviewURL(for: entry) {
            return cached
        }
        guard !isBusy,
              let format = contents?.format,
              PreviewEligibility.supportsInspectorThumbnail(
                  entry: entry,
                  archiveFormat: format,
                  isSessionUnlocked: isSessionUnlocked
              ) else {
            return nil
        }
        return try? await activeSession.extractForPreview(entry: entry)
    }

    func previewEntry(_ entry: ArchiveEntry, forceLargeFile: Bool = false) async {
        guard !entry.isDirectory, !isBusy, let activeSession = session else { return }
        errorMessage = nil

        if let cached = await activeSession.cachedPreviewURL(for: entry) {
            previewURL = cached
            return
        }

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
            label: String(localized: "Preparing Quick Look…")
        ) { [weak self] context in
            guard let self else { return }
            let extractedURL = try await self.coordinator.withActiveSessionUnlockRetry { session in
                let onProgress = context.beginAttempt(expectedBytes: expectedBytes)
                return try await session.extractForPreview(
                    entry: entry,
                    onProgress: onProgress
                )
            }
            guard !Task.isCancelled, let extractedURL else { return }
            self.previewURL = extractedURL
        }
    }

    // MARK: - Archive Integrity Test & Checksum

    func testCurrentArchive() {
        guard !isBusy, session != nil else { return }
        let expectedBytes = archiveFileSize ?? overallStatistics?.uncompressedSize ?? 0
        runBusyOperation(label: String(localized: "Testing Archive Integrity…")) { [weak self] context in
            guard let self else { return }
            if let result = try await self.coordinator.withActiveSessionUnlockRetry({ session in
                let onProgress = context.beginAttempt(expectedBytes: expectedBytes)
                return try await session.testIntegrity(onProgress: onProgress)
            }) {
                self.integrityReport = IntegrityTestReport(results: [result])
            }
        }
    }

    // MARK: - Session Control & Panels

    func toggleOperationPause() {
        guard isBusy else { return }
        operationRunner.togglePause()
    }

    func cancelActiveOperation() {
        operationRunner.resumeForCancellation()
        activeOperationTask?.cancel()
    }

    func closeSession() {
        operationRunner.resumeForCancellation()
        activeOperationTask?.cancel()
        activeOperationTask = nil
        localListingTask?.cancel()
        localListingTask = nil
        coordinator.closeSession()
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
        coordinator.updateLoadedContents(loaded)
    }

    func updateRootLoadedContents(_ loaded: ArchiveContents) {
        coordinator.updateRootLoadedContents(loaded)
    }

    private static func readFileMetadata(at url: URL) -> (size: UInt64?, modifiedDate: Date?) {
        let resolvedPath = url.resolvingSymlinksInPath().path
        let attrs = try? FileManager.default.attributesOfItem(atPath: resolvedPath)
        let size = (attrs?[.size] as? NSNumber)?.uint64Value
        let modifiedDate = attrs?[.modificationDate] as? Date
        return (size, modifiedDate)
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
