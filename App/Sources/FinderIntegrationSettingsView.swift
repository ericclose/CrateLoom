import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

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

// MARK: - Settings Sections

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case extractionAndCompression
    case finderIntegration
    case previewCache
    case about

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general:
            return "General"
        case .extractionAndCompression:
            return "Extraction & Compression"
        case .finderIntegration:
            return "Finder Integration"
        case .previewCache:
            return "Preview Cache"
        case .about:
            return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .extractionAndCompression:
            return "archivebox"
        case .finderIntegration:
            return "sparkles.rectangle.stack"
        case .previewCache:
            return "internaldrive"
        case .about:
            return "info.circle"
        }
    }

    var accessibilityID: String {
        switch self {
        case .general:
            return AccessibilityID.settingsSectionGeneral
        case .extractionAndCompression:
            return AccessibilityID.settingsSectionExtraction
        case .finderIntegration:
            return AccessibilityID.settingsSectionFinder
        case .previewCache:
            return AccessibilityID.settingsSectionPreviewCache
        case .about:
            return AccessibilityID.settingsSectionAbout
        }
    }
}

// MARK: - Sidebar Settings Window

struct FinderIntegrationSettingsView: View {
    @State private var selectedSection: SettingsSection = .general
    @State private var status = FinderExtensionStatus.shared
    @State private var appearanceManager = AppAppearanceManager.shared
    @State private var previewCacheBytes: UInt64 = 0
    @State private var activeGuideFocus: ExtensionGuideFocus?

