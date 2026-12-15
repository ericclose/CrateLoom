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
    public let compressionRatioPercentage: Int?
    public let entries: [QuickLookEntry]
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
        entries: [QuickLookEntry],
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
    case openInAppFallback(archiveName: String, format: ArchiveFormat, archiveFileSize: UInt64?, reason: String)
}

/// Pure Quick Look summary builder and Archive inspector shared between core tests and `CrateLoomQuickLook.appex`.
public enum ArchiveQuickLookSummaryBuilder {
    public static let defaultMaxEntries = 200
    /// Maximum compressed TAR file size (128 MB) inspected inline during Quick Look to avoid stalling Finder.
    public static let maxCompressedTarQuickLookBytes: UInt64 = 128 * 1024 * 1024

    public static func build(
        from contents: ArchiveContents,
        archiveFileSize: UInt64? = nil,
        maxEntries: Int = defaultMaxEntries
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
            compressionRatioPercentage: stats.compressionRatioPercentage,
            entries: displayed,
            truncatedCount: overflow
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

        // In-process 7z Header Encryption detection (kEncodedHeader + 7zAES) avoids spawning 7zz in Quick Look.
        if format == .sevenZip,
           InProcessSevenZipInspector.isHeaderEncrypted(at: archiveURL)
        {
            return .lockedHeaderEncrypted(
                archiveName: archiveURL.lastPathComponent,
                format: format,
                archiveFileSize: archiveFileSize
            )
        }

        if format.isCompressedTar,
           let archiveFileSize,
           archiveFileSize > maxCompressedTarQuickLookBytes
        {
            return .openInAppFallback(
                archiveName: archiveURL.lastPathComponent,
                format: format,
                archiveFileSize: archiveFileSize,
                reason: "Large compressed TAR Archive — Open in CrateLoom to browse its Entries."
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

/// Pure-Swift in-process ZIP Central Directory reader for instant, sandbox-safe Quick Look previews.
private enum InProcessZipReader {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let centralDirSignature: UInt32 = 0x02014b50
    private static let maxTailScanBytes = 65_557 // 22-byte EOCD + 65535-byte max comment

    static func readContents(at url: URL) -> ArchiveContents? {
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

        let entryCount = Int(readUInt16LE(tailData, at: eocdIndex + 10))
        let centralDirSize = UInt64(readUInt32LE(tailData, at: eocdIndex + 12))
        let centralDirOffset = UInt64(readUInt32LE(tailData, at: eocdIndex + 16))

        // Bail out to 7zz for ZIP64 archives (0xFFFF / 0xFFFFFFFF sentinels).
        if entryCount == 0xFFFF || centralDirSize == 0xFFFF_FFFF || centralDirOffset == 0xFFFF_FFFF {
            return nil
        }
        guard centralDirOffset + centralDirSize <= fileSize else { return nil }

        guard (try? handle.seek(toOffset: centralDirOffset)) != nil,
              let cdData = try? handle.read(upToCount: Int(centralDirSize)),
              cdData.count == Int(centralDirSize)
        else { return nil }

        var flatEntries: [ArchiveEntry] = []
        flatEntries.reserveCapacity(entryCount)
        var cursor = 0

        while cursor + 46 <= cdData.count {
            guard readUInt32LE(cdData, at: cursor) == centralDirSignature else { break }

            let flags = readUInt16LE(cdData, at: cursor + 8)
            let isEncrypted = (flags & 0x0001) != 0
            let isUTF8 = (flags & 0x0800) != 0
            let compressedSize = UInt64(readUInt32LE(cdData, at: cursor + 20))
            let uncompressedSize = UInt64(readUInt32LE(cdData, at: cursor + 24))
            let nameLen = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(cdData, at: cursor + 32))
            let externalAttrs = readUInt32LE(cdData, at: cursor + 38)

            let nameStart = cursor + 46
            let nextRecord = nameStart + nameLen + extraLen + commentLen
            guard nextRecord <= cdData.count else { return nil }

            let nameBytes = cdData.subdata(in: nameStart..<(nameStart + nameLen))
            let decodedPath: String
            if isUTF8, let utf8 = String(data: nameBytes, encoding: .utf8) {
                decodedPath = utf8
            } else {
                decodedPath = String(data: nameBytes, encoding: .utf8)
                    ?? String(data: nameBytes, encoding: .isoLatin1)
                    ?? ""
            }

            let isDirectory = decodedPath.hasSuffix("/") || ((externalAttrs & 0x10) != 0)
            let cleanPath = decodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !cleanPath.isEmpty {
                let name = (cleanPath as NSString).lastPathComponent
                flatEntries.append(
                    ArchiveEntry(
                        path: cleanPath,
                        name: name,
                        isDirectory: isDirectory,
                        uncompressedSize: isDirectory ? 0 : uncompressedSize,
                        compressedSize: isDirectory ? nil : compressedSize,
                        modifiedDate: nil,
                        isEncrypted: isEncrypted
                    )
                )
            }

            cursor = nextRecord
        }

        let tree = EntryTreeBuilder.build(from: flatEntries)
        return ArchiveContents(
            url: url,
            format: .zip,
            filenameEncoding: .automatic,
            rootEntries: tree
        )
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
}
