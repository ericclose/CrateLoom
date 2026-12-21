import Foundation

/// Header title category shown at the top of the **Inspector Pane**.
public enum InspectorHeaderKind: Sendable, Equatable {
    case folderDetails
    case itemDetails
    case selectionDetails
    case archiveDetails
    case entryDetails
}

/// Hero visual descriptor rendered at the top of the **Inspector Pane** card.
public enum InspectorHeroVisual: Sendable, Equatable {
    case localFolder
    case archiveFormat(ArchiveFormat)
    case localThumbnail(LocalFileItem)
    case multiSelection
    case archiveDirectory(ArchiveEntry)
    case archiveEntryThumbnail(archiveURL: URL, entry: ArchiveEntry)
}

/// Primary title descriptor for an **Inspector Pane** snapshot.
public enum InspectorTitle: Sendable, Equatable {
    case literal(String)
    case localMultiSelection(Int)
    case archiveMultiSelection(Int)
}

/// Secondary subtitle descriptor for an **Inspector Pane** snapshot or Info sheet.
public enum InspectorSubtitle: Sendable, Equatable {
    case localFolder
    case archiveFormat(ArchiveFormat)
    case kindDescription(String)
    case folder
    case fileExtension(String)
    case document
    case byteCount(UInt64)
}

/// Capability and encryption pills shared across the **Inspector Pane** and Info sheets.
public enum InspectorCapabilityPill: String, Sendable, Equatable, Identifiable {
    case editable
    case readOnly
    case encrypted
    case unlocked

    public var id: String { rawValue }
}

/// Structured metadata row rendered in the **Inspector Pane** and Info sheets.
public enum InspectorMetadataField: Sendable, Equatable {
    case items(Int)
    case folders(Int)
    case archives(Int)
    case files(Int)
    case totalSize(UInt64)
    case kind(String)
    case size(UInt64?)
    case originalSize(UInt64?)
    case compressedSize(UInt64?)
    case ratioPercentage(Int)
    case entries(total: Int, files: Int, folders: Int)
    case encryption(isEncrypted: Bool, isUnlocked: Bool?)
    case modified(Date?)
    case path(String)
}

/// Secondary contextual action derived for the **Inspector Pane**.
public enum InspectorSecondaryAction: Sendable, Equatable {
    case checksum([URL])
    case revealInFinder([URL])
    case editInDefaultApp(ArchiveEntry)
}

/// Complete presentation snapshot for the **Inspector Pane** across all six local and **Archive** modes.
public struct BrowserInspectorSnapshot: Sendable, Equatable {
    public let header: InspectorHeaderKind
    public let hero: InspectorHeroVisual
    public let title: InspectorTitle
    public let subtitle: InspectorSubtitle
    public let pills: [InspectorCapabilityPill]
    public let fields: [InspectorMetadataField]
    public let actions: [InspectorSecondaryAction]

    public init(
        header: InspectorHeaderKind,
        hero: InspectorHeroVisual,
        title: InspectorTitle,
        subtitle: InspectorSubtitle,
        pills: [InspectorCapabilityPill],
        fields: [InspectorMetadataField],
        actions: [InspectorSecondaryAction]
    ) {
        self.header = header
        self.hero = hero
        self.title = title
        self.subtitle = subtitle
        self.pills = pills
        self.fields = fields
        self.actions = actions
    }
}

/// Pure presentation model in `CrateLoomCore` deriving structured metadata, capability pills,
/// and secondary actions for the **Inspector Pane**, Archive Info sheet, and Local Item Info sheet.
public enum BrowserInspectorModel {
    /// Computes the rounded compressed-to-uncompressed percentage when both sizes are known and non-zero.
    public static func ratioPercentage(compressed: UInt64?, uncompressed: UInt64) -> Int? {
        guard uncompressed > 0, let compressed else { return nil }
        return Int((Double(compressed) / Double(uncompressed) * 100.0).rounded())
    }

