import AppKit
import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct LocalItemInfoSheet: View {
    let item: LocalFileItem
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            HStack(spacing: 12) {
                LocalSystemFileIconView(item: item, size: 38)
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
                Spacer(minLength: 8)
                if let format = item.archiveFormat {
                    StatusPillBadge(
                        format.rawValue.uppercased(),
                        color: CrateLoomTheme.brandPrimary,
                        isMonospaced: true
                    )
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
                    ModernCard(title: "Item Details", systemImage: "info.circle") {
                        VStack(alignment: .leading, spacing: 8) {
                            CardFieldRow("Kind") {
                                Text(item.kindDescription)
                                    .font(.subheadline)
                            }
                            Divider()
                            CardFieldRow("Size") {
                                Text(item.fileSize.map { AppFormatters.formatBytes($0) } ?? "—")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(item.fileSize == nil ? .secondary : .primary)
                            }
                            Divider()
                            CardFieldRow("Modified") {
                                Text(MetadataFormatters.modifiedDateText(item.modifiedDate))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(item.modifiedDate == nil ? .secondary : .primary)
                            }
                            if let format = item.archiveFormat,
                               let modePill = BrowserInspectorModel.capabilityPills(for: format).first {
                                Divider()
                                CardFieldRow("Archive Mode") {
                                    InspectorCapabilityPillBadge(pill: modePill)
                                }
                            }
                        }
                    }

                    if item.isRegularFile {
                        InlineChecksumCard(fileURL: item.url)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(minHeight: 180, maxHeight: .infinity)

            HStack {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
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
        .frame(width: 520, height: 420)
        .background(CrateLoomTheme.canvasBackground)
    }
}
