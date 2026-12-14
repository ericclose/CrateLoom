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
    static func apply(
        encoding: FilenameEncoding,
        to entries: [ArchiveEntry],
        zipURL: URL
    ) -> [ArchiveEntry] {
        guard !entries.isEmpty,
              let rawNames = readCentralDirectoryNames(at: zipURL)
        else {
            return entries
        }

        // Filter out empty-after-normalization names (e.g. "./") to stay aligned with SevenZipListingParser.
        let decodedPaths = rawNames.compactMap { rawBytes -> String? in
            guard let decoded = decode(rawBytes, using: encoding) else { return nil }
            let normalized = SevenZipListingParser.normalizePath(decoded)
            return normalized.isEmpty ? nil : normalized
        }

        guard decodedPaths.count == entries.count else {
            return entries
        }

        return zip(entries, decodedPaths).map { entry, path in
            entry.replacingPath(path)
        }
    }

    private static func decode(_ bytes: Data, using encoding: FilenameEncoding) -> String? {
        switch encoding {
        case .automatic:
            return String(data: bytes, encoding: .utf8) ?? decodeCF(bytes, encoding: .GB_18030_2000)
        case .utf8:
            return String(data: bytes, encoding: .utf8) ?? String(decoding: bytes, as: UTF8.self)
        case .gb18030:
            return decodeCF(bytes, encoding: .GB_18030_2000) ?? String(data: bytes, encoding: .utf8)
        case .shiftJIS:
            return decodeCF(bytes, encoding: .shiftJIS) ?? String(data: bytes, encoding: .utf8)
        }
    }

    private static func decodeCF(_ data: Data, encoding: CFStringEncodings) -> String? {
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: nsEncoding))
    }

    private static func readCentralDirectoryNames(at url: URL) -> [Data]? {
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

        guard let eocdIndex = findEOCD(in: tailData) else { return nil }
        let entryCount = Int(readLE16(tailData, at: eocdIndex + 10))
        let cdSize = UInt64(readLE32(tailData, at: eocdIndex + 12))
        let cdOffset = UInt64(readLE32(tailData, at: eocdIndex + 16))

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

        var results: [Data] = []
        results.reserveCapacity(entryCount)
        var cursor = 0

        while cursor + 46 <= cdData.count {
            guard readLE32(cdData, at: cursor) == 0x0201_4B50 else { break }
            let nameLen = Int(readLE16(cdData, at: cursor + 28))
            let extraLen = Int(readLE16(cdData, at: cursor + 30))
            let commentLen = Int(readLE16(cdData, at: cursor + 32))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= cdData.count else { break }

            results.append(cdData.subdata(in: nameStart..<nameEnd))
            cursor = nameEnd + extraLen + commentLen
        }

        return results
    }

    private static func findEOCD(in data: Data) -> Int? {
        var i = data.count - 22
        while i >= 0 {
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
