import AppKit
import CrateLoomCore
import SwiftUI

/// Coordinates the 3-second idle-quit grace timer across all browser and standalone utility windows.
@MainActor
final class AppIdleQuitCoordinator {
    static let shared = AppIdleQuitCoordinator()

    private lazy var controller = IdleQuitController(
        graceInterval: .seconds(3),
        isEnabled: {
            UserDefaults.standard.object(forKey: AppPreferences.quitWhenIdleEnabled) as? Bool ?? true
        },
        snapshotProvider: { [weak self] in
            self?.currentActivitySnapshot(excluding: nil)
                ?? IdleActivitySnapshot(visibleWindowCount: 0, activeOperationCount: 0)
        },
        onTerminate: {
            NSApplication.shared.terminate(nil)
        }
    )

    private var observers: [NSObjectProtocol] = []
    private var activeUtilityOperations = 0
    private var pendingCloseEvaluationTask: Task<Void, Never>?

    private init() {}

    func startObserving() {
        guard observers.isEmpty else { return }

        let closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let closingWindow = notification.object as? NSWindow
            MainActor.assumeIsolated {
                self?.scheduleEvaluationAfterClose(of: closingWindow)
            }
        }

        let focusObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelPendingTermination()
            }
        }

        observers = [closeObserver, focusObserver]
    }

    func beginBackgroundActivity() {
        activeUtilityOperations += 1
        cancelPendingTermination()
    }

    func endBackgroundActivity() {
        activeUtilityOperations = max(0, activeUtilityOperations - 1)
        evaluate()
    }

    func cancelPendingTermination() {
        pendingCloseEvaluationTask?.cancel()
        pendingCloseEvaluationTask = nil
        controller.cancelPendingTermination()
    }

    func evaluate() {
        pendingCloseEvaluationTask?.cancel()
        pendingCloseEvaluationTask = nil
        controller.evaluateIdleState()
    }

    private func scheduleEvaluationAfterClose(of closingWindow: NSWindow?) {
        let snapshot = currentActivitySnapshot(excluding: closingWindow)
        guard snapshot.isIdle else {
            cancelPendingTermination()
            return
        }
        pendingCloseEvaluationTask?.cancel()
        pendingCloseEvaluationTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.pendingCloseEvaluationTask = nil
            self.controller.evaluateIdleState()
        }
    }

    private func currentActivitySnapshot(excluding closingWindow: NSWindow?) -> IdleActivitySnapshot {
        let openWindows = countOpenAppWindows(excluding: closingWindow)
        let activeOps = BrowserWindowController.shared.activeOperationCount + activeUtilityOperations
        return IdleActivitySnapshot(
            visibleWindowCount: openWindows,
            activeOperationCount: activeOps
        )
    }

    private func countOpenAppWindows(excluding closingWindow: NSWindow?) -> Int {
        if NSApplication.shared.modalWindow != nil {
            return 1
        }

        var openCount = BrowserWindowController.shared.openWindowCount(excluding: closingWindow)

        let standaloneWindows: [NSWindow?] = [
            ArchiveConversionWindowController.shared.window,
            ChecksumWindowController.shared.window,
            CompressionWindowController.shared.window,
            ExtractionWindowController.shared.window,
            IntegrityTestWindowController.shared.window,
            OnboardingWindowController.shared.window,
        ]
        var countedIDs = Set<ObjectIdentifier>()
        for case let window? in standaloneWindows where window !== closingWindow {
            if window.contentViewController != nil
                && (window.isVisible || window.isMiniaturized || NSApplication.shared.isHidden)
            {
                openCount += 1
                countedIDs.insert(ObjectIdentifier(window))
            }
        }

        // Include other app windows such as Settings or active sheets.
        for window in NSApplication.shared.windows where window !== closingWindow {
            let id = ObjectIdentifier(window)
            if countedIDs.contains(id) || BrowserWindowController.shared.ownsWindow(window) {
                continue
            }
            let isOpen = window.isVisible || window.isMiniaturized
            let isRelevant = (window.styleMask.contains(.titled) && window.level == .normal) || window.isSheet
            if isOpen && isRelevant {
                openCount += 1
            }
        }

        return openCount
    }
}

