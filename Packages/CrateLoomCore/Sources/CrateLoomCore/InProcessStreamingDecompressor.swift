import Darwin
import Foundation

/// Streaming decompression state machine backed by system (`libz`, `libbz2`) and
/// bundled (`liblzma`, `libzstd`) dynamic libraries loaded via `dlopen`/`dlsym`.
///
/// Designed for zero-subprocess, App-Sandbox-safe Quick Look inspection (`ADR-0007`).
/// All C ABI structs are passed as raw byte buffers with verified arm64 macOS offsets.
enum InProcessStreamingDecompressor {
    enum CompressionKind: Sendable {
        case gzip
        case bzip2
        case xz
        case zstd
    }

    enum SevenZipCodec: Sendable {
        case copy
        case lzma1(properties: [UInt8])
        case lzma2(properties: [UInt8])
    }

    private static let chunkBytes = 512 * 1024
    private static let maxSevenZipHeaderBytes = 32 * 1024 * 1024

    /// Streams decompressed 64 KB chunks from `url` to `onChunk`.
    /// Returning `false` from `onChunk` stops decompression immediately (early-stop budget or target entry extracted).
    /// Optional `onBytesRead` reports `(compressedBytesRead, totalCompressedBytes)` after each input read.
    /// Returns `true` if decompression initialized and processed without fatal decoder error.
    static func streamDecompress(
        url: URL,
        kind: CompressionKind,
        onBytesRead: ((UInt64, UInt64) -> Void)? = nil,
        onChunk: (Data) -> Bool
    ) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }

        let totalBytes: UInt64 = (try? handle.seekToEnd()) ?? 0
        _ = try? handle.seek(toOffset: 0)
        var bytesRead: UInt64 = 0

        let readNextChunk: () -> Data = {
            let chunk = (try? handle.read(upToCount: chunkBytes)) ?? Data()
            if !chunk.isEmpty {
                bytesRead += UInt64(chunk.count)
                onBytesRead?(bytesRead, totalBytes)
            }
            return chunk
        }

        switch kind {
        case .gzip:
            return streamGzip(readNextChunk: readNextChunk, onChunk: onChunk)
        case .bzip2:
            return streamBzip2(readNextChunk: readNextChunk, onChunk: onChunk)
        case .xz:
            return streamXz(readNextChunk: readNextChunk, onChunk: onChunk)
        case .zstd:
            return streamZstd(readNextChunk: readNextChunk, onChunk: onChunk)
        }
    }

    /// Decompresses a single in-memory 7z `kEncodedHeader` stream (Copy, LZMA1, or LZMA2).
    static func decompressSevenZipHeader(
        compressedData: Data,
        expectedUnpackedSize: UInt64,
        codec: SevenZipCodec
    ) -> Data? {
        guard expectedUnpackedSize > 0, expectedUnpackedSize <= UInt64(maxSevenZipHeaderBytes) else {
            return nil
        }
        let targetSize = Int(expectedUnpackedSize)

        switch codec {
        case .copy:
            guard compressedData.count >= targetSize else { return nil }
            return Data(compressedData.prefix(targetSize))

        case .lzma1(let properties):
            return decompressRawLzma(
                compressedData: compressedData,
                expectedSize: targetSize,
                filterID: 0x4000_0000_0000_0001, // LZMA_FILTER_LZMA1
                properties: properties
            )

        case .lzma2(let properties):
            return decompressRawLzma(
                compressedData: compressedData,
                expectedSize: targetSize,
                filterID: 0x21, // LZMA_FILTER_LZMA2
                properties: properties
            )
        }
    }

    // MARK: - Dynamic Library Resolution

    private static func candidateDylibPaths(name: String, homebrewFormula: String) -> [String] {
        var paths: [String] = []
        let bundle = Bundle.main

        if let frameworks = bundle.privateFrameworksURL {
            paths.append(frameworks.appendingPathComponent(name).path)
        }
        let bundleURL = bundle.bundleURL
        paths.append(bundleURL.appendingPathComponent("Contents/Frameworks/\(name)").path)
        paths.append(bundleURL.appendingPathComponent("Contents/Helpers/\(name)").path)

        // When running inside CrateLoom.app/Contents/PlugIns/CrateLoomQuickLook.appex
        if bundleURL.pathExtension == "appex" {
            let containingApp = bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            paths.append(containingApp.appendingPathComponent("Contents/Helpers/\(name)").path)
            paths.append(containingApp.appendingPathComponent("Contents/Frameworks/\(name)").path)
        }

        // Development / `swift test` Homebrew fallbacks
        paths.append("/opt/homebrew/opt/\(homebrewFormula)/lib/\(name)")
        paths.append("/opt/homebrew/lib/\(name)")
        paths.append("/usr/local/opt/\(homebrewFormula)/lib/\(name)")
        paths.append("/usr/local/lib/\(name)")
        return paths
    }

    private static func openDylib(candidates: [String]) -> UnsafeMutableRawPointer? {
        for path in candidates {
            if let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) {
                return handle
            }
        }
        return nil
    }

    // MARK: - libz (gzip)

    private final class ZlibAPI: @unchecked Sendable {
        typealias InflateInit2Fn = @convention(c) (UnsafeMutableRawPointer, Int32, UnsafePointer<CChar>, Int32) -> Int32
        typealias InflateFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
        typealias InflateResetFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
        typealias InflateEndFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

        let inflateInit2: InflateInit2Fn
        let inflate: InflateFn
        let inflateReset: InflateResetFn
        let inflateEnd: InflateEndFn

        static let shared: ZlibAPI? = ZlibAPI()

        private init?() {
            guard let handle = dlopen("/usr/lib/libz.1.dylib", RTLD_LAZY | RTLD_LOCAL) else { return nil }
            guard let sInit = dlsym(handle, "inflateInit2_"),
                  let sInflate = dlsym(handle, "inflate"),
                  let sReset = dlsym(handle, "inflateReset"),
                  let sEnd = dlsym(handle, "inflateEnd")
            else {
                dlclose(handle)
                return nil
            }
            self.inflateInit2 = unsafeBitCast(sInit, to: InflateInit2Fn.self)
            self.inflate = unsafeBitCast(sInflate, to: InflateFn.self)
            self.inflateReset = unsafeBitCast(sReset, to: InflateResetFn.self)
            self.inflateEnd = unsafeBitCast(sEnd, to: InflateEndFn.self)
        }
    }

    private static func streamGzip(readNextChunk: () -> Data, onChunk: (Data) -> Bool) -> Bool {
        guard let api = ZlibAPI.shared else { return false }

        // Verified arm64 macOS ABI: sizeof(z_stream) == 112
        // next_in: 0, avail_in: 8 (UInt32), next_out: 24, avail_out: 32 (UInt32)
        let streamSize = 112
        let stream = UnsafeMutableRawPointer.allocate(byteCount: streamSize, alignment: 8)
        stream.initializeMemory(as: UInt8.self, repeating: 0, count: streamSize)
        defer { stream.deallocate() }

        let initRet = "1.2.12".withCString { ver in
            api.inflateInit2(stream, 47, ver, Int32(streamSize)) // 15 + 32 = auto gzip/zlib
        }
        guard initRet == 0 else { return false }
        defer { _ = api.inflateEnd(stream) }

        var outBuffer = [UInt8](repeating: 0, count: chunkBytes)
        var sawInput = false
        var completedMember = false
        var stoppedEarly = false
        var decoderFailed = false

        while !stoppedEarly && !decoderFailed {
            let inputData = readNextChunk()
            if inputData.isEmpty {
                break
            }
            sawInput = true

            if completedMember {
                guard api.inflateReset(stream) == 0 else {
                    decoderFailed = true
                    break
                }
                completedMember = false
            }

            inputData.withUnsafeBytes { inRaw in
                guard let inBase = inRaw.baseAddress else {
                    decoderFailed = true
                    return
                }
                stream.storeBytes(of: inBase, toByteOffset: 0, as: UnsafeRawPointer.self)
                stream.storeBytes(of: UInt32(inputData.count), toByteOffset: 8, as: UInt32.self)

                while !stoppedEarly && !decoderFailed {
                    let produced = outBuffer.withUnsafeMutableBytes { outRaw -> (status: Int32, count: Int, availOut: Int) in
                        guard let outBase = outRaw.baseAddress else { return (-1, 0, chunkBytes) }
                        stream.storeBytes(of: outBase, toByteOffset: 24, as: UnsafeMutableRawPointer.self)
                        stream.storeBytes(of: UInt32(chunkBytes), toByteOffset: 32, as: UInt32.self)
                        let status = api.inflate(stream, 0) // Z_NO_FLUSH
                        let availOut = Int(stream.load(fromByteOffset: 32, as: UInt32.self))
                        return (status, chunkBytes - availOut, availOut)
                    }

                    if produced.count > 0 {
                        if !onChunk(Data(outBuffer[0..<produced.count])) {
                            stoppedEarly = true
                            return
                        }
                    }

                    if produced.status == 1 { // Z_STREAM_END
                        let availIn = stream.load(fromByteOffset: 8, as: UInt32.self)
                        if availIn > 0 {
                            guard api.inflateReset(stream) == 0 else {
                                decoderFailed = true
                                return
                            }
                            continue
                        }
                        completedMember = true
                        return
                    }
                    if produced.status == -5 { // Z_BUF_ERROR: need more input
                        return
                    }
                    if produced.status != 0 { // Fatal zlib error (e.g. Z_DATA_ERROR)
                        decoderFailed = true
                        return
                    }

                    // Keep draining while input remains OR output buffer was completely filled.
                    let availIn = stream.load(fromByteOffset: 8, as: UInt32.self)
                    if availIn == 0 && produced.availOut > 0 {
                        return
                    }
                }
            }
        }
        return sawInput && !decoderFailed && (completedMember || stoppedEarly)
    }

    // MARK: - libbz2 (bzip2)

    private final class Bzip2API: @unchecked Sendable {
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Int32, Int32) -> Int32
        typealias DecompressFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
        typealias EndFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

        let decompressInit: InitFn
        let decompress: DecompressFn
        let decompressEnd: EndFn

        static let shared: Bzip2API? = Bzip2API()

        private init?() {
            guard let handle = dlopen("/usr/lib/libbz2.1.0.dylib", RTLD_LAZY | RTLD_LOCAL) else { return nil }
            guard let sInit = dlsym(handle, "BZ2_bzDecompressInit"),
                  let sDecomp = dlsym(handle, "BZ2_bzDecompress"),
                  let sEnd = dlsym(handle, "BZ2_bzDecompressEnd")
            else {
                dlclose(handle)
                return nil
            }
            self.decompressInit = unsafeBitCast(sInit, to: InitFn.self)
            self.decompress = unsafeBitCast(sDecomp, to: DecompressFn.self)
            self.decompressEnd = unsafeBitCast(sEnd, to: EndFn.self)
        }
    }

    private static func streamBzip2(readNextChunk: () -> Data, onChunk: (Data) -> Bool) -> Bool {
        guard let api = Bzip2API.shared else { return false }

        // Verified arm64 macOS ABI: sizeof(bz_stream) == 80
        // next_in: 0, avail_in: 8 (UInt32), next_out: 24, avail_out: 32 (UInt32)
        let streamSize = 80
        let stream = UnsafeMutableRawPointer.allocate(byteCount: streamSize, alignment: 8)
        stream.initializeMemory(as: UInt8.self, repeating: 0, count: streamSize)
        defer { stream.deallocate() }

        guard api.decompressInit(stream, 0, 0) == 0 else { return false }
        defer { _ = api.decompressEnd(stream) }

        var outBuffer = [UInt8](repeating: 0, count: chunkBytes)
        var sawInput = false
        var completedMember = false
        var stoppedEarly = false
        var decoderFailed = false

        func resetBzip2Stream() -> Bool {
            let nextIn = stream.load(fromByteOffset: 0, as: UnsafeRawPointer?.self)
            let availIn = stream.load(fromByteOffset: 8, as: UInt32.self)
            _ = api.decompressEnd(stream)
            stream.initializeMemory(as: UInt8.self, repeating: 0, count: streamSize)
            guard api.decompressInit(stream, 0, 0) == 0 else { return false }
            if let nextIn {
                stream.storeBytes(of: nextIn, toByteOffset: 0, as: UnsafeRawPointer.self)
            }
            stream.storeBytes(of: availIn, toByteOffset: 8, as: UInt32.self)
            return true
        }

        while !stoppedEarly && !decoderFailed {
            let inputData = readNextChunk()
            if inputData.isEmpty {
                break
            }
            sawInput = true

            if completedMember {
                guard resetBzip2Stream() else {
                    decoderFailed = true
                    break
                }
                completedMember = false
            }

            inputData.withUnsafeBytes { inRaw in
                guard let inBase = inRaw.baseAddress else {
                    decoderFailed = true
                    return
                }
                stream.storeBytes(of: inBase, toByteOffset: 0, as: UnsafeRawPointer.self)
                stream.storeBytes(of: UInt32(inputData.count), toByteOffset: 8, as: UInt32.self)

                while !stoppedEarly && !decoderFailed {
                    let produced = outBuffer.withUnsafeMutableBytes { outRaw -> (status: Int32, count: Int, availOut: Int) in
                        guard let outBase = outRaw.baseAddress else { return (-1, 0, chunkBytes) }
                        stream.storeBytes(of: outBase, toByteOffset: 24, as: UnsafeMutableRawPointer.self)
                        stream.storeBytes(of: UInt32(chunkBytes), toByteOffset: 32, as: UInt32.self)
                        let status = api.decompress(stream)
                        let availOut = Int(stream.load(fromByteOffset: 32, as: UInt32.self))
                        return (status, chunkBytes - availOut, availOut)
                    }

                    if produced.count > 0 {
                        if !onChunk(Data(outBuffer[0..<produced.count])) {
                            stoppedEarly = true
                            return
                        }
                    }

                    if produced.status == 4 { // BZ_STREAM_END
                        let availIn = stream.load(fromByteOffset: 8, as: UInt32.self)
                        if availIn > 0 {
                            guard resetBzip2Stream() else {
                                decoderFailed = true
                                return
                            }
                            continue
                        }
                        completedMember = true
                        return
                    }
                    if produced.status != 0 { // Fatal bzip2 error
                        decoderFailed = true
                        return
                    }

                    // Keep draining while input remains OR output buffer was completely filled.
                    let availIn = stream.load(fromByteOffset: 8, as: UInt32.self)
                    if availIn == 0 && produced.availOut > 0 {
                        return
                    }
                }
            }
        }
        return sawInput && !decoderFailed && (completedMember || stoppedEarly)
    }

    // MARK: - liblzma (xz + raw LZMA1/LZMA2 for 7z)

    private final class LzmaAPI: @unchecked Sendable {
        typealias StreamDecoderFn = @convention(c) (UnsafeMutableRawPointer, UInt64, UInt32) -> Int32
        typealias PropsDecodeFn = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer?, UnsafePointer<UInt8>, Int) -> Int32
        typealias RawDecoderFn = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Int32
        typealias CodeFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
        typealias EndFn = @convention(c) (UnsafeMutableRawPointer) -> Void

        let streamDecoder: StreamDecoderFn
        let propertiesDecode: PropsDecodeFn
        let rawDecoder: RawDecoderFn
        let code: CodeFn
        let end: EndFn

        static let shared: LzmaAPI? = LzmaAPI()

        private init?() {
            let candidates = InProcessStreamingDecompressor.candidateDylibPaths(
                name: "liblzma.5.dylib",
                homebrewFormula: "xz"
            )
            guard let handle = InProcessStreamingDecompressor.openDylib(candidates: candidates) else { return nil }
            guard let sStream = dlsym(handle, "lzma_stream_decoder"),
                  let sProps = dlsym(handle, "lzma_properties_decode"),
                  let sRaw = dlsym(handle, "lzma_raw_decoder"),
                  let sCode = dlsym(handle, "lzma_code"),
                  let sEnd = dlsym(handle, "lzma_end")
            else {
                dlclose(handle)
                return nil
            }

            self.streamDecoder = unsafeBitCast(sStream, to: StreamDecoderFn.self)
            self.propertiesDecode = unsafeBitCast(sProps, to: PropsDecodeFn.self)
            self.rawDecoder = unsafeBitCast(sRaw, to: RawDecoderFn.self)
            self.code = unsafeBitCast(sCode, to: CodeFn.self)
            self.end = unsafeBitCast(sEnd, to: EndFn.self)
        }
    }

    private static func streamXz(readNextChunk: () -> Data, onChunk: (Data) -> Bool) -> Bool {
        guard let api = LzmaAPI.shared else { return false }

        // Verified arm64 macOS ABI: sizeof(lzma_stream) == 136
        // next_in: 0, avail_in: 8 (Int), next_out: 24, avail_out: 32 (Int)
        let streamSize = 136
        let stream = UnsafeMutableRawPointer.allocate(byteCount: streamSize, alignment: 8)
        stream.initializeMemory(as: UInt8.self, repeating: 0, count: streamSize)
        defer { stream.deallocate() }

        let memlimit: UInt64 = 128 * 1024 * 1024
        guard api.streamDecoder(stream, memlimit, 0x08) == 0 else { return false } // LZMA_CONCATENATED
        defer { api.end(stream) }

        var outBuffer = [UInt8](repeating: 0, count: chunkBytes)
        var sawInput = false
        var stoppedEarly = false

        while !stoppedEarly {
            let inputData = readNextChunk()
            let action: Int32 = inputData.isEmpty ? 3 : 0 // LZMA_FINISH : LZMA_RUN
            if !inputData.isEmpty {
                sawInput = true
            }

            let stepOK: Bool = inputData.withUnsafeBytes { inRaw -> Bool in
                if let inBase = inRaw.baseAddress, !inputData.isEmpty {
                    stream.storeBytes(of: inBase, toByteOffset: 0, as: UnsafeRawPointer.self)
                    stream.storeBytes(of: inputData.count, toByteOffset: 8, as: Int.self)
                } else {
                    stream.storeBytes(of: 0, toByteOffset: 8, as: Int.self)
                }

                while true {
                    let produced = outBuffer.withUnsafeMutableBytes { outRaw -> (status: Int32, count: Int) in
                        guard let outBase = outRaw.baseAddress else { return (-1, 0) }
                        stream.storeBytes(of: outBase, toByteOffset: 24, as: UnsafeMutableRawPointer.self)
                        stream.storeBytes(of: chunkBytes, toByteOffset: 32, as: Int.self)
                        let status = api.code(stream, action)
                        let availOut = stream.load(fromByteOffset: 32, as: Int.self)
                        return (status, chunkBytes - availOut)
                    }

                    if produced.count > 0 {
                        if !onChunk(Data(outBuffer[0..<produced.count])) {
                            stoppedEarly = true
                            return true
                        }
                    }

                    if produced.status == 1 { // LZMA_STREAM_END
                        stoppedEarly = true
                        return true
                    }
                    if produced.status != 0 { // LZMA_OK
                        return false
                    }

                    let availIn = stream.load(fromByteOffset: 8, as: Int.self)
                    let availOut = stream.load(fromByteOffset: 32, as: Int.self)
                    if action == 0 && availIn == 0 && availOut > 0 {
                        return true
                    }
                    if action == 3 && availOut == chunkBytes {
                        return true
                    }
                }
            }

            if !stepOK {
                return false
            }
            if inputData.isEmpty {
                break
            }
        }
        return sawInput
    }

    private static let maxRawLzmaDictionaryBytes: UInt64 = 64 * 1024 * 1024

    static func validatedRawLzmaDictionarySize(filterID: UInt64, properties: [UInt8]) -> UInt64? {
        if filterID == 0x4000_0000_0000_0001 { // LZMA_FILTER_LZMA1
            guard properties.count == 5, properties[0] <= 224 else { return nil }
            let dict = UInt64(properties[1])
                | (UInt64(properties[2]) << 8)
                | (UInt64(properties[3]) << 16)
                | (UInt64(properties[4]) << 24)
            return dict <= maxRawLzmaDictionaryBytes ? dict : nil
        } else if filterID == 0x21 { // LZMA_FILTER_LZMA2
            guard properties.count == 1 else { return nil }
            let p = properties[0]
            guard p < 40 else { return nil } // 40 == 4 GiB, >40 invalid
            let dict = UInt64(2 | (p & 1)) << UInt64((p / 2) + 11)
            return dict <= maxRawLzmaDictionaryBytes ? dict : nil
        }
        return nil
    }

    private static func decompressRawLzma(
        compressedData: Data,
        expectedSize: Int,
        filterID: UInt64,
        properties: [UInt8]
    ) -> Data? {
        guard let api = LzmaAPI.shared,
              validatedRawLzmaDictionarySize(filterID: filterID, properties: properties) != nil
        else {
            return nil
        }

        // Verified arm64 macOS ABI: sizeof(lzma_filter) == 16 (id: 0 UInt64, options: 8 UnsafeMutableRawPointer?)
        // Allocate 2-element filter array: [activeFilter, terminator(LZMA_VLI_UNKNOWN)].
        let filtersBuf = UnsafeMutableRawPointer.allocate(byteCount: 32, alignment: 8)
        filtersBuf.initializeMemory(as: UInt8.self, repeating: 0, count: 32)
        defer { filtersBuf.deallocate() }

        filtersBuf.storeBytes(of: filterID, toByteOffset: 0, as: UInt64.self)
        filtersBuf.storeBytes(of: UInt64.max, toByteOffset: 16, as: UInt64.self) // LZMA_VLI_UNKNOWN

        let propStatus = properties.withUnsafeBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return -1 }
            return api.propertiesDecode(filtersBuf, nil, base, properties.count)
        }
        guard propStatus == 0 else { return nil }
        defer {
            if let opts = filtersBuf.load(fromByteOffset: 8, as: UnsafeMutableRawPointer?.self) {
                free(opts)
            }
        }

        let streamSize = 136
        let stream = UnsafeMutableRawPointer.allocate(byteCount: streamSize, alignment: 8)
        stream.initializeMemory(as: UInt8.self, repeating: 0, count: streamSize)
        defer { stream.deallocate() }

        guard api.rawDecoder(stream, filtersBuf) == 0 else { return nil }
        defer { api.end(stream) }

        var output = Data(count: expectedSize)
        let decodedCount: Int? = compressedData.withUnsafeBytes { inRaw in
            output.withUnsafeMutableBytes { outRaw in
                guard let inBase = inRaw.baseAddress, let outBase = outRaw.baseAddress else {
                    return nil
                }
                stream.storeBytes(of: inBase, toByteOffset: 0, as: UnsafeRawPointer.self)
                stream.storeBytes(of: compressedData.count, toByteOffset: 8, as: Int.self)
                stream.storeBytes(of: outBase, toByteOffset: 24, as: UnsafeMutableRawPointer.self)
                stream.storeBytes(of: expectedSize, toByteOffset: 32, as: Int.self)

                let status = api.code(stream, 3) // LZMA_FINISH
                let availOut = stream.load(fromByteOffset: 32, as: Int.self)
                let produced = expectedSize - availOut
                // Raw LZMA1 streams in 7z may omit the end-of-payload marker, returning LZMA_OK once `expectedSize` bytes are written.
                if (status == 0 || status == 1) && produced == expectedSize {
                    return produced
                }
                return nil
            }
        }
        guard decodedCount == expectedSize else { return nil }
        return output
    }

    // MARK: - libzstd (zstd)

    private final class ZstdAPI: @unchecked Sendable {
        typealias CreateFn = @convention(c) () -> UnsafeMutableRawPointer?
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer) -> Int
        typealias DecompressFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int
        typealias FreeFn = @convention(c) (UnsafeMutableRawPointer) -> Int
        typealias IsErrorFn = @convention(c) (Int) -> UInt32

        let createDStream: CreateFn
        let initDStream: InitFn
        let decompressStream: DecompressFn
        let freeDStream: FreeFn
        let isError: IsErrorFn

        static let shared: ZstdAPI? = ZstdAPI()

        private init?() {
            let candidates = InProcessStreamingDecompressor.candidateDylibPaths(
                name: "libzstd.1.dylib",
                homebrewFormula: "zstd"
            )
            guard let handle = InProcessStreamingDecompressor.openDylib(candidates: candidates) else { return nil }
            guard let sCreate = dlsym(handle, "ZSTD_createDStream"),
                  let sInit = dlsym(handle, "ZSTD_initDStream"),
                  let sDecomp = dlsym(handle, "ZSTD_decompressStream"),
                  let sFree = dlsym(handle, "ZSTD_freeDStream"),
                  let sErr = dlsym(handle, "ZSTD_isError")
            else {
                dlclose(handle)
                return nil
            }

            self.createDStream = unsafeBitCast(sCreate, to: CreateFn.self)
            self.initDStream = unsafeBitCast(sInit, to: InitFn.self)
            self.decompressStream = unsafeBitCast(sDecomp, to: DecompressFn.self)
            self.freeDStream = unsafeBitCast(sFree, to: FreeFn.self)
            self.isError = unsafeBitCast(sErr, to: IsErrorFn.self)
        }
    }

    private static func streamZstd(readNextChunk: () -> Data, onChunk: (Data) -> Bool) -> Bool {
        guard let api = ZstdAPI.shared,
              let dstream = api.createDStream()
        else { return false }
        defer { _ = api.freeDStream(dstream) }

        guard api.isError(api.initDStream(dstream)) == 0 else { return false }

        // Verified arm64 macOS ABI: sizeof(ZSTD_inBuffer) == sizeof(ZSTD_outBuffer) == 24
        // src/dst: 0 (ptr), size: 8 (Int), pos: 16 (Int)
        let inBuf = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: 8)
        let outBuf = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: 8)
        defer {
            inBuf.deallocate()
            outBuf.deallocate()
        }

        var outStorage = [UInt8](repeating: 0, count: chunkBytes)
        var sawInput = false
        var stoppedEarly = false

        var lastZstdCode: Int = 1
        while !stoppedEarly {
            let inputData = readNextChunk()
            if inputData.isEmpty { break }
            sawInput = true
            let stepOK = inputData.withUnsafeBytes { inRaw -> Bool in
                guard let inBase = inRaw.baseAddress else { return false }
                inBuf.storeBytes(of: inBase, toByteOffset: 0, as: UnsafeRawPointer.self)
                inBuf.storeBytes(of: inputData.count, toByteOffset: 8, as: Int.self)
                inBuf.storeBytes(of: 0, toByteOffset: 16, as: Int.self)

                while true {
                    let result = outStorage.withUnsafeMutableBytes { outRaw -> (code: Int, produced: Int) in
                        guard let outBase = outRaw.baseAddress else { return (1, 0) }
                        outBuf.storeBytes(of: outBase, toByteOffset: 0, as: UnsafeMutableRawPointer.self)
                        outBuf.storeBytes(of: chunkBytes, toByteOffset: 8, as: Int.self)
                        outBuf.storeBytes(of: 0, toByteOffset: 16, as: Int.self)
                        let code = api.decompressStream(dstream, outBuf, inBuf)
                        let pos = outBuf.load(fromByteOffset: 16, as: Int.self)
                        return (code, pos)
                    }

                    if api.isError(result.code) != 0 {
                        return false
                    }
                    lastZstdCode = result.code
                    if result.produced > 0 {
                        if !onChunk(Data(outStorage[0..<result.produced])) {
                            stoppedEarly = true
                            return true
                        }
                    }

                    // Keep draining while input remains OR output buffer was completely filled (zstd may have buffered output).
                    let inPos = inBuf.load(fromByteOffset: 16, as: Int.self)
                    if inPos >= inputData.count && result.produced < chunkBytes {
                        return true
                    }
                }
            }
            if !stepOK {
                return false
            }
        }
        return sawInput && (stoppedEarly || lastZstdCode == 0)
    }
}
