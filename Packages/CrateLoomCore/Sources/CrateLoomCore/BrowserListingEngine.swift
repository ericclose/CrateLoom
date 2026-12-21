import Foundation

/// Keyboard shortcuts handled consistently across Archive List and Icons views.
public enum BrowserArchiveShortcut: Sendable, Equatable {
    case space
    case returnKey
    case commandDown
    case commandDelete
}

/// Semantic intent resolved from an Archive keyboard shortcut or double-click.
public enum BrowserArchiveAction: Sendable, Equatable {
    case dismissPreview
    case previewEntry(ArchiveEntry)
    case editEntry(ArchiveEntry)
    case openDirectory(String)
    case openNestedArchive(ArchiveEntry)
    case extractAll
    case deleteEntries([String])
    case none
}

/// Keyboard shortcuts handled consistently across Local List and Icons views.
public enum BrowserLocalShortcut: Sendable, Equatable {
    case space
    case returnKey
    case commandDown
    case commandDelete
}

/// Semantic intent resolved from a Local keyboard shortcut or double-click.
public enum BrowserLocalAction: Sendable, Equatable {
    case dismissPreview
    case previewURL(URL)
    case openDirectory(URL)
    case openArchive(URL)
    case openExternally(URL)
    case requestTrash([LocalFileItem])
    case none
}

/// Context-menu action eligibility for an Archive Entry in both List (`NSMenu`) and Icons (SwiftUI) views.
public struct ArchiveContextMenuCapabilities: Sendable, Equatable {
    public let targetEntries: [ArchiveEntry]
    public let canOpenFolder: Bool
    public let canOpenNestedArchive: Bool
    public let canQuickLook: Bool
    public let canExtract: Bool
    public let canEditInDefaultApp: Bool
    public let canRename: Bool
    public let canCreateFolderInside: Bool
    public let canDelete: Bool

    public init(
        targetEntries: [ArchiveEntry],
        canOpenFolder: Bool,
        canOpenNestedArchive: Bool,
        canQuickLook: Bool,
        canExtract: Bool,
        canEditInDefaultApp: Bool,
        canRename: Bool,
        canCreateFolderInside: Bool,
        canDelete: Bool
    ) {
        self.targetEntries = targetEntries
        self.canOpenFolder = canOpenFolder
        self.canOpenNestedArchive = canOpenNestedArchive
        self.canQuickLook = canQuickLook
        self.canExtract = canExtract
        self.canEditInDefaultApp = canEditInDefaultApp
        self.canRename = canRename
        self.canCreateFolderInside = canCreateFolderInside
        self.canDelete = canDelete
    }
}

/// Pure listing derivation and semantic item-interaction command engine shared by
/// Unified File Browser List and Icons views.
public enum BrowserListingEngine {
    /// Derives sorted visible Archive Entries and reconciles selection to visible IDs.
    public static func deriveArchiveListing(
        contents: ArchiveContents,
        directoryPath: String,
        searchQuery: String,
        sortSpec: BrowserSortSpec,
        currentSelection: Set<ArchiveEntry.ID>
    ) -> (entries: [ArchiveEntry], reconciledSelection: Set<ArchiveEntry.ID>, isSearching: Bool) {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSearching = !trimmed.isEmpty
        let sorted: [ArchiveEntry]
        if isSearching {
            let baseEntries = contents.searchEntries(matching: searchQuery, sorted: false)
            sorted = ArchiveContents.sortEntries(baseEntries, by: sortSpec)
        } else {
            let baseEntries = contents.entries(inDirectory: directoryPath)
            sorted = ArchiveContents.sortEntries(baseEntries, by: sortSpec)
        }
        let reconciled: Set<ArchiveEntry.ID>
        if currentSelection.isEmpty {
            reconciled = []
        } else {
            let visibleIDs = Set(sorted.map(\.id))
            reconciled = currentSelection.intersection(visibleIDs)
        }
        return (sorted, reconciled, isSearching)
    }

    /// Derives filtered and sorted local filesystem items and reconciles selection to visible IDs.
    public static func deriveLocalListing(
        items: [LocalFileItem],
        searchQuery: String,
        sortSpec: BrowserSortSpec,
        currentSelection: Set<LocalFileItem.ID>
    ) -> (items: [LocalFileItem], reconciledSelection: Set<LocalFileItem.ID>, isFiltering: Bool) {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFiltering = !trimmed.isEmpty
        let filtered = LocalDirectoryListing.filterItems(items, matching: searchQuery)
        let sorted = LocalDirectoryListing.sortItems(filtered, by: sortSpec)
        let visibleIDs = Set(sorted.map(\.id))
        return (sorted, currentSelection.intersection(visibleIDs), isFiltering)
    }