/// Manages main Archive browser windows on demand so cold launches triggered by Finder
/// actions (Checksum, Compression, Extraction, Integrity Test) never flash an empty window.
@MainActor
final class BrowserWindowController {
    static let shared = BrowserWindowController()

    private struct WindowEntry {
        let window: NSWindow
        let viewModel: ArchiveBrowserViewModel
        let closeObserver: NSObjectProtocol
    }

    private var entries: [ObjectIdentifier: WindowEntry] = [:]

    var visibleWindowCount: Int {
        entries.values.filter { $0.window.isVisible }.count
    }

    func openWindowCount(excluding closingWindow: NSWindow? = nil) -> Int {
        entries.values.filter { $0.window !== closingWindow }.count
    }

    func ownsWindow(_ window: NSWindow) -> Bool {
        entries[ObjectIdentifier(window)] != nil
    }

    var activeOperationCount: Int {
        entries.values.filter { $0.viewModel.isBusy || $0.viewModel.isLoading }.count
    }

    /// Directories inside `PreviewCache` currently backing open Nested Archive layers or active previews.
    func protectedPreviewCacheDirectories() -> Set<URL> {
        let cacheRoot = PreviewCache.defaultRootDirectory.standardizedFileURL.path + "/"
        var protected = Set<URL>()
        for entry in entries.values {
            for layer in entry.viewModel.sessionStack.layers {
                let archivePath = layer.session.archiveURL.standardizedFileURL.path
                if archivePath.hasPrefix(cacheRoot) {
                    let relative = String(archivePath.dropFirst(cacheRoot.count))
                    if let sessionFolder = relative.split(separator: "/").first {
                        protected.insert(
                            PreviewCache.defaultRootDirectory
                                .appendingPathComponent(String(sessionFolder), isDirectory: true)
                                .standardizedFileURL
                        )
                    }
                }
            }
        }
        return protected
    }

    func openOrFocusMainWindow() {
        if let existing = entries.values.first(where: { $0.window.isVisible }) {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.window.makeKeyAndOrderFront(nil)
            return
        }
        openNewWindow()
    }

