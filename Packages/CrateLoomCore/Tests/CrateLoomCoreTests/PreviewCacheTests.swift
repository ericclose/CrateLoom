import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Preview Cache Integration Tests")
struct PreviewCacheTests {
    @Test("Extracts only the requested Entry into isolated Preview Cache and cleans up on session close")
    func extractsSingleEntryAndCleansUpOnClose() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomPreviewTests")
        let cacheRoot = try TestSupport.makeTempDir(prefix: "CrateLoomPreviewRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: cacheRoot)
        }

        let docsDir = tempDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try Data("preview target content".utf8).write(to: docsDir.appendingPathComponent("target.txt"))
        try Data("other file content".utf8).write(to: docsDir.appendingPathComponent("other.txt"))

        let zipURL = tempDir.appendingPathComponent("multi.zip")
        try TestSupport.runTool(sevenZipURL.path, args: ["a", "-tzip", zipURL.path, "docs"], cwd: tempDir)
        let originalArchiveData = try Data(contentsOf: zipURL)

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let session = ArchiveSession(archiveURL: zipURL, engine: engine, previewCacheRoot: cacheRoot)
        let contents = try await session.open()

        let docsEntry = try #require(contents.rootEntries.first { $0.name == "docs" })
        let targetEntry = try #require(docsEntry.children?.first { $0.name == "target.txt" })

        let previewURL = try await session.extractForPreview(entry: targetEntry)
        #expect(FileManager.default.fileExists(atPath: previewURL.path))
        #expect(try Data(contentsOf: previewURL) == Data("preview target content".utf8))

        // Only target.txt was extracted — sibling other.txt must NOT exist in the Preview Cache
        let siblingURL = previewURL.deletingLastPathComponent().appendingPathComponent("other.txt")
        #expect(!FileManager.default.fileExists(atPath: siblingURL.path))

