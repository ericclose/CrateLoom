import Foundation

public struct ArchiveStatistics: Sendable, Equatable {
    public let fileCount: Int
    public let folderCount: Int
    public let uncompressedSize: UInt64
    public let compressedSize: UInt64?

    public var totalEntryCount: Int {
        fileCount + folderCount
    }

    /// Ratio of compressed size to uncompressed size expressed as a whole percentage (e.g. `45` means 45%).
    public var compressionRatioPercentage: Int? {
        guard let compressedSize, uncompressedSize > 0 else { return nil }
        return Int(((Double(compressedSize) / Double(uncompressedSize)) * 100.0).rounded())
    }

    public init(
        fileCount: Int,
        folderCount: Int,
        uncompressedSize: UInt64,
        compressedSize: UInt64?
    ) {
        self.fileCount = fileCount
        self.folderCount = folderCount
        self.uncompressedSize = uncompressedSize
        self.compressedSize = compressedSize
    }
}

public extension ArchiveContents {
    func overallStatistics(archiveFileSize: UInt64? = nil) -> ArchiveStatistics {
        let stats = Self.accumulateStatistics(entries: rootEntries)
        let resolvedCompressed = stats.compressedSize ?? archiveFileSize
        return ArchiveStatistics(
            fileCount: stats.fileCount,
            folderCount: stats.folderCount,
            uncompressedSize: stats.uncompressedSize,
            compressedSize: resolvedCompressed
        )
    }

    func selectionStatistics(for selectedIDs: Set<ArchiveEntry.ID>) -> ArchiveStatistics {
        guard !selectedIDs.isEmpty else {
            return ArchiveStatistics(fileCount: 0, folderCount: 0, uncompressedSize: 0, compressedSize: nil)
        }
        let selectedEntries = selectedIDs.compactMap { entry(for: $0) }
        return Self.accumulateStatistics(entries: selectedEntries)
    }

    private static func accumulateStatistics(entries: [ArchiveEntry]) -> ArchiveStatistics {
        var visited = Set<ArchiveEntry.ID>()
        var fileCount = 0
        var folderCount = 0
        var uncompressedTotal: UInt64 = 0
        var compressedTotal: UInt64 = 0
        var hasKnownCompressedSize = false

        func walk(_ list: [ArchiveEntry]) {
            for entry in list {
                guard visited.insert(entry.id).inserted else { continue }
                if entry.isDirectory {
                    folderCount += 1
                    if let children = entry.children {
                        walk(children)
                    }
                } else {
                    fileCount += 1
                    uncompressedTotal += entry.uncompressedSize
                    if let compressed = entry.compressedSize {
                        compressedTotal += compressed
                        hasKnownCompressedSize = true
                    }
                }
            }
        }

        walk(entries)
        return ArchiveStatistics(
            fileCount: fileCount,
            folderCount: folderCount,
            uncompressedSize: uncompressedTotal,
            compressedSize: hasKnownCompressedSize ? compressedTotal : nil
        )
    }
}
