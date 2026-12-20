import AppKit
import CrateLoomCore
import SwiftUI

struct BrowserArchiveTableView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let contents: ArchiveContents
    let visibleEntries: [ArchiveEntry]
    let isSearching: Bool
    let trimmedSearchQuery: String
    @Binding var selection: Set<ArchiveEntry.ID>
    @Binding var sortOrder: [KeyPathComparator<ArchiveEntry>]
    let onClearSearch: () -> Void
    let onStartRename: (ArchiveEntry) -> Void
    let onStartNewFolder: (String) -> Void
    let onDropIntoFolder: ([NSItemProvider], String) -> Bool

    var body: some View {
        let currentDir = viewModel.currentArchiveDirectoryPath

        VStack(spacing: 0) {
            if isSearching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CrateLoomTheme.brandPrimary)
                    Text("\(visibleEntries.count) matches across Archive for \"\(trimmedSearchQuery)\"")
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
                            .buttonStyle(.bordered)
                    }
                } else {
                    let isRoot = currentDir.isEmpty
                    ModernEmptyStateView(
                        systemImage: isRoot ? "archivebox" : "folder",
                        title: isRoot ? "Empty Archive" : "Empty Folder",
                        subtitle: contents.isEditable
                            ? (isRoot
                               ? String(localized: "Drop files here or use Add Files to add Entries to this Archive.")
                               : String(localized: "Drop files here or use Add Files to add Entries to this folder."))
                            : (isRoot
                               ? String(localized: "This Archive contains no Entries.")
                               : String(localized: "This folder contains no Entries."))
                    ) {
                        Button("Go Up") {
                            Task {
                                await viewModel.stepUp()
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                ArchiveEntriesNSTableView(
                    viewModel: viewModel,
                    contents: contents,
                    visibleEntries: visibleEntries,
                    isSearching: isSearching,
                    selection: $selection,
                    sortOrder: $sortOrder,
                    onClearSearch: onClearSearch,
                    onStartRename: onStartRename,
                    onStartNewFolder: onStartNewFolder,
                    onDropIntoFolder: onDropIntoFolder
                )
            }
        }
    }
}

/// Native AppKit `NSTableView` wrapper providing multi-selection `NSFilePromiseProvider` drag-out,
/// drag-in onto folders, column sorting, context menus, and keyboard shortcuts.
private struct ArchiveEntriesNSTableView: NSViewRepresentable {
    let viewModel: ArchiveBrowserViewModel
    let contents: ArchiveContents
    let visibleEntries: [ArchiveEntry]
    let isSearching: Bool
    @Binding var selection: Set<ArchiveEntry.ID>
    @Binding var sortOrder: [KeyPathComparator<ArchiveEntry>]
    let onClearSearch: () -> Void
    let onStartRename: (ArchiveEntry) -> Void
    let onStartNewFolder: (String) -> Void
    let onDropIntoFolder: ([NSItemProvider], String) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let tableView = ArchiveKeyHandlingTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.rowHeight = 26
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setAccessibilityIdentifier("ArchiveEntriesTable")

