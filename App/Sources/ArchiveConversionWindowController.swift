import AppKit
import CrateLoomCore
import SwiftUI

/// Presents batch Archive Conversion in a standalone modern-card window.
@MainActor
final class ArchiveConversionWindowController {
    static let shared = ArchiveConversionWindowController()

    private let host = StandaloneUtilityWindowHost {
        AppIdleQuitCoordinator.shared.evaluate()
    }

    var window: NSWindow? { host.window }

    func present(archiveURLs: [URL]) {
        let supportedArchives = StandaloneUtilityWindowHost.uniqueSupportedArchives(from: archiveURLs)
        guard let firstArchive = supportedArchives.first else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }

        AppIdleQuitCoordinator.shared.cancelPendingTermination()

        let title = supportedArchives.count == 1
            ? String(localized: "Convert \(firstArchive.lastPathComponent)")
            : String(localized: "Convert \(supportedArchives.count) Archives")

        host.present(
            title: title,
            contentSize: NSSize(width: 520, height: 470),
            minSize: NSSize(width: 480, height: 340)
        ) {
            ArchiveConversionView(
                archiveURLs: supportedArchives,
                initialDestination: firstArchive.deletingLastPathComponent(),
                onClose: { [weak self] in
                    self?.close()
                },
                onComplete: { [weak self] outputURLs in
                    self?.close()
                    if AppPreferences.shouldRevealOutputInFinder && !outputURLs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(outputURLs)
                    }
                }
            )
        }
    }

    func close() {
        host.close()
    }
}

private struct ArchiveConversionView: View {
    let archiveURLs: [URL]
    let onClose: () -> Void
    let onComplete: ([URL]) -> Void

    @State private var targetFormat: CompressionFormat = .zip
    @State private var compressionLevel: CompressionLevel = .normal
    @State private var destinationDirectory: URL
    @State private var encryptEnabled = false
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var encryptHeaders = true
    @State private var moveSourceToTrash = false

    @State private var isConverting = false
    @State private var conversionTask: Task<Void, Never>?
    @State private var currentArchiveIndex = 0
    @State private var currentArchiveName: String?
    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var passwordCoordinator = BatchPasswordPromptCoordinator()
    @State private var errorMessage: String?
    @State private var pauseController = OperationPauseController()
    @State private var isPaused = false

    init(
        archiveURLs: [URL],
        initialDestination: URL,
        onClose: @escaping () -> Void,
        onComplete: @escaping ([URL]) -> Void
    ) {
        self.archiveURLs = archiveURLs
        self._destinationDirectory = State(initialValue: initialDestination)
        self.onClose = onClose
        self.onComplete = onComplete
    }

    private var headerTitle: String {
        if archiveURLs.count == 1, let first = archiveURLs.first {
            return isConverting
                ? String(localized: "Converting \(first.lastPathComponent)…")
                : String(localized: "Convert Archive")
        }
        return isConverting
            ? String(localized: "Converting \(archiveURLs.count) Archives…")
            : String(localized: "Convert \(archiveURLs.count) Archives")
    }

    private var headerSubtitle: String? {
        if isConverting {
            if archiveURLs.count > 1, let name = currentArchiveName {
                return "\(currentArchiveIndex + 1) / \(archiveURLs.count) · \(name)"
            }
            return currentArchiveName
        }
        if archiveURLs.count == 1 {
            return archiveURLs.first?.lastPathComponent
        }
        return String(localized: "\(archiveURLs.count) Archives selected")
    }

    private var validationError: String? {
        guard targetFormat.supportsEncryption && encryptEnabled else { return nil }
        if password.isEmpty {
            return String(localized: "Enter a password to encrypt the converted Archive.")
        }
        if password != confirmPassword {
            return String(localized: "Passwords do not match.")
        }
        return nil
    }

