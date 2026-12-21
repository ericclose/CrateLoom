import AppKit
import CrateLoomCore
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
                        Task {
                            await viewModel.stepUp()
                        }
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
                        .contextMenu {
                            localContextMenu(for: item)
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
