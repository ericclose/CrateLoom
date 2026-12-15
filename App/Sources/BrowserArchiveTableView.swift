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
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(visibleEntries.count) \(visibleEntries.count == 1 ? "match" : "matches") across Archive for \"\(trimmedSearchQuery)\"")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Clear", action: onClearSearch)
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.4))
                Divider()
            }

            if visibleEntries.isEmpty {
                if isSearching {
                    ContentUnavailableView {
                        Label("No Matching Entries", systemImage: "magnifyingglass")
                    } description: {
                        Text("No Entries in this Archive match \"\(trimmedSearchQuery)\".")
                    } actions: {
                        Button("Clear Search", action: onClearSearch)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let isRoot = currentDir.isEmpty
                    ContentUnavailableView {
                        Label(
                            isRoot ? "Empty Archive" : "Empty Folder",
                            systemImage: isRoot ? "archivebox" : "folder"
                        )
                    } description: {
                        Text(contents.isEditable
                             ? (isRoot
                                ? "Drop files here or use Add Files to add Entries to this Archive."
                                : "Drop files here or use Add Files to add Entries to this folder.")
                             : (isRoot
                                ? "This Archive contains no Entries."
                                : "This folder contains no Entries."))
                    } actions: {
                        Button("Go Up") {
                            Task {
                                await viewModel.stepUp()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Table(of: ArchiveEntry.self, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name) { entry in
                        HStack(spacing: 6) {
                            Label(
                                entry.name,
                                systemImage: entry.isDirectory ? "folder.fill" : "doc"
                            )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            if entry.isEncrypted {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .help("Encrypted Entry")
                            }
                            if isSearching {
                                Text(entry.path)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            openEntry(entry)
                        }
                        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                            guard contents.isEditable, entry.isDirectory else { return false }
                            return onDropIntoFolder(providers, entry.path)
                        }
                    }
                    .width(min: 240, ideal: 360)

                    TableColumn("Size", value: \.uncompressedSize) { entry in
                        Text(entry.isDirectory ? "—" : AppFormatters.formatBytes(entry.uncompressedSize))
                            .monospacedDigit()
                            .foregroundStyle(entry.isDirectory ? .secondary : .primary)
                    }
                    .width(min: 80, ideal: 100)

                    TableColumn("Compressed", value: \.sortableCompressedSize) { entry in
                        if entry.isDirectory {
                            Text("—").foregroundStyle(.secondary)
                        } else if let compressed = entry.compressedSize {
                            Text(AppFormatters.formatBytes(compressed))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 80, ideal: 100)

                    TableColumn("Modified", value: \.sortableModifiedTime) { entry in
                        if let date = entry.modifiedDate {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 140, ideal: 170)
                } rows: {
                    ForEach(visibleEntries) { entry in
                        TableRow(entry)
                            .itemProvider {
                                viewModel.makeDragItemProvider(for: entry)
                            }
                            .contextMenu {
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
                                        selection.remove(entry.id)
                                        viewModel.deleteEntries([entry.path])
                                    }
                                }
                            }
                    }
                }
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
                    Task {
                        await viewModel.previewEntry(entry)
                    }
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
            Task {
                await viewModel.openNestedArchive(entry)
            }
        } else if contents.isEditable {
            Task {
                await viewModel.openEntryForEditing(entry)
            }
        }
    }
}
