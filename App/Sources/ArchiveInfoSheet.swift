import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct ArchiveInfoSheet: View {
    let contents: ArchiveContents
    let overallStatistics: ArchiveStatistics
    let isSessionUnlocked: Bool
    let onDismiss: () -> Void

    private var entryCountSummary: String {
        String(localized: "\(overallStatistics.totalEntryCount) (\(overallStatistics.fileCount) files, \(overallStatistics.folderCount) folders)")
    }

    private var capabilityPills: [InspectorCapabilityPill] {
        BrowserInspectorModel.capabilityPills(
            for: contents.format,
            isEncrypted: contents.hasEncryptedEntries,
            isUnlocked: isSessionUnlocked
        )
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
                                    Text(MetadataFormatters.formatSubtitle(for: contents.format))
                                        .font(.subheadline.weight(.medium))
                                    if let modePill = capabilityPills.first {
                                        InspectorCapabilityPillBadge(pill: modePill)
                                    }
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
                                Text(MetadataFormatters.compressedSizeText(
                                    compressed: overallStatistics.compressedSize,
                                    ratioPercentage: overallStatistics.compressionRatioPercentage
                                ))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(overallStatistics.compressedSize == nil ? .secondary : .primary)
                            }
                            Divider()
                            CardFieldRow("Encryption") {
                                EncryptionStatusBadge(
                                    isEncrypted: contents.hasEncryptedEntries,
                                    isUnlocked: isSessionUnlocked
                                )
                            }
                        }
                    }

                    InlineChecksumCard(fileURL: contents.url)
                }
                .padding(.vertical, 1)
            }
            .frame(minHeight: 200, maxHeight: .infinity)

            HStack {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([contents.url])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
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
    }
}

/// Zero-extraction Quick Info Card displayed when pressing Space on an Archive Entry
/// whose binary/disk-image format is not supported by macOS Quick Look content preview.
struct EntryQuickInfoSheet: View {
    let entry: ArchiveEntry
    let onExtract: () -> Void
    let onDismiss: () -> Void

    private var ratioPercentage: Int? {
        guard !entry.isDirectory else { return nil }
        return MetadataFormatters.ratioPercentage(
            compressed: entry.compressedSize,
            uncompressed: entry.uncompressedSize
        )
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
                        Text(MetadataFormatters.compressedSizeText(
                            compressed: entry.compressedSize,
                            ratioPercentage: ratioPercentage
                        ))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(entry.compressedSize == nil ? .secondary : .primary)
                    }
                    Divider()
                    CardFieldRow("Modified") {
                        Text(MetadataFormatters.modifiedDateText(entry.modifiedDate))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(entry.modifiedDate == nil ? .secondary : .primary)
                    }
                    Divider()
                    CardFieldRow("Encryption") {
                        EncryptionStatusBadge(isEncrypted: entry.isEncrypted)
                    }
                }
            }

            HStack {
                Button("Extract…", action: onExtract)
                    .buttonStyle(CapsuleSecondaryButtonStyle())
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
