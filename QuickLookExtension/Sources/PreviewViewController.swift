import Cocoa
import CrateLoomCore
import Quartz
import SwiftUI
import UniformTypeIdentifiers

final class PreviewViewController: NSViewController, QLPreviewingController {
    private var hostingView: NSHostingView<QuickLookArchiveCardView>?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let engine = (try? ArchiveEngine.resolveSevenZipURL()).map { ArchiveEngine(sevenZipURL: $0) }
        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: url, engine: engine)

        let cardView = QuickLookArchiveCardView(previewID: UUID(), state: state)
        if let existing = hostingView {
            existing.rootView = cardView
        } else {
            let hosting = NSHostingView(rootView: cardView)
            hosting.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: view.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            hostingView = hosting
        }

        switch state {
        case .loaded:
            preferredContentSize = NSSize(width: 600, height: 500)
        case .lockedHeaderEncrypted, .openInAppFallback:
            preferredContentSize = NSSize(width: 460, height: 270)
        }
    }
}

// MARK: - Quick Look Theme & System Icon Cache

private enum QuickLookTheme {
    private static func adaptiveColor(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return dark
            }
            return light
        })
    }

    static var brandPrimary: Color {
        adaptiveColor(
            light: NSColor(srgbRed: 0.31, green: 0.35, blue: 0.90, alpha: 1.0),
            dark: NSColor(srgbRed: 0.52, green: 0.58, blue: 1.0, alpha: 1.0)
        )
    }

    static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.36, green: 0.39, blue: 0.96),
                Color(red: 0.56, green: 0.42, blue: 0.98),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var brandTint: Color { brandPrimary.opacity(0.14) }

    static var headerBackground: Color {
        adaptiveColor(
            light: NSColor(srgbRed: 0.962, green: 0.965, blue: 0.984, alpha: 1.0),
            dark: NSColor(srgbRed: 0.125, green: 0.130, blue: 0.158, alpha: 1.0)
        )
    }

    static var cardBackground: Color {
        adaptiveColor(
            light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            dark: NSColor(srgbRed: 0.105, green: 0.110, blue: 0.132, alpha: 1.0)
        )
    }

    static var pillBackground: Color {
        adaptiveColor(
            light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92),
            dark: NSColor(srgbRed: 0.18, green: 0.19, blue: 0.23, alpha: 0.95)
        )
    }

    static var dividerHairline: Color {
        adaptiveColor(
            light: NSColor.black.withAlphaComponent(0.08),
            dark: NSColor.white.withAlphaComponent(0.09)
        )
    }
}

@MainActor
private final class QuickLookIconCache {
    static let shared = QuickLookIconCache()

    private let extensionCache = NSCache<NSString, NSImage>()
    private let folderIcon: NSImage
    private let genericIcon: NSImage

    private init() {
        extensionCache.countLimit = 256
        let folder = NSWorkspace.shared.icon(for: .folder)
        folder.size = NSSize(width: 24, height: 24)
        self.folderIcon = folder

        let generic = NSWorkspace.shared.icon(for: .data)
        generic.size = NSSize(width: 24, height: 24)
        self.genericIcon = generic
    }

    func icon(for node: QuickLookTreeNode) -> NSImage {
        if node.isDirectory {
            return folderIcon
        }
        let ext = (node.name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return genericIcon }
        let key = ext as NSString
        if let cached = extensionCache.object(forKey: key) {
            return cached
        }
        let utType = UTType(filenameExtension: ext) ?? .data
        let image = NSWorkspace.shared.icon(for: utType)
        image.size = NSSize(width: 24, height: 24)
        extensionCache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Custom Vector Format Badge Icon

private struct QuickLookFormatBadgeIcon: View {
    let format: ArchiveFormat
    var size: CGFloat = 46

    @Environment(\.colorScheme) private var colorScheme

    private struct Descriptor {
        let label: String
        let colors: [Color]
    }

    private var descriptor: Descriptor {
        switch format {
        case .zip:
            return Descriptor(
                label: "ZIP",
                colors: [Color(red: 0.36, green: 0.39, blue: 0.96), Color(red: 0.56, green: 0.42, blue: 0.98)]
            )
        case .sevenZip:
            return Descriptor(
                label: "7Z",
                colors: [Color(red: 0.24, green: 0.52, blue: 0.96), Color(red: 0.35, green: 0.67, blue: 0.98)]
            )
        case .tar:
            return Descriptor(
                label: "TAR",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarGz:
            return Descriptor(
                label: "TGZ",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarBz2:
            return Descriptor(
                label: "TBZ2",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarXz:
            return Descriptor(
                label: "TXZ",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .tarZst:
            return Descriptor(
                label: "TZST",
                colors: [Color(red: 0.92, green: 0.55, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.26)]
            )
        case .rar:
            return Descriptor(
                label: "RAR",
                colors: [Color(red: 0.84, green: 0.30, blue: 0.55), Color(red: 0.64, green: 0.35, blue: 0.92)]
            )
        case .dmg:
            return Descriptor(
                label: "DMG",
                colors: [Color(red: 0.36, green: 0.43, blue: 0.58), Color(red: 0.48, green: 0.55, blue: 0.72)]
            )
        case .iso:
            return Descriptor(
                label: "ISO",
                colors: [Color(red: 0.36, green: 0.43, blue: 0.58), Color(red: 0.48, green: 0.55, blue: 0.72)]
            )
        case .splitVolume:
            return Descriptor(
                label: "001",
                colors: [Color(red: 0.20, green: 0.62, blue: 0.68), Color(red: 0.32, green: 0.74, blue: 0.78)]
            )
        default:
            return Descriptor(
                label: format.rawValue.uppercased(),
                colors: [Color(red: 0.20, green: 0.62, blue: 0.68), Color(red: 0.32, green: 0.74, blue: 0.78)]
            )
        }
    }

    var body: some View {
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
                .mask {
                    FoldedCornerDocumentShape(cornerRadius: cornerRadius, foldSize: foldSize)
                }

            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 0, y: foldSize))
                path.addLine(to: CGPoint(x: foldSize, y: foldSize))
                path.closeSubpath()
            }
            .fill(Color.white.opacity(colorScheme == .dark ? 0.24 : 0.45))
            .frame(width: foldSize, height: foldSize)
        }
        .frame(width: width, height: height)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: size * 0.08, x: 0, y: size * 0.04)
        .accessibilityHidden(true)
    }
}

private struct FoldedCornerDocumentShape: Shape {
    let cornerRadius: CGFloat
    let foldSize: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(cornerRadius, min(rect.width, rect.height) * 0.25)
        let f = min(foldSize, min(rect.width, rect.height) * 0.35)

        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + f))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Quick Look Archive Card View

