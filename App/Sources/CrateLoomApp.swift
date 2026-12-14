import AppKit
import CrateLoomCore
import SwiftUI

enum IncomingIntent: Equatable {
    case openOrCompress([URL])
    case openArchive(URL)
    case compress(CompressionRequest)
    case quickCompress(CompressionRequest)
    case extractHere([URL])
    case extractToFolder([URL])
    case extractTo([URL])
    case testArchives([URL])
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

    func application(_ application: NSApplication, open urls: [URL]) {
        var handoffIntent: IncomingIntent?
        var checksumRequest: ([URL], ChecksumAlgorithm)?
        var directURLs: [URL] = []

        for url in urls {
            if let action = FinderHandoff.parseAction(from: url) {
                switch action {
                case .open(let archiveURL):
                    if handoffIntent == nil {
                        handoffIntent = .openArchive(archiveURL)
                    }
                case .compress(let sources):
                    if handoffIntent == nil, let request = try? CompressionRequest.makeDefault(for: sources) {
                        handoffIntent = .compress(request)
                    }
                case .quickCompress:
                    if handoffIntent == nil,
                       let request = try? FinderHandoff.makeQuickCompressionRequest(from: url)
                    {
                        handoffIntent = .quickCompress(request)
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
                    if checksumRequest == nil {
                        checksumRequest = (targetURLs, algorithm)
                    }
                }
            } else {
                directURLs.append(url)
            }
        }

        let resolvedIntent = handoffIntent
        let resolvedChecksum = checksumRequest
        Task { @MainActor in
            if let (targetURLs, algorithm) = resolvedChecksum {
                IncomingFileDelivery.shared.suppressNextEmptyMainWindow = true
                ChecksumWindowController.shared.present(urls: targetURLs, algorithm: algorithm)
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
    private static func hideEmptyMainWindowsIfNeeded() {
        let checksumWindow = ChecksumWindowController.shared.window
        for window in NSApplication.shared.windows where window !== checksumWindow && window.isVisible {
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
            IncomingFileDelivery.shared.deliver(.compress(request))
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
                    let checksumWindow = ChecksumWindowController.shared.window
                    for window in NSApplication.shared.windows where window !== checksumWindow && window.isVisible {
                        if window.title == "CrateLoom" {
                            window.close()
                        }
                    }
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
