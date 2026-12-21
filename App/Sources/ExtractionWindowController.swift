import AppKit
import CrateLoomCore
import SwiftUI

private struct ExtractedArchiveOutput: Sendable {
    let archiveURL: URL
    let extractedRoots: [URL]
}

/// Presents extraction (`Extract Here`, `Extract to "<name>/"`, `Extract to…`)
/// in the borderless translucent Progress HUD. Switches to a titled error window
/// only when an error occurs.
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

        let archiveCount = supportedArchives.count
        host.presentHUD {
            StandaloneBatchProgressHUDView<URL, ExtractedArchiveOutput>(
                icon: "shippingbox.and.arrow.backward",
                items: supportedArchives,
                itemLabel: { $0.lastPathComponent },
                title: { _ in
                    if archiveCount == 1 {
                        return String(localized: "Extracting")
                    }
                    return String(localized: "Extracting \(archiveCount) Archives")
                },
                onCancel: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
                },
                onComplete: { [weak self] outputs in
                    self?.close()
                    let extractedRoots = outputs.flatMap(\.extractedRoots)
                    let extractedArchives = outputs.map(\.archiveURL)
                    if AppPreferencesStore.shared.moveSourceToTrashAfterExtraction {
                        for archiveURL in extractedArchives {
                            try? FileManager.default.trashItem(at: archiveURL, resultingItemURL: nil)
                        }
                    }
                    if AppPreferencesStore.shared.revealOutputInFinder && !extractedRoots.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(extractedRoots)
                    }
                },
                executeItem: { archiveURL, context, passwordCoordinator, conflictCoordinator in
                    let engine = try StandaloneUtilityWindowHost.makeEngine()
                    let destination = chosenDestination ?? archiveURL.deletingLastPathComponent()
                    let session = ArchiveSession(archiveURL: archiveURL, engine: engine)
                    let isCompressedTar = ArchiveFormat.detect(from: archiveURL)?.isCompressedTar == true
                    do {
                        let extracted = try await context.withPasswordRetry(
                            archiveURL: archiveURL,
                            prompter: passwordCoordinator,
                            wrongPasswordMessage: String(localized: "Incorrect password. Please try again.")
                        ) { enteredPassword in
                            let expectedBytes: UInt64
                            if isCompressedTar {
                                // Skip pre-extraction `session.open()` for compressed TAR Archives to avoid
                                // decompressing multi-GB .tar.gz/.tar.bz2/.tar.xz/.tar.zst streams twice.
                                expectedBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                            } else {
                                let loaded = try await session.open(password: enteredPassword, filenameEncoding: .automatic)
                                let uncompressed = loaded.overallStatistics().uncompressedSize
                                expectedBytes = uncompressed > 0
                                    ? uncompressed
                                    : await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                            }
                            try Task.checkCancellation()
                            let onProgress = context.beginAttempt(expectedBytes: expectedBytes)
                            return try await session.extractAll(
                                to: destination,
                                strategy: strategy,
                                onProgress: onProgress,
                                onConflict: { conflict in
                                    await conflictCoordinator.prompt(for: conflict)
                                }
                            )
                        }
                        await session.close()
                        guard let extracted, !extracted.isEmpty else { return nil }
                        return ExtractedArchiveOutput(archiveURL: archiveURL, extractedRoots: extracted)
                    } catch {
                        await session.close()
                        throw error
                    }
                }
            )
        }
    }

    private func presentError(subtitle: String?, message: String) {
        host.presentError(
            title: String(localized: "Extraction Failed"),
            subtitle: subtitle,
            message: message
        ) { [weak self] in
            self?.close()
        }
    }

    func close() {
        host.close()
    }
}
