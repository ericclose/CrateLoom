import CrateLoomCore
import SwiftUI

enum ArchiveNavigationBehavior {
    case push(directoryPath: String = "")
    case history(isBack: Bool, directoryPath: String)
    case replace(directoryPath: String = "")
}

enum PasswordPromptMode {
    case openArchive(
        session: ArchiveSession,
        encoding: FilenameEncoding,
        navigation: ArchiveNavigationBehavior = .push(),
        generation: UInt64 = 0
    )
    case openNestedArchive(
        session: ArchiveSession,
        displayName: String,
        parentDirectoryPath: String,
        ephemeralCache: PreviewCache,
        generation: UInt64
    )
    case unlockCurrent
    case unlockAndPreview(entry: ArchiveEntry)
    case unlockAndOpenNestedArchive(entry: ArchiveEntry)
    case unlockAndExtractAll(destination: URL, strategy: ExtractionStrategy)
    case unlockAndExtractEntries(entries: [ArchiveEntry], destination: URL)
    case unlockAndAddSources(sources: [URL], targetDirectory: String)
    case unlockAndDeleteEntries(paths: [String])
    case unlockAndRenameEntry(oldPath: String, newName: String)
    case unlockAndCreateFolder(name: String, targetDirectory: String)
    case unlockAndEditEntry(entry: ArchiveEntry)
    case unlockAndTestIntegrity
    case batchPassword(onResult: (String?) -> Void)
}

struct PasswordPromptState: Identifiable {
    let id = UUID()
    let archiveURL: URL
    let mode: PasswordPromptMode
    var errorMessage: String?
}

struct PasswordPromptSheet: View {
    let state: PasswordPromptState
    let isSubmitting: Bool
    let onCancel: () -> Void
    let onSubmit: (String) -> Void

    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Password Required")
                        .font(.headline)
                    Text(state.archiveURL.lastPathComponent)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            SecureField("Enter archive password", text: $password)
                .textFieldStyle(.roundedBorder)
                .disabled(isSubmitting)
                .onSubmit {
                    submitIfReady()
                }

            if let errorMessage = state.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("Password is kept only in memory for this Archive Session and cleared when closed.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button("Unlock") {
                    submitIfReady()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isSubmitting || password.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .interactiveDismissDisabled(isSubmitting)
    }

    private func submitIfReady() {
        guard !isSubmitting, !password.isEmpty else { return }
        onSubmit(password)
    }
}
