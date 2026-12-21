import Foundation

/// Single flattened Entry displayed in a Finder Quick Look preview card.
public struct QuickLookEntry: Sendable, Equatable, Identifiable {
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
    public let archiveFileSize: UInt64?
    public let compressionRatioPercentage: Int?
    public let entries: [QuickLookEntry]
    public let truncatedCount: Int
    public let isPartialPreview: Bool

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
        archiveFileSize: UInt64? = nil,
        compressionRatioPercentage: Int?,
        entries: [QuickLookEntry],
        truncatedCount: Int,
        isPartialPreview: Bool = false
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
        self.archiveFileSize = archiveFileSize
        self.compressionRatioPercentage = compressionRatioPercentage
        self.entries = entries
        self.truncatedCount = truncatedCount
        self.isPartialPreview = isPartialPreview
    }
}

/// Preview state returned by `ArchiveQuickLookSummaryBuilder.inspect(archiveURL:engine:)`.
public enum ArchiveQuickLookPreviewState: Sendable, Equatable {
    case loaded(ArchiveQuickLookSummary)
    case lockedHeaderEncrypted(archiveName: String, format: ArchiveFormat, archiveFileSize: UInt64?)
    case openInAppFallback(archiveName: String, format: ArchiveFormat, archiveFileSize: UInt64?, reason: String)
}

/// Pure Quick Look summary builder and Archive inspector shared between core tests and `CrateLoomQuickLook.appex`.
public enum ArchiveQuickLookSummaryBuilder {
    public static let defaultMaxEntries = 200

    public static func build(
        from contents: ArchiveContents,
        archiveFileSize: UInt64? = nil,
        maxEntries: Int = defaultMaxEntries,
        isPartialPreview: Bool = false
    ) -> ArchiveQuickLookSummary {
        let stats = contents.overallStatistics(archiveFileSize: archiveFileSize)
        let cap = max(0, maxEntries)
        var displayed: [QuickLookEntry] = []
        displayed.reserveCapacity(min(cap, stats.totalEntryCount))
        var seenIDs = Set<String>()

        func collect(_ entries: [ArchiveEntry]) {
            for entry in entries {
                if seenIDs.insert(entry.id).inserted {
                    if displayed.count < cap {
                        displayed.append(
                            QuickLookEntry(
                                path: entry.path,
                                name: entry.name,
                                isDirectory: entry.isDirectory,
                                uncompressedSize: entry.uncompressedSize,
                                isEncrypted: entry.isEncrypted
                            )
                        )
                    }
                }
                if let children = entry.children, !children.isEmpty {
                    collect(children)
                }
            }
        }

        collect(contents.rootEntries)
        let overflow = max(0, seenIDs.count - displayed.count)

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
            archiveFileSize: archiveFileSize,
            compressionRatioPercentage: stats.compressionRatioPercentage,
            entries: displayed,
            truncatedCount: overflow,
            isPartialPreview: isPartialPreview
        )
    }

    public static func inspect(
        archiveURL: URL,
        engine: ArchiveEngine?,
        maxEntries: Int = defaultMaxEntries
    ) async throws -> ArchiveQuickLookPreviewState {
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveEngineError.unsupportedFormat(archiveURL)
        }

        let resourceValues = try? archiveURL.resourceValues(forKeys: [.fileSizeKey])
        let archiveFileSize = resourceValues?.fileSize.map { UInt64(max(0, $0)) }

        // In-process ZIP Central Directory inspection avoids subprocess execution under Quick Look App Sandbox.
        if format == .zip,
           let contents = InProcessZipReader.readContents(at: archiveURL)
        {
            return .loaded(build(from: contents, archiveFileSize: archiveFileSize, maxEntries: maxEntries))
        }

        // In-process POSIX/ustar/GNU/PAX TAR inspection avoids subprocess execution under Quick Look App Sandbox.
        if format == .tar,
           let contents = InProcessTarReader.readContents(at: archiveURL)
        {
            return .loaded(build(from: contents, archiveFileSize: archiveFileSize, maxEntries: maxEntries))
        }

        // In-process RAR4 / RAR5 header inspection (Entry listing + Header Encryption detection).
        if format == .rar {
            switch InProcessRarReader.inspect(at: archiveURL) {
            case .loaded(let contents):
                return .loaded(build(from: contents, archiveFileSize: archiveFileSize, maxEntries: maxEntries))
            case .headerEncrypted:
                return .lockedHeaderEncrypted(
                    archiveName: archiveURL.lastPathComponent,
                    format: format,
                    archiveFileSize: archiveFileSize
                )
            case .unrecognized:
                break
            }
        }

        // In-process 7z inspection (Header Encryption detection + unencrypted kHeader/kEncodedHeader Entry listing).
        if format == .sevenZip {
            switch InProcessSevenZipInspector.inspect(at: archiveURL) {
            case .loaded(let contents):
                return .loaded(build(from: contents, archiveFileSize: archiveFileSize, maxEntries: maxEntries))
            case .headerEncrypted:
                return .lockedHeaderEncrypted(
                    archiveName: archiveURL.lastPathComponent,
                    format: format,
                    archiveFileSize: archiveFileSize
                )
            case .unrecognized:
                break
            }
        }

        // In-process streaming compressed TAR inspection (.tar.gz, .tar.bz2, .tar.xz, .tar.zst) with early-stop budget.
        if format.isCompressedTar,
           let result = InProcessTarReader.readStreamingContents(
               at: archiveURL,
               format: format,
               maxEntries: maxEntries
           )
        {
            return .loaded(
                build(
                    from: result.contents,
                    archiveFileSize: archiveFileSize,
                    maxEntries: maxEntries,
                    isPartialPreview: result.isPartial
                )
            )
        }

        guard let engine else {
            return .openInAppFallback(
                archiveName: archiveURL.lastPathComponent,
                format: format,
                archiveFileSize: archiveFileSize,
                reason: "Open in CrateLoom to browse this Archive."
            )
        }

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
        } catch {
            // Under Quick Look's strict App Sandbox (`quicklook-preview.sb`), spawning `7zz` may be denied (EPERM).
            let nsError = error as NSError
            if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EPERM)
                || nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError
            {
                return .openInAppFallback(
                    archiveName: archiveURL.lastPathComponent,
                    format: format,
                    archiveFileSize: archiveFileSize,
                    reason: "Open in CrateLoom to browse this Archive."
                )
            }
            throw error
        }
    }
}