private struct QuickLookArchiveCardView: View {
    let previewID: UUID
    let state: ArchiveQuickLookPreviewState

    var body: some View {
        switch state {
        case .loaded(let summary):
            QuickLookLoadedArchiveView(summary: summary)
                .id(previewID)
        case .lockedHeaderEncrypted(let archiveName, let format, let archiveFileSize):
            QuickLookPlaceholderView(
                archiveName: archiveName,
                format: format,
                archiveFileSize: archiveFileSize,
                badgeIcon: "lock.fill",
                badgeTint: .orange,
                message: LocalizedStringKey("Encrypted Archive — Open in CrateLoom to unlock")
            )
        case .openInAppFallback(let archiveName, let format, let archiveFileSize, let reason):
            QuickLookPlaceholderView(
                archiveName: archiveName,
                format: format,
                archiveFileSize: archiveFileSize,
                badgeIcon: nil,
                badgeTint: nil,
                message: LocalizedStringKey(reason)
            )
        }
    }
}

private struct QuickLookLoadedArchiveView: View {
    let summary: ArchiveQuickLookSummary

    @State private var expandedPaths: Set<String> = []
    private let rootNodes: [QuickLookTreeNode]

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    init(summary: ArchiveQuickLookSummary) {
        self.summary = summary
        self.rootNodes = QuickLookTreeBuilder.build(from: summary.entries)
    }

    var body: some View {
        let visibleRows = QuickLookTreeBuilder.visibleRows(from: rootNodes, expandedPaths: expandedPaths)

        VStack(spacing: 0) {
            headerBar

            QuickLookTheme.dividerHairline
                .frame(height: 1)

            columnHeaderBar

            QuickLookTheme.dividerHairline
                .frame(height: 0.75)

            if visibleRows.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visibleRows) { row in
                            QuickLookTreeRowView(
                                row: row,
                                isExpanded: expandedPaths.contains(row.node.path),
                                formattedSize: row.node.isDirectory
                                    ? "—"
                                    : Self.byteFormatter.string(fromByteCount: Int64(clamping: row.node.uncompressedSize)),
                                onToggleExpand: {
                                    toggleExpansion(for: row.node)
                                }
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(QuickLookTheme.cardBackground)
            }

            QuickLookTheme.dividerHairline
                .frame(height: 0.75)

            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QuickLookTheme.cardBackground)
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            QuickLookFormatBadgeIcon(format: summary.format, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.archiveName)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(headerSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if summary.hasEncryptedEntries {
                        statusPill("Encrypted", systemImage: "lock.fill", color: .orange)
                    }
                    if summary.isPartialPreview {
                        statusPill("Partial", systemImage: "bolt.horizontal.fill", color: QuickLookTheme.brandPrimary)
                    }
                }
            }

            Spacer(minLength: 12)