    @AppStorage(AppPreferences.autoWritebackEnabled) private var autoWritebackEnabled = false
    @AppStorage(AppPreferences.quitWhenIdleEnabled) private var quitWhenIdleEnabled = true
    @AppStorage(AppPreferences.moveSourceToTrashAfterExtraction) private var moveSourceToTrashAfterExtraction = false
    @AppStorage(AppPreferences.revealOutputInFinder) private var revealOutputInFinder = true
    @AppStorage(AppPreferences.progressHUDKeepOnTop) private var progressHUDKeepOnTop = true
    @AppStorage(AppPreferences.finderContextMenusOnExternalStorage) private var finderContextMenusOnExternalStorage = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            CrateLoomTheme.dividerHairline
                .frame(width: 1)
            detailPane
        }
        .frame(width: 740, height: 520)
        .accessibilityIdentifier(AccessibilityID.settingsTabView)
        .onAppear {
            status.refresh()
            refreshPreviewCacheSize()
        }
        .onChange(of: selectedSection) { _, newSection in
            switch newSection {
            case .finderIntegration:
                status.refresh()
            case .previewCache:
                refreshPreviewCacheSize()
            default:
                break
            }
        }
        .onChange(of: quitWhenIdleEnabled) { _, _ in
            AppIdleQuitCoordinator.shared.evaluate()
        }
        .sheet(item: $activeGuideFocus) { focus in
            ExtensionSetupGuideView(
                focus: focus,
                presentation: .sheet,
                onOpenSystemSettings: {
                    status.openSystemSettings()
                },
                onDismiss: {
                    activeGuideFocus = nil
                }
            )
        }
    }

    // MARK: - Left Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)

                Text("CrateLoom")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(SettingsSection.allCases) { section in
                    SettingsSidebarButton(
                        title: section.title,
                        systemImage: section.systemImage,
                        isSelected: selectedSection == section
                    ) {
                        selectedSection = section
                    }
                    .accessibilityIdentifier(section.accessibilityID)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .frame(width: 232, alignment: .topLeading)
        .frame(maxHeight: .infinity)
        .background(CrateLoomTheme.tintedSidebarSurface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.settingsSidebar)
    }

    // MARK: - Detail Canvas

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if selectedSection != .about {
                    Text(selectedSection.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                        .padding(.bottom, 2)
                }

                switch selectedSection {
                case .general:
                    generalSection
                case .extractionAndCompression:
                    extractionAndCompressionSection
                case .finderIntegration:
                    finderIntegrationSection
                case .previewCache:
                    previewCacheSection
                case .about:
                    aboutSection
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CrateLoomTheme.canvasBackground)
    }

    // MARK: - General Section

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroupSection(title: "Appearance") {
                HStack(spacing: 12) {
                    ForEach(AppAppearanceMode.allCases, id: \.self) { mode in
                        AppearanceModeThumbnailCard(
                            mode: mode,
                            isSelected: appearanceManager.mode == mode
                        ) {
                            appearanceManager.setMode(mode)
                        }
                        .accessibilityIdentifier(appearanceAccessibilityID(for: mode))
                    }
                }
                .padding(14)
            }

            SettingsGroupSection(title: "Language") {
                AppLanguageSettingView(pickerAccessibilityID: AccessibilityID.settingsLanguagePicker)
                    .padding(14)
            }

            SettingsGroupSection(title: "Progress HUD") {
                SettingsToggleRow(
                    title: "Keep Progress HUD on top",
                    subtitle: "Float the translucent Progress HUD above other windows during extraction, compression, Archive Integrity Tests, and Archive Conversion.",
                    isOn: $progressHUDKeepOnTop
                )
            }

            SettingsGroupSection(title: "In-Archive Editing") {
                SettingsToggleRow(
                    title: "Automatically write back external edits on save",
                    subtitle: "When disabled, CrateLoom displays an in-window banner to confirm updating the Archive after an external app saves changes in an Edit Workspace.",
                    isOn: $autoWritebackEnabled
                )
            }

            SettingsGroupSection(title: "Lifecycle") {
                SettingsToggleRow(
                    title: "Quit Automatically When Idle",
                    subtitle: "Automatically quit CrateLoom after a 3-second grace period once all windows are closed and no background tasks are running.",
                    isOn: $quitWhenIdleEnabled
                )
            }

            SettingsGroupSection(title: "Onboarding") {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Welcome & Setup Guide")
                            .font(.body.weight(.medium))
                        Text("Replay the first-launch wizard to review extension setup, appearance, and language preferences.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 10)

                    Button("Show Welcome Guide…") {
                        OnboardingWindowController.shared.present(isReplay: true)
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                    .accessibilityIdentifier(AccessibilityID.settingsShowWelcomeGuideButton)
                }
                .padding(14)
            }
        }
    }

    // MARK: - Extraction & Compression Section

    private var extractionAndCompressionSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroupSection(title: "After Extraction") {
                SettingsToggleRow(
                    title: "Move source Archive to Trash after extraction",
                    subtitle: "Moves the original Archive file to Trash once full extraction succeeds without errors.",
                    isOn: $moveSourceToTrashAfterExtraction
                )
            }

            SettingsGroupSection(title: "After Operation") {
                SettingsToggleRow(
                    title: "Reveal output in Finder",
                    subtitle: "Automatically reveals newly extracted files or created Archives in Finder when an operation completes.",
                    isOn: $revealOutputInFinder
                )
            }
        }
    }

    // MARK: - Finder Integration Section

    private var finderIntegrationSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroupSection(title: "System Extensions") {
                VStack(alignment: .leading, spacing: 0) {
                    extensionStatusRow(
                        title: "File Provider (Finder Sync)",
                        subtitle: "Adds top-level CrateLoom compression, extraction, and Checksum actions to Finder's right-click menu.",
                        status: status.fileProviderStatus,
                        helpAccessibilityID: AccessibilityID.settingsFileProviderHelpButton
                    ) {
                        activeGuideFocus = .fileProvider
                    }

                    CrateLoomTheme.dividerHairline
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)

                    extensionStatusRow(
                        title: "Quick Look Preview",
                        subtitle: "Press Spacebar on any Archive in Finder to inspect its Entries without extracting.",
                        status: status.quickLookStatus,
                        helpAccessibilityID: AccessibilityID.settingsQuickLookHelpButton
                    ) {
                        activeGuideFocus = .quickLook
                    }

                    CrateLoomTheme.dividerHairline
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Button("Open System Settings…") {
                                status.openSystemSettings()
                            }
                            .buttonStyle(CapsulePrimaryButtonStyle())

                            Button("Refresh Status") {
                                status.refresh()
                            }
                            .buttonStyle(CapsuleSecondaryButtonStyle())
                        }

                        Text("In System Settings, open Extensions → By App → CrateLoom ⓘ to toggle both File Provider and Quick Look. Even when File Provider is disabled, \"Compress with CrateLoom…\" remains available under Finder's Services / Quick Actions submenu.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                }
            }

            SettingsGroupSection(title: "External Storage") {
                SettingsToggleRow(
                    title: "Enable Context Menus on External Storage",
                    subtitle: "Show Finder right-click menus for files on external drives and removable storage.",
                    isOn: $finderContextMenusOnExternalStorage,
                    toggleAccessibilityID: AccessibilityID.settingsExternalStorageToggle
                )
            }
        }
    }

    private func extensionStatusRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        status: ExtensionActivationStatus,
        helpAccessibilityID: String,
        onShowGuide: @escaping () -> Void
    ) -> some View {
        let pillLabel: String
        let pillIcon: String
        let pillColor: Color
        switch status {
        case .enabled:
            pillLabel = String(localized: "Enabled")
            pillIcon = "checkmark.circle.fill"
            pillColor = .green
        case .disabled:
            pillLabel = String(localized: "Disabled")
            pillIcon = "exclamationmark.circle.fill"
            pillColor = .orange
        case .unknown:
            pillLabel = String(localized: "Checking…")
            pillIcon = "ellipsis.circle"
            pillColor = .secondary
        }

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            StatusPillBadge(
                pillLabel,
                systemImage: pillIcon,
                color: pillColor
            )

            Button(action: onShowGuide) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Show visual setup guide")
            .accessibilityLabel("Show visual setup guide")
            .accessibilityIdentifier(helpAccessibilityID)
        }
        .padding(14)
    }

    // MARK: - Preview Cache Section

    private var previewCacheSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroupSection(title: "Preview Cache") {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Temporary Cache")
                                .font(.body.weight(.medium))
                            Text("Files extracted on demand for Quick Look previews and Nested Archives.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        StatusPillBadge(
                            AppFormatters.formatBytes(previewCacheBytes),
                            color: previewCacheBytes > 0 ? CrateLoomTheme.brandPrimary : .secondary,
                            isMonospaced: true
                        )
                    }
                    .padding(14)

                    CrateLoomTheme.dividerHairline
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)

                    HStack(spacing: 12) {
                        Text("Temporary files are removed automatically when an Archive window closes or a preview is cancelled.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 12)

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
                        .buttonStyle(CapsuleSecondaryButtonStyle())
                        .disabled(previewCacheBytes == 0)
                        .accessibilityIdentifier(AccessibilityID.clearPreviewCacheButton)
                    }
                    .padding(14)
                }
            }
        }
    }

    // MARK: - About Section

    private var aboutSection: some View {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"

        return VStack(spacing: 20) {
            VStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 3)
                    .accessibilityHidden(true)

                Text("CrateLoom")
                    .font(.title2.weight(.bold))

                Text("Version \(shortVersion) (\(buildNumber))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)

            SettingsGroupSection(title: "Application") {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsInfoRow(label: "Architecture", value: "Unified File Browser & Quick Look Extension")
                    CrateLoomTheme.dividerHairline
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)
                    SettingsInfoRow(label: "Editable Formats", value: "ZIP, 7Z (AES-256 & Header Encryption)")
                    CrateLoomTheme.dividerHairline
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)
                    SettingsInfoRow(label: "Read-Only Formats", value: "TAR, GZ, BZ2, XZ, ZST, RAR, ISO, DMG, Split Archives")
                }
            }
        }
    }

    private func appearanceAccessibilityID(for mode: AppAppearanceMode) -> String {
        switch mode {
        case .light:
            return AccessibilityID.settingsAppearanceLight
        case .dark:
            return AccessibilityID.settingsAppearanceDark
        case .automatic:
            return AccessibilityID.settingsAppearanceAutomatic
        }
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

// MARK: - Settings Reusable Components

private struct SettingsSidebarButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? CrateLoomTheme.brandPrimary : .secondary)
                    .frame(width: 18)

                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isSelected
                            ? CrateLoomTheme.cardBackground
                            : (isHovered ? CrateLoomTheme.subtleSurface.opacity(0.6) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? CrateLoomTheme.cardBorder : Color.clear, lineWidth: 0.75)
            )
            .shadow(color: isSelected ? Color.black.opacity(0.04) : .clear, radius: 3, x: 0, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SettingsGroupSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                        .fill(CrateLoomTheme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                        .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
                )
        }
    }
}

