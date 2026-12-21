import CrateLoomUI
import SwiftUI

/// Which extension(s) the setup guide emphasizes in its copy and header.
enum ExtensionGuideFocus: String, CaseIterable, Identifiable {
    case both
    case fileProvider
    case quickLook

    var id: String { rawValue }

    var headerTitle: String {
        switch self {
        case .both:
            return String(localized: "Enable CrateLoom Extensions")
        case .fileProvider:
            return String(localized: "Enable File Provider (Finder Sync)")
        case .quickLook:
            return String(localized: "Enable Quick Look Preview")
        }
    }

    var headerSubtitle: String {
        switch self {
        case .both:
            return String(localized: "Enable both extensions once in macOS System Settings → Login Items & Extensions.")
        case .fileProvider:
            return String(localized: "Adds top-level right-click compression and extraction menus in Finder.")
        case .quickLook:
            return String(localized: "Press Spacebar on any Archive in Finder to inspect its Entries instantly.")
        }
    }

    var headerIcon: String {
        switch self {
        case .both:
            return "sparkles.rectangle.stack"
        case .fileProvider:
            return "folder.badge.gearshape"
        case .quickLook:
            return "eye"
        }
    }

    var toggleInstruction: LocalizedStringKey {
        switch self {
        case .both:
            return "Turn on both File Provider and Quick Look, then click Done."
        case .fileProvider:
            return "Turn on File Provider (Finder right-click menu), then click Done."
        case .quickLook:
            return "Turn on Quick Look (Spacebar Archive preview), then click Done."
        }
    }
}

/// Visual layout style for `ExtensionSetupGuideView`.
enum ExtensionGuidePresentation {
    /// Compact layout embedded directly inside the first-launch onboarding wizard.
    case embedded
    /// Standalone sheet or popover triggered from Settings `?` help buttons.
    case sheet
}

private enum ExtensionGuideIllustrationStep: Int, CaseIterable, Identifiable {
    case locateByApp = 1
    case enableToggles = 2

    var id: Int { rawValue }

    var assetName: String {
        switch self {
        case .locateByApp:
            return "ExtensionSetupGuideStep1"
        case .enableToggles:
            return "ExtensionSetupGuideStep2"
        }
    }

    var pillTitle: LocalizedStringKey {
        switch self {
        case .locateByApp:
            return "1. By App → CrateLoom ⓘ"
        case .enableToggles:
            return "2. Enable Toggles"
        }
    }

    var accessibilityDescription: LocalizedStringKey {
        switch self {
        case .locateByApp:
            return "Illustration of macOS System Settings Extensions showing By App selected and CrateLoom info button highlighted"
        case .enableToggles:
            return "Illustration of CrateLoom Extensions sheet showing File Provider and Quick Look switches turned on"
        }
    }
}

/// Reusable SVG visual guide walking users through enabling File Provider and Quick Look
/// in macOS System Settings -> General -> Login Items & Extensions -> Extensions (By App).
struct ExtensionSetupGuideView: View {
    let focus: ExtensionGuideFocus
    let presentation: ExtensionGuidePresentation
    let onOpenSystemSettings: () -> Void
    let onDismiss: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedStep: ExtensionGuideIllustrationStep = .locateByApp

    init(
        focus: ExtensionGuideFocus = .both,
        presentation: ExtensionGuidePresentation = .sheet,
        onOpenSystemSettings: @escaping () -> Void = { SystemExtensionsStatus.shared.openSystemSettings() },
        onDismiss: (() -> Void)? = nil
    ) {
        self.focus = focus
        self.presentation = presentation
        self.onOpenSystemSettings = onOpenSystemSettings
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: presentation == .sheet ? 16 : 12) {
            if presentation == .sheet {
                ModernWindowHeader(
                    icon: focus.headerIcon,
                    title: focus.headerTitle,
                    subtitle: focus.headerSubtitle
                )
            }

            illustrationCard
            numberedInstructions
            actionRow
        }
        .padding(presentation == .sheet ? 20 : 0)
        .frame(
            width: presentation == .sheet ? 480 : nil,
            alignment: .leading
        )
        .background(presentation == .sheet ? CrateLoomTheme.canvasBackground : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.extensionSetupGuideView)
    }

    private var illustrationCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(ExtensionGuideIllustrationStep.allCases) { step in
                    let isSelected = selectedStep == step
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selectedStep = step
                        }
                    } label: {
                        Text(step.pillTitle)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? AnyShapeStyle(CrateLoomTheme.brandGradient) : AnyShapeStyle(Color.clear))
                            )
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(
                Capsule(style: .continuous)
                    .fill(CrateLoomTheme.subtleSurface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
            )

            Image(selectedStep.assetName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: presentation == .embedded ? 168 : nil)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(selectedStep.accessibilityDescription)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                .fill(CrateLoomTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
        )
    }

    private var numberedInstructions: some View {
        VStack(alignment: .leading, spacing: 8) {
            guideStepRow(
                number: 1,
                text: "Click \"Open System Settings\" to jump to Login Items & Extensions.",
                isHighlighted: false
            )
            guideStepRow(
                number: 2,
                text: "Under Extensions, choose By App and click CrateLoom ⓘ.",
                isHighlighted: selectedStep == .locateByApp
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    selectedStep = .locateByApp
                }
            }
            guideStepRow(
                number: 3,
                text: focus.toggleInstruction,
                isHighlighted: selectedStep == .enableToggles
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    selectedStep = .enableToggles
                }
            }
        }
        .padding(12)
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

    private func guideStepRow(
        number: Int,
        text: LocalizedStringKey,
        isHighlighted: Bool,
        onTap: (() -> Void)? = nil
    ) -> some View {
        let rowContent = HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(isHighlighted ? .white : CrateLoomTheme.brandPrimary)
                .frame(width: 18, height: 18)
                .background(
                    Circle()
                        .fill(isHighlighted ? CrateLoomTheme.brandPrimary : CrateLoomTheme.brandTint)
                )

            Text(text)
                .font(.caption)
                .foregroundStyle(isHighlighted ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())

        return Group {
            if let onTap {
                Button(action: onTap) {
                    rowContent
                }
                .buttonStyle(.plain)
            } else {
                rowContent
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                onOpenSystemSettings()
            } label: {
                Label("Open System Settings…", systemImage: "gearshape")
            }
            .buttonStyle(CapsulePrimaryButtonStyle())
            .accessibilityIdentifier(AccessibilityID.extensionSetupGuideOpenSettingsButton)

            Spacer(minLength: 0)

            if presentation == .sheet {
                Button("Done") {
                    if let onDismiss {
                        onDismiss()
                    } else {
                        dismiss()
                    }
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier(AccessibilityID.extensionSetupGuideDoneButton)
            }
        }
    }
}
