import AppKit
import CrateLoomCore
import SwiftUI

/// Consolidates Unified File Browser listing caches, selection invariants, sort orders,
/// debounced search filtering, and semantic item interaction commands across List and Icons views.
@MainActor
@Observable
final class BrowserListingState {
    var archiveSelection: Set<ArchiveEntry.ID> = []
    var localSelection: Set<LocalFileItem.ID> = []
    var localSortOrder: [KeyPathComparator<LocalFileItem>] = [
        KeyPathComparator(\.name, order: .forward),
    ]
    var archiveSortOrder: [KeyPathComparator<ArchiveEntry>] = [
        KeyPathComparator(\.name, order: .forward),
    ]
    var searchText = ""

    private(set) var displayedArchiveEntries: [ArchiveEntry] = []
    private(set) var archiveListingRevision: UInt64 = 0
    private(set) var displayedLocalItems: [LocalFileItem] = []

    private var searchDebounceTask: Task<Void, Never>?

    var trimmedSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isSearchActive: Bool {
        !trimmedSearchQuery.isEmpty
    }

    func isSearchingArchive(in viewModel: ArchiveBrowserViewModel) -> Bool {
        viewModel.isInArchiveMode && isSearchActive
    }

    var selectedArchiveEntries: [ArchiveEntry] {
        displayedArchiveEntries.filter { archiveSelection.contains($0.id) }
    }

    var selectedLocalItems: [LocalFileItem] {
        displayedLocalItems.filter { localSelection.contains($0.id) }
    }

    var selectedLocalArchives: [LocalFileItem] {
        selectedLocalItems.filter(\.isArchive)
    }

    var areAllSelectedLocalItemsArchives: Bool {
        !selectedLocalItems.isEmpty && selectedLocalArchives.count == selectedLocalItems.count
    }

    var activeLocalSortSpec: BrowserSortSpec {
        guard let first = localSortOrder.first else { return BrowserSortSpec() }
        let dir: BrowserSortDirection = first.order == .forward ? .ascending : .descending
        switch first.keyPath {
        case \LocalFileItem.sortableSize:
            return BrowserSortSpec(field: .size, direction: dir)
        case \LocalFileItem.kindDescription:
            return BrowserSortSpec(field: .kind, direction: dir)
        case \LocalFileItem.sortableModifiedTime:
            return BrowserSortSpec(field: .modifiedDate, direction: dir)
        default:
            return BrowserSortSpec(field: .name, direction: dir)
        }
    }

    var activeArchiveSortSpec: BrowserSortSpec {
        guard let first = archiveSortOrder.first else { return BrowserSortSpec() }
        let dir: BrowserSortDirection = first.order == .forward ? .ascending : .descending
        switch first.keyPath {
        case \ArchiveEntry.uncompressedSize:
            return BrowserSortSpec(field: .size, direction: dir)
        case \ArchiveEntry.sortableCompressedSize:
            return BrowserSortSpec(field: .compressedSize, direction: dir)
        case \ArchiveEntry.sortableModifiedTime:
            return BrowserSortSpec(field: .modifiedDate, direction: dir)
        default:
            return BrowserSortSpec(field: .name, direction: dir)
        }
    }

    // MARK: - Listing Derivation & Lifecycle

    func recompute(using viewModel: ArchiveBrowserViewModel) {
        if let contents = viewModel.contents {
            let derived = BrowserListingEngine.deriveArchiveListing(
                contents: contents,
                directoryPath: viewModel.currentArchiveDirectoryPath,
                searchQuery: searchText,
                sortSpec: activeArchiveSortSpec,
                currentSelection: archiveSelection
            )
            displayedArchiveEntries = derived.entries
            archiveListingRevision &+= 1
            if archiveSelection != derived.reconciledSelection {
                archiveSelection = derived.reconciledSelection
            }
        } else {
            displayedArchiveEntries = []
            archiveListingRevision &+= 1
            let derived = BrowserListingEngine.deriveLocalListing(
                items: viewModel.localItems,
                searchQuery: searchText,
                sortSpec: activeLocalSortSpec,
                currentSelection: localSelection
            )
            displayedLocalItems = derived.items
            if localSelection != derived.reconciledSelection {
                localSelection = derived.reconciledSelection
            }
        }
    }

    func handleLocationChange(using viewModel: ArchiveBrowserViewModel) {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        archiveSelection.removeAll()
        localSelection.removeAll()
        if !searchText.isEmpty {
            searchText = ""
        }
        recompute(using: viewModel)
    }

    func handleContentsChange(
        oldContents: ArchiveContents?,
        newContents: ArchiveContents?,
        viewModel: ArchiveBrowserViewModel
    ) -> Bool {
        guard let newContents else {
            archiveSelection.removeAll()
            displayedArchiveEntries = []
            return true
        }
        if oldContents?.url.standardizedFileURL != newContents.url.standardizedFileURL {
            archiveSelection.removeAll()
        }
        recompute(using: viewModel)
        return false
    }

