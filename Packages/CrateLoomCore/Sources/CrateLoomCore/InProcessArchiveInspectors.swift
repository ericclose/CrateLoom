import Foundation

/// Pure-Swift in-process POSIX/ustar/GNU/PAX `.tar` reader for sandbox-safe Quick Look previews.
/// Seeks past file payloads without loading them into memory.
enum InProcessTarReader {
    private static let blockSize = 512
    private static let readBufferSize = 64 * 1024
    private static let maxMetadataPayloadBytes = 1024 * 1024 // 1 MB safety cap for PAX / GNU LongName
    private static let maxScannedEntries = 500_000

    /// Sequential 64 KB buffered reader over `FileHandle`.
    /// Small reads and payload skips stay inside the in-memory buffer (zero syscalls);
    /// skips past buffered bytes fall back to a single `seek(toOffset:)`.
    private struct BufferedFileReader {
        let handle: FileHandle
        let fileSize: UInt64
        private var buffer = Data()
        private var bufferCursor = 0
        private(set) var offset: UInt64 = 0

        init(handle: FileHandle, fileSize: UInt64) {
            self.handle = handle
            self.fileSize = fileSize
        }

        mutating func readExact(_ count: Int) -> Data? {
            guard count >= 0 else { return nil }
            guard count > 0 else { return Data() }
            guard offset <= fileSize, UInt64(count) <= fileSize - offset else { return nil }

            let available = buffer.count - bufferCursor
            if available >= count {
                let end = bufferCursor + count
                let result = Data(buffer[bufferCursor..<end])
                bufferCursor = end
                offset += UInt64(count)
                return result
            }

            var out = Data()
            out.reserveCapacity(count)
            if available > 0 {
                out.append(buffer[bufferCursor..<buffer.count])
                buffer.removeAll(keepingCapacity: true)
                bufferCursor = 0
            }

            while out.count < count {
                let remaining = count - out.count
                if remaining >= InProcessTarReader.readBufferSize {
                    guard let chunk = try? handle.read(upToCount: remaining), !chunk.isEmpty else {
                        return nil
                    }
                    out.append(chunk)
                } else {
                    guard let chunk = try? handle.read(upToCount: InProcessTarReader.readBufferSize), !chunk.isEmpty else {
                        return nil
                    }
                    let take = min(remaining, chunk.count)
                    out.append(chunk[chunk.startIndex..<(chunk.startIndex + take)])
                    if take < chunk.count {
                        buffer = chunk
                        bufferCursor = take
                    }
                }
            }

            offset += UInt64(count)
            return out
        }

        mutating func seek(to newOffset: UInt64) -> Bool {
            guard newOffset <= fileSize else { return false }
            if newOffset == offset { return true }
            if newOffset > offset {
                let delta = newOffset - offset
                let available = UInt64(buffer.count - bufferCursor)
                if delta <= available {
                    bufferCursor += Int(delta)
                    offset = newOffset
                    return true
                }
            }
            guard (try? handle.seek(toOffset: newOffset)) != nil else { return false }
            buffer.removeAll(keepingCapacity: true)
            bufferCursor = 0
            offset = newOffset
            return true
        }
    }

    static func readContents(
        at url: URL,
        filenameEncoding: FilenameEncoding = .automatic
    ) -> ArchiveContents? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd() else { return nil }
        guard fileSize >= UInt64(blockSize) else {
            return fileSize == 0
                ? ArchiveContents(url: url, format: .tar, filenameEncoding: filenameEncoding, rootEntries: [])
                : nil
        }
        guard (try? handle.seek(toOffset: 0)) != nil else { return nil }

        var reader = BufferedFileReader(handle: handle, fileSize: fileSize)
        var flatEntries: [ArchiveEntry] = []
        var pendingLongName: String?
        var pendingPaxPath: String?
        var pendingPaxSize: UInt64?
        var sawValidHeader = false
        var sawZeroBlock = false
        var scannedCount = 0

        while reader.offset + UInt64(blockSize) <= fileSize, scannedCount < maxScannedEntries {
            guard let header = reader.readExact(blockSize) else {
                break
            }

            if isAllZero(header) {
                // End-of-archive marker (standard TAR ends with two 512-byte zero blocks).
                sawZeroBlock = true
                break
            }

            guard verifyChecksum(header) else {
                // If we haven't seen any valid TAR header, this isn't a valid TAR file.
                return sawValidHeader
                    ? ArchiveContents(url: url, format: .tar, filenameEncoding: filenameEncoding, rootEntries: EntryTreeBuilder.build(from: flatEntries))
                    : nil
            }
            sawValidHeader = true
            scannedCount += 1

            guard let headerSize = parseSize(header, range: 124..<136) else { return nil }
            let typeflag = header[156]
            let mtime = parseSize(header, range: 136..<148).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }

            // Handle metadata extension headers first.
            if typeflag == 0x4C { // 'L' — GNU LongName
                let payloadStart = reader.offset
                if headerSize <= UInt64(maxMetadataPayloadBytes),
                   let payload = reader.readExact(Int(headerSize))
                {
                    let trimmed = trimTrailingNULs(payload)
                    let decoded = String(data: trimmed, encoding: .utf8)
                        ?? String(data: trimmed, encoding: .isoLatin1)
                        ?? ""
                    if !decoded.isEmpty {
                        pendingLongName = decoded
                    }
                }
                guard let nextOffset = advancePastPayload(from: payloadStart, payloadSize: headerSize, fileSize: fileSize),
                      reader.seek(to: nextOffset)
                else {
                    break
                }
                continue
            }

