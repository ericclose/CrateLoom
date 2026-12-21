import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct BrowserLocalTableView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @Bindable var listingState: BrowserListingState
    let onCompress: ([URL]) -> Void
    let onShowInfo: (LocalFileItem) -> Void
    let onRequestTrash: ([LocalFileItem]) -> Void

    var body: some View {
        let displayedItems = listingState.displayedLocalItems
        if viewModel.localDirectoryError != nil || viewModel.localItems.isEmpty || displayedItems.isEmpty {
            LocalEmptyStateContent(
                viewModel: viewModel,
                trimmedSearchQuery: listingState.trimmedSearchQuery,
                onClearFilter: { listingState.clearSearch(using: viewModel) }
            )
        } else {
            Table(of: LocalFileItem.self, selection: $listingState.localSelection, sortOrder: $listingState.localSortOrder) {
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
                        listingState.openLocalItem(item, viewModel: viewModel)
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
                    let isSelected = listingState.localSelection.contains(item.id)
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
                                selection: listingState.localSelection,
                                selectedItems: listingState.selectedLocalItems,
                                onOpen: { listingState.openLocalItem($0, viewModel: viewModel) },
                                onCompress: onCompress,
                                onShowInfo: onShowInfo,
                                onRequestTrash: onRequestTrash
                            )
                        }
                }
            }
            .accessibilityIdentifier(AccessibilityID.localFilesTable)
            .onKeyPress(.space) {
                listingState.handleLocalShortcut(.space, viewModel: viewModel, onRequestTrash: onRequestTrash)
                    ? .handled : .ignored
            }
            .onKeyPress(.return) {
                listingState.handleLocalShortcut(.returnKey, viewModel: viewModel, onRequestTrash: onRequestTrash)
                    ? .handled : .ignored
            }
            .onKeyPress(keys: [.downArrow], phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                return listingState.handleLocalShortcut(.commandDown, viewModel: viewModel, onRequestTrash: onRequestTrash)
                    ? .handled : .ignored
            }
            .onKeyPress(keys: [.delete], phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                return listingState.handleLocalShortcut(.commandDelete, viewModel: viewModel, onRequestTrash: onRequestTrash)
                    ? .handled : .ignored
            }
        }
    }
}