        // Preview Cache file is strictly read-only and never modifies the source Archive
        let attrs = try FileManager.default.attributesOfItem(atPath: previewURL.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect((permissions & 0o222) == 0)
        #expect(try Data(contentsOf: zipURL) == originalArchiveData)

        // Re-previewing the same Entry reuses the read-only cached file cleanly
        let secondPreviewURL = try await session.extractForPreview(entry: targetEntry)
        #expect(secondPreviewURL == previewURL)

        // Closing the ArchiveSession removes its Preview Cache directory
        let sessionCacheDir = previewURL.deletingLastPathComponent().deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: sessionCacheDir.path))
        await session.close()
        #expect(!FileManager.default.fileExists(atPath: previewURL.path))
        #expect(!FileManager.default.fileExists(atPath: sessionCacheDir.path))
    }

    @Test("Previewing an encrypted Entry requires password once, reuses ArchiveSession password, and cleans up")
    func previewsEncryptedEntryUsingSessionPassword() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomEncPreview")
        let cacheRoot = try TestSupport.makeTempDir(prefix: "CrateLoomEncPreviewRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: cacheRoot)
        }

        let secretFile = tempDir.appendingPathComponent("secret.txt")
        try Data("encrypted preview payload".utf8).write(to: secretFile)

        var req = try CompressionRequest.makeDefault(for: [secretFile], format: .zip)
        req.encryption = ArchiveEncryption(password: "PreviewPass42")
        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let zipURL = try await engine.compress(req)

        let session = ArchiveSession(archiveURL: zipURL, engine: engine, previewCacheRoot: cacheRoot)
        let contents = try await session.open()
        let entry = try #require(contents.rootEntries.first { $0.name == "secret.txt" })

        // Without password cached, previewing an encrypted Entry throws .passwordRequired
        await #expect(throws: ArchiveEngineError.passwordRequired(zipURL)) {
            _ = try await session.extractForPreview(entry: entry)
        }

        // After unlocking the ArchiveSession, preview succeeds using the cached password
        try await session.verifyAndStorePassword("PreviewPass42")
        let previewURL = try await session.extractForPreview(entry: entry)
        #expect(try Data(contentsOf: previewURL) == Data("encrypted preview payload".utf8))

        await session.close()
        #expect(!FileManager.default.fileExists(atPath: previewURL.path))
    }

    @Test("Extracts single Entry for preview from a compressed tar.gz Read-Only Archive")
    func previewsEntryFromTarGz() async throws {
        let sevenZipURL = try TestSupport.locateSevenZip()
        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoomTarPreview")
        let cacheRoot = try TestSupport.makeTempDir(prefix: "CrateLoomTarPreviewRoot")
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: cacheRoot)
        }

        let pkgDir = tempDir.appendingPathComponent("pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        try Data("tar preview text".utf8).write(to: pkgDir.appendingPathComponent("readme.txt"))
        let tgzURL = tempDir.appendingPathComponent("bundle.tar.gz")
        try TestSupport.runTool("/usr/bin/tar", args: ["-czf", tgzURL.path, "-C", tempDir.path, "pkg"], env: ["COPYFILE_DISABLE": "1"])

        let engine = ArchiveEngine(sevenZipURL: sevenZipURL)
        let session = ArchiveSession(archiveURL: tgzURL, engine: engine, previewCacheRoot: cacheRoot)
        let contents = try await session.open()
        let pkg = try #require(contents.rootEntries.first { $0.name == "pkg" })
        let readme = try #require(pkg.children?.first { $0.name == "readme.txt" })

        let previewURL = try await session.extractForPreview(entry: readme)
        #expect(try Data(contentsOf: previewURL) == Data("tar preview text".utf8))
        await session.close()
        #expect(!FileManager.default.fileExists(atPath: previewURL.path))
    }

    @Test("Purges stale Preview Cache directories on launch")
    func purgesStalePreviewCaches() throws {
        let cacheRoot = try TestSupport.makeTempDir(prefix: "CrateLoomStaleRoot")
        defer { try? FileManager.default.removeItem(at: cacheRoot) }

        let staleSessionDir = cacheRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staleSessionDir, withIntermediateDirectories: true)
        let staleFile = staleSessionDir.appendingPathComponent("old.txt")
        try Data("stale".utf8).write(to: staleFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: staleFile.path)

        PreviewCache.purgeStaleCaches(in: cacheRoot)
        #expect(!FileManager.default.fileExists(atPath: staleSessionDir.path))
    }

    @Test("Gates non-previewable binary/image formats and enforces 4 GiB large-file confirmation threshold")
    func evaluatesPreviewEligibilityAndCleansPartialFragments() throws {
        func makeEntry(_ name: String, size: UInt64) -> ArchiveEntry {
            ArchiveEntry(path: "dir/\(name)", name: name, isDirectory: false, uncompressedSize: size, compressedSize: nil, modifiedDate: nil)
        }

        // Unsupported binary / disk-image formats must NEVER trigger extraction
        #expect(PreviewEligibility.evaluate(entry: makeEntry("super.img", size: 12_310_000_000)) == .unsupportedBinaryOrImage(fileExtension: "img"))
        #expect(PreviewEligibility.evaluate(entry: makeEntry("firmware.bin", size: 1024)) == .unsupportedBinaryOrImage(fileExtension: "bin"))
        #expect(PreviewEligibility.evaluate(entry: makeEntry("app.apk", size: 50_000_000)) == .unsupportedBinaryOrImage(fileExtension: "apk"))
        #expect(PreviewEligibility.evaluate(entry: makeEntry("libfoo.dylib", size: 200_000)) == .unsupportedBinaryOrImage(fileExtension: "dylib"))
        #expect(PreviewEligibility.evaluate(entry: makeEntry("noextension", size: 100)) == .unsupportedBinaryOrImage(fileExtension: ""))

        // Previewable formats <= 4 GiB are allowed immediately (including common extensionless text files)
        #expect(PreviewEligibility.evaluate(entry: makeEntry("Super_Flasher_COS.bat", size: 6_000)) == .allowed)
        #expect(PreviewEligibility.evaluate(entry: makeEntry("notes.md", size: 2048)) == .allowed)
        #expect(PreviewEligibility.evaluate(entry: makeEntry("README", size: 512)) == .allowed)
        #expect(PreviewEligibility.evaluate(entry: makeEntry("photo.png", size: 4 * 1024 * 1024 * 1024)) == .allowed)
        // Nested archive files are not blindly extracted for content preview (double-click opens as Nested Archive)
        #expect(PreviewEligibility.evaluate(entry: makeEntry("nested.tar.zst", size: 500_000_000)) == .unsupportedBinaryOrImage(fileExtension: "zst"))

        // Previewable formats > 4 GiB require explicit confirmation
        let fiveGiB: UInt64 = 5 * 1024 * 1024 * 1024
        #expect(PreviewEligibility.evaluate(entry: makeEntry("movie.mp4", size: fiveGiB)) == .requiresLargeFileConfirmation(uncompressedSize: fiveGiB))

        // Partial fragment removal and global byte accounting
        let cacheRoot = try TestSupport.makeTempDir(prefix: "CrateLoomPartialRoot")
        defer { try? FileManager.default.removeItem(at: cacheRoot) }

        let cache = PreviewCache(rootDirectory: cacheRoot)
        let dir = try cache.ensureDirectory()
        let partialFile = dir.appendingPathComponent("partial.mp4")
        try Data(repeating: 0xAA, count: 4096).write(to: partialFile)
        #expect(cache.cachedByteSize() == 4096)
        #expect(PreviewCache.totalGlobalCachedBytes(in: cacheRoot) == 4096)

        cache.removePartialFile(for: "partial.mp4")
        #expect(!FileManager.default.fileExists(atPath: partialFile.path))
        #expect(PreviewCache.totalGlobalCachedBytes(in: cacheRoot) == 0)
    }

    @Test("Inspector thumbnail policy allows lightweight media/documents and skips compressed TAR, locked, and oversized entries")
    func evaluatesInspectorThumbnailPolicy() {
        func makeEntry(_ name: String, size: UInt64, isEncrypted: Bool = false) -> ArchiveEntry {
            ArchiveEntry(
                path: "docs/\(name)",
                name: name,
                isDirectory: false,
                uncompressedSize: size,
                compressedSize: nil,
                modifiedDate: nil,
                isEncrypted: isEncrypted
            )
        }

        #expect(PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("report.docx", size: 256_000), archiveFormat: .zip, isSessionUnlocked: false))
        #expect(PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("book.epub", size: 1_500_000), archiveFormat: .sevenZip, isSessionUnlocked: false))
        #expect(PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("photo.png", size: 2_000_000), archiveFormat: .zip, isSessionUnlocked: false))
        #expect(!PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("photo.png", size: 2_000_000), archiveFormat: .tarGz, isSessionUnlocked: false))
        #expect(!PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("secret.pdf", size: 100_000, isEncrypted: true), archiveFormat: .zip, isSessionUnlocked: false))
        #expect(PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("secret.pdf", size: 100_000, isEncrypted: true), archiveFormat: .zip, isSessionUnlocked: true))
        #expect(!PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("huge.mp4", size: 20 * 1024 * 1024), archiveFormat: .zip, isSessionUnlocked: false))
        #expect(!PreviewEligibility.supportsInspectorThumbnail(entry: makeEntry("disk.img", size: 1024), archiveFormat: .zip, isSessionUnlocked: false))
    }
}