    var body: some View {
        Group {
            if let errorMessage {
                UtilityOperationErrorView(
                    title: String(localized: "Conversion Failed"),
                    subtitle: currentArchiveName ?? archiveURLs.first?.lastPathComponent,
                    errorMessage: errorMessage,
                    onClose: onClose
                )
            } else if isConverting {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernWindowHeader(
                        icon: "arrow.triangle.2.circlepath",
                        title: headerTitle,
                        subtitle: headerSubtitle
                    ) {
                        StatusPillBadge(targetFormat.fileExtension.uppercased(), color: CrateLoomTheme.brandPrimary)
                    }

                    ModernProgressCard(
                        statusText: progress.currentEntry ?? currentArchiveName ?? "",
                        percentage: progress.percentage,
                        startDate: startDate,
                        estimator: throughputEstimator,
                        pauseController: pauseController,
                        isPaused: isPaused
                    )

                    Spacer(minLength: 0)

                    UtilityOperationProgressFooter(
                        pauseController: pauseController,
                        isPaused: $isPaused,
                        onCancel: {
                            conversionTask?.cancel()
                            onClose()
                        }
                    )
                }
                .padding(CrateLoomTheme.windowPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CrateLoomTheme.canvasBackground)
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                            ModernWindowHeader(
                                icon: "arrow.triangle.2.circlepath",
                                title: headerTitle,
                                subtitle: headerSubtitle
                            ) {
                                StatusPillBadge(targetFormat.fileExtension.uppercased(), color: CrateLoomTheme.brandPrimary)
                            }

                            ModernCard(title: "Conversion Settings", systemImage: "slider.horizontal.3") {
                                VStack(alignment: .leading, spacing: 10) {
                                    CardFieldRow("Target Format") {
                                        Picker("", selection: $targetFormat) {
                                            ForEach(ArchiveEngine.convertibleTargetFormats) { format in
                                                Text(format.displayName).tag(format)
                                            }
                                        }
                                        .labelsHidden()
                                    }

                                    CardFieldRow("Compression Level") {
                                        Picker("", selection: $compressionLevel) {
                                            ForEach(CompressionLevel.allCases) { level in
                                                Text(level.displayName).tag(level)
                                            }
                                        }
                                        .pickerStyle(.segmented)
                                        .labelsHidden()
                                    }

                                    CardFieldRow("Destination") {
                                        HStack(spacing: 8) {
                                            Text(destinationDirectory.path)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            Button("Choose…") {
                                                chooseDestination()
                                            }
                                            .controlSize(.small)
                                        }
                                    }
                                }
                            }

                            if targetFormat.supportsEncryption {
                                ModernCard(title: "Password & Encryption", systemImage: "lock.shield") {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Toggle("Encrypt with AES-256 password", isOn: $encryptEnabled)
                                            .toggleStyle(.checkbox)

                                        if encryptEnabled {
                                            CardFieldRow("Password") {
                                                SecureField("Enter password", text: $password)
                                                    .textFieldStyle(.roundedBorder)
                                            }
                                            CardFieldRow("Verify") {
                                                SecureField("Re-enter password", text: $confirmPassword)
                                                    .textFieldStyle(.roundedBorder)
                                            }
                                            if targetFormat == .sevenZip {
                                                Toggle("Encrypt file names (Header Encryption)", isOn: $encryptHeaders)
                                                    .toggleStyle(.checkbox)
                                            }
                                        }
                                    }
                                }
                            }

                            ModernCard(title: "After Conversion", systemImage: "trash.circle") {
                                Toggle("Move source Archive to Trash after conversion", isOn: $moveSourceToTrash)
                                    .toggleStyle(.checkbox)
                            }
                        }
                        .padding(CrateLoomTheme.windowPadding)
                    }

                    Divider()

                    HStack {
                        if let validationError {
                            Text(validationError)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Cancel", role: .cancel, action: onClose)
                        Button("Convert") {
                            startConversion()
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(validationError != nil)
                        .accessibilityIdentifier(AccessibilityID.convertSubmitButton)
                    }
                    .padding(.horizontal, CrateLoomTheme.windowPadding)
                    .padding(.vertical, 12)
                }
                .background(CrateLoomTheme.canvasBackground)
            }
        }
        .batchPasswordSheet(passwordCoordinator)
        .onDisappear {
            pauseController.resumeAllForCancellation()
            conversionTask?.cancel()
        }
    }

    private func chooseDestination() {
        if let url = StandaloneUtilityWindowHost.chooseDirectory(
            prompt: String(localized: "Choose"),
            initialDirectory: destinationDirectory
        ) {
            destinationDirectory = url
        }
    }

    private func startConversion() {
        isConverting = true
        let targetEncryption: ArchiveEncryption? = (targetFormat.supportsEncryption && encryptEnabled && !password.isEmpty)
            ? ArchiveEncryption(password: password, encryptHeaders: targetFormat == .sevenZip ? encryptHeaders : false)
            : nil

        conversionTask = Task {
            await OperationPauseController.withController(pauseController) {
                await runConversion(targetEncryption: targetEncryption)
            }
        }
    }

    @MainActor
    private func runConversion(targetEncryption: ArchiveEncryption?) async {
        AppIdleQuitCoordinator.shared.beginBackgroundActivity()
        defer { AppIdleQuitCoordinator.shared.endBackgroundActivity() }

        var outputURLs: [URL] = []

        do {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            let zstdURL = try? ArchiveEngine.resolveZstdURL()
            let engine = ArchiveEngine(sevenZipURL: sevenZipURL, zstdURL: zstdURL)

            for (index, archiveURL) in archiveURLs.enumerated() {
                try Task.checkCancellation()
                currentArchiveIndex = index
                currentArchiveName = archiveURL.lastPathComponent

                let expectedBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                let result = try await convertSingleArchive(
                    engine: engine,
                    archiveURL: archiveURL,
                    expectedBytes: expectedBytes,
                    targetEncryption: targetEncryption
                )
                if let result {
                    outputURLs.append(result.outputArchiveURL)
                }
            }

            onComplete(outputURLs)
        } catch is CancellationError {
            // Cancelled by user
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func convertSingleArchive(
        engine: ArchiveEngine,
        archiveURL: URL,
        expectedBytes: UInt64,
        targetEncryption: ArchiveEncryption?
    ) async throws -> ArchiveConversionResult? {
        var passwordError: String?
        var enteredPassword: String?

        while true {
            try Task.checkCancellation()
            let token = UUID()
            progressToken = token
            startDate = Date()
            pauseController.resetElapsedClock(at: startDate)
            progress = OperationProgress(percentage: 0)
            throughputEstimator = ThroughputEstimator(totalBytes: expectedBytes)

            let request = ArchiveConversionRequest(
                sourceArchiveURL: archiveURL,
                destinationDirectory: destinationDirectory,
                targetFormat: targetFormat,
                compressionLevel: compressionLevel,
                encryption: targetEncryption,
                sourcePassword: enteredPassword,
                moveSourceToTrash: moveSourceToTrash
            )

            do {
                return try await engine.convertArchive(request) { update in
                    Task { @MainActor in
                        guard progressToken == token else { return }
                        progress = update
                        throughputEstimator.update(
                            percentage: update.percentage,
                            elapsedSeconds: pauseController.activeElapsedSeconds(since: startDate)
                        )
                    }
                }
            } catch ArchiveEngineError.passwordRequired {
                guard let supplied = await passwordCoordinator.prompt(for: archiveURL, errorMessage: passwordError) else {
                    return nil
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                passwordError = String(localized: "Incorrect password. Please try again.")
                guard let supplied = await passwordCoordinator.prompt(for: archiveURL, errorMessage: passwordError) else {
                    return nil
                }
                enteredPassword = supplied
            }
        }
    }
}
