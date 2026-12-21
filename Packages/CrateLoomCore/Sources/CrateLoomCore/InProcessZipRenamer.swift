import Foundation

/// Fast in-process `.zip` Entry renamer that rewrites Local File Header and Central Directory
/// metadata on an APFS-cloned temporary Archive without recompressing file payloads.
///
/// Automatically returns `false` (signaling transparent fallback to `7zz`) for encrypted ZIPs,
/// ZIP64 Archives, multi-disk Archives, Info-ZIP Unicode Path extra fields on renamed entries,
/// or any unrecognized header layout — always before mutating a single byte of the destination file.
enum InProcessZipRenamer {
    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let centralDirSignature: UInt32 = 0x0201_4B50
    private static let localHeaderSignature: UInt32 = 0x0403_4B50
    private static let zip64ExtraHeaderID: UInt16 = 0x0001
    private static let infoZipUnicodePathHeaderID: UInt16 = 0x7075
    private static let maxTailScanBytes = 65_557
    private static let maxCentralDirBytes: UInt64 = 64 * 1024 * 1024
    private static let streamCopyChunkBytes = 512 * 1024

    private struct PlannedEntry {
        let cdIndex: Int
        let cdFlags: UInt16
        let cdFixedPrefix: Data       // 46 bytes of CDFH
        let cdNameBytes: Data
        let cdExtraBytes: Data
        let cdCommentBytes: Data
        let oldLocalOffset: UInt64
        let lfhFixedHeader: Data      // 30 bytes of LFH
        let lfhOldNameLen: Int
        let lfhExtraLen: Int
        let payloadStart: UInt64      // oldLocalOffset + 30 + lfhOldNameLen + lfhExtraLen
        let payloadEnd: UInt64        // next entry's oldLocalOffset or oldCentralDirOffset
        let isRenamed: Bool
        let newNameBytes: Data
        var newLocalOffset: UInt64 = 0
    }

