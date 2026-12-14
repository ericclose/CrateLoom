import CrateLoomCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var selection: Set<ArchiveEntry.ID> = []
    @State private var currentDirectoryPath = ""
    @State private var compressionSheetViewModel: CompressionSheetViewModel?
    @State private var isDropTargeted = false
    @State private var isShowingNewFolderAlert = false
    @State private var isShowingInfoSheet = false
    @State private var newFolderName = ""
    @State private var newFolderTargetDirectory = ""
    @State private var renamingEntry: ArchiveEntry?
    @State private var renameText = ""
    @AppStorage("hasDismissedFinderOnboarding") private var hasDismissedFinderOnboarding = false
    @State private var finderStatus = FinderExtensionStatus.shared
    let incomingPayloadID: UUID?
    let consumeIncomingPayload: () -> IncomingPayload?

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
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

            Group {
                if viewModel.isLoading {
                    ProgressView("Opening Archive…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let contents = viewModel.contents {
                    VStack(spacing: 0) {
                        PathBreadcrumbBar(
                            segments: contents.breadcrumbSegments(for: currentDirectoryPath),
                            currentDirectoryPath: currentDirectoryPath,
                            onNavigate: { navigate(to: $0) },
                            onNavigateUp: { navigateToParent() }
                        )
                        Divider()
                        archiveTable(contents)
                    }
                } else {
                    emptyState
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
                            Text(Self.formatElapsed(from: startDate, to: context.date))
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

            if let contents = viewModel.contents {
                Divider()
                ArchiveStatusBar(
                    contents: contents,
                    archiveFileSize: viewModel.archiveFileSize,
                    selection: selection,
                    isSessionUnlocked: viewModel.isSessionUnlocked
                )
            }
        }
        .navigationTitle(viewModel.contents?.url.lastPathComponent ?? "CrateLoom")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let contents = viewModel.contents {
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

                    if selection.count == 1,
                       let onlyID = selection.first,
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

                    if !selection.isEmpty {
                        Button {
                            viewModel.presentExtractSelectedPanel(entryIDs: selection)
                        } label: {
                            Label("Extract Selected", systemImage: "square.and.arrow.up")
                        }
                        .disabled(viewModel.isBusy)
                        .help("Extract only the selected Entries")
                    }

                    if contents.isEditable {
                        Button {
                            viewModel.presentAddFilesPanel(targetDirectory: currentDirectoryPath)
                        } label: {
                            Label("Add Files", systemImage: "plus.circle")
                        }
                        .disabled(viewModel.isBusy)
                        .help("Add files or folders into the current directory")

                        Button {
                            newFolderTargetDirectory = currentDirectoryPath
                            newFolderName = ""
                            isShowingNewFolderAlert = true
                        } label: {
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
                        .help("Filename encoding for legacy ZIP archives")
                    }
                }
                Button {
                    viewModel.presentOpenPanel()
                } label: {
                    Label("Open Archive", systemImage: "folder.badge.plus")
                }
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
        .onChange(of: viewModel.contents) { oldContents, newContents in
            guard let newContents else {
                currentDirectoryPath = ""
                selection.removeAll()
                return
            }
            if oldContents?.url.standardizedFileURL != newContents.url.standardizedFileURL {
                currentDirectoryPath = ""
                selection.removeAll()
            } else {
                currentDirectoryPath = newContents.validatedDirectoryPath(currentDirectoryPath)
                let visibleIDs = Set(newContents.entries(inDirectory: currentDirectoryPath).map(\.id))
                selection = selection.intersection(visibleIDs)
            }
        }
        .onChange(of: incomingPayloadID, initial: true) { _, newID in
            guard newID != nil, let payload = consumeIncomingPayload() else { return }
            switch payload.intent {
            case .openArchive(let url):
                Task {
                    await viewModel.openArchive(at: url)
                }
            case .compress(let request):
                compressionSheetViewModel = CompressionSheetViewModel(request: request)
            case .quickCompress(let request):
                viewModel.runQuickCompression(request)
            case .openOrCompress(let urls):
                routeIncomingURLs(urls)
            case .extractHere(let archiveURLs):
                Task {
                    await viewModel.extractArchivesFromFinder(archiveURLs, promptForDestination: false, strategy: .smart)
                }
            case .extractToFolder(let archiveURLs):
                Task {
                    await viewModel.extractArchivesFromFinder(archiveURLs, promptForDestination: false, strategy: .forcedFolder)
                }
            case .extractTo(let archiveURLs):
                Task {
                    await viewModel.extractArchivesFromFinder(archiveURLs, promptForDestination: true, strategy: .smart)
                }
            case .testArchives(let archiveURLs):
                viewModel.testArchivesFromFinder(archiveURLs)
            case .checksum(let urls, let algorithm):
                viewModel.computeChecksumsFromFinder(urls, algorithm: algorithm)
            }
        }
        .sheet(item: $compressionSheetViewModel) { sheetViewModel in
            CompressionRequestSheet(
                viewModel: sheetViewModel,
                onDismiss: { compressionSheetViewModel = nil },
                onCreated: { createdURL in
                    compressionSheetViewModel = nil
                    Task {
                        await viewModel.openArchive(at: createdURL)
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
        .sheet(item: $viewModel.checksumReport) { report in
            ChecksumResultsSheet(report: report) {
                viewModel.checksumReport = nil
            }
        }
        .sheet(item: $viewModel.integrityReport) { report in
            IntegrityTestReportSheet(report: report) {
                viewModel.integrityReport = nil
            }
        }
        .sheet(isPresented: $isShowingInfoSheet) {
            if let contents = viewModel.contents {
                ArchiveInfoSheet(
                    contents: contents,
                    archiveFileSize: viewModel.archiveFileSize,
                    isSessionUnlocked: viewModel.isSessionUnlocked
                ) {
                    isShowingInfoSheet = false
                }
            }
        }
        .quickLookPreview($viewModel.previewURL)
        .background(
            WindowCloseGuard(
                hasUnappliedEdits: { !viewModel.pendingModifiedEdits.isEmpty },
                onUpdateAndClose: { await viewModel.writeBackAllPendingEdits() },
                onDiscard: { viewModel.closeSession() }
            )
        )
        .frame(minWidth: 720, minHeight: 460)
    }

    func presentCompressPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Compress"

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            presentCompressionSheet(for: panel.urls)
        }
    }

    private static func formatElapsed(from start: Date, to now: Date) -> String {
        let totalSeconds = max(0, Int(now.timeIntervalSince(start)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func navigate(to directoryPath: String) {
        currentDirectoryPath = ArchiveContents.normalizeDirectoryPath(directoryPath)
        selection.removeAll()
    }

    private func navigateToParent() {
        guard let parent = ArchiveContents.parentDirectory(of: currentDirectoryPath) else { return }
        navigate(to: parent)
    }

    private func routeIncomingURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, let single = urls.first, ArchiveFormat.detect(from: single) != nil {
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

        let targetDirectory = targetDirectoryOverride ?? currentDirectoryPath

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

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Archive Open", systemImage: "archivebox")
        } description: {
            Text("Open a .zip, .7z, .tar.*, or .rar Archive to browse its Entries.")
        } actions: {
            HStack(spacing: 12) {
                Button("Open Archive…") {
                    viewModel.presentOpenPanel()
                }
                .buttonStyle(.borderedProminent)

                Button("Compress Files…") {
                    presentCompressPanel()
                }
            }
        }
    }

    @ViewBuilder
    private func archiveTable(_ contents: ArchiveContents) -> some View {
        let visibleEntries = contents.entries(inDirectory: currentDirectoryPath)
        if visibleEntries.isEmpty {
            let isRoot = currentDirectoryPath.isEmpty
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
                if !isRoot {
                    Button("Go Up") {
                        navigateToParent()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(of: ArchiveEntry.self, selection: $selection) {
                TableColumn("Name") { entry in
                    HStack(spacing: 6) {
                        Label(
                            entry.name,
                            systemImage: entry.isDirectory ? "folder.fill" : "doc"
                        )
                        if entry.isEncrypted {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .help("Encrypted Entry")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if entry.isDirectory {
                            navigate(to: entry.path)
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
                .width(min: 240, ideal: 340)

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
                                    navigate(to: entry.path)
                                }
                            } else {
                                Button("Quick Look") {
                                    Task { await viewModel.previewEntry(entry) }
                                }
                            }
                            Button("Extract…") {
                                viewModel.presentExtractSelectedPanel(entryIDs: [entry.id])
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
                                    selection.remove(entry.id)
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
                guard selection.count == 1,
                      let onlyID = selection.first,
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

private struct ArchiveStatusBar: View {
    let contents: ArchiveContents
    let archiveFileSize: UInt64?
    let selection: Set<ArchiveEntry.ID>
    let isSessionUnlocked: Bool

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        let overall = contents.overallStatistics(archiveFileSize: archiveFileSize)
        let activeStats = selection.isEmpty ? overall : contents.selectionStatistics(for: selection)

        HStack(spacing: 12) {
            // Segment 1: Selected / Total Entries
            Text(entrySummary(overall: overall))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Divider().frame(height: 12)

            // Segment 2: Original (Uncompressed) Size
            Text("Original: \(Self.byteFormatter.string(fromByteCount: Int64(clamping: activeStats.uncompressedSize)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Divider().frame(height: 12)

            // Segment 3: Compressed Size & Ratio
            Text(compressedSummary(stats: activeStats))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Divider().frame(height: 12)

            // Segment 4: Format & Encryption / Read-Only State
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
        return "\(overall.totalEntryCount) \(entryWord) (\(overall.fileCount) files, \(overall.folderCount) folders)"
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

private struct PathBreadcrumbBar: View {
    let segments: [BreadcrumbSegment]
    let currentDirectoryPath: String
    let onNavigate: (String) -> Void
    let onNavigateUp: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onNavigateUp) {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(currentDirectoryPath.isEmpty)
            .keyboardShortcut(.upArrow, modifiers: .command)
            .help("Go to Parent Folder (⌘↑)")

            Divider()
                .frame(height: 14)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            let isCurrent = segment.path == currentDirectoryPath
                            Button {
                                if !isCurrent {
                                    onNavigate(segment.path)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: index == 0 ? "archivebox" : "folder")
                                        .font(.caption)
                                        .foregroundStyle(isCurrent ? .primary : .secondary)
                                    Text(segment.title)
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
                            .id(segment.id)
                        }
                    }
                }
                .onChange(of: currentDirectoryPath) { _, newPath in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(newPath, anchor: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
