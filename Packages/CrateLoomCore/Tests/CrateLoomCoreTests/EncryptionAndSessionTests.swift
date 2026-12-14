import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Encryption & Archive Session Integration Tests")
struct EncryptionAndSessionTests {
    @Test("Creates AES-256 encrypted .zip that lists Entries without password and verifies password via ArchiveSession")
    func createsAndUnlocksAES256Zip() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secretFile = tempDir.appendingPathComponent("secret.txt")
        try Data("confidential zip data".utf8).write(to: secretFile)

        var request = try CompressionRequest.makeDefault(for: [secretFile], format: .zip)
        request.encryption = ArchiveEncryption(password: "Sup3rS3cret!")

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let zipURL = try await engine.compress(request)

        // Verify 7zz reports AES-256 (never ZipCrypto)
        let listing = try await SevenZipRunner.run(executableURL: sevenZipURL, arguments: ["l", "-slt", "-p", zipURL.path])
        let rawText = String(decoding: listing.stdout, as: UTF8.self)
        #expect(rawText.contains("AES-256"))
        #expect(!rawText.contains("ZipCrypto"))

        // Opening an encrypted-content .zip (no Header Encryption) succeeds without password and marks Entries encrypted
        let session = ArchiveSession(archiveURL: zipURL, engine: engine)
        let contents = try await session.open()
        #expect(contents.hasEncryptedEntries == true)
        let entry = try #require(contents.rootEntries.first { $0.name == "secret.txt" })
        #expect(entry.isEncrypted == true)
        #expect(await session.hasVerifiedPassword == false)

        // Wrong password throws .wrongPassword without storing it
        await #expect(throws: ArchiveEngineError.wrongPassword(zipURL)) {
            try await session.verifyAndStorePassword("WrongPass")
        }
        #expect(await session.hasVerifiedPassword == false)

        // Correct password verifies and caches in memory for this ArchiveSession
        try await session.verifyAndStorePassword("Sup3rS3cret!")
        #expect(await session.hasVerifiedPassword == true)
        #expect(await session.currentPassword() == "Sup3rS3cret!")

        // Closing the ArchiveSession clears the password immediately
        await session.close()
        #expect(await session.hasVerifiedPassword == false)
        #expect(await session.currentPassword() == nil)
    }

    @Test("Creates .7z with Header Encryption by default, requires password before listing, and allows disabling Header Encryption")
    func createsSevenZipWithAndWithoutHeaderEncryption() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoom7zEncTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("vault.txt")
        try Data("vault contents".utf8).write(to: fileURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)

        // 1. Default Header Encryption ON
        var heRequest = try CompressionRequest.makeDefault(for: [fileURL], format: .sevenZip)
        heRequest.archiveName = "with-he"
        heRequest.encryption = ArchiveEncryption(password: "VaultPass99")
        #expect(heRequest.encryption?.encryptHeaders == true)

        let heURL = try await engine.compress(heRequest)
        let heSession = ArchiveSession(archiveURL: heURL, engine: engine)

        // Opening without password throws .passwordRequired
        await #expect(throws: ArchiveEngineError.passwordRequired(heURL)) {
            _ = try await heSession.open()
        }

        // Opening with wrong password throws .wrongPassword
        await #expect(throws: ArchiveEngineError.wrongPassword(heURL)) {
            _ = try await heSession.open(password: "BadPass")
        }
        #expect(await heSession.hasVerifiedPassword == false)

        // Opening with correct password succeeds and caches verified password in ArchiveSession
        let unlocked = try await heSession.open(password: "VaultPass99")
        #expect(unlocked.rootEntries.map(\.name) == ["vault.txt"])
        #expect(unlocked.hasEncryptedEntries == true)
        #expect(await heSession.hasVerifiedPassword == true)

        // Subsequent open() reuses the cached password in the same ArchiveSession
        let reopened = try await heSession.open()
        #expect(reopened.rootEntries.map(\.name) == ["vault.txt"])

        await heSession.close()
        #expect(await heSession.hasVerifiedPassword == false)

        // 2. Header Encryption explicitly OFF -> browsable without password, Entries marked encrypted
        var noHERequest = try CompressionRequest.makeDefault(for: [fileURL], format: .sevenZip)
        noHERequest.archiveName = "without-he"
        noHERequest.encryption = ArchiveEncryption(password: "VaultPass99", encryptHeaders: false)

        let noHEURL = try await engine.compress(noHERequest)
        let noHEContents = try await engine.openArchive(at: noHEURL)
        #expect(noHEContents.rootEntries.map(\.name) == ["vault.txt"])
        #expect(noHEContents.hasEncryptedEntries == true)
        #expect(noHEContents.rootEntries.first?.isEncrypted == true)
    }
}
