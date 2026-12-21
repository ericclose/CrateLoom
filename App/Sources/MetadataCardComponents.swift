import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

/// Shared metadata formatting and pasteboard helpers for Inspector Pane and Info sheets.
@MainActor
enum MetadataFormatters {
    static func ratioPercentage(compressed: UInt64?, uncompressed: UInt64) -> Int? {
        BrowserInspectorModel.ratioPercentage(compressed: compressed, uncompressed: uncompressed)
    }

    static func formatSubtitle(for format: ArchiveFormat) -> String {
        switch format {
        case .zip: return String(localized: "ZIP Archive")
        case .sevenZip: return String(localized: "7-Zip Archive")
        case .tar: return String(localized: "TAR Archive")
        case .tarGz: return String(localized: "TAR.GZ Archive")
        case .tarBz2: return String(localized: "TAR.BZ2 Archive")
        case .tarXz: return String(localized: "TAR.XZ Archive")
        case .tarZst: return String(localized: "TAR.ZST Archive")
        case .rar: return String(localized: "RAR Archive")
        case .dmg: return String(localized: "Disk Image (DMG)")
        case .iso: return String(localized: "ISO Disc Image")
        case .splitVolume: return String(localized: "Split Archive")
        default: return String(localized: "\(format.rawValue.uppercased()) Archive")
        }
    }

    static func compressedSizeText(compressed: UInt64?, ratioPercentage: Int?) -> String {
        guard let compressed else { return "—" }
        let sizeText = AppFormatters.formatBytes(compressed)
        if let ratioPercentage {
            return "\(sizeText) (\(ratioPercentage)%)"
        }
        return sizeText
    }

    static func modifiedDateText(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? "—"
    }

    static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// Renders an `InspectorCapabilityPill` from `BrowserInspectorModel` using CrateLoom's Indigo palette.
struct InspectorCapabilityPillBadge: View {
    let pill: InspectorCapabilityPill

    var body: some View {
        switch pill {
        case .editable:
            StatusPillBadge(String(localized: "Editable"), color: CrateLoomTheme.brandPrimary)
        case .readOnly:
            StatusPillBadge(String(localized: "Read-Only"), systemImage: "lock.fill", color: .orange)
        case .encrypted:
            StatusPillBadge(String(localized: "Encrypted"), systemImage: "lock.fill", color: .orange)
        case .unlocked:
            StatusPillBadge(String(localized: "Unlocked"), systemImage: "lock.open.fill", color: .green)
        }
    }
}

/// Shared semantic badge for Editable vs. Read-Only Archive mode.
struct ArchiveModeBadge: View {
    let isEditable: Bool
    var compact: Bool = false

    var body: some View {
        StatusPillBadge(
            compact
                ? (isEditable ? String(localized: "Editable") : String(localized: "Read-Only"))
                : (isEditable ? String(localized: "Editable Archive") : String(localized: "Read-Only Archive")),
            color: isEditable ? .secondary : .orange
        )
    }
}

/// Shared semantic badge for Archive and Entry encryption state.
struct EncryptionStatusBadge: View {
    let isEncrypted: Bool
    var isUnlocked: Bool? = nil

    private var label: String {
        guard isEncrypted else { return String(localized: "None") }
        if let isUnlocked {
            return isUnlocked ? String(localized: "Encrypted (Unlocked)") : String(localized: "Encrypted (Locked)")
        }
        return String(localized: "Encrypted")
    }

    private var iconName: String? {
        guard isEncrypted else { return nil }
        return isUnlocked == true ? "lock.open.fill" : "lock.fill"
    }

    private var tint: Color {
        guard isEncrypted else { return .secondary }
        return isUnlocked == true ? .green : .orange
    }

    var body: some View {
        StatusPillBadge(label, systemImage: iconName, color: tint)
    }
}

/// Single digest display row with one-click Copy feedback, reused by ChecksumResultsSheet and InlineChecksumCard.
struct ChecksumDigestRow: View {
    let digest: ChecksumDigest
    let isCopied: Bool
    let onCopy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(digest.algorithm == .all ? String(localized: "All") : digest.algorithm.displayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            Text(digest.value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(isCopied ? "Copied" : "Copy", action: onCopy)
                .buttonStyle(CapsuleSecondaryButtonStyle())
                .controlSize(.small)
        }
    }
}

/// Self-contained inline Checksums card reused by ArchiveInfoSheet and LocalItemInfoSheet.
struct InlineChecksumCard: View {
    let fileURL: URL

    @State private var digests: [ChecksumDigest] = []
    @State private var isComputingChecksums = false
    @State private var checksumError: String?
    @State private var copiedAlgorithm: ChecksumAlgorithm?
    @State private var checksumTask: Task<Void, Never>?

    var body: some View {
        ModernCard(title: "Checksums", systemImage: "number.circle") {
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
                            Button {
                                startChecksumComputation()
                            } label: {
                                Label("Compute SHA-256, SHA-1 & CRC-32", systemImage: "checkmark.shield")
                            }
                            .buttonStyle(CapsuleSecondaryButtonStyle())
                        }
                        Spacer()
                    }
                } else {
                    ForEach(digests) { digest in
                        ChecksumDigestRow(
                            digest: digest,
                            isCopied: copiedAlgorithm == digest.algorithm
                        ) {
                            MetadataFormatters.copyToPasteboard(digest.value)
                            copiedAlgorithm = digest.algorithm
                        }
                    }
                }

                if let checksumError {
                    ModernAlertBanner(message: checksumError)
                }
            }
        }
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
        let targetURL = fileURL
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

/// Compact key-value metadata row for the Inspector Pane.
struct InspectorMetadataRow: View {
    let label: LocalizedStringKey
    let value: String
    var monospaced: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(value)
                .font(monospaced ? .caption.monospacedDigit().weight(.medium) : .caption.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }
}
