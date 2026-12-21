import AppKit
import CrateLoomCore
import SwiftUI

private struct ArchiveConversionOptions {
    let targetFormat: CompressionFormat
    let compressionLevel: CompressionLevel
    let destinationDirectory: URL
    let targetEncryption: ArchiveEncryption?
    let moveSourceToTrash: Bool
}

/// Presents batch Archive Conversion options in a titled configuration window, then transitions
/// cleanly into the borderless translucent Progress HUD while converting.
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
            ArchiveConversionConfigView(
                archiveURLs: supportedArchives,
                initialDestination: firstArchive.deletingLastPathComponent(),
                onClose: { [weak self] in
                    self?.close()
                },
                onStartConversion: { [weak self] options in
                    self?.presentConversionHUD(archiveURLs: supportedArchives, options: options)
                }
            )
        }
    }

    private func presentConversionHUD(archiveURLs: [URL], options: ArchiveConversionOptions) {
        host.presentHUD {
            StandaloneArchiveConversionHUDView(
                archiveURLs: archiveURLs,
                options: options,
                onClose: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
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

    private func presentError(subtitle: String?, message: String) {
        host.present(
            title: String(localized: "Conversion Failed"),
            contentSize: NSSize(width: 460, height: 210),
            resizable: false
        ) {
            UtilityOperationErrorView(
                title: String(localized: "Conversion Failed"),
                subtitle: subtitle,
                errorMessage: message,
                onClose: { [weak self] in
                    self?.close()
                }
            )
        }
    }

    func close() {
        host.close()
    }
}

private struct ArchiveConversionConfigView: View {
    let archiveURLs: [URL]
    let onClose: () -> Void
    let onStartConversion: (ArchiveConversionOptions) -> Void

    @State private var targetFormat: CompressionFormat = .zip
    @State private var compressionLevel: CompressionLevel = .normal
    @State private var destinationDirectory: URL
    @State private var encryptEnabled = false
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var encryptHeaders = true
    @State private var moveSourceToTrash = false

    init(
        archiveURLs: [URL],
        initialDestination: URL,
        onClose: @escaping () -> Void,
        onStartConversion: @escaping (ArchiveConversionOptions) -> Void
    ) {
        self.archiveURLs = archiveURLs
        self._destinationDirectory = State(initialValue: initialDestination)
        self.onClose = onClose
        self.onStartConversion = onStartConversion
    }

    private var headerTitle: String {
        if archiveURLs.count == 1 {
            return String(localized: "Convert Archive")
        }
        return String(localized: "Convert \(archiveURLs.count) Archives")
    }

    private var headerSubtitle: String? {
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
                    let targetEncryption: ArchiveEncryption? = (targetFormat.supportsEncryption && encryptEnabled && !password.isEmpty)
                        ? ArchiveEncryption(password: password, encryptHeaders: targetFormat == .sevenZip ? encryptHeaders : false)
                        : nil
                    onStartConversion(ArchiveConversionOptions(
                        targetFormat: targetFormat,
                        compressionLevel: compressionLevel,
                        destinationDirectory: destinationDirectory,
                        targetEncryption: targetEncryption,
                        moveSourceToTrash: moveSourceToTrash
                    ))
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

    private func chooseDestination() {
        if let url = StandaloneUtilityWindowHost.chooseDirectory(
            prompt: String(localized: "Choose"),
            initialDirectory: destinationDirectory
        ) {
            destinationDirectory = url
        }
    }
}

private struct StandaloneArchiveConversionHUDView: View {
    let archiveURLs: [URL]
    let options: ArchiveConversionOptions
    let onClose: () -> Void
    let onError: (String?, String) -> Void
    let onComplete: ([URL]) -> Void

    @State private var currentArchiveIndex = 0
    @State private var currentArchiveName: String?
    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var passwordCoordinator = BatchPasswordPromptCoordinator()
    @State private var pauseController = OperationPauseController()
    @State private var isPaused = false

    private var hudTitle: String {
        if archiveURLs.count == 1 {
            return String(localized: "Converting")
        }
        return String(localized: "Converting \(currentArchiveIndex + 1) / \(archiveURLs.count)")
    }

    private var hudSubtitle: String {
        if let currentEntry = progress.currentEntry, !currentEntry.isEmpty {
            return currentEntry
        }
        return currentArchiveName ?? (archiveURLs.first?.lastPathComponent ?? "")
    }

    var body: some View {
        ProgressHUDView(
            icon: "arrow.triangle.2.circlepath",
            title: hudTitle,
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
        .batchPasswordSheet(passwordCoordinator)
        .task {
            await OperationPauseController.withController(pauseController) {
                await runConversion()
            }
        }
        .onDisappear {
            pauseController.resumeAllForCancellation()
        }
    }

    @MainActor
    private func runConversion() async {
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
                    expectedBytes: expectedBytes
                )
                if let result {
                    outputURLs.append(result.outputArchiveURL)
                }
            }

            onComplete(outputURLs)
        } catch is CancellationError {
            // Cancelled by user
        } catch {
            onError(currentArchiveName ?? archiveURLs.first?.lastPathComponent, error.localizedDescription)
        }
    }

    @MainActor
    private func convertSingleArchive(
        engine: ArchiveEngine,
        archiveURL: URL,
        expectedBytes: UInt64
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
                destinationDirectory: options.destinationDirectory,
                targetFormat: options.targetFormat,
                compressionLevel: options.compressionLevel,
                encryption: options.targetEncryption,
                sourcePassword: enteredPassword,
                moveSourceToTrash: options.moveSourceToTrash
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