    func handleSearchTextChange(_ newValue: String, using viewModel: ArchiveBrowserViewModel) {
        searchDebounceTask?.cancel()
        if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recompute(using: viewModel)
        } else {
            searchDebounceTask = Task { @MainActor [weak self, weak viewModel] in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self, let viewModel else { return }
                self.recompute(using: viewModel)
            }
        }
    }

    func clearSearch(using viewModel: ArchiveBrowserViewModel) {
        searchDebounceTask?.cancel()
        searchText = ""
        recompute(using: viewModel)
    }

    func cancelPendingTasks() {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
    }

    // MARK: - Semantic Archive Commands (List & Icons Parity)

    func openArchiveEntry(_ entry: ArchiveEntry, viewModel: ArchiveBrowserViewModel) {
        let action = BrowserListingEngine.resolveArchiveOpen(
            entry: entry,
            isEditable: viewModel.contents?.isEditable == true
        )
        dispatchArchiveAction(action, viewModel: viewModel)
    }

    @discardableResult
    func handleArchiveShortcut(
        _ shortcut: BrowserArchiveShortcut,
        viewModel: ArchiveBrowserViewModel
    ) -> Bool {
        let action = BrowserListingEngine.resolveArchiveShortcut(
            shortcut,
            selection: archiveSelection,
            visibleEntries: displayedArchiveEntries,
            hasRootEntries: viewModel.contents?.rootEntries.isEmpty == false,
            isEditable: viewModel.contents?.isEditable == true,
            isPreviewOpen: viewModel.previewURL != nil,
            isBusy: viewModel.isBusy || viewModel.isLoading
        )
        return dispatchArchiveAction(action, viewModel: viewModel)
    }

    func archiveContextCapabilities(
        for clickedEntry: ArchiveEntry,
        isEditable: Bool
    ) -> ArchiveContextMenuCapabilities {
        BrowserListingEngine.archiveContextCapabilities(
            clickedEntry: clickedEntry,
            selection: archiveSelection,
            visibleEntries: displayedArchiveEntries,
            isEditable: isEditable
        )
    }

    @discardableResult
    private func dispatchArchiveAction(
        _ action: BrowserArchiveAction,
        viewModel: ArchiveBrowserViewModel
    ) -> Bool {
        switch action {
        case .dismissPreview:
            viewModel.previewURL = nil
            return true
        case .previewEntry(let entry):
            Task { await viewModel.previewEntry(entry) }
            return true
        case .editEntry(let entry):
            Task { await viewModel.openEntryForEditing(entry) }
            return true
        case .openDirectory(let path):
            clearSearch(using: viewModel)
            viewModel.navigateToArchiveDirectory(path)
            return true
        case .openNestedArchive(let entry):
            clearSearch(using: viewModel)
            Task { await viewModel.openNestedArchive(entry) }
            return true
        case .extractAll:
            viewModel.presentExtractAllPanel()
            return true
        case .deleteEntries(let paths):
            archiveSelection.removeAll()
            viewModel.deleteEntries(paths)
            return true
        case .none:
            return false
        }
    }

    // MARK: - Semantic Local Commands (List & Icons Parity)

    func openLocalItem(_ item: LocalFileItem, viewModel: ArchiveBrowserViewModel) {
        dispatchLocalAction(
            BrowserListingEngine.resolveLocalOpen(item: item),
            viewModel: viewModel,
            onRequestTrash: { _ in }
        )
    }

    @discardableResult
    func handleLocalShortcut(
        _ shortcut: BrowserLocalShortcut,
        viewModel: ArchiveBrowserViewModel,
        onRequestTrash: ([LocalFileItem]) -> Void
    ) -> Bool {
        let action = BrowserListingEngine.resolveLocalShortcut(
            shortcut,
            selection: localSelection,
            visibleItems: displayedLocalItems,
            isPreviewOpen: viewModel.previewURL != nil
        )
        return dispatchLocalAction(action, viewModel: viewModel, onRequestTrash: onRequestTrash)
    }

    @discardableResult
    private func dispatchLocalAction(
        _ action: BrowserLocalAction,
        viewModel: ArchiveBrowserViewModel,
        onRequestTrash: ([LocalFileItem]) -> Void
    ) -> Bool {
        switch action {
        case .dismissPreview:
            viewModel.previewURL = nil
            return true
        case .previewURL(let url):
            viewModel.previewURL = url
            return true
        case .openDirectory(let url):
            Task { await viewModel.openLocalDirectory(url) }
            return true
        case .openArchive(let url):
            Task { await viewModel.openArchive(at: url) }
            return true
        case .openExternally(let url):
            NSWorkspace.shared.open(url)
            return true
        case .requestTrash(let items):
            onRequestTrash(items)
            return true
        case .none:
            return false
        }
    }
}
