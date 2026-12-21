import Cocoa
import CrateLoomCore
import CrateLoomUI
import Quartz
import SwiftUI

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

            CrateLoomTheme.dividerHairline
                .frame(height: 1)

            columnHeaderBar

            CrateLoomTheme.dividerHairline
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
                .background(CrateLoomTheme.cardBackground)
            }

            CrateLoomTheme.dividerHairline
                .frame(height: 0.75)

            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CrateLoomTheme.cardBackground)
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            ArchiveFormatBadgeIcon(format: summary.format, size: 46)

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
                        StatusPillBadge(
                            String(localized: "Encrypted"),
                            systemImage: "lock.fill",
                            color: .orange
                        )
                    }
                    if summary.isPartialPreview {
                        StatusPillBadge(
                            String(localized: "Partial"),
                            systemImage: "bolt.horizontal.fill",
                            color: CrateLoomTheme.brandPrimary
                        )
                    }
                }
            }

            Spacer(minLength: 12)

            crateLoomPreviewBadge
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(CrateLoomTheme.canvasBackground)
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
        .background(CrateLoomTheme.cardBackground)
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(CrateLoomTheme.brandTint)
                    .frame(width: 44, height: 44)
                Image(systemName: "archivebox")
                    .font(.title3)
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
            }
            .accessibilityHidden(true)

            Text("This Archive contains no Entries.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CrateLoomTheme.cardBackground)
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
        .background(CrateLoomTheme.canvasBackground)
    }

    private var headerSubtitle: String {
        let formatLabel = displayFormatName(for: summary.format)
        let displaySize = summary.archiveFileSize ?? summary.compressedSize ?? summary.uncompressedSize
        let sizeText = Self.byteFormatter.string(fromByteCount: Int64(clamping: displaySize))
        return "\(formatLabel) · \(sizeText)"
    }

    private var footerText: String {
        let countLabel = summary.totalEntryCount == 1
            ? String(localized: "1 Entry")
            : String(localized: "\(summary.totalEntryCount) Entries")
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

            Image(nsImage: SystemFileIconCache.shared.icon(forName: row.node.name, isDirectory: row.node.isDirectory))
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
                    ArchiveFormatBadgeIcon(format: format, size: 60)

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

            CrateLoomTheme.dividerHairline
                .frame(height: 0.75)

            HStack {
                Text("Read-Only Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(CrateLoomTheme.canvasBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CrateLoomTheme.cardBackground)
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
                .fill(CrateLoomTheme.brandGradient)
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
                .background(CrateLoomTheme.floatingDockSurface, in: Capsule())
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
