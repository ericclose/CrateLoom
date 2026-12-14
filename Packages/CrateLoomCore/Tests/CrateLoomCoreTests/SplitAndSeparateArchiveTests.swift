import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Split Archive & Separate Archives Mode Tests")
struct SplitAndSeparateArchiveTests {
    @Test("SplitVolumeSize formats 7zz -v flags accurately and validates positive values")
    func splitVolumeSizeFormatting() {
        #expect(SplitVolumeSize.megabytes(100)?.sevenZipFlag == "-v100m")
        #expect(SplitVolumeSize.gigabytes(1)?.sevenZipFlag == "-v1g")
        #expect(SplitVolumeSize.kilobytes(64)?.sevenZipFlag == "-v64k")
        #expect(SplitVolumeSize.megabytes(0) == nil)
        #expect(SplitVolumeSize.gigabytes(-2) == nil)
        #expect(CompressionFormat.zip.supportsSplitVolumes == true)
        #expect(CompressionFormat.sevenZip.supportsSplitVolumes == true)
        #expect(CompressionFormat.tarGz.supportsSplitVolumes == false)
        #expect(CompressionFormat.tarZst.supportsSplitVolumes == false)
        #expect(CompressionFormat.zst.supportsSplitVolumes == false)
    }

    @Test(
        "Creates multi-volume Split Archives (.7z.001 / .zip.001) and round-trips through open and extract",
        arguments: [CompressionFormat.sevenZip, CompressionFormat.zip]
    )
    func splitArchiveRoundTrip(format: CompressionFormat) async throws {
        let dir = try TestSupport.makeTempDir(prefix: "SplitArchive")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Incompressible pseudo-random payload (~180 KB) so a 64 KB split produces >= 3 volumes
        var rng = SystemRandomNumberGenerator()
        let byteCount = 180 * 1024
        var randomBytes = [UInt8](repeating: 0, count: byteCount)
        for idx in 0..<byteCount {
            randomBytes[idx] = UInt8.random(in: 0...255, using: &rng)
        }
        let originalData = Data(randomBytes)
        let sourceFile = dir.appendingPathComponent("blob.bin")
        try originalData.write(to: sourceFile)

        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        let extractDir = dir.appendingPathComponent("extract", isDirectory: true)
        let engine = ArchiveEngine(sevenZipURL: try TestSupport.locateSevenZip())

        let request = CompressionRequest(
            sources: [sourceFile],
            destinationDirectory: outDir,
            archiveName: "split-blob",
            format: format,
            compressionLevel: .store,
            splitVolumeSize: SplitVolumeSize.kilobytes(64)
        )

        let firstVolumeURL = try await engine.compress(request)
        #expect(firstVolumeURL.lastPathComponent == "split-blob.\(format.fileExtension).001")
        #expect(FileManager.default.fileExists(atPath: firstVolumeURL.path))

        let secondVolumeURL = outDir.appendingPathComponent("split-blob.\(format.fileExtension).002")
        #expect(FileManager.default.fileExists(atPath: secondVolumeURL.path))
        #expect(ArchiveFormat.detect(from: firstVolumeURL) == .splitVolume)

        let contents = try await engine.openArchive(at: firstVolumeURL)
        #expect(contents.rootEntries.contains(where: { $0.name == "blob.bin" }))

        let extracted = try await engine.extractAll(from: firstVolumeURL, to: extractDir)
        #expect(extracted.count == 1)
        let restored = try Data(contentsOf: extracted[0])
        #expect(restored == originalData)
    }

    @Test("Separate Archives Mode expands multi-item requests with collision avoidance and validates single-file eligibility")
    func separateArchivesExpansion() throws {
        let dir = try TestSupport.makeTempDir(prefix: "SeparateMode")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dirA = dir.appendingPathComponent("a", isDirectory: true)
        let dirB = dir.appendingPathComponent("b", isDirectory: true)
        let folderC = dir.appendingPathComponent("folderC", isDirectory: true)
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderC, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let fileA = dirA.appendingPathComponent("report.txt")
        let fileB = dirB.appendingPathComponent("report.txt")
        try Data("A".utf8).write(to: fileA)
        try Data("B".utf8).write(to: fileB)
        // Pre-existing file on disk to test disk + intra-batch collision avoidance
        try Data().write(to: outDir.appendingPathComponent("report.zip"))

        let baseRequest = CompressionRequest(
            sources: [fileA, fileB, folderC],
            destinationDirectory: outDir,
            archiveName: "ignored",
            format: .zip,
            compressionLevel: .fast
        )

        let expanded = try baseRequest.expandIntoSeparateRequests()
        #expect(expanded.count == 3)
        #expect(expanded[0].archiveName == "report (2)")
        #expect(expanded[1].archiveName == "report (3)")
        #expect(expanded[2].archiveName == "folderC")
        #expect(expanded.allSatisfy { $0.sources.count == 1 && $0.compressionLevel == .fast })

        // Single-file stream eligibility in Separate Archives Mode
        #expect(CompressionFormat.areAllRegularFiles([fileA, fileB]) == true)
        #expect(CompressionFormat.areAllRegularFiles([fileA, folderC]) == false)

        let validZstBatch = CompressionRequest(
            sources: [fileA, fileB],
            destinationDirectory: outDir,
            archiveName: "ignored",
            format: .zst
        )
        let expandedZst = try validZstBatch.expandIntoSeparateRequests()
        #expect(expandedZst.map(\.outputURL.lastPathComponent) == ["report.txt.zst", "report.txt (2).zst"])

        let invalidZstBatch = CompressionRequest(
            sources: [fileA, folderC],
            destinationDirectory: outDir,
            archiveName: "ignored",
            format: .zst
        )
        #expect(throws: ArchiveEngineError.singleFileFormatRequiresSingleFile) {
            _ = try invalidZstBatch.expandIntoSeparateRequests()
        }
    }
}
