import AppKit
import CrateLoomCore
import CrateLoomUI
import Observation
import SwiftUI

/// Borderless `NSWindow` subclass that can still become key so attached sheets
/// (password prompts, conflict dialogs) and keyboard shortcuts work properly.
private final class ProgressHUDWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Reusable window host for CrateLoom's standalone utility windows
/// (Extraction, Archive Integrity Test, Archive Conversion, Compression, and Checksum).
/// Supports both standard titled windows (configuration / error / report sheets)
/// and the borderless translucent Progress HUD with live Keep-on-Top preference tracking.
@MainActor
final class StandaloneUtilityWindowHost: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private var isPresentingHUD = false
    private let defaultsObserverBox = Locked<NSObjectProtocol?>(nil)
    var onWillClose: (() -> Void)?

    var isVisible: Bool {
        window?.isVisible == true
    }

    init(onWillClose: (() -> Void)? = nil) {
        self.onWillClose = onWillClose
        super.init()
    }

    deinit {
        if let observer = defaultsObserverBox.value {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func present<Content: View>(
        title: String,
        contentSize: NSSize,
        minSize: NSSize? = nil,
        resizable: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        AppIdleQuitCoordinator.shared.cancelPendingTermination()
        let id = UUID()
        stopObservingHUDPreferences()

        let hostingController = NSHostingController(rootView: content().id(id))
        hostingController.sizingOptions = []

        let styleMask: NSWindow.StyleMask = resizable
            ? [.titled, .closable, .miniaturizable, .resizable]
            : [.titled, .closable, .miniaturizable]

        let targetWindow: NSWindow
        if let existing = window, !isPresentingHUD {
            existing.styleMask = styleMask
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            detachExistingWindowForTransition()
            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.styleMask = styleMask
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            window = newWindow
            targetWindow = newWindow
        }

        isPresentingHUD = false
        targetWindow.level = .normal
        targetWindow.isOpaque = true
        targetWindow.hasShadow = true
        targetWindow.isMovableByWindowBackground = false
        targetWindow.title = title
        targetWindow.titlebarAppearsTransparent = true
        targetWindow.backgroundColor = CrateLoomTheme.canvasNSColor
        targetWindow.contentMinSize = minSize ?? contentSize
        targetWindow.setContentSize(contentSize)
        targetWindow.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    func presentHUD<Content: View>(
        contentSize: NSSize = NSSize(width: 480, height: 132),
        @ViewBuilder content: () -> Content
    ) {
        AppIdleQuitCoordinator.shared.cancelPendingTermination()
        let id = UUID()

        let hostingController = NSHostingController(rootView: content().id(id))
        hostingController.sizingOptions = []

        let targetWindow: NSWindow
        if let existing = window, isPresentingHUD {
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            detachExistingWindowForTransition()
            let hudWindow = ProgressHUDWindow(
                contentRect: NSRect(origin: .zero, size: contentSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            hudWindow.contentViewController = hostingController
            hudWindow.isReleasedWhenClosed = false
            hudWindow.delegate = self
            hudWindow.isOpaque = false
            hudWindow.backgroundColor = .clear
            hudWindow.hasShadow = true
            hudWindow.isMovableByWindowBackground = true
            hudWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window = hudWindow
            targetWindow = hudWindow
        }

        isPresentingHUD = true
        let keepOnTop = applyHUDWindowLevel(to: targetWindow)
        startObservingHUDPreferences()
        targetWindow.setContentSize(contentSize)
        targetWindow.center()
        if keepOnTop && !NSApplication.shared.isActive {
            targetWindow.orderFrontRegardless()
        } else {
            targetWindow.orderFront(nil)
        }
    }

    func presentError(
        title: String,
        subtitle: String?,
        message: String,
        spacing: CGFloat = CrateLoomTheme.sectionSpacing,
        onClose: @escaping () -> Void
    ) {
        present(
            title: title,
            contentSize: NSSize(width: 460, height: 210),
            resizable: false
        ) {
            UtilityOperationErrorView(
                title: title,
                subtitle: subtitle,
                errorMessage: message,
                spacing: spacing,
                onClose: onClose
            )
        }
    }

    func close() {
        stopObservingHUDPreferences()
        window?.close()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        let closedWindow = notification.object as? NSWindow
        MainActor.assumeIsolated {
            guard closedWindow === self.window else { return }
            self.stopObservingHUDPreferences()
            self.window?.contentViewController = nil
            self.onWillClose?()
        }
    }

    private func detachExistingWindowForTransition() {
        guard let existing = window else { return }
        existing.delegate = nil
        existing.close()
        existing.contentViewController = nil
        window = nil
    }

    @discardableResult
    private func applyHUDWindowLevel(to targetWindow: NSWindow) -> Bool {
        let keepOnTop = AppPreferencesStore.shared.progressHUDKeepOnTop
        let desiredLevel: NSWindow.Level = keepOnTop ? .floating : .normal
        if targetWindow.level != desiredLevel {
            targetWindow.level = desiredLevel
        }
        return keepOnTop
    }

    private func startObservingHUDPreferences() {
        guard defaultsObserverBox.value == nil else { return }
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPresentingHUD, let targetWindow = self.window else { return }
                self.applyHUDWindowLevel(to: targetWindow)
            }
        }
        defaultsObserverBox.value = observer
    }

    private func stopObservingHUDPreferences() {
        if let observer = defaultsObserverBox.value {
            NotificationCenter.default.removeObserver(observer)
            defaultsObserverBox.value = nil
        }
    }

    /// Resolves bundled `7zz` and optional `zstd` helpers consistently for standalone utility operations.
    static func makeEngine() throws -> ArchiveEngine {
        let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
        let zstdURL = try? ArchiveEngine.resolveZstdURL()
        return ArchiveEngine(sevenZipURL: sevenZipURL, zstdURL: zstdURL)
    }

    /// Deduplicates URLs by standardized path and filters to supported non-directory Archives.
    static func uniqueSupportedArchives(from urls: [URL]) -> [URL] {
        var seenPaths = Set<String>()
        return urls.filter { url in
            guard !url.hasDirectoryPath, ArchiveFormat.detect(from: url) != nil else { return false }
            return seenPaths.insert(url.standardizedFileURL.path).inserted
        }
    }

    /// Opens a modal directory-picker `NSOpenPanel`.
    static func chooseDirectory(prompt: String, initialDirectory: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Token-guarded one-shot continuation gate ensuring prompts never leak or resolve twice
/// across task cancellation, sheet dismissal, or superseded prompt requests.
@MainActor
private final class OneShotPromptGate<Result: Sendable> {
    private var pendingContinuation: CheckedContinuation<Result, Never>?
    private var activeToken: UUID?

    func resolve(
        _ value: Result,
        expectedToken: UUID? = nil,
        clearState: () -> Void
    ) {
        if let expectedToken, activeToken != expectedToken {
            return
        }
        activeToken = nil
        clearState()
        guard let continuation = pendingContinuation else { return }
        pendingContinuation = nil
        continuation.resume(returning: value)
    }

    func awaitPrompt(
        cancelledResult: Result,
        supersededResult: Result,
        clearState: @escaping @MainActor () -> Void,
        present: @escaping @MainActor (_ token: UUID) -> Void
    ) async -> Result {
        guard !Task.isCancelled else { return cancelledResult }
        if pendingContinuation != nil {
            resolve(supersededResult, clearState: clearState)
        }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: cancelledResult)
                    return
                }
                activeToken = token
                pendingContinuation = continuation
                present(token)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resolve(cancelledResult, expectedToken: token, clearState: clearState)
            }
        }
    }
}