        let nameColumn = NSTableColumn(identifier: ColumnID.name)
        nameColumn.title = String(localized: "Name")
        nameColumn.width = 240
        nameColumn.minWidth = 160
        nameColumn.resizingMask = [.autoresizingMask, .userResizingMask]
        nameColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.name, ascending: true)

        let sizeColumn = NSTableColumn(identifier: ColumnID.size)
        sizeColumn.title = String(localized: "Size")
        sizeColumn.width = 86
        sizeColumn.minWidth = 72
        sizeColumn.headerCell.alignment = .right
        sizeColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.size, ascending: true)

        let compressedColumn = NSTableColumn(identifier: ColumnID.compressed)
        compressedColumn.title = String(localized: "Compressed")
        compressedColumn.width = 90
        compressedColumn.minWidth = 76
        compressedColumn.headerCell.alignment = .right
        compressedColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.compressed, ascending: true)

        let modifiedColumn = NSTableColumn(identifier: ColumnID.modified)
        modifiedColumn.title = String(localized: "Modified")
        modifiedColumn.width = 140
        modifiedColumn.minWidth = 120
        modifiedColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.modified, ascending: true)

        tableView.addTableColumn(nameColumn)
        tableView.addTableColumn(sizeColumn)
        tableView.addTableColumn(compressedColumn)
        tableView.addTableColumn(modifiedColumn)

        let coordinator = context.coordinator
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        tableView.target = coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)
        tableView.keyEventHandler = { [weak coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }

        let contextMenu = NSMenu()
        contextMenu.delegate = coordinator
        tableView.menu = contextMenu

        coordinator.tableView = tableView
        scrollView.documentView = tableView
        coordinator.syncSortDescriptors(from: sortOrder)
        coordinator.syncSelection(from: selection)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let entriesChanged = coordinator.parent.visibleEntries != visibleEntries
            || coordinator.parent.isSearching != isSearching
        coordinator.parent = self
        coordinator.updateErrorHandler()

        if entriesChanged {
            coordinator.tableView?.reloadData()
        }
        coordinator.syncSortDescriptors(from: sortOrder)
        coordinator.syncSelection(from: selection)
    }

    private enum ColumnID {
        static let name = NSUserInterfaceItemIdentifier("NameColumn")
        static let size = NSUserInterfaceItemIdentifier("SizeColumn")
        static let compressed = NSUserInterfaceItemIdentifier("CompressedColumn")
        static let modified = NSUserInterfaceItemIdentifier("ModifiedColumn")
    }

    private enum SortKey {
        static let name = "name"
        static let size = "size"
        static let compressed = "compressed"
        static let modified = "modified"
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: ArchiveEntriesNSTableView
        weak var tableView: NSTableView?
        private let promiseCoordinator = ArchiveFilePromiseCoordinator()
        private var isSyncingSelection = false
        private var isSyncingSort = false

        init(parent: ArchiveEntriesNSTableView) {
            self.parent = parent
            super.init()
            updateErrorHandler()
        }

        func updateErrorHandler() {
            let vm = parent.viewModel
            promiseCoordinator.setErrorHandler { entry, error in
                vm.reportDragOutError(entry: entry, error: error)
            }
        }

        // MARK: - NSTableViewDataSource

        func numberOfRows(in tableView: NSTableView) -> Int {
            parent.visibleEntries.count
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard row >= 0, row < parent.visibleEntries.count else { return nil }
            let entry = parent.visibleEntries[row]
            return parent.viewModel.makeFilePromiseProvider(for: entry, delegate: promiseCoordinator)
        }

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: any NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            guard parent.contents.isEditable,
                  dropOperation == .on,
                  row >= 0, row < parent.visibleEntries.count,
                  parent.visibleEntries[row].isDirectory
            else {
                return []
            }
            return .copy
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: any NSDraggingInfo,
            row: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            guard parent.contents.isEditable,
                  row >= 0, row < parent.visibleEntries.count
            else {
                return false
            }
            let entry = parent.visibleEntries[row]
            guard entry.isDirectory else { return false }

            let urls = (info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL]) ?? []
            guard !urls.isEmpty else { return false }

            let providers = urls.compactMap { NSItemProvider(contentsOf: $0) }
            guard !providers.isEmpty else { return false }
            return parent.onDropIntoFolder(providers, entry.path)
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isSyncingSort, let primary = tableView.sortDescriptors.first else { return }
            let order: SortOrder = primary.ascending ? .forward : .reverse
            let comparator: KeyPathComparator<ArchiveEntry>
            switch primary.key {
            case SortKey.size:
                comparator = KeyPathComparator(\ArchiveEntry.uncompressedSize, order: order)
            case SortKey.compressed:
                comparator = KeyPathComparator(\ArchiveEntry.sortableCompressedSize, order: order)
            case SortKey.modified:
                comparator = KeyPathComparator(\ArchiveEntry.sortableModifiedTime, order: order)
            default:
                comparator = KeyPathComparator(\ArchiveEntry.name, order: order)
            }
            parent.sortOrder = [comparator]
        }

        // MARK: - NSTableViewDelegate

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row >= 0, row < parent.visibleEntries.count, let columnID = tableColumn?.identifier else {
                return nil
            }
            let entry = parent.visibleEntries[row]

            switch columnID {
            case ColumnID.name:
                let cellID = NSUserInterfaceItemIdentifier("ArchiveNameCell")
                let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? ArchiveNameCellView)
                    ?? ArchiveNameCellView(identifier: cellID)
                cell.configure(entry: entry, isSearching: parent.isSearching)
                return cell

            case ColumnID.size:
                let text = entry.isDirectory ? "—" : AppFormatters.formatBytes(entry.uncompressedSize)
                return makeTextCell(
                    in: tableView,
                    identifier: "ArchiveSizeCell",
                    text: text,
                    alignment: .right,
                    color: entry.isDirectory ? .tertiaryLabelColor : .labelColor
                )

            case ColumnID.compressed:
                let text: String
                let color: NSColor
                if entry.isDirectory {
                    text = "—"
                    color = .tertiaryLabelColor
                } else if let compressed = entry.compressedSize {
                    text = AppFormatters.formatBytes(compressed)
                    color = .secondaryLabelColor
                } else {
                    text = "—"
                    color = .tertiaryLabelColor
                }
                return makeTextCell(
                    in: tableView,
                    identifier: "ArchiveCompressedCell",
                    text: text,
                    alignment: .right,
                    color: color
                )

            case ColumnID.modified:
                let text = entry.modifiedDate?.formatted(date: .abbreviated, time: .shortened) ?? "—"
                let color: NSColor = entry.modifiedDate == nil ? .tertiaryLabelColor : .secondaryLabelColor
                return makeTextCell(
                    in: tableView,
                    identifier: "ArchiveModifiedCell",
                    text: text,
                    alignment: .left,
                    color: color
                )

            default:
                return nil
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tableView else { return }
            let entries = parent.visibleEntries
            var selectedIDs = Set<ArchiveEntry.ID>()
            for row in tableView.selectedRowIndexes where row >= 0 && row < entries.count {
                selectedIDs.insert(entries[row].id)
            }
            if parent.selection != selectedIDs {
                parent.selection = selectedIDs
            }
        }

        // MARK: - Sync Helpers

        func syncSelection(from selection: Set<ArchiveEntry.ID>) {
            guard let tableView else { return }
            var desired = IndexSet()
            for (index, entry) in parent.visibleEntries.enumerated() where selection.contains(entry.id) {
                desired.insert(index)
            }
            guard tableView.selectedRowIndexes != desired else { return }
            isSyncingSelection = true
            tableView.selectRowIndexes(desired, byExtendingSelection: false)
            isSyncingSelection = false
        }

        func syncSortDescriptors(from sortOrder: [KeyPathComparator<ArchiveEntry>]) {
            guard let tableView, let first = sortOrder.first else { return }
            let ascending = first.order == .forward
            let key: String
            switch first.keyPath {
            case \ArchiveEntry.uncompressedSize:
                key = SortKey.size
            case \ArchiveEntry.sortableCompressedSize:
                key = SortKey.compressed
            case \ArchiveEntry.sortableModifiedTime:
                key = SortKey.modified
            default:
                key = SortKey.name
            }
            let desired = [NSSortDescriptor(key: key, ascending: ascending)]
            guard tableView.sortDescriptors != desired else { return }
            isSyncingSort = true
            tableView.sortDescriptors = desired
            isSyncingSort = false
        }

        // MARK: - Actions & Keyboard Shortcuts

        @objc func handleDoubleClick() {
            guard let tableView else { return }
            let row = tableView.clickedRow
            guard row >= 0, row < parent.visibleEntries.count else { return }
            openEntry(parent.visibleEntries[row])
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Space -> Quick Look preview toggle
            if event.keyCode == 49 && modifiers.isEmpty {
                if parent.viewModel.previewURL != nil {
                    parent.viewModel.previewURL = nil
                    return true
                }
                guard parent.selection.count == 1,
                      let onlyID = parent.selection.first,
                      let entry = parent.viewModel.entry(for: onlyID),
                      !entry.isDirectory
                else {
                    return false
                }
                Task { await parent.viewModel.previewEntry(entry) }
                return true
            }

            // Return or Cmd+Down -> Open single selected Entry
            if (event.keyCode == 36 || event.keyCode == 76) && modifiers.isEmpty
                || (event.keyCode == 125 && modifiers == .command)
            {
                return openSingleSelectedEntry()
            }

            // Cmd+Delete -> Delete selected Entries in Editable Archive
            if event.keyCode == 51 && modifiers == .command {
                guard parent.contents.isEditable,
                      !parent.viewModel.isBusy,
                      !parent.selection.isEmpty
                else {
                    return false
                }
                let paths = Array(parent.selection)
                parent.selection.removeAll()
                parent.viewModel.deleteEntries(paths)
                return true
            }

            return false
        }

        private func openSingleSelectedEntry() -> Bool {
            guard parent.selection.count == 1,
                  let onlyID = parent.selection.first,
                  let entry = parent.viewModel.entry(for: onlyID)
            else {
                return false
            }
            guard entry.isDirectory || entry.isNestedArchive || parent.contents.isEditable else {
                return false
            }
            openEntry(entry)
            return true
        }

        private func openEntry(_ entry: ArchiveEntry) {
            if entry.isDirectory {
                parent.onClearSearch()
                parent.viewModel.navigateToArchiveDirectory(entry.path)
            } else if entry.isNestedArchive {
                parent.onClearSearch()
                Task { await parent.viewModel.openNestedArchive(entry) }
            } else if parent.contents.isEditable {
                Task { await parent.viewModel.openEntryForEditing(entry) }
            }
        }

        // MARK: - Context Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView else { return }
            let clickedRow = tableView.clickedRow
            guard clickedRow >= 0, clickedRow < parent.visibleEntries.count else { return }
            let entry = parent.visibleEntries[clickedRow]

            if entry.isDirectory {
                let openItem = NSMenuItem(
                    title: String(localized: "Open Folder"),
                    action: #selector(contextOpenFolder(_:)),
                    keyEquivalent: ""
                )
                openItem.target = self
                openItem.representedObject = entry
                menu.addItem(openItem)
            } else {
                if entry.isNestedArchive {
                    let nestedItem = NSMenuItem(
                        title: String(localized: "Open Nested Archive"),
                        action: #selector(contextOpenNestedArchive(_:)),
                        keyEquivalent: ""
                    )
                    nestedItem.target = self
                    nestedItem.representedObject = entry
                    menu.addItem(nestedItem)
                }
                let previewItem = NSMenuItem(
                    title: String(localized: "Quick Look"),
                    action: #selector(contextQuickLook(_:)),
                    keyEquivalent: ""
                )
                previewItem.target = self
                previewItem.representedObject = entry
                menu.addItem(previewItem)
            }

            let extractItem = NSMenuItem(
                title: String(localized: "Extract…"),
                action: #selector(contextExtract(_:)),
                keyEquivalent: ""
            )
            extractItem.target = self
            extractItem.representedObject = entry
            menu.addItem(extractItem)

            if parent.contents.isEditable {
                menu.addItem(.separator())
                if !entry.isDirectory {
                    let editItem = NSMenuItem(
                        title: String(localized: "Edit in Default App"),
                        action: #selector(contextEdit(_:)),
                        keyEquivalent: ""
                    )
                    editItem.target = self
                    editItem.representedObject = entry
                    menu.addItem(editItem)
                }

                let renameItem = NSMenuItem(
                    title: String(localized: "Rename…"),
                    action: #selector(contextRename(_:)),
                    keyEquivalent: ""
                )
                renameItem.target = self
                renameItem.representedObject = entry
                menu.addItem(renameItem)

                if entry.isDirectory {
                    let newFolderItem = NSMenuItem(
                        title: String(localized: "New Folder Inside…"),
                        action: #selector(contextNewFolder(_:)),
                        keyEquivalent: ""
                    )
                    newFolderItem.target = self
                    newFolderItem.representedObject = entry
                    menu.addItem(newFolderItem)
                }

                let deleteItem = NSMenuItem(
                    title: String(localized: "Delete"),
                    action: #selector(contextDelete(_:)),
                    keyEquivalent: ""
                )
                deleteItem.target = self
                deleteItem.representedObject = entry
                menu.addItem(deleteItem)
            }
        }

        @objc private func contextOpenFolder(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            parent.onClearSearch()
            parent.viewModel.navigateToArchiveDirectory(entry.path)
        }

        @objc private func contextOpenNestedArchive(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            parent.onClearSearch()
            Task { await parent.viewModel.openNestedArchive(entry) }
        }

        @objc private func contextQuickLook(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            Task { await parent.viewModel.previewEntry(entry) }
        }

        @objc private func contextExtract(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            let targetIDs: Set<ArchiveEntry.ID> = parent.selection.contains(entry.id)
                ? parent.selection
                : [entry.id]
            parent.viewModel.presentExtractSelectedPanel(entryIDs: targetIDs)
        }

        @objc private func contextEdit(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            Task { await parent.viewModel.openEntryForEditing(entry) }
        }

        @objc private func contextRename(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            parent.onStartRename(entry)
        }

        @objc private func contextNewFolder(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            parent.onStartNewFolder(entry.path)
        }

        @objc private func contextDelete(_ sender: NSMenuItem) {
            guard let entry = sender.representedObject as? ArchiveEntry else { return }
            let targetPaths: [String] = parent.selection.contains(entry.id)
                ? Array(parent.selection)
                : [entry.path]
            for path in targetPaths {
                parent.selection.remove(path)
            }
            parent.viewModel.deleteEntries(targetPaths)
        }

        // MARK: - Cell Factory

        private func makeTextCell(
            in tableView: NSTableView,
            identifier: String,
            text: String,
            alignment: NSTextAlignment,
            color: NSColor
        ) -> NSTableCellView {
            let id = NSUserInterfaceItemIdentifier(identifier)
            let cell: NSTableCellView
            let label: NSTextField
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView,
               let existingField = reused.textField
            {
                cell = reused
                label = existingField
            } else {
                cell = NSTableCellView()
                cell.identifier = id
                label = NSTextField(labelWithString: "")
                label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                label.lineBreakMode = .byTruncatingTail
                label.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(label)
                cell.textField = label
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                    label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            }
            label.stringValue = text
            label.alignment = alignment
            label.textColor = color
            return cell
        }
    }
}

private final class ArchiveKeyHandlingTableView: NSTableView {
    var keyEventHandler: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if keyEventHandler?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

private final class ArchiveNameCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let lockIconView = NSImageView()
    private let pathLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        lockIconView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Encrypted Entry")
        lockIconView.contentTintColor = .systemOrange
        lockIconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        lockIconView.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, nameLabel, lockIconView, pathLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        self.imageView = iconView
        self.textField = nameLabel

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            lockIconView.widthAnchor.constraint(equalToConstant: 12),
            lockIconView.heightAnchor.constraint(equalToConstant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(entry: ArchiveEntry, isSearching: Bool) {
        iconView.image = SystemFileIconCache.shared.icon(for: entry)
        nameLabel.stringValue = entry.name
        lockIconView.isHidden = !entry.isEncrypted
        pathLabel.stringValue = entry.path
        pathLabel.isHidden = !isSearching
    }
}
