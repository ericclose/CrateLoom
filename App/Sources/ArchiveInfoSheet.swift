import AppKit
import CrateLoomCore
import SwiftUI

struct ArchiveInfoSheet: View {
    let contents: ArchiveContents
    let overallStatistics: ArchiveStatistics
    let isSessionUnlocked: Bool
    let onDismiss: () -> Void

    @State private var digests: [ChecksumDigest] = []
    @State private var isComputingChecksums = false
    @State private var checksumError: String?
    @State private var copiedAlgorithm: ChecksumAlgorithm?
    @State private var checksumTask: Task<Void, Never>?

    private var encryptionSummary: String {
        if !contents.hasEncryptedEntries {
            return String(localized: "None")
        }
        return isSessionUnlocked ? String(localized: "Encrypted (Unlocked)") : String(localized: "Encrypted (Locked)")
    }

    private var entryCountSummary: String {
        String(localized: "\(overallStatistics.totalEntryCount) (\(overallStatistics.fileCount) files, \(overallStatistics.folderCount) folders)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            ModernWindowHeader(
                icon: "archivebox.fill",
                title: contents.url.lastPathComponent,
                subtitle: contents.url.deletingLastPathComponent().path
            ) {
                StatusPillBadge(
                    contents.format.rawValue.uppercased(),
                    color: CrateLoomTheme.brandPrimary,
                    isMonospaced: true
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernCard(title: "Archive Details", systemImage: "info.circle") {
                        VStack(alignment: .leading, spacing: 8) {
                            CardFieldRow("Format") {
                                HStack(spacing: 6) {
                                    Text(contents.format.rawValue.uppercased())
                                        .font(.subheadline.monospaced().weight(.medium))
                                    StatusPillBadge(
                                        contents.isEditable
                                            ? String(localized: "Editable Archive")
                                            : String(localized: "Read-Only Archive"),
                                        color: contents.isEditable ? .secondary : .orange
                                    )
                                }
                            }
                            Divider()
                            CardFieldRow("Entries") {
                                Text(entryCountSummary)
                                    .font(.subheadline.monospacedDigit())
                            }
                            Divider()
                            CardFieldRow("Uncompressed Size") {
                                Text(AppFormatters.formatBytes(overallStatistics.uncompressedSize))
                                    .font(.subheadline.monospacedDigit())
                            }
                            Divider()
                            CardFieldRow("Compressed Size") {
                                if let compressed = overallStatistics.compressedSize {
                                    let sizeText = AppFormatters.formatBytes(compressed)
                                    if let ratio = overallStatistics.compressionRatioPercentage {
                                        Text("\(sizeText) (\(ratio)%)")
                                            .font(.subheadline.monospacedDigit())
                                    } else {
                                        Text(sizeText)
                                            .font(.subheadline.monospacedDigit())
                                    }
                                } else {
                                    Text("—")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Divider()
                            CardFieldRow("Encryption") {
                                StatusPillBadge(
                                    encryptionSummary,
                                    systemImage: contents.hasEncryptedEntries
                                        ? (isSessionUnlocked ? "lock.open.fill" : "lock.fill")
                                        : nil,
                                    color: contents.hasEncryptedEntries
                                        ? (isSessionUnlocked ? .green : .orange)
                                        : .secondary
                                )
                            }
                        }
                    }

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
                                            let pb = NSPasteboard.general
                                            pb.clearContents()
                                            pb.setString(digest.value, forType: .string)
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
                .padding(.vertical, 1)
            }
            .frame(minHeight: 200, maxHeight: .infinity)

            HStack {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([contents.url])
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
        .frame(width: 540, height: 460)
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
        let targetURL = contents.url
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

/// Zero-extraction Quick Info Card displayed when pressing Space on an Archive Entry
/// whose binary/disk-image format is not supported by macOS Quick Look content preview.
struct EntryQuickInfoSheet: View {
    let entry: ArchiveEntry
    let onExtract: () -> Void
    let onDismiss: () -> Void

    private var ratioText: String? {
        guard !entry.isDirectory,
              entry.uncompressedSize > 0,
              let compressed = entry.compressedSize
        else { return nil }
        let pct = Int((Double(compressed) / Double(entry.uncompressedSize) * 100.0).rounded())
        return "\(pct)%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            HStack(spacing: 12) {
                SystemFileIconView(
                    image: SystemFileIconCache.shared.icon(for: entry),
                    isArchive: entry.isNestedArchive,
                    size: 40
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(entry.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
            }

            ModernAlertBanner(
                systemImage: "eye.slash.fill",
                message: String(localized: "This file format does not support Quick Look content preview. No temporary files were extracted."),
                tint: CrateLoomTheme.brandPrimary
            )

            ModernCard(title: "Details", systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    CardFieldRow("Size") {
                        Text(AppFormatters.formatBytes(entry.uncompressedSize))
                            .font(.subheadline.monospacedDigit())
                    }
                    Divider()
                    CardFieldRow("Compressed") {
                        if let compressed = entry.compressedSize {
                            if let ratioText {
                                Text("\(AppFormatters.formatBytes(compressed)) (\(ratioText))")
                                    .font(.subheadline.monospacedDigit())
                            } else {
                                Text(AppFormatters.formatBytes(compressed))
                                    .font(.subheadline.monospacedDigit())
                            }
                        } else {
                            Text("—")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    CardFieldRow("Modified") {
                        if let date = entry.modifiedDate {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.subheadline.monospacedDigit())
                        } else {
                            Text("—")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    CardFieldRow("Encryption") {
                        StatusPillBadge(
                            entry.isEncrypted ? String(localized: "Encrypted") : String(localized: "None"),
                            systemImage: entry.isEncrypted ? "lock.fill" : nil,
                            color: entry.isEncrypted ? .orange : .secondary
                        )
                    }
                }
            }

            HStack {
                Button("Extract…", action: onExtract)
                Spacer()
                Button("Done", action: onDismiss)
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(width: 460)
        .background(CrateLoomTheme.canvasBackground)
    }
}
