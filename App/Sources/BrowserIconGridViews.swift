import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

/// Centered dashed drop card shown for empty Editable Archives (or empty folders inside them),
/// inviting the user to click to choose files or drag them directly into the Archive.
struct EmptyEditableArchiveDropCard: View {
    let isRoot: Bool
    let isBusy: Bool
    let onAddFiles: () -> Void
    let onDropProviders: ([NSItemProvider]) -> Bool
    let onGoUp: (() -> Void)?

    @State private var isHovered = false
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            Button(action: onAddFiles) {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(CrateLoomTheme.brandTint)
                            .frame(width: 52, height: 52)
                        Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "plus.rectangle.on.folder")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(CrateLoomTheme.brandPrimary)
                    }

                    VStack(spacing: 4) {
                        Text(isRoot ? "Add Files to Archive" : "Add Files to Folder")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Click to add files, or drag them here")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 44)
                .padding(.vertical, 34)
                .frame(minWidth: 320, maxWidth: 400)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isDropTargeted ? CrateLoomTheme.brandTint.opacity(0.45) : CrateLoomTheme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isDropTargeted || isHovered
                                ? CrateLoomTheme.brandPrimary.opacity(isDropTargeted ? 0.85 : 0.45)
                                : CrateLoomTheme.dividerHairline.opacity(1.6),
                            style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.25, dash: [7, 5])
                        )
                )
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(CrateLoomTheme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
                )
                .shadow(
                    color: isDropTargeted
                        ? CrateLoomTheme.brandPrimary.opacity(0.16)
                        : CrateLoomTheme.cardShadowColor,
                    radius: isDropTargeted ? 14 : 10,
                    x: 0,
                    y: 4
                )
                .scaleEffect(isDropTargeted ? 1.015 : 1.0)
                .animation(.easeOut(duration: 0.16), value: isDropTargeted)
                .animation(.easeOut(duration: 0.14), value: isHovered)
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .onHover { hovering in
                isHovered = hovering
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                onDropProviders(providers)
            }
            .accessibilityIdentifier(AccessibilityID.emptyArchiveDropCard)

            if let onGoUp {
                Button("Go Up", action: onGoUp)
                    .buttonStyle(CapsuleSecondaryButtonStyle())
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Icons (grid) view for Archive Entries with multi-selection, double-click navigation/open,
/// drag-out via `ArchiveDragPromiseDeliverer`, drag-in onto folders, Quick Look, and context menus.
struct BrowserArchiveIconGridView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let contents: ArchiveContents
    let visibleEntries: [ArchiveEntry]
    let isSearching: Bool
    let trimmedSearchQuery: String
    @Binding var selection: Set<ArchiveEntry.ID>
    let onClearSearch: () -> Void
    let onStartRename: (ArchiveEntry) -> Void
    let onStartNewFolder: (String) -> Void
    let onDropIntoFolder: ([NSItemProvider], String) -> Bool

    @State private var selectionAnchorID: ArchiveEntry.ID?
    @FocusState private var isGridFocused: Bool

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 136), spacing: 14, alignment: .top),
    ]

    var body: some View {
        let currentDir = viewModel.currentArchiveDirectoryPath

        VStack(spacing: 0) {
            if isSearching {
                ArchiveSearchResultsBanner(
                    matchCount: visibleEntries.count,
                    trimmedSearchQuery: trimmedSearchQuery,
                    onClearSearch: onClearSearch
                )
                Divider()
            }

            if visibleEntries.isEmpty {
                if isSearching {
                    ModernEmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "No Matching Entries",
                        subtitle: String(localized: "No Entries in this Archive match \"\(trimmedSearchQuery)\".")
                    ) {
                        Button("Clear Search", action: onClearSearch)
                            .buttonStyle(CapsuleSecondaryButtonStyle())
                    }
                } else if contents.isEditable {
                    let isRoot = currentDir.isEmpty
                    EmptyEditableArchiveDropCard(
                        isRoot: isRoot,
                        isBusy: viewModel.isBusy,
                        onAddFiles: {
                            viewModel.presentAddFilesPanel(targetDirectory: currentDir)
                        },
                        onDropProviders: { providers in
                            onDropIntoFolder(providers, currentDir)
                        },
                        onGoUp: isRoot ? nil : {
                            Task { await viewModel.stepUp() }
                        }
                    )
                } else {
                    let isRoot = currentDir.isEmpty
                    ModernEmptyStateView(
                        systemImage: isRoot ? "archivebox" : "folder",
                        title: isRoot ? "Empty Archive" : "Empty Folder",
                        subtitle: isRoot
                            ? String(localized: "This Archive contains no Entries.")
                            : String(localized: "This folder contains no Entries.")
                    ) {
                        Button("Go Up") {
                            Task { await viewModel.stepUp() }
                        }
                        .buttonStyle(CapsuleSecondaryButtonStyle())
                    }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(visibleEntries) { entry in
                            ArchiveIconGridTile(
                                entry: entry,
                                isSelected: selection.contains(entry.id),
                                isSearching: isSearching,
                                isEditable: contents.isEditable,
                                onSelect: { handleSelectionClick(for: entry) },
                                onDoubleClick: { openEntry(entry) },
                                onDropIntoFolder: { providers in
                                    onDropIntoFolder(providers, entry.path)
                                }
                            )
                            .onDrag {
                                makeDragItemProvider(for: entry)
                            }
                            .contextMenu {
                                archiveContextMenu(for: entry)
                            }
                        }
                    }
                    .padding(18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CrateLoomTheme.cardBackground)
                .contentShape(Rectangle())
                .onTapGesture {
                    isGridFocused = true
                    selection.removeAll()
                    selectionAnchorID = nil
                }
                .focusable()
                .focusEffectDisabled()
                .focused($isGridFocused)
                .accessibilityIdentifier(AccessibilityID.archiveEntriesGrid)
                .onKeyPress(.space) {
                    if viewModel.previewURL != nil {
                        viewModel.previewURL = nil
                        return .handled
                    }
                    guard selection.count == 1,
                          let onlyID = selection.first,
                          let entry = viewModel.entry(for: onlyID),
                          !entry.isDirectory
                    else {
                        return .ignored
                    }
                    Task { await viewModel.previewEntry(entry) }
                    return .handled
                }
                .onKeyPress(.return) {
                    openSingleSelectedEntry()
                }
                .onKeyPress(keys: [.downArrow], phases: .down) { press in
                    guard press.modifiers == .command else { return .ignored }
                    return openSingleSelectedEntry()
                }
                .onKeyPress(keys: [.delete], phases: .down) { press in
                    guard press.modifiers == .command,
                          contents.isEditable,
                          !viewModel.isBusy,
                          !selection.isEmpty
                    else {
                        return .ignored
                    }
                    let paths = Array(selection)
                    selection.removeAll()
                    viewModel.deleteEntries(paths)
                    return .handled
                }
            }
        }
    }

    private func handleSelectionClick(for entry: ArchiveEntry) {
        isGridFocused = true
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            if selection.contains(entry.id) {
                selection.remove(entry.id)
            } else {
                selection.insert(entry.id)
                selectionAnchorID = entry.id
            }
        } else if flags.contains(.shift),
                  let anchorID = selectionAnchorID ?? selection.first,
                  let anchorIndex = visibleEntries.firstIndex(where: { $0.id == anchorID }),
                  let targetIndex = visibleEntries.firstIndex(where: { $0.id == entry.id })
        {
            let lower = min(anchorIndex, targetIndex)
            let upper = max(anchorIndex, targetIndex)
            selection = Set(visibleEntries[lower ... upper].map(\.id))
        } else {
            selection = [entry.id]
            selectionAnchorID = entry.id
        }
    }

    private func openSingleSelectedEntry() -> KeyPress.Result {
        guard selection.count == 1,
              let onlyID = selection.first,
              let entry = viewModel.entry(for: onlyID)
        else {
            return .ignored
        }
        guard entry.isDirectory || entry.isNestedArchive || contents.isEditable else {
            return .ignored
        }
        openEntry(entry)
        return .handled
    }

    private func openEntry(_ entry: ArchiveEntry) {
        if entry.isDirectory {
            onClearSearch()
            viewModel.navigateToArchiveDirectory(entry.path)
        } else if entry.isNestedArchive {
            onClearSearch()
            Task { await viewModel.openNestedArchive(entry) }
        } else if contents.isEditable {
            Task { await viewModel.openEntryForEditing(entry) }
        }
    }

    private func makeDragItemProvider(for entry: ArchiveEntry) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = entry.name

        guard let session = viewModel.session else { return provider }
        let vm = viewModel

        let typeIdentifier: String
        if entry.isDirectory {
            typeIdentifier = UTType.folder.identifier
        } else {
            let ext = (entry.name as NSString).pathExtension
            if !ext.isEmpty, let resolved = UTType(filenameExtension: ext)?.identifier {
                typeIdentifier = resolved
            } else {
                typeIdentifier = UTType.data.identifier
            }
        }

        provider.registerFileRepresentation(
            forTypeIdentifier: typeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            let progress = Progress(totalUnitCount: 100)
            let deliveryTask = Task.detached(priority: .userInitiated) {
                let stagingDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(ArchiveDragPromiseDeliverer.stagingPrefix)\(UUID().uuidString)", isDirectory: true)
                let destinationURL = stagingDir.appendingPathComponent(entry.name)
                do {
                    try await ArchiveDragPromiseDeliverer.deliver(
                        entry: entry,
                        from: session,
                        to: destinationURL
                    )
                    progress.completedUnitCount = 100
                    completion(destinationURL, false, nil)
                } catch {
                    try? FileManager.default.removeItem(at: stagingDir)
                    await MainActor.run {
                        vm.reportDragOutError(entry: entry, error: error)
                    }
                    completion(nil, false, error)
                }
            }
            progress.cancellationHandler = {
                deliveryTask.cancel()
            }
            return progress
        }

        return provider
    }

    @ViewBuilder
    private func archiveContextMenu(for entry: ArchiveEntry) -> some View {
        if entry.isDirectory {
            Button("Open Folder") {
                onClearSearch()
                viewModel.navigateToArchiveDirectory(entry.path)
            }
        } else {
            if entry.isNestedArchive {
                Button("Open Nested Archive") {
                    onClearSearch()
                    Task { await viewModel.openNestedArchive(entry) }
                }
            }
            Button("Quick Look") {
                Task { await viewModel.previewEntry(entry) }
            }
        }

        Button("Extract…") {
            let targetIDs: Set<ArchiveEntry.ID> = selection.contains(entry.id)
                ? selection
                : [entry.id]
            viewModel.presentExtractSelectedPanel(entryIDs: targetIDs)
        }

        if contents.isEditable {
            Divider()
            if !entry.isDirectory {
                Button("Edit in Default App") {
                    Task { await viewModel.openEntryForEditing(entry) }
                }
            }

            Button("Rename…") {
                onStartRename(entry)
            }

            if entry.isDirectory {
                Button("New Folder Inside…") {
                    onStartNewFolder(entry.path)
                }
            }

            Button("Delete", role: .destructive) {
                let targetPaths: [String] = selection.contains(entry.id)
                    ? Array(selection)
                    : [entry.path]
                for path in targetPaths {
                    selection.remove(path)
                }
                viewModel.deleteEntries(targetPaths)
            }
        }
    }
}

