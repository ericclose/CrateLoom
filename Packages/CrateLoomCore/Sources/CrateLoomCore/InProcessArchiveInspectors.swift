import Foundation

/// Pure-Swift in-process POSIX/ustar/GNU/PAX `.tar` reader for sandbox-safe Quick Look previews.
/// Seeks past file payloads without loading them into memory.
enum InProcessTarReader {
    private static let blockSize = 512
    private static let maxMetadataPayloadBytes = 1024 * 1024 // 1 MB safety cap for PAX / GNU LongName
    private static let maxScannedEntries = 500_000

    static func readContents(at url: URL) -> ArchiveContents? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd() else { return nil }
        guard fileSize >= UInt64(blockSize) else {
            return fileSize == 0
                ? ArchiveContents(url: url, format: .tar, filenameEncoding: .automatic, rootEntries: [])
                : nil
        }
        guard (try? handle.seek(toOffset: 0)) != nil else { return nil }

        var offset: UInt64 = 0
        var flatEntries: [ArchiveEntry] = []
        var pendingLongName: String?
        var pendingPaxPath: String?
        var pendingPaxSize: UInt64?
        var sawValidHeader = false
        var sawZeroBlock = false
        var scannedCount = 0

        while offset + UInt64(blockSize) <= fileSize, scannedCount < maxScannedEntries {
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let header = try? handle.read(upToCount: blockSize),
                  header.count == blockSize
            else {
                break
            }
            offset += UInt64(blockSize)

            if isAllZero(header) {
                // End-of-archive marker (standard TAR ends with two 512-byte zero blocks).
                sawZeroBlock = true
                break
            }

            guard verifyChecksum(header) else {
                // If we haven't seen any valid TAR header, this isn't a valid TAR file.
                return sawValidHeader
                    ? ArchiveContents(url: url, format: .tar, filenameEncoding: .automatic, rootEntries: EntryTreeBuilder.build(from: flatEntries))
                    : nil
            }
            sawValidHeader = true
            scannedCount += 1

            guard let headerSize = parseSize(header, range: 124..<136) else { return nil }
            let typeflag = header[156]
            let mtime = parseSize(header, range: 136..<148).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }

            // Handle metadata extension headers first.
            if typeflag == 0x4C { // 'L' — GNU LongName
                if headerSize <= UInt64(maxMetadataPayloadBytes),
                   let payload = readPayload(from: handle, at: offset, length: Int(headerSize))
                {
                    let trimmed = trimTrailingNULs(payload)
                    let decoded = String(data: trimmed, encoding: .utf8)
                        ?? String(data: trimmed, encoding: .isoLatin1)
                        ?? ""
                    if !decoded.isEmpty {
                        pendingLongName = decoded
                    }
                }
                guard let nextOffset = advancePastPayload(from: offset, payloadSize: headerSize, fileSize: fileSize) else {
                    break
                }
                offset = nextOffset
                continue
            }

            if typeflag == 0x78 { // 'x' — PAX Extended Header for next entry
                if headerSize <= UInt64(maxMetadataPayloadBytes),
                   let payload = readPayload(from: handle, at: offset, length: Int(headerSize))
                {
                    let pax = parsePaxRecords(payload)
                    if let paxPath = pax["path"], !paxPath.isEmpty {
                        pendingPaxPath = paxPath
                    }
                    if let paxSizeString = pax["size"], let paxSize = UInt64(paxSizeString) {
                        pendingPaxSize = paxSize
                    }
                }
                guard let nextOffset = advancePastPayload(from: offset, payloadSize: headerSize, fileSize: fileSize) else {
                    break
                }
                offset = nextOffset
                continue
            }

            if typeflag == 0x67 || typeflag == 0x4B || typeflag == 0x56 { // 'g' PAX global, 'K' GNU LongLink, 'V' volume
                guard let nextOffset = advancePastPayload(from: offset, payloadSize: headerSize, fileSize: fileSize) else {
                    break
                }
                offset = nextOffset
                continue
            }

