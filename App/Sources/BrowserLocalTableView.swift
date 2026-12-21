import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct BrowserLocalTableView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let displayedItems: [LocalFileItem]
    let trimmedSearchQuery: String
    @Binding var selection: Set<LocalFileItem.ID>
    @Binding var sortOrder: [KeyPathComparator<LocalFileItem>]
    let onClearFilter: () -> Void
    let onCompress: ([URL]) -> Void
    let onShowInfo: (LocalFileItem) -> Void
    let onRequestTrash: ([LocalFileItem]) -> Void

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
            Table(of: LocalFileItem.self, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { item in
                    HStack(spacing: 8) {
                        LocalSystemFileIconView(item: item, size: 18)
                        Text(item.name)
                            .font(.body)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        openLocalItem(item)
                    }
                }
                .width(min: 240, ideal: 340)

                TableColumn("Size", value: \.sortableSize) { item in
                    Group {
                        if let size = item.fileSize {
                            Text(AppFormatters.formatBytes(size))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 80, ideal: 100)

                TableColumn("Kind", value: \.kindDescription) { item in
                    let isSelected = selection.contains(item.id)
                    Text(item.kindDescription)
                        .foregroundStyle(isSelected ? .primary : (item.isArchive ? CrateLoomTheme.brandPrimary : .secondary))
                        .lineLimit(1)
                }
                .width(min: 100, ideal: 130)

                TableColumn("Modified", value: \.sortableModifiedTime) { item in
                    if let date = item.modifiedDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                }
                .width(min: 140, ideal: 170)
            } rows: {
                ForEach(displayedItems) { item in
                    TableRow(item)
                        .draggable(item.url)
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
            .accessibilityIdentifier(AccessibilityID.localFilesTable)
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
            Task {
                await viewModel.openLocalDirectory(item.url)
            }
        } else if item.isArchive {
            Task {
                await viewModel.openArchive(at: item.url)
            }
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }
}
