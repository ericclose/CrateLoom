import AppKit
import CrateLoomCore
import SwiftUI

enum ElapsedTimeFormatter {
    static func format(from start: Date, to now: Date) -> String {
        let totalSeconds = max(0, Int(now.timeIntervalSince(start)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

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

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private var encryptionSummary: String {
        if !contents.hasEncryptedEntries {
            return "None"
        }
        return isSessionUnlocked ? "Encrypted (Unlocked)" : "Encrypted (Locked)"
    }

    private var entryCountSummary: String {
        let fileLabel = overallStatistics.fileCount == 1 ? "file" : "files"
        let folderLabel = overallStatistics.folderCount == 1 ? "folder" : "folders"
        return "\(overallStatistics.totalEntryCount) (\(overallStatistics.fileCount) \(fileLabel), \(overallStatistics.folderCount) \(folderLabel))"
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
                        Text(entryCountSummary)
                            .monospacedDigit()
                    }
                    LabeledContent("Uncompressed Size") {
                        Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: overallStatistics.uncompressedSize)))
                            .monospacedDigit()
                    }
                    LabeledContent("Compressed Size") {
                        if let compressed = overallStatistics.compressedSize {
                            let sizeText = Self.byteFormatter.string(fromByteCount: Int64(clamping: compressed))
                            if let ratio = overallStatistics.compressionRatioPercentage {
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
        .frame(width: 520, height: 420)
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
