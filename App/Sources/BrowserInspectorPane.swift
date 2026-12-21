import AppKit
import CrateLoomCore
import CrateLoomUI
import os
import QuickLookThumbnailing
import SwiftUI

/// Collapsible right-hand Inspector Pane (`⌥⌘I`) with a single detail card on a
/// tinted trailing pane. Displays custom format badges or thumbnails, capability pills,
/// a divider-separated metadata table, and secondary actions.
struct BrowserInspectorPane: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let localItems: [LocalFileItem]
    let selectedLocalItems: [LocalFileItem]
    let selectedArchiveEntries: [ArchiveEntry]

    private struct InspectorPill: Identifiable {
        let id: String
        let text: String
        let systemImage: String?
        let color: Color
    }

    private var headerTitle: LocalizedStringKey {
        if viewModel.contents != nil {
            if selectedArchiveEntries.isEmpty {
                return "Archive Details"
            } else if selectedArchiveEntries.count == 1 {
                return "Entry Details"
            } else {
                return "Selection Details"
            }
        } else {
            if selectedLocalItems.isEmpty {
                return "Folder Details"
            } else if selectedLocalItems.count == 1 {
                return "Item Details"
            } else {
                return "Selection Details"
            }
        }
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusSheetCard, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            Text(headerTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let contents = viewModel.contents {
                        archiveInspectorContent(contents: contents)
                    } else {
                        localInspectorContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(cardShape.fill(CrateLoomTheme.cardBackground))
            .clipShape(cardShape)
            .overlay(cardShape.strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75))
            .shadow(color: CrateLoomTheme.cardShadowColor, radius: 6, x: 0, y: 2)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CrateLoomTheme.tintedSidebarSurface)
        .accessibilityIdentifier(AccessibilityID.inspectorPane)
    }

    // MARK: - Local Mode Inspector

    @ViewBuilder
    private var localInspectorContent: some View {
        if selectedLocalItems.isEmpty {
            localEmptySelectionView
        } else if selectedLocalItems.count == 1, let item = selectedLocalItems.first {
            localSingleItemView(item)
        } else {
            localMultiSelectionView(selectedLocalItems)
        }
    }

    private var localEmptySelectionView: some View {
        let folderCount = localItems.filter(\.isDirectory).count
        let archiveCount = localItems.filter(\.isArchive).count
        let totalSize = localItems.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
        let folderURL = viewModel.navigator.location.localDirectoryURL ?? viewModel.navigator.homeDirectory

        return VStack(alignment: .leading, spacing: 18) {
            heroVisualContainer {
                SystemFileIconView(
                    image: NSWorkspace.shared.icon(for: .folder),
                    isArchive: false,
                    size: 72
                )
            }

            inspectorHeaderBlock(
                title: folderURL.lastPathComponent.isEmpty ? "/" : folderURL.lastPathComponent,
                subtitle: String(localized: "Local Folder")
            )

            inspectorMetadataTable {
                InspectorMetadataRow(label: "Items", value: "\(localItems.count)", monospaced: true)
                inspectorDivider
                InspectorMetadataRow(label: "Folders", value: "\(folderCount)", monospaced: true)
                inspectorDivider
                InspectorMetadataRow(label: "Archives", value: "\(archiveCount)", monospaced: true)
                inspectorDivider
                InspectorMetadataRow(label: "Total Size", value: AppFormatters.formatBytes(totalSize), monospaced: true)
            }
        }
    }

    private func localSingleItemView(_ item: LocalFileItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            heroVisualContainer {
                if let format = item.archiveFormat {
                    ArchiveFormatBadgeIcon(format: format, size: 84)
                } else {
                    LocalThumbnailView(item: item)
                }
            }

            inspectorHeaderBlock(
                title: item.name,
                subtitle: item.archiveFormat.map(Self.formatSubtitle) ?? item.kindDescription,
                pills: item.archiveFormat.map { format in
                    [
                        InspectorPill(
                            id: "mode",
                            text: format.isEditable ? String(localized: "Editable") : String(localized: "Read-Only"),
                            systemImage: format.isEditable ? nil : "lock.fill",
                            color: format.isEditable ? CrateLoomTheme.brandPrimary : .orange
                        ),
                    ]
                } ?? []
            )

            inspectorMetadataTable {
                InspectorMetadataRow(label: "Kind", value: item.kindDescription)
                inspectorDivider
                InspectorMetadataRow(
                    label: "Size",
                    value: item.fileSize.map { AppFormatters.formatBytes($0) } ?? "—",
                    monospaced: true
                )
                inspectorDivider
                InspectorMetadataRow(
                    label: "Modified",
                    value: MetadataFormatters.modifiedDateText(item.modifiedDate),
                    monospaced: true
                )
                inspectorDivider
                inspectorPathRow(item.url.path)
            }

            inspectorSecondaryActions {
                if item.isRegularFile {
                    Button {
                        ChecksumWindowController.shared.present(urls: [item.url], algorithm: .all)
                    } label: {
                        Label("Checksum", systemImage: "number")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
            }
        }
    }

    private func localMultiSelectionView(_ items: [LocalFileItem]) -> some View {
        let totalSize = items.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
        let folderCount = items.filter(\.isDirectory).count
        let archiveCount = items.filter(\.isArchive).count
        let regularFiles = items.filter(\.isRegularFile)

        return VStack(alignment: .leading, spacing: 18) {
            heroVisualContainer {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
                    .accessibilityHidden(true)
            }

            inspectorHeaderBlock(
                title: String(localized: "\(items.count) items selected"),
                subtitle: AppFormatters.formatBytes(totalSize)
            )

            inspectorMetadataTable {
                InspectorMetadataRow(label: "Total Size", value: AppFormatters.formatBytes(totalSize), monospaced: true)
                inspectorDivider
                InspectorMetadataRow(label: "Folders", value: "\(folderCount)", monospaced: true)
                inspectorDivider
                InspectorMetadataRow(label: "Archives", value: "\(archiveCount)", monospaced: true)
            }

            inspectorSecondaryActions {
                if !regularFiles.isEmpty {
                    Button {
                        ChecksumWindowController.shared.present(
                            urls: regularFiles.map(\.url),
                            algorithm: .all
                        )
                    } label: {
                        Label("Checksum", systemImage: "number")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url))
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
            }
        }
    }

    // MARK: - Archive Mode Inspector

    @ViewBuilder
    private func archiveInspectorContent(contents: ArchiveContents) -> some View {
        if selectedArchiveEntries.isEmpty {
            archiveOverviewView(contents: contents)
        } else if selectedArchiveEntries.count == 1, let entry = selectedArchiveEntries.first {
            archiveSingleEntryView(entry, contents: contents)
        } else {
            archiveMultiSelectionView(selectedArchiveEntries, contents: contents)
        }
    }

    private func archiveOverviewView(contents: ArchiveContents) -> some View {
        let stats = viewModel.overallStatistics ?? contents.overallStatistics()
        let archiveFileSize = viewModel.archiveFileSize
        let modifiedDate = viewModel.archiveModifiedDate

        var pills: [InspectorPill] = [
            InspectorPill(
                id: "mode",
                text: contents.isEditable ? String(localized: "Editable") : String(localized: "Read-Only"),
                systemImage: contents.isEditable ? nil : "lock.fill",
                color: contents.isEditable ? CrateLoomTheme.brandPrimary : .orange
            ),
        ]
        if contents.hasEncryptedEntries {
            pills.append(
                InspectorPill(
                    id: "encryption",
                    text: viewModel.isSessionUnlocked
                        ? String(localized: "Unlocked")
                        : String(localized: "Encrypted"),
                    systemImage: viewModel.isSessionUnlocked ? "lock.open.fill" : "lock.fill",
                    color: viewModel.isSessionUnlocked ? .green : .orange
                )
            )
        }

        return VStack(alignment: .leading, spacing: 18) {
            heroVisualContainer {
                ArchiveFormatBadgeIcon(format: contents.format, size: 84)
            }

            inspectorHeaderBlock(
                title: contents.url.lastPathComponent,
                subtitle: Self.formatSubtitle(for: contents.format),
                pills: pills
            )

            inspectorMetadataTable {
                InspectorMetadataRow(
                    label: "Size",
                    value: archiveFileSize.map { AppFormatters.formatBytes($0) }
                        ?? stats.compressedSize.map { AppFormatters.formatBytes($0) }
                        ?? "—",
                    monospaced: true
                )
                inspectorDivider
                InspectorMetadataRow(
                    label: "Original Size",
                    value: AppFormatters.formatBytes(stats.uncompressedSize),
                    monospaced: true
                )
                if let ratio = stats.compressionRatioPercentage {
                    inspectorDivider
                    InspectorMetadataRow(label: "Ratio", value: "\(ratio)%", monospaced: true)
                }
                inspectorDivider
                InspectorMetadataRow(
                    label: "Entries",
                    value: "\(stats.totalEntryCount) (\(stats.fileCount) / \(stats.folderCount))",
                    monospaced: true
                )
                inspectorDivider
                InspectorMetadataRow(
                    label: "Encryption",
                    value: contents.hasEncryptedEntries
                        ? (viewModel.isSessionUnlocked ? String(localized: "Yes (Unlocked)") : String(localized: "Yes"))
                        : String(localized: "No")
                )
                if let modifiedDate {
                    inspectorDivider
                    InspectorMetadataRow(
                        label: "Modified",
                        value: MetadataFormatters.modifiedDateText(modifiedDate),
                        monospaced: true
                    )
                }
            }

            inspectorSecondaryActions {
                Button {
                    ChecksumWindowController.shared.present(urls: [contents.url], algorithm: .all)
                } label: {
                    Label("Checksum", systemImage: "number")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
            }
        }
    }

    private func archiveSingleEntryView(_ entry: ArchiveEntry, contents: ArchiveContents) -> some View {
        let nestedFormat = entry.isNestedArchive
            ? ArchiveFormat.detect(from: URL(fileURLWithPath: entry.name))
            : nil
        let ratioText: String? = entry.isDirectory
            ? nil
            : MetadataFormatters.ratioPercentage(
                compressed: entry.compressedSize,
                uncompressed: entry.uncompressedSize
            ).map { "\($0)%" }

        return VStack(alignment: .leading, spacing: 18) {
            heroVisualContainer {
                if let nestedFormat {
                    ArchiveFormatBadgeIcon(format: nestedFormat, size: 84)
                } else if entry.isDirectory {
                    SystemFileIconView(
                        image: SystemFileIconCache.shared.icon(for: entry),
                        isArchive: false,
                        size: 72
                    )
                } else {
                    ArchiveEntryThumbnailView(
                        archiveURL: contents.url,
                        entry: entry,
                        viewModel: viewModel
                    )
                }
            }

            inspectorHeaderBlock(
                title: entry.name,
                subtitle: entry.isDirectory
                    ? String(localized: "Folder")
                    : (nestedFormat.map(Self.formatSubtitle) ?? Self.entryKindSubtitle(for: entry)),
                pills: entry.isEncrypted ? [
                    InspectorPill(
                        id: "encryption",
                        text: viewModel.isSessionUnlocked
                            ? String(localized: "Unlocked")
                            : String(localized: "Encrypted"),
                        systemImage: viewModel.isSessionUnlocked ? "lock.open.fill" : "lock.fill",
                        color: viewModel.isSessionUnlocked ? .green : .orange
                    ),
                ] : []
            )

            inspectorMetadataTable {
                InspectorMetadataRow(
                    label: "Original Size",
                    value: entry.isDirectory ? "—" : AppFormatters.formatBytes(entry.uncompressedSize),
                    monospaced: true
                )
                inspectorDivider
                InspectorMetadataRow(
                    label: "Compressed Size",
                    value: entry.isDirectory ? "—" : (entry.compressedSize.map { AppFormatters.formatBytes($0) } ?? "—"),
                    monospaced: true
                )
                if let ratioText {
                    inspectorDivider
                    InspectorMetadataRow(label: "Ratio", value: ratioText, monospaced: true)
                }
                inspectorDivider
                InspectorMetadataRow(
                    label: "Encryption",
                    value: entry.isEncrypted
                        ? (viewModel.isSessionUnlocked ? String(localized: "Yes (Unlocked)") : String(localized: "Yes"))
                        : String(localized: "No")
                )
                inspectorDivider
                InspectorMetadataRow(
                    label: "Modified",
                    value: MetadataFormatters.modifiedDateText(entry.modifiedDate),
                    monospaced: true
                )
                inspectorDivider
                inspectorPathRow(entry.path)
            }

            if contents.isEditable && !entry.isDirectory {
                inspectorSecondaryActions {
                    Button {
                        Task { await viewModel.openEntryForEditing(entry) }
                    } label: {
                        Label("Edit in Default App", systemImage: "pencil")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                    .disabled(viewModel.isBusy)
                }
            }
        }
    }

    private func archiveMultiSelectionView(_ entries: [ArchiveEntry], contents: ArchiveContents) -> some View {
        let stats = contents.selectionStatistics(for: Set(entries.map(\.id)))

        return VStack(alignment: .leading, spacing: 18) {
            heroVisualContainer {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
                    .accessibilityHidden(true)
            }

            inspectorHeaderBlock(
                title: String(localized: "\(entries.count) Entries selected"),
                subtitle: AppFormatters.formatBytes(stats.uncompressedSize)
            )

            inspectorMetadataTable {
                InspectorMetadataRow(label: "Files", value: "\(stats.fileCount)", monospaced: true)
                inspectorDivider
                InspectorMetadataRow(label: "Folders", value: "\(stats.folderCount)", monospaced: true)
                inspectorDivider
                InspectorMetadataRow(
                    label: "Original Size",
                    value: AppFormatters.formatBytes(stats.uncompressedSize),
                    monospaced: true
                )
                inspectorDivider
                InspectorMetadataRow(
                    label: "Compressed Size",
                    value: stats.compressedSize.map { AppFormatters.formatBytes($0) } ?? "—",
                    monospaced: true
                )
            }
        }
    }

    // MARK: - Single-Card Building Blocks

    private func heroVisualContainer<Visual: View>(@ViewBuilder visual: () -> Visual) -> some View {
        HStack {
            Spacer(minLength: 0)
            visual()
            Spacer(minLength: 0)
        }
        .frame(minHeight: 108)
        .padding(.top, 4)
    }

    private func inspectorHeaderBlock(
        title: String,
        subtitle: String,
        pills: [InspectorPill] = []
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if !pills.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ForEach(pills) { pill in
                            StatusPillBadge(pill.text, systemImage: pill.systemImage, color: pill.color)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(pills) { pill in
                            StatusPillBadge(pill.text, systemImage: pill.systemImage, color: pill.color)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inspectorMetadataTable<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            rows()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inspectorDivider: some View {
        Rectangle()
            .fill(CrateLoomTheme.dividerHairline)
            .frame(height: 0.75)
    }

    private func inspectorSecondaryActions<Actions: View>(@ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 8) {
            inspectorDivider
                .padding(.bottom, 4)
            actions()
        }
        .frame(maxWidth: .infinity)
    }

    private func inspectorPathRow(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Path")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    MetadataFormatters.copyToPasteboard(path)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Copy Path")
                .help("Copy Path")
            }
            Text(path)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(3)
                .truncationMode(.middle)
        }
    }

    private static func formatSubtitle(for format: ArchiveFormat) -> String {
        switch format {
        case .zip: return String(localized: "ZIP Archive")
        case .sevenZip: return String(localized: "7-Zip Archive")
        case .tar: return String(localized: "TAR Archive")
        case .tarGz: return String(localized: "TAR.GZ Archive")
        case .tarBz2: return String(localized: "TAR.BZ2 Archive")
        case .tarXz: return String(localized: "TAR.XZ Archive")
        case .tarZst: return String(localized: "TAR.ZST Archive")
        case .rar: return String(localized: "RAR Archive")
        case .dmg: return String(localized: "Disk Image (DMG)")
        case .iso: return String(localized: "ISO Disc Image")
        case .splitVolume: return String(localized: "Split Archive")
        default: return String(localized: "\(format.rawValue.uppercased()) Archive")
        }
    }

    private static func entryKindSubtitle(for entry: ArchiveEntry) -> String {
        let ext = (entry.name as NSString).pathExtension
        guard !ext.isEmpty else { return String(localized: "Document") }
        return String(localized: "\(ext.uppercased()) File")
    }
}

/// Shared cancellable `QuickLookThumbnailing` helper used by both local-file and archive-entry thumbnails.
private enum QuickLookThumbnailLoader {
    private final class ThumbnailRequestBox: @unchecked Sendable {
        private struct State {
            var completed = false
            var result: CGImage?
            var continuation: CheckedContinuation<CGImage?, Never>?
        }

        let request: QLThumbnailGenerator.Request
        private let lock = OSAllocatedUnfairLock<State>(initialState: State())

        init(request: QLThumbnailGenerator.Request) {
            self.request = request
        }

        func install(_ continuation: CheckedContinuation<CGImage?, Never>) {
            let immediateResult: (Bool, CGImage?) = lock.withLock { state in
                if state.completed {
                    return (true, state.result)
                }
                state.continuation = continuation
                return (false, nil)
            }
            if immediateResult.0 {
                continuation.resume(returning: immediateResult.1)
            }
        }

        func finish(with image: CGImage?) {
            let continuation: CheckedContinuation<CGImage?, Never>? = lock.withLock { state in
                guard !state.completed else { return nil }
                state.completed = true
                state.result = image
                let stored = state.continuation
                state.continuation = nil
                return stored
            }
            continuation?.resume(returning: image)
        }

        func cancel() {
            QLThumbnailGenerator.shared.cancel(request)
            finish(with: nil)
        }
    }

    static func generate(for fileURL: URL, displayScale: CGFloat) async -> NSImage? {
        let scale = max(1.0, displayScale)
        let request = QLThumbnailGenerator.Request(
            fileAt: fileURL,
            size: CGSize(width: 240, height: 160),
            scale: scale,
            representationTypes: .thumbnail
        )
        let box = ThumbnailRequestBox(request: request)
        let cgImage: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.install(continuation)
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                    box.finish(with: rep?.cgImage)
                }
            }
        } onCancel: {
            box.cancel()
        }
        guard !Task.isCancelled, let cgImage else { return nil }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        )
    }
}

