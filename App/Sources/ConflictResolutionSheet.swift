import CrateLoomCore
import SwiftUI

struct ConflictPromptState: Identifiable {
    let id = UUID()
    let conflict: FileConflict
    let resolve: (ConflictDecision) -> Void
}

struct ConflictResolutionSheet: View {
    let state: ConflictPromptState
    @State private var applyToAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Name Conflict")
                        .font(.headline)
                    Text("\"\(state.conflict.name)\" already exists at the destination.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Text(state.conflict.destinationPath)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

            Toggle("Apply to all remaining conflicts", isOn: $applyToAll)

            HStack {
                Button("Skip") {
                    state.resolve(ConflictDecision(action: .skip, applyToAll: applyToAll))
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Keep Both") {
                    state.resolve(ConflictDecision(action: .keepBoth, applyToAll: applyToAll))
                }

                Button("Replace", role: .destructive) {
                    state.resolve(ConflictDecision(action: .replace, applyToAll: applyToAll))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(true)
    }
}