    @discardableResult
    func openNewWindow(
        initialArchiveURL: URL? = nil,
        initialDirectoryURL: URL? = nil
    ) -> ArchiveBrowserViewModel {
        AppIdleQuitCoordinator.shared.cancelPendingTermination()
        let loadDefaultHome = initialArchiveURL == nil && initialDirectoryURL == nil
        let viewModel = ArchiveBrowserViewModel(loadInitialHome: loadDefaultHome)
        let rootView = ArchiveBrowserView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = initialArchiveURL?.lastPathComponent
            ?? initialDirectoryURL?.lastPathComponent
            ?? String(localized: "Home")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1000, height: 620))
        window.minSize = NSSize(width: 780, height: 480)
        window.isReleasedWhenClosed = false
        window.center()

        let key = ObjectIdentifier(window)
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let entry = self?.entries.removeValue(forKey: key) else { return }
                NotificationCenter.default.removeObserver(entry.closeObserver)
                entry.viewModel.closeSession()
                entry.window.contentViewController = nil
            }
        }

        entries[key] = WindowEntry(window: window, viewModel: viewModel, closeObserver: observer)

        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        if let initialArchiveURL {
            Task {
                await viewModel.openArchive(at: initialArchiveURL)
            }
        } else if let initialDirectoryURL {
            Task {
                await viewModel.openLocalDirectory(initialDirectoryURL)
            }
        }

        return viewModel
    }

    func openArchive(at url: URL) {
        let standardized = url.standardizedFileURL

        if let existing = entries.values.first(where: {
            $0.viewModel.contents?.url.standardizedFileURL == standardized
        }) {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.window.makeKeyAndOrderFront(nil)
            return
        }

        if let reusable = entries.values.first(where: {
            $0.window.isVisible
                && $0.viewModel.contents == nil
                && !$0.viewModel.isLoading
                && !$0.viewModel.isBusy
        }) {
            NSApplication.shared.activate(ignoringOtherApps: true)
            reusable.window.makeKeyAndOrderFront(nil)
            Task {
                await reusable.viewModel.openArchive(at: url)
            }
            return
        }

        openNewWindow(initialArchiveURL: url)
    }

    func openArchivePanelInFrontWindow() {
        if let keyWindow = NSApplication.shared.keyWindow,
           let entry = entries[ObjectIdentifier(keyWindow)] {
            entry.viewModel.presentOpenPanel()
            return
        }
        if let existing = entries.values.first(where: { $0.window.isVisible }) {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existing.window.makeKeyAndOrderFront(nil)
            existing.viewModel.presentOpenPanel()
            return
        }
        let viewModel = openNewWindow()
        viewModel.presentOpenPanel()
    }

    func focusSearchInFrontWindow() {
        guard let keyWindow = NSApplication.shared.keyWindow,
              let entry = entries[ObjectIdentifier(keyWindow)]
        else {
            return
        }
        entry.viewModel.focusSearchField()
        if let searchItem = keyWindow.toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first {
            searchItem.beginSearchInteraction()
            keyWindow.makeFirstResponder(searchItem.searchField)
        }
    }

    func frontBrowserViewModel() -> ArchiveBrowserViewModel? {
        guard let keyWindow = NSApplication.shared.keyWindow,
              let entry = entries[ObjectIdentifier(keyWindow)]
        else {
            return nil
        }
        return entry.viewModel
    }
}

private enum LaunchRoute {
    case openArchive(URL)
    case compressOptions(CompressionRequest)
    case quickCompress(CompressionRequest)
    case extractHere([URL])
    case extractToFolder([URL])
    case extractTo([URL])
    case testArchives([URL])
    case checksum([URL], ChecksumAlgorithm)
}

