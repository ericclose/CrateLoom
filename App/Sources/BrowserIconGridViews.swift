import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared Selection Helper for Icons Grids

private enum GridSelectionHelper {
    static func handleClick<Item: Identifiable>(
        item: Item,
        in items: [Item],
        selection: inout Set<Item.ID>,
        anchorID: inout Item.ID?
    ) {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            if selection.contains(item.id) {
                selection.remove(item.id)
            } else {
                selection.insert(item.id)
                anchorID = item.id
            }
        } else if flags.contains(.shift),
                  let anchor = anchorID ?? selection.first,
                  let anchorIndex = items.firstIndex(where: { $0.id == anchor }),
                  let targetIndex = items.firstIndex(where: { $0.id == item.id })
        {
            let lower = min(anchorIndex, targetIndex)
            let upper = max(anchorIndex, targetIndex)
            selection = Set(items[lower ... upper].map(\.id))
        } else {
            selection = [item.id]
            anchorID = item.id
        }
    }

    static func stepSelection<Item: Identifiable>(
        delta: Int,
        extend: Bool,
        in items: [Item],
        selection: inout Set<Item.ID>,
        anchorID: inout Item.ID?
    ) {
        guard !items.isEmpty else { return }

        let currentIndex: Int
        if let anchor = anchorID, let idx = items.firstIndex(where: { $0.id == anchor }) {
            currentIndex = idx
        } else if let firstSelected = items.firstIndex(where: { selection.contains($0.id) }) {
            currentIndex = firstSelected
        } else {
            let initial = delta >= 0 ? 0 : items.count - 1
            selection = [items[initial].id]
            anchorID = items[initial].id
            return
        }

        let nextIndex = max(0, min(items.count - 1, currentIndex + delta))
        if extend {
            let lower = min(currentIndex, nextIndex)
            let upper = max(currentIndex, nextIndex)
            selection.formUnion(items[lower ... upper].map(\.id))
        } else {
            selection = [items[nextIndex].id]
        }
        anchorID = items[nextIndex].id
    }
}

private struct ConditionalFolderDropModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var isDropTargeted: Bool
    let onDrop: ([NSItemProvider]) -> Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: onDrop)
        } else {
            content
        }
    }
}

// MARK: - Shared Empty States & Context Menus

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
                                : CrateLoomTheme.cardBorder,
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

/// Shared empty-state view for Archive List and Icons modes.
struct ArchiveEmptyStateContent: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let contents: ArchiveContents
    let isSearching: Bool
    let trimmedSearchQuery: String
    let onClearSearch: () -> Void
    let onDropIntoFolder: ([NSItemProvider], String) -> Bool

    var body: some View {
        let currentDir = viewModel.currentArchiveDirectoryPath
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
    }
}

/// Shared empty/error state view for Local List and Icons modes.
struct LocalEmptyStateContent: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let trimmedSearchQuery: String
    let onClearFilter: () -> Void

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
        } else {
            ModernEmptyStateView(
                systemImage: "magnifyingglass",
                title: "No Matching Items",
                subtitle: String(localized: "No items in this folder match \"\(trimmedSearchQuery)\".")
            ) {
                Button("Clear Filter", action: onClearFilter)
                    .buttonStyle(CapsuleSecondaryButtonStyle())
            }
        }
    }
}