            if typeflag == 0x78 { // 'x' — PAX Extended Header for next entry
                let payloadStart = reader.offset
                if headerSize <= UInt64(maxMetadataPayloadBytes),
                   let payload = reader.readExact(Int(headerSize))
                {
                    let pax = parsePaxRecords(payload)
                    if let paxPath = pax["path"], !paxPath.isEmpty {
                        pendingPaxPath = paxPath
                    }
                    if let paxSizeString = pax["size"], let paxSize = UInt64(paxSizeString) {
                        pendingPaxSize = paxSize
                    }
                }
                guard let nextOffset = advancePastPayload(from: payloadStart, payloadSize: headerSize, fileSize: fileSize),
                      reader.seek(to: nextOffset)
                else {
                    break
                }
                continue
            }

            if typeflag == 0x67 || typeflag == 0x4B || typeflag == 0x56 { // 'g' PAX global, 'K' GNU LongLink, 'V' volume
                guard let nextOffset = advancePastPayload(from: reader.offset, payloadSize: headerSize, fileSize: fileSize),
                      reader.seek(to: nextOffset)
                else {
                    break
                }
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
            guard let nextOffset = advancePastPayload(from: reader.offset, payloadSize: skipSize, fileSize: fileSize),
                  reader.seek(to: nextOffset)
            else {
                break
            }
        }

