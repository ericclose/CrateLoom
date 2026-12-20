import AppKit
import CrateLoomCore
import os
import QuickLookThumbnailing
import SwiftUI

/// Collapsible right-hand Inspector Pane (`⌥⌘I`) displaying native thumbnails or cached system icons,
/// modern metadata cards, and one-click actions for local items and Archive Entries.
struct BrowserInspectorPane: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let localItems: [LocalFileItem]
    let selectedLocalItems: [LocalFileItem]
    let selectedArchiveEntries: [ArchiveEntry]
    let onCompress: ([URL]) -> Void
    let onExtractLocal: ([URL], Bool, ExtractionStrategy) -> Void
    let onClearArchiveSearch: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                if let contents = viewModel.contents {
                    archiveInspectorContent(contents: contents)
                } else {
                    localInspectorContent
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(CrateLoomTheme.canvasBackground)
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

        return VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            inspectorPreviewCard(
                title: folderURL.lastPathComponent.isEmpty ? "/" : folderURL.lastPathComponent,
                subtitle: String(localized: "No Selection")
            ) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
                    .accessibilityHidden(true)
            }

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    inspectorRow("Items", value: "\(localItems.count)", monospaced: true)
                    Divider()
                    inspectorRow("Folders", value: "\(folderCount)", monospaced: true)
                    Divider()
                    inspectorRow("Archives", value: "\(archiveCount)", monospaced: true)
                    Divider()
                    inspectorRow("Total Size", value: AppFormatters.formatBytes(totalSize), monospaced: true)
                }
            }
        }
    }

    private func localSingleItemView(_ item: LocalFileItem) -> some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            inspectorPreviewCard(
                title: item.name,
                subtitle: item.kindDescription,
                badge: item.archiveFormat?.rawValue.uppercased()
            ) {
                LocalThumbnailView(item: item)
            }

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    inspectorRow("Kind", value: item.kindDescription)
                    Divider()
                    inspectorRow(
                        "Size",
                        value: item.fileSize.map { AppFormatters.formatBytes($0) } ?? "—",
                        monospaced: true
                    )
                    Divider()
                    inspectorRow(
                        "Modified",
                        value: item.modifiedDate?.formatted(date: .abbreviated, time: .shortened) ?? "—",
                        monospaced: true
                    )
                    if let format = item.archiveFormat {
                        Divider()
                        HStack {
                            Text("Archive Mode")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            StatusPillBadge(
                                format.isEditable
                                    ? String(localized: "Editable")
                                    : String(localized: "Read-Only"),
                                color: format.isEditable ? .secondary : .orange
                            )
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Divider()
                    inspectorPathRow(item.url.path)
                }
            }

            ModernCard(title: "Actions", systemImage: "bolt") {
                VStack(spacing: 8) {
                    if item.isArchive {
                        Button {
                            Task { await viewModel.openArchive(at: item.url) }
                        } label: {
                            Label("Open Archive", systemImage: "archivebox")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())

                        HStack(spacing: 8) {
                            Button {
                                onExtractLocal([item.url], false, .smart)
                            } label: {
                                Label("Extract Here", systemImage: "arrow.down.doc")
                                    .frame(maxWidth: .infinity)
                            }
                            Button {
                                onExtractLocal([item.url], true, .smart)
                            } label: {
                                Label("Extract to…", systemImage: "folder.badge.plus")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .controlSize(.small)

                        HStack(spacing: 8) {
                            Button {
                                IntegrityTestWindowController.shared.present(archiveURLs: [item.url])
                            } label: {
                                Label("Test", systemImage: "checkmark.shield")
                                    .frame(maxWidth: .infinity)
                            }
                            Button {
                                ChecksumWindowController.shared.present(urls: [item.url], algorithm: .all)
                            } label: {
                                Label("Checksum", systemImage: "number")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .controlSize(.small)
                    } else {
                        if item.isDirectory {
                            Button {
                                Task { await viewModel.openLocalDirectory(item.url) }
                            } label: {
                                Label("Open Folder", systemImage: "folder")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(BrandPrimaryButtonStyle())
                        } else {
                            Button {
                                viewModel.previewURL = item.url
                            } label: {
                                Label("Quick Look", systemImage: "eye")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(BrandPrimaryButtonStyle())
                        }

                        HStack(spacing: 8) {
                            Button {
                                onCompress([item.url])
                            } label: {
                                Label("Compress…", systemImage: "archivebox.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            if item.isRegularFile {
                                Button {
                                    ChecksumWindowController.shared.present(urls: [item.url], algorithm: .all)
                                } label: {
                                    Label("Checksum", systemImage: "number")
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .controlSize(.small)
                    }

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func localMultiSelectionView(_ items: [LocalFileItem]) -> some View {
        let totalSize = items.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
        let folderCount = items.filter(\.isDirectory).count
        let archiveCount = items.filter(\.isArchive).count
        let allArchives = archiveCount == items.count
        let regularFiles = items.filter(\.isRegularFile)

        return VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            inspectorPreviewCard(
                title: String(localized: "\(items.count) items selected"),
                subtitle: AppFormatters.formatBytes(totalSize)
            ) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
                    .accessibilityHidden(true)
            }

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    inspectorRow("Total Size", value: AppFormatters.formatBytes(totalSize), monospaced: true)
                    Divider()
                    inspectorRow("Folders", value: "\(folderCount)", monospaced: true)
                    Divider()
                    inspectorRow("Archives", value: "\(archiveCount)", monospaced: true)
                }
            }

            ModernCard(title: "Actions", systemImage: "bolt") {
                VStack(spacing: 8) {
                    Button {
                        onCompress(items.map(\.url))
                    } label: {
                        Label("Compress…", systemImage: "archivebox.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())

                    if allArchives {
                        HStack(spacing: 8) {
                            Button {
                                onExtractLocal(items.map(\.url), false, .smart)
                            } label: {
                                Label("Extract Here", systemImage: "arrow.down.doc")
                                    .frame(maxWidth: .infinity)
                            }
                            Button {
                                IntegrityTestWindowController.shared.present(archiveURLs: items.map(\.url))
                            } label: {
                                Label("Test", systemImage: "checkmark.shield")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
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
                        }
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url))
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Archive Mode Inspector

    @ViewBuilder
    private func archiveInspectorContent(contents: ArchiveContents) -> some View {
        if selectedArchiveEntries.isEmpty {
            archiveEmptySelectionView(contents: contents)
        } else if selectedArchiveEntries.count == 1, let entry = selectedArchiveEntries.first {
            archiveSingleEntryView(entry, contents: contents)
        } else {
            archiveMultiSelectionView(selectedArchiveEntries, contents: contents)
        }
    }

    private func archiveEmptySelectionView(contents: ArchiveContents) -> some View {
        let stats = viewModel.overallStatistics ?? contents.overallStatistics()

        return VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            inspectorPreviewCard(
                title: contents.url.lastPathComponent,
                subtitle: String(localized: "No Selection"),
                badge: contents.format.rawValue.uppercased()
            ) {
                SystemFileIconView(
                    image: SystemFileIconCache.shared.icon(forFileURL: contents.url),
                    isArchive: false,
                    size: 56
                )
            }

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    inspectorRow("Files", value: "\(stats.fileCount)", monospaced: true)
                    Divider()
                    inspectorRow("Folders", value: "\(stats.folderCount)", monospaced: true)
                    Divider()
                    inspectorRow("Original Size", value: AppFormatters.formatBytes(stats.uncompressedSize), monospaced: true)
                    Divider()
                    inspectorRow(
                        "Compressed Size",
                        value: stats.compressedSize.map { AppFormatters.formatBytes($0) } ?? "—",
                        monospaced: true
                    )
                    if let ratio = stats.compressionRatioPercentage {
                        Divider()
                        inspectorRow("Ratio", value: "\(ratio)%", monospaced: true)
                    }
                }
            }

            ModernCard(title: "Actions", systemImage: "bolt") {
                VStack(spacing: 8) {
                    Button {
                        viewModel.presentExtractAllPanel()
                    } label: {
                        Label("Extract All", systemImage: "arrow.down.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(viewModel.isBusy)

                    Button {
                        viewModel.testCurrentArchive()
                    } label: {
                        Label("Test Integrity", systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .disabled(viewModel.isBusy)
                }
            }
        }
    }

    private func archiveSingleEntryView(_ entry: ArchiveEntry, contents: ArchiveContents) -> some View {
        let ratioText: String? = {
            guard !entry.isDirectory,
                  entry.uncompressedSize > 0,
                  let compressed = entry.compressedSize
            else { return nil }
            let pct = Int((Double(compressed) / Double(entry.uncompressedSize) * 100.0).rounded())
            return "\(pct)%"
        }()

        return VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            inspectorPreviewCard(
                title: entry.name,
                subtitle: entry.isDirectory
                    ? String(localized: "Folder")
                    : AppFormatters.formatBytes(entry.uncompressedSize),
                badge: entry.isNestedArchive ? ArchiveFormat.detect(from: URL(fileURLWithPath: entry.name))?.rawValue.uppercased() : nil
            ) {
                // High-resolution cached system icon — zero speculative background decompression.
                SystemFileIconView(
                    image: SystemFileIconCache.shared.icon(for: entry),
                    isArchive: entry.isNestedArchive,
                    size: 64
                )
            }

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    inspectorRow(
                        "Size",
                        value: entry.isDirectory ? "—" : AppFormatters.formatBytes(entry.uncompressedSize),
                        monospaced: true
                    )
                    Divider()
                    inspectorRow(
                        "Compressed",
                        value: entry.isDirectory ? "—" : (entry.compressedSize.map { AppFormatters.formatBytes($0) } ?? "—"),
                        monospaced: true
                    )
                    if let ratioText {
                        Divider()
                        inspectorRow("Ratio", value: ratioText, monospaced: true)
                    }
                    Divider()
                    inspectorRow(
                        "Modified",
                        value: entry.modifiedDate?.formatted(date: .abbreviated, time: .shortened) ?? "—",
                        monospaced: true
                    )
                    Divider()
                    HStack {
                        Text("Encryption")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        StatusPillBadge(
                            entry.isEncrypted ? String(localized: "Encrypted") : String(localized: "None"),
                            systemImage: entry.isEncrypted ? "lock.fill" : nil,
                            color: entry.isEncrypted ? .orange : .secondary
                        )
                    }
                    .accessibilityElement(children: .combine)
                    Divider()
                    inspectorPathRow(entry.path)
                }
            }

            ModernCard(title: "Actions", systemImage: "bolt") {
                VStack(spacing: 8) {
                    if entry.isDirectory {
                        Button {
                            onClearArchiveSearch()
                            viewModel.navigateToArchiveDirectory(entry.path)
                        } label: {
                            Label("Open Folder", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                    } else if entry.isNestedArchive {
                        Button {
                            onClearArchiveSearch()
                            Task { await viewModel.openNestedArchive(entry) }
                        } label: {
                            Label("Open Nested Archive", systemImage: "archivebox")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                        .disabled(viewModel.isBusy)

                        Button {
                            Task { await viewModel.previewEntry(entry) }
                        } label: {
                            Label("Quick Look", systemImage: "eye")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .disabled(viewModel.isBusy)
                    } else {
                        Button {
                            Task { await viewModel.previewEntry(entry) }
                        } label: {
                            Label("Quick Look", systemImage: "eye")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                        .disabled(viewModel.isBusy)
                    }

                    Button {
                        viewModel.presentExtractSelectedPanel(entryIDs: [entry.id])
                    } label: {
                        Label("Extract…", systemImage: "arrow.down.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .disabled(viewModel.isBusy)

                    if contents.isEditable && !entry.isDirectory {
                        Button {
                            Task { await viewModel.openEntryForEditing(entry) }
                        } label: {
                            Label("Edit in Default App", systemImage: "pencil")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .disabled(viewModel.isBusy)
                    }
                }
            }
        }
    }

    private func archiveMultiSelectionView(_ entries: [ArchiveEntry], contents: ArchiveContents) -> some View {
        let stats = contents.selectionStatistics(for: Set(entries.map(\.id)))

        return VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            inspectorPreviewCard(
                title: String(localized: "\(entries.count) Entries selected"),
                subtitle: AppFormatters.formatBytes(stats.uncompressedSize)
            ) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(CrateLoomTheme.brandPrimary)
                    .accessibilityHidden(true)
            }

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    inspectorRow("Files", value: "\(stats.fileCount)", monospaced: true)
                    Divider()
                    inspectorRow("Folders", value: "\(stats.folderCount)", monospaced: true)
                    Divider()
                    inspectorRow("Original Size", value: AppFormatters.formatBytes(stats.uncompressedSize), monospaced: true)
                    Divider()
                    inspectorRow(
                        "Compressed Size",
                        value: stats.compressedSize.map { AppFormatters.formatBytes($0) } ?? "—",
                        monospaced: true
                    )
                }
            }

            ModernCard(title: "Actions", systemImage: "bolt") {
                Button {
                    viewModel.presentExtractSelectedPanel(entryIDs: Set(entries.map(\.id)))
                } label: {
                    Label("Extract Selected", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(viewModel.isBusy)
            }
        }
    }

    // MARK: - Shared Inspector Subviews

    private func inspectorPreviewCard<Visual: View>(
        title: String,
        subtitle: String,
        badge: String? = nil,
        @ViewBuilder visual: () -> Visual
    ) -> some View {
        ModernCard {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(CrateLoomTheme.subtleSurface)
                        .frame(height: 120)
                    visual()
                }

                VStack(spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let badge {
                            StatusPillBadge(badge, color: CrateLoomTheme.brandPrimary, isMonospaced: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func inspectorRow(_ label: LocalizedStringKey, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(value)
                .font(monospaced ? .caption.monospacedDigit().weight(.medium) : .caption.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    private func inspectorPathRow(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Path")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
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

/// Asynchronously generates a native macOS thumbnail via `QuickLookThumbnailing` for a local file,
/// cancelling superseded requests cleanly and falling back to the cached system file icon.
private struct LocalThumbnailView: View {
    let item: LocalFileItem
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnailImage: NSImage?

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

    var body: some View {
        Group {
            if let thumbnailImage {
                Image(nsImage: thumbnailImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 160, maxHeight: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: Color.black.opacity(0.10), radius: 4, x: 0, y: 2)
                    .accessibilityHidden(true)
            } else {
                LocalSystemFileIconView(item: item, size: 64)
            }
        }
        .task(id: item.url) {
            thumbnailImage = nil
            guard !item.isDirectory && !item.isArchive else { return }
            let scale = max(1.0, displayScale)
            let request = QLThumbnailGenerator.Request(
                fileAt: item.url,
                size: CGSize(width: 200, height: 140),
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
            guard !Task.isCancelled, let cgImage else { return }
            thumbnailImage = NSImage(
                cgImage: cgImage,
                size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
            )
        }
    }
}