/// Pure-Swift in-process ZIP & ZIP64 Central Directory reader for instant, sandbox-safe opening and Quick Look previews.
enum InProcessZipReader {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let zip64EOCDLocatorSignature: UInt32 = 0x07064b50
    private static let zip64EOCDSignature: UInt32 = 0x06064b50
    private static let centralDirSignature: UInt32 = 0x02014b50
    private static let zip64ExtraHeaderID: UInt16 = 0x0001
    private static let maxTailScanBytes = 65_557 // 22-byte EOCD + 65535-byte max comment
    private static let maxCentralDirBytes: UInt64 = 64 * 1024 * 1024 // 64 MB safety cap

    struct CentralDirectorySlice {
        let entryCount: UInt64
        let centralDirOffset: UInt64
        let centralDirSize: UInt64
        let data: Data
    }

    static func readCentralDirectory(at url: URL) -> CentralDirectorySlice? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize >= 22 else { return nil }

        let scanLength = Int(min(fileSize, UInt64(maxTailScanBytes)))
        let scanStart = fileSize - UInt64(scanLength)
        guard (try? handle.seek(toOffset: scanStart)) != nil,
              let tailData = try? handle.read(upToCount: scanLength),
              tailData.count >= 22
        else { return nil }

        guard let eocdIndex = findEOCD(in: tailData) else { return nil }

        // Fall back to 7zz for multi-disk / split ZIP archives.
        let diskNumber = readUInt16LE(tailData, at: eocdIndex + 4)
        let centralDirDisk = readUInt16LE(tailData, at: eocdIndex + 6)
        guard diskNumber == 0 && centralDirDisk == 0 else { return nil }

        var entryCount = UInt64(readUInt16LE(tailData, at: eocdIndex + 10))
        var centralDirSize = UInt64(readUInt32LE(tailData, at: eocdIndex + 12))
        var centralDirOffset = UInt64(readUInt32LE(tailData, at: eocdIndex + 16))

