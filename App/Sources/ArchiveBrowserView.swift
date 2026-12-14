import CrateLoomCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var selection: Set<ArchiveEntry.ID> = []
    @State private var compressionSheetViewModel: CompressionSheetViewModel?
    @State private var isDropTargeted = false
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

            if viewModel.isExtracting {
                Divider()
                HStack(spacing: 12) {
                    ProgressView(value: Double(viewModel.extractionProgress.percentage), total: 100)
                        .frame(width: 180)
                    Text(viewModel.extractionProgress.currentEntry ?? "Extracting…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(viewModel.extractionProgress.percentage)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("Cancel") {
                        viewModel.cancelExtraction()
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
                    .disabled(viewModel.isExtracting)
                    .help("Smart Extraction of the entire Archive")

                    if !selection.isEmpty {
                        Button {
                            viewModel.presentExtractSelectedPanel(entryIDs: selection)
                        } label: {
                            Label("Extract Selected", systemImage: "square.and.arrow.up")
                        }
                        .disabled(viewModel.isExtracting)
                        .help("Extract only the selected Entries")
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
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        Label("Drop to Open Archive or Compress", systemImage: "arrow.down.doc")
                            .font(.headline)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(12)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onChange(of: incomingPayloadID, initial: true) { _, newID in
            guard newID != nil, let payload = consumeIncomingPayload() else { return }
            switch payload.intent {
            case .compress(let request):
                compressionSheetViewModel = CompressionSheetViewModel(request: request)
            case .openOrCompress(let urls):
                routeIncomingURLs(urls)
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

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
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