            let effectiveSize = pendingPaxSize ?? headerSize
            let rawPath: String
            if let paxPath = pendingPaxPath {
                rawPath = paxPath
            } else if let longName = pendingLongName {
                rawPath = longName
            } else {
                let name = readCString(header, range: 0..<100)
                // Only POSIX ustar ("ustar\0") stores a path prefix at 345..<500; GNU tar ("ustar ") uses those bytes for atime/ctime/sparse.
                let prefix = isPosixUstar(header) ? readCString(header, range: 345..<500) : ""
                rawPath = prefix.isEmpty ? name : "\(prefix)/\(name)"
            }

            pendingLongName = nil
            pendingPaxPath = nil
            pendingPaxSize = nil

            let isDirectory = (typeflag == 0x35) || rawPath.hasSuffix("/") // '5' == directory
            let cleanPath = normalizeTarPath(rawPath)

            if !cleanPath.isEmpty {
                let name = (cleanPath as NSString).lastPathComponent
                flatEntries.append(
                    ArchiveEntry(
                        path: cleanPath,
                        name: name,
                        isDirectory: isDirectory,
                        uncompressedSize: isDirectory ? 0 : effectiveSize,
                        compressedSize: nil,
                        modifiedDate: mtime,
                        isEncrypted: false
                    )
                )
            }

