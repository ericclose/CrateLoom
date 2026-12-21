import AppKit
import CrateLoomCore
import CrateLoomUI
import os
import QuickLookThumbnailing
import SwiftUI

/// Collapsible right-hand Inspector Pane (`⌥⌘I`) with a single detail card on a
/// tinted trailing pane. Thin declarative SwiftUI adapter rendering `BrowserInspectorModel`.
struct BrowserInspectorPane: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let localItems: [LocalFileItem]
    let selectedLocalItems: [LocalFileItem]
    let selectedArchiveEntries: [ArchiveEntry]

    private var snapshot: BrowserInspectorSnapshot {
        let folderURL = viewModel.navigator.location.localDirectoryURL ?? viewModel.navigator.homeDirectory
        return BrowserInspectorModel.snapshot(
            folderURL: folderURL,
            localItems: localItems,
            selectedLocalItems: selectedLocalItems,
            archiveContents: viewModel.contents,
            selectedArchiveEntries: selectedArchiveEntries,
            overallStatistics: viewModel.overallStatistics,
            archiveFileSize: viewModel.archiveFileSize,
            archiveModifiedDate: viewModel.archiveModifiedDate,
            isSessionUnlocked: viewModel.isSessionUnlocked
        )
    }

    var body: some View {
        let current = snapshot
        let cardShape = RoundedRectangle(cornerRadius: CrateLoomTheme.cornerRadiusSheetCard, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            Text(headerTitle(for: current.header))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroVisualContainer {
                        heroView(for: current.hero)
                    }

                    inspectorHeaderBlock(
                        title: titleText(for: current.title),
                        subtitle: subtitleText(for: current.subtitle),
                        pills: current.pills
                    )

                    inspectorMetadataTable(fields: current.fields)

                    if !current.actions.isEmpty {
                        inspectorSecondaryActions(actions: current.actions)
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

    // MARK: - Snapshot Rendering Adapters

    private func headerTitle(for header: InspectorHeaderKind) -> LocalizedStringKey {
        switch header {
        case .folderDetails: return "Folder Details"
        case .itemDetails: return "Item Details"
        case .selectionDetails: return "Selection Details"
        case .archiveDetails: return "Archive Details"
        case .entryDetails: return "Entry Details"
        }
    }

    @ViewBuilder
    private func heroView(for hero: InspectorHeroVisual) -> some View {
        switch hero {
        case .localFolder:
            SystemFileIconView(
                image: NSWorkspace.shared.icon(for: .folder),
                isArchive: false,
                size: 72
            )
        case .archiveFormat(let format):
            ArchiveFormatBadgeIcon(format: format, size: 84)
        case .localThumbnail(let item):
            LocalThumbnailView(item: item)
        case .multiSelection:
            Image(systemName: "doc.on.doc.fill")
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(CrateLoomTheme.brandPrimary)
                .accessibilityHidden(true)
        case .archiveDirectory(let entry):
            SystemFileIconView(
                image: SystemFileIconCache.shared.icon(for: entry),
                isArchive: false,
                size: 72
            )
        case .archiveEntryThumbnail(let archiveURL, let entry):
            ArchiveEntryThumbnailView(
                archiveURL: archiveURL,
                entry: entry,
                viewModel: viewModel
            )
        }
    }

    private func titleText(for title: InspectorTitle) -> String {
        switch title {
        case .literal(let text):
            return text
        case .localMultiSelection(let count):
            return String(localized: "\(count) items selected")
        case .archiveMultiSelection(let count):
            return String(localized: "\(count) Entries selected")
        }
    }

    private func subtitleText(for subtitle: InspectorSubtitle) -> String {
        switch subtitle {
        case .localFolder:
            return String(localized: "Local Folder")
        case .archiveFormat(let format):
            return MetadataFormatters.formatSubtitle(for: format)
        case .kindDescription(let kind):
            return kind
        case .folder:
            return String(localized: "Folder")
        case .fileExtension(let ext):
            return String(localized: "\(ext) File")
        case .document:
            return String(localized: "Document")
        case .byteCount(let bytes):
            return AppFormatters.formatBytes(bytes)
        }
    }

    private func inspectorMetadataTable(fields: [InspectorMetadataField]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                if index > 0 {
                    inspectorDivider
                }
                fieldRow(for: field)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func fieldRow(for field: InspectorMetadataField) -> some View {
        switch field {
        case .items(let count):
            InspectorMetadataRow(label: "Items", value: "\(count)", monospaced: true)
        case .folders(let count):
            InspectorMetadataRow(label: "Folders", value: "\(count)", monospaced: true)
        case .archives(let count):
            InspectorMetadataRow(label: "Archives", value: "\(count)", monospaced: true)
        case .files(let count):
            InspectorMetadataRow(label: "Files", value: "\(count)", monospaced: true)
        case .totalSize(let bytes):
            InspectorMetadataRow(label: "Total Size", value: AppFormatters.formatBytes(bytes), monospaced: true)
        case .kind(let kind):
            InspectorMetadataRow(label: "Kind", value: kind)
        case .size(let bytes):
            InspectorMetadataRow(
                label: "Size",
                value: bytes.map { AppFormatters.formatBytes($0) } ?? "—",
                monospaced: true
            )
        case .originalSize(let bytes):
            InspectorMetadataRow(
                label: "Original Size",
                value: bytes.map { AppFormatters.formatBytes($0) } ?? "—",
                monospaced: true
            )
        case .compressedSize(let bytes):
            InspectorMetadataRow(
                label: "Compressed Size",
                value: bytes.map { AppFormatters.formatBytes($0) } ?? "—",
                monospaced: true
            )
        case .ratioPercentage(let ratio):
            InspectorMetadataRow(label: "Ratio", value: "\(ratio)%", monospaced: true)
        case .entries(let total, let files, let folders):
            InspectorMetadataRow(label: "Entries", value: "\(total) (\(files) / \(folders))", monospaced: true)
        case .encryption(let isEncrypted, let isUnlocked):
            InspectorMetadataRow(
                label: "Encryption",
                value: isEncrypted
                    ? (isUnlocked == true ? String(localized: "Yes (Unlocked)") : String(localized: "Yes"))
                    : String(localized: "No")
            )
        case .modified(let date):
            InspectorMetadataRow(
                label: "Modified",
                value: MetadataFormatters.modifiedDateText(date),
                monospaced: true
            )
        case .path(let path):
            inspectorPathRow(path)
        }
    }

    private func inspectorSecondaryActions(actions: [InspectorSecondaryAction]) -> some View {
        VStack(spacing: 8) {
            inspectorDivider
                .padding(.bottom, 4)
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                switch action {
                case .checksum(let urls):
                    Button {
                        ChecksumWindowController.shared.present(urls: urls, algorithm: .all)
                    } label: {
                        Label("Checksum", systemImage: "number")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                case .revealInFinder(let urls):
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(urls)
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                case .editInDefaultApp(let entry):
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
        .frame(maxWidth: .infinity)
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
        pills: [InspectorCapabilityPill]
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
                            InspectorCapabilityPillBadge(pill: pill)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(pills) { pill in
                            InspectorCapabilityPillBadge(pill: pill)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inspectorDivider: some View {
        Rectangle()
            .fill(CrateLoomTheme.dividerHairline)
            .frame(height: 0.75)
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
