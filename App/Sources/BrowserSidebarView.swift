import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI
import UniformTypeIdentifiers

struct SidebarShortcut: Identifiable, Hashable {
    let id: String
    let title: String
    let systemImage: String
    let url: URL
}

private enum SidebarSelection: Hashable {
    case location(URL)
    case recentArchive(URL)
}

struct BrowserSidebarView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    let recentArchives: RecentArchivesStore
    private let bookmarks = SidebarBookmarksStore.shared
    @State private var isDropTargeted = false

    private var sidebarShortcuts: [SidebarShortcut] {
        let home = viewModel.navigator.homeDirectory
        return [
            SidebarShortcut(
                id: "home",
                title: String(localized: "Home"),
                systemImage: "house",
                url: home.standardizedFileURL
            ),
            SidebarShortcut(
                id: "desktop",
                title: String(localized: "Desktop"),
                systemImage: "menubar.dock.rectangle",
                url: home.appendingPathComponent("Desktop", isDirectory: true).standardizedFileURL
            ),
            SidebarShortcut(
                id: "downloads",
                title: String(localized: "Downloads"),
                systemImage: "arrow.down.circle",
                url: home.appendingPathComponent("Downloads", isDirectory: true).standardizedFileURL
            ),
            SidebarShortcut(
                id: "documents",
                title: String(localized: "Documents"),
                systemImage: "doc",
                url: home.appendingPathComponent("Documents", isDirectory: true).standardizedFileURL
            ),
        ]
    }

    private var customBookmarks: [URL] {
        let builtInPaths = Set(sidebarShortcuts.map(\.url.path))
        return bookmarks.urls.filter { !builtInPaths.contains($0.standardizedFileURL.path) }
    }

    private var currentSelection: SidebarSelection? {
        if let archiveURL = viewModel.contents?.url.standardizedFileURL {
            if recentArchives.urls.contains(where: { $0.standardizedFileURL == archiveURL }) {
                return .recentArchive(archiveURL)
            }
            return nil
        }
        if case .localDirectory(let dirURL) = viewModel.navigator.location {
            let standardized = dirURL.standardizedFileURL
            if sidebarShortcuts.contains(where: { $0.url == standardized })
                || customBookmarks.contains(where: { $0.standardizedFileURL == standardized })
            {
                return .location(standardized)
            }
        }
        return nil
    }

    private func select(_ selection: SidebarSelection) {
        switch selection {
        case .location(let url):
            guard viewModel.navigator.location != .localDirectory(url) else { return }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                if bookmarks.contains(url) {
                    bookmarks.unpin(url)
                    viewModel.errorMessage = String(
                        localized: "\"\(url.lastPathComponent)\" could not be found and was removed from Sidebar Bookmarks."
                    )
                }
                return
            }
            Task {
                await viewModel.openLocalDirectory(url)
            }
        case .recentArchive(let archiveURL):
            guard viewModel.contents?.url.standardizedFileURL != archiveURL.standardizedFileURL else {
                return
            }
            guard FileManager.default.fileExists(atPath: archiveURL.path) else {
                recentArchives.remove(archiveURL)
                viewModel.errorMessage = String(localized: "\"\(archiveURL.lastPathComponent)\" could not be found and was removed from Recent Archives.")
                return
            }
            Task {
                await viewModel.openArchive(at: archiveURL)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    sidebarSectionHeader("Locations")

                    ForEach(sidebarShortcuts) { shortcut in
                        let itemSelection = SidebarSelection.location(shortcut.url)
                        BrowserSidebarRow(
                            title: shortcut.title,
                            isSelected: currentSelection == itemSelection
                        ) {
                            Image(systemName: shortcut.systemImage)
                                .font(.system(size: 13, weight: currentSelection == itemSelection ? .semibold : .regular))
                                .foregroundStyle(currentSelection == itemSelection ? CrateLoomTheme.brandPrimary : .secondary)
                                .frame(width: 18)
                        } action: {
                            select(itemSelection)
                        }
                    }

                    ForEach(customBookmarks, id: \.self) { bookmarkURL in
                        let standardized = bookmarkURL.standardizedFileURL
                        let itemSelection = SidebarSelection.location(standardized)
                        BrowserSidebarRow(
                            title: standardized.lastPathComponent,
                            isSelected: currentSelection == itemSelection
                        ) {
                            Image(systemName: "folder")
                                .font(.system(size: 13, weight: currentSelection == itemSelection ? .semibold : .regular))
                                .foregroundStyle(currentSelection == itemSelection ? CrateLoomTheme.brandPrimary : .secondary)
                                .frame(width: 18)
                        } action: {
                            select(itemSelection)
                        }
                        .help(standardized.path)
                        .contextMenu {
                            Button("Open Folder") {
                                Task {
                                    await viewModel.openLocalDirectory(standardized)
                                }
                            }
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([standardized])
                            }
                            Divider()
                            Button("Unpin from Sidebar") {
                                bookmarks.unpin(standardized)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    sidebarSectionHeader("Recent Archives")

                    if recentArchives.urls.isEmpty {
                        Text("No Recent Archives")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(recentArchives.urls, id: \.self) { archiveURL in
                            let standardized = archiveURL.standardizedFileURL
                            let itemSelection = SidebarSelection.recentArchive(standardized)
                            BrowserSidebarRow(
                                title: archiveURL.lastPathComponent,
                                isSelected: currentSelection == itemSelection
                            ) {
                                ArchiveFormatBadgeIcon(
                                    format: ArchiveFormat.detect(from: standardized),
                                    size: 18
                                )
                            } action: {
                                select(itemSelection)
                            }
                            .help(archiveURL.path)
                            .contextMenu {
                                Button("Open Archive") {
                                    Task {
                                        await viewModel.openArchive(at: archiveURL)
                                    }
                                }
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
                                }
                                Divider()
                                Button("Remove from Recents") {
                                    recentArchives.remove(archiveURL)
                                }
                                Button("Clear Recent Archives") {
                                    recentArchives.clear()
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CrateLoomTheme.tintedSidebarSurface)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(CrateLoomTheme.brandPrimary, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleBookmarkDrop(providers)
        }
    }

    private func sidebarSectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
    }

    private func handleBookmarkDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else {
                    resolvedURL = nil
                }
                guard let url = resolvedURL?.standardizedFileURL else { return }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                      isDir.boolValue
                else {
                    return
                }
                Task { @MainActor in
                    SidebarBookmarksStore.shared.pin(url)
                }
            }
        }
        return true
    }
}

private struct BrowserSidebarRow<IconContent: View>: View {
    let title: String
    let isSelected: Bool
    @ViewBuilder let icon: () -> IconContent
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon()

                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isSelected
                            ? CrateLoomTheme.cardBackground
                            : (isHovered ? CrateLoomTheme.subtleSurface.opacity(0.6) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? CrateLoomTheme.cardBorder : Color.clear, lineWidth: 0.75)
            )
            .shadow(color: isSelected ? Color.black.opacity(0.04) : .clear, radius: 3, x: 0, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