private struct ArchiveIconGridTile: View {
    let entry: ArchiveEntry
    let isSelected: Bool
    let isSearching: Bool
    let isEditable: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onDropIntoFolder: ([NSItemProvider]) -> Bool

    @State private var isHovered = false
    @State private var isDropTargeted = false

    private var subtitleText: String {
        if isSearching {
            return entry.path
        }
        if entry.isDirectory {
            return String(localized: "Folder")
        }
        return AppFormatters.formatBytes(entry.uncompressedSize)
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                if entry.isNestedArchive {
                    ArchiveFormatBadgeIcon(
                        format: ArchiveFormat.detect(from: URL(fileURLWithPath: entry.name)),
                        size: 54
                    )
                } else {
                    SystemFileIconView(
                        image: SystemFileIconCache.shared.icon(for: entry),
                        isArchive: false,
                        size: 54
                    )
                }

                if entry.isEncrypted {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.orange))
                        .overlay(Circle().strokeBorder(CrateLoomTheme.cardBackground, lineWidth: 1.5))
                        .offset(x: 4, y: 4)
                }
            }
            .frame(height: 58)

            VStack(spacing: 2) {
                Text(entry.name)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)

                Text(subtitleText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tileBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tileBorder, lineWidth: isDropTargeted ? 2 : (isSelected ? 1.25 : 0))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2) {
            onSelect()
            onDoubleClick()
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard isEditable, entry.isDirectory else { return false }
            return onDropIntoFolder(providers)
        }
    }

    private var tileBackground: Color {
        if isDropTargeted && isEditable && entry.isDirectory {
            return CrateLoomTheme.brandTint
        }
        if isSelected {
            return CrateLoomTheme.brandTint
        }
        return isHovered ? CrateLoomTheme.subtleSurface.opacity(0.65) : Color.clear
    }

    private var tileBorder: Color {
        if isDropTargeted && isEditable && entry.isDirectory {
            return CrateLoomTheme.brandPrimary
        }
        if isSelected {
            return CrateLoomTheme.brandPrimary.opacity(0.45)
        }
        return Color.clear
    }
}

