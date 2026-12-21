import AppKit
import CrateLoomCore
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
                .foregroundStyle(CrateLoomTheme.brandPrimary)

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
            .tint(CrateLoomTheme.brandButtonStart)
            .controlSize(.small)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .help("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(CrateLoomTheme.brandTint)
    }
}

struct FinderIntegrationSettingsView: View {
    @State private var status = FinderExtensionStatus.shared
    @State private var previewCacheBytes: UInt64 = 0
    @AppStorage(AppPreferences.autoWritebackEnabled) private var autoWritebackEnabled = false
    @AppStorage(AppPreferences.quitWhenIdleEnabled) private var quitWhenIdleEnabled = true
    @AppStorage(AppPreferences.moveSourceToTrashAfterExtraction) private var moveSourceToTrashAfterExtraction = false
    @AppStorage(AppPreferences.revealOutputInFinder) private var revealOutputInFinder = true
    @AppStorage(AppPreferences.progressHUDKeepOnTop) private var progressHUDKeepOnTop = true

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            extractionAndCompressionTab
                .tabItem {
                    Label("Extraction & Compression", systemImage: "archivebox")
                }

            finderIntegrationTab
                .tabItem {
                    Label("Finder Integration", systemImage: "sparkles.rectangle.stack")
                }

            previewCacheTab
                .tabItem {
                    Label("Preview Cache", systemImage: "internaldrive")
                }
        }
        .frame(width: 540, height: 340)
        .accessibilityIdentifier(AccessibilityID.settingsTabView)
        .onAppear {
            status.refresh()
            refreshPreviewCacheSize()
        }
        .onChange(of: quitWhenIdleEnabled) { _, _ in
            AppIdleQuitCoordinator.shared.evaluate()
        }
    }

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                ModernCard(title: "In-Archive Editing", systemImage: "pencil.circle") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Automatically write back external edits on save", isOn: $autoWritebackEnabled)
                            .toggleStyle(.switch)
                            .tint(CrateLoomTheme.brandPrimary)
                        Text("When disabled, CrateLoom displays an in-window banner to confirm updating the Archive after an external app saves changes in an Edit Workspace.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                ModernCard(title: "Progress HUD", systemImage: "rectangle.inset.filled") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Keep Progress HUD on top", isOn: $progressHUDKeepOnTop)
                            .toggleStyle(.switch)
                            .tint(CrateLoomTheme.brandPrimary)
                        Text("Float the translucent Progress HUD above other windows during extraction, compression, Archive Integrity Tests, and Archive Conversion.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                ModernCard(title: "Lifecycle", systemImage: "bolt.circle") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Quit Automatically When Idle", isOn: $quitWhenIdleEnabled)
                            .toggleStyle(.switch)
                            .tint(CrateLoomTheme.brandPrimary)
                        Text("Automatically quit CrateLoom after a 3-second grace period once all windows are closed and no background tasks are running.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(CrateLoomTheme.windowPadding)
        }
        .background(CrateLoomTheme.canvasBackground)
    }

    private var extractionAndCompressionTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                ModernCard(title: "After Extraction", systemImage: "trash.circle") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Move source Archive to Trash after extraction", isOn: $moveSourceToTrashAfterExtraction)
                            .toggleStyle(.switch)
                            .tint(CrateLoomTheme.brandPrimary)
                        Text("Moves the original Archive file to Trash once full extraction succeeds without errors.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                ModernCard(title: "After Operation", systemImage: "folder.badge.gearshape") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Reveal output in Finder", isOn: $revealOutputInFinder)
                            .toggleStyle(.switch)
                            .tint(CrateLoomTheme.brandPrimary)
                        Text("Automatically reveals newly extracted files or created Archives in Finder when an operation completes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(CrateLoomTheme.windowPadding)
        }
        .background(CrateLoomTheme.canvasBackground)
    }

    private var finderIntegrationTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                ModernCard(title: "Finder Right-Click Integration", systemImage: "sparkles.rectangle.stack") {
                    VStack(alignment: .leading, spacing: 10) {
                        CardFieldRow("Finder Sync Extension") {
                            StatusPillBadge(
                                status.isEnabled
                                    ? String(localized: "Enabled")
                                    : String(localized: "Disabled"),
                                systemImage: status.isEnabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                                color: status.isEnabled ? .green : .orange
                            )
                        }

                        HStack(spacing: 10) {
                            Button("Open System Settings…") {
                                status.openSystemSettings()
                            }
                            .buttonStyle(BrandPrimaryButtonStyle())

                            Button("Refresh Status") {
                                status.refresh()
                            }
                        }

                        Text("When enabled, right-clicking files or folders in Finder shows \"Compress with CrateLoom…\" at the top level. Even when disabled, \"Compress with CrateLoom…\" is available under Finder's Services / Quick Actions submenu.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(CrateLoomTheme.windowPadding)
        }
        .background(CrateLoomTheme.canvasBackground)
    }

    private var previewCacheTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                ModernCard(title: "Preview Cache", systemImage: "internaldrive") {
                    VStack(alignment: .leading, spacing: 8) {
                        CardFieldRow("Temporary Cache") {
                            HStack(spacing: 10) {
                                StatusPillBadge(
                                    AppFormatters.formatBytes(previewCacheBytes),
                                    color: previewCacheBytes > 0 ? CrateLoomTheme.brandPrimary : .secondary,
                                    isMonospaced: true
                                )
                                Spacer(minLength: 0)
                                Button("Clear Preview Cache") {
                                    let protected = BrowserWindowController.shared.protectedPreviewCacheDirectories()
                                    Task.detached(priority: .utility) {
                                        PreviewCache.purgeStaleCaches(excluding: protected, minimumAgeSeconds: 5)
                                        let bytes = PreviewCache.totalGlobalCachedBytes()
                                        await MainActor.run {
                                            previewCacheBytes = bytes
                                        }
                                    }
                                }
                                .controlSize(.small)
                                .disabled(previewCacheBytes == 0)
                            }
                        }
                        Text("Temporary files extracted for Quick Look previews are automatically cleaned up when an Archive window closes or a preview is cancelled.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(CrateLoomTheme.windowPadding)
        }
        .background(CrateLoomTheme.canvasBackground)
    }

    private func refreshPreviewCacheSize() {
        Task.detached(priority: .utility) {
            let bytes = PreviewCache.totalGlobalCachedBytes()
            await MainActor.run {
                previewCacheBytes = bytes
            }
        }
    }
}
