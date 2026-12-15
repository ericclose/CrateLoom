import CrateLoomCore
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

        HStack(spacing: 12) {
            if !selectedItems.isEmpty {
                Text("\(selectedItems.count) of \(items.count) selected")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if isFiltered {
                Text("Showing \(items.count) of \(totalItemCount) \(totalItemCount == 1 ? "item" : "items")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("\(items.count) \(items.count == 1 ? "item" : "items") (\(folderCount) \(folderCount == 1 ? "folder" : "folders"), \(archiveCount) \(archiveCount == 1 ? "Archive" : "Archives"))")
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

            Text("Local Folder")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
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

        HStack(spacing: 12) {
            Text(entrySummary(overall: overallStatistics))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Divider().frame(height: 12)

            Text("Original: \(AppFormatters.formatBytes(activeStats.uncompressedSize))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Divider().frame(height: 12)

            Text(compressedSummary(stats: activeStats))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Divider().frame(height: 12)

            Text(statusBadge)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func entrySummary(overall: ArchiveStatistics) -> String {
        if !selection.isEmpty {
            return "\(selection.count) of \(overall.totalEntryCount) selected"
        }
        let entryWord = overall.totalEntryCount == 1 ? "Entry" : "Entries"
        let fileWord = overall.fileCount == 1 ? "file" : "files"
        let folderWord = overall.folderCount == 1 ? "folder" : "folders"
        return "\(overall.totalEntryCount) \(entryWord) (\(overall.fileCount) \(fileWord), \(overall.folderCount) \(folderWord))"
    }

    private func compressedSummary(stats: ArchiveStatistics) -> String {
        guard let compressed = stats.compressedSize else {
            return "Compressed: —"
        }
        let sizeText = AppFormatters.formatBytes(compressed)
        if let ratio = stats.compressionRatioPercentage {
            return "Compressed: \(sizeText) (\(ratio)%)"
        }
        return "Compressed: \(sizeText)"
    }

    private var statusBadge: String {
        var parts = [contents.format.rawValue.uppercased()]
        if contents.hasEncryptedEntries {
            parts.append(isSessionUnlocked ? "Encrypted (Unlocked)" : "Encrypted")
        }
        parts.append(contents.isEditable ? "Editable" : "Read-Only")
        return parts.joined(separator: " · ")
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
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                Button(action: onGoBack) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(!canGoBack)
                .help("Back (⌘[)")

                Button(action: onGoForward) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(!canGoForward)
                .help("Forward (⌘])")

                Button(action: onNavigateUp) {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(!canStepUp)
                .help("Go to Parent Folder (⌘↑)")
            }

            Divider()
                .frame(height: 14)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            let isCurrent = index == items.count - 1
                            Button {
                                if !isCurrent {
                                    onNavigate(item)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: iconName(for: item.kind))
                                        .font(.caption)
                                        .foregroundStyle(isCurrent ? .primary : .secondary)
                                    Text(item.title)
                                        .font(.caption.weight(isCurrent ? .semibold : .regular))
                                        .foregroundStyle(isCurrent ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    isCurrent ? Color.primary.opacity(0.08) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                            }
                            .buttonStyle(.plain)
                            .id(item.id)
                        }
                    }
                }
                .onChange(of: items.last?.id) { _, newID in
                    guard let newID else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(newID, anchor: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func iconName(for kind: UnifiedBreadcrumbItem.Kind) -> String {
        switch kind {
        case .root: return "internaldrive"
        case .home: return "house"
        case .folder: return "folder"
        case .archive: return "archivebox"
        }
    }
}
