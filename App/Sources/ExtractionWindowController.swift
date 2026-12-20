import AppKit
import CrateLoomCore
import SwiftUI

/// Presents Finder-triggered extraction (`Extract Here`, `Extract to "<name>/"`, `Extract to…`)
/// in a standalone compact progress window without opening the main Archive browser window.
@MainActor
final class ExtractionWindowController: NSObject, NSWindowDelegate {
    static let shared = ExtractionWindowController()

    private(set) var window: NSWindow?
    private var runID = UUID()

    func present(
        archiveURLs: [URL],
        promptForDestination: Bool,
        strategy: ExtractionStrategy
    ) {
        var seenPaths = Set<String>()
        let supportedArchives = archiveURLs.filter { url in
            guard !url.hasDirectoryPath, ArchiveFormat.detect(from: url) != nil else { return false }
            return seenPaths.insert(url.standardizedFileURL.path).inserted
        }
        guard let firstArchive = supportedArchives.first else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }

        AppIdleQuitCoordinator.shared.cancelPendingTermination()

        let chosenDestination: URL?
        if promptForDestination {
            NSApplication.shared.activate(ignoringOtherApps: true)
            guard let picked = chooseDestinationDirectory(
                prompt: String(localized: "Extract"),
                initialDirectory: firstArchive.deletingLastPathComponent()
            ) else {
                AppIdleQuitCoordinator.shared.evaluate()
                return
            }
            chosenDestination = picked
        } else {
            chosenDestination = nil
        }

        let id = UUID()
        runID = id

        let rootView = StandaloneExtractionView(
            archiveURLs: supportedArchives,
            chosenDestination: chosenDestination,
            strategy: strategy,
            onClose: { [weak self] in
                self?.close()
            },
            onComplete: { [weak self] extractedRoots, extractedArchives in
                self?.close()
                if AppPreferences.shouldMoveSourceToTrashAfterExtraction {
                    for archiveURL in extractedArchives {
                        try? FileManager.default.trashItem(at: archiveURL, resultingItemURL: nil)
                    }
                }
                if AppPreferences.shouldRevealOutputInFinder && !extractedRoots.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(extractedRoots)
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
            ? String(localized: "Extracting \(firstArchive.lastPathComponent)")
            : String(localized: "Extracting \(supportedArchives.count) Archives")
        targetWindow.titlebarAppearsTransparent = true
        targetWindow.backgroundColor = CrateLoomTheme.canvasNSColor
        targetWindow.contentMinSize = NSSize(width: 440, height: 210)
        targetWindow.setContentSize(NSSize(width: 480, height: 220))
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
        }
    }

