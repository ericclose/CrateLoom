import AppKit
import CrateLoomCore
import SwiftUI

struct SidebarShortcut: Identifiable, Hashable {
    let id: String
    let title: String
    let systemImage: String
    let url: URL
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
                url: home
            ),
            SidebarShortcut(
                id: "desktop",
                title: String(localized: "Desktop"),
                systemImage: "menubar.dock.rectangle",
                url: home.appendingPathComponent("Desktop", isDirectory: true)
            ),
            SidebarShortcut(
                id: "downloads",
                title: String(localized: "Downloads"),
                systemImage: "arrow.down.circle",
                url: home.appendingPathComponent("Downloads", isDirectory: true)
            ),
            SidebarShortcut(
                id: "documents",
                title: String(localized: "Documents"),
                systemImage: "doc",
                url: home.appendingPathComponent("Documents", isDirectory: true)
            ),
        ]
    }

    var body: some View {
        List {
            Section("Locations") {
                ForEach(sidebarShortcuts) { shortcut in
                    let isSelected = viewModel.navigator.location == .localDirectory(shortcut.url)
                    Button {
                        Task {
                            await viewModel.openLocalDirectory(shortcut.url)
                        }
                    } label: {
                        Label(shortcut.title, systemImage: shortcut.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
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
                        let isActive = viewModel.contents?.url.standardizedFileURL == archiveURL.standardizedFileURL
                        Button {
                            guard FileManager.default.fileExists(atPath: archiveURL.path) else {
                                recentArchives.remove(archiveURL)
                                viewModel.errorMessage = String(localized: "\"\(archiveURL.lastPathComponent)\" could not be found and was removed from Recent Archives.")
                                return
                            }
                            Task {
                                await viewModel.openArchive(at: archiveURL)
                            }
                        } label: {
                            Label(archiveURL.lastPathComponent, systemImage: "archivebox")
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 6)
                        .background(
                            isActive ? Color.accentColor.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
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
