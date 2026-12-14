import AppKit
import CrateLoomCore
import SwiftUI

enum IncomingIntent: Equatable {
    case openOrCompress([URL])
    case openArchive(URL)
    case extractHere([URL])
    case extractToFolder([URL])
    case extractTo([URL])
    case testArchives([URL])
}

private enum StandaloneWindowAction {
    case checksum([URL], ChecksumAlgorithm)
    case compressOptions(CompressionRequest)
    case quickCompress(CompressionRequest)
}

struct IncomingPayload: Equatable {
    let id = UUID()
    let intent: IncomingIntent
}

@MainActor
@Observable
final class IncomingFileDelivery {
    static let shared = IncomingFileDelivery()
    private(set) var pendingPayload: IncomingPayload?
    var suppressNextEmptyMainWindow = false

    func deliver(_ intent: IncomingIntent) {
        pendingPayload = IncomingPayload(intent: intent)
        ensureVisibleWindow()
    }

    func consume() -> IncomingPayload? {
        guard let payload = pendingPayload else { return nil }
        pendingPayload = nil
        return payload
    }

    private func ensureVisibleWindow() {
        let app = NSApplication.shared
        app.activate(ignoringOtherApps: true)
        if !app.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            app.sendAction(Selector(("newWindow:")), to: nil, from: nil)
        }
    }
}

final class CrateLoomAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        PreviewCache.purgeStaleCaches()
        EditWorkspace.purgeStaleWorkspaces()
        NSApplication.shared.servicesProvider = self
        NSUpdateDynamicServices()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            IncomingFileDelivery.shared.suppressNextEmptyMainWindow = false
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        var handoffIntent: IncomingIntent?
        var standaloneAction: StandaloneWindowAction?
        var directURLs: [URL] = []

        for url in urls {
            if let action = FinderHandoff.parseAction(from: url) {
                switch action {
                case .open(let archiveURL):
                    if handoffIntent == nil {
                        handoffIntent = .openArchive(archiveURL)
                    }
                case .compress(let sources):
                    if standaloneAction == nil, let request = try? CompressionRequest.makeDefault(for: sources) {
                        standaloneAction = .compressOptions(request)
                    }
                case .quickCompress:
                    if standaloneAction == nil,
                       let request = try? FinderHandoff.makeQuickCompressionRequest(from: url)
                    {
                        standaloneAction = .quickCompress(request)
                    }
                case .extractHere(let archives):
                    if handoffIntent == nil {
                        handoffIntent = .extractHere(archives)
                    }
                case .extractToFolder(let archives):
                    if handoffIntent == nil {
                        handoffIntent = .extractToFolder(archives)
                    }
                case .extractTo(let archives):
                    if handoffIntent == nil {
                        handoffIntent = .extractTo(archives)
                    }
                case .testArchives(let archives):
                    if handoffIntent == nil {
                        handoffIntent = .testArchives(archives)
                    }
                case .checksum(let targetURLs, let algorithm):
                    if standaloneAction == nil {
                        standaloneAction = .checksum(targetURLs, algorithm)
                    }
                }
            } else {
                directURLs.append(url)
            }
        }

        let resolvedIntent = handoffIntent
        let resolvedStandalone = standaloneAction
        Task { @MainActor in
            if let resolvedStandalone {
                Self.suppressEmptyMainWindowForStandaloneAction()
                switch resolvedStandalone {
                case .checksum(let targetURLs, let algorithm):
                    ChecksumWindowController.shared.present(urls: targetURLs, algorithm: algorithm)
                case .compressOptions(let request):
                    CompressionWindowController.shared.presentOptions(request: request)
                case .quickCompress(let request):
                    CompressionWindowController.shared.presentQuickCompression(request: request)
                }
                Self.hideEmptyMainWindowsIfNeeded()
            } else if let resolvedIntent {
                IncomingFileDelivery.shared.suppressNextEmptyMainWindow = false
                IncomingFileDelivery.shared.deliver(resolvedIntent)
            } else if !directURLs.isEmpty {
                IncomingFileDelivery.shared.suppressNextEmptyMainWindow = false
                IncomingFileDelivery.shared.deliver(.openOrCompress(directURLs))
            }
        }
    }

    @MainActor
    static func suppressEmptyMainWindowForStandaloneAction() {
        IncomingFileDelivery.shared.suppressNextEmptyMainWindow = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            IncomingFileDelivery.shared.suppressNextEmptyMainWindow = false
        }
    }

    @MainActor
    static func hideEmptyMainWindowsIfNeeded() {
        let standaloneWindows: [NSWindow?] = [
            ChecksumWindowController.shared.window,
            CompressionWindowController.shared.window
        ]
        for window in NSApplication.shared.windows where window.isVisible {
            if standaloneWindows.contains(where: { $0 === window }) {
                continue
            }
            if window.title == "CrateLoom" {
                window.close()
            }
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

        guard let request = try? CompressionRequest.makeDefault(for: urls) else {
            error.pointee = "No files or folders were selected." as NSString
            return
        }

        Task { @MainActor in
            Self.suppressEmptyMainWindowForStandaloneAction()
            CompressionWindowController.shared.presentOptions(request: request)
            Self.hideEmptyMainWindowsIfNeeded()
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
            incomingPayloadID: incomingDelivery.pendingPayload?.id,
            consumeIncomingPayload: { incomingDelivery.consume() }
        )
        .focusedSceneValue(\.openArchiveAction) {
            viewModel.presentOpenPanel()
        }
        .onAppear {
            if incomingDelivery.suppressNextEmptyMainWindow,
               viewModel.contents == nil,
               incomingDelivery.pendingPayload == nil {
                incomingDelivery.suppressNextEmptyMainWindow = false
                DispatchQueue.main.async {
                    CrateLoomAppDelegate.hideEmptyMainWindowsIfNeeded()
                }
            }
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
            CommandGroup(after: .newItem) {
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
