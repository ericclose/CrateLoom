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
        let raw = ((Double(compressedSize) / Double(uncompressedSize)) * 100.0).rounded()
        guard raw.isFinite, raw >= 0 else { return nil }
        return Int(min(raw, Double(Int.max)))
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
        let stats = Self.accumulateAll(entries: rootEntries)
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
        return Self.accumulateMatching(entries: rootEntries, selectedIDs: selectedIDs)
    }

    private static func accumulateAll(entries: [ArchiveEntry]) -> ArchiveStatistics {
        var acc = Accumulator()
        func walk(_ list: [ArchiveEntry]) {
            for entry in list {
                acc.visit(entry)
                if let children = entry.children {
                    walk(children)
                }
            }
        }
        walk(entries)
        return acc.finalize()
    }

    private static func accumulateMatching(
        entries: [ArchiveEntry],
        selectedIDs: Set<ArchiveEntry.ID>
    ) -> ArchiveStatistics {
        var acc = Accumulator()

        func walkAllDescendants(_ list: [ArchiveEntry]) {
            for entry in list {
                acc.visit(entry)
                if let children = entry.children {
                    walkAllDescendants(children)
                }
            }
        }

        func search(_ list: [ArchiveEntry]) {
            for entry in list {
                if selectedIDs.contains(entry.id) {
                    acc.visit(entry)
                    if let children = entry.children {
                        walkAllDescendants(children)
                    }
                } else if let children = entry.children {
                    search(children)
                }
            }
        }

        search(entries)
        return acc.finalize()
    }

    private struct Accumulator {
        var visited = Set<ArchiveEntry.ID>()
        var fileCount = 0
        var folderCount = 0
        var uncompressedTotal: UInt64 = 0
        var compressedTotal: UInt64 = 0
        var allFilesHaveCompressedSize = true

        mutating func visit(_ entry: ArchiveEntry) {
            guard visited.insert(entry.id).inserted else { return }
            if entry.isDirectory {
                folderCount += 1
            } else {
                fileCount += 1
                let (uSum, uOverflow) = uncompressedTotal.addingReportingOverflow(entry.uncompressedSize)
                uncompressedTotal = uOverflow ? .max : uSum
                if let compressed = entry.compressedSize {
                    let (cSum, cOverflow) = compressedTotal.addingReportingOverflow(compressed)
                    compressedTotal = cOverflow ? .max : cSum
                } else {
                    allFilesHaveCompressedSize = false
                }
            }
        }

        func finalize() -> ArchiveStatistics {
            let resolvedCompressed: UInt64? = (fileCount > 0 && allFilesHaveCompressedSize) ? compressedTotal : nil
            return ArchiveStatistics(
                fileCount: fileCount,
                folderCount: folderCount,
                uncompressedSize: uncompressedTotal,
                compressedSize: resolvedCompressed
            )
        }
    }
}
