import AppKit
import CrateLoomCore
import Observation
import SwiftUI

/// Reusable window host for CrateLoom's standalone utility windows
/// (Extraction, Integrity Test, Archive Conversion, Compression, and Checksum).
/// Centralizes window creation/reuse, transparent titlebar chrome, sizing, and teardown.
@MainActor
final class StandaloneUtilityWindowHost: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private var runID = UUID()
    var onWillClose: (() -> Void)?

    var isVisible: Bool {
        window?.isVisible == true
    }

    init(onWillClose: (() -> Void)? = nil) {
        self.onWillClose = onWillClose
        super.init()
    }

    func present<Content: View>(
        title: String,
        contentSize: NSSize,
        minSize: NSSize? = nil,
        resizable: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        let id = UUID()
        runID = id

        let hostingController = NSHostingController(rootView: content().id(id))
        hostingController.sizingOptions = []

        let styleMask: NSWindow.StyleMask = resizable
            ? [.titled, .closable, .miniaturizable, .resizable]
            : [.titled, .closable, .miniaturizable]

        let targetWindow: NSWindow
        if let existing = window {
            existing.styleMask = styleMask
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.styleMask = styleMask
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            window = newWindow
            targetWindow = newWindow
        }

        targetWindow.title = title
        targetWindow.titlebarAppearsTransparent = true
        targetWindow.backgroundColor = CrateLoomTheme.canvasNSColor
        targetWindow.contentMinSize = minSize ?? contentSize
        targetWindow.setContentSize(contentSize)
        targetWindow.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            self.onWillClose?()
            self.window?.contentViewController = nil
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

/// Shared Pause/Resume + Cancel footer for pausable standalone utility operations.
struct UtilityOperationProgressFooter: View {
    let pauseController: OperationPauseController
    @Binding var isPaused: Bool
    var controlSize: ControlSize = .regular
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            Button(isPaused ? String(localized: "Resume") : String(localized: "Pause")) {
                if isPaused {
                    pauseController.resume()
                    isPaused = false
                } else {
                    pauseController.pause()
                    isPaused = true
                }
            }
            .controlSize(controlSize)

            Button("Cancel", role: .cancel) {
                pauseController.resumeAllForCancellation()
                isPaused = false
                onCancel()
            }
            .controlSize(controlSize)
        }
    }
}
