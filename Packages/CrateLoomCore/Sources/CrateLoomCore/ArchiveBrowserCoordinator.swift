import Foundation

/// How opening an Archive updates the Unified File Browser navigation history.
public enum ArchiveNavigationBehavior: Sendable, Equatable {
    case push(directoryPath: String = "")
    case history(isBack: Bool, directoryPath: String)
    case replace(directoryPath: String = "")
}

/// User decision when leaving an Archive Session that has unapplied Edit Workspace edits.
public enum UnappliedEditsResolution: Sendable, Equatable {
    case updateAndContinue
    case discardAndContinue
    case cancel
}

/// Narrow async dialog adapter separating AppKit sheets/alerts from `ArchiveBrowserCoordinator`.
public protocol ArchiveBrowserDialogAdapter: Sendable {
    /// Prompts for a password for `archiveURL` with an optional validation error message.
    /// Returns `nil` if the user cancels.
    @MainActor
    func promptPassword(for archiveURL: URL, errorMessage: String?) async -> String?

    /// Prompts the user when switching away from an Archive Session with unapplied edits.
    @MainActor
    func confirmUnappliedEdits() async -> UnappliedEditsResolution
}

/// Deep coordinator in `CrateLoomCore` owning Archive Session lifecycle, Nested Archive stack
/// transitions, navigation generation cancellation, unapplied Edit Workspace checks, and
/// async password unlock-and-retry orchestration.
@MainActor
public final class ArchiveBrowserCoordinator {
    public private(set) var navigator: UnifiedBrowserNavigator
    public private(set) var sessionStack = NestedArchiveSessionStack()
    public private(set) var session: ArchiveSession?
    public private(set) var contents: ArchiveContents?
    public private(set) var selectedEncoding: FilenameEncoding = .automatic
    public private(set) var isSessionUnlocked = false
    public private(set) var isLoading = false
    public private(set) var navigationGeneration: UInt64 = 0
    public private(set) var contentsRevision: UInt64 = 0
    public private(set) var pendingModifiedEdits: [TrackedEdit] = []
    private var suppressedAutoWritebackPaths: Set<String> = []

    public var onStateChange: (@MainActor () -> Void)?
    public var onArchiveActivated: (@MainActor (URL) -> Void)?
    public var onSessionReset: (@MainActor () -> Void)?
    public var onWriteBackBusyChange: (@MainActor (Bool) -> Void)?

    private let engineProvider: @Sendable () throws -> ArchiveEngine
    private let dialogAdapter: any ArchiveBrowserDialogAdapter
    private let wrongPasswordMessage: String
    private let isAutoWritebackEnabled: @Sendable () -> Bool

    public init(
        navigator: UnifiedBrowserNavigator = UnifiedBrowserNavigator(),
        engineProvider: @escaping @Sendable () throws -> ArchiveEngine,
        dialogAdapter: any ArchiveBrowserDialogAdapter,
        wrongPasswordMessage: String = "Incorrect password. Please try again.",
        isAutoWritebackEnabled: @escaping @Sendable () -> Bool = { AppPreferencesStore.shared.autoWritebackEnabled }
    ) {
        self.navigator = navigator
        self.engineProvider = engineProvider
        self.dialogAdapter = dialogAdapter
        self.wrongPasswordMessage = wrongPasswordMessage
        self.isAutoWritebackEnabled = isAutoWritebackEnabled
    }

    public var isInArchiveMode: Bool {
        contents != nil
    }

    public var isViewingNestedArchive: Bool {
        sessionStack.isNested
    }

    public var currentArchiveDirectoryPath: String {
        navigator.location.archiveDirectoryPath ?? ""
    }

    public var breadcrumbItems: [UnifiedBreadcrumbItem] {
        if sessionStack.isNested {
            return sessionStack.breadcrumbItems(
                homeDirectory: navigator.homeDirectory,
                activeDirectoryPath: currentArchiveDirectoryPath
            )
        }
        return navigator.breadcrumbItems()
    }

    public var canStepUp: Bool {
        sessionStack.isNested || navigator.canStepUp
    }