private struct SettingsToggleRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @Binding var isOn: Bool
    var toggleAccessibilityID: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(CrateLoomTheme.brandPrimary)
                .accessibilityLabel(title)
                .accessibilityIdentifier(toggleAccessibilityID ?? "")
        }
        .padding(14)
    }
}

/// Shared App Language selector synchronized across Settings and the Onboarding Wizard via `@AppStorage`.
struct AppLanguageSettingView: View {
    var pickerAccessibilityID: String? = nil

    @AppStorage(AppPreferences.appLanguage)
    private var storedLanguageRawValue: String = AppLanguagePreference.system.rawValue

    @State private var launchLanguage: AppLanguagePreference = AppLanguageStore().language

    private var selectedLanguageBinding: Binding<AppLanguagePreference> {
        Binding(
            get: { AppLanguagePreference(rawValue: storedLanguageRawValue) ?? .system },
            set: { newValue in
                storedLanguageRawValue = newValue.rawValue
                AppLanguageStore().language = newValue
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("App Language")
                        .font(.body.weight(.medium))
                    Text("Follow macOS system language or choose a dedicated language for CrateLoom.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 10)

                Picker("App Language", selection: selectedLanguageBinding) {
                    Text("System Default").tag(AppLanguagePreference.system)
                    Text("English").tag(AppLanguagePreference.english)
                    Text("简体中文").tag(AppLanguagePreference.simplifiedChinese)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 150)
                .accessibilityIdentifier(pickerAccessibilityID ?? "")
            }

            if selectedLanguageBinding.wrappedValue != launchLanguage {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(CrateLoomTheme.brandPrimary)
                    Text("Relaunch CrateLoom to apply the new language everywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SettingsInfoRow: View {
    let label: LocalizedStringKey
    let value: LocalizedStringKey

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Visual Appearance Thumbnail Picker

struct AppearanceModeThumbnailCard: View {
    let mode: AppAppearanceMode
    let isSelected: Bool
    let action: () -> Void

    private var title: LocalizedStringKey {
        switch mode {
        case .light:
            return "Light"
        case .dark:
            return "Dark"
        case .automatic:
            return "Automatic"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                thumbnailPreview
                    .frame(height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
                    )

                HStack(spacing: 4) {
                    Text(title)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CrateLoomTheme.brandPrimary)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? CrateLoomTheme.brandTint.opacity(0.45) : CrateLoomTheme.canvasBackground.opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected ? CrateLoomTheme.brandPrimary : CrateLoomTheme.cardBorder,
                        lineWidth: isSelected ? 2 : 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var thumbnailPreview: some View {
        switch mode {
        case .light:
            miniWindowCanvas(isDark: false)
        case .dark:
            miniWindowCanvas(isDark: true)
        case .automatic:
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    miniWindowCanvas(isDark: true)
                    miniWindowCanvas(isDark: false)
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: proxy.size.width * 0.5)
                        }
                }
            }
        }
    }

    private func miniWindowCanvas(isDark: Bool) -> some View {
        let windowBg = isDark ? Color(red: 0.12, green: 0.13, blue: 0.16) : Color.white
        let sidebarBg = isDark ? Color(red: 0.16, green: 0.17, blue: 0.21) : Color(red: 0.95, green: 0.96, blue: 0.98)
        let rowColor = isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
        let accent = isDark ? Color(red: 0.52, green: 0.58, blue: 1.0) : Color(red: 0.34, green: 0.38, blue: 0.92)

        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Circle().fill(Color(red: 1.0, green: 0.38, blue: 0.35)).frame(width: 5, height: 5)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.20)).frame(width: 5, height: 5)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.34)).frame(width: 5, height: 5)
                }
                RoundedRectangle(cornerRadius: 2).fill(accent.opacity(0.85)).frame(height: 6)
                RoundedRectangle(cornerRadius: 2).fill(rowColor).frame(height: 5)
                RoundedRectangle(cornerRadius: 2).fill(rowColor).frame(height: 5)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: 34)
            .background(sidebarBg)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(rowColor).frame(width: 36, height: 6)
                    Spacer(minLength: 0)
                    Circle().fill(accent).frame(width: 6, height: 6)
                }
                RoundedRectangle(cornerRadius: 2).fill(rowColor).frame(height: 5)
                RoundedRectangle(cornerRadius: 2).fill(rowColor).frame(height: 5)
                RoundedRectangle(cornerRadius: 2).fill(rowColor).frame(height: 5)
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    Capsule().fill(accent).frame(width: 24, height: 7)
                    Spacer(minLength: 0)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(windowBg)
        }
    }
}