/// Icons (grid) view for local filesystem items with multi-selection, double-click open/drill-in,
/// drag-out, Quick Look, and full context menu parity with `BrowserLocalTableView`.
struct BrowserLocalIconGridView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let displayedItems: [LocalFileItem]
    let trimmedSearchQuery: String
    @Binding var selection: Set<LocalFileItem.ID>
    let onClearFilter: () -> Void
    let onCompress: ([URL]) -> Void
    let onShowInfo: (LocalFileItem) -> Void
    let onRequestTrash: ([LocalFileItem]) -> Void

    @State private var selectionAnchorID: LocalFileItem.ID?
    @FocusState private var isGridFocused: Bool

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 136), spacing: 14, alignment: .top),
    ]

    private var selectedItems: [LocalFileItem] {
        viewModel.localItems(for: selection)
    }

    var body: some View {
        if let error = viewModel.localDirectoryError {
            ModernEmptyStateView(
                systemImage: "folder.badge.questionmark",
                title: "Unable to Read Folder",
                subtitle: error
            ) {
                Button("Go to Home") {
                    Task {
                        await viewModel.openLocalDirectory(viewModel.navigator.homeDirectory)
                    }
                }
                .buttonStyle(CapsulePrimaryButtonStyle())
            }
        } else if viewModel.localItems.isEmpty {
            ModernEmptyStateView(
                systemImage: "folder",
                title: "Empty Folder",
                subtitle: String(localized: "This folder has no visible files or Archives.")
            ) {
                if viewModel.canStepUp {
                    Button("Go Up") {
                        Task { await viewModel.stepUp() }
                    }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                }
            }
        } else if displayedItems.isEmpty {
            ModernEmptyStateView(
                systemImage: "magnifyingglass",
                title: "No Matching Items",
                subtitle: String(localized: "No items in this folder match \"\(trimmedSearchQuery)\".")
            ) {
                Button("Clear Filter", action: onClearFilter)
                    .buttonStyle(CapsuleSecondaryButtonStyle())
            }
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(displayedItems) { item in
                        LocalIconGridTile(
                            item: item,
                            isSelected: selection.contains(item.id),
                            onSelect: { handleSelectionClick(for: item) },
                            onDoubleClick: { openLocalItem(item) }
                        )
                        .onDrag {
                            NSItemProvider(object: item.url as NSURL)
                        }
                        .contextMenu {
                            localContextMenu(for: item)
                        }
                    }
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CrateLoomTheme.cardBackground)
            .contentShape(Rectangle())
            .onTapGesture {
                isGridFocused = true
                selection.removeAll()
                selectionAnchorID = nil
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isGridFocused)
            .accessibilityIdentifier(AccessibilityID.localFilesGrid)
            .onKeyPress(.space) {
                if viewModel.previewURL != nil {
                    viewModel.previewURL = nil
                    return .handled
                }
                guard selection.count == 1,
                      let onlyID = selection.first,
                      let item = viewModel.localItem(for: onlyID)
                else {
                    return .ignored
                }
                viewModel.previewURL = item.url
                return .handled
            }
            .onKeyPress(.return) {
                openSingleSelectedLocalItem()
            }
            .onKeyPress(keys: [.downArrow], phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                return openSingleSelectedLocalItem()
            }
            .onKeyPress(keys: [.delete], phases: .down) { press in
                guard press.modifiers == .command, !selectedItems.isEmpty else {
                    return .ignored
                }
                onRequestTrash(selectedItems)
                return .handled
            }
        }
    }

    private func handleSelectionClick(for item: LocalFileItem) {
        isGridFocused = true
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            if selection.contains(item.id) {
                selection.remove(item.id)
            } else {
                selection.insert(item.id)
                selectionAnchorID = item.id
            }
        } else if flags.contains(.shift),
                  let anchorID = selectionAnchorID ?? selection.first,
                  let anchorIndex = displayedItems.firstIndex(where: { $0.id == anchorID }),
                  let targetIndex = displayedItems.firstIndex(where: { $0.id == item.id })
        {
            let lower = min(anchorIndex, targetIndex)
            let upper = max(anchorIndex, targetIndex)
            selection = Set(displayedItems[lower ... upper].map(\.id))
        } else {
            selection = [item.id]
            selectionAnchorID = item.id
        }
    }

    private func openSingleSelectedLocalItem() -> KeyPress.Result {
        guard selection.count == 1,
              let onlyID = selection.first,
              let item = viewModel.localItem(for: onlyID)
        else {
            return .ignored
        }
        openLocalItem(item)
        return .handled
    }

    private func openLocalItem(_ item: LocalFileItem) {
        if item.isDirectory {
            Task { await viewModel.openLocalDirectory(item.url) }
        } else if item.isArchive {
            Task { await viewModel.openArchive(at: item.url) }
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    @ViewBuilder
    private func localContextMenu(for item: LocalFileItem) -> some View {
        let targetItems: [LocalFileItem] = selection.contains(item.id)
            ? selectedItems
            : [item]
        let allArchives = !targetItems.isEmpty && targetItems.allSatisfy(\.isArchive)
        let regularFiles = targetItems.filter(\.isRegularFile)

        if targetItems.count == 1 {
            if item.isDirectory {
                Button("Open Folder") {
                    openLocalItem(item)
                }
                if SidebarBookmarksStore.shared.contains(item.url) {
                    Button("Unpin from Sidebar") {
                        SidebarBookmarksStore.shared.unpin(item.url)
                    }
                } else {
                    Button("Pin to Sidebar") {
                        SidebarBookmarksStore.shared.pin(item.url)
                    }
                }
            } else if item.isArchive {
                Button("Open Archive") {
                    openLocalItem(item)
                }
            } else {
                Button("Quick Look") {
                    viewModel.previewURL = item.url
                }
            }
            Divider()
        }

        Button("Compress…") {
            onCompress(targetItems.map(\.url))
        }

        if allArchives {
            Menu("Extract") {
                Button("Extract Here (Smart)") {
                    ExtractionWindowController.shared.present(
                        archiveURLs: targetItems.map(\.url),
                        promptForDestination: false,
                        strategy: .smart
                    )
                }
                Button("Extract to Folder") {
                    ExtractionWindowController.shared.present(
                        archiveURLs: targetItems.map(\.url),
                        promptForDestination: false,
                        strategy: .forcedFolder
                    )
                }
                Button("Extract to…") {
                    ExtractionWindowController.shared.present(
                        archiveURLs: targetItems.map(\.url),
                        promptForDestination: true,
                        strategy: .smart
                    )
                }
            }

            Button("Convert…") {
                ArchiveConversionWindowController.shared.present(archiveURLs: targetItems.map(\.url))
            }

            Button("Test Integrity") {
                IntegrityTestWindowController.shared.present(archiveURLs: targetItems.map(\.url))
            }
        }

        if !regularFiles.isEmpty {
            Button("Checksum") {
                ChecksumWindowController.shared.present(
                    urls: regularFiles.map(\.url),
                    algorithm: .all
                )
            }
        }

        if targetItems.count == 1 {
            Button("Info") {
                onShowInfo(item)
            }
        }

        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting(targetItems.map(\.url))
        }

        Divider()

        Button("Move to Trash…", role: .destructive) {
            onRequestTrash(targetItems)
        }
    }
}

