import CrateLoomCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var selection: Set<ArchiveEntry.ID> = []
    @State private var compressionSheetViewModel: CompressionSheetViewModel?
    @State private var isDropTargeted = false
    @State private var isShowingNewFolderAlert = false
    @State private var newFolderName = ""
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
                    archiveTable(contents)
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
                            viewModel.presentAddFilesPanel(targetDirectory: selectedTargetDirectory)
                        } label: {
                            Label("Add Files", systemImage: "plus.circle")
                        }
                        .disabled(viewModel.isBusy)
                        .help("Add files or folders into this Archive")

                        Button {
                            newFolderName = ""
                            isShowingNewFolderAlert = true
                        } label: {
                            Label("New Folder", systemImage: "folder.badge.plus")
                        }
                        .disabled(viewModel.isBusy)
                        .help("Create a new folder inside this Archive")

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
        .alert("Unable to Open Archive", isPresented: Binding(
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
                viewModel.createFolder(named: newFolderName, in: selectedTargetDirectory)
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
        .onChange(of: incomingPayloadID, initial: true) { _, newID in
            guard newID != nil, let payload = consumeIncomingPayload() else { return }
            switch payload.intent {
            case .compress(let request):
                compressionSheetViewModel = CompressionSheetViewModel(request: request)
            case .quickCompress(let request):
                viewModel.runQuickCompression(request)
            case .openOrCompress(let urls):
                routeIncomingURLs(urls)
            case .extractHere(let archiveURLs):
                Task {
                    await viewModel.extractArchivesFromFinder(archiveURLs, promptForDestination: false)
                }
            case .extractTo(let archiveURLs):
                Task {
                    await viewModel.extractArchivesFromFinder(archiveURLs, promptForDestination: true)
                }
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

    private var selectedTargetDirectory: String {
        guard selection.count == 1, let onlyID = selection.first, let entry = viewModel.entry(for: onlyID) else {
            return ""
        }
        if entry.isDirectory {
            return entry.path
        }
        let parent = (entry.path as NSString).deletingLastPathComponent
        return parent == "." ? "" : parent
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

        Task {
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                await MainActor.run {
                    if viewModel.contents?.isEditable == true {
                        viewModel.addSources(urls, into: targetDirectoryOverride ?? selectedTargetDirectory)
                    } else {
                        routeIncomingURLs(urls)
                    }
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

    private func archiveTable(_ contents: ArchiveContents) -> some View {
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
                    guard contents.isEditable, !entry.isDirectory else { return }
                    Task {
                        await viewModel.openEntryForEditing(entry)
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
            OutlineGroup(contents.rootEntries, children: \.children) { entry in
                TableRow(entry)
                    .itemProvider {
                        viewModel.makeDragItemProvider(for: entry)
                    }
                    .contextMenu {
                        if !entry.isDirectory {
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
                                    selection = [entry.id]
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