            crateLoomPreviewBadge
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(QuickLookTheme.headerBackground)
    }

    private var columnHeaderBar: some View {
        HStack(spacing: 8) {
            Text("Name")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 40)

            Spacer(minLength: 8)

            Text("Size")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(QuickLookTheme.cardBackground)
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(QuickLookTheme.brandTint)
                    .frame(width: 44, height: 44)
                Image(systemName: "archivebox")
                    .font(.title3)
                    .foregroundStyle(QuickLookTheme.brandPrimary)
            }
            .accessibilityHidden(true)

            Text("This Archive contains no Entries.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QuickLookTheme.cardBackground)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text(footerText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(QuickLookTheme.headerBackground)
    }

    private var headerSubtitle: String {
        let formatLabel = displayFormatName(for: summary.format)
        let displaySize = summary.archiveFileSize ?? summary.compressedSize ?? summary.uncompressedSize
        let sizeText = Self.byteFormatter.string(fromByteCount: Int64(clamping: displaySize))
        return "\(formatLabel) · \(sizeText)"
    }

    private var footerText: String {
        let countLabel = summary.totalEntryCount == 1
            ? String(localized: "1 item")
            : String(localized: "\(summary.totalEntryCount) items")
        if summary.isPartialPreview {
            return String(localized: "\(countLabel) · Partial Read-Only Preview")
        }
        if summary.truncatedCount > 0 {
            return String(localized: "\(countLabel) · Showing first \(summary.entries.count) · Read-Only Preview")
        }
        return String(localized: "\(countLabel) · Read-Only Preview")
    }

    private func toggleExpansion(for node: QuickLookTreeNode) {
        guard node.isDirectory, node.hasChildren else { return }
        if expandedPaths.contains(node.path) {
            expandedPaths.remove(node.path)
        } else {
            expandedPaths.insert(node.path)
        }
    }

    private func statusPill(_ text: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.14), in: Capsule())
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}

private struct QuickLookTreeRowView: View {
    let row: QuickLookVisibleRow
    let isExpanded: Bool
    let formattedSize: String
    let onToggleExpand: () -> Void

    private var isExpandableFolder: Bool {
        row.node.isDirectory && row.node.hasChildren
    }

    var body: some View {
        HStack(spacing: 8) {
            if isExpandableFolder {
                Button(action: onToggleExpand) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            } else {
                Spacer()
                    .frame(width: 16)
            }

            Image(nsImage: QuickLookIconCache.shared.icon(for: row.node))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)

            Text(row.node.name)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if row.node.isEncrypted {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .accessibilityLabel(Text("Encrypted"))
            }

            Spacer(minLength: 10)

            Text(formattedSize)
                .font(.callout.monospacedDigit())
                .foregroundStyle(row.node.isDirectory ? .tertiary : .secondary)
        }
        .padding(.leading, 18 + CGFloat(min(row.depth, 10)) * 18)
        .padding(.trailing, 18)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture {
            if isExpandableFolder {
                onToggleExpand()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isExpandableFolder ? .isButton : [])
        .accessibilityValue(isExpandableFolder ? (isExpanded ? Text("Expanded") : Text("Collapsed")) : Text(""))
        .accessibilityAction {
            if isExpandableFolder {
                onToggleExpand()
            }
        }
    }
}

private struct QuickLookPlaceholderView: View {
    let archiveName: String
    let format: ArchiveFormat
    let archiveFileSize: UInt64?
    let badgeIcon: String?
    let badgeTint: Color?
    let message: LocalizedStringKey

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                crateLoomPreviewBadge
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            VStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    QuickLookFormatBadgeIcon(format: format, size: 60)

                    if let badgeIcon, let badgeTint {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(badgeTint, in: Circle())
                            .offset(x: 4, y: 4)
                            .accessibilityHidden(true)
                    }
                }

                VStack(spacing: 4) {
                    Text(archiveName)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            QuickLookTheme.dividerHairline
                .frame(height: 0.75)

            HStack {
                Text("Read-Only Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(QuickLookTheme.headerBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QuickLookTheme.cardBackground)
    }

    private var subtitle: String {
        let formatLabel = displayFormatName(for: format)
        if let archiveFileSize {
            let sizeText = Self.byteFormatter.string(fromByteCount: Int64(clamping: archiveFileSize))
            return "\(formatLabel) · \(sizeText)"
        }
        return formatLabel
    }
}

private var crateLoomPreviewBadge: some View {
    HStack(spacing: 8) {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(QuickLookTheme.brandGradient)
            Image(systemName: "archivebox.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 1) {
            Text("CrateLoom")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
            Text("Preview")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(QuickLookTheme.pillBackground, in: Capsule())
        }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text("CrateLoom Preview"))
}

private func displayFormatName(for format: ArchiveFormat) -> String {
    switch format {
    case .zip: return "ZIP"
    case .sevenZip: return "7-Zip"
    case .tar: return "TAR"
    case .tarGz: return "TAR.GZ"
    case .tarBz2: return "TAR.BZ2"
    case .tarXz: return "TAR.XZ"
    case .tarZst: return "TAR.ZST"
    case .rar: return "RAR"
    case .dmg: return "DMG"
    case .iso: return "ISO"
    case .splitVolume: return "Split Archive"
    default: return format.rawValue.uppercased()
    }
}
