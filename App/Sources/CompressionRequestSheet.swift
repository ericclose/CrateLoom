import CrateLoomCore
import SwiftUI

struct CompressionRequestSheet: View {
    @Bindable var viewModel: CompressionSheetViewModel
    let onDismiss: () -> Void
    let onCreated: (URL) -> Void

    private var sourceSummary: String {
        if viewModel.request.sources.count == 1, let first = viewModel.request.sources.first {
            return first.lastPathComponent
        }
        return "\(viewModel.request.sources.count) items selected"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "archivebox.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create Archive")
                        .font(.headline)
                    Text(sourceSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Form {
                TextField(
                    "Archive Name",
                    text: Binding(
                        get: { viewModel.request.archiveName },
                        set: { viewModel.updateArchiveName($0) }
                    )
                )
                .disabled(viewModel.isCompressing)

                Picker("Format", selection: $viewModel.request.format) {
                    ForEach(EditableArchiveFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(viewModel.isCompressing)

                Picker("Compression Level", selection: $viewModel.request.compressionLevel) {
                    ForEach(CompressionLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(viewModel.isCompressing)

                LabeledContent("Destination") {
                    HStack(spacing: 8) {
                        Text(viewModel.request.destinationDirectory.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") {
                            viewModel.chooseDestinationDirectory()
                        }
                        .disabled(viewModel.isCompressing)
                    }
                }

                Toggle("Exclude macOS metadata (.DS_Store, __MACOSX, ._*)", isOn: $viewModel.request.excludeMacOSMetadata)
                    .disabled(viewModel.isCompressing)

                Section {
                    Toggle("Encrypt with AES-256 password", isOn: $viewModel.isEncryptionEnabled)
                        .disabled(viewModel.isCompressing)

                    if viewModel.isEncryptionEnabled {
                        SecureField("Password", text: $viewModel.password)
                            .disabled(viewModel.isCompressing)
                        SecureField("Confirm Password", text: $viewModel.confirmPassword)
                            .disabled(viewModel.isCompressing)

                        if viewModel.passwordMismatch {
                            Text("Passwords do not match.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        if viewModel.request.format.supportsHeaderEncryption {
                            Toggle("Encrypt filenames (Header Encryption)", isOn: $viewModel.encryptHeaders)
                                .disabled(viewModel.isCompressing)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            if viewModel.isCompressing {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(viewModel.progress.percentage), total: 100)
                    HStack(spacing: 10) {
                        Text(viewModel.progress.currentEntry ?? "Preparing…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if let startDate = viewModel.compressionStartDate {
                            TimelineView(.periodic(from: startDate, by: 1)) { context in
                                Text(Self.formatElapsed(from: startDate, to: context.date))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text("\(viewModel.progress.percentage)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }

            HStack {
                Spacer()
                if viewModel.isCompressing {
                    Button("Cancel", role: .cancel) {
                        viewModel.cancelCompression()
                    }
                } else {
                    Button("Cancel", role: .cancel) {
                        onDismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Compress") {
                        viewModel.startCompression { createdURL in
                            onCreated(createdURL)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!viewModel.canStart)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .interactiveDismissDisabled(viewModel.isCompressing)
    }

    private static func formatElapsed(from start: Date, to now: Date) -> String {
        let totalSeconds = max(0, Int(now.timeIntervalSince(start)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
