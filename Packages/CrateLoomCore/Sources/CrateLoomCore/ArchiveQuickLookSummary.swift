import Foundation

/// Single flattened Entry displayed in a Finder Quick Look preview card.
public struct QuickLookEntryItem: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let uncompressedSize: UInt64
    public let isEncrypted: Bool

    public init(
        path: String,
        name: String,
        isDirectory: Bool,
        uncompressedSize: UInt64,
        isEncrypted: Bool
    ) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.uncompressedSize = uncompressedSize
        self.isEncrypted = isEncrypted
    }
}

/// Summary metadata and truncated Entry list rendered by the Quick Look extension.
public struct ArchiveQuickLookSummary: Sendable, Equatable {
    public let archiveName: String
    public let format: ArchiveFormat
    public let isEditable: Bool
    public let hasEncryptedEntries: Bool
    public let fileCount: Int
    public let folderCount: Int
    public let totalEntryCount: Int
    public let uncompressedSize: UInt64
    public let compressedSize: UInt64?
    public let compressionRatioPercentage: Int?
    public let entries: [QuickLookEntryItem]
    public let truncatedCount: Int

    public init(
        archiveName: String,
        format: ArchiveFormat,
        isEditable: Bool,
        hasEncryptedEntries: Bool,
        fileCount: Int,
        folderCount: Int,
        totalEntryCount: Int,
        uncompressedSize: UInt64,
        compressedSize: UInt64?,
        compressionRatioPercentage: Int?,
        entries: [QuickLookEntryItem],
        truncatedCount: Int
    ) {
        self.archiveName = archiveName
        self.format = format
        self.isEditable = isEditable
        self.hasEncryptedEntries = hasEncryptedEntries
        self.fileCount = fileCount
        self.folderCount = folderCount
        self.totalEntryCount = totalEntryCount
        self.uncompressedSize = uncompressedSize
        self.compressedSize = compressedSize
        self.compressionRatioPercentage = compressionRatioPercentage
        self.entries = entries
        self.truncatedCount = truncatedCount
    }
}

/// Preview state returned by `ArchiveQuickLookSummaryBuilder.inspect(archiveURL:engine:)`.
public enum ArchiveQuickLookPreviewState: Sendable, Equatable {
    case loaded(ArchiveQuickLookSummary)
    case lockedHeaderEncrypted(archiveName: String, format: ArchiveFormat, archiveFileSize: UInt64?)
}

/// Pure Quick Look summary builder and Archive inspector shared between core tests and `CrateLoomQuickLook.appex`.
public enum ArchiveQuickLookSummaryBuilder {
    public static let defaultMaxEntries = 200

    public static func build(
        from contents: ArchiveContents,
        archiveFileSize: UInt64? = nil,
        maxEntries: Int = defaultMaxEntries
    ) -> ArchiveQuickLookSummary {
        let stats = contents.overallStatistics(archiveFileSize: archiveFileSize)
        let cap = max(0, maxEntries)
        var displayed: [QuickLookEntryItem] = []
        displayed.reserveCapacity(min(cap, stats.totalEntryCount))
        var totalVisited = 0

        func collect(_ entries: [ArchiveEntry]) {
            for entry in entries {
                totalVisited += 1
                if displayed.count < cap {
                    displayed.append(
                        QuickLookEntryItem(
                            path: entry.path,
                            name: entry.name,
                            isDirectory: entry.isDirectory,
                            uncompressedSize: entry.uncompressedSize,
                            isEncrypted: entry.isEncrypted
                        )
                    )
                }
                if let children = entry.children, !children.isEmpty {
                    collect(children)
                }
            }
        }

        collect(contents.rootEntries)
        let overflow = max(0, totalVisited - displayed.count)

        return ArchiveQuickLookSummary(
            archiveName: contents.url.lastPathComponent,
            format: contents.format,
            isEditable: contents.isEditable,
            hasEncryptedEntries: contents.hasEncryptedEntries,
            fileCount: stats.fileCount,
            folderCount: stats.folderCount,
            totalEntryCount: stats.totalEntryCount,
            uncompressedSize: stats.uncompressedSize,
            compressedSize: stats.compressedSize,
            compressionRatioPercentage: stats.compressionRatioPercentage,
            entries: displayed,
            truncatedCount: overflow
        )
    }

    public static func inspect(
        archiveURL: URL,
        engine: ArchiveEngine,
        maxEntries: Int = defaultMaxEntries
    ) async throws -> ArchiveQuickLookPreviewState {
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveEngineError.unsupportedFormat(archiveURL)
        }

        let resolvedPath = archiveURL.resolvingSymlinksInPath().path
        let archiveFileSize = (try? FileManager.default.attributesOfItem(atPath: resolvedPath)[.size] as? NSNumber)?.uint64Value

        do {
            let contents = try await engine.openArchive(at: archiveURL, password: nil)
            let summary = build(from: contents, archiveFileSize: archiveFileSize, maxEntries: maxEntries)
            return .loaded(summary)
        } catch ArchiveEngineError.passwordRequired {
            return .lockedHeaderEncrypted(
                archiveName: archiveURL.lastPathComponent,
                format: format,
                archiveFileSize: archiveFileSize
            )
        }
    }
}
