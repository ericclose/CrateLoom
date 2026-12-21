import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

/// Compact capsule `[Icons | List]` segmented view switcher for the Unified File Browser top bar.
struct BrowserViewModeSwitcher: View {
    @Binding var viewMode: BrowserViewMode

    var body: some View {
        HStack(spacing: 2) {
            ViewModeSegmentButton(
                mode: .icons,
                systemImage: "square.grid.2x2",
                accessibilityLabel: "Icons View",
                help: "View as Icons",
                isSelected: viewMode == .icons
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    viewMode = .icons
                }
            }

            ViewModeSegmentButton(
                mode: .list,
                systemImage: "list.bullet",
                accessibilityLabel: "List View",
                help: "View as List",
                isSelected: viewMode == .list
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    viewMode = .list
                }
            }
        }
        .padding(2.5)
        .background(
            Capsule(style: .continuous)
                .fill(CrateLoomTheme.subtleSurface)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.browserViewModeSwitcher)
    }
}

private struct ViewModeSegmentButton: View {
    let mode: BrowserViewMode
    let systemImage: String
    let accessibilityLabel: LocalizedStringKey
    let help: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : (isHovered ? Color.primary : Color.secondary))
                .frame(width: 28, height: 22)
                .background {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(CrateLoomTheme.brandGradient)
                    } else if isHovered {
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(help)
    }
}

struct LocalBrowserToolbarContent: ToolbarContent {
    let selectedItems: [LocalFileItem]
    let onCompress: () -> Void
    let onShowInfo: (LocalFileItem) -> Void
    let onRequestTrash: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button(action: onCompress) {
                Label("Compress…", systemImage: "plus.rectangle.on.folder")
            }
            .help(selectedItems.isEmpty
                  ? "Choose files or folders to compress"
                  : "Compress selected items into an Archive")

            Button(role: .destructive, action: onRequestTrash) {
                Label("Move to Trash…", systemImage: "trash")
            }
            .disabled(selectedItems.isEmpty)
            .help("Move selected item(s) to Trash")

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
        }
    }
}

struct ArchiveBrowserToolbarContent: ToolbarContent {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let contents: ArchiveContents
    @Binding var selection: Set<ArchiveEntry.ID>
    let onShowInfo: () -> Void
    let onNewFolder: () -> Void

    var body: some ToolbarContent {
        if !contents.isEditable || contents.hasEncryptedEntries {
            ToolbarItemGroup(placement: .automatic) {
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
            }
        }

        if contents.isEditable {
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

                Button(role: .destructive) {
                    let paths = Array(selection)
                    selection.removeAll()
                    viewModel.deleteEntries(paths)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(selection.isEmpty || viewModel.isBusy)
                .help("Delete selected Entries from this Archive")
            }
        }

        ToolbarItemGroup(placement: .automatic) {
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
