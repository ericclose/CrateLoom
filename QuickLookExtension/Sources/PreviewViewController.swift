import Cocoa
import CrateLoomCore
import Quartz
import SwiftUI

final class PreviewViewController: NSViewController, QLPreviewingController {
    private var hostingView: NSHostingView<QuickLookArchiveCardView>?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 460))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let engine = (try? ArchiveEngine.resolveSevenZipURL()).map { ArchiveEngine(sevenZipURL: $0) }
        let state = try await ArchiveQuickLookSummaryBuilder.inspect(archiveURL: url, engine: engine)

        let cardView = QuickLookArchiveCardView(state: state)
        if let existing = hostingView {
            existing.rootView = cardView
        } else {
            let hosting = NSHostingView(rootView: cardView)
            hosting.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: view.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            hostingView = hosting
        }

        switch state {
        case .loaded:
            preferredContentSize = NSSize(width: 560, height: 480)
        case .lockedHeaderEncrypted, .openInAppFallback:
            preferredContentSize = NSSize(width: 440, height: 240)
        }
    }
}

private struct QuickLookArchiveCardView: View {
    let state: ArchiveQuickLookPreviewState

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        switch state {
        case .loaded(let summary):
            loadedView(summary)
        case .lockedHeaderEncrypted(let archiveName, let format, let archiveFileSize):
            placeholderView(
                icon: "lock.shield.fill",
                iconColor: .orange,
                archiveName: archiveName,
                format: format,
                archiveFileSize: archiveFileSize,
                message: LocalizedStringKey("Encrypted Archive — Open in CrateLoom to unlock")
            )
        case .openInAppFallback(let archiveName, let format, let archiveFileSize, let reason):
            placeholderView(
                icon: "archivebox.fill",
                iconColor: .accentColor,
                archiveName: archiveName,
                format: format,
                archiveFileSize: archiveFileSize,
                message: LocalizedStringKey(reason)
            )
        }
    }

    private func placeholderView(
        icon: String,
        iconColor: Color,
        archiveName: String,
        format: ArchiveFormat,
        archiveFileSize: UInt64?,
        message: LocalizedStringKey
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(iconColor)

            VStack(spacing: 6) {
                Text(archiveName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 8) {
                    formatBadge(format.rawValue.uppercased())
                    if let archiveFileSize {
                        Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: archiveFileSize)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadedView(_ summary: ArchiveQuickLookSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: "archivebox.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)

                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.archiveName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        formatBadge(summary.format.rawValue.uppercased())
                        if !summary.isEditable {
                            statusPill("Read-Only", color: .orange)
                        }
                        if summary.hasEncryptedEntries {
                            statusPill("Encrypted", color: .blue)
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            // Summary metrics
            HStack(spacing: 16) {
                metricItem(
                    label: "Entries",
                    value: String(localized: "\(summary.totalEntryCount) (\(summary.fileCount) files, \(summary.folderCount) folders)")
                )
                Divider().frame(height: 24)
                metricItem(
                    label: "Uncompressed",
                    value: Self.byteFormatter.string(fromByteCount: Int64(clamping: summary.uncompressedSize))
                )
                Divider().frame(height: 24)
                metricItem(
                    label: "Compressed",
                    value: compressedSummary(for: summary)
                )
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.quaternary.opacity(0.35))

            Divider()

            // Entries list
            if summary.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "archivebox")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("This Archive contains no Entries.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(summary.entries) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                            .font(.caption)
                            .foregroundStyle(entry.isDirectory ? .blue : .secondary)
                            .frame(width: 14)

                        Text(entry.path)
                            .font(.callout)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if entry.isEncrypted {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text(entry.isDirectory ? "—" : Self.byteFormatter.string(fromByteCount: Int64(clamping: entry.uncompressedSize)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            }

            if summary.isPartialPreview || summary.truncatedCount > 0 {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if summary.isPartialPreview {
                        Text("Partial preview — Open in CrateLoom to browse all Entries.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("and \(summary.truncatedCount) more Entries. Open in CrateLoom to browse all.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metricItem(label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.medium).monospacedDigit())
                .lineLimit(1)
        }
    }

    private func formatBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospaced().weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }

    private func statusPill(_ text: LocalizedStringKey, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func compressedSummary(for summary: ArchiveQuickLookSummary) -> String {
        guard let compressed = summary.compressedSize else { return "—" }
        let formatted = Self.byteFormatter.string(fromByteCount: Int64(clamping: compressed))
        if let ratio = summary.compressionRatioPercentage {
            return "\(formatted) (\(ratio)%)"
        }
        return formatted
    }
}