/// Shared context menu used by both Local List (`Table`) and Local Icons (`Grid`) views.
struct LocalItemContextMenu: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let item: LocalFileItem
    let selection: Set<LocalFileItem.ID>
    let selectedItems: [LocalFileItem]
    let onOpen: (LocalFileItem) -> Void
    let onCompress: ([URL]) -> Void
    let onShowInfo: (LocalFileItem) -> Void
    let onRequestTrash: ([LocalFileItem]) -> Void

    var body: some View {
        let targetItems: [LocalFileItem] = selection.contains(item.id)
            ? selectedItems
            : [item]
        let allArchives = !targetItems.isEmpty && targetItems.allSatisfy(\.isArchive)
        let regularFiles = targetItems.filter(\.isRegularFile)

        if targetItems.count == 1 {
            if item.isDirectory {
                Button("Open Folder") {
                    onOpen(item)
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
                    onOpen(item)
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

// MARK: - Archive Icons Grid View

/// Icons (grid) view for Archive Entries with multi-selection, keyboard navigation, double-click drill-in/open,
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
                ArchiveEmptyStateContent(
                    viewModel: viewModel,
                    contents: contents,
                    isSearching: isSearching,
                    trimmedSearchQuery: trimmedSearchQuery,
                    onClearSearch: onClearSearch,
                    onDropIntoFolder: onDropIntoFolder
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(visibleEntries) { entry in
                            ArchiveIconGridTile(
                                entry: entry,
                                isSelected: selection.contains(entry.id),
                                isSearching: isSearching,
                                isEditable: contents.isEditable,
                                onSelect: {
                                    isGridFocused = true
                                    GridSelectionHelper.handleClick(
                                        item: entry,
                                        in: visibleEntries,
                                        selection: &selection,
                                        anchorID: &selectionAnchorID
                                    )
                                },
                                onDoubleClick: {
                                    isGridFocused = true
                                    selection = [entry.id]
                                    selectionAnchorID = entry.id
                                    openEntry(entry)
                                },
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
                .onAppear {
                    if !isSearching {
                        isGridFocused = true
                    }
                }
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
                    if openSingleSelectedEntry() == .handled {
                        return .handled
                    }
                    if selection.isEmpty && !viewModel.isBusy && !contents.rootEntries.isEmpty {
                        viewModel.presentExtractAllPanel()
                        return .handled
                    }
                    return .ignored
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: .down) { press in
                    if press.key == .downArrow && press.modifiers == .command {
                        return openSingleSelectedEntry()
                    }
                    let extend = press.modifiers.contains(.shift)
                    let delta: Int
                    switch press.key {
                    case .leftArrow, .upArrow:
                        delta = -1
                    case .rightArrow, .downArrow:
                        delta = 1
                    default:
                        return .ignored
                    }
                    GridSelectionHelper.stepSelection(
                        delta: delta,
                        extend: extend,
                        in: visibleEntries,
                        selection: &selection,
                        anchorID: &selectionAnchorID
                    )
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "aA"), phases: .down) { press in
                    guard press.modifiers == .command else { return .ignored }
                    selection = Set(visibleEntries.map(\.id))
                    selectionAnchorID = visibleEntries.last?.id
                    return .handled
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
        let typeIdentifier = ArchiveEntryUTType.identifier(for: entry)

        provider.registerFileRepresentation(
            forTypeIdentifier: typeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            let progress = Progress(totalUnitCount: 100)
            let deliveryTask = Task.detached(priority: .userInitiated) {
                let stagingDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(ArchiveDragPromiseDeliverer.stagingPrefix)\(UUID().uuidString)", isDirectory: true)
                defer {
                    try? FileManager.default.removeItem(at: stagingDir)
                }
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
        .onTapGesture(count: 1) {
            onSelect()
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                onDoubleClick()
            }
        )
        .modifier(ConditionalFolderDropModifier(
            isEnabled: isEditable && entry.isDirectory,
            isDropTargeted: $isDropTargeted,
            onDrop: onDropIntoFolder
        ))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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

// MARK: - Local Icons Grid View

/// Icons (grid) view for local filesystem items with multi-selection, keyboard navigation,
/// double-click open/drill-in, drag-out, Quick Look, and full context menu parity with `BrowserLocalTableView`.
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
        if viewModel.localDirectoryError != nil || viewModel.localItems.isEmpty || displayedItems.isEmpty {
            LocalEmptyStateContent(
                viewModel: viewModel,
                trimmedSearchQuery: trimmedSearchQuery,
                onClearFilter: onClearFilter
            )
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(displayedItems) { item in
                        LocalIconGridTile(
                            item: item,
                            isSelected: selection.contains(item.id),
                            onSelect: {
                                isGridFocused = true
                                GridSelectionHelper.handleClick(
                                    item: item,
                                    in: displayedItems,
                                    selection: &selection,
                                    anchorID: &selectionAnchorID
                                )
                            },
                            onDoubleClick: {
                                isGridFocused = true
                                selection = [item.id]
                                selectionAnchorID = item.id
                                openLocalItem(item)
                            }
                        )
                        .onDrag {
                            NSItemProvider(object: item.url as NSURL)
                        }
                        .contextMenu {
                            LocalItemContextMenu(
                                viewModel: viewModel,
                                item: item,
                                selection: selection,
                                selectedItems: selectedItems,
                                onOpen: openLocalItem,
                                onCompress: onCompress,
                                onShowInfo: onShowInfo,
                                onRequestTrash: onRequestTrash
                            )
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
            .onAppear {
                if trimmedSearchQuery.isEmpty {
                    isGridFocused = true
                }
            }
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
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: .down) { press in
                if press.key == .downArrow && press.modifiers == .command {
                    return openSingleSelectedLocalItem()
                }
                let extend = press.modifiers.contains(.shift)
                let delta: Int
                switch press.key {
                case .leftArrow, .upArrow:
                    delta = -1
                case .rightArrow, .downArrow:
                    delta = 1
                default:
                    return .ignored
                }
                GridSelectionHelper.stepSelection(
                    delta: delta,
                    extend: extend,
                    in: displayedItems,
                    selection: &selection,
                    anchorID: &selectionAnchorID
                )
                return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "aA"), phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                selection = Set(displayedItems.map(\.id))
                selectionAnchorID = displayedItems.last?.id
                return .handled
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
        .onTapGesture(count: 1) {
            onSelect()
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                onDoubleClick()
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
