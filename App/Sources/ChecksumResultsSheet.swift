import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct ChecksumReport: Identifiable {
    let id = UUID()
    let algorithm: ChecksumAlgorithm
    let results: [FileChecksumResult]

    var formattedPlainText: String {
        results.map { result in
            let header = result.fileURL.lastPathComponent
            let lines = result.digests.map { "\($0.algorithm.displayName): \($0.value)" }
            return ([header] + lines).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

struct ChecksumResultsSheet: View {
    let report: ChecksumReport
    let onDismiss: () -> Void
    @State private var copiedKey: String?

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            ModernWindowHeader(
                icon: "number.square.fill",
                title: String(localized: "Checksums (\(report.algorithm == .all ? String(localized: "All") : report.algorithm.displayName))"),
                subtitle: report.results.count == 1
                    ? report.results[0].fileURL.lastPathComponent
                    : String(localized: "\(report.results.count) files")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.results) { item in
                        ModernCard {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    SystemFileIconView(
                                        image: SystemFileIconCache.shared.icon(forFileURL: item.fileURL),
                                        size: 16
                                    )
                                    Text(item.fileURL.lastPathComponent)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    StatusPillBadge(
                                        AppFormatters.formatBytes(item.fileSize),
                                        color: .secondary,
                                        isMonospaced: true
                                    )
                                }

                                Divider()

                                ForEach(item.digests) { digest in
                                    let key = "\(item.id)-\(digest.id)"
                                    ChecksumDigestRow(digest: digest, isCopied: copiedKey == key) {
                                        copyToPasteboard(digest.value, key: key)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 1)
            }
            .frame(minHeight: 150, maxHeight: .infinity)

            HStack {
                Button(copiedKey == "__all__" ? "Copied All" : "Copy All") {
                    copyToPasteboard(report.formattedPlainText, key: "__all__")
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(minWidth: 480, idealWidth: 560, maxWidth: .infinity, minHeight: 300, idealHeight: 380, maxHeight: .infinity)
        .background(CrateLoomTheme.canvasBackground)
    }

    private func copyToPasteboard(_ text: String, key: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedKey = key
    }
}

@MainActor
final class ChecksumWindowController {
    static let shared = ChecksumWindowController()

    private let host = StandaloneUtilityWindowHost()

    var window: NSWindow? { host.window }
    var isVisible: Bool { host.isVisible }

    func present(urls: [URL], algorithm: ChecksumAlgorithm) {
        let algLabel = algorithm == .all ? String(localized: "All") : algorithm.displayName
        host.present(
            title: String(localized: "Checksums (\(algLabel))"),
            contentSize: NSSize(width: 560, height: 380),
            minSize: NSSize(width: 480, height: 300)
        ) {
            StandaloneChecksumView(
                urls: urls,
                algorithm: algorithm,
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

private struct StandaloneChecksumView: View {
    let urls: [URL]
    let algorithm: ChecksumAlgorithm
    let onClose: () -> Void

    @State private var report: ChecksumReport?
    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let report {
                ChecksumResultsSheet(report: report, onDismiss: onClose)
            } else if let errorMessage {
                UtilityOperationErrorView(
                    title: String(localized: "Checksum Failed"),
                    subtitle: urls.first?.lastPathComponent,
                    errorMessage: errorMessage,
                    onClose: onClose
                )
            } else {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernWindowHeader(
                        icon: "number.square.fill",
                        title: algorithm == .all
                            ? String(localized: "Computing Checksums…")
                            : String(localized: "Computing \(algorithm.displayName) Checksum…"),
                        subtitle: urls.count == 1
                            ? urls[0].lastPathComponent
                            : String(localized: "\(urls.count) files")
                    )

                    ModernProgressCard(
                        statusText: progress.currentEntry ?? (urls.first?.lastPathComponent ?? ""),
                        percentage: progress.percentage,
                        startDate: startDate,
                        estimator: throughputEstimator
                    )

                    Spacer(minLength: 0)

                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel, action: onClose)
                            .buttonStyle(CapsuleSecondaryButtonStyle())
                    }
                }
                .padding(CrateLoomTheme.windowPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CrateLoomTheme.canvasBackground)
            }
        }
        .task {
            let totalBytes = await ThroughputEstimator.computeTotalByteSize(of: urls)
            startDate = Date()
            throughputEstimator = ThroughputEstimator(totalBytes: totalBytes)
            do {
                let results = try await ArchiveEngine.computeChecksums(
                    for: urls,
                    algorithm: algorithm,
                    onProgress: { update in
                        Task { @MainActor in
                            progress = update
                            throughputEstimator.update(
                                percentage: update.percentage,
                                elapsedSeconds: Date().timeIntervalSince(startDate)
                            )
                        }
                    }
                )
                report = ChecksumReport(algorithm: algorithm, results: results)
            } catch is CancellationError {
                // Closed by user
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