final class CrateLoomAppDelegate: NSObject, NSApplicationDelegate {
    private var handledExternalLaunchAction = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            AppPreferences.quitWhenIdleEnabled: true,
            AppPreferences.revealOutputInFinder: true,
            AppPreferences.moveSourceToTrashAfterExtraction: false,
            AppPreferences.appearanceMode: AppAppearanceMode.automatic.rawValue,
            AppPreferences.browserViewMode: BrowserViewMode.list.rawValue,
            AppPreferences.progressHUDKeepOnTop: true,
            AppPreferences.finderContextMenusOnExternalStorage: true,
            AppPreferences.hasCompletedOnboarding: false,
            AppPreferences.appLanguage: AppLanguagePreference.system.rawValue,
        ])
        AppAppearanceManager.shared.startObserving()
        PreviewCache.purgeStaleCaches()
        EditWorkspace.purgeStaleWorkspaces()
        ArchiveDragPromiseDeliverer.purgeStaleStagingDirectories()
        ArchiveEngine.purgeStaleConversionStagingDirectories()
        NSApplication.shared.servicesProvider = self
        NSUpdateDynamicServices()
        AppIdleQuitCoordinator.shared.startObserving()

        if handleUITestingLaunchArguments() {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            Task { @MainActor in
                guard let self, !self.handledExternalLaunchAction else { return }
                let hasAnyVisibleWindow = BrowserWindowController.shared.visibleWindowCount > 0
                    || ChecksumWindowController.shared.window?.isVisible == true
                    || CompressionWindowController.shared.window?.isVisible == true
                    || ExtractionWindowController.shared.window?.isVisible == true
                    || IntegrityTestWindowController.shared.window?.isVisible == true
                    || OnboardingWindowController.shared.window?.isVisible == true
                if !hasAnyVisibleWindow {
                    if OnboardingPreferenceStore().shouldPresentOnLaunch(
                        isUITesting: false,
                        handledExternalLaunchAction: self.handledExternalLaunchAction
                    ) {
                        OnboardingWindowController.shared.present(isReplay: false)
                    } else {
                        BrowserWindowController.shared.openNewWindow()
                    }
                }
            }
        }
    }

    @MainActor
    private func handleUITestingLaunchArguments() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--uitesting") else { return false }

        handledExternalLaunchAction = true
        AppIdleQuitCoordinator.shared.cancelPendingTermination()
        UserDefaults.standard.set(false, forKey: AppPreferences.quitWhenIdleEnabled)
        UserDefaults.standard.set(true, forKey: "hasDismissedFinderOnboarding")
        UserDefaults.standard.set(true, forKey: AppPreferences.hasCompletedOnboarding)
        UserDefaults.standard.set(false, forKey: AppPreferences.revealOutputInFinder)
        UserDefaults.standard.set(BrowserViewMode.list.rawValue, forKey: AppPreferences.browserViewMode)

        if args.contains("--uitesting-onboarding") {
            OnboardingWindowController.shared.present(isReplay: false)
            return true
        }

        func argumentValue(after flag: String) -> String? {
            guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
            return args[idx + 1]
        }

        if let dirPath = argumentValue(after: "--uitesting-dir") {
            let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            BrowserWindowController.shared.openNewWindow(initialDirectoryURL: dirURL)
            return true
        }

        if let archivePath = argumentValue(after: "--uitesting-open") {
            let archiveURL = URL(fileURLWithPath: archivePath)
            BrowserWindowController.shared.openNewWindow(initialArchiveURL: archiveURL)
            return true
        }

        if let compressPath = argumentValue(after: "--uitesting-compress") {
            let sourceURL = URL(fileURLWithPath: compressPath)
            if let request = try? CompressionRequest.makeDefault(for: [sourceURL]) {
                CompressionWindowController.shared.presentOptions(request: request)
            }
            return true
        }

        if let convertPath = argumentValue(after: "--uitesting-convert") {
            let archiveURL = URL(fileURLWithPath: convertPath)
            ArchiveConversionWindowController.shared.present(archiveURLs: [archiveURL])
            return true
        }

        if args.contains("--uitesting-settings") {
            let hosting = NSHostingController(rootView: FinderIntegrationSettingsView())
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "Settings")
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 740, height: 520))
            window.center()
            NSApplication.shared.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            Self.uiTestSettingsWindow = window
            return true
        }

        BrowserWindowController.shared.openNewWindow()
        return true
    }

    @MainActor
    private static var uiTestSettingsWindow: NSWindow?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppIdleQuitCoordinator.shared.cancelPendingTermination()
        if !flag {
            BrowserWindowController.shared.openOrFocusMainWindow()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        handledExternalLaunchAction = true
        AppIdleQuitCoordinator.shared.cancelPendingTermination()

        var route: LaunchRoute?
        var directURLs: [URL] = []

        for url in urls {
            if let action = FinderHandoff.parseAction(from: url) {
                guard route == nil else { continue }
                switch action {
                case .open(let archiveURL):
                    route = .openArchive(archiveURL)
                case .compress(let sources):
                    if let request = try? CompressionRequest.makeDefault(for: sources) {
                        route = .compressOptions(request)
                    }
                case .quickCompress:
                    if let request = try? FinderHandoff.makeQuickCompressionRequest(from: url) {
                        route = .quickCompress(request)
                    }
                case .extractHere(let archives):
                    route = .extractHere(archives)
                case .extractToFolder(let archives):
                    route = .extractToFolder(archives)
                case .extractTo(let archives):
                    route = .extractTo(archives)
                case .testArchives(let archives):
                    route = .testArchives(archives)
                case .checksum(let targetURLs, let algorithm):
                    route = .checksum(targetURLs, algorithm)
                }
            } else {
                directURLs.append(url)
            }
        }

        if route == nil, !directURLs.isEmpty {
            if directURLs.count == 1,
               let onlyURL = directURLs.first,
               !onlyURL.hasDirectoryPath,
               ArchiveFormat.detect(from: onlyURL) != nil {
                route = .openArchive(onlyURL)
            } else if let request = try? CompressionRequest.makeDefault(for: directURLs) {
                route = .compressOptions(request)
            }
        }

        guard let resolvedRoute = route else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }
        Task { @MainActor in
            switch resolvedRoute {
            case .openArchive(let archiveURL):
                BrowserWindowController.shared.openArchive(at: archiveURL)
            case .compressOptions(let request):
                CompressionWindowController.shared.presentOptions(request: request)
            case .quickCompress(let request):
                CompressionWindowController.shared.presentQuickCompression(request: request)
            case .extractHere(let archives):
                ExtractionWindowController.shared.present(
                    archiveURLs: archives,
                    promptForDestination: false,
                    strategy: .smart
                )
            case .extractToFolder(let archives):
                ExtractionWindowController.shared.present(
                    archiveURLs: archives,
                    promptForDestination: false,
                    strategy: .forcedFolder
                )
            case .extractTo(let archives):
                ExtractionWindowController.shared.present(
                    archiveURLs: archives,
                    promptForDestination: true,
                    strategy: .smart
                )
            case .testArchives(let archives):
                IntegrityTestWindowController.shared.present(archiveURLs: archives)
            case .checksum(let targetURLs, let algorithm):
                ChecksumWindowController.shared.present(urls: targetURLs, algorithm: algorithm)
            }
        }
    }

    @objc func compressSelectedFiles(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        handledExternalLaunchAction = true
        MainActor.assumeIsolated {
            AppIdleQuitCoordinator.shared.cancelPendingTermination()
        }

        let urls = pboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []

        guard let request = try? CompressionRequest.makeDefault(for: urls) else {
            error.pointee = "No files or folders were selected." as NSString
            MainActor.assumeIsolated {
                AppIdleQuitCoordinator.shared.evaluate()
            }
            return
        }

        Task { @MainActor in
            CompressionWindowController.shared.presentOptions(request: request)
        }
    }
}