    /// Derives capability and encryption pills for an **Archive** format and encryption state.
    public static func capabilityPills(
        for format: ArchiveFormat,
        isEncrypted: Bool = false,
        isUnlocked: Bool = false
    ) -> [InspectorCapabilityPill] {
        var pills: [InspectorCapabilityPill] = [format.isEditable ? .editable : .readOnly]
        if isEncrypted {
            pills.append(isUnlocked ? .unlocked : .encrypted)
        }
        return pills
    }

    /// Derives encryption pill(s) for a single **Entry**.
    public static func entryCapabilityPills(
        isEncrypted: Bool,
        isSessionUnlocked: Bool
    ) -> [InspectorCapabilityPill] {
        guard isEncrypted else { return [] }
        return [isSessionUnlocked ? .unlocked : .encrypted]
    }

    /// Derives the complete **Inspector Pane** snapshot for the current **Unified File Browser** state.
    public static func snapshot(
        folderURL: URL,
        localItems: [LocalFileItem],
        selectedLocalItems: [LocalFileItem],
        archiveContents: ArchiveContents?,
        selectedArchiveEntries: [ArchiveEntry],
        overallStatistics: ArchiveStatistics?,
        archiveFileSize: UInt64?,
        archiveModifiedDate: Date?,
        isSessionUnlocked: Bool
    ) -> BrowserInspectorSnapshot {
        if let contents = archiveContents {
            return archiveSnapshot(
                contents: contents,
                selectedEntries: selectedArchiveEntries,
                overallStatistics: overallStatistics,
                archiveFileSize: archiveFileSize,
                archiveModifiedDate: archiveModifiedDate,
                isSessionUnlocked: isSessionUnlocked
            )
        }
        return localSnapshot(
            folderURL: folderURL,
            localItems: localItems,
            selectedItems: selectedLocalItems
        )
    }

    /// Derives the **Local Folder** (empty selection), single local item, or multi-selection snapshot.
    public static func localSnapshot(
        folderURL: URL,
        localItems: [LocalFileItem],
        selectedItems: [LocalFileItem]
    ) -> BrowserInspectorSnapshot {
        if selectedItems.isEmpty {
            let folderCount = localItems.filter(\.isDirectory).count
            let archiveCount = localItems.filter(\.isArchive).count
            let totalSize = localItems.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
            let folderTitle = folderURL.lastPathComponent.isEmpty ? "/" : folderURL.lastPathComponent
            return BrowserInspectorSnapshot(
                header: .folderDetails,
                hero: .localFolder,
                title: .literal(folderTitle),
                subtitle: .localFolder,
                pills: [],
                fields: [
                    .items(localItems.count),
                    .folders(folderCount),
                    .archives(archiveCount),
                    .totalSize(totalSize),
                ],
                actions: []
            )
        }

        if selectedItems.count == 1, let item = selectedItems.first {
            let hero: InspectorHeroVisual = item.archiveFormat.map { .archiveFormat($0) }
                ?? .localThumbnail(item)
            let subtitle: InspectorSubtitle = item.archiveFormat.map { .archiveFormat($0) }
                ?? .kindDescription(item.kindDescription)
            let pills = item.archiveFormat.map { capabilityPills(for: $0) } ?? []
            var actions: [InspectorSecondaryAction] = []
            if item.isRegularFile {
                actions.append(.checksum([item.url]))
            }
            actions.append(.revealInFinder([item.url]))

            return BrowserInspectorSnapshot(
                header: .itemDetails,
                hero: hero,
                title: .literal(item.name),
                subtitle: subtitle,
                pills: pills,
                fields: [
                    .kind(item.kindDescription),
                    .size(item.fileSize),
                    .modified(item.modifiedDate),
                    .path(item.url.path),
                ],
                actions: actions
            )
        }

        let totalSize = selectedItems.reduce(UInt64(0)) { $0 + ($1.fileSize ?? 0) }
        let folderCount = selectedItems.filter(\.isDirectory).count
        let archiveCount = selectedItems.filter(\.isArchive).count
        let regularFiles = selectedItems.filter(\.isRegularFile)
        var actions: [InspectorSecondaryAction] = []
        if !regularFiles.isEmpty {
            actions.append(.checksum(regularFiles.map(\.url)))
        }
        actions.append(.revealInFinder(selectedItems.map(\.url)))

        return BrowserInspectorSnapshot(
            header: .selectionDetails,
            hero: .multiSelection,
            title: .localMultiSelection(selectedItems.count),
            subtitle: .byteCount(totalSize),
            pills: [],
            fields: [
                .totalSize(totalSize),
                .folders(folderCount),
                .archives(archiveCount),
            ],
            actions: actions
        )
    }