        // Resolve ZIP64 End of Central Directory when any 32-bit/16-bit sentinel is set.
        if entryCount == 0xFFFF || centralDirSize == 0xFFFF_FFFF || centralDirOffset == 0xFFFF_FFFF {
            let eocdAbsOffset = scanStart + UInt64(eocdIndex)
            guard eocdAbsOffset >= 20,
                  (try? handle.seek(toOffset: eocdAbsOffset - 20)) != nil,
                  let locator = try? handle.read(upToCount: 20),
                  locator.count == 20,
                  readUInt32LE(locator, at: 0) == zip64EOCDLocatorSignature
            else {
                return nil
            }
            let zip64EOCDOffset = readUInt64LE(locator, at: 8)
            let (zip64EOCDEnd, zip64Overflow) = zip64EOCDOffset.addingReportingOverflow(56)
            guard !zip64Overflow,
                  zip64EOCDEnd <= fileSize,
                  (try? handle.seek(toOffset: zip64EOCDOffset)) != nil,
                  let zip64EOCD = try? handle.read(upToCount: 56),
                  zip64EOCD.count == 56,
                  readUInt32LE(zip64EOCD, at: 0) == zip64EOCDSignature
            else {
                return nil
            }
            if entryCount == 0xFFFF {
                entryCount = readUInt64LE(zip64EOCD, at: 32)
            }
            if centralDirSize == 0xFFFF_FFFF {
                centralDirSize = readUInt64LE(zip64EOCD, at: 40)
            }
            if centralDirOffset == 0xFFFF_FFFF {
                centralDirOffset = readUInt64LE(zip64EOCD, at: 48)
            }
        }

        guard centralDirSize <= maxCentralDirBytes else { return nil }
        let (cdEnd, cdOverflow) = centralDirOffset.addingReportingOverflow(centralDirSize)
        guard !cdOverflow, cdEnd <= fileSize else { return nil }

        guard (try? handle.seek(toOffset: centralDirOffset)) != nil,
              let cdData = try? handle.read(upToCount: Int(centralDirSize)),
              cdData.count == Int(centralDirSize)
        else { return nil }

