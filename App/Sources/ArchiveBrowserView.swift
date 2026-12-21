import AppKit
import CrateLoomCore
import CrateLoomUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var archiveSelection: Set<ArchiveEntry.ID> = []
    @State private var localSelection: Set<LocalFileItem.ID> = []
    @State private var localSortOrder: [KeyPathComparator<LocalFileItem>] = [
        KeyPathComparator(\.name, order: .forward),
    ]
    @State private var archiveSortOrder: [KeyPathComparator<ArchiveEntry>] = [
        KeyPathComparator(\.name, order: .forward),
    ]
    @State private var cachedArchiveEntries: [ArchiveEntry] = []
    @State private var cachedLocalItems: [LocalFileItem] = []
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var isShowingGoToFolder = false
    @State private var goToFolderInput = ""
    @State private var goToFolderError: String?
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
    @AppStorage(AppPreferences.browserViewMode) private var storedViewModeRawValue = BrowserViewMode.list.rawValue
    @State private var finderStatus = FinderExtensionStatus.shared
    @State private var recentArchives = RecentArchivesStore.shared

    private var browserViewMode: BrowserViewMode {
        BrowserViewMode(rawValue: storedViewModeRawValue) ?? .list
    }

    private var browserViewModeBinding: Binding<BrowserViewMode> {
        Binding(
            get: { browserViewMode },
            set: { storedViewModeRawValue = $0.rawValue }
        )
    }

    private var selectedLocalItems: [LocalFileItem] {
        viewModel.localItems(for: localSelection)
    }

    private var selectedLocalArchives: [LocalFileItem] {
        selectedLocalItems.filter(\.isArchive)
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

    private var selectedArchiveEntries: [ArchiveEntry] {
        cachedArchiveEntries.filter { archiveSelection.contains($0.id) }
    }

    var body: some View {
        NavigationSplitView {
            BrowserSidebarView(viewModel: viewModel, recentArchives: recentArchives)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            detailContentView
        }
        .inspector(isPresented: $viewModel.isInspectorPresented) {
            BrowserInspectorPane(
                viewModel: viewModel,
                localItems: cachedLocalItems,
                selectedLocalItems: selectedLocalItems,
                selectedArchiveEntries: selectedArchiveEntries
            )
            .inspectorColumnWidth(min: 248, ideal: 280, max: 340)
        }
        .navigationTitle(viewModel.navigationTitle)
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            placement: .toolbar,
            prompt: viewModel.isInArchiveMode ? "Search Archive" : "Filter Folder"
        )
        .toolbar {
            ToolbarItem(placement: .automatic) {
                BrowserViewModeSwitcher(viewMode: browserViewModeBinding)
            }

            if let contents = viewModel.contents {
                ArchiveBrowserToolbarContent(
                    viewModel: viewModel,
                    contents: contents,
                    selection: $archiveSelection,
                    onShowInfo: { isShowingInfoSheet = true },
                    onNewFolder: {
                        newFolderTargetDirectory = viewModel.currentArchiveDirectoryPath
                        newFolderName = ""
                        isShowingNewFolderAlert = true
                    }
                )
            } else {
                LocalBrowserToolbarContent(
                    selectedItems: selectedLocalItems,
                    onCompress: {
                        if selectedLocalItems.isEmpty {
                            presentCompressPanel()
                        } else {
                            presentCompressionSheet(for: selectedLocalItems.map(\.url))
                        }
                    },
                    onShowInfo: { localInfoItem = $0 },
                    onRequestTrash: { pendingTrashItems = selectedLocalItems }
                )
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    viewModel.presentOpenPanel()
                } label: {
                    Label("Open Archive", systemImage: "archivebox")
                }
                .help("Open an Archive file (⌘O)")
            }

            ToolbarItem(placement: .automatic) {
                Toggle(isOn: Binding(
                    get: { viewModel.isInspectorPresented },
                    set: { _ in viewModel.toggleInspector() }
                )) {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Toggle Inspector (⌥⌘I)")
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
                ModernDropOverlay(
                    title: isEditableOpen
                        ? String(localized: "Drop to Add to Archive")
                        : String(localized: "Drop to Open Archive or Compress"),
                    systemImage: isEditableOpen ? "plus.rectangle.on.folder" : "arrow.down.doc"
                )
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
        .modifier(BrowserObserversModifier(
            viewModel: viewModel,
            searchText: $searchText,
            isSearchPresented: $isSearchPresented,
            isShowingGoToFolder: $isShowingGoToFolder,
            goToFolderInput: $goToFolderInput,
            goToFolderError: $goToFolderError,
            localSortOrder: localSortOrder,
            archiveSortOrder: archiveSortOrder,
            localSelection: $localSelection,
            archiveSelection: $archiveSelection,
            cachedArchiveEntries: $cachedArchiveEntries,
            isShowingInfoSheet: $isShowingInfoSheet,
            recomputeDisplayedItems: recomputeDisplayedItems
        ))
        .modifier(BrowserSheetsModifier(
            viewModel: viewModel,
            compressionSheetViewModel: $compressionSheetViewModel,
            isShowingInfoSheet: $isShowingInfoSheet,
            localInfoItem: $localInfoItem,
            isShowingGoToFolder: $isShowingGoToFolder,
            goToFolderSheet: AnyView(goToFolderSheet)
        ))
        .quickLookPreview($viewModel.previewURL)
        .background(
            WindowCloseGuard(
                isDocumentEdited: !viewModel.pendingModifiedEdits.isEmpty,
                hasUnappliedEdits: { !viewModel.pendingModifiedEdits.isEmpty },
                onUpdateAndClose: { await viewModel.writeBackAllPendingEdits() },
                onDiscard: { viewModel.closeSession() }
            )
        )
        .frame(minWidth: 780, minHeight: 480)
    }

    // MARK: - Detail Pane

    private var detailContentView: some View {
        VStack(spacing: 0) {
            if !hasDismissedFinderOnboarding && !finderStatus.isEnabled {
                FinderOnboardingBanner(
                    onOpenSettings: { finderStatus.openSystemSettings() },
                    onDismiss: { hasDismissedFinderOnboarding = true }
                )
                Divider()
            }

            ForEach(viewModel.pendingModifiedEdits) { modified in
                HStack(spacing: 12) {
                    Image(systemName: "pencil.circle.fill")
                        .font(.title3)
                        .foregroundStyle(CrateLoomTheme.brandPrimary)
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
                    .tint(CrateLoomTheme.brandPrimary)
                    .controlSize(.small)
                    .disabled(viewModel.isBusy)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(CrateLoomTheme.brandTint)
                Divider()
            }

            UnifiedBreadcrumbBar(
                items: viewModel.breadcrumbItems,
                canGoBack: viewModel.canGoBack,
                canGoForward: viewModel.canGoForward,
                canStepUp: viewModel.canStepUp,
                onGoBack: {
                    Task { await viewModel.goBack() }
                },
                onGoForward: {
                    Task { await viewModel.goForward() }
                },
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
                    switch browserViewMode {
                    case .icons:
                        BrowserArchiveIconGridView(
                            viewModel: viewModel,
                            contents: contents,
                            visibleEntries: cachedArchiveEntries,
                            isSearching: isSearchingArchive,
                            trimmedSearchQuery: trimmedSearchQuery,
                            selection: $archiveSelection,
                            onClearSearch: { searchText = "" },
                            onStartRename: { entry in
                                renameText = entry.name
                                renamingEntry = entry
                            },
                            onStartNewFolder: { targetDir in
                                newFolderTargetDirectory = targetDir
                                newFolderName = ""
                                isShowingNewFolderAlert = true
                            },
                            onDropIntoFolder: { providers, folderPath in
                                handleDroppedProviders(providers, targetDirectoryOverride: folderPath)
                            }
                        )
                    case .list:
                        BrowserArchiveTableView(
                            viewModel: viewModel,
                            contents: contents,
                            visibleEntries: cachedArchiveEntries,
                            isSearching: isSearchingArchive,
                            trimmedSearchQuery: trimmedSearchQuery,
                            selection: $archiveSelection,
                            sortOrder: $archiveSortOrder,
                            onClearSearch: { searchText = "" },
                            onStartRename: { entry in
                                renameText = entry.name
                                renamingEntry = entry
                            },
                            onStartNewFolder: { targetDir in
                                newFolderTargetDirectory = targetDir
                                newFolderName = ""
                                isShowingNewFolderAlert = true
                            },
                            onDropIntoFolder: { providers, folderPath in
                                handleDroppedProviders(providers, targetDirectoryOverride: folderPath)
                            }
                        )
                    }
                } else {
                    switch browserViewMode {
                    case .icons:
                        BrowserLocalIconGridView(
                            viewModel: viewModel,
                            displayedItems: cachedLocalItems,
                            trimmedSearchQuery: trimmedSearchQuery,
                            selection: $localSelection,
                            onClearFilter: { searchText = "" },
                            onCompress: { presentCompressionSheet(for: $0) },
                            onShowInfo: { localInfoItem = $0 },
                            onRequestTrash: { pendingTrashItems = $0 }
                        )
                    case .list:
                        BrowserLocalTableView(
                            viewModel: viewModel,
                            displayedItems: cachedLocalItems,
                            trimmedSearchQuery: trimmedSearchQuery,
                            selection: $localSelection,
                            sortOrder: $localSortOrder,
                            onClearFilter: { searchText = "" },
                            onCompress: { presentCompressionSheet(for: $0) },
                            onShowInfo: { localInfoItem = $0 },
                            onRequestTrash: { pendingTrashItems = $0 }
                        )
                    }
                }
            }

            if viewModel.isBusy {
                Divider()
                HStack(spacing: 12) {
                    ProgressView(value: Double(viewModel.operationProgress.percentage), total: 100)
                        .tint(viewModel.isOperationPaused ? .orange : CrateLoomTheme.brandPrimary)
                        .frame(width: 180)
                    if viewModel.isOperationPaused {
                        StatusPillBadge(
                            String(localized: "Paused"),
                            systemImage: "pause.fill",
                            color: .orange
                        )
                    }
                    Text(viewModel.operationProgress.currentEntry ?? viewModel.busyLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if let startDate = viewModel.operationStartDate {
                        ProgressMetricsText(
                            startDate: startDate,
                            percentage: viewModel.operationProgress.percentage,
                            estimator: viewModel.operationThroughputEstimator,
                            pauseController: viewModel.operationPauseController,
                            isPaused: viewModel.isOperationPaused
                        )
                    }
                    Text("\(viewModel.operationProgress.percentage)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(viewModel.isOperationPaused ? .orange : .secondary)
                        .layoutPriority(1)
                    Button(viewModel.isOperationPaused ? String(localized: "Resume") : String(localized: "Pause")) {
                        viewModel.toggleOperationPause()
                    }
                    .controlSize(.small)
                    Button("Cancel") {
                        viewModel.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)
            }

            if let contents = viewModel.contents {
                BrowserActionDock(
                    mode: .archive(BrowserActionDock.ArchiveConfiguration(
                        isArchiveEmpty: contents.rootEntries.isEmpty,
                        isEditable: contents.isEditable,
                        hasSelection: !archiveSelection.isEmpty,
                        previewableEntry: viewModel.previewableEntry(for: archiveSelection),
                        isBusy: viewModel.isBusy || viewModel.isLoading,
                        onExtractAll: {
                            viewModel.presentExtractAllPanel()
                        },
                        onExtractSelected: {
                            viewModel.presentExtractSelectedPanel(entryIDs: archiveSelection)
                        },
                        onPreview: { entry in
                            Task { await viewModel.previewEntry(entry) }
                        },
                        onTest: {
                            viewModel.testCurrentArchive()
                        },
                        onAddFiles: {
                            viewModel.presentAddFilesPanel(targetDirectory: viewModel.currentArchiveDirectoryPath)
                        }
                    ))
                )
            } else {
                BrowserActionDock(
                    mode: .local(BrowserActionDock.LocalConfiguration(
                        hasSelection: !selectedLocalItems.isEmpty,
                        areAllSelectedArchives: !selectedLocalItems.isEmpty
                            && selectedLocalArchives.count == selectedLocalItems.count,
                        isBusy: viewModel.isBusy || viewModel.isLoading,
                        onCompress: {
                            if selectedLocalItems.isEmpty {
                                presentCompressPanel()
                            } else {
                                presentCompressionSheet(for: selectedLocalItems.map(\.url))
                            }
                        },
                        onExtractHere: {
                            ExtractionWindowController.shared.present(
                                archiveURLs: selectedLocalArchives.map(\.url),
                                promptForDestination: false,
                                strategy: .smart
                            )
                        },
                        onExtractTo: {
                            ExtractionWindowController.shared.present(
                                archiveURLs: selectedLocalArchives.map(\.url),
                                promptForDestination: true,
                                strategy: .smart
                            )
                        },
                        onTestArchives: {
                            IntegrityTestWindowController.shared.present(
                                archiveURLs: selectedLocalArchives.map(\.url)
                            )
                        },
                        onConvertArchives: {
                            ArchiveConversionWindowController.shared.present(
                                archiveURLs: selectedLocalArchives.map(\.url)
                            )
                        }
                    ))
                )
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

    // MARK: - Helpers

    private var goToFolderSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Go to Folder")
                .font(.headline)
            TextField("Enter path (e.g. ~/Downloads or /tmp)", text: $goToFolderInput)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submitGoToFolder()
                }
            if let goToFolderError {
                Text(goToFolderError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    isShowingGoToFolder = false
                }
                .keyboardShortcut(.cancelAction)
                Button("Go") {
                    submitGoToFolder()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(goToFolderInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func submitGoToFolder() {
        let trimmed = goToFolderInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isShowingGoToFolder, !trimmed.isEmpty else { return }
        Task {
            if let error = await viewModel.goToUserPath(trimmed) {
                goToFolderError = error
            } else {
                goToFolderError = nil
                isShowingGoToFolder = false
            }
        }
    }

    private var activeLocalSortSpec: BrowserSortSpec {
        guard let first = localSortOrder.first else { return BrowserSortSpec() }
        let dir: BrowserSortDirection = first.order == .forward ? .ascending : .descending
        switch first.keyPath {
        case \LocalFileItem.sortableSize:
            return BrowserSortSpec(field: .size, direction: dir)
        case \LocalFileItem.kindDescription:
            return BrowserSortSpec(field: .kind, direction: dir)
        case \LocalFileItem.sortableModifiedTime:
            return BrowserSortSpec(field: .modifiedDate, direction: dir)
        default:
            return BrowserSortSpec(field: .name, direction: dir)
        }
    }

    private var activeArchiveSortSpec: BrowserSortSpec {
        guard let first = archiveSortOrder.first else { return BrowserSortSpec() }
        let dir: BrowserSortDirection = first.order == .forward ? .ascending : .descending
        switch first.keyPath {
        case \ArchiveEntry.uncompressedSize:
            return BrowserSortSpec(field: .size, direction: dir)
        case \ArchiveEntry.sortableCompressedSize:
            return BrowserSortSpec(field: .compressedSize, direction: dir)
        case \ArchiveEntry.sortableModifiedTime:
            return BrowserSortSpec(field: .modifiedDate, direction: dir)
        default:
            return BrowserSortSpec(field: .name, direction: dir)
        }
    }

    private func recomputeDisplayedItems() {
        if let contents = viewModel.contents {
            let baseEntries = isSearchingArchive
                ? contents.searchEntries(matching: searchText)
                : contents.entries(inDirectory: viewModel.currentArchiveDirectoryPath)
            let entries = ArchiveContents.sortEntries(baseEntries, by: activeArchiveSortSpec)
            cachedArchiveEntries = entries
            let visibleIDs = Set(entries.map(\.id))
            archiveSelection = archiveSelection.intersection(visibleIDs)
        } else {
            cachedArchiveEntries = []
            let filtered = LocalDirectoryListing.filterItems(viewModel.localItems, matching: searchText)
            let sorted = LocalDirectoryListing.sortItems(filtered, by: activeLocalSortSpec)
            cachedLocalItems = sorted
            let validIDs = Set(sorted.map(\.id))
            localSelection = localSelection.intersection(validIDs)
        }
    }

    private var trashConfirmationTitle: String {
        if pendingTrashItems.count == 1, let only = pendingTrashItems.first {
            return String(localized: "Move \"\(only.name)\" to Trash?")
        }
        return String(localized: "Move \(pendingTrashItems.count) items to Trash?")
    }

    func presentCompressPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = viewModel.navigator.location.localDirectoryURL
        panel.prompt = String(localized: "Compress")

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

private struct BrowserObserversModifier: ViewModifier {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @Binding var searchText: String
    @Binding var isSearchPresented: Bool
    @Binding var isShowingGoToFolder: Bool
    @Binding var goToFolderInput: String
    @Binding var goToFolderError: String?
    let localSortOrder: [KeyPathComparator<LocalFileItem>]
    let archiveSortOrder: [KeyPathComparator<ArchiveEntry>]
    @Binding var localSelection: Set<LocalFileItem.ID>
    @Binding var archiveSelection: Set<ArchiveEntry.ID>
    @Binding var cachedArchiveEntries: [ArchiveEntry]
    @Binding var isShowingInfoSheet: Bool
    let recomputeDisplayedItems: () -> Void
    @State private var searchDebounceTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onAppear {
                recomputeDisplayedItems()
            }
            .onChange(of: viewModel.searchFocusTrigger) { _, _ in
                isSearchPresented = true
            }
            .onChange(of: viewModel.goToFolderTrigger) { _, _ in
                goToFolderInput = viewModel.navigator.location.localDirectoryURL?.path
                    ?? viewModel.sessionStack.rootLayer?.session.archiveURL.deletingLastPathComponent().path
                    ?? viewModel.navigator.location.archiveURL?.deletingLastPathComponent().path
                    ?? viewModel.navigator.homeDirectory.path
                goToFolderError = nil
                isShowingGoToFolder = true
            }
            .onChange(of: localSortOrder) { _, _ in
                recomputeDisplayedItems()
            }
            .onChange(of: archiveSortOrder) { _, _ in
                recomputeDisplayedItems()
            }
            .onChange(of: viewModel.navigator.location) { _, _ in
                archiveSelection.removeAll()
                localSelection.removeAll()
                if !searchText.isEmpty {
                    searchText = ""
                }
                recomputeDisplayedItems()
            }
            .onChange(of: searchText) { _, newValue in
                searchDebounceTask?.cancel()
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    recomputeDisplayedItems()
                } else {
                    searchDebounceTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                        recomputeDisplayedItems()
                    }
                }
            }
            .onDisappear {
                searchDebounceTask?.cancel()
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
    }
}

private struct BrowserSheetsModifier: ViewModifier {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @Binding var compressionSheetViewModel: CompressionSheetViewModel?
    @Binding var isShowingInfoSheet: Bool
    @Binding var localInfoItem: LocalFileItem?
    @Binding var isShowingGoToFolder: Bool
    let goToFolderSheet: AnyView

    func body(content: Content) -> some View {
        content
            .sheet(item: $compressionSheetViewModel) { sheetViewModel in
                CompressionRequestSheet(
                    viewModel: sheetViewModel,
                    onStartProgressHUD: {
                        compressionSheetViewModel = nil
                        CompressionWindowController.shared.presentProgressHUD(for: sheetViewModel)
                    },
                    onDismiss: { compressionSheetViewModel = nil },
                    onCreated: { createdURLs in
                        CompressionWindowController.shared.dismissCompletedHUD()
                        compressionSheetViewModel = nil
                        if !viewModel.isInArchiveMode {
                            viewModel.refreshLocalDirectory()
                        }
                        if createdURLs.count == 1, let onlyURL = createdURLs.first {
                            Task {
                                await viewModel.openArchive(at: onlyURL)
                            }
                        } else if !createdURLs.isEmpty {
                            if AppPreferences.shouldRevealOutputInFinder {
                                NSWorkspace.shared.activateFileViewerSelecting(createdURLs)
                            }
                        }
                    }
                )
            }
            .sheet(item: Binding(
                get: { viewModel.passwordPrompt },
                set: { newValue in
                    if newValue == nil {
                        viewModel.cancelPasswordPrompt()
                    } else {
                        viewModel.passwordPrompt = newValue
                    }
                }
            )) { promptState in
                PasswordPromptSheet(
                    state: promptState,
                    isSubmitting: false,
                    onCancel: { viewModel.cancelPasswordPrompt() },
                    onSubmit: { password in
                        viewModel.submitPassword(password)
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
            .sheet(item: $viewModel.quickInfoEntry) { entry in
                EntryQuickInfoSheet(
                    entry: entry,
                    onExtract: {
                        viewModel.quickInfoEntry = nil
                        viewModel.presentExtractSelectedPanel(entryIDs: [entry.id])
                    },
                    onDismiss: {
                        viewModel.quickInfoEntry = nil
                    }
                )
                .id(entry.id)
            }
            .confirmationDialog(
                "Large File Preview",
                isPresented: Binding(
                    get: { viewModel.pendingLargePreviewEntry != nil },
                    set: { if !$0 { viewModel.pendingLargePreviewEntry = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let entry = viewModel.pendingLargePreviewEntry {
                    Button("Extract & Preview") {
                        viewModel.pendingLargePreviewEntry = nil
                        Task {
                            await viewModel.previewEntry(entry, forceLargeFile: true)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    viewModel.pendingLargePreviewEntry = nil
                }
            } message: {
                if let entry = viewModel.pendingLargePreviewEntry {
                    Text("\"\(entry.name)\" (\(AppFormatters.formatBytes(entry.uncompressedSize))) must be temporarily extracted before previewing. Continue?")
                }
            }
            .sheet(isPresented: $isShowingGoToFolder) {
                goToFolderSheet
            }
    }
}
