import AppKit
import SwiftUI

@MainActor
@Observable
final class IncomingFileDelivery {
    static let shared = IncomingFileDelivery()
    private(set) var pendingURLs: [URL] = []

    func deliver(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingURLs = urls
    }

    func clear() {
        pendingURLs = []
    }
}

final class CrateLoomAppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            IncomingFileDelivery.shared.deliver(urls)
            application.activate(ignoringOtherApps: true)
        }
    }
}

private struct OpenArchiveActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private extension FocusedValues {
    var openArchiveAction: (() -> Void)? {
        get { self[OpenArchiveActionKey.self] }
        set { self[OpenArchiveActionKey.self] = newValue }
    }
}

private struct ArchiveBrowserWindow: View {
    @State private var viewModel = ArchiveBrowserViewModel()
    @State private var incomingDelivery = IncomingFileDelivery.shared

    var body: some View {
        ArchiveBrowserView(
            viewModel: viewModel,
            incomingURLs: incomingDelivery.pendingURLs,
            onConsumeIncomingURLs: { incomingDelivery.clear() }
        )
        .focusedSceneValue(\.openArchiveAction) {
            viewModel.presentOpenPanel()
        }
        .onDisappear {
            viewModel.closeSession()
        }
    }
}

@main
struct CrateLoomApp: App {
    @NSApplicationDelegateAdaptor(CrateLoomAppDelegate.self) private var appDelegate
    @FocusedValue(\.openArchiveAction) private var openArchiveAction

    var body: some Scene {
        WindowGroup {
            ArchiveBrowserWindow()
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Archive…") {
                    openArchiveAction?()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(openArchiveAction == nil)
            }
        }
    }
}
