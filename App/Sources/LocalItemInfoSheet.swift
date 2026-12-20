import AppKit
import CrateLoomCore
import SwiftUI

struct LocalItemInfoSheet: View {
    let item: LocalFileItem
    let onDismiss: () -> Void

    @State private var digests: [ChecksumDigest] = []
    @State private var isComputingChecksums = false
    @State private var checksumError: String?
    @State private var copiedAlgorithm: ChecksumAlgorithm?
    @State private var checksumTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            HStack(spacing: 12) {
                LocalSystemFileIconView(item: item, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.url.deletingLastPathComponent().path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let format = item.archiveFormat {
                    StatusPillBadge(
                        format.rawValue.uppercased(),
                        color: CrateLoomTheme.brandPrimary,
                        isMonospaced: true
                    )
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernCard(title: "Item Details", systemImage: "info.circle") {
                        VStack(alignment: .leading, spacing: 8) {
                            CardFieldRow("Kind") {
                                Text(item.kindDescription)
                                    .font(.subheadline)
                            }
                            Divider()
                            CardFieldRow("Size") {
                                if let size = item.fileSize {
                                    Text(AppFormatters.formatBytes(size))
                                        .font(.subheadline.monospacedDigit())
                                } else {
                                    Text("—")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Divider()
                            CardFieldRow("Modified") {
                                if let date = item.modifiedDate {
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.subheadline.monospacedDigit())
                                } else {
                                    Text("—")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let format = item.archiveFormat {
                                Divider()
                                CardFieldRow("Archive Mode") {
                                    StatusPillBadge(
                                        format.isEditable
                                            ? String(localized: "Editable Archive")
                                            : String(localized: "Read-Only Archive"),
                                        color: format.isEditable ? .secondary : .orange
                                    )
                                }
                            }
                        }
                    }

                    if item.isRegularFile {
                        ModernCard(title: "Checksums", systemImage: "number") {
                            VStack(alignment: .leading, spacing: 8) {
                                if digests.isEmpty {
                                    HStack(spacing: 8) {
                                        if isComputingChecksums {
                                            ProgressView()
                                                .controlSize(.small)
                                            Text("Computing Checksums…")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Button("Compute SHA-256, SHA-1 & CRC-32") {
                                                startChecksumComputation()
                                            }
                                        }
                                        Spacer()
                                    }
                                } else {
                                    ForEach(digests) { digest in
                                        HStack(spacing: 8) {
                                            Text(digest.algorithm.displayName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 56, alignment: .leading)
                                            Text(digest.value)
                                                .font(.caption.monospaced())
                                                .textSelection(.enabled)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            Button(copiedAlgorithm == digest.algorithm ? "Copied" : "Copy") {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(digest.value, forType: .string)
                                                copiedAlgorithm = digest.algorithm
                                            }
                                            .controlSize(.small)
                                        }
                                    }
                                }

                                if let checksumError {
                                    ModernAlertBanner(message: checksumError)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(minHeight: 180, maxHeight: .infinity)

            HStack {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(width: 520, height: 420)
        .background(CrateLoomTheme.canvasBackground)
        .onDisappear {
            checksumTask?.cancel()
            checksumTask = nil
        }
    }

    private func startChecksumComputation() {
        guard !isComputingChecksums else { return }
        checksumTask?.cancel()
        isComputingChecksums = true
        checksumError = nil
        let targetURL = item.url
        checksumTask = Task {
            defer {
                isComputingChecksums = false
                checksumTask = nil
            }
            do {
                let results = try await ArchiveEngine.computeChecksums(for: [targetURL], algorithm: .all)
                if let first = results.first {
                    digests = first.digests
                }
            } catch is CancellationError {
                // Dismissed
            } catch {
                checksumError = error.localizedDescription
            }
        }
    }
}
