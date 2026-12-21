import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct ConflictPromptState: Identifiable {
    let id: UUID
    let conflict: FileConflict
    let resolve: (ConflictDecision) -> Void

    init(id: UUID = UUID(), conflict: FileConflict, resolve: @escaping (ConflictDecision) -> Void) {
        self.id = id
        self.conflict = conflict
        self.resolve = resolve
    }
}

struct ConflictResolutionSheet: View {
    let state: ConflictPromptState
    @State private var applyToAll = false

    private var conflict: FileConflict { state.conflict }

    private var existingIsNewer: Bool {
        guard let existing = conflict.existingModifiedDate,
              let incoming = conflict.incomingModifiedDate
        else {
            return false
        }
        return existing > incoming
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            ModernWindowHeader(
                icon: "exclamationmark.triangle.fill",
                iconTint: .orange,
                title: String(localized: "Name Conflict"),
                subtitle: String(localized: "\"\(conflict.name)\" already exists at the destination.")
            )

            ModernCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(conflict.destinationPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)

                    Divider()

                    HStack(spacing: 12) {
                        comparisonColumn(
                            title: String(localized: "Existing"),
                            size: conflict.existingSize,
                            modifiedDate: conflict.existingModifiedDate,
                            isNewer: existingIsNewer
                        )
                        comparisonColumn(
                            title: String(localized: "Incoming"),
                            size: conflict.incomingSize,
                            modifiedDate: conflict.incomingModifiedDate,
                            isNewer: conflict.isIncomingNewer
                        )
                    }
                }
            }

            Toggle("Apply to all remaining conflicts", isOn: $applyToAll)

            HStack(spacing: 8) {
                Button("Skip") {
                    state.resolve(ConflictDecision(action: .skip, applyToAll: applyToAll))
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Keep Both") {
                    state.resolve(ConflictDecision(action: .keepBoth, applyToAll: applyToAll))
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())

                Button("Overwrite if Newer") {
                    state.resolve(ConflictDecision(action: .overwriteIfNewer, applyToAll: applyToAll))
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())

                Button("Replace", role: .destructive) {
                    state.resolve(ConflictDecision(action: .replace, applyToAll: applyToAll))
                }
                .buttonStyle(CapsuleDestructiveButtonStyle())
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(width: 520)
        .background(CrateLoomTheme.canvasBackground)
        .interactiveDismissDisabled(true)
    }

    private func comparisonColumn(
        title: String,
        size: UInt64?,
        modifiedDate: Date?,
        isNewer: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if isNewer {
                    Text("Newer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.green.opacity(0.14), in: Capsule())
                }
            }

            HStack {
                Text("Size")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formattedSize(size))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
            }

            HStack {
                Text("Modified")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formattedDate(modifiedDate))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func formattedSize(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    private func formattedDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
