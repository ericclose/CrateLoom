import AppKit
import CrateLoomCore
import SwiftUI

struct LocalBrowserToolbarContent: ToolbarContent {
    let selectedItems: [LocalFileItem]
    let selectedArchives: [LocalFileItem]
    let selectedRegularFiles: [LocalFileItem]
    let onCompress: () -> Void
    let onExtract: (Bool, ExtractionStrategy) -> Void
    let onShowInfo: (LocalFileItem) -> Void
    let onRevealInFinder: () -> Void
    let onRequestTrash: () -> Void

    private var areAllSelectedArchives: Bool {
        !selectedItems.isEmpty && selectedArchives.count == selectedItems.count
    }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: onCompress) {
                Label("Compress…", systemImage: "archivebox.fill")
            }
            .help(selectedItems.isEmpty
                  ? "Choose files or folders to compress"
                  : "Compress selected items into an Archive")

            Menu {
                Button("Extract Here (Smart)") {
                    onExtract(false, .smart)
                }
                Button("Extract to Folder") {
                    onExtract(false, .forcedFolder)
                }
                Button("Extract to…") {
                    onExtract(true, .smart)
                }
            } label: {
                Label("Extract", systemImage: "shippingbox.and.arrow.backward")
            }
            .disabled(!areAllSelectedArchives)
            .help("Extract selected Archive(s)")

            Button {
                ArchiveConversionWindowController.shared.present(archiveURLs: selectedArchives.map(\.url))
            } label: {
                Label("Convert…", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!areAllSelectedArchives)
            .help("Convert selected Archive(s) to another format")

            Button {
                IntegrityTestWindowController.shared.present(archiveURLs: selectedArchives.map(\.url))
            } label: {
                Label("Test", systemImage: "checklist.checked")
            }
            .disabled(!areAllSelectedArchives)
            .help("Run Archive Integrity Test on selected Archive(s)")

            Button {
                ChecksumWindowController.shared.present(
                    urls: selectedRegularFiles.map(\.url),
                    algorithm: .all
                )
            } label: {
                Label("Checksum", systemImage: "number")
            }
            .disabled(selectedRegularFiles.isEmpty)
            .help("Compute Checksums for selected file(s)")
        }

        ToolbarItem(placement: .automatic) {
            ToolbarGroupDivider()
        }

        ToolbarItemGroup(placement: .automatic) {
            Button {
                if selectedItems.count == 1, let only = selectedItems.first {
                    onShowInfo(only)
                }
            } label: {
                Label("Info", systemImage: "info.circle")
            }
            .disabled(selectedItems.count != 1)
            .keyboardShortcut("i", modifiers: .command)
            .help("Show Info for selected item (⌘I)")

            Button(action: onRevealInFinder) {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .help("Reveal selected item(s) or current folder in Finder")

            Button(role: .destructive, action: onRequestTrash) {
                Label("Move to Trash", systemImage: "trash")
            }
            .disabled(selectedItems.isEmpty)
            .help("Move selected item(s) to Trash")
        }
    }
}

private struct ToolbarGroupDivider: View {
    var body: some View {
        Divider()
            .frame(height: 16)
            .opacity(0.35)
            .accessibilityHidden(true)
    }
}

struct ArchiveBrowserToolbarContent: ToolbarContent {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let contents: ArchiveContents
    @Binding var selection: Set<ArchiveEntry.ID>
    let onShowInfo: () -> Void
    let onNewFolder: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !contents.isEditable {
                StatusPillBadge(
                    String(localized: "Read-Only"),
                    systemImage: "lock.fill",
                    color: .orange
                )
                .help("Read-Only Archive: browsing and extraction only")
            }

            if contents.hasEncryptedEntries {
                if viewModel.isSessionUnlocked {
                    StatusPillBadge(
                        String(localized: "Unlocked"),
                        systemImage: "lock.open.fill",
                        color: .green
                    )
                    .help("Unlocked for this Archive Session (cleared when window closes)")
                } else {
                    Button {
                        viewModel.requestUnlockForCurrentArchive()
                    } label: {
                        Label("Unlock", systemImage: "key.fill")
                    }
                    .help("Enter password for encrypted Entries in this Archive")
                }
            }

            Button {
                viewModel.presentExtractAllPanel()
            } label: {
                Label("Extract All", systemImage: "shippingbox.and.arrow.backward")
                    .labelStyle(.titleAndIcon)
            }
            .disabled(viewModel.isBusy)
            .help("Smart Extraction of the entire Archive")

            if !selection.isEmpty {
                Button {
                    viewModel.presentExtractSelectedPanel(entryIDs: selection)
                } label: {
                    Label("Extract Selected", systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.isBusy)
                .help("Extract only the selected Entries")
            }

            Button {
                viewModel.testCurrentArchive()
            } label: {
                Label("Test", systemImage: "checklist.checked")
            }
            .disabled(viewModel.isBusy)
            .help("Run Archive Integrity Test")
        }

        if contents.isEditable {
            ToolbarItem(placement: .automatic) {
                ToolbarGroupDivider()
            }

            ToolbarItemGroup(placement: .automatic) {
                Button {
                    viewModel.presentAddFilesPanel(targetDirectory: viewModel.currentArchiveDirectoryPath)
                } label: {
                    Label("Add Files", systemImage: "doc.badge.plus")
                }
                .disabled(viewModel.isBusy)
                .help("Add files or folders into the current directory")

                Button(action: onNewFolder) {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .disabled(viewModel.isBusy)
                .help("Create a new folder in the current directory")

                if !selection.isEmpty {
                    Button(role: .destructive) {
                        let paths = Array(selection)
                        selection.removeAll()
                        viewModel.deleteEntries(paths)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(viewModel.isBusy)
                    .help("Delete selected Entries from this Archive")
                }
            }
        }

        ToolbarItem(placement: .automatic) {
            ToolbarGroupDivider()
        }

        ToolbarItemGroup(placement: .automatic) {
            if let previewableEntry = viewModel.previewableEntry(for: selection) {
                Button {
                    Task {
                        await viewModel.previewEntry(previewableEntry)
                    }
                } label: {
                    Label("Quick Look", systemImage: "eye")
                }
                .help("Preview selected Entry with Quick Look (Space)")
            }

            Button(action: onShowInfo) {
                Label("Info", systemImage: "info.circle")
            }
            .keyboardShortcut("i", modifiers: .command)
            .help("Show Archive Info and Checksums (⌘I)")

            if contents.format == .zip {
                Picker("Encoding", selection: Binding(
                    get: { viewModel.selectedEncoding },
                    set: { newEncoding in
                        Task {
                            await viewModel.reload(with: newEncoding)
                        }
                    }
                )) {
                    ForEach(FilenameEncoding.allCases) { encoding in
                        Text(LocalizedStringKey(encoding.displayName)).tag(encoding)
                    }
                }
                .pickerStyle(.menu)
                .help("Filename encoding for legacy ZIP Archives")
            }
        }
    }
}