        return CentralDirectorySlice(
            entryCount: entryCount,
            centralDirOffset: centralDirOffset,
            centralDirSize: centralDirSize,
            data: cdData
        )
    }

    static func readCentralDirectoryRawNames(at url: URL) -> [Data]? {
        guard let cd = readCentralDirectory(at: url) else { return nil }
        let cdData = cd.data
        var results: [Data] = []
        results.reserveCapacity(Int(min(cd.entryCount, 100_000)))
        var cursor = 0

        while cursor + 46 <= cdData.count {
            guard readUInt32LE(cdData, at: cursor) == centralDirSignature else { break }
            let nameLen = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(cdData, at: cursor + 32))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= cdData.count else { break }

            results.append(cdData.subdata(in: nameStart..<nameEnd))
            cursor = nameEnd + extraLen + commentLen
        }

        return results
    }

    static func readContents(
        at url: URL,
        filenameEncoding: FilenameEncoding = .automatic
    ) -> ArchiveContents? {
        guard let cd = readCentralDirectory(at: url) else { return nil }
        let entryCount = cd.entryCount
        let cdData = cd.data

        var flatEntries: [ArchiveEntry] = []
        flatEntries.reserveCapacity(Int(min(entryCount, 100_000)))
        var cursor = 0
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone.current

        while cursor + 46 <= cdData.count {
            guard readUInt32LE(cdData, at: cursor) == centralDirSignature else { break }

            let flags = readUInt16LE(cdData, at: cursor + 8)
            let isEncrypted = (flags & 0x0001) != 0
            let isUTF8 = (flags & 0x0800) != 0
            let dosTime = readUInt16LE(cdData, at: cursor + 12)
            let dosDate = readUInt16LE(cdData, at: cursor + 14)
            let rawCompressed = readUInt32LE(cdData, at: cursor + 20)
            let rawUncompressed = readUInt32LE(cdData, at: cursor + 24)
            var compressedSize = UInt64(rawCompressed)
            var uncompressedSize = UInt64(rawUncompressed)
            let nameLen = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(cdData, at: cursor + 32))
            let externalAttrs = readUInt32LE(cdData, at: cursor + 38)

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLen
            let nextRecord = extraStart + extraLen + commentLen
            guard nextRecord <= cdData.count else { return nil }

            if rawUncompressed == 0xFFFF_FFFF || rawCompressed == 0xFFFF_FFFF {
                parseZip64ExtraField(
                    in: cdData,
                    range: extraStart..<(extraStart + extraLen),
                    needsUncompressed: rawUncompressed == 0xFFFF_FFFF,
                    needsCompressed: rawCompressed == 0xFFFF_FFFF,
                    uncompressedSize: &uncompressedSize,
                    compressedSize: &compressedSize
                )
            }

            let nameBytes = cdData.subdata(in: nameStart..<(nameStart + nameLen))
            let decodedPath: String
            if filenameEncoding == .automatic && isUTF8,
               let utf8 = String(data: nameBytes, encoding: .utf8)
            {
                decodedPath = utf8
            } else {
                decodedPath = ZipFilenameDecoder.decode(nameBytes, using: filenameEncoding)
                    ?? String(data: nameBytes, encoding: .isoLatin1)
                    ?? ""
            }

            let isDirectory = decodedPath.hasSuffix("/") || decodedPath.hasSuffix("\\") || ((externalAttrs & 0x10) != 0)
            let cleanPath = SevenZipListingParser.normalizePath(decodedPath)
            if !cleanPath.isEmpty {
                let name = (cleanPath as NSString).lastPathComponent
                let modifiedDate = parseDosDateTime(date: dosDate, time: dosTime, calendar: gregorian)
                flatEntries.append(
                    ArchiveEntry(
                        path: cleanPath,
                        name: name,
                        isDirectory: isDirectory,
                        uncompressedSize: isDirectory ? 0 : uncompressedSize,
                        compressedSize: isDirectory ? nil : compressedSize,
                        modifiedDate: modifiedDate,
                        isEncrypted: isEncrypted
                    )
                )
            }

            cursor = nextRecord
        }

        if entryCount > 0 && flatEntries.isEmpty {
            return nil
        }

        let tree = EntryTreeBuilder.build(from: flatEntries)
        return ArchiveContents(
            url: url,
            format: .zip,
            filenameEncoding: filenameEncoding,
            rootEntries: tree
        )
    }

    private static func parseDosDateTime(date: UInt16, time: UInt16, calendar: Calendar) -> Date? {
        guard date != 0 else { return nil }
        let year = Int((date >> 9) & 0x7F) + 1980
        let month = Int((date >> 5) & 0x0F)
        let day = Int(date & 0x1F)
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }

        let hour = Int((time >> 11) & 0x1F)
        let minute = Int((time >> 5) & 0x3F)
        let second = Int(time & 0x1F) * 2
        guard hour < 24, minute < 60, second < 60 else { return nil }

        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)
    }

    private static func parseZip64ExtraField(
        in data: Data,
        range: Range<Int>,
        needsUncompressed: Bool,
        needsCompressed: Bool,
        uncompressedSize: inout UInt64,
        compressedSize: inout UInt64
    ) {
        var offset = range.lowerBound
        while offset + 4 <= range.upperBound {
            let headerID = readUInt16LE(data, at: offset)
            let fieldSize = Int(readUInt16LE(data, at: offset + 2))
            let payloadStart = offset + 4
            let payloadEnd = payloadStart + fieldSize
            guard payloadEnd <= range.upperBound else { break }

            if headerID == zip64ExtraHeaderID {
                var pos = payloadStart
                if needsUncompressed, pos + 8 <= payloadEnd {
                    uncompressedSize = readUInt64LE(data, at: pos)
                    pos += 8
                }
                if needsCompressed, pos + 8 <= payloadEnd {
                    compressedSize = readUInt64LE(data, at: pos)
                }
                return
            }
            offset = payloadEnd
        }
    }

    private static func findEOCD(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        for offset in stride(from: data.count - 22, through: 0, by: -1) {
            if readUInt32LE(data, at: offset) == eocdSignature {
                let commentLength = Int(readUInt16LE(data, at: offset + 20))
                if offset + 22 + commentLength == data.count {
                    return offset
                }
            }
        }
        return nil
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for idx in 0..<8 {
            value |= UInt64(data[offset + idx]) << (8 * idx)
        }
        return value
    }
}