    /// Derives the **Archive** overview, single **Entry**, or multi-**Entry** selection snapshot.
    public static func archiveSnapshot(
        contents: ArchiveContents,
        selectedEntries: [ArchiveEntry],
        overallStatistics: ArchiveStatistics?,
        archiveFileSize: UInt64?,
        archiveModifiedDate: Date?,
        isSessionUnlocked: Bool
    ) -> BrowserInspectorSnapshot {
        if selectedEntries.isEmpty {
            let stats = overallStatistics ?? contents.overallStatistics(archiveFileSize: archiveFileSize)
            var fields: [InspectorMetadataField] = [
                .size(archiveFileSize ?? stats.compressedSize),
                .originalSize(stats.uncompressedSize),
            ]
            if let ratio = stats.compressionRatioPercentage {
                fields.append(.ratioPercentage(ratio))
            }
            fields.append(.entries(total: stats.totalEntryCount, files: stats.fileCount, folders: stats.folderCount))
            fields.append(.encryption(isEncrypted: contents.hasEncryptedEntries, isUnlocked: isSessionUnlocked))
            if let archiveModifiedDate {
                fields.append(.modified(archiveModifiedDate))
            }

            return BrowserInspectorSnapshot(
                header: .archiveDetails,
                hero: .archiveFormat(contents.format),
                title: .literal(contents.url.lastPathComponent),
                subtitle: .archiveFormat(contents.format),
                pills: capabilityPills(
                    for: contents.format,
                    isEncrypted: contents.hasEncryptedEntries,
                    isUnlocked: isSessionUnlocked
                ),
                fields: fields,
                actions: [.checksum([contents.url])]
            )
        }

        if selectedEntries.count == 1, let entry = selectedEntries.first {
            let nestedFormat = entry.isNestedArchive
                ? ArchiveFormat.detect(from: URL(fileURLWithPath: entry.name))
                : nil
            let hero: InspectorHeroVisual
            if let nestedFormat {
                hero = .archiveFormat(nestedFormat)
            } else if entry.isDirectory {
                hero = .archiveDirectory(entry)
            } else {
                hero = .archiveEntryThumbnail(archiveURL: contents.url, entry: entry)
            }

            let subtitle: InspectorSubtitle
            if entry.isDirectory {
                subtitle = .folder
            } else if let nestedFormat {
                subtitle = .archiveFormat(nestedFormat)
            } else {
                let ext = (entry.name as NSString).pathExtension
                subtitle = ext.isEmpty ? .document : .fileExtension(ext.uppercased())
            }

            var fields: [InspectorMetadataField] = [
                .originalSize(entry.isDirectory ? nil : entry.uncompressedSize),
                .compressedSize(entry.isDirectory ? nil : entry.compressedSize),
            ]
            if !entry.isDirectory,
               let ratio = ratioPercentage(compressed: entry.compressedSize, uncompressed: entry.uncompressedSize) {
                fields.append(.ratioPercentage(ratio))
            }
            fields.append(.encryption(isEncrypted: entry.isEncrypted, isUnlocked: isSessionUnlocked))
            fields.append(.modified(entry.modifiedDate))
            fields.append(.path(entry.path))

            let actions: [InspectorSecondaryAction] = (contents.isEditable && !entry.isDirectory)
                ? [.editInDefaultApp(entry)]
                : []

            return BrowserInspectorSnapshot(
                header: .entryDetails,
                hero: hero,
                title: .literal(entry.name),
                subtitle: subtitle,
                pills: entryCapabilityPills(
                    isEncrypted: entry.isEncrypted,
                    isSessionUnlocked: isSessionUnlocked
                ),
                fields: fields,
                actions: actions
            )
        }

        let stats = contents.selectionStatistics(for: Set(selectedEntries.map(\.id)))
        return BrowserInspectorSnapshot(
            header: .selectionDetails,
            hero: .multiSelection,
            title: .archiveMultiSelection(selectedEntries.count),
            subtitle: .byteCount(stats.uncompressedSize),
            pills: [],
            fields: [
                .files(stats.fileCount),
                .folders(stats.folderCount),
                .originalSize(stats.uncompressedSize),
                .compressedSize(stats.compressedSize),
            ],
            actions: []
        )
    }

