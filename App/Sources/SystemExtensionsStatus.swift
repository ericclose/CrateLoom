import AppKit
import CrateLoomCore
import FinderSync
import Foundation
import Observation

/// Tracks activation state for CrateLoom's bundled File Provider (Finder Sync) and Quick Look extensions,
/// and opens macOS System Settings -> Login Items & Extensions -> Extensions with graceful fallback.
@MainActor
@Observable
final class FinderExtensionStatus {
    static let shared = FinderExtensionStatus()

    private(set) var fileProviderStatus: ExtensionActivationStatus
    private(set) var quickLookStatus: ExtensionActivationStatus = .checking

    private var observer: NSObjectProtocol?
    private var quickLookRefreshTask: Task<Void, Never>?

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
        self.fileProviderStatus = FIFinderSyncController.isExtensionEnabled ? .enabled : .disabled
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
        fileProviderStatus = FIFinderSyncController.isExtensionEnabled ? .enabled : .disabled
        if quickLookStatus == .unknown {
            quickLookStatus = .checking
        }
        quickLookRefreshTask?.cancel()
        quickLookRefreshTask = Task { [weak self] in
            let resolved = await Task.detached(priority: .utility) {
                Self.queryQuickLookExtensionStatus()
            }.value
            guard let self, !Task.isCancelled else { return }
            self.quickLookStatus = resolved
        }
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

    nonisolated private static func queryQuickLookExtensionStatus() -> ExtensionActivationStatus {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = [
            "-m",
            "-v",
            "-i",
            PlugInKitStatusParser.quickLookExtensionIdentifier,
        ]

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .unknown
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            return .unknown
        }

        return PlugInKitStatusParser.parseStatus(
            from: output,
            bundleIdentifier: PlugInKitStatusParser.quickLookExtensionIdentifier,
            defaultElectionIsEnabled: true
        )
    }
}
