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
            ContentUnavailableView {
                Label("Unable to Read Folder", systemImage: "folder.badge.questionmark")
            } description: {
                Text(error)
            } actions: {
                Button("Go to Home") {
                    Task {
                        await viewModel.openLocalDirectory(viewModel.navigator.homeDirectory)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.localItems.isEmpty {
            ContentUnavailableView {
                Label("Empty Folder", systemImage: "folder")
            } description: {
                Text("This folder has no visible files or Archives.")
            } actions: {
                if viewModel.canStepUp {
                    Button("Go Up") {
                        Task {
                            await viewModel.stepUp()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayedItems.isEmpty {
            ContentUnavailableView {
                Label("No Matching Items", systemImage: "magnifyingglass")
            } description: {
                Text("No items in this folder match \"\(trimmedSearchQuery)\".")
            } actions: {
                Button("Clear Filter", action: onClearFilter)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(of: LocalFileItem.self, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { item in
                    HStack(spacing: 6) {
                        Image(systemName: localIconName(for: item))
                            .foregroundStyle(localIconColor(for: item))
                        Text(item.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        openLocalItem(item)
                    }
                }
                .width(min: 240, ideal: 340)

                TableColumn("Size", value: \.sortableSize) { item in
                    if let size = item.fileSize {
                        Text(AppFormatters.formatBytes(size))
                            .monospacedDigit()
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                .width(min: 80, ideal: 100)

                TableColumn("Kind", value: \.kindDescription) { item in
                    Text(item.kindDescription)
                        .foregroundStyle(item.isArchive ? .primary : .secondary)
                        .lineLimit(1)
                }
                .width(min: 100, ideal: 130)

                TableColumn("Modified", value: \.sortableModifiedTime) { item in
                    if let date = item.modifiedDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                    } else {
                        Text("—").foregroundStyle(.secondary)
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
                guard press.modifiers.contains(.command) else { return .ignored }
                return openSingleSelectedLocalItem()
            }
            .onKeyPress(keys: [.delete], phases: .down) { press in
                guard press.modifiers.contains(.command), !selectedItems.isEmpty else {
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

    private func localIconName(for item: LocalFileItem) -> String {
        if item.isDirectory { return "folder.fill" }
        if item.isArchive { return "archivebox.fill" }
        return "doc"
    }

    private func localIconColor(for item: LocalFileItem) -> Color {
        if item.isDirectory { return .blue }
        if item.isArchive { return .accentColor }
        return .secondary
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
