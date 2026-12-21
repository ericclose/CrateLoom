import CrateLoomCore
import SwiftUI

/// Custom vector folded-document format badge icon for major Archive formats
/// (ZIP, 7Z, TAR, RAR, DMG, and generic containers).
public struct ArchiveFormatBadgeIcon: View {
    public let format: ArchiveFormat?
    public let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(format: ArchiveFormat?, size: CGFloat = 64) {
        self.format = format
        self.size = size
    }

    private struct FormatBadgeDescriptor {
        let label: String
        let colors: [Color]
    }

    private var descriptor: FormatBadgeDescriptor {
        guard let format else {
            return FormatBadgeDescriptor(
                label: "ARC",
                colors: [Color(red: 0.20, green: 0.62, blue: 0.68), Color(red: 0.32, green: 0.74, blue: 0.78)]
            )
        }

        switch format {
        case .zip:
            return FormatBadgeDescriptor(
                label: "ZIP",
                colors: [Color(red: 0.36, green: 0.39, blue: 0.96), Color(red: 0.56, green: 0.42, blue: 0.98)]
            )
        case .sevenZip:
            return FormatBadgeDescriptor(
                label: "7Z",
                colors: [Color(red: 0.24, green: 0.52, blue: 0.96), Color(red: 0.35, green: 0.67, blue: 0.98)]
            )
        case .tar:
            return FormatBadgeDescriptor(
                label: "TAR",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarGz:
            return FormatBadgeDescriptor(
                label: "TGZ",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarBz2:
            return FormatBadgeDescriptor(
                label: "TBZ2",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarXz:
            return FormatBadgeDescriptor(
                label: "TXZ",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarZst:
            return FormatBadgeDescriptor(
                label: "TZST",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .rar:
            return FormatBadgeDescriptor(
                label: "RAR",
                colors: [Color(red: 0.84, green: 0.30, blue: 0.55), Color(red: 0.64, green: 0.35, blue: 0.92)]
            )
        case .dmg:
            return FormatBadgeDescriptor(
                label: "DMG",
                colors: [Color(red: 0.36, green: 0.43, blue: 0.58), Color(red: 0.48, green: 0.55, blue: 0.72)]
            )
        case .iso:
            return FormatBadgeDescriptor(
                label: "ISO",
                colors: [Color(red: 0.36, green: 0.43, blue: 0.58), Color(red: 0.48, green: 0.55, blue: 0.72)]
            )
        case .splitVolume:
            return FormatBadgeDescriptor(
                label: "001",
                colors: [Color(red: 0.20, green: 0.62, blue: 0.68), Color(red: 0.32, green: 0.74, blue: 0.78)]
            )
        default:
            return FormatBadgeDescriptor(
                label: format.rawValue.uppercased(),
                colors: [Color(red: 0.20, green: 0.62, blue: 0.68), Color(red: 0.32, green: 0.74, blue: 0.78)]
            )
        }
    }

    public var body: some View {
        let badge = descriptor
        let headerGradient = LinearGradient(colors: badge.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        let width = size * 0.84
        let height = size
        let cornerRadius = size * 0.16
        let foldSize = size * 0.24
        let labelFontSize = badge.label.count >= 4 ? size * 0.18 : size * 0.23

        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.18, green: 0.19, blue: 0.23) : Color(red: 0.96, green: 0.97, blue: 0.99))
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        headerGradient
                            .frame(height: height * 0.46)
                        Spacer(minLength: 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
                .overlay(alignment: .bottom) {
                    Text(badge.label)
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

            RoundedRectangle(cornerRadius: foldSize * 0.28, style: .continuous)
                .fill(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.34))
                .frame(width: foldSize, height: foldSize)
                .mask(
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 0))
                        path.addLine(to: CGPoint(x: foldSize, y: foldSize))
                        path.addLine(to: CGPoint(x: 0, y: foldSize))
                        path.closeSubpath()
                    }
                )
                .offset(x: -size * 0.04, y: size * 0.04)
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
public struct StatusPillBadge: View {
    public let text: String
    public let systemImage: String?
    public let color: Color
    public let isMonospaced: Bool

    public init(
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

    public var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(isMonospaced ? .caption2.monospaced().weight(.semibold) : .caption.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}
