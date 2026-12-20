import AppKit
import CrateLoomCore
import SwiftUI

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

    private var activeSelection: Binding<SidebarSelection?> {
        Binding(
            get: {
                if let archiveURL = viewModel.contents?.url.standardizedFileURL {
                    if recentArchives.urls.contains(where: { $0.standardizedFileURL == archiveURL }) {
                        return .recentArchive(archiveURL)
                    }
                    return nil
                }
                if case .localDirectory(let dirURL) = viewModel.navigator.location {
                    let standardized = dirURL.standardizedFileURL
                    if sidebarShortcuts.contains(where: { $0.url == standardized }) {
                        return .location(standardized)
                    }
                }
                return nil
            },
            set: { newValue in
                guard let newValue else { return }
                switch newValue {
                case .location(let url):
                    guard viewModel.navigator.location != .localDirectory(url) else { return }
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
        )
    }

    var body: some View {
        List(selection: activeSelection) {
            Section("Locations") {
                ForEach(sidebarShortcuts) { shortcut in
                    Label {
                        Text(shortcut.title)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: shortcut.systemImage)
                            .foregroundStyle(CrateLoomTheme.brandPrimary)
                    }
                    .tag(SidebarSelection.location(shortcut.url))
                }
            }

            Section {
                if recentArchives.urls.isEmpty {
                    Text("No Recent Archives")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(recentArchives.urls, id: \.self) { archiveURL in
                        let standardized = archiveURL.standardizedFileURL
                        HStack(spacing: 7) {
                            SystemFileIconView(
                                image: SystemFileIconCache.shared.icon(forFileURL: standardized),
                                isArchive: false,
                                size: 16
                            )
                            Text(archiveURL.lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .tag(SidebarSelection.recentArchive(standardized))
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
            } header: {
                Text("Recent Archives")
            }
        }
        .listStyle(.sidebar)
    }
}
