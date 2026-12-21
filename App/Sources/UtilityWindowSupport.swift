import AppKit
import CrateLoomCore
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
            self.onWillClose?()
            self.window?.contentViewController = nil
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
        let keepOnTop = ProgressHUDPreferenceStore().keepOnTop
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

/// Coordinates async password prompts for batch standalone utility operations
/// with structured task cancellation safety.
@MainActor
@Observable
final class BatchPasswordPromptCoordinator {
    var promptState: PasswordPromptState?

    func resolve(_ password: String?) {
        guard case .batchPassword(let onResult) = promptState?.mode else { return }
        promptState = nil
        onResult(password)
    }

    func prompt(for archiveURL: URL, errorMessage: String?) async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                promptState = PasswordPromptState(
                    archiveURL: archiveURL,
                    mode: .batchPassword { password in
                        continuation.resume(returning: password)
                    },
                    errorMessage: errorMessage
                )
            }
        } onCancel: {
            Task { @MainActor in
                self.resolve(nil)
            }
        }
    }
}

extension View {
    func batchPasswordSheet(_ coordinator: BatchPasswordPromptCoordinator) -> some View {
        sheet(item: Binding(
            get: { coordinator.promptState },
            set: { coordinator.promptState = $0 }
        )) { promptState in
            PasswordPromptSheet(
                state: promptState,
                isSubmitting: false,
                onCancel: {
                    coordinator.resolve(nil)
                },
                onSubmit: { password in
                    coordinator.resolve(password)
                }
            )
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
