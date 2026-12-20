import AppKit
import FinderSync
import SwiftUI

@MainActor
@Observable
final class FinderExtensionStatus {
    static let shared = FinderExtensionStatus()
    private(set) var isEnabled: Bool = FIFinderSyncController.isExtensionEnabled
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func refresh() {
        isEnabled = FIFinderSyncController.isExtensionEnabled
    }

    func openSystemSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }
}

struct FinderOnboardingBanner: View {
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.title3)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                Text("Enable Finder Right-Click Menu")
                    .font(.subheadline.weight(.semibold))
                Text("Turn on CrateLoom's Finder extension in System Settings for top-level right-click compression. Services / Quick Actions works immediately.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Open System Settings") {
                onOpenSettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.6))
    }
}

struct FinderIntegrationSettingsView: View {
    @State private var status = FinderExtensionStatus.shared
    @AppStorage(AppPreferences.autoWritebackEnabled) private var autoWritebackEnabled = false
    @AppStorage(AppPreferences.quitWhenIdleEnabled) private var quitWhenIdleEnabled = true

    var body: some View {
        Form {
            Section("Finder Right-Click Integration") {
                LabeledContent("Finder Sync Extension") {
                    HStack(spacing: 8) {
                        Image(systemName: status.isEnabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(status.isEnabled ? .green : .orange)
                        Text(status.isEnabled ? String(localized: "Enabled") : String(localized: "Disabled"))
                    }
                }

                HStack {
                    Button("Open System Settings…") {
                        status.openSystemSettings()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Refresh Status") {
                        status.refresh()
                    }
                }

                Text("When enabled, right-clicking files or folders in Finder shows \"Compress with CrateLoom…\" at the top level. Even when disabled, \"Compress with CrateLoom…\" is available under Finder's Services / Quick Actions submenu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("In-Archive Editing") {
                Toggle("Automatically write back external edits on save", isOn: $autoWritebackEnabled)
                Text("When disabled, CrateLoom displays an in-window banner to confirm updating the Archive after an external app saves changes in an Edit Workspace.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Lifecycle") {
                Toggle("Quit Automatically When Idle", isOn: $quitWhenIdleEnabled)
                Text("Automatically quit CrateLoom after a 3-second grace period once all windows are closed and no background tasks are running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 400)
        .onAppear {
            status.refresh()
        }
        .onChange(of: quitWhenIdleEnabled) { _, _ in
            AppIdleQuitCoordinator.shared.evaluate()
        }
    }
}
