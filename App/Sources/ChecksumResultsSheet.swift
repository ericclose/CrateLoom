import AppKit
import CrateLoomCore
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "number.square.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checksums (\(report.algorithm == .all ? String(localized: "All") : report.algorithm.displayName))")
                        .font(.headline)
                    Text(report.results.count == 1
                         ? report.results[0].fileURL.lastPathComponent
                         : "\(report.results.count) files")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(report.results) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(item.fileURL.lastPathComponent)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(AppFormatters.formatBytes(item.fileSize))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            ForEach(item.digests) { digest in
                                let key = "\(item.id)-\(digest.id)"
                                HStack(spacing: 8) {
                                    Text(digest.algorithm == .all ? String(localized: "All") : digest.algorithm.displayName)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 56, alignment: .leading)
                                    Text(digest.value)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button(copiedKey == key ? "Copied" : "Copy") {
                                        copyToPasteboard(digest.value, key: key)
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(12)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 160, maxHeight: .infinity)

            HStack {
                Button(copiedKey == "__all__" ? "Copied All" : "Copy All") {
                    copyToPasteboard(report.formattedPlainText, key: "__all__")
                }
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 560, maxWidth: .infinity, minHeight: 260, idealHeight: 360, maxHeight: .infinity)
    }

    private func copyToPasteboard(_ text: String, key: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedKey = key
    }
}

@MainActor
final class ChecksumWindowController: NSObject, NSWindowDelegate {
    static let shared = ChecksumWindowController()

    private(set) var window: NSWindow?
    private var activeRunID = UUID()

    var isVisible: Bool {
        window?.isVisible == true
    }

    func present(urls: [URL], algorithm: ChecksumAlgorithm) {
        let runID = UUID()
        activeRunID = runID

        let rootView = StandaloneChecksumView(
            urls: urls,
            algorithm: algorithm,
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
            newWindow.title = "Checksums"
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            newWindow.center()
            window = newWindow
            targetWindow = newWindow
        }

        let algLabel = algorithm == .all ? String(localized: "All") : algorithm.displayName
        targetWindow.title = String(localized: "Checksums (\(algLabel))")
        targetWindow.minSize = NSSize(width: 480, height: 280)
        targetWindow.setContentSize(NSSize(width: 560, height: 380))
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

private struct StandaloneChecksumView: View {
    let urls: [URL]
    let algorithm: ChecksumAlgorithm
    let onClose: () -> Void

    @State private var report: ChecksumReport?
    @State private var progress = OperationProgress(percentage: 0)
    @State private var startDate = Date()
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let report {
                ChecksumResultsSheet(report: report, onDismiss: onClose)
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                        Text("Checksum Failed")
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
                        Image(systemName: "number.square.fill")
                            .font(.title2)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(algorithm == .all
                                 ? String(localized: "Computing Checksums…")
                                 : String(localized: "Computing \(algorithm.displayName) Checksum…"))
                                .font(.headline)
                            Text(progress.currentEntry ?? (urls.first?.lastPathComponent ?? ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                    }

                    ProgressView(value: Double(progress.percentage), total: 100)

                    HStack {
                        TimelineView(.periodic(from: startDate, by: 1)) { context in
                            Text(ElapsedTimeFormatter.format(from: startDate, to: context.date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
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
        .task {
            startDate = Date()
            do {
                let results = try await ArchiveEngine.computeChecksums(
                    for: urls,
                    algorithm: algorithm,
                    onProgress: { update in
                        Task { @MainActor in
                            progress = update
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
