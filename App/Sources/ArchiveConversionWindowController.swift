import AppKit
import CrateLoomCore
import SwiftUI

/// Presents batch Archive Conversion in a standalone modern-card window.
@MainActor
final class ArchiveConversionWindowController: NSObject, NSWindowDelegate {
    static let shared = ArchiveConversionWindowController()

    private(set) var window: NSWindow?
    private var runID = UUID()

    func present(archiveURLs: [URL]) {
        var seen = Set<String>()
        let supportedArchives = archiveURLs.filter { url in
            guard !url.hasDirectoryPath, ArchiveFormat.detect(from: url) != nil else { return false }
            return seen.insert(url.standardizedFileURL.path).inserted
        }
        guard let firstArchive = supportedArchives.first else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }

        AppIdleQuitCoordinator.shared.cancelPendingTermination()

        let id = UUID()
        runID = id

        let rootView = ArchiveConversionView(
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
        .id(id)

        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []

        let targetWindow: NSWindow
        if let existing = window {
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            window = newWindow
            targetWindow = newWindow
        }

        targetWindow.title = supportedArchives.count == 1
            ? String(localized: "Convert \(firstArchive.lastPathComponent)")
            : String(localized: "Convert \(supportedArchives.count) Archives")
        targetWindow.titlebarAppearsTransparent = true
        targetWindow.backgroundColor = CrateLoomTheme.canvasNSColor
        targetWindow.contentMinSize = NSSize(width: 480, height: 340)
        targetWindow.setContentSize(NSSize(width: 520, height: 470))
        targetWindow.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            self.window?.contentViewController = nil
            AppIdleQuitCoordinator.shared.evaluate()
        }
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
    @State private var passwordPrompt: PasswordPromptState?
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
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernWindowHeader(
                        icon: "exclamationmark.triangle.fill",
                        iconTint: .red,
                        title: String(localized: "Conversion Failed"),
                        subtitle: currentArchiveName ?? archiveURLs.first?.lastPathComponent
                    )
                    ScrollView {
                        ModernAlertBanner(message: errorMessage)
                    }
                    .frame(minHeight: 44, maxHeight: .infinity)
                    HStack {
                        Spacer()
                        Button("Close", action: onClose)
                            .buttonStyle(BrandPrimaryButtonStyle())
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(CrateLoomTheme.windowPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CrateLoomTheme.canvasBackground)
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

                    HStack(spacing: 8) {
                        Spacer()
                        Button(isPaused ? String(localized: "Resume") : String(localized: "Pause")) {
                            togglePause()
                        }

                        Button("Cancel", role: .cancel) {
                            pauseController.resumeAllForCancellation()
                            isPaused = false
                            conversionTask?.cancel()
                            onClose()
                        }
                    }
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
        .sheet(item: $passwordPrompt) { promptState in
            PasswordPromptSheet(
                state: promptState,
                isSubmitting: false,
                onCancel: {
                    resolvePendingPassword(nil)
                },
                onSubmit: { supplied in
                    resolvePendingPassword(supplied)
                }
            )
        }
        .onDisappear {
            pauseController.resumeAllForCancellation()
            conversionTask?.cancel()
        }
    }

    private func togglePause() {
        if isPaused {
            pauseController.resume()
            isPaused = false
        } else {
            pauseController.pause()
            isPaused = true
        }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destinationDirectory
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url {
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
                guard let supplied = await promptForPassword(for: archiveURL, errorMessage: passwordError) else {
                    return nil
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                passwordError = String(localized: "Incorrect password. Please try again.")
                guard let supplied = await promptForPassword(for: archiveURL, errorMessage: passwordError) else {
                    return nil
                }
                enteredPassword = supplied
            }
        }
    }

    @MainActor
    private func resolvePendingPassword(_ password: String?) {
        guard case .batchPassword(let onResult) = passwordPrompt?.mode else { return }
        passwordPrompt = nil
        onResult(password)
    }

    @MainActor
    private func promptForPassword(for archiveURL: URL, errorMessage: String?) async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                passwordPrompt = PasswordPromptState(
                    archiveURL: archiveURL,
                    mode: .batchPassword { password in
                        continuation.resume(returning: password)
                    },
                    errorMessage: errorMessage
                )
            }
        } onCancel: {
            Task { @MainActor in
                resolvePendingPassword(nil)
            }
        }
    }
}
