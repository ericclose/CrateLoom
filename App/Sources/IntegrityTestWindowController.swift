import AppKit
import CrateLoomCore
import SwiftUI

struct IntegrityTestReport: Identifiable {
    let id = UUID()
    let results: [ArchiveIntegrityTestResult]

    var allPassed: Bool {
        !results.isEmpty && results.allSatisfy(\.passed)
    }
}

struct IntegrityTestReportSheet: View {
    let report: IntegrityTestReport
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: report.allPassed ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(report.allPassed ? .green : .red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.allPassed
                         ? String(localized: "Archive Integrity Test Passed")
                         : String(localized: "Archive Integrity Test Failed"))
                        .font(.headline)
                    Text(report.results.count == 1
                         ? report.results[0].archiveURL.lastPathComponent
                         : String(localized: "\(report.results.count) Archives tested"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.results) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: item.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(item.passed ? .green : .red)
                                Text(item.archiveURL.lastPathComponent)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if item.passed {
                                    Text(item.verifiedEntryCount == 1
                                         ? "1 Entry verified"
                                         : "\(item.verifiedEntryCount) Entries verified")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let details = item.errorDetails {
                                Text(details)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 140, maxHeight: .infinity)

            HStack {
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 520, maxWidth: .infinity, minHeight: 240, idealHeight: 340, maxHeight: .infinity)
    }
}

/// Presents Finder-triggered Archive Integrity Test in a standalone compact window
/// without opening the main Archive browser window.
@MainActor
final class IntegrityTestWindowController: NSObject, NSWindowDelegate {
    static let shared = IntegrityTestWindowController()

    private(set) var window: NSWindow?
    private var activeRunID = UUID()

    func present(archiveURLs: [URL]) {
        var seenPaths = Set<String>()
        let supportedArchives = archiveURLs.filter { url in
            guard !url.hasDirectoryPath, ArchiveFormat.detect(from: url) != nil else { return false }
            return seenPaths.insert(url.standardizedFileURL.path).inserted
        }
        guard let firstArchive = supportedArchives.first else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }

        let runID = UUID()
        activeRunID = runID

        let rootView = StandaloneIntegrityTestView(
            archiveURLs: supportedArchives,
            onClose: { [weak self] in
                self?.close()
            }
        )
        .id(runID)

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
            ? String(localized: "Test Archive — \(firstArchive.lastPathComponent)")
            : String(localized: "Test \(supportedArchives.count) Archives")
        targetWindow.minSize = NSSize(width: 480, height: 260)
        targetWindow.setContentSize(NSSize(width: 540, height: 360))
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
}

private struct StandaloneIntegrityTestView: View {
    let archiveURLs: [URL]
    let onClose: () -> Void

    @State private var report: IntegrityTestReport?
    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var currentArchiveName: String?
    @State private var passwordPrompt: PasswordPromptState?
    @State private var errorMessage: String?

    private var headerTitle: String {
        if archiveURLs.count == 1, let first = archiveURLs.first {
            return String(localized: "Testing \(first.lastPathComponent)…")
        }
        return String(localized: "Testing \(archiveURLs.count) Archives…")
    }

    private var subtitle: String {
        if let currentEntry = progress.currentEntry, !currentEntry.isEmpty {
            return currentEntry
        }
        return currentArchiveName ?? (archiveURLs.first?.lastPathComponent ?? "")
    }

    var body: some View {
        Group {
            if let report {
                IntegrityTestReportSheet(report: report, onDismiss: onClose)
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                        Text("Archive Integrity Test Failed")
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
                        Image(systemName: "checkmark.shield.fill")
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
        .task {
            await runIntegrityTests()
        }
    }

    @MainActor
    private func runIntegrityTests() async {
        startDate = Date()
        var results: [ArchiveIntegrityTestResult] = []
        do {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
            for archiveURL in archiveURLs {
                try Task.checkCancellation()
                currentArchiveName = archiveURL.lastPathComponent
                if let result = try await testSingleArchiveWithPrompt(at: archiveURL, engine: engine) {
                    results.append(result)
                }
            }
            if results.isEmpty {
                onClose()
            } else {
                report = IntegrityTestReport(results: results)
            }
        } catch is CancellationError {
            // Closed by user
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func testSingleArchiveWithPrompt(
        at archiveURL: URL,
        engine: ArchiveEngine
    ) async throws -> ArchiveIntegrityTestResult? {
        var passwordError: String?
        var enteredPassword: String?
        let archiveBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
        try Task.checkCancellation()

        while true {
            try Task.checkCancellation()
            let token = UUID()
            progressToken = token
            startDate = Date()
            progress = OperationProgress(percentage: 0)
            throughputEstimator = ThroughputEstimator(totalBytes: archiveBytes)
            do {
                return try await engine.testArchive(
                    at: archiveURL,
                    password: enteredPassword,
                    onProgress: { update in
                        Task { @MainActor in
                            guard progressToken == token else { return }
                            progress = update
                            throughputEstimator.update(
                                percentage: update.percentage,
                                elapsedSeconds: Date().timeIntervalSince(startDate)
                            )
                        }
                    }
                )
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
