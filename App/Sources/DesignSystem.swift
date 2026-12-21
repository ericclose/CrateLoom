import AppKit
import CrateLoomCore
import SwiftUI

/// Centralized visual tokens for CrateLoom's modern card design system (Scheme B),
/// anchored on the Material Design 3 indigo palette and adaptive to Light & Dark appearances.
enum CrateLoomTheme {
    /// Adaptive indigo accent used for text, icons, and badges (brighter in Dark Mode for WCAG AA contrast).
    static let brandPrimaryNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.52, green: 0.58, blue: 1.0, alpha: 1.0)
        }
        return NSColor(srgbRed: 0.31, green: 0.35, blue: 0.90, alpha: 1.0)
    }

    static var brandPrimary: Color { Color(nsColor: brandPrimaryNSColor) }
    static let brandButtonStart = Color(red: 0.31, green: 0.35, blue: 0.90)
    static let brandButtonEnd = Color(red: 0.44, green: 0.38, blue: 0.95)

    static let brandGradient = LinearGradient(
        colors: [brandButtonStart, brandButtonEnd],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static var brandTint: Color { brandPrimary.opacity(0.14) }

    static let canvasNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.095, green: 0.100, blue: 0.122, alpha: 1.0)
        }
        return NSColor(srgbRed: 0.962, green: 0.966, blue: 0.984, alpha: 1.0)
    }

    static let cardNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.138, green: 0.145, blue: 0.178, alpha: 1.0)
        }
        return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    static let subtleSurfaceNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.180, green: 0.190, blue: 0.232, alpha: 1.0)
        }
        return NSColor(srgbRed: 0.935, green: 0.941, blue: 0.968, alpha: 1.0)
    }

    static let tintedSidebarSurfaceNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.114, green: 0.120, blue: 0.152, alpha: 1.0)
        }
        return NSColor(srgbRed: 0.944, green: 0.948, blue: 0.978, alpha: 1.0)
    }

    static let floatingDockSurfaceNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.155, green: 0.163, blue: 0.200, alpha: 0.92)
        }
        return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.94)
    }

    static let cardBorderNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor.white.withAlphaComponent(0.08)
        }
        return NSColor.black.withAlphaComponent(0.06)
    }

    static let dividerHairlineNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor.white.withAlphaComponent(0.07)
        }
        return NSColor.black.withAlphaComponent(0.065)
    }

    static var canvasBackground: Color { Color(nsColor: canvasNSColor) }
    static var cardBackground: Color { Color(nsColor: cardNSColor) }
    static var subtleSurface: Color { Color(nsColor: subtleSurfaceNSColor) }
    static var tintedSidebarSurface: Color { Color(nsColor: tintedSidebarSurfaceNSColor) }
    static var floatingDockSurface: Color { Color(nsColor: floatingDockSurfaceNSColor) }
    static var cardBorder: Color { Color(nsColor: cardBorderNSColor) }
    static var dividerHairline: Color { Color(nsColor: dividerHairlineNSColor) }
    static let cardShadowColor = Color.black.opacity(0.04)
    static let floatingShadowColor = Color.black.opacity(0.11)

    static let cornerRadiusCard: CGFloat = 14
    static let cornerRadiusSheetCard: CGFloat = 16
    static let cornerRadiusControl: CGFloat = 9
    static let windowPadding: CGFloat = 20
    static let cardPadding: CGFloat = 14
    static let sectionSpacing: CGFloat = 12
}

/// Applies and observes the persisted `AppAppearanceMode` across all application windows.
@MainActor
@Observable
final class AppAppearanceManager {
    static let shared = AppAppearanceManager()

    private let store: AppAppearanceStore
    private var defaultsObserver: NSObjectProtocol?

    private(set) var mode: AppAppearanceMode

    private init(store: AppAppearanceStore = AppAppearanceStore()) {
        self.store = store
        self.mode = store.mode
    }

    func startObserving() {
        apply(store.mode)
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let storedMode = self.store.mode
                if storedMode != self.mode {
                    self.apply(storedMode)
                }
            }
        }
    }

    func setMode(_ newMode: AppAppearanceMode) {
        store.mode = newMode
        apply(newMode)
    }

    private func apply(_ newMode: AppAppearanceMode) {
        mode = newMode
        let targetAppearance: NSAppearance?
        switch newMode {
        case .automatic:
            targetAppearance = nil
        case .light:
            targetAppearance = NSAppearance(named: .aqua)
        case .dark:
            targetAppearance = NSAppearance(named: .darkAqua)
        }
        NSApplication.shared.appearance = targetAppearance
        for window in NSApplication.shared.windows {
            window.appearance = targetAppearance
        }
    }
}

/// Elevated rounded card container with optional section header label.
struct ModernCard<Content: View>: View {
    let title: LocalizedStringKey?
    let systemImage: String?
    let content: Content

