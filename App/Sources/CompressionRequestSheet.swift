import AppKit
import CrateLoomCore
import SwiftUI

struct CompressionRequestSheet: View {
    @Bindable var viewModel: CompressionSheetViewModel
    let onDismiss: () -> Void
    let onCreated: ([URL]) -> Void

    @State private var isExclusionRulesExpanded = false

    private var sourceSummary: String {
        if viewModel.request.sources.count == 1, let first = viewModel.request.sources.first {
            return first.lastPathComponent
        }
        return "\(viewModel.request.sources.count) items selected"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "archivebox.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create Archive")
                        .font(.headline)
                    Text(sourceSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Form {
                if viewModel.canUseSeparateArchivesMode {
                    Picker("Archive Mode", selection: $viewModel.isSeparateArchivesMode) {
                        Text("Single Archive").tag(false)
                        Text("Separate Archives (\(viewModel.request.sources.count) items)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(viewModel.isCompressing)
                }

                if !viewModel.isSeparateArchivesMode {
                    TextField(
                        "Archive Name",
                        text: Binding(
                            get: { viewModel.request.archiveName },
                            set: { viewModel.updateArchiveName($0) }
                        )
                    )
                    .disabled(viewModel.isCompressing)
                }

                Picker("Format", selection: $viewModel.request.format) {
                    Section(CompressionFormatGroup.popular.title) {
                        ForEach(CompressionFormat.formats(in: .popular)) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    Section(CompressionFormatGroup.tarVariants.title) {
                        ForEach(CompressionFormat.formats(in: .tarVariants)) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    if viewModel.canUseSingleFileFormats {
                        Section(CompressionFormatGroup.singleFileStreams.title) {
                            ForEach(CompressionFormat.formats(in: .singleFileStreams)) { format in
                                Text(format.displayName).tag(format)
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
                .disabled(viewModel.isCompressing)

                Picker("Compression Level", selection: $viewModel.request.compressionLevel) {
                    ForEach(CompressionLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(viewModel.isCompressing)

                LabeledContent("Destination") {
                    HStack(spacing: 8) {
                        Text(viewModel.request.destinationDirectory.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") {
                            viewModel.chooseDestinationDirectory()
                        }
                        .disabled(viewModel.isCompressing)
                    }
                }

                if !viewModel.request.format.isSingleFileStream {
                    Toggle("Exclude macOS metadata (.DS_Store, __MACOSX, ._*)", isOn: $viewModel.request.excludeMacOSMetadata)
                        .disabled(viewModel.isCompressing)

                    DisclosureGroup(isExpanded: $isExclusionRulesExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading),
                                ],
                                alignment: .leading,
                                spacing: 8
                            ) {
                                ForEach(ExclusionRulePreset.allCases) { preset in
                                    Toggle(
                                        preset.displayName,
                                        isOn: Binding(
                                            get: { viewModel.selectedExclusionPresets.contains(preset) },
                                            set: { isOn in
                                                if isOn {
                                                    viewModel.selectedExclusionPresets.insert(preset)
                                                } else {
                                                    viewModel.selectedExclusionPresets.remove(preset)
                                                }
                                            }
                                        )
                                    )
                                    .toggleStyle(.checkbox)
                                    .font(.system(.callout, design: .monospaced))
                                    .disabled(viewModel.isCompressing)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Custom glob patterns")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField(
                                    "*.log, *.tmp, coverage",
                                    text: $viewModel.customExclusionInput,
                                    axis: .vertical
                                )
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(2...4)
                                .disabled(viewModel.isCompressing)
                                Text("Separate patterns with commas or new lines. Applies to this Compression Request only.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Exclusion Rules")
                            let count = viewModel.activeExclusionRules.count
                            if count > 0 {
                                Text("\(count) active")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }
                }

                Section {
                    Picker("Split to volumes", selection: $viewModel.splitPreset) {
                        ForEach(SplitVolumePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(viewModel.isCompressing || !viewModel.canUseSplitVolumes)

                    if !viewModel.canUseSplitVolumes {
                        Text("Split Archive volumes are available for ZIP and 7-Zip formats.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if viewModel.splitPreset == .custom {
                        HStack(spacing: 8) {
                            TextField("Volume Size", text: $viewModel.customSplitValue)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 100)
                                .disabled(viewModel.isCompressing)
                            Picker("", selection: $viewModel.customSplitUnit) {
                                Text(SplitVolumeUnit.megabytes.displayName).tag(SplitVolumeUnit.megabytes)
                                Text(SplitVolumeUnit.gigabytes.displayName).tag(SplitVolumeUnit.gigabytes)
                            }
                            .labelsHidden()
                            .frame(width: 72)
                            .disabled(viewModel.isCompressing)
                            Spacer()
                        }
                        if viewModel.hasInvalidCustomSplitSize {
                            Text("Enter a positive whole number for the volume size.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                Section {
                    Toggle("Encrypt with AES-256 password", isOn: $viewModel.isEncryptionEnabled)
                        .disabled(viewModel.isCompressing || !viewModel.request.format.supportsEncryption)

                    if !viewModel.request.format.supportsEncryption {
                        Text("Encryption is available for ZIP and 7-Zip formats.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if viewModel.isEncryptionEnabled && viewModel.request.format.supportsEncryption {
                        SecureField("Password", text: $viewModel.password)
                            .disabled(viewModel.isCompressing)
                        SecureField("Confirm Password", text: $viewModel.confirmPassword)
                            .disabled(viewModel.isCompressing)

                        if viewModel.passwordMismatch {
                            Text("Passwords do not match.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        if viewModel.request.format.supportsHeaderEncryption {
                            Toggle("Encrypt filenames (Header Encryption)", isOn: $viewModel.encryptHeaders)
                                .disabled(viewModel.isCompressing)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            if viewModel.isCompressing {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(viewModel.progress.percentage), total: 100)
                    HStack(spacing: 10) {
                        Text(viewModel.separateProgressLabel ?? viewModel.progress.currentEntry ?? "Preparing…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if let startDate = viewModel.compressionStartDate {
                            TimelineView(.periodic(from: startDate, by: 1)) { context in
                                Text(ElapsedTimeFormatter.format(from: startDate, to: context.date))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text("\(viewModel.progress.percentage)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }

            HStack {
                Spacer()
                if viewModel.isCompressing {
                    Button("Cancel", role: .cancel) {
                        viewModel.cancelCompression()
                    }
                } else {
                    Button("Cancel", role: .cancel) {
                        onDismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button(viewModel.isSeparateArchivesMode ? "Create \(viewModel.request.sources.count) Archives" : "Compress") {
                        viewModel.startCompression { createdURLs in
                            onCreated(createdURLs)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!viewModel.canStart)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 500, maxWidth: .infinity, minHeight: 480, idealHeight: 580, maxHeight: .infinity)
        .interactiveDismissDisabled(viewModel.isCompressing)
    }
}

/// Presents Finder-triggered compression (Quick Compression progress or Compress with Options)
/// in a standalone compact window without opening the empty main Archive browser window.
@MainActor
final class CompressionWindowController: NSObject, NSWindowDelegate {
    static let shared = CompressionWindowController()

    private(set) var window: NSWindow?
    private var runID = UUID()
    private var activeCancelHandler: (() -> Void)?

    func presentOptions(request: CompressionRequest) {
        activeCancelHandler?()
        activeCancelHandler = nil

        let sheetViewModel = CompressionSheetViewModel(request: request)
        activeCancelHandler = { [weak sheetViewModel] in
            sheetViewModel?.cancelCompression()
        }

        let rootView = CompressionRequestSheet(
            viewModel: sheetViewModel,
            onDismiss: { [weak self] in
                self?.close()
            },
            onCreated: { [weak self] createdURLs in
                self?.activeCancelHandler = nil
                self?.close()
                if !createdURLs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(createdURLs)
                }
            }
        )
        .id(nextRunID())

        present(
            rootView: AnyView(rootView),
            title: "Create Archive",
            contentSize: NSSize(width: 500, height: 580),
            resizable: true
        )
    }

    func presentQuickCompression(request: CompressionRequest) {
        activeCancelHandler?()
        activeCancelHandler = nil

        let archiveFilename = "\(request.archiveName).\(request.format.fileExtension)"
        let rootView = StandaloneQuickCompressionView(
            request: request,
            onClose: { [weak self] in
                self?.close()
            },
            onComplete: { [weak self] createdURL in
                self?.close()
                NSWorkspace.shared.activateFileViewerSelecting([createdURL])
            }
        )
        .id(nextRunID())

        present(
            rootView: AnyView(rootView),
            title: "Compressing \(archiveFilename)",
            contentSize: NSSize(width: 440, height: 150),
            resizable: false
        )
    }

    func close() {
        activeCancelHandler?()
        activeCancelHandler = nil
        window?.close()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            self.activeCancelHandler?()
            self.activeCancelHandler = nil
            self.window?.contentViewController = nil
        }
    }

    private func nextRunID() -> UUID {
        let id = UUID()
        runID = id
        return id
    }

    private func present(
        rootView: AnyView,
        title: String,
        contentSize: NSSize,
        resizable: Bool
    ) {
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []

        let styleMask: NSWindow.StyleMask = resizable
            ? [.titled, .closable, .miniaturizable, .resizable]
            : [.titled, .closable, .miniaturizable]

        let targetWindow: NSWindow
        if let existing = window {
            existing.styleMask = styleMask
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.styleMask = styleMask
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            window = newWindow
            targetWindow = newWindow
        }

        targetWindow.title = title
        targetWindow.minSize = resizable ? NSSize(width: 480, height: 460) : contentSize
        targetWindow.setContentSize(contentSize)
        targetWindow.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }
}

private struct StandaloneQuickCompressionView: View {
    let request: CompressionRequest
    let onClose: () -> Void
    let onComplete: (URL) -> Void

    @State private var progress = CompressionProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var errorMessage: String?

    private var archiveFilename: String {
        "\(request.archiveName).\(request.format.fileExtension)"
    }

    private var sourceSummary: String {
        if request.sources.count == 1, let first = request.sources.first {
            return first.lastPathComponent
        }
        return "\(request.sources.count) items"
    }

    var body: some View {
        Group {
            if let errorMessage {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                        Text("Compression Failed")
                            .font(.headline)
                    }
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Close", action: onClose)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "archivebox.fill")
                            .font(.title2)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Compressing \(archiveFilename)…")
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(progress.currentEntry ?? sourceSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                    }

                    ProgressView(value: Double(progress.percentage), total: 100)

                    HStack {
                        TimelineView(.periodic(from: startDate, by: 1)) { context in
                            Text(ElapsedTimeFormatter.format(from: startDate, to: context.date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(progress.percentage)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Cancel", role: .cancel, action: onClose)
                            .controlSize(.small)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            startDate = Date()
            do {
                let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
                let zstdURL = try? ArchiveEngine.resolveZstdURL()
                let engine = ArchiveEngine(sevenZipURL: sevenZipURL, zstdURL: zstdURL)
                let createdURL = try await engine.compress(request) { update in
                    Task { @MainActor in
                        progress = update
                    }
                }
                onComplete(createdURL)
            } catch is CancellationError {
                // Closed by user
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