    public var canGoBack: Bool {
        sessionStack.isNested || navigator.canGoBack
    }

    public var canGoForward: Bool {
        !sessionStack.isNested && navigator.canGoForward
    }

    // MARK: - Navigation & Session Lifecycle

    /// Leaves any active Archive Session (confirming unapplied edits first) and enters `url`.
    /// Returns `true` if navigation proceeded, `false` if cancelled by the user.
    @discardableResult
    public func enterLocalDirectory(_ url: URL, recordHistory: Bool = true) async throws -> Bool {
        let generationBefore = navigationGeneration
        if session != nil && !pendingModifiedEdits.isEmpty {
            let canProceed = try await confirmUnappliedEditsBeforeSwitch()
            if !canProceed || generationBefore != navigationGeneration { return false }
        }
        let wasLoading = isLoading
        navigationGeneration &+= 1
        isLoading = false
        if session != nil || contents != nil {
            closeSession(incrementGeneration: false)
        } else if wasLoading {
            onSessionReset?()
        }
        navigator.enterLocalDirectory(url, recordHistory: recordHistory)
        notifyStateChange()
        return true
    }

    public func navigateToArchiveDirectory(_ directoryPath: String) {
        navigator.navigateToArchiveDirectory(directoryPath, recordHistory: !sessionStack.isNested)
        notifyStateChange()
    }

