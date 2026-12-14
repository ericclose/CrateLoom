import AppKit
import CrateLoomCore
import SwiftUI

struct ArchiveInfoSheet: View {
    let contents: ArchiveContents
    let archiveFileSize: UInt64?
    let isSessionUnlocked: Bool
    let onDismiss: () -> Void

    @State private var digests: [ChecksumDigest] = []
    @State private var isComputingChecksums = false
    @State private var checksumError: String?
    @State private var copiedAlgorithm: ChecksumAlgorithm?
    @State private var checksumTask: Task<Void, Never>?

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private var stats: ArchiveStatistics {
        contents.overallStatistics(archiveFileSize: archiveFileSize)
    }

    private var encryptionSummary: String {
        if !contents.hasEncryptedEntries {
            return "None"
        }
        let state = isSessionUnlocked ? "Unlocked" : "Locked"
        if contents.format == .sevenZip {
            return "AES-256 / Header Encryption (\(state))"
        }
        return "AES-256 (\(state))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "info.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(contents.url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(contents.url.deletingLastPathComponent().path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }

            Form {
                Section("Archive Details") {
                    LabeledContent("Format") {
                        Text("\(contents.format.rawValue.uppercased()) · \(contents.isEditable ? "Editable Archive" : "Read-Only Archive")")
                    }
                    LabeledContent("Entries") {
                        Text("\(stats.totalEntryCount) (\(stats.fileCount) files, \(stats.folderCount) folders)")
                            .monospacedDigit()
                    }
                    LabeledContent("Uncompressed Size") {
                        Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: stats.uncompressedSize)))
                            .monospacedDigit()
                    }
                    LabeledContent("Compressed Size") {
                        if let compressed = stats.compressedSize {
                            let sizeText = Self.byteFormatter.string(fromByteCount: Int64(clamping: compressed))
                            if let ratio = stats.compressionRatioPercentage {
                                Text("\(sizeText) (\(ratio)%)")
                                    .monospacedDigit()
                            } else {
                                Text(sizeText).monospacedDigit()
                            }
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Encryption") {
                        Text(encryptionSummary)
                    }
                }

                Section("Checksums") {
                    if digests.isEmpty {
                        HStack {
                            if isComputingChecksums {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Computing SHA-256 & CRC-32…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Button("Compute SHA-256 & CRC-32") {
                                    startChecksumComputation()
                                }
                            }
                            Spacer()
                        }
                    } else {
                        ForEach(digests) { digest in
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
                        Text(checksumError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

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
        .frame(width: 520)
        .onDisappear {
            checksumTask?.cancel()
        }
    }

    private func startChecksumComputation() {
        isComputingChecksums = true
        checksumError = nil
        let targetURL = contents.url
        checksumTask = Task {
            defer { isComputingChecksums = false }
            do {
                let results = try await ArchiveEngine.computeChecksums(for: [targetURL], algorithm: .all)
                if let first = results.first {
                    digests = first.digests.filter { $0.algorithm == .sha256 || $0.algorithm == .crc32 }
                }
            } catch is CancellationError {
                // Dismissed
            } catch {
                checksumError = error.localizedDescription
            }
        }
    }
}