/// Asynchronously generates a native macOS thumbnail via `QuickLookThumbnailing` for a local file,
/// cancelling superseded requests cleanly and falling back to the cached system file icon.
private struct LocalThumbnailView: View {
    let item: LocalFileItem
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnailImage: NSImage?

    var body: some View {
        Group {
            if let thumbnailImage {
                InspectorThumbnailImageView(image: thumbnailImage)
            } else {
                LocalSystemFileIconView(item: item, size: 72)
            }
        }
        .task(id: item.url) {
            thumbnailImage = nil
            guard !item.isDirectory && !item.isArchive else { return }
            thumbnailImage = await QuickLookThumbnailLoader.generate(
                for: item.url,
                displayScale: displayScale
            )
        }
    }
}

/// Asynchronously loads a preview thumbnail for a media/document Archive Entry using `PreviewCache`
/// (extracting lightweight eligible entries on demand) and falls back to the cached system file icon.
private struct ArchiveEntryThumbnailView: View {
    private struct TaskKey: Equatable {
        let archiveURL: URL
        let entryID: ArchiveEntry.ID
        let isUnlocked: Bool
    }

    let archiveURL: URL
    let entry: ArchiveEntry
    let viewModel: ArchiveBrowserViewModel
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnailImage: NSImage?

    var body: some View {
        Group {
            if let thumbnailImage {
                InspectorThumbnailImageView(image: thumbnailImage)
            } else {
                SystemFileIconView(
                    image: SystemFileIconCache.shared.icon(for: entry),
                    isArchive: false,
                    size: 72
                )
            }
        }
        .task(id: TaskKey(
            archiveURL: archiveURL,
            entryID: entry.id,
            isUnlocked: viewModel.isSessionUnlocked
        )) {
            thumbnailImage = nil
            guard let localURL = await viewModel.inspectorThumbnailURL(for: entry),
                  !Task.isCancelled else {
                return
            }
            thumbnailImage = await QuickLookThumbnailLoader.generate(
                for: localURL,
                displayScale: displayScale
            )
        }
    }
}

private struct InspectorThumbnailImageView: View {
    let image: NSImage

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: 210, maxHeight: 132)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
            .accessibilityHidden(true)
    }
}
