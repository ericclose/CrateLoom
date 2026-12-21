import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct CompressionRequestSheet: View {
    @Bindable var viewModel: CompressionSheetViewModel
    let onDismiss: () -> Void
    let onSubmit: ([CompressionRequest]) -> Void

    @State private var isExclusionRulesExpanded = false
    @State private var isExclusionHeaderHovered = false

    private var sourceSummary: String {
        if viewModel.draft.request.sources.count == 1, let first = viewModel.draft.request.sources.first {
            return first.lastPathComponent
        }
        return String(localized: "\(viewModel.draft.request.sources.count) items selected")
    }

    var body: some View {
        VStack(spacing: 0) {
            ModernWindowHeader(
                icon: "archivebox.fill",
                title: String(localized: "Create Archive"),
                subtitle: sourceSummary
            ) {
                StatusPillBadge(
                    viewModel.draft.request.format.fileExtension.uppercased(),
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

                    if !viewModel.draft.request.format.isSingleFileStream {
                        filteringCard
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if viewModel.draft.canUseSplitVolumes {
                        splitVolumesCard
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if viewModel.draft.request.format.supportsEncryption {
                        encryptionCard
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if let errorMessage = viewModel.errorMessage {
                        ModernAlertBanner(message: errorMessage)
                    }
                }
                .padding(.horizontal, CrateLoomTheme.windowPadding)
                .padding(.vertical, 14)
                .animation(.easeInOut(duration: 0.18), value: viewModel.draft.request.format)
                .animation(.easeInOut(duration: 0.18), value: viewModel.draft.isEncryptionEnabled)
                .animation(.easeInOut(duration: 0.18), value: viewModel.draft.splitPreset)
            }
            .frame(minHeight: 280, maxHeight: .infinity)

            Divider()

            footerBar
                .padding(.horizontal, CrateLoomTheme.windowPadding)
                .padding(.vertical, 14)
        }
        .background(CrateLoomTheme.canvasBackground)
        .frame(minWidth: 500, idealWidth: 520, maxWidth: .infinity, minHeight: 480, idealHeight: 600, maxHeight: .infinity)
    }

    private var outputSettingsCard: some View {
        ModernCard(title: "Archive Settings", systemImage: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 10) {
                if viewModel.draft.canUseSeparateArchivesMode {
                    CardFieldRow("Archive Mode") {
                        Picker("Archive Mode", selection: $viewModel.draft.isSeparateArchivesMode) {
                            Text("Single Archive").tag(false)
                            Text("Separate Archives (\(viewModel.draft.request.sources.count) items)").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                }

                if !viewModel.draft.isSeparateArchivesMode {
                    CardFieldRow("Archive Name") {
                        TextField(
                            "Archive Name",
                            text: Binding(
                                get: { viewModel.draft.request.archiveName },
                                set: { viewModel.draft.updateArchiveName($0) }
                            )
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                    }
                }

                CardFieldRow("Format") {
                    Picker("Format", selection: $viewModel.draft.request.format) {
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
                        if viewModel.draft.canUseSingleFileFormats {
                            Section(LocalizedStringKey(CompressionFormatGroup.singleFileStreams.title)) {
                                ForEach(CompressionFormat.formats(in: .singleFileStreams)) { format in
                                    Text(LocalizedStringKey(format.displayName)).tag(format)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                CardFieldRow("Compression Level") {
                    Picker("Compression Level", selection: $viewModel.draft.request.compressionLevel) {
                        ForEach(CompressionLevel.allCases) { level in
                            Text(LocalizedStringKey(level.displayName)).tag(level)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                CardFieldRow("Destination") {
                    HStack(spacing: 8) {
                        Text(viewModel.draft.request.destinationDirectory.path)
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
                        .buttonStyle(CapsuleSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var filteringCard: some View {
        ModernCard(title: "Filtering", systemImage: "line.3.horizontal.decrease.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Exclude macOS metadata (.DS_Store, __MACOSX, ._*)", isOn: $viewModel.draft.request.excludeMacOSMetadata)
                    .toggleStyle(.checkbox)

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
                            let count = viewModel.draft.activeExclusionRules.count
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
                                    text: $viewModel.draft.customExclusionInput,
                                    prompt: Text("*.log, *.tmp, coverage"),
                                    axis: .vertical
                                )
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(2...4)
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
                    Picker("Split to volumes", selection: $viewModel.draft.splitPreset) {
                        ForEach(SplitVolumePreset.allCases) { preset in
                            Text(LocalizedStringKey(preset.displayName)).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                if viewModel.draft.splitPreset == .custom {
                    CardFieldRow("Volume Size") {
                        HStack(spacing: 8) {
                            TextField("Volume Size", text: $viewModel.draft.customSplitValue)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 100)
                            Picker("", selection: $viewModel.draft.customSplitUnit) {
                                Text(SplitVolumeUnit.megabytes.displayName).tag(SplitVolumeUnit.megabytes)
                                Text(SplitVolumeUnit.gigabytes.displayName).tag(SplitVolumeUnit.gigabytes)
                            }
                            .labelsHidden()
                            .frame(width: 72)
                            Spacer()
                        }
                    }
                    if viewModel.draft.hasInvalidCustomSplitSize {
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
                Toggle("Encrypt with AES-256 password", isOn: $viewModel.draft.isEncryptionEnabled)
                    .toggleStyle(.checkbox)

                if viewModel.draft.isEncryptionEnabled {
                    CardFieldRow("Password") {
                        SecureField("Password", text: $viewModel.draft.password)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                    }
                    CardFieldRow("Confirm Password") {
                        SecureField("Confirm Password", text: $viewModel.draft.confirmPassword)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                    }

                    if viewModel.draft.passwordMismatch {
                        Text("Passwords do not match.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if viewModel.draft.request.format.supportsHeaderEncryption {
                        Toggle("Encrypt filenames (Header Encryption)", isOn: $viewModel.draft.encryptHeaders)
                            .toggleStyle(.checkbox)
                    }
                }
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(CapsuleSecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)

            Button(viewModel.draft.isSeparateArchivesMode
                   ? String(localized: "Create \(viewModel.draft.request.sources.count) Archives")
                   : String(localized: "Compress")) {
                if let requests = viewModel.buildExecutionRequests() {
                    onSubmit(requests)
                }
            }
            .buttonStyle(BrandPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(!viewModel.draft.canStart)
            .accessibilityIdentifier(AccessibilityID.compressSubmitButton)
        }
    }

    private func exclusionPresetToggle(_ preset: ExclusionRulePreset) -> some View {
        Toggle(
            LocalizedStringKey(preset.displayName),
            isOn: Binding(
                get: { viewModel.draft.selectedExclusionPresets.contains(preset) },
                set: { viewModel.draft.setExclusionPreset(preset, enabled: $0) }
            )
        )
        .toggleStyle(.checkbox)
        .font(.system(.callout, design: .monospaced))
    }
}

/// Presents compression (**Quick Compression** or options-based **Compression Request**)
/// using the unified borderless translucent **Progress HUD** backed by `BatchOperationRunner`.
@MainActor
final class CompressionWindowController {
    static let shared = CompressionWindowController()

    private let host = StandaloneUtilityWindowHost()

    var window: NSWindow? { host.window }

    private init() {}

    func presentOptions(request: CompressionRequest) {
        let sheetViewModel = CompressionSheetViewModel(request: request)
        host.present(
            title: String(localized: "Create Archive"),
            contentSize: NSSize(width: 520, height: 600),
            minSize: NSSize(width: 500, height: 480),
            resizable: true
        ) {
            CompressionRequestSheet(
                viewModel: sheetViewModel,
                onDismiss: { [weak self] in
                    self?.close()
                },
                onSubmit: { [weak self] requests in
                    self?.presentCompression(requests: requests)
                }
            )
        }
    }

    func presentQuickCompression(request: CompressionRequest) {
        presentCompression(requests: [request])
    }

    func presentCompression(
        requests: [CompressionRequest],
        onComplete: (([URL]) -> Void)? = nil
    ) {
        guard !requests.isEmpty else { return }
        let totalCount = requests.count
        host.presentHUD {
            StandaloneBatchProgressHUDView<CompressionRequest, URL>(
                icon: "archivebox.fill",
                items: requests,
                itemLabel: { "\($0.archiveName).\($0.format.fileExtension)" },
                title: { snapshot in
                    if totalCount == 1 {
                        return String(localized: "Compressing")
                    }
                    return String(localized: "Compressing \(snapshot.itemIndex + 1) / \(totalCount)")
                },
                onCancel: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
                },
                onComplete: { [weak self] createdURLs in
                    self?.close()
                    if let onComplete {
                        onComplete(createdURLs)
                    } else if AppPreferencesStore.shared.revealOutputInFinder && !createdURLs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(createdURLs)
                    }
                },
                executeItem: { compressionRequest, context, _, _ in
                    let totalBytes = await ThroughputEstimator.computeTotalByteSize(of: compressionRequest.sources)
                    try Task.checkCancellation()
                    let engine = try StandaloneUtilityWindowHost.makeEngine()
                    let onProgress = context.beginAttempt(expectedBytes: totalBytes)
                    return try await engine.compress(compressionRequest, onProgress: onProgress)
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

    func close() {
        host.close()
    }
}
