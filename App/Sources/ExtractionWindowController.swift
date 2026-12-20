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
            onComplete: { [weak self] extractedRoots in
                self?.close()
                if !extractedRoots.isEmpty {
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
        targetWindow.minSize = NSSize(width: 420, height: 150)
        targetWindow.setContentSize(NSSize(width: 460, height: 190))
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
    let onComplete: ([URL]) -> Void

    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var currentArchiveName: String?
    @State private var passwordPrompt: PasswordPromptState?
    @State private var conflictPrompt: ConflictPromptState?
    @State private var errorMessage: String?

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
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                        Text("Extraction Failed")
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
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.title2)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(headerTitle)
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                    }

                    ProgressView(value: Double(progress.percentage), total: 100)

                    HStack {
                        ProgressMetricsText(
                            startDate: startDate,
                            percentage: progress.percentage,
                            estimator: throughputEstimator
                        )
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
            await runExtraction()
        }
    }

    @MainActor
    private func runExtraction() async {
        startDate = Date()
        var extractedRoots: [URL] = []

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
                    extractedRoots.append(contentsOf: extracted)
                    await session.close()
                } catch {
                    await session.close()
                    throw error
                }
            }

            onComplete(extractedRoots)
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

        while true {
            try Task.checkCancellation()
            do {
                let loaded = try await session.open(password: enteredPassword, filenameEncoding: .automatic)
                let uncompressed = loaded.overallStatistics().uncompressedSize
                let expectedBytes: UInt64
                if uncompressed > 0 {
                    expectedBytes = uncompressed
                } else {
                    expectedBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                }
                try Task.checkCancellation()
                let token = UUID()
                progressToken = token
                startDate = Date()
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
                                elapsedSeconds: Date().timeIntervalSince(startDate)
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
