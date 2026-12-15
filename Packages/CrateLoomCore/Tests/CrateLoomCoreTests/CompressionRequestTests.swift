import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Compression Request Integration Tests")
struct CompressionRequestTests {
    @Test("Compresses single file with default naming and increments suffix on collision")
    func compressesSingleFileAndHandlesCollisions() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomCompressTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let noteURL = tempDir.appendingPathComponent("report.txt")
        try Data("quarterly summary".utf8).write(to: noteURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

        // First compression -> report.zip
        let firstRequest = try CompressionRequest.makeDefault(for: [noteURL], format: .zip)
        #expect(firstRequest.destinationDirectory.standardizedFileURL == tempDir.standardizedFileURL)
        #expect(firstRequest.archiveName == "report")
        #expect(firstRequest.outputURL.lastPathComponent == "report.zip")

        let firstURL = try await engine.compress(firstRequest)
        #expect(firstURL.lastPathComponent == "report.zip")
        #expect(FileManager.default.fileExists(atPath: firstURL.path))

        let opened = try await engine.openArchive(at: firstURL)
        #expect(opened.format == .zip)
        #expect(opened.rootEntries.map(\.name) == ["report.txt"])

        // Second compression with same source -> report (2).zip (never overwrites)
        let secondRequest = try CompressionRequest.makeDefault(for: [noteURL], format: .zip)
        #expect(secondRequest.archiveName == "report (2)")
        #expect(secondRequest.outputURL.lastPathComponent == "report (2).zip")

        let secondURL = try await engine.compress(secondRequest)
        #expect(secondURL.lastPathComponent == "report (2).zip")
        #expect(FileManager.default.fileExists(atPath: firstURL.path))
        #expect(FileManager.default.fileExists(atPath: secondURL.path))
    }

    @Test("Compresses multiple items into .7z using parent folder name and filters macOS metadata")
    func compressesMultipleItemsAndFiltersMetadata() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomCompressTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let projectDir = tempDir.appendingPathComponent("MyProject", isDirectory: true)
        let subDir = projectDir.appendingPathComponent("assets", isDirectory: true)
        let macosxDir = subDir.appendingPathComponent("__MACOSX", isDirectory: true)
        try FileManager.default.createDirectory(at: macosxDir, withIntermediateDirectories: true)

        let fileA = projectDir.appendingPathComponent("README.md")
        try Data("hello".utf8).write(to: fileA)
        try Data("keep".utf8).write(to: subDir.appendingPathComponent("logo.png"))
        try Data("junk".utf8).write(to: subDir.appendingPathComponent(".DS_Store"))
        try Data("appledouble".utf8).write(to: subDir.appendingPathComponent("._logo.png"))
        try Data("junk2".utf8).write(to: macosxDir.appendingPathComponent("ghost"))

        let request = try CompressionRequest.makeDefault(for: [fileA, subDir], format: .sevenZip)
        #expect(request.destinationDirectory.standardizedFileURL == projectDir.standardizedFileURL)
        #expect(request.archiveName == "MyProject")
        #expect(request.excludeMacOSMetadata == true)

        let progressRecorder = ProgressRecorder()
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let archiveURL = try await engine.compress(request) { progress in
            progressRecorder.record(progress)
        }

        #expect(archiveURL.lastPathComponent == "MyProject.7z")
        let opened = try await engine.openArchive(at: archiveURL)
        #expect(opened.format == .sevenZip)
        #expect(opened.rootEntries.map(\.name) == ["assets", "README.md"])

        let assetsEntry = try #require(opened.rootEntries.first { $0.name == "assets" })
        #expect(assetsEntry.children?.map(\.name) == ["logo.png"])
        let reportedEntries = Set(progressRecorder.updates.compactMap(\.currentEntry))
        #expect(reportedEntries.contains("README.md") || reportedEntries.contains("assets/logo.png"))
        #expect(progressRecorder.updates.last?.percentage == 100)