        guard sawValidHeader || (sawZeroBlock && fileSize % UInt64(blockSize) == 0) else {
            return nil
        }
        let tree = EntryTreeBuilder.build(from: flatEntries)
        return ArchiveContents(
            url: url,
            format: .tar,
            filenameEncoding: filenameEncoding,
            rootEntries: tree
        )
    }

    /// Streams compressed TAR Archives (`.tar.gz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`)
    /// in 64 KB chunks with an early-stop budget (`maxEntries` or `timeBudgetSeconds`)
    /// so arbitrarily large compressed TAR files never stall Finder Quick Look.
    static func readStreamingContents(
        at url: URL,
        format: ArchiveFormat,
        maxEntries: Int = ArchiveQuickLookSummaryBuilder.defaultMaxEntries,
        timeBudgetSeconds: TimeInterval = 1.5
    ) -> (contents: ArchiveContents, isPartial: Bool)? {
        let kind: InProcessStreamingDecompressor.CompressionKind
        switch format {
        case .tarGz: kind = .gzip
        case .tarBz2: kind = .bzip2
        case .tarXz: kind = .xz
        case .tarZst: kind = .zstd
        default: return nil
        }

        enum StreamState {
            case readingHeader
            case readingMetadata(kind: UInt8, remaining: Int, padding: Int, buffer: Data)
            case skippingBytes(remaining: UInt64)
        }

        let startTime = Date()
        let entryStopThreshold = max(1, maxEntries)
        var state: StreamState = .readingHeader
        var headerBuffer = Data()
        headerBuffer.reserveCapacity(blockSize)

        var flatEntries: [ArchiveEntry] = []
        var pendingLongName: String?
        var pendingPaxPath: String?
        var pendingPaxSize: UInt64?
        var sawValidHeader = false
        var sawZeroBlock = false
        var isPartial = false
        var parseFailed = false
        var scannedCount = 0

        let ok = InProcessStreamingDecompressor.streamDecompress(url: url, kind: kind) { chunk in
            var offset = 0
            let chunkCount = chunk.count

            while offset < chunkCount {
                if Date().timeIntervalSince(startTime) >= timeBudgetSeconds {
                    isPartial = true
                    return false
                }

                switch state {
                case .skippingBytes(let remaining):
                    let avail = UInt64(chunkCount - offset)
                    if avail >= remaining {
                        offset += Int(remaining)
                        state = .readingHeader
                    } else {
                        offset = chunkCount
                        state = .skippingBytes(remaining: remaining - avail)
                    }

                case .readingMetadata(let kindByte, let remaining, let padding, var buffer):
                    let take = min(remaining, chunkCount - offset)
                    if take > 0 {
                        buffer.append(chunk[offset..<(offset + take)])
                        offset += take
                    }
                    let newRemaining = remaining - take
                    if newRemaining == 0 {
                        if kindByte == 0x4C { // 'L' GNU LongName
                            let trimmed = trimTrailingNULs(buffer)
                            let decoded = String(data: trimmed, encoding: .utf8)
                                ?? String(data: trimmed, encoding: .isoLatin1)
                                ?? ""
                            if !decoded.isEmpty {
                                pendingLongName = decoded
                            }
                        } else if kindByte == 0x78 { // 'x' PAX Extended Header
                            let pax = parsePaxRecords(buffer)
                            if let paxPath = pax["path"], !paxPath.isEmpty {
                                pendingPaxPath = paxPath
                            }
                            if let paxSizeString = pax["size"], let paxSize = UInt64(paxSizeString) {
                                pendingPaxSize = paxSize
                            }
                        }
                        if padding > 0 {
                            state = .skippingBytes(remaining: UInt64(padding))
                        } else {
                            state = .readingHeader
                        }
                    } else {
                        state = .readingMetadata(kind: kindByte, remaining: newRemaining, padding: padding, buffer: buffer)
                    }

                case .readingHeader:
                    let needed = blockSize - headerBuffer.count
                    let take = min(needed, chunkCount - offset)
                    headerBuffer.append(chunk[offset..<(offset + take)])
                    offset += take

                    guard headerBuffer.count == blockSize else { continue }
                    let header = headerBuffer
                    headerBuffer.removeAll(keepingCapacity: true)

                    if isAllZero(header) {
                        sawZeroBlock = true
                        return false
                    }

                    guard verifyChecksum(header) else {
                        if !sawValidHeader {
                            parseFailed = true
                        }
                        return false
                    }
                    guard let headerSize = parseSize(header, range: 124..<136) else {
                        if !sawValidHeader {
                            parseFailed = true
                        }
                        return false
                    }
                    sawValidHeader = true
                    scannedCount += 1
                    if scannedCount > maxScannedEntries {
                        isPartial = true
                        return false
                    }
                    let typeflag = header[156]
                    let mtime = parseSize(header, range: 136..<148).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }

                    let remainder = headerSize % UInt64(blockSize)
                    let padding = remainder == 0 ? 0 : (UInt64(blockSize) - remainder)
                    let (paddedSize, paddedOverflow) = headerSize.addingReportingOverflow(padding)
                    guard !paddedOverflow else {
                        return false
                    }

                    if typeflag == 0x4C || typeflag == 0x78 { // 'L' or 'x'
                        if headerSize <= UInt64(maxMetadataPayloadBytes) {
                            if headerSize == 0 {
                                state = .readingHeader
                            } else {
                                var buf = Data()
                                buf.reserveCapacity(Int(headerSize))
                                state = .readingMetadata(
                                    kind: typeflag,
                                    remaining: Int(headerSize),
                                    padding: Int(padding),
                                    buffer: buf
                                )
                            }
                        } else if paddedSize > 0 {
                            state = .skippingBytes(remaining: paddedSize)
                        }
                        continue
                    }

                    if typeflag == 0x67 || typeflag == 0x4B || typeflag == 0x56 {
                        if paddedSize > 0 {
                            state = .skippingBytes(remaining: paddedSize)
                        }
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
                        let prefix = isPosixUstar(header) ? readCString(header, range: 345..<500) : ""
                        rawPath = prefix.isEmpty ? name : "\(prefix)/\(name)"
                    }

                    pendingLongName = nil
                    pendingPaxPath = nil
                    pendingPaxSize = nil

                    let isDirectory = (typeflag == 0x35) || rawPath.hasSuffix("/")
                    let cleanPath = normalizeTarPath(rawPath)

                    if !cleanPath.isEmpty {
                        if flatEntries.count >= entryStopThreshold {
                            // We have already collected `maxEntries` entries and discovered at least one more.
                            isPartial = true
                            return false
                        }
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

                    let skipSize = isDirectory ? 0 : effectiveSize
                    let skipRem = skipSize % UInt64(blockSize)
                    let skipPad = skipRem == 0 ? 0 : (UInt64(blockSize) - skipRem)
                    let (skipTotal, skipOverflow) = skipSize.addingReportingOverflow(skipPad)
                    guard !skipOverflow else { return false }
                    if skipTotal > 0 {
                        state = .skippingBytes(remaining: skipTotal)
                    }
                }
            }
            return true
        }

        guard ok, !parseFailed, (sawValidHeader || sawZeroBlock) else {
            return nil
        }

        let tree = EntryTreeBuilder.build(from: flatEntries)
        let contents = ArchiveContents(
            url: url,
            format: format,
            filenameEncoding: .automatic,
            rootEntries: tree
        )
        return (contents, isPartial)
    }

    /// Streams a compressed TAR Archive (`.tar.gz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`)
    /// and extracts a single matching Entry directly to `destinationDirectory`, aborting
    /// decompression IMMEDIATELY once the target Entry is written (avoiding full-archive
    /// decompression on multi-GB `.tar.zst` / `.tar.gz` / `.tar.xz` / `.tar.bz2` files).
    ///
    /// Returns the extracted file URL if found, `nil` if the decompressor dylib is unavailable
    /// or the entry was not found (allowing fallback), or throws `CancellationError` if cancelled.
    static func extractSingleEntryStreaming(
        _ entryPath: String,
        from archiveURL: URL,
        format: ArchiveFormat,
        to destinationDirectory: URL,
        isCancelled: () -> Bool = { false },
        onProgress: ((OperationProgress) -> Void)? = nil
    ) throws -> URL? {
        let kind: InProcessStreamingDecompressor.CompressionKind
        switch format {
        case .tarGz: kind = .gzip
        case .tarBz2: kind = .bzip2
        case .tarXz: kind = .xz
        case .tarZst: kind = .zstd
        default: return nil
        }

        let targetPath = normalizeTarPath(entryPath)
        guard !targetPath.isEmpty else { return nil }

        let rootPrefix = destinationDirectory.standardizedFileURL.path + "/"
        let destURL = destinationDirectory.appendingPathComponent(targetPath).standardizedFileURL
        guard destURL.path.hasPrefix(rootPrefix) else { return nil }

        enum ExtractState {
            case readingHeader
            case readingMetadata(kind: UInt8, remaining: Int, padding: Int, buffer: Data)
            case skippingBytes(remaining: UInt64)
            case extractingTarget(remaining: UInt64, handle: FileHandle)
        }

        var state: ExtractState = .readingHeader
        var headerBuffer = Data()
        headerBuffer.reserveCapacity(blockSize)

        var pendingLongName: String?
        var pendingPaxPath: String?
        var pendingPaxSize: UInt64?
        var extracted = false
        var wasCancelled = false
        var writeError: Error?
        var lastReportedPct = -1

        func cleanupActiveHandle() {
            if case .extractingTarget(_, let handle) = state {
                try? handle.close()
                state = .readingHeader
            }
            if !extracted {
                try? FileManager.default.removeItem(at: destURL)
            }
        }
        defer { cleanupActiveHandle() }

        let ok = InProcessStreamingDecompressor.streamDecompress(
            url: archiveURL,
            kind: kind,
            onBytesRead: { bytesRead, totalBytes in
                guard totalBytes > 0 else { return }
                let pct = min(99, Int((Double(bytesRead) / Double(totalBytes) * 100.0).rounded(.down)))
                if pct != lastReportedPct {
                    lastReportedPct = pct
                    onProgress?(OperationProgress(percentage: pct, currentEntry: targetPath))
                }
            }
        ) { chunk in
            if isCancelled() {
                wasCancelled = true
                return false
            }

            var offset = 0
            let chunkCount = chunk.count

            while offset < chunkCount {
                if isCancelled() {
                    wasCancelled = true
                    return false
                }

                switch state {
                case .skippingBytes(let remaining):
                    let avail = UInt64(chunkCount - offset)
                    if avail >= remaining {
                        offset += Int(remaining)
                        state = .readingHeader
                    } else {
                        offset = chunkCount
                        state = .skippingBytes(remaining: remaining - avail)
                    }

                case .extractingTarget(let remaining, let handle):
                    let avail = UInt64(chunkCount - offset)
                    let take = Int(min(remaining, avail))
                    if take > 0 {
                        do {
                            try handle.write(contentsOf: chunk[offset..<(offset + take)])
                        } catch {
                            writeError = error
                            return false
                        }
                        offset += take
                    }
                    let newRemaining = remaining - UInt64(take)
                    if newRemaining == 0 {
                        try? handle.close()
                        state = .readingHeader
                        extracted = true
                        onProgress?(OperationProgress(percentage: 100, currentEntry: targetPath))
                        return false // STOP DECOMPRESSION IMMEDIATELY!
                    } else {
                        state = .extractingTarget(remaining: newRemaining, handle: handle)
                    }

                case .readingMetadata(let kindByte, let remaining, let padding, var buffer):
                    let take = min(remaining, chunkCount - offset)
                    if take > 0 {
                        buffer.append(chunk[offset..<(offset + take)])
                        offset += take
                    }
                    let newRemaining = remaining - take
                    if newRemaining == 0 {
                        if kindByte == 0x4C {
                            let trimmed = trimTrailingNULs(buffer)
                            let decoded = String(data: trimmed, encoding: .utf8)
                                ?? String(data: trimmed, encoding: .isoLatin1)
                                ?? ""
                            if !decoded.isEmpty {
                                pendingLongName = decoded
                            }
                        } else if kindByte == 0x78 {
                            let pax = parsePaxRecords(buffer)
                            if let paxPath = pax["path"], !paxPath.isEmpty {
                                pendingPaxPath = paxPath
                            }
                            if let paxSizeString = pax["size"], let paxSize = UInt64(paxSizeString) {
                                pendingPaxSize = paxSize
                            }
                        }
                        state = padding > 0 ? .skippingBytes(remaining: UInt64(padding)) : .readingHeader
                    } else {
                        state = .readingMetadata(kind: kindByte, remaining: newRemaining, padding: padding, buffer: buffer)
                    }

                case .readingHeader:
                    let needed = blockSize - headerBuffer.count
                    let take = min(needed, chunkCount - offset)
                    headerBuffer.append(chunk[offset..<(offset + take)])
                    offset += take

                    guard headerBuffer.count == blockSize else { continue }
                    let header = headerBuffer
                    headerBuffer.removeAll(keepingCapacity: true)

                    if isAllZero(header) {
                        return false
                    }
                    guard verifyChecksum(header),
                          let headerSize = parseSize(header, range: 124..<136)
                    else {
                        return false
                    }

                    let typeflag = header[156]
                    let remainder = headerSize % UInt64(blockSize)
                    let padding = remainder == 0 ? 0 : (UInt64(blockSize) - remainder)
                    let (paddedSize, paddedOverflow) = headerSize.addingReportingOverflow(padding)
                    guard !paddedOverflow else { return false }

                    if typeflag == 0x4C || typeflag == 0x78 {
                        if headerSize <= UInt64(maxMetadataPayloadBytes) {
                            if headerSize == 0 {
                                state = .readingHeader
                            } else {
                                var buf = Data()
                                buf.reserveCapacity(Int(headerSize))
                                state = .readingMetadata(
                                    kind: typeflag,
                                    remaining: Int(headerSize),
                                    padding: Int(padding),
                                    buffer: buf
                                )
                            }
                        } else if paddedSize > 0 {
                            state = .skippingBytes(remaining: paddedSize)
                        }
                        continue
                    }

                    if typeflag == 0x67 || typeflag == 0x4B || typeflag == 0x56 {
                        if paddedSize > 0 {
                            state = .skippingBytes(remaining: paddedSize)
                        }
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
                        let prefix = isPosixUstar(header) ? readCString(header, range: 345..<500) : ""
                        rawPath = prefix.isEmpty ? name : "\(prefix)/\(name)"
                    }

                    pendingLongName = nil
                    pendingPaxPath = nil
                    pendingPaxSize = nil

                    let isDirectory = (typeflag == 0x35) || rawPath.hasSuffix("/")
                    let cleanPath = normalizeTarPath(rawPath)

                    if !isDirectory && cleanPath == targetPath {
                        do {
                            try FileManager.default.createDirectory(
                                at: destURL.deletingLastPathComponent(),
                                withIntermediateDirectories: true
                            )
                            if FileManager.default.fileExists(atPath: destURL.path) {
                                try FileManager.default.removeItem(at: destURL)
                            }
                            FileManager.default.createFile(atPath: destURL.path, contents: nil)
                            if effectiveSize == 0 {
                                extracted = true
                                onProgress?(OperationProgress(percentage: 100, currentEntry: targetPath))
                                return false
                            }
                            let handle = try FileHandle(forWritingTo: destURL)
                            state = .extractingTarget(remaining: effectiveSize, handle: handle)
                            continue
                        } catch {
                            writeError = error
                            return false
                        }
                    }

                    let skipSize = isDirectory ? 0 : effectiveSize
                    let skipRem = skipSize % UInt64(blockSize)
                    let skipPad = skipRem == 0 ? 0 : (UInt64(blockSize) - skipRem)
                    let (skipTotal, skipOverflow) = skipSize.addingReportingOverflow(skipPad)
                    guard !skipOverflow else { return false }
                    if skipTotal > 0 {
                        state = .skippingBytes(remaining: skipTotal)
                    }
                }
            }
            return true
        }

        if wasCancelled {
            throw CancellationError()
        }
        if let writeError {
            throw writeError
        }
        guard ok, extracted, FileManager.default.fileExists(atPath: destURL.path) else {
            return nil
        }
        return destURL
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
        guard range.lowerBound >= data.startIndex, range.upperBound <= data.endIndex, !range.isEmpty else {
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

/// Pure-Swift in-process `.7z` inspector that detects Header Encryption (`kEncodedHeader` + `7zAES`)
/// and parses unencrypted `.7z` Archives (`kHeader` or LZMA1/LZMA2/Copy-compressed `kEncodedHeader`)
/// completely in-process without spawning `7zz`.
enum InProcessSevenZipInspector {
    enum InspectionResult {
        case loaded(ArchiveContents)
        case headerEncrypted
        case unrecognized
    }

    private static let signature: [UInt8] = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]
    private static let sevenZipAESCodecID: [UInt8] = [0x06, 0xF1, 0x07, 0x01]
    private static let copyCodecID: [UInt8] = [0x00]
    private static let lzma1CodecID: [UInt8] = [0x03, 0x01, 0x01]
    private static let lzma2CodecID: [UInt8] = [0x21]
    private static let maxNextHeaderBytes: UInt64 = 16 * 1024 * 1024
    private static let maxSevenZipEntries = 500_000

    // 7z Property IDs
    private static let kEnd: UInt8 = 0x00
    private static let kHeader: UInt8 = 0x01
    private static let kArchiveProperties: UInt8 = 0x02
    private static let kAdditionalStreamsInfo: UInt8 = 0x03
    private static let kMainStreamsInfo: UInt8 = 0x04
    private static let kFilesInfo: UInt8 = 0x05
    private static let kPackInfo: UInt8 = 0x06
    private static let kUnpackInfo: UInt8 = 0x07
    private static let kSubStreamsInfo: UInt8 = 0x08
    private static let kSize: UInt8 = 0x09
    private static let kCRC: UInt8 = 0x0A
    private static let kFolder: UInt8 = 0x0B
    private static let kCodersUnpackSize: UInt8 = 0x0C
    private static let kNumUnpackStream: UInt8 = 0x0D
    private static let kEmptyStream: UInt8 = 0x0E
    private static let kEmptyFile: UInt8 = 0x0F
    private static let kAnti: UInt8 = 0x10
    private static let kName: UInt8 = 0x11
    private static let kMTime: UInt8 = 0x14
    private static let kWinAttributes: UInt8 = 0x15
    private static let kEncodedHeader: UInt8 = 0x17
    private static let kDummy: UInt8 = 0x19

    private struct CoderInfo {
        let codecID: [UInt8]
        let properties: [UInt8]
        let inStreams: UInt64
        let outStreams: UInt64
    }

    private struct FolderInfo {
        let coders: [CoderInfo]
        let totalOutStreams: UInt64
        let boundOutStreams: Set<UInt64>
        var unpackSizes: [UInt64] = []
        var hasCRC: Bool = false

        var usesAES: Bool {
            coders.contains { $0.codecID == InProcessSevenZipInspector.sevenZipAESCodecID }
        }

        var finalUnpackSize: UInt64 {
            // The folder's final output stream is the unbound output stream.
            for idx in 0..<unpackSizes.count {
                if !boundOutStreams.contains(UInt64(idx)) {
                    return unpackSizes[idx]
                }
            }
            return unpackSizes.last ?? 0
        }
    }

    private struct StreamsInfo {
        var packPos: UInt64 = 0
        var packSizes: [UInt64] = []
        var folders: [FolderInfo] = []
        var substreamSizes: [UInt64] = []

        var usesAES: Bool {
            folders.contains { $0.usesAES }
        }
    }

    static func inspect(at url: URL) -> InspectionResult {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unrecognized }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize >= 32 else { return .unrecognized }
        guard (try? handle.seek(toOffset: 0)) != nil,
              let startHeader = try? handle.read(upToCount: 32),
              startHeader.count == 32
        else {
            return .unrecognized
        }

        for idx in 0..<signature.count where startHeader[idx] != signature[idx] {
            return .unrecognized
        }

        let nextHeaderOffset = readUInt64LE(startHeader, at: 12)
        let nextHeaderSize = readUInt64LE(startHeader, at: 20)
        guard nextHeaderSize > 0, nextHeaderSize <= maxNextHeaderBytes else { return .unrecognized }

        let (absOffset, overflow1) = UInt64(32).addingReportingOverflow(nextHeaderOffset)
        guard !overflow1 else { return .unrecognized }
        let (endOffset, overflow2) = absOffset.addingReportingOverflow(nextHeaderSize)
        guard !overflow2, endOffset <= fileSize else { return .unrecognized }

        guard (try? handle.seek(toOffset: absOffset)) != nil,
              let nextHeader = try? handle.read(upToCount: Int(nextHeaderSize)),
              nextHeader.count == Int(nextHeaderSize)
        else {
            return .unrecognized
        }

        var reader = ByteReader(data: nextHeader)
        guard let rootID = reader.readByte() else { return .unrecognized }

        if rootID == kHeader {
            if let contents = parseHeader(&reader, url: url) {
                return .loaded(contents)
            }
            return .unrecognized
        }

        guard rootID == kEncodedHeader else { return .unrecognized }
        guard let encodedStreams = parseStreamsInfo(&reader) else { return .unrecognized }
        if encodedStreams.usesAES {
            return .headerEncrypted
        }

        // Decompress single-folder, single-coder encoded header (Copy, LZMA1, or LZMA2).
        guard encodedStreams.folders.count == 1,
              let folder = encodedStreams.folders.first,
              folder.coders.count == 1,
              let coder = folder.coders.first,
              let packSize = encodedStreams.packSizes.first,
              packSize > 0,
              packSize <= maxNextHeaderBytes
        else {
            return .unrecognized
        }

        let codec: InProcessStreamingDecompressor.SevenZipCodec
        if coder.codecID == copyCodecID {
            codec = .copy
        } else if coder.codecID == lzma1CodecID {
            codec = .lzma1(properties: coder.properties)
        } else if coder.codecID == lzma2CodecID {
            codec = .lzma2(properties: coder.properties)
        } else {
            return .unrecognized
        }

        let (packStart, ov1) = UInt64(32).addingReportingOverflow(encodedStreams.packPos)
        guard !ov1 else { return .unrecognized }
        let (packEnd, ov2) = packStart.addingReportingOverflow(packSize)
        guard !ov2, packEnd <= fileSize else { return .unrecognized }

        guard (try? handle.seek(toOffset: packStart)) != nil,
              let packedHeaderData = try? handle.read(upToCount: Int(packSize)),
              packedHeaderData.count == Int(packSize)
        else {
            return .unrecognized
        }

        guard let decodedHeader = InProcessStreamingDecompressor.decompressSevenZipHeader(
            compressedData: packedHeaderData,
            expectedUnpackedSize: folder.finalUnpackSize,
            codec: codec
        ) else {
            return .unrecognized
        }

        var decodedReader = ByteReader(data: decodedHeader)
        guard decodedReader.readByte() == kHeader,
              let contents = parseHeader(&decodedReader, url: url)
        else {
            return .unrecognized
        }
        return .loaded(contents)
    }

    static func isHeaderEncrypted(at url: URL) -> Bool {
        if case .headerEncrypted = inspect(at: url) {
            return true
        }
        return false
    }

    static func inspectNextHeader(_ data: Data) -> Bool {
        var reader = ByteReader(data: data)
        guard let rootID = reader.readByte() else { return false }
        if rootID == kHeader {
            return false
        }
        guard rootID == kEncodedHeader else { return false }
        guard let info = parseStreamsInfo(&reader) else { return false }
        return info.usesAES
    }

    // MARK: - Header & StreamsInfo Parsing

    private static func parseHeader(_ reader: inout ByteReader, url: URL) -> ArchiveContents? {
        var mainStreams: StreamsInfo?
        var filesEntries: [ArchiveEntry]?

        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                let entries = filesEntries ?? []
                return ArchiveContents(
                    url: url,
                    format: .sevenZip,
                    filenameEncoding: .automatic,
                    rootEntries: EntryTreeBuilder.build(from: entries)
                )
            case kArchiveProperties:
                while let subID = reader.readByte(), subID != kEnd {
                    guard let propSize = reader.readSevenZipNumber(),
                          propSize <= maxNextHeaderBytes,
                          reader.skip(Int(propSize))
                    else { return nil }
                }
            case kAdditionalStreamsInfo:
                guard parseStreamsInfo(&reader) != nil else { return nil }
            case kMainStreamsInfo:
                guard let parsed = parseStreamsInfo(&reader) else { return nil }
                mainStreams = parsed
            case kFilesInfo:
                guard let parsed = parseFilesInfo(
                    &reader,
                    streamSizes: mainStreams?.substreamSizes ?? [],
                    hasEncryptedContent: mainStreams?.usesAES ?? false
                ) else { return nil }
                filesEntries = parsed
            default:
                return nil
            }
        }
        return nil
    }

    private static func parseStreamsInfo(_ reader: inout ByteReader) -> StreamsInfo? {
        var info = StreamsInfo()
        var parsedSubStreams = false

        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                if !parsedSubStreams {
                    info.substreamSizes = info.folders.map(\.finalUnpackSize)
                }
                return info
            case kPackInfo:
                guard parsePackInfo(&reader, into: &info) else { return nil }
            case kUnpackInfo:
                guard parseUnpackInfo(&reader, into: &info) else { return nil }
            case kSubStreamsInfo:
                guard parseSubStreamsInfo(&reader, into: &info) else { return nil }
                parsedSubStreams = true
            default:
                return nil
            }
        }
        return nil
    }

    private static func parsePackInfo(_ reader: inout ByteReader, into info: inout StreamsInfo) -> Bool {
        guard let packPos = reader.readSevenZipNumber(),
              let numPackStreams = reader.readSevenZipNumber(),
              numPackStreams <= 100_000
        else {
            return false
        }
        info.packPos = packPos

        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                return true
            case kSize:
                var sizes: [UInt64] = []
                sizes.reserveCapacity(Int(numPackStreams))
                for _ in 0..<numPackStreams {
                    guard let size = reader.readSevenZipNumber() else { return false }
                    sizes.append(size)
                }
                info.packSizes = sizes
            case kCRC:
                guard skipDigests(&reader, count: numPackStreams) != nil else { return false }
            default:
                return false
            }
        }
        return false
    }

    private static func parseUnpackInfo(_ reader: inout ByteReader, into info: inout StreamsInfo) -> Bool {
        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                return true
            case kFolder:
                guard let numFolders = reader.readSevenZipNumber(),
                      numFolders <= 50_000,
                      let external = reader.readByte(),
                      external == 0
                else {
                    return false
                }

                var folders: [FolderInfo] = []
                folders.reserveCapacity(Int(numFolders))

                for _ in 0..<numFolders {
                    guard let numCoders = reader.readSevenZipNumber(), numCoders <= 64 else {
                        return false
                    }
                    var coders: [CoderInfo] = []
                    var totalInStreams: UInt64 = 0
                    var totalOutStreams: UInt64 = 0

                    for _ in 0..<numCoders {
                        guard let flags = reader.readByte() else { return false }
                        let codecIDSize = Int(flags & 0x0F)
                        let isComplex = (flags & 0x10) != 0
                        let hasAttributes = (flags & 0x20) != 0

                        guard let codecID = reader.readBytes(codecIDSize) else { return false }

                        let inStreams: UInt64
                        let outStreams: UInt64
                        if isComplex {
                            guard let inS = reader.readSevenZipNumber(),
                                  let outS = reader.readSevenZipNumber(),
                                  inS <= 10_000,
                                  outS <= 10_000
                            else {
                                return false
                            }
                            inStreams = inS
                            outStreams = outS
                        } else {
                            inStreams = 1
                            outStreams = 1
                        }

                        let (nextIn, overflowIn) = totalInStreams.addingReportingOverflow(inStreams)
                        let (nextOut, overflowOut) = totalOutStreams.addingReportingOverflow(outStreams)
                        guard !overflowIn, !overflowOut, nextIn <= 10_000, nextOut <= 10_000 else {
                            return false
                        }
                        totalInStreams = nextIn
                        totalOutStreams = nextOut

                        var properties: [UInt8] = []
                        if hasAttributes {
                            guard let propSize = reader.readSevenZipNumber(),
                                  propSize <= 1024 * 1024,
                                  let propBytes = reader.readBytes(Int(propSize))
                            else {
                                return false
                            }
                            properties = propBytes
                        }

                        coders.append(
                            CoderInfo(
                                codecID: codecID,
                                properties: properties,
                                inStreams: inStreams,
                                outStreams: outStreams
                            )
                        )
                    }

                    let bindPairs = totalOutStreams > 0 ? (totalOutStreams - 1) : 0
                    guard bindPairs <= 10_000 else { return false }
                    var boundOutStreams = Set<UInt64>()
                    for _ in 0..<bindPairs {
                        guard reader.readSevenZipNumber() != nil,
                              let outIndex = reader.readSevenZipNumber()
                        else { return false }
                        boundOutStreams.insert(outIndex)
                    }
                    if totalInStreams > bindPairs + 1 {
                        let packedCount = totalInStreams - bindPairs
                        guard packedCount <= 10_000 else { return false }
                        for _ in 0..<packedCount {
                            guard reader.readSevenZipNumber() != nil else { return false }
                        }
                    }

                    folders.append(
                        FolderInfo(
                            coders: coders,
                            totalOutStreams: totalOutStreams,
                            boundOutStreams: boundOutStreams
                        )
                    )
                }
                info.folders = folders

            case kCodersUnpackSize:
                for idx in 0..<info.folders.count {
                    let outCount = Int(info.folders[idx].totalOutStreams)
                    var sizes: [UInt64] = []
                    sizes.reserveCapacity(outCount)
                    for _ in 0..<outCount {
                        guard let size = reader.readSevenZipNumber() else { return false }
                        sizes.append(size)
                    }
                    info.folders[idx].unpackSizes = sizes
                }

            case kCRC:
                guard let definedFlags = skipDigests(&reader, count: UInt64(info.folders.count)) else {
                    return false
                }
                for idx in 0..<min(info.folders.count, definedFlags.count) {
                    info.folders[idx].hasCRC = definedFlags[idx]
                }

            default:
                return false
            }
        }
        return false
    }

    private static func parseSubStreamsInfo(_ reader: inout ByteReader, into info: inout StreamsInfo) -> Bool {
        var numSubStreamsPerFolder = Array(repeating: UInt64(1), count: info.folders.count)
        var parsedSizes = false

        while let propID = reader.readByte() {
            switch propID {
            case kEnd:
                if !parsedSizes {
                    info.substreamSizes = info.folders.map(\.finalUnpackSize)
                }
                return true

            case kNumUnpackStream:
                for idx in 0..<info.folders.count {
                    guard let count = reader.readSevenZipNumber(), count <= UInt64(maxSevenZipEntries) else {
                        return false
                    }
                    numSubStreamsPerFolder[idx] = count
                }

            case kSize:
                var allSizes: [UInt64] = []
                for idx in 0..<info.folders.count {
                    let count = numSubStreamsPerFolder[idx]
                    if count == 0 { continue }
                    let folderTotal = info.folders[idx].finalUnpackSize
                    var sum: UInt64 = 0
                    if count > 1 {
                        for _ in 0..<(count - 1) {
                            guard let subSize = reader.readSevenZipNumber() else { return false }
                            allSizes.append(subSize)
                            let (nextSum, ov) = sum.addingReportingOverflow(subSize)
                            if ov { return false }
                            sum = nextSum
                        }
                    }
                    let lastSize = folderTotal >= sum ? (folderTotal - sum) : 0
                    allSizes.append(lastSize)
                }
                info.substreamSizes = allSizes
                parsedSizes = true

            case kCRC:
                var numDigests: UInt64 = 0
                for idx in 0..<info.folders.count {
                    let count = numSubStreamsPerFolder[idx]
                    if count != 1 || !info.folders[idx].hasCRC {
                        let (next, ov) = numDigests.addingReportingOverflow(count)
                        if ov { return false }
                        numDigests = next
                    }
                }
                guard skipDigests(&reader, count: numDigests) != nil else { return false }

            default:
                return false
            }
        }
        return false
    }

    private static func parseFilesInfo(
        _ reader: inout ByteReader,
        streamSizes: [UInt64],
        hasEncryptedContent: Bool
    ) -> [ArchiveEntry]? {
        guard let rawNumFiles = reader.readSevenZipNumber(),
              rawNumFiles <= UInt64(maxSevenZipEntries)
        else {
            return nil
        }
        let numFiles = Int(rawNumFiles)

        var names: [String] = []
        var emptyStreams = Array(repeating: false, count: numFiles)
        var emptyFiles: [Bool] = []
        var antiFlags: [Bool] = []
        var mtimes: [Date?] = Array(repeating: nil, count: numFiles)
        var winAttrs: [UInt32?] = Array(repeating: nil, count: numFiles)

        while let propID = reader.readByte() {
            if propID == kEnd {
                break
            }
            guard let propSize = reader.readSevenZipNumber(),
                  propSize <= maxNextHeaderBytes,
                  let propData = reader.readData(Int(propSize))
            else {
                return nil
            }

            var sub = ByteReader(data: propData)
            switch propID {
            case kEmptyStream:
                guard let bits = sub.readBitVector(count: numFiles) else { return nil }
                emptyStreams = bits

            case kEmptyFile:
                let emptyCount = emptyStreams.filter { $0 }.count
                guard let bits = sub.readBitVector(count: emptyCount) else { return nil }
                emptyFiles = bits

            case kAnti:
                let emptyCount = emptyStreams.filter { $0 }.count
                guard let bits = sub.readBitVector(count: emptyCount) else { return nil }
                antiFlags = bits

            case kName:
                guard let external = sub.readByte(), external == 0 else { return nil }
                var parsedNames: [String] = []
                parsedNames.reserveCapacity(numFiles)
                for _ in 0..<numFiles {
                    guard let name = sub.readUTF16LEZString() else { return nil }
                    parsedNames.append(name)
                }
                names = parsedNames

            case kMTime:
                guard let defined = sub.readOptionalBitVector(count: numFiles),
                      let external = sub.readByte(),
                      external == 0
                else { continue }
                for idx in 0..<numFiles where defined[idx] {
                    guard let filetime = sub.readUInt64LE() else { break }
                    mtimes[idx] = windowsFileTimeToDate(filetime)
                }

            case kWinAttributes:
                guard let defined = sub.readOptionalBitVector(count: numFiles),
                      let external = sub.readByte(),
                      external == 0
                else { continue }
                for idx in 0..<numFiles where defined[idx] {
                    guard let attr = sub.readUInt32LE() else { break }
                    winAttrs[idx] = attr
                }

            case kDummy:
                continue

            default:
                continue
            }
        }

        guard names.count == numFiles else { return nil }

        var flatEntries: [ArchiveEntry] = []
        flatEntries.reserveCapacity(numFiles)
        var streamIndex = 0
        var emptyIndex = 0

        for idx in 0..<numFiles {
            let isEmpty = emptyStreams[idx]
            let isDirectory: Bool
            let size: UInt64

            if isEmpty {
                let isAnti = emptyIndex < antiFlags.count ? antiFlags[emptyIndex] : false
                let isEmptyFile = emptyIndex < emptyFiles.count ? emptyFiles[emptyIndex] : false
                emptyIndex += 1
                if isAnti { continue }
                isDirectory = !isEmptyFile || ((winAttrs[idx] ?? 0) & 0x10) != 0
                size = 0
            } else {
                isDirectory = ((winAttrs[idx] ?? 0) & 0x10) != 0
                size = streamIndex < streamSizes.count ? streamSizes[streamIndex] : 0
                streamIndex += 1
            }

            let cleanPath = names[idx]
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !cleanPath.isEmpty else { continue }
            let leafName = (cleanPath as NSString).lastPathComponent

            flatEntries.append(
                ArchiveEntry(
                    path: cleanPath,
                    name: leafName,
                    isDirectory: isDirectory,
                    uncompressedSize: isDirectory ? 0 : size,
                    compressedSize: nil,
                    modifiedDate: mtimes[idx],
                    isEncrypted: !isDirectory && hasEncryptedContent
                )
            )
        }

        return flatEntries
    }

    private static func windowsFileTimeToDate(_ filetime: UInt64) -> Date? {
        // Windows FILETIME: 100-nanosecond intervals since 1601-01-01T00:00:00Z.
        let unixEpochTicks: UInt64 = 116_444_736_000_000_000
        guard filetime >= unixEpochTicks else { return nil }
        let seconds = Double(filetime - unixEpochTicks) / 10_000_000.0
        return Date(timeIntervalSince1970: seconds)
    }

    private static func skipDigests(_ reader: inout ByteReader, count: UInt64) -> [Bool]? {
        guard count <= UInt64(maxSevenZipEntries),
              let defined = reader.readOptionalBitVector(count: Int(count))
        else { return nil }
        let definedCount = defined.filter { $0 }.count
        guard reader.skip(definedCount * 4) else { return nil }
        return defined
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
            guard count >= 0, count <= data.count - offset else { return nil }
            let slice = Array(data[offset..<(offset + count)])
            offset += count
            return slice
        }

        mutating func readData(_ count: Int) -> Data? {
            guard count >= 0, count <= data.count - offset else { return nil }
            let slice = data.subdata(in: offset..<(offset + count))
            offset += count
            return slice
        }

        mutating func readUInt32LE() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let value = UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
            offset += 4
            return value
        }

        mutating func readUInt64LE() -> UInt64? {
            guard offset + 8 <= data.count else { return nil }
            var value: UInt64 = 0
            for idx in 0..<8 {
                value |= UInt64(data[offset + idx]) << (8 * idx)
            }
            offset += 8
            return value
        }

        mutating func skip(_ count: Int) -> Bool {
            guard count >= 0, count <= data.count - offset else { return false }
            offset += count
            return true
        }

        mutating func readBitVector(count: Int) -> [Bool]? {
            guard count >= 0 else { return nil }
            let numBytes = (count + 7) / 8
            guard let bytes = readBytes(numBytes) else { return nil }
            var result: [Bool] = []
            result.reserveCapacity(count)
            for idx in 0..<count {
                let mask: UInt8 = 0x80 >> (idx % 8)
                result.append((bytes[idx / 8] & mask) != 0)
            }
            return result
        }

        mutating func readOptionalBitVector(count: Int) -> [Bool]? {
            guard let allAreDefined = readByte() else { return nil }
            if allAreDefined != 0 {
                return Array(repeating: true, count: count)
            }
            return readBitVector(count: count)
        }

        mutating func readUTF16LEZString() -> String? {
            var units: [UInt16] = []
            while offset + 2 <= data.count {
                let unit = UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
                offset += 2
                if unit == 0 {
                    return String(decoding: units, as: UTF16.self)
                }
                units.append(unit)
            }
            return nil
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
