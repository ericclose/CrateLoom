import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

/// Presents CrateLoom's one-time first-launch Welcome & Setup Onboarding Wizard
/// (and allows replaying it on demand from Settings without replacing the Unified File Browser).
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()

    private(set) var window: NSWindow?
    private var isReplay = false
    private var didTransitionToBrowser = false

    private override init() {
        super.init()
    }

    func present(isReplay: Bool = false) {
        self.isReplay = isReplay
        self.didTransitionToBrowser = false

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }

        let rootView = OnboardingWizardView(
            isReplay: isReplay,
            onComplete: { [weak self] in
                self?.finishAndTransition()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        let win = NSWindow(contentViewController: hosting)
        win.title = String(localized: "Welcome to CrateLoom")
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.setContentSize(NSSize(width: 620, height: 560))
        win.center()
        win.delegate = self

        self.window = win
        NSApplication.shared.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    private func finishAndTransition() {
        OnboardingPreferenceStore().markCompleted()
        didTransitionToBrowser = true
        let shouldOpenBrowser = !isReplay || BrowserWindowController.shared.visibleWindowCount == 0
        window?.close()
        window = nil
        if shouldOpenBrowser {
            BrowserWindowController.shared.openOrFocusMainWindow()
        }
    }

    func windowWillClose(_ notification: Notification) {
        OnboardingPreferenceStore().markCompleted()
        window = nil
        if !didTransitionToBrowser && !isReplay && BrowserWindowController.shared.visibleWindowCount == 0 {
            BrowserWindowController.shared.openOrFocusMainWindow()
        }
    }
}

// MARK: - Onboarding Wizard View

struct OnboardingWizardView: View {
    let isReplay: Bool
    let onComplete: () -> Void

    @State private var currentStep: OnboardingStep = .welcome
    @State private var extensionStatus = FinderExtensionStatus.shared
    @State private var appearanceManager = AppAppearanceManager.shared
    @State private var selectedLanguage: AppLanguagePreference
    @State private var initialLanguage: AppLanguagePreference

    @AppStorage(AppPreferences.finderContextMenusOnExternalStorage)
    private var enableExternalStorageMenus = true

    init(isReplay: Bool = false, onComplete: @escaping () -> Void) {
        self.isReplay = isReplay
        self.onComplete = onComplete
        let currentLanguage = AppLanguageStore().language
        _selectedLanguage = State(initialValue: currentLanguage)
        _initialLanguage = State(initialValue: currentLanguage)
    }

    var body: some View {
        ZStack {
            backgroundSurface

            VStack(spacing: 0) {
                Group {
                    switch currentStep {
                    case .welcome:
                        welcomeStep
                    case .extensions:
                        extensionsStep
                    case .personalization:
                        personalizationStep
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeInOut(duration: 0.2), value: currentStep)

                if currentStep != .welcome {
                    CrateLoomTheme.dividerHairline
                        .frame(height: 0.5)
                    footerNavigationBar
                }
            }
        }
        .frame(width: 620, height: 560)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.onboardingWindow)
        .onAppear {
            extensionStatus.refresh()
        }
        .onChange(of: currentStep) { _, newStep in
            if newStep == .extensions {
                extensionStatus.refresh()
            }
        }
    }

    // MARK: - Background

    private var backgroundSurface: some View {
        ZStack {
            CrateLoomTheme.canvasBackground
            RadialGradient(
                colors: [
                    CrateLoomTheme.brandPrimary.opacity(0.14),
                    Color.clear,
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 340
            )
            RadialGradient(
                colors: [
                    CrateLoomTheme.brandButtonEnd.opacity(0.10),
                    Color.clear,
                ],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 24)

            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: CrateLoomTheme.brandPrimary.opacity(0.24), radius: 16, x: 0, y: 6)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text("Welcome to CrateLoom")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.primary)

                Text("A fast, native Archive experience for macOS")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                welcomeFeaturePill(icon: "archivebox.fill", title: "ZIP, 7Z, RAR & More")
                welcomeFeaturePill(icon: "sparkles.rectangle.stack", title: "Finder & Quick Look")
                welcomeFeaturePill(icon: "sidebar.left", title: "Unified File Browser")
            }
            .padding(.top, 4)

            VStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        currentStep = .extensions
                    }
                } label: {
                    Text("Get Started")
                        .frame(minWidth: 160)
                }
                .buttonStyle(CapsulePrimaryButtonStyle())
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier(AccessibilityID.onboardingGetStartedButton)

                Button(isReplay ? "Close" : "Skip Setup") {
                    onComplete()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.onboardingSkipButton)
            }
            .padding(.top, 8)

            Spacer(minLength: 24)
        }
        .padding(.horizontal, 36)
    }

    private func welcomeFeaturePill(icon: String, title: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(CrateLoomTheme.brandPrimary)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(CrateLoomTheme.cardBackground)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
        )
    }

    // MARK: - Step 2: Extensions & External Storage

    private var extensionsStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Enable Finder & Quick Look")
                            .font(.title2.weight(.bold))
                        Text("Turn on both CrateLoom extensions in System Settings for right-click menus and Spacebar previews.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button {
                        extensionStatus.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                    .help("Refresh extension status")
                    .accessibilityLabel("Refresh extension status")
                }

                // Live dual-extension status strip
                HStack(spacing: 10) {
                    extensionStatusPill(
                        title: "File Provider",
                        status: extensionStatus.fileProviderStatus
                    )
                    extensionStatusPill(
                        title: "Quick Look",
                        status: extensionStatus.quickLookStatus
                    )
                    Spacer(minLength: 0)
                }

                // Reusable embedded SVG guide + numbered instructions + Open System Settings CTA
                ExtensionSetupGuideView(
                    focus: .both,
                    presentation: .embedded,
                    onOpenSystemSettings: {
                        extensionStatus.openSystemSettings()
                    }
                )

                // External storage context-menu toggle card
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Context Menus on External Storage")
                            .font(.subheadline.weight(.semibold))
                        Text("Show Finder right-click menus for files on external drives and removable storage.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Toggle("", isOn: $enableExternalStorageMenus)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(CrateLoomTheme.brandPrimary)
                        .accessibilityLabel("Enable Context Menus on External Storage")
                        .accessibilityIdentifier(AccessibilityID.onboardingExternalStorageToggle)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                        .fill(CrateLoomTheme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                        .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
                )
            }
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
    }

    private func extensionStatusPill(
        title: LocalizedStringKey,
        status: ExtensionActivationStatus
    ) -> some View {
        let isEnabled = status.isEnabled
        let statusColor: Color = isEnabled ? .green : .orange
        return HStack(spacing: 6) {
            Image(systemName: isEnabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(statusColor)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Text(isEnabled ? String(localized: "Enabled") : String(localized: "Disabled"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(statusColor.opacity(0.12))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(statusColor.opacity(0.28), lineWidth: 0.75)
        )
    }

    // MARK: - Step 3: Personalization (Appearance & Language)

    private var personalizationStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Personalize CrateLoom")
                    .font(.title2.weight(.bold))
                Text("Pick your preferred appearance and interface language. You can change these anytime in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Appearance card with live preview
            VStack(alignment: .leading, spacing: 10) {
                Text("Appearance")
                    .font(.subheadline.weight(.semibold))

                HStack(spacing: 12) {
                    ForEach(AppAppearanceMode.allCases, id: \.self) { mode in
                        AppearanceModeThumbnailCard(
                            mode: mode,
                            isSelected: appearanceManager.mode == mode
                        ) {
                            appearanceManager.setMode(mode)
                        }
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                    .fill(CrateLoomTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                    .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
            )

            // Language selector card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("App Language")
                            .font(.subheadline.weight(.semibold))
                        Text("Follow macOS system language or choose a dedicated language for CrateLoom.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Picker("App Language", selection: $selectedLanguage) {
                        Text("System Default").tag(AppLanguagePreference.system)
                        Text("English").tag(AppLanguagePreference.english)
                        Text("简体中文").tag(AppLanguagePreference.simplifiedChinese)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 150)
                    .onChange(of: selectedLanguage) { _, newValue in
                        AppLanguageStore().language = newValue
                    }
                }

                if selectedLanguage != initialLanguage {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.caption)
                            .foregroundStyle(CrateLoomTheme.brandPrimary)
                        Text("Relaunch CrateLoom after setup to apply the new language everywhere.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                    .fill(CrateLoomTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                    .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
            )

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 32)
        .padding(.bottom, 16)
    }

    // MARK: - Footer Navigation Bar

    private var footerNavigationBar: some View {
        HStack {
            if let previous = currentStep.previous {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        currentStep = previous
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
                .accessibilityIdentifier(AccessibilityID.onboardingBackButton)
            } else {
                Spacer()
                    .frame(width: 72)
            }

            Spacer(minLength: 0)

            HStack(spacing: 7) {
                ForEach(OnboardingStep.allCases) { step in
                    Circle()
                        .fill(step == currentStep ? CrateLoomTheme.brandPrimary : Color.secondary.opacity(0.3))
                        .frame(width: step == currentStep ? 8 : 6, height: step == currentStep ? 8 : 6)
                }
            }
            .accessibilityHidden(true)

            Spacer(minLength: 0)

            if let next = currentStep.next {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        currentStep = next
                    }
                } label: {
                    Text("Next")
                        .frame(minWidth: 72)
                }
                .buttonStyle(CapsulePrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier(AccessibilityID.onboardingNextButton)
            } else {
                Button {
                    onComplete()
                } label: {
                    Text(isReplay ? "Done" : "Open CrateLoom")
                        .frame(minWidth: 112)
                }
                .buttonStyle(CapsulePrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier(AccessibilityID.onboardingFinishButton)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(CrateLoomTheme.cardBackground.opacity(0.75))
    }
}
