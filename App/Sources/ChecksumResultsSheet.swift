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

struct IntegrityTestReport: Identifiable {
    let id = UUID()
    let results: [ArchiveIntegrityTestResult]

    var allPassed: Bool {
        !results.isEmpty && results.allSatisfy(\.passed)
    }
}

struct ChecksumResultsSheet: View {
    let report: ChecksumReport
    let onDismiss: () -> Void
    @State private var copiedKey: String?

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "number.square.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checksums (\(report.algorithm.displayName))")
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
                                Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: item.fileSize)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            ForEach(item.digests) { digest in
                                let key = "\(item.id)-\(digest.id)"
                                HStack(spacing: 8) {
                                    Text(digest.algorithm.displayName)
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
            }
            .frame(maxHeight: 300)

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
        .frame(width: 560)
    }

    private func copyToPasteboard(_ text: String, key: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedKey = key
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
                    Text(report.allPassed ? "Archive Integrity Test Passed" : "Archive Integrity Test Failed")
                        .font(.headline)
                    Text(report.results.count == 1
                         ? report.results[0].archiveURL.lastPathComponent
                         : "\(report.results.count) Archives tested")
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
            }
            .frame(maxHeight: 260)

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
        .frame(width: 480)
    }
}
