import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct LocalStatusBar: View {
    let items: [LocalFileItem]
    let totalItemCount: Int
    let isFiltered: Bool
    let selection: Set<LocalFileItem.ID>

    var body: some View {
        let selectedItems = items.filter { selection.contains($0.id) }
        let activeItems = selectedItems.isEmpty ? items : selectedItems
        let totalSize = activeItems.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
        let archiveCount = items.filter(\.isArchive).count
        let folderCount = items.filter(\.isDirectory).count

        HStack(spacing: 10) {
            if !selectedItems.isEmpty {
                Text("\(selectedItems.count) of \(items.count) selected")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if isFiltered {
                Text("Showing \(items.count) of \(totalItemCount) items")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("\(items.count) items (\(folderCount) folders, \(archiveCount) Archives)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Divider().frame(height: 12)

            Text("Size: \(AppFormatters.formatBytes(totalSize))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            StatusPillBadge(
                String(localized: "Local Folder"),
                systemImage: "folder",
                color: .secondary
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(.bar)
    }
}

struct ArchiveStatusBar: View {
    let contents: ArchiveContents
    let overallStatistics: ArchiveStatistics
    let selection: Set<ArchiveEntry.ID>
    let isSessionUnlocked: Bool

    var body: some View {
        let activeStats = selection.isEmpty ? overallStatistics : contents.selectionStatistics(for: selection)

        HStack(spacing: 8) {
            Text(entrySummary(overall: overallStatistics))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)

            Divider().frame(height: 12)

            Text("Original: \(AppFormatters.formatBytes(activeStats.uncompressedSize))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)

            Divider().frame(height: 12)

            Text(compressedSummary(stats: activeStats))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                StatusPillBadge(
                    contents.format.rawValue.uppercased(),
                    color: CrateLoomTheme.brandPrimary,
                    isMonospaced: true
                )

                if contents.hasEncryptedEntries {
                    StatusPillBadge(
                        isSessionUnlocked
                            ? String(localized: "Unlocked")
                            : String(localized: "Encrypted"),
                        systemImage: isSessionUnlocked ? "lock.open.fill" : "lock.fill",
                        color: isSessionUnlocked ? .green : .orange
                    )
                }

                StatusPillBadge(
                    contents.isEditable
                        ? String(localized: "Editable")
                        : String(localized: "Read-Only"),
                    color: contents.isEditable ? .secondary : .orange
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private func entrySummary(overall: ArchiveStatistics) -> String {
        if !selection.isEmpty {
            return String(localized: "\(selection.count) of \(overall.totalEntryCount) selected")
        }
        return String(localized: "\(overall.totalEntryCount) Entries (\(overall.fileCount) files, \(overall.folderCount) folders)")
    }

    private func compressedSummary(stats: ArchiveStatistics) -> String {
        guard let compressed = stats.compressedSize else {
            return String(localized: "Compressed: —")
        }
        let sizeText = AppFormatters.formatBytes(compressed)
        if let ratio = stats.compressionRatioPercentage {
            return String(localized: "Compressed: \(sizeText) (\(ratio)%)")
        }
        return String(localized: "Compressed: \(sizeText)")
    }
}

struct UnifiedBreadcrumbBar: View {
    let items: [UnifiedBreadcrumbItem]
    let canGoBack: Bool
    let canGoForward: Bool
    let canStepUp: Bool
    let onGoBack: () -> Void
    let onGoForward: () -> Void
    let onNavigate: (UnifiedBreadcrumbItem) -> Void
    let onNavigateUp: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    BreadcrumbNavButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        help: "Back (⌘[)",
                        isDisabled: !canGoBack,
                        action: onGoBack
                    )
                    BreadcrumbNavButton(
                        systemImage: "chevron.right",
                        accessibilityLabel: "Forward",
                        help: "Forward (⌘])",
                        isDisabled: !canGoForward,
                        action: onGoForward
                    )
                    BreadcrumbNavButton(
                        systemImage: "chevron.up",
                        accessibilityLabel: "Go to Parent Folder",
                        help: "Go to Parent Folder (⌘↑)",
                        isDisabled: !canStepUp,
                        action: onNavigateUp
                    )
                }

                Rectangle()
                    .fill(CrateLoomTheme.dividerHairline)
                    .frame(width: 1, height: 14)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 1)
                                }

                                let isCurrent = index == items.count - 1
                                BreadcrumbSegmentButton(
                                    item: item,
                                    isCurrent: isCurrent,
                                    onNavigate: {
                                        if !isCurrent {
                                            onNavigate(item)
                                        }
                                    },
                                    onCopyPath: {
                                        copyPathToPasteboard(Self.copyablePath(for: item))
                                    },
                                    onRevealInFinder: {
                                        NSWorkspace.shared.activateFileViewerSelecting([Self.revealableURL(for: item)])
                                    }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .onChange(of: items.last?.id) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(newID, anchor: .trailing)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(CrateLoomTheme.cardBackground)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
            )
            .shadow(color: CrateLoomTheme.cardShadowColor, radius: 4, x: 0, y: 1.5)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CrateLoomTheme.canvasBackground)
        .contextMenu {
            if let currentItem = items.last {
                Button("Copy Path") {
                    copyPathToPasteboard(Self.copyablePath(for: currentItem))
                }
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Self.revealableURL(for: currentItem)])
                }
            }
        }
    }

    static func copyablePath(for item: UnifiedBreadcrumbItem) -> String {
        switch item.location {
        case .localDirectory(let url):
            return url.path
        case .archive(let archiveURL, let directoryPath):
            return directoryPath.isEmpty ? archiveURL.path : "\(archiveURL.path)/\(directoryPath)"
        }
    }

    static func revealableURL(for item: UnifiedBreadcrumbItem) -> URL {
        switch item.location {
        case .localDirectory(let url):
            return url
        case .archive(let archiveURL, _):
            return archiveURL
        }
    }

    private func copyPathToPasteboard(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }
}

private struct BreadcrumbNavButton: View {
    let systemImage: String
    let accessibilityLabel: LocalizedStringKey
    let help: LocalizedStringKey
    let isDisabled: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .frame(width: 24, height: 22)
                .background(
                    Circle()
                        .fill(isHovered && !isDisabled ? Color.primary.opacity(0.08) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .foregroundStyle(isDisabled ? .tertiary : .secondary)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel(accessibilityLabel)
        .help(help)
    }
}

private struct BreadcrumbSegmentButton: View {
    let item: UnifiedBreadcrumbItem
    let isCurrent: Bool
    let onNavigate: () -> Void
    let onCopyPath: () -> Void
    let onRevealInFinder: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onNavigate) {
            HStack(spacing: 4) {
                Image(systemName: iconName(for: item.kind))
                    .font(.caption)
                    .foregroundStyle(iconColor)
                Text(item.title)
                    .font(.caption.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                backgroundFill,
                in: Capsule(style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("Copy Path", action: onCopyPath)
            Button("Reveal in Finder", action: onRevealInFinder)
        }
    }

    private var iconColor: Color {
        if item.kind == .archive {
            return CrateLoomTheme.brandPrimary
        }
        return isCurrent ? .primary : .secondary
    }

    private var backgroundFill: Color {
        if isCurrent {
            return item.kind == .archive ? CrateLoomTheme.brandTint : CrateLoomTheme.subtleSurface
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.clear
    }

    private func iconName(for kind: UnifiedBreadcrumbItem.Kind) -> String {
        switch kind {
        case .root: return "internaldrive"
        case .home: return "house.fill"
        case .folder: return "folder.fill"
        case .archive: return "archivebox.fill"
        }
    }
}
