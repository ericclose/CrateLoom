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
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            ModernWindowHeader(
                icon: report.allPassed ? "checkmark.shield.fill" : "exclamationmark.triangle.fill",
                iconTint: report.allPassed ? .green : .red,
                title: report.allPassed
                    ? String(localized: "Archive Integrity Test Passed")
                    : String(localized: "Archive Integrity Test Failed"),
                subtitle: report.results.count == 1
                    ? report.results[0].archiveURL.lastPathComponent
                    : String(localized: "\(report.results.count) Archives tested")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.results) { item in
                        ModernCard {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Image(systemName: item.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(item.passed ? .green : .red)
                                    Text(item.archiveURL.lastPathComponent)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    if item.passed {
                                        StatusPillBadge(
                                            item.verifiedEntryCount == 1
                                                ? String(localized: "1 Entry verified")
                                                : String(localized: "\(item.verifiedEntryCount) Entries verified"),
                                            color: .green
                                        )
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
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 1)
            }
            .frame(minHeight: 130, maxHeight: .infinity)

            HStack {
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(minWidth: 480, idealWidth: 540, maxWidth: .infinity, minHeight: 280, idealHeight: 360, maxHeight: .infinity)
        .background(CrateLoomTheme.canvasBackground)
    }
}

/// Presents Archive Integrity Test progress in the unified borderless translucent Progress HUD,
/// transitioning cleanly to a titled report sheet when results are ready or an error occurs.
@MainActor
final class IntegrityTestWindowController {
    static let shared = IntegrityTestWindowController()

    private let host = StandaloneUtilityWindowHost()

    var window: NSWindow? { host.window }

    func present(archiveURLs: [URL]) {
        let supportedArchives = StandaloneUtilityWindowHost.uniqueSupportedArchives(from: archiveURLs)
        guard let firstArchive = supportedArchives.first else {
            AppIdleQuitCoordinator.shared.evaluate()
            return
        }

        let reportTitle = supportedArchives.count == 1
            ? String(localized: "Test Archive — \(firstArchive.lastPathComponent)")
            : String(localized: "Test \(supportedArchives.count) Archives")

        host.presentHUD {
            StandaloneIntegrityTestHUDView(
                archiveURLs: supportedArchives,
                onClose: { [weak self] in
                    self?.close()
                },
                onReport: { [weak self] report in
                    self?.presentReport(title: reportTitle, report: report)
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
                }
            )
        }
    }

    private func presentReport(title: String, report: IntegrityTestReport) {
        host.present(
            title: title,
            contentSize: NSSize(width: 540, height: 360),
            minSize: NSSize(width: 480, height: 280)
        ) {
            IntegrityTestReportSheet(report: report) { [weak self] in
                self?.close()
            }
        }
    }

    private func presentError(subtitle: String?, message: String) {
        host.present(
            title: String(localized: "Archive Integrity Test Failed"),
            contentSize: NSSize(width: 460, height: 210),
            resizable: false
        ) {
            UtilityOperationErrorView(
                title: String(localized: "Archive Integrity Test Failed"),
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

private struct StandaloneIntegrityTestHUDView: View {
    let archiveURLs: [URL]
    let onClose: () -> Void
    let onReport: (IntegrityTestReport) -> Void
    let onError: (String?, String) -> Void

    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var progressToken = UUID()
    @State private var currentArchiveName: String?
    @State private var passwordCoordinator = BatchPasswordPromptCoordinator()
    @State private var pauseController = OperationPauseController()
    @State private var isPaused = false

    private var hudTitle: String {
        if archiveURLs.count == 1 {
            return String(localized: "Testing Integrity")
        }
        return String(localized: "Testing \(archiveURLs.count) Archives")
    }

    private var hudSubtitle: String {
        if let currentEntry = progress.currentEntry, !currentEntry.isEmpty {
            return currentEntry
        }
        return currentArchiveName ?? (archiveURLs.first?.lastPathComponent ?? "")
    }

    var body: some View {
        ProgressHUDView(
            icon: "checkmark.shield.fill",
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
                await runIntegrityTests()
            }
        }
        .onDisappear {
            pauseController.resumeAllForCancellation()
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
                onReport(IntegrityTestReport(results: results))
            }
        } catch is CancellationError {
            // Closed by user
        } catch {
            onError(currentArchiveName ?? archiveURLs.first?.lastPathComponent, error.localizedDescription)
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
            pauseController.resetElapsedClock(at: startDate)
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
                                elapsedSeconds: pauseController.activeElapsedSeconds(since: startDate)
                            )
                        }
                    }
                )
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