/// Coordinates async password prompts across the Unified File Browser and standalone
/// utility operations with structured task cancellation safety and one-shot resolution.
@MainActor
@Observable
final class BatchPasswordPromptCoordinator: BatchPasswordPrompter {
    var promptState: PasswordPromptState?
    private let gate = OneShotPromptGate<String?>()

    func resolve(_ password: String?, expectedToken: UUID? = nil) {
        gate.resolve(password, expectedToken: expectedToken) {
            self.promptState = nil
        }
    }

    func promptPassword(for archiveURL: URL, errorMessage: String?) async -> String? {
        await prompt(for: archiveURL, errorMessage: errorMessage)
    }

    func prompt(for archiveURL: URL, errorMessage: String?) async -> String? {
        await gate.awaitPrompt(
            cancelledResult: nil,
            supersededResult: nil,
            clearState: { [weak self] in
                self?.promptState = nil
            },
            present: { [weak self] token in
                self?.promptState = PasswordPromptState(
                    id: token,
                    archiveURL: archiveURL,
                    errorMessage: errorMessage
                )
            }
        )
    }
}

/// Coordinates async file-conflict prompts across the Unified File Browser and batch
/// extraction with cancellation safety and one-shot continuation resolution.
@MainActor
@Observable
final class BatchConflictPromptCoordinator {
    var conflictPrompt: ConflictPromptState?
    private let gate = OneShotPromptGate<ConflictDecision>()

    func resolve(_ decision: ConflictDecision, expectedToken: UUID? = nil) {
        gate.resolve(decision, expectedToken: expectedToken) {
            self.conflictPrompt = nil
        }
    }

    func prompt(for conflict: FileConflict) async -> ConflictDecision {
        await gate.awaitPrompt(
            cancelledResult: ConflictDecision(action: .skip, applyToAll: true),
            supersededResult: ConflictDecision(action: .skip, applyToAll: false),
            clearState: { [weak self] in
                self?.conflictPrompt = nil
            },
            present: { [weak self] token in
                self?.conflictPrompt = ConflictPromptState(id: token, conflict: conflict) { [weak self] decision in
                    self?.resolve(decision, expectedToken: token)
                }
            }
        )
    }
}

