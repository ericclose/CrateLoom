import AppKit
import CrateLoomCore
import FinderSync
import Foundation
import Observation

/// Thin AppKit/SwiftUI adapter over `SystemExtensionsMonitor` tracking activation state for
/// CrateLoom's bundled File Provider (Finder Sync) and Quick Look extensions.
@MainActor
@Observable
final class SystemExtensionsStatus {
    static let shared = SystemExtensionsStatus()

    private(set) var fileProviderStatus: ExtensionActivationStatus
    private(set) var quickLookStatus: ExtensionActivationStatus

    private let monitor: SystemExtensionsMonitor
    private var observer: NSObjectProtocol?

    var isEnabled: Bool {
        fileProviderStatus.isEnabled
    }

    var isQuickLookEnabled: Bool {
        quickLookStatus.isEnabled
    }

    var snapshot: SystemExtensionsSnapshot {
        SystemExtensionsSnapshot(
            fileProvider: fileProviderStatus,
            quickLook: quickLookStatus
        )
    }

    private init() {
        let monitor = SystemExtensionsMonitor(
            isFileProviderEnabled: { FIFinderSyncController.isExtensionEnabled },
            queryQuickLookOutput: { bundleIdentifier in
                await Task.detached(priority: .utility) {
                    Self.queryPlugInKitOutput(bundleIdentifier: bundleIdentifier)
                }.value
            }
        )
        self.monitor = monitor
        self.fileProviderStatus = monitor.snapshot.fileProvider
        self.quickLookStatus = monitor.snapshot.quickLook

        monitor.onSnapshotChange = { [weak self] updated in
            self?.fileProviderStatus = updated.fileProvider
            self?.quickLookStatus = updated.quickLook
        }

        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        refresh()
    }

    func refresh() {
        monitor.refresh()
    }

    @discardableResult
    func openSystemSettings() -> SystemSettingsOpenResult {
        SystemSettingsExtensionsRouter.open(
            using: { url in
                NSWorkspace.shared.open(url)
            },
            fallback: {
                FIFinderSyncController.showExtensionManagementInterface()
            }
        )
    }

    nonisolated private static func queryPlugInKitOutput(bundleIdentifier: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = [
            "-m",
            "-v",
            "-i",
            bundleIdentifier,
        ]

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
