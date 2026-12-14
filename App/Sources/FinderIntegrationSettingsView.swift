import FinderSync
import SwiftUI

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
    @State private var isExtensionEnabled = FIFinderSyncController.isExtensionEnabled

    var body: some View {
        Form {
            Section("Finder Right-Click Integration") {
                LabeledContent("Finder Sync Extension") {
                    HStack(spacing: 8) {
                        Image(systemName: isExtensionEnabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(isExtensionEnabled ? .green : .orange)
                        Text(isExtensionEnabled ? "Enabled" : "Disabled")
                    }
                }

                HStack {
                    Button("Open System Settings…") {
                        FIFinderSyncController.showExtensionManagementInterface()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Refresh Status") {
                        isExtensionEnabled = FIFinderSyncController.isExtensionEnabled
                    }
                }

                Text("When enabled, right-clicking files or folders in Finder shows \"Compress with CrateLoom…\" at the top level. Even when disabled, \"Compress with CrateLoom…\" is available under Finder's Services / Quick Actions submenu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 220)
        .onAppear {
            isExtensionEnabled = FIFinderSyncController.isExtensionEnabled
        }
    }
}