/// Bridges `BatchOperationRunner` lifecycle notifications to `AppIdleQuitCoordinator`.
struct AppIdleQuitActivityObserver: BatchActivityObserver {
    @MainActor
    func beginActivity() {
        AppIdleQuitCoordinator.shared.beginBackgroundActivity()
    }

    @MainActor
    func endActivity() {
        AppIdleQuitCoordinator.shared.endBackgroundActivity()
    }
}

/// Shared Progress HUD view adapter backed by `BatchOperationRunner` in `CrateLoomCore`.
struct StandaloneBatchProgressHUDView<Item: Sendable, Output: Sendable>: View {
    let icon: String
    let items: [Item]
    let itemLabel: @Sendable (Item) -> String
    let title: (BatchOperationSnapshot) -> String
    let onCancel: () -> Void
    let onError: (String?, String) -> Void
    let onComplete: ([Output]) -> Void
    let executeItem: @MainActor (Item, BatchItemContext, BatchPasswordPromptCoordinator, BatchConflictPromptCoordinator) async throws -> Output?

    @State private var runner = BatchOperationRunner()
    @State private var snapshot = BatchOperationSnapshot()
    @State private var passwordCoordinator = BatchPasswordPromptCoordinator()
    @State private var conflictCoordinator = BatchConflictPromptCoordinator()

    private var hudSubtitle: String {
        if let currentEntry = snapshot.progress.currentEntry, !currentEntry.isEmpty {
            return currentEntry
        }
        if !snapshot.currentItemLabel.isEmpty {
            return snapshot.currentItemLabel
        }
        return items.first.map(itemLabel) ?? ""
    }

    var body: some View {
        ProgressHUDView(
            icon: icon,
            title: title(snapshot),
            subtitle: hudSubtitle,
            percentage: snapshot.progress.percentage,
            startDate: snapshot.startDate,
            estimator: snapshot.throughputEstimator,
            pauseController: runner.pauseController,
            isPaused: snapshot.isPaused,
            onTogglePause: {
                runner.togglePause()
            },
            onCancel: onCancel
        )
        .batchPasswordSheet(passwordCoordinator)
        .batchConflictSheet(conflictCoordinator)
        .task {
            runner.onSnapshotChange = { updated in
                snapshot = updated
            }
            let outcome = await runner.run(
                items: items,
                itemLabel: itemLabel,
                activityObserver: AppIdleQuitActivityObserver()
            ) { item, context in
                try await executeItem(item, context, passwordCoordinator, conflictCoordinator)
            }
            switch outcome {
            case .completed(let outputs):
                onComplete(outputs)
            case .cancelled:
                break
            case .failed(let label, let error):
                onError(label ?? items.first.map(itemLabel), error.localizedDescription)
            }
        }
        .onDisappear {
            runner.resumeForCancellation()
        }
    }
}

extension View {
    func batchPasswordSheet(_ coordinator: BatchPasswordPromptCoordinator) -> some View {
        sheet(item: Binding(
            get: { coordinator.promptState },
            set: { newValue in
                if newValue == nil {
                    if let currentToken = coordinator.promptState?.id {
                        coordinator.resolve(nil, expectedToken: currentToken)
                    }
                } else {
                    coordinator.promptState = newValue
                }
            }
        )) { promptState in
            PasswordPromptSheet(
                state: promptState,
                isSubmitting: false,
                onCancel: {
                    coordinator.resolve(nil, expectedToken: promptState.id)
                },
                onSubmit: { password in
                    coordinator.resolve(password, expectedToken: promptState.id)
                }
            )
            .onDisappear {
                coordinator.resolve(nil, expectedToken: promptState.id)
            }
        }
    }

    func batchConflictSheet(_ coordinator: BatchConflictPromptCoordinator) -> some View {
        sheet(item: Binding(
            get: { coordinator.conflictPrompt },
            set: { newValue in
                if newValue == nil {
                    if let currentToken = coordinator.conflictPrompt?.id {
                        coordinator.resolve(ConflictDecision(action: .skip, applyToAll: false), expectedToken: currentToken)
                    }
                } else {
                    coordinator.conflictPrompt = newValue
                }
            }
        )) { conflictState in
            ConflictResolutionSheet(state: conflictState)
                .onDisappear {
                    coordinator.resolve(
                        ConflictDecision(action: .skip, applyToAll: false),
                        expectedToken: conflictState.id
                    )
                }
        }
    }
}

/// Shared error state view for standalone utility operation windows.
struct UtilityOperationErrorView: View {
    let title: String
    let subtitle: String?
    let errorMessage: String
    var spacing: CGFloat = CrateLoomTheme.sectionSpacing
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ModernWindowHeader(
                icon: "exclamationmark.triangle.fill",
                iconTint: .red,
                title: title,
                subtitle: subtitle
            )
            ScrollView {
                ModernAlertBanner(message: errorMessage)
            }
            .frame(minHeight: 44, maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Close", action: onClose)
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CrateLoomTheme.canvasBackground)
    }
}
