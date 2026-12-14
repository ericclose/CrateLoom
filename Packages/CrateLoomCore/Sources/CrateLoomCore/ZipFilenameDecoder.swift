import Foundation

public enum FilenameEncoding: String, Sendable, Equatable, CaseIterable, Identifiable {
    case automatic
    case utf8
    case gb18030
    case shiftJIS

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic:
            return "Auto (UTF-8 / GB18030)"
        case .utf8:
            return "UTF-8"
        case .gb18030:
            return "GB18030"
        case .shiftJIS:
            return "Shift-JIS"
        }
    }
}

enum ZipFilenameDecoder {
    private struct RawHeaderName {
        let bytes: Data
        let isUTF8FlagSet: Bool
    }

    static func apply(
        encoding: FilenameEncoding,
        to entries: [ArchiveEntry],
        zipURL: URL
    ) -> [ArchiveEntry] {
        guard !entries.isEmpty,
              let rawNames = readCentralDirectoryNames(at: zipURL),
              rawNames.count == entries.count
        else {
            return entries
        }

        return zip(entries, rawNames).map { entry, raw in
            guard let decodedRaw = decode(raw, using: encoding) else {
                return entry
            }
            let normalized = SevenZipListingParser.normalizePath(decodedRaw)
            guard !normalized.isEmpty else {
                return entry
            }
            let name = (normalized as NSString).lastPathComponent
            return ArchiveEntry(
                path: normalized,
                name: name,
                isDirectory: entry.isDirectory,
                uncompressedSize: entry.uncompressedSize,
                compressedSize: entry.compressedSize,
                modifiedDate: entry.modifiedDate
            )
        }
    }

    private static func decode(_ raw: RawHeaderName, using encoding: FilenameEncoding) -> String? {
        switch encoding {
        case .automatic:
            if raw.isUTF8FlagSet, let utf8 = String(data: raw.bytes, encoding: .utf8) {
                return utf8
            }
            if let utf8 = String(data: raw.bytes, encoding: .utf8) {
                return utf8
            }
            return decodeCF(raw.bytes, encoding: .GB_18030_2000)
        case .utf8:
            return String(data: raw.bytes, encoding: .utf8) ?? String(decoding: raw.bytes, as: UTF8.self)
        case .gb18030:
            return decodeCF(raw.bytes, encoding: .GB_18030_2000) ?? String(data: raw.bytes, encoding: .utf8)
        case .shiftJIS:
            return decodeCF(raw.bytes, encoding: .shiftJIS) ?? String(data: raw.bytes, encoding: .utf8)
        }
    }

    private static func decodeCF(_ data: Data, encoding: CFStringEncodings) -> String? {
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: nsEncoding))
    }

    private static func readCentralDirectoryNames(at url: URL) -> [RawHeaderName]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize >= 22 else { return nil }
        let tailLength = min(fileSize, 65_557)
        let tailOffset = fileSize - tailLength
        do {
            try handle.seek(toOffset: tailOffset)
        } catch {
            return nil
        }
        guard let tailData = try? handle.read(upToCount: Int(tailLength)), tailData.count >= 22 else {
            return nil
        }

        // Locate End of Central Directory record (0x06054b50) searching backwards
        guard let eocdIndex = findEOCD(in: tailData) else { return nil }
        let entryCount = Int(readLE16(tailData, at: eocdIndex + 10))
        let cdSize = UInt64(readLE32(tailData, at: eocdIndex + 12))
        let cdOffset = UInt64(readLE32(tailData, at: eocdIndex + 16))

        // Bail out gracefully for ZIP64 sentinel values (fallback to 7zz listing)
        guard entryCount != 0xFFFF, cdSize != 0xFFFF_FFFF, cdOffset != 0xFFFF_FFFF else {
            return nil
        }
        guard cdOffset + cdSize <= fileSize else { return nil }

        do {
            try handle.seek(toOffset: cdOffset)
        } catch {
            return nil
        }
        guard let cdData = try? handle.read(upToCount: Int(cdSize)), cdData.count == Int(cdSize) else {
            return nil
        }

        var results: [RawHeaderName] = []
        results.reserveCapacity(entryCount)
        var cursor = 0

        while cursor + 46 <= cdData.count {
            guard readLE32(cdData, at: cursor) == 0x0201_4B50 else { break }
            let flags = readLE16(cdData, at: cursor + 8)
            let nameLen = Int(readLE16(cdData, at: cursor + 28))
            let extraLen = Int(readLE16(cdData, at: cursor + 30))
            let commentLen = Int(readLE16(cdData, at: cursor + 32))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= cdData.count else { break }

            let nameBytes = cdData.subdata(in: nameStart..<nameEnd)
            results.append(RawHeaderName(bytes: nameBytes, isUTF8FlagSet: (flags & 0x0800) != 0))
            cursor = nameEnd + extraLen + commentLen
        }

        return results
    }

    private static func findEOCD(in data: Data) -> Int? {
        let minIndex = 0
        var i = data.count - 22
        while i >= minIndex {
            if readLE32(data, at: i) == 0x0605_4B50 {
                let commentLen = Int(readLE16(data, at: i + 20))
                if i + 22 + commentLen == data.count {
                    return i
                }
            }
            i -= 1
        }
        return nil
    }

    private static func readLE16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
