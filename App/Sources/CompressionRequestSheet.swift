import AppKit
import CrateLoomCore
import SwiftUI

struct CompressionRequestSheet: View {
    @Bindable var viewModel: CompressionSheetViewModel
    var onStartProgressHUD: (() -> Void)? = nil
    let onDismiss: () -> Void
    let onCreated: ([URL]) -> Void

    @State private var isExclusionRulesExpanded = false
    @State private var isExclusionHeaderHovered = false

    private var sourceSummary: String {
        if viewModel.request.sources.count == 1, let first = viewModel.request.sources.first {
            return first.lastPathComponent
        }
        return String(localized: "\(viewModel.request.sources.count) items selected")
    }

    var body: some View {
        VStack(spacing: 0) {
            ModernWindowHeader(
                icon: "archivebox.fill",
                title: String(localized: "Create Archive"),
                subtitle: sourceSummary
            ) {
                StatusPillBadge(
                    viewModel.request.format.fileExtension.uppercased(),
                    color: CrateLoomTheme.brandPrimary,
                    isMonospaced: true
                )
            }
            .padding(.horizontal, CrateLoomTheme.windowPadding)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    outputSettingsCard

                    if !viewModel.request.format.isSingleFileStream {
                        filteringCard
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if viewModel.canUseSplitVolumes {
                        splitVolumesCard
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if viewModel.request.format.supportsEncryption {
                        encryptionCard
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if viewModel.isCompressing {
                        ModernProgressCard(
                            statusText: viewModel.separateProgressLabel
                                ?? viewModel.progress.currentEntry
                                ?? String(localized: "Preparing…"),
                            percentage: viewModel.progress.percentage,
                            startDate: viewModel.compressionStartDate,
                            estimator: viewModel.throughputEstimator,
                            pauseController: viewModel.pauseController,
                            isPaused: viewModel.isPaused
                        )
                    }

                    if let errorMessage = viewModel.errorMessage {
                        ModernAlertBanner(message: errorMessage)
                    }
                }
                .padding(.horizontal, CrateLoomTheme.windowPadding)
                .padding(.vertical, 14)
                .animation(.easeInOut(duration: 0.18), value: viewModel.request.format)
                .animation(.easeInOut(duration: 0.18), value: viewModel.isEncryptionEnabled)
                .animation(.easeInOut(duration: 0.18), value: viewModel.splitPreset)
            }
            .frame(minHeight: 280, maxHeight: .infinity)

            Divider()

            footerBar
                .padding(.horizontal, CrateLoomTheme.windowPadding)
                .padding(.vertical, 14)
        }
        .background(CrateLoomTheme.canvasBackground)
        .frame(minWidth: 500, idealWidth: 520, maxWidth: .infinity, minHeight: 480, idealHeight: 600, maxHeight: .infinity)
        .interactiveDismissDisabled(viewModel.isCompressing)
    }

    private var outputSettingsCard: some View {
        ModernCard(title: "Archive Settings", systemImage: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 10) {
                if viewModel.canUseSeparateArchivesMode {
                    CardFieldRow("Archive Mode") {
                        Picker("Archive Mode", selection: $viewModel.isSeparateArchivesMode) {
                            Text("Single Archive").tag(false)
                            Text("Separate Archives (\(viewModel.request.sources.count) items)").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .disabled(viewModel.isCompressing)
                    }
                }

                if !viewModel.isSeparateArchivesMode {
                    CardFieldRow("Archive Name") {
                        TextField(
                            "Archive Name",
                            text: Binding(
                                get: { viewModel.request.archiveName },
                                set: { viewModel.updateArchiveName($0) }
                            )
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .disabled(viewModel.isCompressing)
                    }
                }

                CardFieldRow("Format") {
                    Picker("Format", selection: $viewModel.request.format) {
                        Section(LocalizedStringKey(CompressionFormatGroup.popular.title)) {
                            ForEach(CompressionFormat.formats(in: .popular)) { format in
                                Text(LocalizedStringKey(format.displayName)).tag(format)
                            }
                        }
                        Section(LocalizedStringKey(CompressionFormatGroup.tarVariants.title)) {
                            ForEach(CompressionFormat.formats(in: .tarVariants)) { format in
                                Text(LocalizedStringKey(format.displayName)).tag(format)
                            }
                        }
                        if viewModel.canUseSingleFileFormats {
                            Section(LocalizedStringKey(CompressionFormatGroup.singleFileStreams.title)) {
                                ForEach(CompressionFormat.formats(in: .singleFileStreams)) { format in
                                    Text(LocalizedStringKey(format.displayName)).tag(format)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(viewModel.isCompressing)
                }

                CardFieldRow("Compression Level") {
                    Picker("Compression Level", selection: $viewModel.request.compressionLevel) {
                        ForEach(CompressionLevel.allCases) { level in
                            Text(LocalizedStringKey(level.displayName)).tag(level)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(viewModel.isCompressing)
                }

                CardFieldRow("Destination") {
                    HStack(spacing: 8) {
                        Text(viewModel.request.destinationDirectory.path)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(CrateLoomTheme.subtleSurface)
                            )
                        Button("Choose…") {
                            viewModel.chooseDestinationDirectory()
                        }
                        .controlSize(.small)
                        .disabled(viewModel.isCompressing)
                    }
                }
            }
        }
    }

    private var filteringCard: some View {
        ModernCard(title: "Filtering", systemImage: "line.3.horizontal.decrease.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Exclude macOS metadata (.DS_Store, __MACOSX, ._*)", isOn: $viewModel.request.excludeMacOSMetadata)
                    .toggleStyle(.checkbox)
                    .disabled(viewModel.isCompressing)

                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isExclusionRulesExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isExclusionRulesExpanded ? 90 : 0))
                                .frame(width: 12)
                            Text("Exclusion Rules")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            let count = viewModel.activeExclusionRules.count
                            if count > 0 {
                                StatusPillBadge(
                                    String(localized: "\(count) active"),
                                    color: CrateLoomTheme.brandPrimary
                                )
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isExclusionHeaderHovered ? CrateLoomTheme.subtleSurface : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isExclusionHeaderHovered = hovering
                    }

                    if isExclusionRulesExpanded {
                        VStack(alignment: .leading, spacing: 10) {
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                                GridRow {
                                    exclusionPresetToggle(.git)
                                    exclusionPresetToggle(.nodeModules)
                                }
                                GridRow {
                                    exclusionPresetToggle(.buildArtifacts)
                                    exclusionPresetToggle(.pythonCache)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Custom glob patterns")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField(
                                    "Custom glob patterns",
                                    text: $viewModel.customExclusionInput,
                                    prompt: Text("*.log, *.tmp, coverage"),
                                    axis: .vertical
                                )
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(2...4)
                                .disabled(viewModel.isCompressing)
                                Text("Separate patterns with commas or new lines (Option+Return). Applies to this Compression Request only.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 10)
                        .padding(.horizontal, 8)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    private var splitVolumesCard: some View {
        ModernCard(title: "Split Archive", systemImage: "square.split.2x1") {
            VStack(alignment: .leading, spacing: 10) {
                CardFieldRow("Split to volumes") {
                    Picker("Split to volumes", selection: $viewModel.splitPreset) {
                        ForEach(SplitVolumePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(viewModel.isCompressing)
                }

                if viewModel.splitPreset == .custom {
                    CardFieldRow("Volume Size") {
                        HStack(spacing: 8) {
                            TextField("Volume Size", text: $viewModel.customSplitValue)
                                .labelsHidden()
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
                    }
                    if viewModel.hasInvalidCustomSplitSize {
                        Text("Enter a positive whole number for the volume size.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private var encryptionCard: some View {
        ModernCard(title: "Password & Encryption", systemImage: "lock.shield") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Encrypt with AES-256 password", isOn: $viewModel.isEncryptionEnabled)
                    .toggleStyle(.checkbox)
                    .disabled(viewModel.isCompressing)

                if viewModel.isEncryptionEnabled {
                    CardFieldRow("Password") {
                        SecureField("Password", text: $viewModel.password)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .disabled(viewModel.isCompressing)
                    }
                    CardFieldRow("Confirm Password") {
                        SecureField("Confirm Password", text: $viewModel.confirmPassword)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .disabled(viewModel.isCompressing)
                    }

                    if viewModel.passwordMismatch {
                        Text("Passwords do not match.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if viewModel.request.format.supportsHeaderEncryption {
                        Toggle("Encrypt filenames (Header Encryption)", isOn: $viewModel.encryptHeaders)
                            .toggleStyle(.checkbox)
                            .disabled(viewModel.isCompressing)
                    }
                }
            }
        }
    }

    private var footerBar: some View {
        HStack {
            Spacer()
            if viewModel.isCompressing {
                Button(viewModel.isPaused ? String(localized: "Resume") : String(localized: "Pause")) {
                    viewModel.togglePause()
                }
                Button("Cancel", role: .cancel) {
                    viewModel.cancelCompression()
                }
            } else {
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(viewModel.isSeparateArchivesMode
                       ? String(localized: "Create \(viewModel.request.sources.count) Archives")
                       : String(localized: "Compress")) {
                    viewModel.startCompression { createdURLs in
                        onCreated(createdURLs)
                    }
                    onStartProgressHUD?()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!viewModel.canStart)
                .accessibilityIdentifier(AccessibilityID.compressSubmitButton)
            }
        }
    }

    private func exclusionPresetToggle(_ preset: ExclusionRulePreset) -> some View {
        Toggle(
            LocalizedStringKey(preset.displayName),
            isOn: Binding(
                get: { viewModel.selectedExclusionPresets.contains(preset) },
                set: { viewModel.setExclusionPreset(preset, enabled: $0) }
            )
        )
        .toggleStyle(.checkbox)
        .font(.system(.callout, design: .monospaced))
        .disabled(viewModel.isCompressing)
    }
}

/// Presents compression (Quick Compression or Compress with Options) using the unified
/// borderless translucent Progress HUD while compressing.
@MainActor
final class CompressionWindowController {
    static let shared = CompressionWindowController()

    private let host = StandaloneUtilityWindowHost()
    private var activeCancelHandler: (() -> Void)?

    var window: NSWindow? { host.window }

    private init() {
        host.onWillClose = { [weak self] in
            self?.activeCancelHandler?()
            self?.activeCancelHandler = nil
        }
    }

    func presentOptions(request: CompressionRequest) {
        activeCancelHandler?()
        activeCancelHandler = nil

        let sheetViewModel = CompressionSheetViewModel(request: request)
        activeCancelHandler = { [weak sheetViewModel] in
            sheetViewModel?.cancelCompression()
        }

        host.present(
            title: String(localized: "Create Archive"),
            contentSize: NSSize(width: 520, height: 600),
            minSize: NSSize(width: 500, height: 480),
            resizable: true
        ) {
            CompressionRequestSheet(
                viewModel: sheetViewModel,
                onStartProgressHUD: { [weak self, weak sheetViewModel] in
                    guard let self, let sheetViewModel else { return }
                    self.presentOptionsProgressHUD(viewModel: sheetViewModel)
                },
                onDismiss: { [weak self] in
                    self?.close()
                },
                onCreated: { [weak self] createdURLs in
                    self?.activeCancelHandler = nil
                    self?.close()
                    if AppPreferences.shouldRevealOutputInFinder && !createdURLs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(createdURLs)
                    }
                }
            )
        }
    }

    func presentProgressHUD(for viewModel: CompressionSheetViewModel) {
        activeCancelHandler = { [weak viewModel] in
            viewModel?.cancelCompression()
        }
        host.presentHUD {
            CompressionOptionsProgressHUDView(
                viewModel: viewModel,
                onCancel: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.activeCancelHandler = nil
                    self?.presentError(subtitle: subtitle, message: message)
                }
            )
        }
    }

    private func presentOptionsProgressHUD(viewModel: CompressionSheetViewModel) {
        presentProgressHUD(for: viewModel)
    }

    func presentQuickCompression(request: CompressionRequest) {
        activeCancelHandler?()
        activeCancelHandler = nil

        host.presentHUD {
            StandaloneQuickCompressionHUDView(
                request: request,
                onClose: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
                },
                onComplete: { [weak self] createdURL in
                    self?.close()
                    if AppPreferences.shouldRevealOutputInFinder {
                        NSWorkspace.shared.activateFileViewerSelecting([createdURL])
                    }
                }
            )
        }
    }

    private func presentError(subtitle: String?, message: String) {
        host.presentError(
            title: String(localized: "Compression Failed"),
            subtitle: subtitle,
            message: message,
            spacing: 14
        ) { [weak self] in
            self?.close()
        }
    }

    func dismissCompletedHUD() {
        activeCancelHandler = nil
        host.close()
    }

    func close() {
        activeCancelHandler?()
        activeCancelHandler = nil
        host.close()
    }
}

private struct CompressionOptionsProgressHUDView: View {
    @Bindable var viewModel: CompressionSheetViewModel
    let onCancel: () -> Void
    let onError: (String?, String) -> Void

    private var archiveFilename: String {
        if viewModel.isSeparateArchivesMode {
            return String(localized: "\(viewModel.request.sources.count) Archives")
        }
        return "\(viewModel.request.archiveName).\(viewModel.request.format.fileExtension)"
    }

    private var hudSubtitle: String {
        if let separate = viewModel.separateProgressLabel, !separate.isEmpty {
            return separate
        }
        if let entry = viewModel.progress.currentEntry, !entry.isEmpty {
            return entry
        }
        return archiveFilename
    }

    var body: some View {
        ProgressHUDView(
            icon: "archivebox.fill",
            title: String(localized: "Compressing"),
            subtitle: hudSubtitle,
            percentage: viewModel.progress.percentage,
            startDate: viewModel.compressionStartDate,
            estimator: viewModel.throughputEstimator,
            pauseController: viewModel.pauseController,
            isPaused: viewModel.isPaused,
            onTogglePause: {
                viewModel.togglePause()
            },
            onCancel: {
                viewModel.cancelCompression()
                onCancel()
            }
        )
        .onChange(of: viewModel.errorMessage, initial: true) { _, newError in
            if let newError {
                onError(archiveFilename, newError)
            }
        }
    }
}

private struct StandaloneQuickCompressionHUDView: View {
    let request: CompressionRequest
    let onClose: () -> Void
    let onError: (String?, String) -> Void
    let onComplete: (URL) -> Void

    @State private var progress = CompressionProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var pauseController = OperationPauseController()
    @State private var isPaused = false

    private var archiveFilename: String {
        "\(request.archiveName).\(request.format.fileExtension)"
    }

    private var hudSubtitle: String {
        if let entry = progress.currentEntry, !entry.isEmpty {
            return entry
        }
        return archiveFilename
    }

    var body: some View {
        ProgressHUDView(
            icon: "archivebox.fill",
            title: String(localized: "Compressing"),
            subtitle: hudSubtitle,
            percentage: progress.percentage,
            startDate: startDate,
            estimator: throughputEstimator,
            pauseController: pauseController,
            isPaused: isPaused,
            onTogglePause: {
                if isPaused {
                    pauseController.resume()
                    isPaused = false
                } else {
                    pauseController.pause()
                    isPaused = true
                }
            },
            onCancel: onClose
        )
        .task {
            await OperationPauseController.withController(pauseController) {
                let totalBytes = await ThroughputEstimator.computeTotalByteSize(of: request.sources)
                guard !Task.isCancelled else { return }
                startDate = Date()
                pauseController.resetElapsedClock(at: startDate)
                throughputEstimator = ThroughputEstimator(totalBytes: totalBytes)
                do {
                    let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
                    let zstdURL = try? ArchiveEngine.resolveZstdURL()
                    let engine = ArchiveEngine(sevenZipURL: sevenZipURL, zstdURL: zstdURL)
                    let createdURL = try await engine.compress(request) { update in
                        Task { @MainActor in
                            progress = update
                            throughputEstimator.update(
                                percentage: update.percentage,
                                elapsedSeconds: pauseController.activeElapsedSeconds(since: startDate)
                            )
                        }
                    }
                    try Task.checkCancellation()
                    onComplete(createdURL)
                } catch is CancellationError {
                    // Closed by user
                } catch {
                    onError(archiveFilename, error.localizedDescription)
                }
            }
        }
        .onDisappear {
            pauseController.resumeAllForCancellation()
        }
    }
}
