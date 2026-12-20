import Foundation

/// Outcome of pure-Swift in-process RAR4 / RAR5 Archive inspection.
enum InProcessRarInspectionResult {
    case loaded(ArchiveContents)
    case headerEncrypted
    case unrecognized
}

/// Pure-Swift in-process RAR4 and RAR5 header inspector using `FileHandle.seek` (O(entries) I/O).
/// Lists Entries and detects Header Encryption without spawning `7zz`.
enum InProcessRarReader {
    private static let rar5Magic: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]
    private static let rar4Magic: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]
    private static let maxHeaderBytes: UInt64 = 4 * 1024 * 1024 // 4 MB safety cap
    private static let maxScannedBlocks = 500_000

    static func inspect(at url: URL) -> InProcessRarInspectionResult {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unrecognized }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize >= 8 else { return .unrecognized }
        guard (try? handle.seek(toOffset: 0)) != nil,
              let magic = try? handle.read(upToCount: 8),
              magic.count == 8
        else {
            return .unrecognized
        }

        if Array(magic) == rar5Magic {
            return inspectRar5(handle: handle, url: url, fileSize: fileSize)
        }
        if Array(magic[0..<7]) == rar4Magic {
            return inspectRar4(handle: handle, url: url, fileSize: fileSize)
        }
        return .unrecognized
    }

    // MARK: - RAR5

    private static func inspectRar5(
        handle: FileHandle,
        url: URL,
        fileSize: UInt64
    ) -> InProcessRarInspectionResult {
        var offset: UInt64 = 8
        var flatEntries: [ArchiveEntry] = []
        var sawMainOrFileHeader = false
        var scannedBlocks = 0

        while offset + 6 <= fileSize, scannedBlocks < maxScannedBlocks {
            scannedBlocks += 1
            // Read CRC32 (4 bytes) + up to 10 bytes for HeaderSize vint.
            let prefixLen = Int(min(14, fileSize - offset))
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let prefix = try? handle.read(upToCount: prefixLen),
                  prefix.count >= 5
            else {
                break
            }

            var prefixReader = VIntReader(data: prefix, offset: 4)
            guard let headerSize = prefixReader.readVInt(),
                  headerSize > 0,
                  headerSize <= maxHeaderBytes
            else {
                break
            }

            let headerBodyStart = offset + UInt64(prefixReader.offset)
            let (afterHeader, overflow1) = headerBodyStart.addingReportingOverflow(headerSize)
            guard !overflow1, afterHeader <= fileSize else { break }

            guard (try? handle.seek(toOffset: headerBodyStart)) != nil,
                  let body = try? handle.read(upToCount: Int(headerSize)),
                  body.count == Int(headerSize)
            else {
                break
            }

            var reader = VIntReader(data: body)
            guard let headerType = reader.readVInt(),
                  let headerFlags = reader.readVInt()
            else {
                break
            }

            var extraAreaSize: UInt64 = 0
            if (headerFlags & 0x0001) != 0 {
                guard let extra = reader.readVInt() else { break }
                extraAreaSize = extra
            }

            var dataAreaSize: UInt64 = 0
            if (headerFlags & 0x0002) != 0 {
                guard let dataSize = reader.readVInt() else { break }
                dataAreaSize = dataSize
            }

            switch headerType {
            case 4: // Archive Encryption Header -> Header-Encrypted RAR5
                return .headerEncrypted
            case 5: // End of Archive
                return sawMainOrFileHeader
                    ? .loaded(makeContents(url: url, entries: flatEntries))
                    : .unrecognized
            case 1: // Main Archive Header
                sawMainOrFileHeader = true
            case 2: // File Header
                sawMainOrFileHeader = true
                if let entry = parseRar5FileHeader(
                    &reader,
                    bodyCount: body.count,
                    extraAreaSize: extraAreaSize,
                    packedSize: dataAreaSize
                ) {
                    flatEntries.append(entry)
                }
            default:
                break
            }

            let (nextOffset, overflow2) = afterHeader.addingReportingOverflow(dataAreaSize)
            guard !overflow2, nextOffset <= fileSize else { break }
            offset = nextOffset
        }

        return sawMainOrFileHeader
            ? .loaded(makeContents(url: url, entries: flatEntries))
            : .unrecognized
    }

    private static func parseRar5FileHeader(
        _ reader: inout VIntReader,
        bodyCount: Int,
        extraAreaSize: UInt64,
        packedSize: UInt64
    ) -> ArchiveEntry? {
        guard let fileFlags = reader.readVInt(),
              let unpackedSize = reader.readVInt(),
              reader.readVInt() != nil // attributes
        else {
            return nil
        }

        let isDirectory = (fileFlags & 0x0001) != 0
        var modifiedDate: Date?
        if (fileFlags & 0x0002) != 0 {
            guard let mtime = reader.readUInt32LE() else { return nil }
            modifiedDate = Date(timeIntervalSince1970: TimeInterval(mtime))
        }
        if (fileFlags & 0x0004) != 0 {
            guard reader.readUInt32LE() != nil else { return nil } // data CRC32
        }
        guard reader.readVInt() != nil, // compression info
              reader.readVInt() != nil, // host OS
              let nameLength = reader.readVInt(),
              nameLength <= 65_536,
              let nameData = reader.readBytes(Int(nameLength))
        else {
            return nil
        }

        var isEncrypted = false
        if extraAreaSize > 0, extraAreaSize <= UInt64(bodyCount), reader.offset < bodyCount {
            let extraStart = bodyCount - Int(extraAreaSize)
            if extraStart >= reader.offset {
                var extraReader = VIntReader(data: reader.data, offset: extraStart)
                while extraReader.offset < bodyCount {
                    guard let recSize = extraReader.readVInt(),
                          recSize > 0,
                          recSize <= UInt64(bodyCount - extraReader.offset)
                    else {
                        break
                    }
                    let recEnd = extraReader.offset + Int(recSize)
                    if let recType = extraReader.readVInt(), recType == 0x01 {
                        isEncrypted = true
                        break
                    }
                    extraReader.offset = recEnd
                }
            }
        }

        let rawPath = String(data: nameData, encoding: .utf8)
            ?? String(data: nameData, encoding: .isoLatin1)
            ?? ""
        let cleanPath = normalizeRarPath(rawPath)
        guard !cleanPath.isEmpty else { return nil }
        let name = (cleanPath as NSString).lastPathComponent
        let effectiveUnpacked = (fileFlags & 0x0008) != 0 ? 0 : unpackedSize
        return ArchiveEntry(
            path: cleanPath,
            name: name,
            isDirectory: isDirectory,
            uncompressedSize: isDirectory ? 0 : effectiveUnpacked,
            compressedSize: isDirectory ? nil : packedSize,
            modifiedDate: modifiedDate,
            isEncrypted: isEncrypted
        )
    }

    // MARK: - RAR4

    private static func inspectRar4(
        handle: FileHandle,
        url: URL,
        fileSize: UInt64
    ) -> InProcessRarInspectionResult {
        var offset: UInt64 = 7
        var flatEntries: [ArchiveEntry] = []
        var sawMainOrFileHeader = false
        var scannedBlocks = 0

        while offset + 7 <= fileSize, scannedBlocks < maxScannedBlocks {
            scannedBlocks += 1
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let base = try? handle.read(upToCount: 7),
                  base.count == 7
            else {
                break
            }

            let headType = base[2]
            let headFlags = readUInt16LE(base, at: 3)
            let headSize = UInt64(readUInt16LE(base, at: 5))
            guard headSize >= 7, headSize <= maxHeaderBytes else { break }

            let (afterHeader, overflow1) = offset.addingReportingOverflow(headSize)
            guard !overflow1, afterHeader <= fileSize else { break }

            if headType == 0x73 { // Main archive header
                sawMainOrFileHeader = true
                if (headFlags & 0x0080) != 0 { // MHD_PASSWORD -> Header-Encrypted RAR4
                    return .headerEncrypted
                }
                offset = afterHeader
                continue
            }

            if headType == 0x7B { // End of archive
                return sawMainOrFileHeader
                    ? .loaded(makeContents(url: url, entries: flatEntries))
                    : .unrecognized
            }

            var addSize: UInt64 = 0
            if headType == 0x74 { // File header
                sawMainOrFileHeader = true
                guard (try? handle.seek(toOffset: offset)) != nil,
                      let fullHeader = try? handle.read(upToCount: Int(headSize)),
                      fullHeader.count == Int(headSize),
                      fullHeader.count >= 32
                else {
                    break
                }

                var packSize = UInt64(readUInt32LE(fullHeader, at: 7))
                var unpSize = UInt64(readUInt32LE(fullHeader, at: 11))
                let nameSize = Int(readUInt16LE(fullHeader, at: 26))
                let isLarge = (headFlags & 0x0100) != 0
                let isEncrypted = (headFlags & 0x0004) != 0
                let isDirectory = (headFlags & 0x00E0) == 0x00E0

                let nameStart = isLarge ? 40 : 32
                if isLarge, fullHeader.count >= 40 {
                    let highPack = UInt64(readUInt32LE(fullHeader, at: 32))
                    let highUnp = UInt64(readUInt32LE(fullHeader, at: 36))
                    packSize |= (highPack << 32)
                    unpSize |= (highUnp << 32)
                }
                addSize = packSize

                if nameStart + nameSize <= fullHeader.count {
                    let rawNameData = fullHeader.subdata(in: nameStart..<(nameStart + nameSize))
                    let slice: Data
                    if (headFlags & 0x0200) != 0, let nulIdx = rawNameData.firstIndex(of: 0) {
                        slice = rawNameData.subdata(in: 0..<nulIdx)
                    } else {
                        slice = rawNameData
                    }
                    let rawPath = String(data: slice, encoding: .utf8)
                        ?? String(data: slice, encoding: .isoLatin1)
                        ?? ""
                    let cleanPath = normalizeRarPath(rawPath)
                    if !cleanPath.isEmpty {
                        let name = (cleanPath as NSString).lastPathComponent
                        flatEntries.append(
                            ArchiveEntry(
                                path: cleanPath,
                                name: name,
                                isDirectory: isDirectory,
                                uncompressedSize: isDirectory ? 0 : unpSize,
                                compressedSize: isDirectory ? nil : packSize,
                                modifiedDate: nil,
                                isEncrypted: isEncrypted
                            )
                        )
                    }
                }
            } else if (headFlags & 0x8000) != 0, headSize >= 11 {
                guard (try? handle.seek(toOffset: offset + 7)) != nil,
                      let sizeBytes = try? handle.read(upToCount: 4),
                      sizeBytes.count == 4
                else {
                    break
                }
                addSize = UInt64(readUInt32LE(sizeBytes, at: 0))
            }

            let (nextOffset, overflow2) = afterHeader.addingReportingOverflow(addSize)
            guard !overflow2, nextOffset <= fileSize else { break }
            offset = nextOffset
        }

        return sawMainOrFileHeader
            ? .loaded(makeContents(url: url, entries: flatEntries))
            : .unrecognized
    }

    // MARK: - Helpers

    private static func makeContents(url: URL, entries: [ArchiveEntry]) -> ArchiveContents {
        ArchiveContents(
            url: url,
            format: .rar,
            filenameEncoding: .automatic,
            rootEntries: EntryTreeBuilder.build(from: entries)
        )
    }

    private static func normalizeRarPath(_ raw: String) -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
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
        return path == "." ? "" : path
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

    private struct VIntReader {
        let data: Data
        var offset: Int

        init(data: Data, offset: Int = 0) {
            self.data = Data(data)
            self.offset = offset
        }

        mutating func readVInt() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            for _ in 0..<10 {
                guard offset < data.count else { return nil }
                let byte = data[offset]
                offset += 1
                result |= UInt64(byte & 0x7F) << shift
                if (byte & 0x80) == 0 {
                    return result
                }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }

        mutating func readUInt32LE() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let val = UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
            offset += 4
            return val
        }

        mutating func readBytes(_ count: Int) -> Data? {
            guard count >= 0, count <= data.count - offset else { return nil }
            let slice = data.subdata(in: offset..<(offset + count))
            offset += count
            return slice
        }
    }
}
