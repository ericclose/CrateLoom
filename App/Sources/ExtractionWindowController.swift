import AppKit
import CrateLoomCore
import SwiftUI

/// Presents extraction (`Extract Here`, `Extract to "<name>/"`, `Extract to…`)
/// in the unified borderless translucent Progress HUD, transitioning to a titled
/// error window only if an error occurs.
@MainActor
final class ExtractionWindowController {
    static let shared = ExtractionWindowController()

    private let host = StandaloneUtilityWindowHost()

    var window: NSWindow? { host.window }

    func present(
        archiveURLs: [URL],
        promptForDestination: Bool,
        strategy: ExtractionStrategy
    ) {
        let supportedArchives = StandaloneUtilityWindowHost.uniqueSupportedArchives(from: archiveURLs)
        guard let firstArchive = supportedArchives.first else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }

        AppIdleQuitCoordinator.shared.cancelPendingTermination()

        let chosenDestination: URL?
        if promptForDestination {
            NSApplication.shared.activate(ignoringOtherApps: true)
            guard let picked = StandaloneUtilityWindowHost.chooseDirectory(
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

        host.presentHUD {
            StandaloneExtractionHUDView(
                archiveURLs: supportedArchives,
                chosenDestination: chosenDestination,
                strategy: strategy,
                onClose: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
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
        }
    }

    private func presentError(subtitle: String?, message: String) {
        host.present(
            title: String(localized: "Extraction Failed"),
            contentSize: NSSize(width: 460, height: 210),
            resizable: false
        ) {
            UtilityOperationErrorView(
                title: String(localized: "Extraction Failed"),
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

private struct StandaloneExtractionHUDView: View {
    let archiveURLs: [URL]
    let chosenDestination: URL?
    let strategy: ExtractionStrategy
    let onClose: () -> Void
    let onError: (String?, String) -> Void
    let onComplete: ([URL], [URL]) -> Void

    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var currentArchiveName: String?
    @State private var passwordCoordinator = BatchPasswordPromptCoordinator()
    @State private var conflictPrompt: ConflictPromptState?
    @State private var pauseController = OperationPauseController()
    @State private var isPaused = false

    private var hudTitle: String {
        if archiveURLs.count == 1 {
            return String(localized: "Extracting")
        }
        return String(localized: "Extracting \(archiveURLs.count) Archives")
    }

    private var hudSubtitle: String {
        if let currentEntry = progress.currentEntry, !currentEntry.isEmpty {
            return currentEntry
        }
        return currentArchiveName ?? (archiveURLs.first?.lastPathComponent ?? "")
    }

    var body: some View {
        ProgressHUDView(
            icon: "shippingbox.and.arrow.backward",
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
            onError(currentArchiveName ?? archiveURLs.first?.lastPathComponent, error.localizedDescription)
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
                guard let supplied = await passwordCoordinator.prompt(for: archiveURL, errorMessage: passwordError) else {
                    return []
                }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                passwordError = String(localized: "Incorrect password. Please try again.")
                guard let supplied = await passwordCoordinator.prompt(for: archiveURL, errorMessage: passwordError) else {
                    return []
                }
                enteredPassword = supplied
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