@main
struct CrateLoomApp: App {
    @NSApplicationDelegateAdaptor(CrateLoomAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            FinderIntegrationSettingsView()
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    BrowserWindowController.shared.openNewWindow()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Open Archive…") {
                    BrowserWindowController.shared.openArchivePanelInFrontWindow()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") {
                    BrowserWindowController.shared.focusSearchInFrontWindow()
                }
                .keyboardShortcut("f", modifiers: .command)
            }
            CommandGroup(after: .sidebar) {
                Button("Toggle Inspector") {
                    BrowserWindowController.shared.frontBrowserViewModel()?.toggleInspector()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandMenu("Go") {
                Button("Back") {
                    guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return }
                    if let vm = BrowserWindowController.shared.frontBrowserViewModel() {
                        Task { await vm.goBack() }
                    }
                }
                .keyboardShortcut("[", modifiers: .command)

                Button("Forward") {
                    guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return }
                    if let vm = BrowserWindowController.shared.frontBrowserViewModel() {
                        Task { await vm.goForward() }
                    }
                }
                .keyboardShortcut("]", modifiers: .command)

                Button("Enclosing Folder") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSResponder.moveToBeginningOfDocument(_:)), to: nil, from: nil)
                        return
                    }
                    if let vm = BrowserWindowController.shared.frontBrowserViewModel() {
                        Task { await vm.stepUp() }
                    }
                }
                .keyboardShortcut(.upArrow, modifiers: .command)

                Divider()

                Button("Go to Folder…") {
                    BrowserWindowController.shared.frontBrowserViewModel()?.presentGoToFolderSheet()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("Toggle Hidden Files") {
                    BrowserWindowController.shared.frontBrowserViewModel()?.toggleHiddenFiles()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])
            }
        }
    }
}
