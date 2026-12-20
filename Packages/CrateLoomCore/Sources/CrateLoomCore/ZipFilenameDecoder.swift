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
              let rawNames = InProcessZipReader.readCentralDirectoryRawNames(at: zipURL)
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

    static func decode(_ bytes: Data, using encoding: FilenameEncoding) -> String? {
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
}