    /// Attempts to rename `oldPath` (file or folder prefix) to `newPath` inside `tempArchiveURL`
    /// using `sourceArchiveURL` as the immutable read-only source of compressed payloads.
    ///
    /// Returns `true` if the rewrite succeeded completely, or `false` if the caller should fall
    /// back to `7zz` (in which case `tempArchiveURL` is guaranteed untouched).
    static func tryRename(
        from oldPath: String,
        to newPath: String,
        sourceArchiveURL: URL,
        tempArchiveURL: URL
    ) throws -> Bool {
        let normalizedOld = SevenZipListingParser.normalizePath(oldPath)
        let normalizedNew = SevenZipListingParser.normalizePath(newPath)
        guard !normalizedOld.isEmpty, !normalizedNew.isEmpty, normalizedOld != normalizedNew else {
            return false
        }

        guard let readHandle = try? FileHandle(forReadingFrom: sourceArchiveURL) else { return false }
        defer { try? readHandle.close() }

        guard let fileSize = try? readHandle.seekToEnd(), fileSize >= 22 else { return false }

        // 1. Locate & validate standard single-disk non-ZIP64 EOCD.
        let scanLength = Int(min(fileSize, UInt64(maxTailScanBytes)))
        let scanStart = fileSize - UInt64(scanLength)
        guard (try? readHandle.seek(toOffset: scanStart)) != nil,
              let tailData = try? readHandle.read(upToCount: scanLength),
              tailData.count == scanLength,
              let eocdRelIndex = findEOCD(in: tailData)
        else { return false }

        let eocdAbsOffset = scanStart + UInt64(eocdRelIndex)
        let eocdBytes = Data(tailData[eocdRelIndex..<tailData.count])

        let diskNumber = readUInt16LE(eocdBytes, at: 4)
        let cdDisk = readUInt16LE(eocdBytes, at: 6)
        let diskEntryCount = readUInt16LE(eocdBytes, at: 8)
        let totalEntryCount = readUInt16LE(eocdBytes, at: 10)
        let cdSize32 = readUInt32LE(eocdBytes, at: 12)
        let cdOffset32 = readUInt32LE(eocdBytes, at: 16)

        guard diskNumber == 0,
              cdDisk == 0,
              diskEntryCount == totalEntryCount,
              totalEntryCount != 0xFFFF,
              cdSize32 != 0xFFFF_FFFF,
              cdOffset32 != 0xFFFF_FFFF
        else { return false }

        let cdOffset = UInt64(cdOffset32)
        let cdSize = UInt64(cdSize32)
        guard cdSize <= maxCentralDirBytes,
              cdOffset + cdSize == eocdAbsOffset
        else { return false }

        // 2. Read and parse all Central Directory records.
        guard (try? readHandle.seek(toOffset: cdOffset)) != nil,
              let cdData = try? readHandle.read(upToCount: Int(cdSize)),
              cdData.count == Int(cdSize)
        else { return false }

        struct RawCDRecord {
            let cdIndex: Int
            let flags: UInt16
            let fixedHeader: Data
            let nameBytes: Data
            let extraBytes: Data
            let commentBytes: Data
            let localOffset: UInt64
            let normalizedPath: String
            let hadTrailingSlash: Bool
        }

        var rawRecords: [RawCDRecord] = []
        rawRecords.reserveCapacity(Int(totalEntryCount))
        var cursor = 0

        while cursor + 46 <= cdData.count {
            guard readUInt32LE(cdData, at: cursor) == centralDirSignature else { return false }

            let flags = readUInt16LE(cdData, at: cursor + 8)
            // Fall back to 7zz for encrypted ZIPs.
            if (flags & 0x0001) != 0 { return false }

            let compSize = readUInt32LE(cdData, at: cursor + 20)
            let uncompSize = readUInt32LE(cdData, at: cursor + 24)
            let nameLen = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(cdData, at: cursor + 32))
            let localOffset32 = readUInt32LE(cdData, at: cursor + 42)

            // Fall back to 7zz for any ZIP64 sentinel values.
            if compSize == 0xFFFF_FFFF || uncompSize == 0xFFFF_FFFF || localOffset32 == 0xFFFF_FFFF {
                return false
            }

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLen
            let commentStart = extraStart + extraLen
            let nextRecord = commentStart + commentLen
            guard nextRecord <= cdData.count else { return false }

            let extraBytes = Data(cdData[extraStart..<commentStart])
            if hasExtraHeader(zip64ExtraHeaderID, in: extraBytes) {
                return false
            }

            let nameBytes = Data(cdData[nameStart..<extraStart])
            let decoded: String
            if (flags & 0x0800) != 0 {
                guard let utf8 = String(data: nameBytes, encoding: .utf8) else { return false }
                decoded = utf8
            } else if let utf8 = String(data: nameBytes, encoding: .utf8) {
                decoded = utf8
            } else {
                // Non-UTF-8 legacy encoding: let 7zz handle rename to avoid encoding mismatch.
                return false
            }

            let hadTrailingSlash = decoded.hasSuffix("/")
            let normalized = SevenZipListingParser.normalizePath(decoded)

            rawRecords.append(RawCDRecord(
                cdIndex: rawRecords.count,
                flags: flags,
                fixedHeader: Data(cdData[cursor..<(cursor + 46)]),
                nameBytes: nameBytes,
                extraBytes: extraBytes,
                commentBytes: Data(cdData[commentStart..<nextRecord]),
                localOffset: UInt64(localOffset32),
                normalizedPath: normalized,
                hadTrailingSlash: hadTrailingSlash
            ))

            cursor = nextRecord
        }

        guard cursor == cdData.count, rawRecords.count == Int(totalEntryCount) else {
            return false
        }

        // 3. Determine renamed entries and verify no path collisions.
        let folderPrefix = normalizedOld + "/"
        var existingUntouchedPaths = Set<String>()
        var proposedNewPaths = Set<String>()
        var matchedCount = 0

