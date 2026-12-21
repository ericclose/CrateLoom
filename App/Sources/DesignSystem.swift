import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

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

/// Shared filled capsule button primitive used by primary and destructive CTAs.
private struct FilledCapsuleButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool
    let fill: AnyShapeStyle
    let shadowColor: Color?
    let verticalPadding: CGFloat
    let pressedScale: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, verticalPadding)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
                    .opacity(isEnabled ? (isPressed ? 0.85 : (isHovered ? 0.94 : 1.0)) : 0.42)
            )
            .shadow(
                color: (shadowColor ?? .clear).opacity(isEnabled && shadowColor != nil ? (isHovered ? 0.34 : 0.24) : 0),
                radius: isHovered ? 10 : 7,
                x: 0,
                y: 3
            )
            .scaleEffect(isPressed && isEnabled ? pressedScale : 1.0)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Branded indigo gradient primary button style for sheets and confirmation dialogs.
struct BrandPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FilledCapsuleButtonBody(
            label: configuration.label,
            isPressed: configuration.isPressed,
            fill: AnyShapeStyle(CrateLoomTheme.brandGradient),
            shadowColor: CrateLoomTheme.brandButtonStart,
            verticalPadding: 7,
            pressedScale: 0.98
        )
    }
}

/// Destructive capsule CTA button style for irreversible actions (e.g. Replace in ConflictResolutionSheet).
struct CapsuleDestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FilledCapsuleButtonBody(
            label: configuration.label,
            isPressed: configuration.isPressed,
            fill: AnyShapeStyle(Color.red),
            shadowColor: nil,
            verticalPadding: 7,
            pressedScale: 0.98
        )
    }
}

/// Elevated Indigo capsule CTA button style for the floating Action Dock and primary prompts.
struct CapsulePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FilledCapsuleButtonBody(
            label: configuration.label,
            isPressed: configuration.isPressed,
            fill: AnyShapeStyle(CrateLoomTheme.brandGradient),
            shadowColor: CrateLoomTheme.brandButtonStart,
            verticalPadding: 8,
            pressedScale: 0.97
        )
    }
}

/// Shared Indigo sidebar navigation row used by both the Unified File Browser and Settings window.
struct IndigoSidebarRow<IconContent: View>: View {
    let title: Text
    let accessibilityTitle: String?
    let isSelected: Bool
    let verticalPadding: CGFloat
    @ViewBuilder let icon: () -> IconContent
    let action: () -> Void

    @State private var isHovered = false

    init(
        title: String,
        isSelected: Bool,
        verticalPadding: CGFloat = 7,
        @ViewBuilder icon: @escaping () -> IconContent,
        action: @escaping () -> Void
    ) {
        self.title = Text(title)
        self.accessibilityTitle = title
        self.isSelected = isSelected
        self.verticalPadding = verticalPadding
        self.icon = icon
        self.action = action
    }

    init(
        title: LocalizedStringKey,
        isSelected: Bool,
        verticalPadding: CGFloat = 8,
        @ViewBuilder icon: @escaping () -> IconContent,
        action: @escaping () -> Void
    ) {
        self.title = Text(title)
        self.accessibilityTitle = nil
        self.isSelected = isSelected
        self.verticalPadding = verticalPadding
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon()

                title
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, verticalPadding)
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
        .modifier(OptionalAccessibilityLabelModifier(label: accessibilityTitle))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct OptionalAccessibilityLabelModifier: ViewModifier {
    let label: String?

    func body(content: Content) -> some View {
        if let label {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }
}

extension IndigoSidebarRow where IconContent == AnyView {
    init(
        title: String,
        systemImage: String,
        isSelected: Bool,
        verticalPadding: CGFloat = 7,
        action: @escaping () -> Void
    ) {
        self.init(title: title, isSelected: isSelected, verticalPadding: verticalPadding, icon: {
            AnyView(
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? CrateLoomTheme.brandPrimary : .secondary)
                    .frame(width: 18)
            )
        }, action: action)
    }

    init(
        title: LocalizedStringKey,
        systemImage: String,
        isSelected: Bool,
        verticalPadding: CGFloat = 8,
        action: @escaping () -> Void
    ) {
        self.init(title: title, isSelected: isSelected, verticalPadding: verticalPadding, icon: {
            AnyView(
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? CrateLoomTheme.brandPrimary : .secondary)
                    .frame(width: 18)
            )
        }, action: action)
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
