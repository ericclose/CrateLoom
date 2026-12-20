import Darwin
import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Deterministic Property-Based & Fuzz Tests for Historical Bugfixes (#55)")
struct PropertyAndFuzzTests {

    /// Deterministic SplitMix64 PRNG so every property/fuzz case is 100% reproducible in CI.
    private struct SeededRNG: RandomNumberGenerator {
        private var state: UInt64

        init(seed: UInt64) {
            self.state = seed
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func nextInt(in range: ClosedRange<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound + 1)
            return range.lowerBound + Int(next() % span)
        }

        mutating func nextBool() -> Bool {
            (next() & 1) == 1
        }

        mutating func nextBytes(count: Int) -> Data {
            var bytes = [UInt8](repeating: 0, count: count)
            for idx in 0..<count {
                bytes[idx] = UInt8(truncatingIfNeeded: next())
            }
            return Data(bytes)
        }

        mutating func pick<T>(_ items: [T]) -> T {
            items[nextInt(in: 0...(items.count - 1))]
        }
    }

    // MARK: - 1. Binary Parser Fuzzing (ZIP64, TAR, RAR4/5, 7z)

    @Test("Binary parsers terminate cleanly without traps or overflows on seeded random & boundary-mutated buffers")
    func binaryParsersHandleSeededFuzzAndUInt64MaxBoundaries() throws {
        let tempDir = try TestSupport.makeTempDir(prefix: "ParserFuzz")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0001)
        let url = tempDir.appendingPathComponent("fuzz.bin")

        // Magic prefixes to steer fuzzing deep into each parser's header/record branches.
        let prefixes: [[UInt8]] = [
            [],
            [0x50, 0x4B, 0x05, 0x06],                         // ZIP EOCD
            [0x50, 0x4B, 0x06, 0x06],                         // ZIP64 EOCD
            [0x50, 0x4B, 0x01, 0x02],                         // ZIP Central Directory
            [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00],       // RAR4
            [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00], // RAR5
            [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C],             // 7z
        ]

        for iteration in 0..<120 {
            var payload = Data(prefixes[iteration % prefixes.count])
            let bodyLen = rng.nextInt(in: 0...1536)
            payload.append(rng.nextBytes(count: bodyLen))

            // Inject UInt64.max / 0xFF boundary runs on every 4th iteration to stress overflow checks.
            if iteration % 4 == 0, payload.count >= 32 {
                let offset = rng.nextInt(in: 0...(payload.count - 16))
                for idx in offset..<(offset + 16) {
                    payload[idx] = 0xFF
                }
            }

            try payload.write(to: url, options: .atomic)

            // Every in-process reader must return cleanly without crashing, trapping, or hanging.
            _ = InProcessZipReader.readContents(at: url)
            _ = InProcessTarReader.readContents(at: url)
            _ = InProcessRarReader.inspect(at: url)
            _ = InProcessSevenZipInspector.inspect(at: url)
        }

        // Targeted TAR base-256 UInt64.max / negative two's complement & malformed PAX boundary checks.
        let base256Cases: [[UInt8]] = [
            [0x80, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], // UInt64.max
            [0x80, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], // > UInt64.max overflow
            [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], // negative base-256
            Array("777777777777".utf8),
            Array("999999999999".utf8),
        ]
        for raw in base256Cases {
            _ = InProcessTarReader.parseSize(Data(raw), range: 0..<12)
        }
        #expect(InProcessTarReader.parseSize(Data(base256Cases[0]), range: 0..<12) == UInt64.max)
        #expect(InProcessTarReader.parseSize(Data(base256Cases[1]), range: 0..<12) == nil)
        #expect(InProcessTarReader.parseSize(Data(base256Cases[2]), range: 0..<12) == nil)

        for _ in 0..<40 {
            let paxNoise = rng.nextBytes(count: rng.nextInt(in: 0...256))
            _ = InProcessTarReader.parsePaxRecords(paxNoise)
        }
        let malformedPax = Data("999999999999999999999 path=a\n0 path=b\n-5 path=c\n".utf8)
        #expect(InProcessTarReader.parsePaxRecords(malformedPax).isEmpty)
    }

    // MARK: - 2. Zip-Slip Link Graph Property

    @Test("validateExtractedLinks rejects iff any symlink or external hardlink escapes the extraction root")
    func zipSlipLinkGraphProperty() throws {
        let fm = FileManager.default
        let workspace = try TestSupport.makeTempDir(prefix: "LinkGraphProp")
        defer { try? fm.removeItem(at: workspace) }

        let outsideFile = workspace.appendingPathComponent("outside-secret.txt")
        try Data("secret".utf8).write(to: outsideFile)

        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0002)

        for trial in 0..<40 {
            let root = workspace.appendingPathComponent("trial_\(trial)", isDirectory: true)
            let subA = root.appendingPathComponent("a", isDirectory: true)
            let subB = subA.appendingPathComponent("b", isDirectory: true)
            try fm.createDirectory(at: subB, withIntermediateDirectories: true)

            let internalFile = root.appendingPathComponent("safe.txt")
            try Data("ok".utf8).write(to: internalFile)

            // Always plant a valid internal relative symlink.
            let internalLink = subB.appendingPathComponent("internal_link")
            try fm.createSymbolicLink(atPath: internalLink.path, withDestinationPath: "../../safe.txt")

            let injectHazard = rng.nextBool()
            if injectHazard {
                let hazardKind = rng.nextInt(in: 0...4)
                switch hazardKind {
                case 0:
                    // Relative parent traversal escaping root.
                    let link = subA.appendingPathComponent("escape_rel")
                    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../../outside-secret.txt")
                case 1:
                    // Absolute symlink targeting system path.
                    let link = root.appendingPathComponent("escape_abs")
                    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "/etc/passwd")
                case 2:
                    // Dangling escaping symlink.
                    let link = subB.appendingPathComponent("escape_dangling")
                    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../../../../nonexistent-outside")
                case 3:
                    // Two-hop chained symlink escaping root.
                    let hop1 = subA.appendingPathComponent("hop1")
                    let hop2 = root.appendingPathComponent("hop2")
                    try fm.createSymbolicLink(atPath: hop2.path, withDestinationPath: "../outside-secret.txt")
                    try fm.createSymbolicLink(atPath: hop1.path, withDestinationPath: "../hop2")
                default:
                    // Hardlink pointing to a file outside root (st_nlink > 1).
                    let hardlink = subA.appendingPathComponent("escape_hardlink")
                    try fm.linkItem(at: outsideFile, to: hardlink)
                }
            }

            if injectHazard {
                #expect(throws: ArchiveEngineError.self) {
                    try ArchiveEngine.validateExtractedLinks(in: root)
                }
            } else {
                try ArchiveEngine.validateExtractedLinks(in: root)
            }
        }
    }

    // MARK: - 3. Preview Eligibility & Cache Fragment Cleanup Property

    @Test("PreviewEligibility enforces binary denylist and 4 GiB confirmation across random (extension, size) pairs")
    func previewEligibilityProperty() async throws {
        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0003)
        let threshold = PreviewEligibility.defaultLargeFileThresholdBytes

        let denylisted = ["img", "iso", "dmg", "exe", "dll", "dylib", "apk", "pkg", "deb", "rpm", "wasm", "sqlite"]
        let previewable = ["txt", "md", "json", "swift", "pdf", "png", "jpg", "mp4", "mp3", "csv", "html", "xml"]
        let extensionlessAllowed = ["README", "LICENSE", "Makefile", "Dockerfile", "CHANGELOG"]
        let extensionlessUnknown = ["super", "vmlinuz", "boot_image", "payload_raw"]

        let candidateSizes: [UInt64] = [
            0, 1, 1024, 100 * 1024 * 1024,
            threshold - 1, threshold, threshold + 1,
            UInt64.max
        ]

        for _ in 0..<200 {
            let size = rng.pick(candidateSizes)
            let category = rng.nextInt(in: 0...3)
            switch category {
            case 0:
                let ext = rng.pick(denylisted)
                let entry = ArchiveEntry(path: "dir/file.\(ext.uppercased())", name: "file.\(ext.uppercased())", isDirectory: false, uncompressedSize: size, compressedSize: nil, modifiedDate: nil)
                #expect(PreviewEligibility.evaluate(entry: entry) == .unsupportedBinaryOrImage(fileExtension: ext))
            case 1:
                let ext = rng.pick(previewable)
                let entry = ArchiveEntry(path: "dir/file.\(ext)", name: "file.\(ext)", isDirectory: false, uncompressedSize: size, compressedSize: nil, modifiedDate: nil)
                let decision = PreviewEligibility.evaluate(entry: entry)
                if size > threshold {
                    #expect(decision == .requiresLargeFileConfirmation(uncompressedSize: size))
                } else {
                    #expect(decision == .allowed)
                }
            case 2:
                let name = rng.pick(extensionlessAllowed)
                let entry = ArchiveEntry(path: name, name: name, isDirectory: false, uncompressedSize: size, compressedSize: nil, modifiedDate: nil)
                let decision = PreviewEligibility.evaluate(entry: entry)
                if size > threshold {
                    #expect(decision == .requiresLargeFileConfirmation(uncompressedSize: size))
                } else {
                    #expect(decision == .allowed)
                }
            default:
                let name = rng.pick(extensionlessUnknown)
                let entry = ArchiveEntry(path: name, name: name, isDirectory: false, uncompressedSize: size, compressedSize: nil, modifiedDate: nil)
                #expect(PreviewEligibility.evaluate(entry: entry) == .unsupportedBinaryOrImage(fileExtension: ""))
            }
        }

        // Cache cleanup invariant: cancelled streaming extraction leaves zero partial fragments in PreviewCache.
        let sevenZip = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "PreviewCleanupProp")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcFile = tempDir.appendingPathComponent("big.txt")
        try Data(repeating: 0x41, count: 600_000).write(to: srcFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZip)
        let tarGz = try await engine.compress(
            CompressionRequest(sources: [srcFile], destinationDirectory: tempDir, archiveName: "sample", format: .tarGz)
        )

        let cache = PreviewCache(rootDirectory: tempDir.appendingPathComponent("cache", isDirectory: true))
        let sessionDir = try cache.ensureDirectory()
        defer { cache.cleanup() }

        #expect(throws: CancellationError.self) {
            _ = try InProcessTarReader.extractSingleEntryStreaming(
                "big.txt",
                from: tarGz,
                format: .tarGz,
                to: sessionDir,
                isCancelled: { true }
            )
        }
        let leftover = try FileManager.default.contentsOfDirectory(atPath: sessionDir.path)
        #expect(leftover.isEmpty)
    }

    // MARK: - 4. Progress Tracker Chunking Property (7zz & zstd)

    @Test("SevenZipProgressTracker and ZstdProgressTracker produce identical results across random 1–64 byte chunkings")
    func progressTrackerChunkingProperty() {
        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0004)

        let sevenZipStdout = "T docs/alpha.txt\nT docs/beta.md\nT docs/gamma.swift\n"
        let sevenZipStderr = " 10%\u{08} 35%\u{08} 72%\u{08} 99%\r"

        let zstdStream = """
        \rRead:     0   B /  16.0 MiB ==>  0%\r\
        Read:  4.00 MiB /  16.0 MiB ==> 25%\r\
        Read:  8.00 MiB /  16.0 MiB ==> 50%\r\
        Read: 12.00 MiB /  16.0 MiB ==> 75%\r\
        /tmp/data.bin : 12.34%   ( 16.0 MiB =>  1.97 MiB, /tmp/data.bin.zst) \n
        """

        for _ in 0..<50 {
            let szCollected = Locked<[CompressionProgress]>([])
            let szTracker = SevenZipProgressTracker { update in
                szCollected.withLock { $0.append(update) }
            }

            let stdoutChunks = splitRandomly(sevenZipStdout, rng: &rng)
            let stderrChunks = splitRandomly(sevenZipStderr, rng: &rng)
            var i = 0
            var j = 0
            while i < stdoutChunks.count || j < stderrChunks.count {
                if i < stdoutChunks.count && (j >= stderrChunks.count || rng.nextBool()) {
                    szTracker.consume(stdoutChunks[i], streamID: 0)
                    i += 1
                } else {
                    szTracker.consume(stderrChunks[j], streamID: 1)
                    j += 1
                }
            }
            szTracker.finish()

            let szUpdates = szCollected.value
            #expect(szUpdates.allSatisfy { (0...100).contains($0.percentage) })
            #expect(szUpdates.last?.percentage == 100)
            #expect(szUpdates.last?.currentEntry == "docs/gamma.swift")

            let zstdCollected = Locked<[CompressionProgress]>([])
            let zstdTracker = ZstdProgressTracker(entryName: "data.bin") { update in
                zstdCollected.withLock { $0.append(update) }
            }
            for chunk in splitRandomly(zstdStream, rng: &rng) {
                zstdTracker.consume(chunk)
            }
            zstdTracker.finish()

            let zstdPercentages = zstdCollected.value.map(\.percentage)
            #expect(zstdPercentages == [0, 25, 50, 75, 100])
        }
    }

    private func splitRandomly(_ text: String, rng: inout SeededRNG) -> [String] {
        var result: [String] = []
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let step = rng.nextInt(in: 1...64)
            let next = text.index(cursor, offsetBy: step, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[cursor..<next]))
            cursor = next
        }
        return result
    }

    // MARK: - 5. Pause/Resume Clock Monotonicity Property

    @Test("OperationPauseController activeElapsedSeconds is monotonic, constant while paused, and exact across random schedules")
    func pauseResumeClockMonotonicityProperty() {
        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0005)

        for _ in 0..<50 {
            let controller = OperationPauseController()
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            var now = start
            var expectedActive: TimeInterval = 0
            var previousReported: TimeInterval = 0
            var currentlyPaused = false

            for _ in 0..<40 {
                let delta = TimeInterval(rng.nextInt(in: 0...500)) / 100.0
                now = now.addingTimeInterval(delta)
                if !currentlyPaused {
                    expectedActive += delta
                }

                let reported = controller.activeElapsedSeconds(since: start, at: now)
                #expect(reported >= previousReported - 1e-9)
                #expect(abs(reported - expectedActive) < 1e-6)
                if currentlyPaused {
                    #expect(abs(reported - previousReported) < 1e-9)
                }
                previousReported = reported

                // Randomly toggle or issue redundant pause/resume calls.
                switch rng.nextInt(in: 0...2) {
                case 0:
                    controller.pause(at: now)
                    currentlyPaused = true
                case 1:
                    controller.resume(at: now)
                    currentlyPaused = false
                default:
                    break
                }
            }

            // Resetting the elapsed clock zeroes accumulated paused duration cleanly.
            let resetAt = now
            controller.resetElapsedClock(at: resetAt)
            let afterReset = resetAt.addingTimeInterval(2.5)
            let elapsedAfterReset = controller.activeElapsedSeconds(since: resetAt, at: afterReset)
            if currentlyPaused {
                #expect(abs(elapsedAfterReset) < 1e-9)
            } else {
                #expect(abs(elapsedAfterReset - 2.5) < 1e-6)
            }
        }
    }

    // MARK: - 6. Path Normalization Idempotence Property

    @Test("SevenZipListingParser.normalizePath is idempotent and strips all leading/trailing separators")
    func pathNormalizationIdempotenceProperty() {
        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0006)
        let prefixes = ["", "/", "///", "./", "././", "\\", ".\\", "/./"]
        let segments = ["dir", "sub folder", "中文目录", "file.txt", ".", "a\\b", "x//y"]
        let suffixes = ["", "/", "///", "\\", "\\\\"]

        for _ in 0..<300 {
            var raw = rng.pick(prefixes)
            let segCount = rng.nextInt(in: 1...4)
            var parts: [String] = []
            for _ in 0..<segCount {
                parts.append(rng.pick(segments))
            }
            raw += parts.joined(separator: rng.nextBool() ? "/" : "\\")
            raw += rng.pick(suffixes)

            let once = SevenZipListingParser.normalizePath(raw)
            let twice = SevenZipListingParser.normalizePath(once)

            #expect(once == twice)
            #expect(!once.contains("\\"))
            #expect(!once.hasPrefix("/"))
            #expect(!once.hasPrefix("./"))
            #expect(!once.hasSuffix("/"))
            #expect(once != ".")
        }
    }

    // MARK: - 7. Checksum Algorithm Scoping Property

    @Test("ArchiveEngine.computeChecksums strictly scopes output digests to requested algorithms")
    func checksumScopingProperty() async throws {
        let tempDir = try TestSupport.makeTempDir(prefix: "ChecksumScopeProp")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var rng = SeededRNG(seed: 0xC4A7_E100_0055_0007)
        let expectedHexLength: [ChecksumAlgorithm: Int] = [
            .sha256: 64,
            .sha1: 40,
            .crc32: 8,
        ]

        for trial in 0..<12 {
            let fileURL = tempDir.appendingPathComponent("blob_\(trial).bin")
            let data = rng.nextBytes(count: rng.nextInt(in: 0...4096))
            try data.write(to: fileURL)

            for algorithm in ChecksumAlgorithm.allCases {
                let results = try await ArchiveEngine.computeChecksums(for: [fileURL], algorithm: algorithm)
                let result = try #require(results.first)
                #expect(result.fileSize == UInt64(data.count))
                #expect(result.digests.map(\.algorithm) == algorithm.expandedAlgorithms)
                for digest in result.digests {
                    #expect(digest.value.count == expectedHexLength[digest.algorithm])
                    #expect(digest.value.allSatisfy { $0.isHexDigit })
                }
            }
        }
    }

    // MARK: - 8. IdleQuitController Termination Invariants Property

    @Test("IdleQuitController activates grace timer iff enabled and strictly idle, and cancels cleanly on activity")
    @MainActor
    func idleQuitTerminationInvariantsProperty() async throws {
        // Exhaustive truth table over (enabled, windows, operations).
        for enabled in [false, true] {
            for windows in [0, 1, 2] {
                for ops in [0, 1, 2] {
                    var terminated = false
                    let controller = IdleQuitController(
                        graceInterval: .seconds(60),
                        isEnabled: { enabled },
                        snapshotProvider: { IdleActivitySnapshot(visibleWindowCount: windows, activeOperationCount: ops) },
                        onTerminate: { terminated = true }
                    )

                    controller.evaluateIdleState()
                    let shouldArm = enabled && windows == 0 && ops == 0
                    #expect(controller.isGraceTimerActive == shouldArm)
                    #expect(!terminated)
                    controller.cancelPendingTermination()
                    #expect(!controller.isGraceTimerActive)
                }
            }
        }

        // Dynamic cancellation invariant: flipping enabled or adding activity before deadline prevents termination.
        let state = Locked<(enabled: Bool, snapshot: IdleActivitySnapshot, terminateCount: Int)>(
            (true, IdleActivitySnapshot(visibleWindowCount: 0, activeOperationCount: 0), 0)
        )
        let controller = IdleQuitController(
            graceInterval: .milliseconds(40),
            isEnabled: { state.value.enabled },
            snapshotProvider: { state.value.snapshot },
            onTerminate: { state.withLock { $0.terminateCount += 1 } }
        )

        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive)
        state.withLock { $0.snapshot = IdleActivitySnapshot(visibleWindowCount: 0, activeOperationCount: 1) }
        controller.evaluateIdleState()
        #expect(!controller.isGraceTimerActive)
        try await Task.sleep(for: .milliseconds(80))
        #expect(state.value.terminateCount == 0)

        // When idle persists, termination fires exactly once.
        state.withLock {
            $0.enabled = true
            $0.snapshot = IdleActivitySnapshot(visibleWindowCount: 0, activeOperationCount: 0)
        }
        controller.evaluateIdleState()
        let deadline = Date().addingTimeInterval(2.0)
        while state.value.terminateCount == 0 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(state.value.terminateCount == 1)
        #expect(!controller.isGraceTimerActive)
    }
}