    /// Resolves opening a single Archive Entry (directory, Nested Archive, or external edit for Editable Archives).
    public static func resolveArchiveOpen(entry: ArchiveEntry, isEditable: Bool) -> BrowserArchiveAction {
        if entry.isDirectory {
            return .openDirectory(entry.path)
        }
        if entry.isNestedArchive {
            return .openNestedArchive(entry)
        }
        return isEditable ? .editEntry(entry) : .none
    }

    /// Resolves an Archive keyboard shortcut identically across List and Icons views.
    public static func resolveArchiveShortcut(
        _ shortcut: BrowserArchiveShortcut,
        selection: Set<ArchiveEntry.ID>,
        visibleEntries: [ArchiveEntry],
        hasRootEntries: Bool,
        isEditable: Bool,
        isPreviewOpen: Bool,
        isBusy: Bool
    ) -> BrowserArchiveAction {
        switch shortcut {
        case .space:
            if isPreviewOpen {
                return .dismissPreview
            }
            guard selection.count == 1,
                  let onlyID = selection.first,
                  let entry = visibleEntries.first(where: { $0.id == onlyID }),
                  !entry.isDirectory
            else {
                return .none
            }
            return .previewEntry(entry)

        case .returnKey:
            if selection.isEmpty {
                return (!isBusy && hasRootEntries) ? .extractAll : .none
            }
            guard selection.count == 1,
                  let onlyID = selection.first,
                  let entry = visibleEntries.first(where: { $0.id == onlyID })
            else {
                return .none
            }
            return resolveArchiveOpen(entry: entry, isEditable: isEditable)

        case .commandDown:
            guard selection.count == 1,
                  let onlyID = selection.first,
                  let entry = visibleEntries.first(where: { $0.id == onlyID })
            else {
                return .none
            }
            return resolveArchiveOpen(entry: entry, isEditable: isEditable)

        case .commandDelete:
            guard isEditable, !isBusy, !selection.isEmpty else {
                return .none
            }
            let paths = visibleEntries
                .filter { selection.contains($0.id) }
                .map(\.path)
            return paths.isEmpty ? .none : .deleteEntries(paths)
        }
    }

    /// Resolves opening a single local filesystem item (directory, Archive, or external default app).
    public static func resolveLocalOpen(item: LocalFileItem) -> BrowserLocalAction {
        if item.isDirectory {
            return .openDirectory(item.url)
        }
        if item.isArchive {
            return .openArchive(item.url)
        }
        return .openExternally(item.url)
    }

    /// Resolves a Local keyboard shortcut identically across List and Icons views.
    public static func resolveLocalShortcut(
        _ shortcut: BrowserLocalShortcut,
        selection: Set<LocalFileItem.ID>,
        visibleItems: [LocalFileItem],
        isPreviewOpen: Bool
    ) -> BrowserLocalAction {
        switch shortcut {
        case .space:
            if isPreviewOpen {
                return .dismissPreview
            }
            guard selection.count == 1,
                  let onlyID = selection.first,
                  let item = visibleItems.first(where: { $0.id == onlyID })
            else {
                return .none
            }
            return .previewURL(item.url)

        case .returnKey, .commandDown:
            guard selection.count == 1,
                  let onlyID = selection.first,
                  let item = visibleItems.first(where: { $0.id == onlyID })
            else {
                return .none
            }
            return resolveLocalOpen(item: item)

        case .commandDelete:
            let selected = visibleItems.filter { selection.contains($0.id) }
            return selected.isEmpty ? .none : .requestTrash(selected)
        }
    }

    /// Resolves Archive context-menu eligibility consistently for List and Icons views.
    public static func archiveContextCapabilities(
        clickedEntry: ArchiveEntry,
        selection: Set<ArchiveEntry.ID>,
        visibleEntries: [ArchiveEntry],
        isEditable: Bool
    ) -> ArchiveContextMenuCapabilities {
        let targets: [ArchiveEntry]
        if selection.contains(clickedEntry.id) {
            let selected = visibleEntries.filter { selection.contains($0.id) }
            targets = selected.isEmpty ? [clickedEntry] : selected
        } else {
            targets = [clickedEntry]
        }

        let isSingle = targets.count == 1
        return ArchiveContextMenuCapabilities(
            targetEntries: targets,
            canOpenFolder: isSingle && clickedEntry.isDirectory,
            canOpenNestedArchive: isSingle && clickedEntry.isNestedArchive,
            canQuickLook: isSingle && !clickedEntry.isDirectory,
            canExtract: !targets.isEmpty,
            canEditInDefaultApp: isEditable && isSingle && !clickedEntry.isDirectory,
            canRename: isEditable && isSingle,
            canCreateFolderInside: isEditable && isSingle && clickedEntry.isDirectory,
            canDelete: isEditable && !targets.isEmpty
        )
    }
}