    /// Commits a history jump to `target`. Returns the local directory URL to list if switching to a local directory.
    public func navigateHistory(to target: UnifiedBrowserLocation, isBack: Bool) async throws -> URL? {
        let generationBefore = navigationGeneration
        switch target {
        case .localDirectory(let url):
            if session != nil && !pendingModifiedEdits.isEmpty {
                let canProceed = try await confirmUnappliedEditsBeforeSwitch()
                if !canProceed || generationBefore != navigationGeneration { return nil }
            }
            navigationGeneration &+= 1
            isLoading = false
            if session != nil || contents != nil {
                closeSession(incrementGeneration: false)
            }
            if isBack {
                navigator.commitGoBack()
            } else {
                navigator.commitGoForward()
            }
            notifyStateChange()
            return url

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
                notifyStateChange()
            } else {
                try await openArchive(
                    at: archiveURL,
                    navigation: .history(isBack: isBack, directoryPath: directoryPath)
                )
            }
            return nil
        }
    }

    /// Opens an Archive at `url`, prompting for a password in-place if Header Encryption is enabled.
    public func openArchive(
        at url: URL,
        filenameEncoding: FilenameEncoding = .automatic,
        navigation: ArchiveNavigationBehavior = .push()
    ) async throws {
        let reusingExisting = session?.archiveURL.standardizedFileURL == url.standardizedFileURL
        let generationBefore = navigationGeneration
        if !reusingExisting && !pendingModifiedEdits.isEmpty {
            let canProceed = try await confirmUnappliedEditsBeforeSwitch()
            if !canProceed || generationBefore != navigationGeneration { return }
        }

        navigationGeneration &+= 1
        let token = navigationGeneration
        isLoading = true
        notifyStateChange()
        defer {
            if token == navigationGeneration {
                isLoading = false
                notifyStateChange()
            }
        }

        let engine = try engineProvider()
        let candidateSession = reusingExisting ? session! : ArchiveSession(archiveURL: url, engine: engine)

        guard let loaded = try await openSessionWithPasswordRetry(
            candidateSession,
            filenameEncoding: filenameEncoding,
            token: token,
            cleanup: {
                if !reusingExisting {
                    await candidateSession.close()
                }
            }
        ) else {
            return
        }
        await activateSession(candidateSession, loaded: loaded, navigation: navigation)
    }

    /// Drills into a Nested Archive Entry, handling both outer-session unlock and inner Header Encryption.
    public func openNestedArchive(_ entry: ArchiveEntry) async throws {
        guard entry.isNestedArchive, let parentSession = session else { return }

        let parentDir = ArchiveContents.parentDirectory(of: entry.path) ?? ""
        navigationGeneration &+= 1
        let token = navigationGeneration
        isLoading = true
        notifyStateChange()
        defer {
            if token == navigationGeneration {
                isLoading = false
                notifyStateChange()
            }
        }

        let extracted: (URL, PreviewCache)? = try await withActiveSessionUnlockRetry { active in
            try await active.extractNestedArchive(entry: entry)
        }
        guard let (extractedURL, ephemeralCache) = extracted else { return }
        guard token == navigationGeneration else {
            ephemeralCache.cleanup()
            return
        }

        let nestedSession = ArchiveSession(
            archiveURL: extractedURL,
            engine: parentSession.engine,
            isReadOnlySession: true
        )

        guard let loaded = try await openSessionWithPasswordRetry(
            nestedSession,
            filenameEncoding: .automatic,
            token: token,
            cleanup: {
                await nestedSession.close()
                ephemeralCache.cleanup()
            }
        ) else {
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
    }

    private func openSessionWithPasswordRetry(
        _ targetSession: ArchiveSession,
        filenameEncoding: FilenameEncoding,
        token: UInt64,
        cleanup: () async -> Void
    ) async throws -> ArchiveContents? {
        var enteredPassword: String?
        var passwordError: String?

        while true {
            do {
                let loaded = try await targetSession.open(
                    password: enteredPassword,
                    filenameEncoding: filenameEncoding
                )
                guard token == navigationGeneration else {
                    await cleanup()
                    return nil
                }
                return loaded
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                guard token == navigationGeneration,
                      let supplied = await dialogAdapter.promptPassword(for: lockedURL, errorMessage: passwordError),
                      token == navigationGeneration
                else {
                    await cleanup()
                    return nil
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword(let lockedURL) {
                passwordError = wrongPasswordMessage
                guard token == navigationGeneration,
                      let supplied = await dialogAdapter.promptPassword(for: lockedURL, errorMessage: passwordError),
                      token == navigationGeneration
                else {
                    await cleanup()
                    return nil
                }
                enteredPassword = supplied
            } catch {
                await cleanup()
                throw error
            }
        }
    }

    public func popNestedArchiveLayer() async {
        guard let (popped, restoredParentDir) = sessionStack.popNested(),
              let active = sessionStack.activeLayer
        else {
            return
        }
        navigationGeneration &+= 1
        isLoading = false
        await restoreActiveStackLayer(active, directoryPath: restoredParentDir, cleanup: [popped])
    }

    public func popToNestedArchive(matching archiveURL: URL, directoryPath: String) async {
        guard let popped = sessionStack.popToArchive(matching: archiveURL),
              let active = sessionStack.activeLayer
        else {
            return
        }
        navigationGeneration &+= 1
        isLoading = false
        await restoreActiveStackLayer(active, directoryPath: directoryPath, cleanup: popped)
    }

    // MARK: - Async Password Unlock & Retry Seam

    /// Prompts for and verifies the password of `targetSession` (defaulting to the active session).
    /// Returns `true` when unlocked, `false` when cancelled by the user.
    @discardableResult
    public func unlockSessionInteractive(_ targetSession: ArchiveSession? = nil) async throws -> Bool {
        guard let activeSession = targetSession ?? session else { return false }
        var passwordError: String?

        while true {
            try Task.checkCancellation()
            guard let supplied = await dialogAdapter.promptPassword(
                for: activeSession.archiveURL,
                errorMessage: passwordError
            ) else {
                return false
            }
            try Task.checkCancellation()
            do {
                try await activeSession.verifyAndStorePassword(supplied)
                if activeSession === session {
                    isSessionUnlocked = await activeSession.hasVerifiedPassword
                    notifyStateChange()
                }
                return true
            } catch ArchiveEngineError.wrongPassword {
                passwordError = wrongPasswordMessage
            }
        }
    }

    /// Runs `operation` against `targetSession` (defaulting to the active session). If it throws
    /// `ArchiveEngineError.passwordRequired`, prompts to unlock the session and retries once unlocked.
    /// Returns `nil` if there is no session or if the user cancels the password prompt.
    public func withActiveSessionUnlockRetry<T>(
        targetSession: ArchiveSession? = nil,
        _ operation: @MainActor (ArchiveSession) async throws -> T
    ) async throws -> T? {
        guard let activeSession = targetSession ?? session else { return nil }
        while true {
            try Task.checkCancellation()
            do {
                return try await operation(activeSession)
            } catch ArchiveEngineError.passwordRequired {
                let unlocked = try await unlockSessionInteractive(activeSession)
                guard unlocked else { return nil }
            }
        }
    }

    // MARK: - Contents & Edit Workspace Updates

    public func updateLoadedContents(_ loaded: ArchiveContents) {
        contents = loaded
        contentsRevision &+= 1
        sessionStack.updateActiveContents(loaded)
        if case .archive(let activeURL, let dirPath) = navigator.location,
           activeURL.standardizedFileURL == loaded.url.standardizedFileURL
        {
            let validated = loaded.validatedDirectoryPath(dirPath)
            if validated != dirPath {
                navigator.navigateToArchiveDirectory(validated, recordHistory: false)
            }
        }
        notifyStateChange()
    }

    public func updateRootLoadedContents(_ loaded: ArchiveContents) {
        if sessionStack.isNested {
            sessionStack.updateRootContents(loaded)
            notifyStateChange()
        } else {
            updateLoadedContents(loaded)
        }
    }

    /// Records an external **Edit Workspace** modification without duplicating existing entries.
    /// Returns the entry path to write back immediately when auto-writeback is enabled and the browser is idle.
    @discardableResult
    public func recordExternalEdit(_ modified: TrackedEdit, isBusy: Bool) -> String? {
        suppressedAutoWritebackPaths.remove(modified.entryPath)
        if !pendingModifiedEdits.contains(where: { $0.entryPath == modified.entryPath }) {
            pendingModifiedEdits.append(modified)
            notifyStateChange()
        }
        guard isAutoWritebackEnabled(), !isBusy else { return nil }
        return modified.entryPath
    }

    /// Returns the next queued **Edit Workspace** entry path to write back automatically when idle,
    /// or `nil` when auto-writeback is disabled, the browser is busy, or no edits are pending.
    public func nextPendingAutoWritebackEntryPath(isBusy: Bool) -> String? {
        guard isAutoWritebackEnabled(), !isBusy else { return nil }
        return pendingModifiedEdits.first(where: { !suppressedAutoWritebackPaths.contains($0.entryPath) })?.entryPath
    }

    /// Writes a single pending **Edit Workspace** modification back into the root **Editable Archive**.
    /// Returns `true` when written back, `false` if there is no active session or password unlock was cancelled.
    /// `beginAttempt` is invoked on each attempt (including retries after password unlock) for stale-progress safety.
    @discardableResult
    public func writeBackEdit(
        for entryPath: String,
        beginAttempt: (@MainActor () -> (@Sendable (OperationProgress) -> Void))? = nil
    ) async throws -> Bool {
        guard let targetSession = sessionStack.rootLayer?.session ?? session else { return false }
        let encoding = sessionStack.rootLayer?.contents.filenameEncoding ?? selectedEncoding
        do {
            guard let updated = try await withActiveSessionUnlockRetry(targetSession: targetSession, { session in
                let onProgress = beginAttempt?()
                return try await session.writeBackEdit(
                    for: entryPath,
                    filenameEncoding: encoding,
                    onProgress: onProgress
                )
            }) else {
                suppressedAutoWritebackPaths.insert(entryPath)
                return false
            }
            suppressedAutoWritebackPaths.remove(entryPath)
            let stillDirty = await targetSession.hasUnappliedEdit(for: entryPath)
            if !stillDirty {
                pendingModifiedEdits.removeAll { $0.entryPath == entryPath }
            }
            updateRootLoadedContents(updated)
            return true
        } catch {
            suppressedAutoWritebackPaths.insert(entryPath)
            throw error
        }
    }

    /// Discards a pending **Edit Workspace** modification without writing it back to the **Archive**.
    public func ignoreEdit(for entryPath: String) async {
        suppressedAutoWritebackPaths.remove(entryPath)
        pendingModifiedEdits.removeAll { $0.entryPath == entryPath }
        notifyStateChange()
        guard let targetSession = sessionStack.rootLayer?.session ?? session else { return }
        await targetSession.ignoreEdit(for: entryPath)
    }

    public func writeBackAllPendingEdits() async throws -> Bool {
        guard let targetSession = sessionStack.rootLayer?.session ?? session else { return true }
        let encoding = sessionStack.rootLayer?.contents.filenameEncoding ?? selectedEncoding
        let paths = pendingModifiedEdits.map(\.entryPath)
        guard !paths.isEmpty else { return true }

        onWriteBackBusyChange?(true)
        defer { onWriteBackBusyChange?(false) }

        for path in paths {
            guard let updated = try await withActiveSessionUnlockRetry(targetSession: targetSession, { session in
                try await session.writeBackEdit(for: path, filenameEncoding: encoding)
            }) else {
                return false
            }
            updateRootLoadedContents(updated)
            suppressedAutoWritebackPaths.remove(path)
            let stillDirty = await targetSession.hasUnappliedEdit(for: path)
            if !stillDirty {
                pendingModifiedEdits.removeAll { $0.entryPath == path }
            }
            notifyStateChange()
        }
        return true
    }

    public func closeSession(incrementGeneration: Bool = true) {
        if incrementGeneration {
            navigationGeneration &+= 1
        }
        isLoading = false
        pendingModifiedEdits = []
        suppressedAutoWritebackPaths.removeAll()
        onSessionReset?()
        let current = session
        let allLayers = sessionStack.removeAll()
        session = nil
        if contents != nil {
            contents = nil
            contentsRevision &+= 1
        }
        isSessionUnlocked = false
        notifyStateChange()
        Task {
            await NestedArchiveSessionStack.closeAndCleanup(allLayers)
            if let current, !allLayers.contains(where: { $0.session === current }) {
                await current.close()
            }
        }
    }

    // MARK: - Private Helpers

    private func confirmUnappliedEditsBeforeSwitch() async throws -> Bool {
        switch await dialogAdapter.confirmUnappliedEdits() {
        case .updateAndContinue:
            return try await writeBackAllPendingEdits()
        case .discardAndContinue:
            return true
        case .cancel:
            return false
        }
    }

    private func activateSession(
        _ candidateSession: ArchiveSession,
        loaded: ArchiveContents,
        navigation: ArchiveNavigationBehavior
    ) async {
        let isDifferentArchive = session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL
        var displacedLayers: [NestedArchiveLayer] = []
        if isDifferentArchive {
            pendingModifiedEdits = []
            suppressedAutoWritebackPaths.removeAll()
            onSessionReset?()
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
        selectedEncoding = loaded.filenameEncoding
        isSessionUnlocked = await candidateSession.hasVerifiedPassword
        updateLoadedContents(loaded)
        if !sessionStack.isNested {
            onArchiveActivated?(loaded.url)
        }
        if !displacedLayers.isEmpty {
            await NestedArchiveSessionStack.closeAndCleanup(displacedLayers)
        }
    }

    private func pushNestedLayer(_ layer: NestedArchiveLayer) async {
        sessionStack.push(layer)
        session = layer.session
        navigator.enterArchive(layer.session.archiveURL, directoryPath: "", recordHistory: false)
        selectedEncoding = layer.contents.filenameEncoding
        isSessionUnlocked = await layer.session.hasVerifiedPassword
        updateLoadedContents(layer.contents)
    }

    private func restoreActiveStackLayer(
        _ active: NestedArchiveLayer,
        directoryPath: String,
        cleanup poppedLayers: [NestedArchiveLayer]
    ) async {
        session = active.session
        let validated = active.contents.validatedDirectoryPath(directoryPath)
        navigator.enterArchive(active.session.archiveURL, directoryPath: validated, recordHistory: false)
        selectedEncoding = active.contents.filenameEncoding
        isSessionUnlocked = await active.session.hasVerifiedPassword
        updateLoadedContents(active.contents)
        await NestedArchiveSessionStack.closeAndCleanup(poppedLayers)
    }

    private func notifyStateChange() {
        onStateChange?()
    }
}
