import CrateLoomCore
import CrateLoomUI
import SwiftUI

// MARK: - Extension Status Display

struct ExtensionStatusDescriptor {
    let label: String
    let systemImage: String
    let color: Color
}

extension ExtensionActivationStatus {
    var badgeDescriptor: ExtensionStatusDescriptor {
        switch self {
        case .checking:
            return ExtensionStatusDescriptor(
                label: String(localized: "Checking…"),
                systemImage: "ellipsis.circle",
                color: .secondary
            )
        case .enabled:
            return ExtensionStatusDescriptor(
                label: String(localized: "Enabled"),
                systemImage: "checkmark.circle.fill",
                color: .green
            )
        case .disabled:
            return ExtensionStatusDescriptor(
                label: String(localized: "Disabled"),
                systemImage: "exclamationmark.circle.fill",
                color: .orange
            )
        case .unknown:
            return ExtensionStatusDescriptor(
                label: String(localized: "Unknown"),
                systemImage: "questionmark.circle",
                color: .secondary
            )
        }
    }
}

// MARK: - Finder Onboarding Banner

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

// MARK: - App Language Setting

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
