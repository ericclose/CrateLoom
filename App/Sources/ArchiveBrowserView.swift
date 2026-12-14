import AppKit
import CrateLoomCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

private struct SidebarShortcut: Identifiable, Hashable {
    let id: String
    let title: String
    let systemImage: String
    let url: URL
}

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var archiveSelection: Set<ArchiveEntry.ID> = []
    @State private var localSelection: Set<LocalFileItem.ID> = []
    @State private var cachedArchiveEntries: [ArchiveEntry] = []
    @State private var cachedLocalItems: [LocalFileItem] = []
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var compressionSheetViewModel: CompressionSheetViewModel?
    @State private var isDropTargeted = false
    @State private var isShowingNewFolderAlert = false
    @State private var isShowingInfoSheet = false
    @State private var localInfoItem: LocalFileItem?
    @State private var pendingTrashItems: [LocalFileItem] = []
    @State private var newFolderName = ""
    @State private var newFolderTargetDirectory = ""
    @State private var renamingEntry: ArchiveEntry?
    @State private var renameText = ""
    @AppStorage("hasDismissedFinderOnboarding") private var hasDismissedFinderOnboarding = false
    @State private var finderStatus = FinderExtensionStatus.shared
    @State private var recentArchives = RecentArchivesStore.shared

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private var sidebarShortcuts: [SidebarShortcut] {
        let home = viewModel.navigator.homeDirectory
        return [
            SidebarShortcut(
                id: "home",
                title: "Home",
                systemImage: "house",
                url: home
            ),
            SidebarShortcut(
                id: "desktop",
                title: "Desktop",
                systemImage: "menubar.dock.rectangle",
                url: home.appendingPathComponent("Desktop", isDirectory: true)
            ),
            SidebarShortcut(
                id: "downloads",
                title: "Downloads",
                systemImage: "arrow.down.circle",
                url: home.appendingPathComponent("Downloads", isDirectory: true)
            ),
            SidebarShortcut(
                id: "documents",
                title: "Documents",
                systemImage: "doc",
                url: home.appendingPathComponent("Documents", isDirectory: true)
            ),
        ]
    }

    private var selectedLocalItems: [LocalFileItem] {
        viewModel.localItems(for: localSelection)
    }

    private var selectedLocalArchives: [LocalFileItem] {
        selectedLocalItems.filter(\.isArchive)
    }

    private var areAllSelectedLocalItemsArchives: Bool {
        !selectedLocalItems.isEmpty && selectedLocalArchives.count == selectedLocalItems.count
    }

    private var trimmedSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearchActive: Bool {
        !trimmedSearchQuery.isEmpty
    }

    private var isSearchingArchive: Bool {
        viewModel.isInArchiveMode && isSearchActive
    }

    private var selectedLocalRegularFiles: [LocalFileItem] {
        selectedLocalItems.filter(\.isRegularFile)
    }

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            detailContentView
        }
        .navigationTitle(viewModel.navigationTitle)
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            placement: .toolbar,
            prompt: viewModel.isInArchiveMode ? "Search Archive" : "Filter Folder"
        )
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let contents = viewModel.contents {
                    archiveToolbarItems(contents)
                } else {
                    localToolbarItems
                }

                Button {
                    viewModel.presentOpenPanel()
                } label: {
                    Label("Open Archive", systemImage: "folder.badge.plus")
                }
                .help("Open an Archive file (⌘O)")
            }
        }
        .alert("Operation Failed", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .confirmationDialog(
            trashConfirmationTitle,
            isPresented: Binding(
                get: { !pendingTrashItems.isEmpty },
                set: { if !$0 { pendingTrashItems = [] } }
            ),
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                let items = pendingTrashItems
                pendingTrashItems = []
                localSelection.subtract(items.map(\.id))
                viewModel.trashLocalItems(items)
            }
            Button("Cancel", role: .cancel) {
                pendingTrashItems = []
            }
        } message: {
            Text("The selected item(s) will be moved to the Trash.")
        }
        .overlay {
            if isDropTargeted {
                let isEditableOpen = viewModel.contents?.isEditable == true
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        Label(
                            isEditableOpen ? "Drop to Add to Archive" : "Drop to Open Archive or Compress",
                            systemImage: isEditableOpen ? "plus.rectangle.on.folder" : "arrow.down.doc"
                        )
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                    }
                    .padding(12)
            }
        }
        .alert("New Folder", isPresented: $isShowingNewFolderAlert) {
            TextField("Folder Name", text: $newFolderName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                viewModel.createFolder(named: newFolderName, in: newFolderTargetDirectory)
            }
            .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert(
            "Rename Entry",
            isPresented: Binding(
                get: { renamingEntry != nil },
                set: { if !$0 { renamingEntry = nil } }
            )
        ) {
            TextField("New Name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingEntry = nil }
            Button("Rename") {
                if let target = renamingEntry {
                    viewModel.renameEntry(at: target.path, to: renameText)
                }
                renamingEntry = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onAppear {
            recomputeDisplayedItems()
        }
        .onChange(of: viewModel.searchFocusTrigger) { _, _ in
            isSearchPresented = true
        }
        .onChange(of: viewModel.navigator.location) { _, _ in
            archiveSelection.removeAll()
            localSelection.removeAll()
            if !searchText.isEmpty {
                searchText = ""
            }
            recomputeDisplayedItems()
        }
        .onChange(of: searchText) { _, _ in
            recomputeDisplayedItems()
        }
        .onChange(of: viewModel.localItems) { _, _ in
            recomputeDisplayedItems()
        }
        .onChange(of: viewModel.contents) { oldContents, newContents in
            guard let newContents else {
                archiveSelection.removeAll()
                cachedArchiveEntries = []
                isShowingInfoSheet = false
                return
            }
            if oldContents?.url.standardizedFileURL != newContents.url.standardizedFileURL {
                archiveSelection.removeAll()
            }
            recomputeDisplayedItems()
        }
        .sheet(item: $compressionSheetViewModel) { sheetViewModel in
            CompressionRequestSheet(
                viewModel: sheetViewModel,
                onDismiss: { compressionSheetViewModel = nil },
                onCreated: { createdURLs in
                    compressionSheetViewModel = nil
                    if !viewModel.isInArchiveMode {
                        viewModel.refreshLocalDirectory()
                    }
                    if createdURLs.count == 1, let onlyURL = createdURLs.first {
                        Task {
                            await viewModel.openArchive(at: onlyURL)
                        }
                    } else if !createdURLs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(createdURLs)
                    }
                }
            )
        }
        .sheet(item: $viewModel.passwordPrompt) { promptState in
            PasswordPromptSheet(
                state: promptState,
                isSubmitting: viewModel.isUnlocking,
                onCancel: { viewModel.cancelPasswordPrompt() },
                onSubmit: { password in
                    Task {
                        await viewModel.submitPassword(password)
                    }
                }
            )
        }
        .sheet(item: $viewModel.conflictPrompt) { conflictState in
            ConflictResolutionSheet(state: conflictState)
        }
        .sheet(item: $viewModel.integrityReport) { report in
            IntegrityTestReportSheet(report: report) {
                viewModel.integrityReport = nil
            }
        }
        .sheet(isPresented: $isShowingInfoSheet) {
            if let contents = viewModel.contents, let overall = viewModel.overallStatistics {
                ArchiveInfoSheet(
                    contents: contents,
                    overallStatistics: overall,
                    isSessionUnlocked: viewModel.isSessionUnlocked
                ) {
                    isShowingInfoSheet = false
                }
                .id(contents.url)
            }
        }
        .sheet(item: $localInfoItem) { item in
            LocalItemInfoSheet(item: item) {
                localInfoItem = nil
            }
            .id(item.id)
        }
        .quickLookPreview($viewModel.previewURL)
        .background(
            WindowCloseGuard(
                hasUnappliedEdits: { !viewModel.pendingModifiedEdits.isEmpty },
                onUpdateAndClose: { await viewModel.writeBackAllPendingEdits() },
                onDiscard: { viewModel.closeSession() }
            )
        )
        .frame(minWidth: 780, minHeight: 480)
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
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
                                viewModel.errorMessage = "\"\(archiveURL.lastPathComponent)\" could not be found and was removed from Recent Archives."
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

    // MARK: - Detail Pane

    private var detailContentView: some View {
        VStack(spacing: 0) {
            if !hasDismissedFinderOnboarding && !finderStatus.isEnabled {
                FinderOnboardingBanner(
                    onOpenSettings: {
                        finderStatus.openSystemSettings()
                    },
                    onDismiss: {
                        hasDismissedFinderOnboarding = true
                    }
                )
                Divider()
            }

            ForEach(viewModel.pendingModifiedEdits) { modified in
                HStack(spacing: 12) {
                    Image(systemName: "pencil.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.blue)
                    Text("\"\(modified.localURL.lastPathComponent)\" was modified in an external app.")
                        .font(.subheadline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Ignore") {
                        viewModel.ignoreEdit(for: modified.entryPath)
                    }
                    .controlSize(.small)
                    .disabled(viewModel.isBusy)

                    Button("Update Archive") {
                        viewModel.writeBackEdit(for: modified.entryPath)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.isBusy)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.blue.opacity(0.1))
                Divider()
            }

            UnifiedBreadcrumbBar(
                items: viewModel.breadcrumbItems,
                canStepUp: viewModel.canStepUp,
                onNavigate: { item in
                    Task {
                        await viewModel.navigateToBreadcrumb(item)
                    }
                },
                onNavigateUp: {
                    Task {
                        await viewModel.stepUp()
                    }
                }
            )
            Divider()

            Group {
                if viewModel.isLoading {
                    ProgressView("Opening Archive…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let contents = viewModel.contents {
                    archiveTable(contents)
                } else {
                    localDirectoryTable
                }
            }

            if viewModel.isBusy {
                Divider()
                HStack(spacing: 12) {
                    ProgressView(value: Double(viewModel.operationProgress.percentage), total: 100)
                        .frame(width: 180)
                    Text(viewModel.operationProgress.currentEntry ?? viewModel.busyLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if let startDate = viewModel.operationStartDate {
                        TimelineView(.periodic(from: startDate, by: 1)) { context in
                            Text(ElapsedTimeFormatter.format(from: startDate, to: context.date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("\(viewModel.operationProgress.percentage)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("Cancel") {
                        viewModel.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)
            }

            Divider()
            if let contents = viewModel.contents, let overall = viewModel.overallStatistics {
                ArchiveStatusBar(
                    contents: contents,
                    overallStatistics: overall,
                    selection: archiveSelection,
                    isSessionUnlocked: viewModel.isSessionUnlocked
                )
            } else {
                LocalStatusBar(
                    items: cachedLocalItems,
                    totalItemCount: viewModel.localItems.count,
                    isFiltered: isSearchActive,
                    selection: localSelection
                )
            }
        }
    }

    // MARK: - Toolbars

    @ViewBuilder
    private var localToolbarItems: some View {
        Button {
            if selectedLocalItems.isEmpty {
                presentCompressPanel()
            } else {
                presentCompressionSheet(for: selectedLocalItems.map(\.url))
            }
        } label: {
            Label("Compress…", systemImage: "archivebox.fill")
        }
        .help(selectedLocalItems.isEmpty
              ? "Choose files or folders to compress"
              : "Compress selected items into an Archive")

        Menu {
            Button("Extract Here (Smart)") {
                extractSelectedLocalArchives(promptForDestination: false, strategy: .smart)
            }
            Button("Extract to Folder") {
                extractSelectedLocalArchives(promptForDestination: false, strategy: .forcedFolder)
            }
            Button("Extract to…") {
                extractSelectedLocalArchives(promptForDestination: true, strategy: .smart)
            }
        } label: {
            Label("Extract", systemImage: "arrow.down.doc")
        }
        .disabled(!areAllSelectedLocalItemsArchives)
        .help("Extract selected Archive(s)")

        Button {
            IntegrityTestWindowController.shared.present(archiveURLs: selectedLocalArchives.map(\.url))
        } label: {
            Label("Test", systemImage: "checkmark.shield")
        }
        .disabled(!areAllSelectedLocalItemsArchives)
        .help("Run Archive Integrity Test on selected Archive(s)")

        Button {
            ChecksumWindowController.shared.present(
                urls: selectedLocalRegularFiles.map(\.url),
                algorithm: .all
            )
        } label: {
            Label("Checksum", systemImage: "number")
        }
        .disabled(selectedLocalRegularFiles.isEmpty)
        .help("Compute Checksums for selected file(s)")

        Button {
            if selectedLocalItems.count == 1, let only = selectedLocalItems.first {
                localInfoItem = only
            }
        } label: {
            Label("Info", systemImage: "info.circle")
        }
        .disabled(selectedLocalItems.count != 1)
        .keyboardShortcut("i", modifiers: .command)
        .help("Show Info for selected item (⌘I)")

        Button {
            revealLocalSelectionInFinder()
        } label: {
            Label("Reveal in Finder", systemImage: "folder")
        }
        .help("Reveal selected item(s) or current folder in Finder")

        Button(role: .destructive) {
            pendingTrashItems = selectedLocalItems
        } label: {
            Label("Move to Trash", systemImage: "trash")
        }
        .disabled(selectedLocalItems.isEmpty)
        .help("Move selected item(s) to Trash")
    }

    @ViewBuilder
    private func archiveToolbarItems(_ contents: ArchiveContents) -> some View {
        if !contents.isEditable {
            Label("Read-Only", systemImage: "lock.fill")
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.orange.opacity(0.18), in: Capsule())
                .foregroundStyle(.orange)
                .help("Read-Only Archive: browsing and extraction only")
        }

        if contents.hasEncryptedEntries {
            if viewModel.isSessionUnlocked {
                Label("Unlocked", systemImage: "lock.open.fill")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.green.opacity(0.18), in: Capsule())
                    .foregroundStyle(.green)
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

        if archiveSelection.count == 1,
           let onlyID = archiveSelection.first,
           let selectedEntry = viewModel.entry(for: onlyID),
           !selectedEntry.isDirectory {
            Button {
                Task {
                    await viewModel.previewEntry(selectedEntry)
                }
            } label: {
                Label("Quick Look", systemImage: "eye")
            }
            .help("Preview selected Entry with Quick Look (Space)")
        }

        Button {
            viewModel.presentExtractAllPanel()
        } label: {
            Label("Extract All", systemImage: "arrow.down.doc")
        }
        .disabled(viewModel.isBusy)
        .help("Smart Extraction of the entire Archive")

        Button {
            viewModel.testCurrentArchive()
        } label: {
            Label("Test", systemImage: "checkmark.shield")
        }
        .disabled(viewModel.isBusy)
        .help("Run Archive Integrity Test")

        Button {
            isShowingInfoSheet = true
        } label: {
            Label("Info", systemImage: "info.circle")
        }
        .keyboardShortcut("i", modifiers: .command)
        .help("Show Archive Info and Checksums (⌘I)")

        if !archiveSelection.isEmpty {
            Button {
                viewModel.presentExtractSelectedPanel(entryIDs: archiveSelection)
            } label: {
                Label("Extract Selected", systemImage: "square.and.arrow.up")
            }
            .disabled(viewModel.isBusy)
            .help("Extract only the selected Entries")
        }

        if contents.isEditable {
            Button {
                viewModel.presentAddFilesPanel(targetDirectory: viewModel.currentArchiveDirectoryPath)
            } label: {
                Label("Add Files", systemImage: "plus.circle")
            }
            .disabled(viewModel.isBusy)
            .help("Add files or folders into the current directory")

            Button {
                newFolderTargetDirectory = viewModel.currentArchiveDirectoryPath
                newFolderName = ""
                isShowingNewFolderAlert = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .disabled(viewModel.isBusy)
            .help("Create a new folder in the current directory")

            if !archiveSelection.isEmpty {
                Button(role: .destructive) {
                    let paths = Array(archiveSelection)
                    archiveSelection.removeAll()
                    viewModel.deleteEntries(paths)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(viewModel.isBusy)
                .help("Delete selected Entries from this Archive")
            }
        }

        Text(contents.format.rawValue.uppercased())
            .font(.caption.monospaced())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())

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
                    Text(encoding.displayName).tag(encoding)
                }
            }
            .pickerStyle(.menu)
            .help("Filename encoding for legacy ZIP Archives")
        }
    }

    // MARK: - Local Directory Table

    @ViewBuilder
    private var localDirectoryTable: some View {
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
        } else if cachedLocalItems.isEmpty {
            ContentUnavailableView {
                Label("No Matching Items", systemImage: "magnifyingglass")
            } description: {
                Text("No items in this folder match \"\(trimmedSearchQuery)\".")
            } actions: {
                Button("Clear Filter") {
                    searchText = ""
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(of: LocalFileItem.self, selection: $localSelection) {
                TableColumn("Name") { item in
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

                TableColumn("Size") { item in
                    if let size = item.fileSize {
                        Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: size)))
                            .monospacedDigit()
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                .width(min: 80, ideal: 100)

                TableColumn("Kind") { item in
                    Text(item.kindDescription)
                        .foregroundStyle(item.isArchive ? .primary : .secondary)
                        .lineLimit(1)
                }
                .width(min: 100, ideal: 130)

                TableColumn("Modified") { item in
                    if let date = item.modifiedDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                .width(min: 140, ideal: 170)
            } rows: {
                ForEach(cachedLocalItems) { item in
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
                guard localSelection.count == 1,
                      let onlyID = localSelection.first,
                      let item = viewModel.localItem(for: onlyID)
                else {
                    return .ignored
                }
                viewModel.previewURL = item.url
                return .handled
            }
        }
    }

    @ViewBuilder
    private func localContextMenu(for item: LocalFileItem) -> some View {
        let targetItems: [LocalFileItem] = localSelection.contains(item.id)
            ? selectedLocalItems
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
            presentCompressionSheet(for: targetItems.map(\.url))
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
                localInfoItem = item
            }
        }

        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting(targetItems.map(\.url))
        }

        Divider()

        Button("Move to Trash…", role: .destructive) {
            pendingTrashItems = targetItems
        }
    }

    // MARK: - Archive Table

    @ViewBuilder
    private func archiveTable(_ contents: ArchiveContents) -> some View {
        let currentDir = viewModel.currentArchiveDirectoryPath
        let searching = isSearchingArchive
        let visibleEntries = cachedArchiveEntries

        VStack(spacing: 0) {
            if searching {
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
                    Button("Clear") {
                        searchText = ""
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.4))
                Divider()
            }

            if visibleEntries.isEmpty {
                if searching {
                    ContentUnavailableView {
                        Label("No Matching Entries", systemImage: "magnifyingglass")
                    } description: {
                        Text("No Entries in this Archive match \"\(trimmedSearchQuery)\".")
                    } actions: {
                        Button("Clear Search") {
                            searchText = ""
                        }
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
                Table(of: ArchiveEntry.self, selection: $archiveSelection) {
                    TableColumn("Name") { entry in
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
                            if searching {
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
                            if entry.isDirectory {
                                searchText = ""
                                viewModel.navigateToArchiveDirectory(entry.path)
                            } else if contents.isEditable {
                                Task {
                                    await viewModel.openEntryForEditing(entry)
                                }
                            }
                        }
                        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                            guard contents.isEditable, entry.isDirectory else { return false }
                            return handleDroppedProviders(providers, targetDirectoryOverride: entry.path)
                        }
                    }
                    .width(min: 240, ideal: 360)

                    TableColumn("Size") { entry in
                        Text(entry.isDirectory ? "—" : Self.byteFormatter.string(fromByteCount: Int64(entry.uncompressedSize)))
                            .monospacedDigit()
                            .foregroundStyle(entry.isDirectory ? .secondary : .primary)
                    }
                    .width(min: 80, ideal: 100)

                    TableColumn("Compressed") { entry in
                        if entry.isDirectory {
                            Text("—").foregroundStyle(.secondary)
                        } else if let compressed = entry.compressedSize {
                            Text(Self.byteFormatter.string(fromByteCount: Int64(compressed)))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 80, ideal: 100)

                    TableColumn("Modified") { entry in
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
                                        searchText = ""
                                        viewModel.navigateToArchiveDirectory(entry.path)
                                    }
                                } else {
                                    Button("Quick Look") {
                                        Task { await viewModel.previewEntry(entry) }
                                    }
                                }
                                Button("Extract…") {
                                    let targetIDs: Set<ArchiveEntry.ID> = archiveSelection.contains(entry.id)
                                        ? archiveSelection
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
                                        renameText = entry.name
                                        renamingEntry = entry
                                    }
                                    if entry.isDirectory {
                                        Button("New Folder Inside…") {
                                            newFolderTargetDirectory = entry.path
                                            newFolderName = ""
                                            isShowingNewFolderAlert = true
                                        }
                                    }
                                    Button("Delete", role: .destructive) {
                                        archiveSelection.remove(entry.id)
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
                    guard archiveSelection.count == 1,
                          let onlyID = archiveSelection.first,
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
            }
        }
    }

    // MARK: - Helpers

    private func recomputeDisplayedItems() {
        if let contents = viewModel.contents {
            let entries = isSearchingArchive
                ? contents.searchEntries(matching: searchText)
                : contents.entries(inDirectory: viewModel.currentArchiveDirectoryPath)
            cachedArchiveEntries = entries
            let visibleIDs = Set(entries.map(\.id))
            archiveSelection = archiveSelection.intersection(visibleIDs)
        } else {
            cachedArchiveEntries = []
            let filtered = LocalDirectoryListing.filterItems(viewModel.localItems, matching: searchText)
            cachedLocalItems = filtered
            let validIDs = Set(filtered.map(\.id))
            localSelection = localSelection.intersection(validIDs)
        }
    }

    private var trashConfirmationTitle: String {
        if pendingTrashItems.count == 1, let only = pendingTrashItems.first {
            return "Move \"\(only.name)\" to Trash?"
        }
        return "Move \(pendingTrashItems.count) items to Trash?"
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

    private func extractSelectedLocalArchives(promptForDestination: Bool, strategy: ExtractionStrategy) {
        let urls = selectedLocalArchives.map(\.url)
        guard !urls.isEmpty else { return }
        ExtractionWindowController.shared.present(
            archiveURLs: urls,
            promptForDestination: promptForDestination,
            strategy: strategy
        )
    }

    private func revealLocalSelectionInFinder() {
        if !selectedLocalItems.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(selectedLocalItems.map(\.url))
        } else if let dirURL = viewModel.navigator.location.localDirectoryURL {
            NSWorkspace.shared.activateFileViewerSelecting([dirURL])
        }
    }

    func presentCompressPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = viewModel.navigator.location.localDirectoryURL
        panel.prompt = "Compress"

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            presentCompressionSheet(for: panel.urls)
        }
    }

    private func routeIncomingURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, let single = urls.first, !single.hasDirectoryPath, ArchiveFormat.detect(from: single) != nil {
            Task {
                await viewModel.openArchive(at: single)
            }
        } else {
            presentCompressionSheet(for: urls)
        }
    }

    private func presentCompressionSheet(for sources: [URL]) {
        do {
            let request = try CompressionRequest.makeDefault(for: sources)
            compressionSheetViewModel = CompressionSheetViewModel(request: request)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func handleDroppedProviders(
        _ providers: [NSItemProvider],
        targetDirectoryOverride: String? = nil
    ) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        let targetDirectory = targetDirectoryOverride ?? viewModel.currentArchiveDirectoryPath

        Task {
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                if viewModel.contents?.isEditable == true {
                    viewModel.addSources(urls, into: targetDirectory)
                } else {
                    routeIncomingURLs(urls)
                }
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

private struct LocalStatusBar: View {
    let items: [LocalFileItem]
    let totalItemCount: Int
    let isFiltered: Bool
    let selection: Set<LocalFileItem.ID>

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        let selectedItems = items.filter { selection.contains($0.id) }
        let activeItems = selectedItems.isEmpty ? items : selectedItems
        let totalSize = activeItems.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
        let archiveCount = items.filter(\.isArchive).count
        let folderCount = items.filter(\.isDirectory).count

        HStack(spacing: 12) {
            if !selectedItems.isEmpty {
                Text("\(selectedItems.count) of \(items.count) selected")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if isFiltered {
                Text("Showing \(items.count) of \(totalItemCount) \(totalItemCount == 1 ? "item" : "items")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("\(items.count) \(items.count == 1 ? "item" : "items") (\(folderCount) \(folderCount == 1 ? "folder" : "folders"), \(archiveCount) \(archiveCount == 1 ? "Archive" : "Archives"))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Divider().frame(height: 12)

            Text("Size: \(Self.byteFormatter.string(fromByteCount: Int64(clamping: totalSize)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Text("Local Folder")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

private struct ArchiveStatusBar: View {
    let contents: ArchiveContents
    let overallStatistics: ArchiveStatistics
    let selection: Set<ArchiveEntry.ID>
    let isSessionUnlocked: Bool

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        let activeStats = selection.isEmpty ? overallStatistics : contents.selectionStatistics(for: selection)

        HStack(spacing: 12) {
            Text(entrySummary(overall: overallStatistics))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Divider().frame(height: 12)

            Text("Original: \(Self.byteFormatter.string(fromByteCount: Int64(clamping: activeStats.uncompressedSize)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Divider().frame(height: 12)

            Text(compressedSummary(stats: activeStats))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Divider().frame(height: 12)

            Text(statusBadge)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func entrySummary(overall: ArchiveStatistics) -> String {
        if !selection.isEmpty {
            return "\(selection.count) of \(overall.totalEntryCount) selected"
        }
        let entryWord = overall.totalEntryCount == 1 ? "Entry" : "Entries"
        let fileWord = overall.fileCount == 1 ? "file" : "files"
        let folderWord = overall.folderCount == 1 ? "folder" : "folders"
        return "\(overall.totalEntryCount) \(entryWord) (\(overall.fileCount) \(fileWord), \(overall.folderCount) \(folderWord))"
    }

    private func compressedSummary(stats: ArchiveStatistics) -> String {
        guard let compressed = stats.compressedSize else {
            return "Compressed: —"
        }
        let sizeText = Self.byteFormatter.string(fromByteCount: Int64(clamping: compressed))
        if let ratio = stats.compressionRatioPercentage {
            return "Compressed: \(sizeText) (\(ratio)%)"
        }
        return "Compressed: \(sizeText)"
    }

    private var statusBadge: String {
        var parts = [contents.format.rawValue.uppercased()]
        if contents.hasEncryptedEntries {
            parts.append(isSessionUnlocked ? "Encrypted (Unlocked)" : "Encrypted")
        }
        parts.append(contents.isEditable ? "Editable" : "Read-Only")
        return parts.joined(separator: " · ")
    }
}

private struct UnifiedBreadcrumbBar: View {
    let items: [UnifiedBreadcrumbItem]
    let canStepUp: Bool
    let onNavigate: (UnifiedBreadcrumbItem) -> Void
    let onNavigateUp: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onNavigateUp) {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(!canStepUp)
            .keyboardShortcut(.upArrow, modifiers: .command)
            .help("Go to Parent Folder (⌘↑)")

            Divider()
                .frame(height: 14)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            let isCurrent = index == items.count - 1
                            Button {
                                if !isCurrent {
                                    onNavigate(item)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: iconName(for: item.kind))
                                        .font(.caption)
                                        .foregroundStyle(isCurrent ? .primary : .secondary)
                                    Text(item.title)
                                        .font(.caption.weight(isCurrent ? .semibold : .regular))
                                        .foregroundStyle(isCurrent ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    isCurrent ? Color.primary.opacity(0.08) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                            }
                            .buttonStyle(.plain)
                            .id(item.id)
                        }
                    }
                }
                .onChange(of: items.last?.id) { _, newID in
                    guard let newID else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(newID, anchor: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func iconName(for kind: UnifiedBreadcrumbItem.Kind) -> String {
        switch kind {
        case .root: return "internaldrive"
        case .home: return "house"
        case .folder: return "folder"
        case .archive: return "archivebox"
        }
    }
}