        // When excludeMacOSMetadata is disabled, metadata files are preserved
        var includeMetadataRequest = try CompressionRequest.makeDefault(for: [subDir], format: .zip, excludeMacOSMetadata: false)
        includeMetadataRequest.archiveName = "with-metadata"
        let withMetaURL = try await engine.compress(includeMetadataRequest)
        let withMetaContents = try await engine.openArchive(at: withMetaURL)
        let assetsWithMeta = try #require(withMetaContents.rootEntries.first { $0.name == "assets" })
        let childNames = Set(assetsWithMeta.children?.map(\.name) ?? [])
        #expect(childNames.contains(".DS_Store"))
        #expect(childNames.contains("._logo.png"))
        #expect(childNames.contains("__MACOSX"))
    }

    @Test("Cancelling compression terminates 7zz and cleans up temporary output without leaving corrupted files")
    func cancelsCompressionSafely() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomCancelTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create a sizeable incompressible blob so .7z LZMA2 compression takes long enough to cancel mid-flight
        let bigFile = tempDir.appendingPathComponent("random.bin")
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 16 * 1024 * 1024)
        for i in stride(from: 0, to: bytes.count, by: 8) {
            let v = rng.next()
            withUnsafeBytes(of: v) { raw in
                for j in 0..<8 { bytes[i + j] = raw[j] }
            }
        }
        try Data(bytes).write(to: bigFile)

        let request = try CompressionRequest.makeDefault(for: [bigFile], format: .sevenZip)
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

        let task = Task {
            try await engine.compress(request)
        }

        // Cancel quickly while 7zz is running
        try await Task.sleep(for: .milliseconds(40))
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected compression task to be cancelled")
        } catch is CancellationError {
            // Expected
        }

        // Verify neither the final archive nor any .CrateLoom-*.tmp artifact remains
        let remaining = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(remaining == ["random.bin"])
    }

    @Test("Cross-directory drops default destination to the first source's parent directory")
    func crossDirectoryDropUsesFirstParent() throws {
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomCrossDirTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dirA = tempDir.appendingPathComponent("Alpha", isDirectory: true)
        let dirB = tempDir.appendingPathComponent("Beta", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let fileA = dirA.appendingPathComponent("one.txt")
        let fileB = dirB.appendingPathComponent("two.txt")
        try Data("1".utf8).write(to: fileA)
        try Data("2".utf8).write(to: fileB)

        let request = try CompressionRequest.makeDefault(for: [fileA, fileB], format: .zip)
        #expect(request.destinationDirectory.standardizedFileURL == dirA.standardizedFileURL)
        #expect(request.archiveName == "Alpha")
    }

    @Test("Supports all 4 compression levels and Store preserves uncompressed size")
    func supportsAllFourCompressionLevels() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomLevels")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Highly compressible repetitive text so Store vs Maximum produces a clear size difference
        let sampleFile = tempDir.appendingPathComponent("repetitive.txt")
        let payload = String(repeating: "CrateLoom compression level verification payload.\n", count: 2000)
        try Data(payload.utf8).write(to: sampleFile)
        let originalSize = try FileManager.default.attributesOfItem(atPath: sampleFile.path)[.size] as? Int ?? 0

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        var zipSizes: [CompressionLevel: Int] = [:]
        var sevenZipSizes: [CompressionLevel: Int] = [:]

        for level in CompressionLevel.allCases {
            let zipReq = CompressionRequest(
                sources: [sampleFile],
                destinationDirectory: tempDir,
                archiveName: "level-\(level.rawValue)",
                format: .zip,
                compressionLevel: level
            )
            let zipURL = try await engine.compress(zipReq)
            let zipContents = try await engine.openArchive(at: zipURL)
            #expect(zipContents.rootEntries.map(\.name) == ["repetitive.txt"])
            zipSizes[level] = try FileManager.default.attributesOfItem(atPath: zipURL.path)[.size] as? Int ?? 0

            let sevenZipReq = CompressionRequest(
                sources: [sampleFile],
                destinationDirectory: tempDir,
                archiveName: "level-\(level.rawValue)",
                format: .sevenZip,
                compressionLevel: level
            )
            let sevenZipURLOut = try await engine.compress(sevenZipReq)
            let sevenZipContents = try await engine.openArchive(at: sevenZipURLOut)
            #expect(sevenZipContents.rootEntries.map(\.name) == ["repetitive.txt"])
            sevenZipSizes[level] = try FileManager.default.attributesOfItem(atPath: sevenZipURLOut.path)[.size] as? Int ?? 0
        }

        let zipStoreSize = try #require(zipSizes[.store])
        let zipMaxSize = try #require(zipSizes[.maximum])
        #expect(zipStoreSize >= originalSize)
        #expect(zipMaxSize < zipStoreSize / 5)

        let sevenZipStoreSize = try #require(sevenZipSizes[.store])
        let sevenZipMaxSize = try #require(sevenZipSizes[.maximum])
        #expect(sevenZipStoreSize >= originalSize)
        #expect(sevenZipMaxSize < sevenZipStoreSize / 5)
    }

    @Test("Parses, normalizes, deduplicates Exclusion Rules and preserves them in Separate Archives expansion")
    func parsesAndNormalizesExclusionRules() throws {
        let parsed = ExclusionRule.parseCustomPatterns(" **/*.log , /./coverage/\n/tmp/cache/\r\n*.log, ., ..,   ")
        #expect(parsed.map(\.pattern) == ["*.log", "coverage", "tmp/cache"])
        #expect(parsed.map(\.sevenZipExclusionFlag) == ["-xr!*.log", "-xr!coverage", "-xr!tmp/cache"])

        let combined = ExclusionRule.combinedRules(
            presets: [.git, .buildArtifacts],
            customInput: "dist, *.tmp\n.git/"
        )
        #expect(combined.map(\.pattern) == [".git", "build", "dist", "*.tmp"])

        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomExclExpand")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileA = tempDir.appendingPathComponent("a.txt")
        let fileB = tempDir.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)

        let defaultReq = try CompressionRequest.makeDefault(for: [fileA])
        #expect(defaultReq.exclusionRules.isEmpty)

        let multiReq = CompressionRequest(
            sources: [fileA, fileB],
            destinationDirectory: tempDir,
            archiveName: "batch",
            format: .zip,
            exclusionRules: combined
        )
        let expanded = try multiReq.expandIntoSeparateRequests()
        #expect(expanded.count == 2)
        #expect(expanded.allSatisfy { $0.exclusionRules == combined })
    }

    @Test("Omits preset directories and custom glob matches in both direct (.zip) and piped (.tar.gz) Archives")
    func omitsExcludedDirectoriesAndGlobs() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomExclusionIntegration")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let projectDir = tempDir.appendingPathComponent("SampleProject", isDirectory: true)
        let filesToCreate: [String] = [
            "README.md",
            "src/main.swift",
            ".git/config",
            "node_modules/pkg/index.js",
            "build/output.o",
            "dist/bundle.js",
            ".venv/pyvenv.cfg",
            "__pycache__/mod.pyc",
            "debug.log",
            "src/trace.tmp",
            ".DS_Store",
        ]
        for relative in filesToCreate {
            let fileURL = projectDir.appendingPathComponent(relative)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("content-\(relative)".utf8).write(to: fileURL)
        }

        let rules = ExclusionRule.combinedRules(
            presets: Set(ExclusionRulePreset.allCases),
            customInput: "*.log\n*.tmp"
        )
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

        func flattenPaths(_ entries: [ArchiveEntry]) -> Set<String> {
            var paths = Set<String>()
            for entry in entries {
                paths.insert(entry.path)
                if let children = entry.children {
                    paths.formUnion(flattenPaths(children))
                }
            }
            return paths
        }

        for format in [CompressionFormat.zip, .tarGz] {
            let request = CompressionRequest(
                sources: [projectDir],
                destinationDirectory: tempDir,
                archiveName: "filtered-\(format.rawValue)",
                format: format,
                excludeMacOSMetadata: true,
                exclusionRules: rules
            )
            let archiveURL = try await engine.compress(request)
            let contents = try await engine.openArchive(at: archiveURL)
            let allPaths = flattenPaths(contents.rootEntries)

            #expect(allPaths.contains("SampleProject/README.md"))
            #expect(allPaths.contains("SampleProject/src/main.swift"))
            #expect(!allPaths.contains { $0.contains(".git") })
            #expect(!allPaths.contains { $0.contains("node_modules") })
            #expect(!allPaths.contains { $0.contains("build") })
            #expect(!allPaths.contains { $0.contains("dist") })
            #expect(!allPaths.contains { $0.contains(".venv") })
            #expect(!allPaths.contains { $0.contains("__pycache__") })
            #expect(!allPaths.contains { $0.hasSuffix(".log") })
            #expect(!allPaths.contains { $0.hasSuffix(".tmp") })
            #expect(!allPaths.contains { $0.contains(".DS_Store") })
        }

        // Subsequent Compression Request without Exclusion Rules remains clean and includes those files.
        let cleanRequest = try CompressionRequest.makeDefault(for: [projectDir], format: .zip)
        #expect(cleanRequest.exclusionRules.isEmpty)
        let cleanArchiveURL = try await engine.compress(cleanRequest)
        let cleanContents = try await engine.openArchive(at: cleanArchiveURL)
        let cleanPaths = flattenPaths(cleanContents.rootEntries)
        #expect(cleanPaths.contains("SampleProject/node_modules/pkg/index.js"))
        #expect(cleanPaths.contains("SampleProject/debug.log"))
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [CompressionProgress] = []

    func record(_ progress: CompressionProgress) {
        lock.lock()
        items.append(progress)
        lock.unlock()
    }

    var updates: [CompressionProgress] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