    init(
        title: LocalizedStringKey? = nil,
        systemImage: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(spacing: 6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CrateLoomTheme.brandPrimary)
                    }
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
            }
            content
        }
        .padding(CrateLoomTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                .fill(CrateLoomTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusCard, style: .continuous)
                .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
        )
        .shadow(color: CrateLoomTheme.cardShadowColor, radius: 6, x: 0, y: 2)
    }
}

/// Unified window and sheet header with a branded gradient icon badge, title, subtitle, and optional trailing pill.
struct ModernWindowHeader<Trailing: View>: View {
    let icon: String
    let iconTint: Color?
    let title: String
    let subtitle: String?
    let trailing: Trailing

    init(
        icon: String,
        iconTint: Color? = nil,
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.icon = icon
        self.iconTint = iconTint
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let iconTint {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(iconTint.opacity(0.16))
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(iconTint)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(CrateLoomTheme.brandGradient)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)
            trailing
        }
    }
}

/// Branded indigo gradient primary button style with hover and press feedback.
struct BrandPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusControl, style: .continuous)
                    .fill(CrateLoomTheme.brandGradient)
                    .opacity(isEnabled ? (configuration.isPressed ? 0.85 : (isHovered ? 0.94 : 1.0)) : 0.42)
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Elevated Indigo capsule CTA button style for the floating Action Dock and primary prompts.
struct CapsulePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous)
                    .fill(CrateLoomTheme.brandGradient)
                    .opacity(isEnabled ? (configuration.isPressed ? 0.86 : (isHovered ? 0.94 : 1.0)) : 0.42)
            )
            .shadow(
                color: CrateLoomTheme.brandButtonStart.opacity(isEnabled ? (isHovered ? 0.34 : 0.24) : 0),
                radius: isHovered ? 10 : 7,
                x: 0,
                y: 3
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Subtle capsule secondary button style for Progress HUD cancel buttons and dock actions.
struct CapsuleSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isEnabled ? .primary : .secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered && isEnabled ? CrateLoomTheme.subtleSurface : CrateLoomTheme.cardBackground)
                    .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.55)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Compact keyboard shortcut keycap indicator (e.g. "↩", "␣") paired with Action Dock labels.
struct ShortcutKeycapBadge: View {
    let symbol: String

    init(_ symbol: String) {
        self.symbol = symbol
    }

    var body: some View {
        Text(symbol)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CrateLoomTheme.subtleSurface.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
            )
    }
}

/// Custom vector folded-document format badge icon for major Archive formats (ZIP, 7Z, TAR, RAR, DMG, etc.).
struct ArchiveFormatBadgeIcon: View {
    let format: ArchiveFormat
    var size: CGFloat = 64

    @Environment(\.colorScheme) private var colorScheme

    private var shortLabel: String {
        switch format {
        case .zip: return "ZIP"
        case .sevenZip: return "7Z"
        case .tar: return "TAR"
        case .tarGz: return "TGZ"
        case .tarBz2: return "TBZ2"
        case .tarXz: return "TXZ"
        case .tarZst: return "TZST"
        case .rar: return "RAR"
        case .dmg: return "DMG"
        case .iso: return "ISO"
        case .splitVolume: return "001"
        default:
            return format.rawValue.uppercased()
        }
    }

    private var headerGradient: LinearGradient {
        let colors: [Color]
        switch format {
        case .zip:
            colors = [Color(red: 0.36, green: 0.39, blue: 0.96), Color(red: 0.56, green: 0.42, blue: 0.98)]
        case .sevenZip:
            colors = [Color(red: 0.24, green: 0.52, blue: 0.96), Color(red: 0.35, green: 0.67, blue: 0.98)]
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
            colors = [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
        case .rar:
            colors = [Color(red: 0.84, green: 0.30, blue: 0.55), Color(red: 0.64, green: 0.35, blue: 0.92)]
        case .dmg, .iso:
            colors = [Color(red: 0.36, green: 0.43, blue: 0.58), Color(red: 0.48, green: 0.55, blue: 0.72)]
        default:
            colors = [Color(red: 0.20, green: 0.62, blue: 0.68), Color(red: 0.32, green: 0.74, blue: 0.78)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        let width = size * 0.84
        let height = size
        let cornerRadius = size * 0.16
        let foldSize = size * 0.24
        let labelFontSize = shortLabel.count >= 4 ? size * 0.18 : size * 0.23

        ZStack(alignment: .topTrailing) {
            // Base document card
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.18, green: 0.19, blue: 0.23) : Color(red: 0.96, green: 0.97, blue: 0.99))
                .overlay(alignment: .top) {
                    // Branded upper header band
                    VStack(spacing: 0) {
                        headerGradient
                            .frame(height: height * 0.46)
                        Spacer(minLength: 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
                .overlay(alignment: .bottom) {
                    Text(shortLabel)
                        .font(.system(size: labelFontSize, weight: .bold, design: .rounded))
                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.16, green: 0.18, blue: 0.24))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .padding(.horizontal, size * 0.08)
                        .padding(.bottom, height * 0.14)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                            lineWidth: max(0.75, size * 0.015)
                        )
                )

            // Subtle folded-corner accent in top-right
            RoundedRectangle(cornerRadius: foldSize * 0.28, style: .continuous)
                .fill(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.34))
                .frame(width: foldSize, height: foldSize)
                .offset(x: -size * 0.04, y: size * 0.04)
                .mask(
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 0))
                        path.addLine(to: CGPoint(x: foldSize, y: foldSize))
                        path.addLine(to: CGPoint(x: 0, y: foldSize))
                        path.closeSubpath()
                    }
                )
        }
        .frame(width: width, height: height)
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10),
            radius: size * 0.10,
            x: 0,
            y: size * 0.05
        )
        .accessibilityHidden(true)
    }
}