private struct LocalIconGridTile: View {
    let item: LocalFileItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void

    @State private var isHovered = false

    private var subtitleText: String {
        if let size = item.fileSize {
            return AppFormatters.formatBytes(size)
        }
        return item.kindDescription
    }

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if item.isArchive {
                    ArchiveFormatBadgeIcon(
                        format: ArchiveFormat.detect(from: item.url),
                        size: 54
                    )
                } else {
                    LocalSystemFileIconView(item: item, size: 54)
                }
            }
            .frame(height: 58)

            VStack(spacing: 2) {
                Text(item.name)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)

                Text(subtitleText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(item.isArchive && !isSelected ? CrateLoomTheme.brandPrimary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? CrateLoomTheme.brandTint : (isHovered ? CrateLoomTheme.subtleSurface.opacity(0.65) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? CrateLoomTheme.brandPrimary.opacity(0.45) : Color.clear, lineWidth: 1.25)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2) {
            onSelect()
            onDoubleClick()
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
    }
}

/// Shared search results banner used by both Archive List and Icons views.
struct ArchiveSearchResultsBanner: View {
    let matchCount: Int
    let trimmedSearchQuery: String
    let onClearSearch: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CrateLoomTheme.brandPrimary)
            Text("\(matchCount) matches across Archive for \"\(trimmedSearchQuery)\"")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Clear", action: onClearSearch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(CrateLoomTheme.brandTint)
    }
}