        var renamedMap: [Int: Data] = [:]
        for record in rawRecords {
            let newLogicalPath: String?
            if record.normalizedPath == normalizedOld {
                newLogicalPath = record.hadTrailingSlash ? "\(normalizedNew)/" : normalizedNew
            } else if record.normalizedPath.hasPrefix(folderPrefix) {
                let suffix = String(record.normalizedPath.dropFirst(folderPrefix.count))
                let combined = "\(normalizedNew)/\(suffix)"
                newLogicalPath = record.hadTrailingSlash ? "\(combined)/" : combined
            } else {
                newLogicalPath = nil
            }

            if let target = newLogicalPath {
                if hasExtraHeader(infoZipUnicodePathHeaderID, in: record.extraBytes) {
                    return false
                }
                let encoded = Data(target.utf8)
                guard encoded.count <= Int(UInt16.max) else { return false }
                renamedMap[record.cdIndex] = encoded
                proposedNewPaths.insert(SevenZipListingParser.normalizePath(target))
                matchedCount += 1
            } else {
                existingUntouchedPaths.insert(record.normalizedPath)
            }
        }

        guard matchedCount > 0, existingUntouchedPaths.isDisjoint(with: proposedNewPaths) else {
            return false
        }

        // 4. Sort entries by localHeaderOffset and validate Local File Headers.
        // Fast path: untouched entries before the first renamed entry (and all untouched entries when
        // every renamed entry has matching byte length) do not need per-entry seek+read syscalls.
        let sortedRecords = rawRecords.sorted { $0.localOffset < $1.localOffset }
        var planned: [PlannedEntry] = []
        planned.reserveCapacity(sortedRecords.count)

        let anyLengthMayChange = sortedRecords.contains { record in
            guard let newBytes = renamedMap[record.cdIndex] else { return false }
            return newBytes.count != record.nameBytes.count
        }
        let firstRenamedSortedIdx = sortedRecords.firstIndex { renamedMap[$0.cdIndex] != nil } ?? sortedRecords.count

        for idx in 0..<sortedRecords.count {
            let record = sortedRecords[idx]
            let nextOffset = (idx + 1 < sortedRecords.count) ? sortedRecords[idx + 1].localOffset : cdOffset
            guard record.localOffset + 30 <= nextOffset else { return false }

            let isRenamed = renamedMap[record.cdIndex] != nil
            let newNameBytes = renamedMap[record.cdIndex] ?? record.nameBytes
            let needsLFHRead = isRenamed || (anyLengthMayChange && idx >= firstRenamedSortedIdx)

            let lfh: Data
            let lfhNameLen: Int
            let lfhExtraLen: Int
            let payloadStart: UInt64

            if needsLFHRead {
                guard (try? readHandle.seek(toOffset: record.localOffset)) != nil,
                      let readLFH = try? readHandle.read(upToCount: 30),
                      readLFH.count == 30,
                      readUInt32LE(readLFH, at: 0) == localHeaderSignature
                else { return false }
                lfh = readLFH
                lfhNameLen = Int(readUInt16LE(lfh, at: 26))
                lfhExtraLen = Int(readUInt16LE(lfh, at: 28))
                payloadStart = record.localOffset + 30 + UInt64(lfhNameLen) + UInt64(lfhExtraLen)
                guard payloadStart <= nextOffset else { return false }

                if isRenamed, lfhExtraLen > 0 {
                    guard (try? readHandle.seek(toOffset: record.localOffset + 30 + UInt64(lfhNameLen))) != nil,
                          let lfhExtra = try? readHandle.read(upToCount: lfhExtraLen),
                          lfhExtra.count == lfhExtraLen,
                          !hasExtraHeader(infoZipUnicodePathHeaderID, in: lfhExtra),
                          !hasExtraHeader(zip64ExtraHeaderID, in: lfhExtra)
                    else { return false }
                }
            } else {
                lfh = Data()
                lfhNameLen = record.nameBytes.count
                lfhExtraLen = 0
                payloadStart = record.localOffset + 30 + UInt64(lfhNameLen)
            }

            planned.append(PlannedEntry(
                cdIndex: record.cdIndex,
                cdFlags: record.flags,
                cdFixedPrefix: record.fixedHeader,
                cdNameBytes: record.nameBytes,
                cdExtraBytes: record.extraBytes,
                cdCommentBytes: record.commentBytes,
                oldLocalOffset: record.localOffset,
                lfhFixedHeader: lfh,
                lfhOldNameLen: lfhNameLen,
                lfhExtraLen: lfhExtraLen,
                payloadStart: payloadStart,
                payloadEnd: nextOffset,
                isRenamed: isRenamed,
                newNameBytes: newNameBytes
            ))
        }