/// Compact semantic capsule badge for format tags, read-only/unlocked status, and active rule counts.
struct StatusPillBadge: View {
    let text: String
    let systemImage: String?
    let color: Color
    let isMonospaced: Bool

    init(
        _ text: String,
        systemImage: String? = nil,
        color: Color = CrateLoomTheme.brandPrimary,
        isMonospaced: Bool = false
    ) {
        self.text = text
        self.systemImage = systemImage
        self.color = color
        self.isMonospaced = isMonospaced
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(isMonospaced ? .caption2.monospaced().weight(.semibold) : .caption.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .foregroundStyle(color)
    }
}

/// Unified modern progress card combining a branded progress bar, status subtitle, throughput/ETA metrics, percentage, and optional Paused badge.
struct ModernProgressCard: View {
    let statusText: String
    let percentage: Int
    let startDate: Date?
    let estimator: ThroughputEstimator
    var pauseController: OperationPauseController? = nil
    var isPaused: Bool = false

    var body: some View {
        ModernCard {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(percentage), total: 100)
                    .tint(isPaused ? .orange : CrateLoomTheme.brandPrimary)

                HStack(spacing: 10) {
                    if isPaused {
                        StatusPillBadge(
                            String(localized: "Paused"),
                            systemImage: "pause.fill",
                            color: .orange
                        )
                    }
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 6)
                    if let startDate {
                        ProgressMetricsText(
                            startDate: startDate,
                            percentage: percentage,
                            estimator: estimator,
                            pauseController: pauseController,
                            isPaused: isPaused
                        )
                    }
                    Text("\(percentage)%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isPaused ? .orange : CrateLoomTheme.brandPrimary)
                        .layoutPriority(1)
                }
            }
        }
    }
}

/// Refined inline status/error banner with semantic accent styling.
struct ModernAlertBanner: View {
    let systemImage: String
    let message: String
    let tint: Color

    init(systemImage: String = "exclamationmark.triangle.fill", message: String, tint: Color = .red) {
        self.systemImage = systemImage
        self.message = message
        self.tint = tint
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(message)
                .font(.caption)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusControl, style: .continuous)
                .fill(tint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusControl, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        )
    }
}

/// Branded empty-state placeholder for empty folders, empty Archives, or empty search results.
struct ModernEmptyStateView<Actions: View>: View {
    let systemImage: String
    let title: LocalizedStringKey
    let subtitle: String?
    let actions: Actions

    init(
        systemImage: String,
        title: LocalizedStringKey,
        subtitle: String? = nil,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(CrateLoomTheme.brandTint)
                    .frame(width: 56, height: 56)
                Image(systemName: systemImage)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
            }
            VStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            actions
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Branded drag-and-drop overlay displayed when dragging files into the browser window.
struct ModernDropOverlay: View {
    let title: String
    let systemImage: String

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(CrateLoomTheme.brandPrimary, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(CrateLoomTheme.brandPrimary.opacity(0.08))
            )
            .overlay {
                HStack(spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CrateLoomTheme.brandPrimary)
                    Text(title)
                        .font(.headline)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(
                    Capsule()
                        .fill(CrateLoomTheme.cardBackground)
                        .shadow(color: Color.black.opacity(0.12), radius: 12, x: 0, y: 4)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(CrateLoomTheme.brandPrimary.opacity(0.25), lineWidth: 1)
                )
            }
            .padding(14)
    }
}

/// Helper row for aligned label + control pairs inside a `ModernCard`.
struct CardFieldRow<Content: View>: View {
    let label: LocalizedStringKey
    let content: Content

    init(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(width: 126, alignment: .leading)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
