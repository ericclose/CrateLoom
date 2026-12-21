import AppKit
import CrateLoomCore
import CrateLoomUI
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

/// Presents Archive Integrity Test progress in the borderless translucent Progress HUD.
/// Switches to a titled report sheet when results are ready or when an error occurs.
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

        let archiveCount = supportedArchives.count
        let reportTitle = archiveCount == 1
            ? String(localized: "Test Archive — \(firstArchive.lastPathComponent)")
            : String(localized: "Test \(archiveCount) Archives")

        host.presentHUD {
            StandaloneBatchProgressHUDView<URL, ArchiveIntegrityTestResult>(
                icon: "checkmark.shield.fill",
                items: supportedArchives,
                itemLabel: { $0.lastPathComponent },
                title: { _ in
                    if archiveCount == 1 {
                        return String(localized: "Testing Integrity")
                    }
                    return String(localized: "Testing \(archiveCount) Archives")
                },
                onCancel: { [weak self] in
                    self?.close()
                },
                onError: { [weak self] subtitle, message in
                    self?.presentError(subtitle: subtitle, message: message)
                },
                onComplete: { [weak self] results in
                    if results.isEmpty {
                        self?.close()
                    } else {
                        self?.presentReport(title: reportTitle, report: IntegrityTestReport(results: results))
                    }
                },
                executeItem: { archiveURL, context, passwordCoordinator, _ in
                    let engine = try StandaloneUtilityWindowHost.makeEngine()
                    let archiveBytes = await ThroughputEstimator.computeTotalByteSize(of: [archiveURL])
                    try Task.checkCancellation()
                    return try await context.withPasswordRetry(
                        archiveURL: archiveURL,
                        prompter: passwordCoordinator,
                        wrongPasswordMessage: String(localized: "Incorrect password. Please try again.")
                    ) { enteredPassword in
                        let onProgress = context.beginAttempt(expectedBytes: archiveBytes)
                        return try await engine.testArchive(
                            at: archiveURL,
                            password: enteredPassword,
                            onProgress: onProgress
                        )
                    }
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
        host.presentError(
            title: String(localized: "Archive Integrity Test Failed"),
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
