import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Archive Integrity Test & Checksum Tests")
struct IntegrityAndChecksumTests {
    @Test("Passes Archive Integrity Test on valid .zip and .7z Archives and fails on corrupted Archive")
    func testsValidAndCorruptedArchives() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomIntegrity")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcDir = tempDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("hello world".utf8).write(to: srcDir.appendingPathComponent("a.txt"))
        try Data(repeating: 0x42, count: 4096).write(to: srcDir.appendingPathComponent("b.bin"))

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let zipURL = try await engine.compress(
            CompressionRequest(
                sources: [srcDir.appendingPathComponent("a.txt"), srcDir.appendingPathComponent("b.bin")],
                destinationDirectory: tempDir,
                archiveName: "valid",
                format: .zip
            )
        )
        let sevenZipOut = try await engine.compress(
            CompressionRequest(
                sources: [srcDir],
                destinationDirectory: tempDir,
                archiveName: "valid7z",
                format: .sevenZip
            )
        )

        let zipResult = try await engine.testArchive(at: zipURL)
        #expect(zipResult.passed == true)
        #expect(zipResult.verifiedEntryCount == 2)
        #expect(zipResult.errorDetails == nil)

        let sevenZipResult = try await engine.testArchive(at: sevenZipOut)
        #expect(sevenZipResult.passed == true)
        #expect(sevenZipResult.verifiedEntryCount >= 2)

        // Corrupt compressed payload bytes inside the .zip to trigger a CRC / data failure
        let corruptedURL = tempDir.appendingPathComponent("corrupted.zip")
        var bytes = try Data(contentsOf: zipURL)
        for index in stride(from: 36, to: min(bytes.count, 120), by: 3) {
            bytes[index] ^= 0xFF
        }
        try bytes.write(to: corruptedURL)

        let corruptResult = try await engine.testArchive(at: corruptedURL)
        #expect(corruptResult.passed == false)
        #expect(corruptResult.errorDetails != nil)
    }

    @Test("Archive Integrity Test requires password on encrypted Archives and reuses unlocked ArchiveSession password")
    func testsEncryptedArchiveWithSessionPassword() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncryptedTest")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secretFile = tempDir.appendingPathComponent("secret.txt")
        try Data("top secret content".utf8).write(to: secretFile)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let encrypted7z = try await engine.compress(
            CompressionRequest(
                sources: [secretFile],
                destinationDirectory: tempDir,
                archiveName: "locked",
                format: .sevenZip,
                encryption: ArchiveEncryption(password: "correct-horse", encryptHeaders: true)
            )
        )

        await #expect(throws: ArchiveEngineError.passwordRequired(encrypted7z)) {
            _ = try await engine.testArchive(at: encrypted7z)
        }

        await #expect(throws: ArchiveEngineError.wrongPassword(encrypted7z)) {
            _ = try await engine.testArchive(at: encrypted7z, password: "wrong-password")
        }

        let session = ArchiveSession(archiveURL: encrypted7z, engine: engine)
        defer { Task { await session.close() } }
        _ = try await session.open(password: "correct-horse")

        let sessionResult = try await session.testIntegrity()
        #expect(sessionResult.passed == true)
        #expect(sessionResult.verifiedEntryCount == 1)
    }

    @Test("Computes accurate SHA-256, SHA-1, and CRC-32 Checksums matching standard digests")
    func computesKnownChecksums() async throws {
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomChecksums")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Independent known-good test vector: ASCII "abc"
        // SHA-256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
        // SHA-1("abc")   = a9993e364706816aba3e25717850c26c9cd0d89d
        // CRC-32("abc")  = 352441c2
        let abcURL = tempDir.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: abcURL)

        let allResults = try await ArchiveEngine.computeChecksums(for: [abcURL], algorithm: .all)
        let item = try #require(allResults.first)
        #expect(item.fileSize == 3)
        #expect(item.digests == [
            ChecksumDigest(algorithm: .sha256, value: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            ChecksumDigest(algorithm: .sha1, value: "a9993e364706816aba3e25717850c26c9cd0d89d"),
            ChecksumDigest(algorithm: .crc32, value: "352441c2"),
        ])

        let sha256Only = try await ArchiveEngine.computeChecksums(for: [abcURL], algorithm: .sha256)
        #expect(sha256Only.first?.digests.map(\.algorithm) == [.sha256])
    }
}