    private func chooseDestinationDirectory(prompt: String, initialDirectory: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private struct StandaloneExtractionView: View {
    let archiveURLs: [URL]
    let chosenDestination: URL?
    let strategy: ExtractionStrategy
    let onClose: () -> Void
    let onComplete: ([URL], [URL]) -> Void

    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var currentArchiveName: String?
    @State private var passwordPrompt: PasswordPromptState?
    @State private var conflictPrompt: ConflictPromptState?
    @State private var errorMessage: String?
    @State private var pauseController = OperationPauseController()
    @State private var isPaused = false

    private var headerTitle: String {
        if archiveURLs.count == 1, let first = archiveURLs.first {
            return String(localized: "Extracting \(first.lastPathComponent)…")
        }
        return String(localized: "Extracting \(archiveURLs.count) Archives…")
    }

    private var subtitle: String {
        if let currentEntry = progress.currentEntry, !currentEntry.isEmpty {
            return currentEntry
        }
        if let currentArchiveName {
            return currentArchiveName
        }
        return archiveURLs.first?.lastPathComponent ?? ""
    }

    var body: some View {
        Group {
            if let errorMessage {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernWindowHeader(
                        icon: "exclamationmark.triangle.fill",
                        iconTint: .red,
                        title: String(localized: "Extraction Failed"),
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
            } else {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernWindowHeader(
                        icon: "arrow.down.doc.fill",
                        title: headerTitle,
                        subtitle: archiveURLs.count > 1 ? currentArchiveName : nil
                    )

                    ModernProgressCard(
                        statusText: subtitle,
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
                        .controlSize(.regular)

                        Button("Cancel", role: .cancel) {
                            pauseController.resumeAllForCancellation()
                            isPaused = false
                            onClose()
                        }
                        .controlSize(.regular)
                    }
                }
                .padding(CrateLoomTheme.windowPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                onSubmit: { password in
                    resolvePendingPassword(password)
                }
            )
        }
        .sheet(item: $conflictPrompt) { conflictState in
            ConflictResolutionSheet(state: conflictState)
        }
        .task {
            await OperationPauseController.withController(pauseController) {
                await runExtraction()
            }
        }
        .onDisappear {
            pauseController.resumeAllForCancellation()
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

    @MainActor
    private func runExtraction() async {
        startDate = Date()
        var extractedRoots: [URL] = []
        var extractedArchives: [URL] = []

        do {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

            for archiveURL in archiveURLs {
                try Task.checkCancellation()
                currentArchiveName = archiveURL.lastPathComponent
                let destination = chosenDestination ?? archiveURL.deletingLastPathComponent()
                let session = ArchiveSession(archiveURL: archiveURL, engine: engine)
                do {
                    let extracted = try await extractSingleArchive(
                        session: session,
                        archiveURL: archiveURL,
                        to: destination
                    )
                    if !extracted.isEmpty {
                        extractedRoots.append(contentsOf: extracted)
                        extractedArchives.append(archiveURL)
                    }
                    await session.close()
                } catch {
                    await session.close()
                    throw error
                }
            }

            onComplete(extractedRoots, extractedArchives)
        } catch is CancellationError {
            // Closed by user
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func extractSingleArchive(
        session: ArchiveSession,
        archiveURL: URL,
        to destination: URL
    ) async throws -> [URL] {
        var passwordError: String?
        var enteredPassword: String?

        let isCompressedTar = ArchiveFormat.detect(from: archiveURL)?.isCompressedTar == true

        while true {
            try Task.checkCancellation()
            do {
                let expectedBytes: UInt64
                if isCompressedTar {
                    // Skip pre-extraction `session.open()` for compressed TAR Archives to avoid
                    // decompressing multi-GB .tar.gz/.tar.bz2/.tar.xz/.tar.zst streams twice.
                    // Stage-1 progress (`7zz x -so -bsp2`) reports percentage against the compressed
                    // input file, so on-disk archive size yields accurate throughput and ETA.
                    expectedBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                } else {
                    let loaded = try await session.open(password: enteredPassword, filenameEncoding: .automatic)
                    let uncompressed = loaded.overallStatistics().uncompressedSize
                    if uncompressed > 0 {
                        expectedBytes = uncompressed
                    } else {
                        expectedBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                    }
                }
                try Task.checkCancellation()
                let token = UUID()
                progressToken = token
                startDate = Date()
                pauseController.resetElapsedClock(at: startDate)
                progress = OperationProgress(percentage: 0)
                throughputEstimator = ThroughputEstimator(totalBytes: expectedBytes)
                return try await session.extractAll(
                    to: destination,
                    strategy: strategy,
                    onProgress: { update in
                        Task { @MainActor in
                            guard progressToken == token else { return }
                            progress = update
                            throughputEstimator.update(
                                percentage: update.percentage,
                                elapsedSeconds: pauseController.activeElapsedSeconds(since: startDate)
                            )
                        }
                    },
                    onConflict: { conflict in
                        await promptForConflict(conflict)
                    }
                )
            } catch ArchiveEngineError.passwordRequired {
                guard let supplied = await promptForPassword(for: archiveURL, errorMessage: passwordError) else {
                    return []
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                passwordError = String(localized: "Incorrect password. Please try again.")
                guard let supplied = await promptForPassword(for: archiveURL, errorMessage: passwordError) else {
                    return []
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

    @MainActor
    private func promptForConflict(_ conflict: FileConflict) async -> ConflictDecision {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                conflictPrompt = ConflictPromptState(conflict: conflict) { decision in
                    conflictPrompt = nil
                    continuation.resume(returning: decision)
                }
            }
        } onCancel: {
            Task { @MainActor in
                if let pending = conflictPrompt {
                    conflictPrompt = nil
                    pending.resolve(ConflictDecision(action: .skip, applyToAll: true))
                }
            }
        }
    }
}