        // 5. Precompute new local offsets, Central Directory offset, and Central Directory size.
        var runningDelta: Int64 = 0
        var allSameLength = true
        var firstModifiedLocalIndex: Int?

        for idx in 0..<planned.count {
            let newOffsetSigned = Int64(planned[idx].oldLocalOffset) + runningDelta
            guard newOffsetSigned >= 0, newOffsetSigned <= Int64(UInt32.max) else { return false }
            planned[idx].newLocalOffset = UInt64(newOffsetSigned)

            if planned[idx].isRenamed {
                if firstModifiedLocalIndex == nil {
                    firstModifiedLocalIndex = idx
                }
                let lfhDelta = Int64(planned[idx].newNameBytes.count) - Int64(planned[idx].lfhOldNameLen)
                if lfhDelta != 0 || planned[idx].newNameBytes.count != planned[idx].cdNameBytes.count {
                    allSameLength = false
                }
                runningDelta += lfhDelta
            }
        }

        guard let startIndex = firstModifiedLocalIndex else { return false }

        let newCDOffsetSigned = Int64(cdOffset) + runningDelta
        guard newCDOffsetSigned >= 0, newCDOffsetSigned <= Int64(UInt32.max) else { return false }
        let newCDOffset = UInt64(newCDOffsetSigned)

        // Build new Central Directory buffer in original CD order.
        let plannedByCDIndex = planned.sorted { $0.cdIndex < $1.cdIndex }
        var newCDData = Data()
        newCDData.reserveCapacity(Int(cdSize) + 256)

        for entry in plannedByCDIndex {
            var header = entry.cdFixedPrefix
            if entry.isRenamed {
                let updatedFlags = entry.cdFlags | 0x0800 // UTF-8 filename flag
                writeUInt16LE(updatedFlags, into: &header, at: 8)
                writeUInt16LE(UInt16(entry.newNameBytes.count), into: &header, at: 28)
            }
            writeUInt32LE(UInt32(entry.newLocalOffset), into: &header, at: 42)
            newCDData.append(header)
            newCDData.append(entry.isRenamed ? entry.newNameBytes : entry.cdNameBytes)
            newCDData.append(entry.cdExtraBytes)
            newCDData.append(entry.cdCommentBytes)
        }

        guard UInt64(newCDData.count) <= UInt64(UInt32.max),
              UInt64(newCDData.count) <= maxCentralDirBytes
        else { return false }

        var newEOCD = eocdBytes
        writeUInt32LE(UInt32(newCDData.count), into: &newEOCD, at: 12)
        writeUInt32LE(UInt32(newCDOffset), into: &newEOCD, at: 16)

        // 6. Commit rewrite to the APFS-cloned `tempArchiveURL`.
        let writeHandle = try FileHandle(forUpdating: tempArchiveURL)
        defer { try? writeHandle.close() }

