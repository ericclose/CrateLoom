import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

/// Native frosted-glass `NSVisualEffectView` backing for the borderless translucent Progress HUD.
private struct HUDVisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .hudWindow
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

/// Compact, borderless frosted-glass Progress HUD for active Archive operations
/// (Extraction, Compression, Archive Integrity Test, and Archive Conversion).
struct ProgressHUDView: View {
    let icon: String
    let title: String
    let subtitle: String
    let percentage: Int
    var startDate: Date? = nil
    var estimator: ThroughputEstimator? = nil
    var pauseController: OperationPauseController? = nil
    var isPaused: Bool = false
    var onTogglePause: (() -> Void)? = nil
    let onCancel: () -> Void

    private var clampedPercentage: Int {
        min(max(percentage, 0), 100)
    }

    var body: some View {
        let hudShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isPaused ? AnyShapeStyle(Color.orange) : AnyShapeStyle(CrateLoomTheme.brandGradient))
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isPaused {
                            StatusPillBadge(
                                String(localized: "Paused"),
                                systemImage: "pause.fill",
                                color: .orange
                            )
                        }
                    }

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    if let onTogglePause {
                        Button(action: onTogglePause) {
                            Image(systemName: isPaused ? "play.fill" : "pause.fill")
                                .font(.caption.weight(.semibold))
                                .frame(width: 14, height: 14)
                        }
                        .buttonStyle(CapsuleSecondaryButtonStyle())
                        .accessibilityLabel(isPaused ? String(localized: "Resume") : String(localized: "Pause"))
                        .help(isPaused ? String(localized: "Resume Operation") : String(localized: "Pause Operation"))
                    }

                    Button(role: .cancel) {
                        pauseController?.resumeAllForCancellation()
                        onCancel()
                    } label: {
                        Label("Cancel", systemImage: "xmark")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AccessibilityID.progressHUDCancelButton)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 12) {
                    GeometryReader { geometry in
                        let fillWidth = geometry.size.width * (CGFloat(clampedPercentage) / 100.0)
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.14))
                            Capsule(style: .continuous)
                                .fill(isPaused ? AnyShapeStyle(Color.orange) : AnyShapeStyle(CrateLoomTheme.brandGradient))
                                .frame(width: max(clampedPercentage > 0 ? 8 : 0, fillWidth))
                                .animation(.easeOut(duration: 0.16), value: clampedPercentage)
                        }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)

                    Text("\(clampedPercentage)%")
                        .font(.headline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isPaused ? .orange : .primary)
                        .frame(minWidth: 44, alignment: .trailing)
                }

                if let startDate, let estimator {
                    HStack {
                        ProgressMetricsText(
                            startDate: startDate,
                            percentage: clampedPercentage,
                            estimator: estimator,
                            pauseController: pauseController,
                            isPaused: isPaused
                        )
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HUDVisualEffectBackground())
        .clipShape(hudShape)
        .overlay(
            hudShape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.progressHUD)
    }
}