            // Advance past payload data (using effectiveSize in case PAX overrode an 8GB+ size).
            let skipSize = isDirectory ? 0 : effectiveSize
            guard let nextOffset = advancePastPayload(from: offset, payloadSize: skipSize, fileSize: fileSize) else {
                break
            }
            offset = nextOffset
        }

        guard sawValidHeader || (sawZeroBlock && fileSize % UInt64(blockSize) == 0) else {
            return nil
        }
        let tree = EntryTreeBuilder.build(from: flatEntries)
        return ArchiveContents(
            url: url,
            format: .tar,
            filenameEncoding: .automatic,
            rootEntries: tree
        )
    }

    private static let posixUstarMagic: [UInt8] = [0x75, 0x73, 0x74, 0x61, 0x72, 0x00] // "ustar\0"

    private static func isPosixUstar(_ header: Data) -> Bool {
        guard header.count >= 263 else { return false }
        for idx in 0..<posixUstarMagic.count where header[257 + idx] != posixUstarMagic[idx] {
            return false
        }
        return true
    }

    private static func isAllZero(_ data: Data) -> Bool {
        data.allSatisfy { $0 == 0 }
    }

    private static func verifyChecksum(_ header: Data) -> Bool {
        guard let expected = parseOctal(header, range: 148..<156, requireDigit: true) else { return false }
        var unsignedSum: UInt64 = 0
        var signedSum: Int64 = 0
        for idx in 0..<blockSize {
            let byte: UInt8 = (idx >= 148 && idx < 156) ? 0x20 : header[idx]
            unsignedSum += UInt64(byte)
            signedSum += Int64(Int8(bitPattern: byte))
        }
        if unsignedSum == expected {
            return true
        }
        return signedSum >= 0 && UInt64(signedSum) == expected
    }

    /// Parses a 12-byte TAR size/mtime field supporting both ASCII octal and GNU base-256 binary encoding.
    static func parseSize(_ data: Data, range: Range<Int>) -> UInt64? {
        guard range.lowerBound >= 0, range.upperBound <= data.count, !range.isEmpty else {
            return nil
        }
        let firstByte = data[range.lowerBound]
        if (firstByte & 0x80) != 0 {
            // Base-256 big-endian encoding. Negative two's complement (0xFF) is invalid for size.
            guard (firstByte & 0x40) == 0 else { return nil }
            var value = UInt64(firstByte & 0x7F)
            for idx in (range.lowerBound + 1)..<range.upperBound {
                if value > (UInt64.max >> 8) { return nil }
                value = (value << 8) | UInt64(data[idx])
            }
            return value
        }
        return parseOctal(data, range: range)
    }

    private static func parseOctal(_ data: Data, range: Range<Int>, requireDigit: Bool = false) -> UInt64? {
        var value: UInt64 = 0
        var sawDigit = false
        for idx in range {
            let byte = data[idx]
            if byte == 0 || byte == 0x20 { // NUL or space
                if sawDigit { break }
                continue
            }
            guard byte >= 0x30 && byte <= 0x37 else { return nil } // '0'...'7'
            sawDigit = true
            let (shifted, overflow) = value.multipliedReportingOverflow(by: 8)
            if overflow { return nil }
            value = shifted + UInt64(byte - 0x30)
        }
        if requireDigit && !sawDigit {
            return nil
        }
        return sawDigit ? value : 0
    }

    private static func readCString(_ data: Data, range: Range<Int>) -> String {
        let slice = data.subdata(in: range)
        let end = slice.firstIndex(of: 0) ?? slice.endIndex
        let bytes = slice[slice.startIndex..<end]
        return String(data: bytes, encoding: .utf8)
            ?? String(data: bytes, encoding: .isoLatin1)
            ?? ""
    }

    private static func trimTrailingNULs(_ data: Data) -> Data {
        var end = data.count
        while end > 0 && data[end - 1] == 0 {
            end -= 1
        }
        return data.subdata(in: 0..<end)
    }

    private static func readPayload(from handle: FileHandle, at offset: UInt64, length: Int) -> Data? {
        guard length > 0 else { return Data() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.read(upToCount: length),
              data.count == length
        else {
            return nil
        }
        return data
    }

    private static func advancePastPayload(from offset: UInt64, payloadSize: UInt64, fileSize: UInt64) -> UInt64? {
        guard payloadSize > 0 else { return offset }
        let remainder = payloadSize % UInt64(blockSize)
        let padding = remainder == 0 ? 0 : (UInt64(blockSize) - remainder)
        let (padded, overflow1) = payloadSize.addingReportingOverflow(padding)
        guard !overflow1 else { return nil }
        let (next, overflow2) = offset.addingReportingOverflow(padded)
        guard !overflow2, next <= fileSize else { return nil }
        return next
    }

    /// Parses PAX extended header records of the form `<length> <key>=<value>\n`.
    static func parsePaxRecords(_ data: Data) -> [String: String] {
        let bytes = Data(data) // Ensure 0-based indexing for sliced Data
        var result: [String: String] = [:]
        var cursor = 0
        while cursor < bytes.count {
            guard let spaceIdx = bytes[cursor...].firstIndex(of: 0x20) else { break } // ' '
            let prefixBytes = spaceIdx - cursor + 1
            guard let lengthStr = String(data: bytes[cursor..<spaceIdx], encoding: .ascii),
                  let recordLength = Int(lengthStr),
                  recordLength > prefixBytes,
                  recordLength <= bytes.count - cursor
            else {
                break
            }

            let contentStart = spaceIdx + 1
            var contentEnd = cursor + recordLength
            if contentEnd > contentStart && bytes[contentEnd - 1] == 0x0A { // trailing '\n'
                contentEnd -= 1
            }

            if contentStart < contentEnd,
               let eqIdx = bytes[contentStart..<contentEnd].firstIndex(of: 0x3D) // '='
            {
                if let key = String(data: bytes[contentStart..<eqIdx], encoding: .utf8),
                   let value = String(data: bytes[(eqIdx + 1)..<contentEnd], encoding: .utf8)
                {
                    result[key] = value
                }
            }

            cursor += recordLength
        }
        return result
    }

    private static func normalizeTarPath(_ rawPath: String) -> String {
        var path = rawPath.replacingOccurrences(of: "\\", with: "/")
        while true {
            if path.hasPrefix("./") {
                path = String(path.dropFirst(2))
            } else if path.hasPrefix("/") {
                path = String(path.dropFirst())
            } else {
                break
            }
        }
        while path.hasSuffix("/") {
            path = String(path.dropLast())
        }
        if path == "." {
            return ""
        }
        return path
    }
}

