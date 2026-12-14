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

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: iconName)
                    .font(.title2)
                    .foregroundStyle(item.isArchive ? Color.accentColor : Color.secondary)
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
                Spacer()
            }

            Form {
                Section("Item Details") {
                    LabeledContent("Kind") {
                        Text(item.kindDescription)
                    }
                    LabeledContent("Size") {
                        if let size = item.fileSize {
                            Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: size)))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Modified") {
                        if let date = item.modifiedDate {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    if let format = item.archiveFormat {
                        LabeledContent("Archive Mode") {
                            Text(format.isEditable ? "Editable Archive" : "Read-Only Archive")
                        }
                    }
                }

                if item.isRegularFile {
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
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(digest.value, forType: .string)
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
            }
            .formStyle(.grouped)

            HStack {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500, height: 380)
        .onDisappear {
            checksumTask?.cancel()
            checksumTask = nil
        }
    }

    private var iconName: String {
        if item.isDirectory { return "folder.fill" }
        if item.isArchive { return "archivebox.fill" }
        return "doc.fill"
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
