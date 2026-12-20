import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Batch Archive Conversion Tests")
struct ArchiveConversionTests {

    @Test("Converts .zip to encrypted .7z and .tar.gz to .tar.zst while unconditionally cleaning up staging")
    func convertsArchivesWithEncryptionAndCleansStaging() async throws {
        let sevenZip = try TestSupport.locateSevenZip()
        let zstd = try TestSupport.locateZstd()
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "ArchiveConvert")
        defer { try? fm.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("project", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("conversion payload".utf8).write(to: srcDir.appendingPathComponent("hello.txt"))

        let engine = ArchiveEngine(sevenZipURL: sevenZip, zstdURL: zstd)
        let sourceZip = try await engine.compress(
            CompressionRequest(
                sources: [srcDir],
                destinationDirectory: tempDir,
                archiveName: "source",
                format: .zip
            )
        )

        let outDir = tempDir.appendingPathComponent("out", isDirectory: true)
        let stagingRoot = tempDir.appendingPathComponent("staging", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        // 1. Convert .zip -> Header-Encrypted .7z
        let progressCollector = ConversionProgressCollector()
        let encryptedResult = try await engine.convertArchive(
            ArchiveConversionRequest(
                sourceArchiveURL: sourceZip,
                destinationDirectory: outDir,
                targetFormat: .sevenZip,
                compressionLevel: .fast,
                encryption: ArchiveEncryption(password: "convert-secret", encryptHeaders: true),
                stagingRoot: stagingRoot
            ),
            onProgress: { progressCollector.append($0) }
        )

        #expect(encryptedResult.outputArchiveURL.pathExtension == "7z")
        #expect(encryptedResult.trashedSource == false)
        #expect(fm.fileExists(atPath: encryptedResult.outputArchiveURL.path))
        #expect(progressCollector.snapshot().last?.percentage == 100)
        #expect(try fm.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)

        // Verify the converted .7z is header-encrypted and opens with the password.
        await #expect(throws: ArchiveEngineError.passwordRequired(encryptedResult.outputArchiveURL)) {
            _ = try await engine.openArchive(at: encryptedResult.outputArchiveURL)
        }
        let unlockedContents = try await engine.openArchive(
            at: encryptedResult.outputArchiveURL,
            password: "convert-secret"
        )
        #expect(unlockedContents.entry(for: "project/hello.txt")?.uncompressedSize == 18)

        // 2. Convert encrypted .7z -> .tar.zst (requires sourcePassword; missing password fails cleanly)
        await #expect(throws: ArchiveEngineError.passwordRequired(encryptedResult.outputArchiveURL)) {
            _ = try await engine.convertArchive(
                ArchiveConversionRequest(
                    sourceArchiveURL: encryptedResult.outputArchiveURL,
                    destinationDirectory: outDir,
                    targetFormat: .tarZst,
                    stagingRoot: stagingRoot
                )
            )
        }
        #expect(try fm.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)

        let tarZstResult = try await engine.convertArchive(
            ArchiveConversionRequest(
                sourceArchiveURL: encryptedResult.outputArchiveURL,
                destinationDirectory: outDir,
                targetFormat: .tarZst,
                sourcePassword: "convert-secret",
                stagingRoot: stagingRoot
            )
        )
        #expect(tarZstResult.outputArchiveURL.lastPathComponent.hasSuffix(".tar.zst"))
        #expect(try fm.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)

        let tarZstContents = try await engine.openArchive(at: tarZstResult.outputArchiveURL)
        #expect(tarZstContents.entry(for: "project/hello.txt")?.uncompressedSize == 18)
    }

    @Test("purgeStaleConversionStagingDirectories removes only CrateLoom-Convert-* folders")
    func purgesStaleConversionStagingDirectories() throws {
        let fm = FileManager.default
        let tempDir = try TestSupport.makeTempDir(prefix: "ConvertPurge")
        defer { try? fm.removeItem(at: tempDir) }

        let stale = tempDir.appendingPathComponent("\(ArchiveEngine.conversionStagingPrefix)old", isDirectory: true)
        let keep = tempDir.appendingPathComponent("unrelated", isDirectory: true)
        try fm.createDirectory(at: stale, withIntermediateDirectories: true)
        try fm.createDirectory(at: keep, withIntermediateDirectories: true)

        ArchiveEngine.purgeStaleConversionStagingDirectories(in: tempDir)

        #expect(!fm.fileExists(atPath: stale.path))
        #expect(fm.fileExists(atPath: keep.path))
    }
}

private final class ConversionProgressCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var updates: [OperationProgress] = []

    func append(_ update: OperationProgress) {
        lock.lock()
        updates.append(update)
        lock.unlock()
    }

    func snapshot() -> [OperationProgress] {
        lock.lock()
        defer { lock.unlock() }
        return updates
    }
}