/// Pure-Swift in-process `.7z` signature and next-header inspector that detects
/// Header Encryption (`kEncodedHeader` with the `7zAES` codec) without spawning `7zz`.
enum InProcessSevenZipInspector {
    private static let signature: [UInt8] = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]
    private static let sevenZipAESCodecID: [UInt8] = [0x06, 0xF1, 0x07, 0x01]
    private static let maxNextHeaderBytes: UInt64 = 16 * 1024 * 1024

    // 7z Property IDs
    private static let kEnd: UInt8 = 0x00
    private static let kHeader: UInt8 = 0x01
    private static let kPackInfo: UInt8 = 0x06
    private static let kUnpackInfo: UInt8 = 0x07
    private static let kSubStreamsInfo: UInt8 = 0x08
    private static let kSize: UInt8 = 0x09
    private static let kCRC: UInt8 = 0x0A
    private static let kFolder: UInt8 = 0x0B
    private static let kEncodedHeader: UInt8 = 0x17

    static func isHeaderEncrypted(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize >= 32 else { return false }
        guard (try? handle.seek(toOffset: 0)) != nil,
              let startHeader = try? handle.read(upToCount: 32),
              startHeader.count == 32
        else {
            return false
        }

        // Verify 6-byte 7z magic signature.
        for idx in 0..<signature.count where startHeader[idx] != signature[idx] {
            return false
        }

        let nextHeaderOffset = readUInt64LE(startHeader, at: 12)
        let nextHeaderSize = readUInt64LE(startHeader, at: 20)
        guard nextHeaderSize > 0, nextHeaderSize <= maxNextHeaderBytes else { return false }

        let (absOffset, overflow1) = UInt64(32).addingReportingOverflow(nextHeaderOffset)
        guard !overflow1 else { return false }
        let (endOffset, overflow2) = absOffset.addingReportingOverflow(nextHeaderSize)
        guard !overflow2, endOffset <= fileSize else { return false }

        guard (try? handle.seek(toOffset: absOffset)) != nil,
              let nextHeader = try? handle.read(upToCount: Int(nextHeaderSize)),
              nextHeader.count == Int(nextHeaderSize)
        else {
            return false
        }

        return inspectNextHeader(nextHeader)
    }

    static func inspectNextHeader(_ data: Data) -> Bool {
        var reader = ByteReader(data: data)
        guard let rootID = reader.readByte() else { return false }
        if rootID == kHeader {
            return false
        }
        guard rootID == kEncodedHeader else { return false }

        // Parse StreamsInfo inside kEncodedHeader to check whether any folder uses 7zAES.
        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                return false
            case kPackInfo:
                guard skipPackInfo(&reader) else { return false }
            case kUnpackInfo:
                return unpackInfoUsesAES(&reader)
            case kSubStreamsInfo:
                return false
            default:
                return false
            }
        }
        return false
    }

    private static func skipPackInfo(_ reader: inout ByteReader) -> Bool {
        guard reader.readSevenZipNumber() != nil, // PackPos
              let numPackStreams = reader.readSevenZipNumber()
        else {
            return false
        }
        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                return true
            case kSize:
                guard numPackStreams <= 100_000 else { return false }
                for _ in 0..<numPackStreams {
                    guard reader.readSevenZipNumber() != nil else { return false }
                }
            case kCRC:
                guard skipDigests(&reader, count: numPackStreams) else { return false }
            default:
                return false
            }
        }
        return false
    }

    private static func skipDigests(_ reader: inout ByteReader, count: UInt64) -> Bool {
        guard count <= 100_000, let allAreDefined = reader.readByte() else { return false }
        let definedCount: UInt64
        if allAreDefined != 0 {
            definedCount = count
        } else {
            let bitfieldBytes = Int((count + 7) / 8)
            guard let bits = reader.readBytes(bitfieldBytes) else { return false }
            var defined: UInt64 = 0
            for idx in 0..<Int(count) {
                let mask: UInt8 = 0x80 >> (idx % 8)
                if (bits[idx / 8] & mask) != 0 {
                    defined += 1
                }
            }
            definedCount = defined
        }
        return reader.skip(Int(definedCount * 4))
    }

    private static func unpackInfoUsesAES(_ reader: inout ByteReader) -> Bool {
        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                return false
            case kFolder:
                guard let numFolders = reader.readSevenZipNumber(),
                      numFolders <= 10_000,
                      let external = reader.readByte(),
                      external == 0
                else {
                    return false
                }

                for _ in 0..<numFolders {
                    guard let numCoders = reader.readSevenZipNumber(), numCoders <= 64 else {
                        return false
                    }
                    var totalInStreams: UInt64 = 0
                    var totalOutStreams: UInt64 = 0

                    for _ in 0..<numCoders {
                        guard let flags = reader.readByte() else { return false }
                        let codecIDSize = Int(flags & 0x0F)
                        let isComplex = (flags & 0x10) != 0
                        let hasAttributes = (flags & 0x20) != 0

                        guard let codecID = reader.readBytes(codecIDSize) else { return false }
                        if codecID == sevenZipAESCodecID {
                            return true
                        }

                        if isComplex {
                            guard let inStreams = reader.readSevenZipNumber(),
                                  let outStreams = reader.readSevenZipNumber(),
                                  inStreams <= 10_000,
                                  outStreams <= 10_000
                            else {
                                return false
                            }
                            let (nextIn, overflowIn) = totalInStreams.addingReportingOverflow(inStreams)
                            let (nextOut, overflowOut) = totalOutStreams.addingReportingOverflow(outStreams)
                            guard !overflowIn, !overflowOut, nextIn <= 10_000, nextOut <= 10_000 else {
                                return false
                            }
                            totalInStreams = nextIn
                            totalOutStreams = nextOut
                        } else {
                            let (nextIn, overflowIn) = totalInStreams.addingReportingOverflow(1)
                            let (nextOut, overflowOut) = totalOutStreams.addingReportingOverflow(1)
                            guard !overflowIn, !overflowOut, nextIn <= 10_000, nextOut <= 10_000 else {
                                return false
                            }
                            totalInStreams = nextIn
                            totalOutStreams = nextOut
                        }

                        if hasAttributes {
                            guard let propSize = reader.readSevenZipNumber(),
                                  propSize <= 1024 * 1024,
                                  reader.skip(Int(propSize))
                            else {
                                return false
                            }
                        }
                    }

                    let bindPairs = totalOutStreams > 0 ? (totalOutStreams - 1) : 0
                    let (bindNumbers, bindOverflow) = bindPairs.multipliedReportingOverflow(by: 2)
                    guard !bindOverflow, bindNumbers <= 20_000 else { return false }
                    for _ in 0..<bindNumbers {
                        guard reader.readSevenZipNumber() != nil else { return false }
                    }
                    if totalInStreams > bindPairs + 1 {
                        let packedCount = totalInStreams - bindPairs
                        guard packedCount <= 10_000 else { return false }
                        for _ in 0..<packedCount {
                            guard reader.readSevenZipNumber() != nil else { return false }
                        }
                    }
                }
                return false
            default:
                return false
            }
        }
        return false
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        var result: UInt64 = 0
        for idx in 0..<8 {
            result |= UInt64(data[offset + idx]) << (8 * idx)
        }
        return result
    }

    private struct ByteReader {
        let data: Data
        var offset = 0

        init(data: Data) {
            self.data = Data(data) // Ensure 0-based indexing for sliced Data
        }

        mutating func readByte() -> UInt8? {
            guard offset < data.count else { return nil }
            let byte = data[offset]
            offset += 1
            return byte
        }

        mutating func readBytes(_ count: Int) -> [UInt8]? {
            guard count >= 0, offset + count <= data.count else { return nil }
            let slice = Array(data[offset..<(offset + count)])
            offset += count
            return slice
        }

        mutating func skip(_ count: Int) -> Bool {
            guard count >= 0, offset + count <= data.count else { return false }
            offset += count
            return true
        }

        /// Decodes a 7z variable-length `NUMBER` (1 to 9 bytes).
        mutating func readSevenZipNumber() -> UInt64? {
            guard let firstByte = readByte() else { return nil }
            var mask: UInt8 = 0x80
            var value: UInt64 = 0
            for idx in 0..<8 {
                if (firstByte & mask) == 0 {
                    let highPart = UInt64(firstByte & (mask - 1)) << (8 * idx)
                    return value | highPart
                }
                guard let nextByte = readByte() else { return nil }
                value |= UInt64(nextByte) << (8 * idx)
                mask >>= 1
            }
            return value
        }
    }
}
