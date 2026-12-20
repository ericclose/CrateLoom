import Cocoa
import CrateLoomCore
import Quartz
import SwiftUI
import UniformTypeIdentifiers

final class PreviewViewController: NSViewController, QLPreviewingController {
    private var hostingView: NSHostingView<QuickLookArchiveCardView>?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 500))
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
            preferredContentSize = NSSize(width: 580, height: 500)
        case .lockedHeaderEncrypted, .openInAppFallback:
            preferredContentSize = NSSize(width: 460, height: 260)
        }
    }
}

// MARK: - Quick Look Theme & System Icon Cache

private enum QuickLookTheme {
    static let brandPrimaryNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.52, green: 0.58, blue: 1.0, alpha: 1.0)
        }
        return NSColor(srgbRed: 0.31, green: 0.35, blue: 0.90, alpha: 1.0)
    }

    static var brandPrimary: Color { Color(nsColor: brandPrimaryNSColor) }
    static let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.31, green: 0.35, blue: 0.90),
            Color(red: 0.44, green: 0.38, blue: 0.95),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static var brandTint: Color { brandPrimary.opacity(0.14) }

    static let canvasNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.095, green: 0.100, blue: 0.122, alpha: 1.0)
        }
        return NSColor(srgbRed: 0.955, green: 0.960, blue: 0.978, alpha: 1.0)
    }

    static let cardNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.138, green: 0.145, blue: 0.178, alpha: 1.0)
        }
        return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    static let cardBorderNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor.white.withAlphaComponent(0.09)
        }
        return NSColor.black.withAlphaComponent(0.075)
    }

    static var canvasBackground: Color { Color(nsColor: canvasNSColor) }
    static var cardBackground: Color { Color(nsColor: cardNSColor) }
    static var cardBorder: Color { Color(nsColor: cardBorderNSColor) }
}

@MainActor
private final class QuickLookIconCache {
    static let shared = QuickLookIconCache()

    private let extensionCache = NSCache<NSString, NSImage>()
    private let folderIcon: NSImage
    private let genericIcon: NSImage

    private init() {
        extensionCache.countLimit = 256
        let folder = NSWorkspace.shared.icon(for: .folder)
        folder.size = NSSize(width: 24, height: 24)
        self.folderIcon = folder

        let generic = NSWorkspace.shared.icon(for: .data)
        generic.size = NSSize(width: 24, height: 24)
        self.genericIcon = generic
    }

    func icon(for entry: QuickLookEntry) -> NSImage {
        if entry.isDirectory {
            return folderIcon
        }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return genericIcon }
        let key = ext as NSString
        if let cached = extensionCache.object(forKey: key) {
            return cached
        }
        let utType = UTType(filenameExtension: ext) ?? .data
        let image = NSWorkspace.shared.icon(for: utType)
        image.size = NSSize(width: 24, height: 24)
        extensionCache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Quick Look Modern Card View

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
                iconTint: .orange,
                archiveName: archiveName,
                format: format,
                archiveFileSize: archiveFileSize,
                message: LocalizedStringKey("Encrypted Archive — Open in CrateLoom to unlock")
            )
        case .openInAppFallback(let archiveName, let format, let archiveFileSize, let reason):
            placeholderView(
                icon: "archivebox.fill",
                iconTint: nil,
                archiveName: archiveName,
                format: format,
                archiveFileSize: archiveFileSize,
                message: LocalizedStringKey(reason)
            )
        }
    }

    private func placeholderView(
        icon: String,
        iconTint: Color?,
        archiveName: String,
        format: ArchiveFormat,
        archiveFileSize: UInt64?,
        message: LocalizedStringKey
    ) -> some View {
        ZStack {
            QuickLookTheme.canvasBackground.ignoresSafeArea()

            VStack(spacing: 14) {
                ZStack {
                    if let iconTint {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(iconTint.opacity(0.16))
                        Image(systemName: icon)
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(iconTint)
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(QuickLookTheme.brandGradient)
                        Image(systemName: icon)
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)

                VStack(spacing: 6) {
                    Text(archiveName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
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
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(QuickLookTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(QuickLookTheme.cardBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 5, x: 0, y: 2)
            .padding(18)
        }
    }

    private func loadedView(_ summary: ArchiveQuickLookSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header card
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(QuickLookTheme.brandGradient)
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.archiveName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        formatBadge(summary.format.rawValue.uppercased())
                        if !summary.isEditable {
                            statusPill("Read-Only", systemImage: "lock.fill", color: .orange)
                        }
                        if summary.hasEncryptedEntries {
                            statusPill("Encrypted", systemImage: "key.fill", color: QuickLookTheme.brandPrimary)
                        }
                        if summary.isPartialPreview {
                            statusPill("Partial Preview", systemImage: "bolt.horizontal.fill", color: QuickLookTheme.brandPrimary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .cardChrome()

            // Metric summary cards
            HStack(spacing: 10) {
                metricCard(
                    label: "Entries",
                    value: String(localized: "\(summary.totalEntryCount) (\(summary.fileCount) files, \(summary.folderCount) folders)")
                )
                metricCard(
                    label: "Uncompressed",
                    value: Self.byteFormatter.string(fromByteCount: Int64(clamping: summary.uncompressedSize))
                )
                metricCard(
                    label: "Compressed",
                    value: compressedSummary(for: summary)
                )
            }

            // Entries list card
            VStack(spacing: 0) {
                if summary.entries.isEmpty {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(QuickLookTheme.brandTint)
                                .frame(width: 44, height: 44)
                            Image(systemName: "archivebox")
                                .font(.title3)
                                .foregroundStyle(QuickLookTheme.brandPrimary)
                        }
                        .accessibilityHidden(true)
                        Text("This Archive contains no Entries.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(20)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(summary.entries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 {
                                    Divider()
                                        .padding(.leading, 38)
                                }
                                HStack(spacing: 8) {
                                    Image(nsImage: QuickLookIconCache.shared.icon(for: entry))
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 16, height: 16)
                                        .accessibilityHidden(true)

                                    Text(entry.path)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    if entry.isEncrypted {
                                        Image(systemName: "lock.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .accessibilityHidden(true)
                                    }

                                    Spacer(minLength: 8)

                                    Text(entry.isDirectory ? "—" : Self.byteFormatter.string(fromByteCount: Int64(clamping: entry.uncompressedSize)))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(entry.isDirectory ? .tertiary : .secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .frame(minHeight: 160, maxHeight: .infinity)
                }

                if summary.isPartialPreview || summary.truncatedCount > 0 {
                    Divider()
                    HStack(spacing: 6) {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.caption)
                            .foregroundStyle(QuickLookTheme.brandPrimary)
                            .accessibilityHidden(true)
                        if summary.isPartialPreview {
                            Text("Partial preview — Open in CrateLoom to browse all Entries.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("and \(summary.truncatedCount) more Entries. Open in CrateLoom to browse all.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(QuickLookTheme.brandTint.opacity(0.6))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .cardChrome()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QuickLookTheme.canvasBackground)
    }

    private func metricCard(label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome(cornerRadius: 10)
        .accessibilityElement(children: .combine)
    }

    private func formatBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospaced().weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(QuickLookTheme.brandTint, in: Capsule())
            .foregroundStyle(QuickLookTheme.brandPrimary)
    }

    private func statusPill(_ text: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(color.opacity(0.14), in: Capsule())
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

private extension View {
    func cardChrome(cornerRadius: CGFloat = 12) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(QuickLookTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(QuickLookTheme.cardBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 5, x: 0, y: 2)
    }
}