/// Hierarchical node built from flattened `QuickLookEntry` items for expandable Quick Look previews.
public struct QuickLookTreeNode: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let uncompressedSize: UInt64
    public let isEncrypted: Bool
    public let children: [QuickLookTreeNode]

    public var hasChildren: Bool { !children.isEmpty }

    public init(
        path: String,
        name: String,
        isDirectory: Bool,
        uncompressedSize: UInt64,
        isEncrypted: Bool,
        children: [QuickLookTreeNode] = []
    ) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.uncompressedSize = uncompressedSize
        self.isEncrypted = isEncrypted
        self.children = children
    }
}

/// Flattened visible row produced from a `QuickLookTreeNode` hierarchy and an expanded path set.
public struct QuickLookVisibleRow: Sendable, Equatable, Identifiable {
    public var id: String { node.path }
    public let node: QuickLookTreeNode
    public let depth: Int

    public init(node: QuickLookTreeNode, depth: Int) {
        self.node = node
        self.depth = depth
    }
}

/// Builds a sorted folder-first tree and visible row list from `QuickLookEntry` items.
public enum QuickLookTreeBuilder {
    private final class MutableNode {
        let path: String
        let name: String
        var isDirectory: Bool
        var uncompressedSize: UInt64
        var isEncrypted: Bool
        var children: [String: MutableNode] = [:]

        init(path: String, name: String, isDirectory: Bool, uncompressedSize: UInt64, isEncrypted: Bool) {
            self.path = path
            self.name = name
            self.isDirectory = isDirectory
            self.uncompressedSize = uncompressedSize
            self.isEncrypted = isEncrypted
        }

        func freeze() -> QuickLookTreeNode {
            let sortedChildren = children.values
                .map { $0.freeze() }
                .sorted { lhs, rhs in
                    if lhs.isDirectory != rhs.isDirectory {
                        return lhs.isDirectory && !rhs.isDirectory
                    }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            return QuickLookTreeNode(
                path: path,
                name: name,
                isDirectory: isDirectory || !sortedChildren.isEmpty,
                uncompressedSize: uncompressedSize,
                isEncrypted: isEncrypted,
                children: sortedChildren
            )
        }
    }

    public static func build(from entries: [QuickLookEntry]) -> [QuickLookTreeNode] {
        let root = MutableNode(path: "", name: "", isDirectory: true, uncompressedSize: 0, isEncrypted: false)

        for entry in entries {
            let components = entry.path
                .split(separator: "/", omittingEmptySubsequences: true)
                .map(String.init)
            guard !components.isEmpty else { continue }

            var current = root
            var currentPath = ""
            for (index, component) in components.enumerated() {
                currentPath = currentPath.isEmpty ? component : "\(currentPath)/\(component)"
                let isLast = index == components.count - 1
                if let existing = current.children[component] {
                    if isLast {
                        existing.isDirectory = existing.isDirectory || entry.isDirectory
                        existing.uncompressedSize = entry.uncompressedSize
                        existing.isEncrypted = existing.isEncrypted || entry.isEncrypted
                    } else {
                        existing.isDirectory = true
                    }
                    current = existing
                } else {
                    let node = MutableNode(
                        path: currentPath,
                        name: component,
                        isDirectory: isLast ? entry.isDirectory : true,
                        uncompressedSize: isLast ? entry.uncompressedSize : 0,
                        isEncrypted: isLast ? entry.isEncrypted : false
                    )
                    current.children[component] = node
                    current = node
                }
            }
        }

        return root.freeze().children
    }

    public static func visibleRows(
        from roots: [QuickLookTreeNode],
        expandedPaths: Set<String>
    ) -> [QuickLookVisibleRow] {
        var rows: [QuickLookVisibleRow] = []

        func append(_ nodes: [QuickLookTreeNode], depth: Int) {
            for node in nodes {
                rows.append(QuickLookVisibleRow(node: node, depth: depth))
                if node.isDirectory, expandedPaths.contains(node.path), !node.children.isEmpty {
                    append(node.children, depth: depth + 1)
                }
            }
        }

        append(roots, depth: 0)
        return rows
    }
}
