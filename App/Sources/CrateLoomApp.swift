import AppKit
import CrateLoomCore
import SwiftUI

struct IncomingPayload: Equatable {
    let id = UUID()
    let urls: [URL]
    let forceCompress: Bool
}

@MainActor
@Observable
final class IncomingFileDelivery {
    static let shared = IncomingFileDelivery()
    private(set) var pendingPayload: IncomingPayload?

    func deliver(_ urls: [URL], forceCompress: Bool = false) {
        guard !urls.isEmpty else { return }
        pendingPayload = IncomingPayload(urls: urls, forceCompress: forceCompress)
    }

    func clear() {
        pendingPayload = nil
    }
}

final class CrateLoomAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.servicesProvider = self
        NSUpdateDynamicServices()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        var handoffSources: [URL] = []
        var directURLs: [URL] = []

        for url in urls {
            if let parsed = FinderHandoff.parseCompressURL(url) {
                handoffSources.append(contentsOf: parsed)
            } else {
                directURLs.append(url)
            }
        }

        Task { @MainActor in
            if !handoffSources.isEmpty {
                IncomingFileDelivery.shared.deliver(handoffSources, forceCompress: true)
            } else if !directURLs.isEmpty {
                IncomingFileDelivery.shared.deliver(directURLs, forceCompress: false)
            }
            application.activate(ignoringOtherApps: true)
        }
    }

    @objc func compressSelectedFiles(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = pboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []

        guard !urls.isEmpty else {
            error.pointee = "No files or folders were selected." as NSString
            return
        }

        Task { @MainActor in
            IncomingFileDelivery.shared.deliver(urls, forceCompress: true)
            NSApplication.shared.activate(ignoringOtherApps: true)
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
            incomingPayload: incomingDelivery.pendingPayload,
            onConsumeIncomingPayload: { incomingDelivery.clear() }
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

        Settings {
            FinderIntegrationSettingsView()
        }
    }
}