    /// Derives structured presentation data for `ArchiveInfoSheet`.
    public static func archiveInfoSnapshot(
        contents: ArchiveContents,
        overallStatistics: ArchiveStatistics,
        isSessionUnlocked: Bool
    ) -> ArchiveInfoSnapshot {
        ArchiveInfoSnapshot(
            title: contents.url.lastPathComponent,
            parentDirectoryPath: contents.url.deletingLastPathComponent().path,
            format: contents.format,
            modePill: contents.isEditable ? .editable : .readOnly,
            totalEntryCount: overallStatistics.totalEntryCount,
            fileCount: overallStatistics.fileCount,
            folderCount: overallStatistics.folderCount,
            uncompressedSize: overallStatistics.uncompressedSize,
            compressedSize: overallStatistics.compressedSize,
            ratioPercentage: overallStatistics.compressionRatioPercentage,
            isEncrypted: contents.hasEncryptedEntries,
            isSessionUnlocked: isSessionUnlocked
        )
    }

    /// Derives structured presentation data for `LocalItemInfoSheet`.
    public static func localItemInfoSnapshot(for item: LocalFileItem) -> LocalItemInfoSnapshot {
        LocalItemInfoSnapshot(
            title: item.name,
            parentDirectoryPath: item.url.deletingLastPathComponent().path,
            kindDescription: item.kindDescription,
            fileSize: item.fileSize,
            modifiedDate: item.modifiedDate,
            archiveFormat: item.archiveFormat,
            modePill: item.archiveFormat.map { $0.isEditable ? .editable : .readOnly },
            supportsChecksums: item.isRegularFile
        )
    }
}

/// Structured presentation snapshot for `ArchiveInfoSheet`.
public struct ArchiveInfoSnapshot: Sendable, Equatable {
    public let title: String
    public let parentDirectoryPath: String
    public let format: ArchiveFormat
    public let modePill: InspectorCapabilityPill
    public let totalEntryCount: Int
    public let fileCount: Int
    public let folderCount: Int
    public let uncompressedSize: UInt64
    public let compressedSize: UInt64?
    public let ratioPercentage: Int?
    public let isEncrypted: Bool
    public let isSessionUnlocked: Bool
}

/// Structured presentation snapshot for `LocalItemInfoSheet`.
public struct LocalItemInfoSnapshot: Sendable, Equatable {
    public let title: String
    public let parentDirectoryPath: String
    public let kindDescription: String
    public let fileSize: UInt64?
    public let modifiedDate: Date?
    public let archiveFormat: ArchiveFormat?
    public let modePill: InspectorCapabilityPill?
    public let supportsChecksums: Bool
}