        if allSameLength {
            // Fast O(renamed + CD) in-place update: zero payload bytes moved!
            for entry in planned where entry.isRenamed {
                var lfh = entry.lfhFixedHeader
                let updatedFlags = readUInt16LE(lfh, at: 6) | 0x0800
                writeUInt16LE(updatedFlags, into: &lfh, at: 6)
                try writeHandle.seek(toOffset: entry.oldLocalOffset)
                try writeHandle.write(contentsOf: lfh)
                try writeHandle.write(contentsOf: entry.newNameBytes)
            }
            try writeHandle.seek(toOffset: newCDOffset)
            try writeHandle.write(contentsOf: newCDData)
            try writeHandle.write(contentsOf: newEOCD)
            return true
        }

        // Length-changing tail rewrite: preserve untouched prefix before `startIndex` on APFS clone,
        // stream remaining entries + payloads verbatim from `sourceArchiveURL`, then append CD + EOCD.
        try writeHandle.seek(toOffset: planned[startIndex].oldLocalOffset)

        for idx in startIndex..<planned.count {
            try Task.checkCancellation()
            let entry = planned[idx]

            if entry.isRenamed {
                var lfh = entry.lfhFixedHeader
                let updatedFlags = readUInt16LE(lfh, at: 6) | 0x0800
                writeUInt16LE(updatedFlags, into: &lfh, at: 6)
                writeUInt16LE(UInt16(entry.newNameBytes.count), into: &lfh, at: 26)
                try writeHandle.write(contentsOf: lfh)
                try writeHandle.write(contentsOf: entry.newNameBytes)

                // Copy LFH extra field + compressed payload + optional data descriptor verbatim.
                let tailCopyStart = entry.oldLocalOffset + 30 + UInt64(entry.lfhOldNameLen)
                try copyRange(
                    from: readHandle,
                    startOffset: tailCopyStart,
                    length: entry.payloadEnd - tailCopyStart,
                    to: writeHandle
                )
            } else {
                // Copy entire untouched entry (LFH + name + extra + payload + descriptor) verbatim.
                try copyRange(
                    from: readHandle,
                    startOffset: entry.oldLocalOffset,
                    length: entry.payloadEnd - entry.oldLocalOffset,
                    to: writeHandle
                )
            }
        }

        try writeHandle.write(contentsOf: newCDData)
        try writeHandle.write(contentsOf: newEOCD)

        let finalSize = newCDOffset + UInt64(newCDData.count) + UInt64(newEOCD.count)
        try writeHandle.truncate(atOffset: finalSize)
        return true
    }

    private static func copyRange(
        from source: FileHandle,
        startOffset: UInt64,
        length: UInt64,
        to destination: FileHandle
    ) throws {
        guard length > 0 else { return }
        try source.seek(toOffset: startOffset)
        var remaining = length
        while remaining > 0 {
            let chunkCount = Int(min(remaining, UInt64(streamCopyChunkBytes)))
            guard let chunk = try source.read(upToCount: chunkCount), !chunk.isEmpty else {
                throw CocoaError(.fileReadUnknown)
            }
            try destination.write(contentsOf: chunk)
            remaining -= UInt64(chunk.count)
        }
    }

    private static func hasExtraHeader(_ targetID: UInt16, in extra: Data) -> Bool {
        var offset = 0
        while offset + 4 <= extra.count {
            let headerID = readUInt16LE(extra, at: offset)
            let fieldSize = Int(readUInt16LE(extra, at: offset + 2))
            let next = offset + 4 + fieldSize
            guard next <= extra.count else { break }
            if headerID == targetID { return true }
            offset = next
        }
        return false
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

    private static func writeUInt16LE(_ value: UInt16, into data: inout Data, at offset: Int) {
        data[offset] = UInt8(truncatingIfNeeded: value)
        data[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
    }

    private static func writeUInt32LE(_ value: UInt32, into data: inout Data, at offset: Int) {
        data[offset] = UInt8(truncatingIfNeeded: value)
        data[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
        data[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
        data[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
    }
}
