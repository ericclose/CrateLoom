import Foundation
import Testing
@testable import CrateLoomCore

@Suite("CompressionDraft")
struct CompressionDraftTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-CompressionDraftTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Switching to an unsupported format clears encryption and split presets and updates default name")
    func formatSwitchEnforcesInvariants() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("report.txt")
        try Data("hello".utf8).write(to: file)

        var draft = try CompressionDraft(request: CompressionRequest.makeDefault(for: [file]))
        draft.isEncryptionEnabled = true
        draft.password = "secret"
        draft.confirmPassword = "secret"
        draft.splitPreset = .mb500

        // Pre-create report.tar.gz so switching to .tarGz recomputes a collision-safe unique name
        try Data("existing".utf8).write(to: dir.appendingPathComponent("report.tar.gz"))

        // Switching to tar.gz clears encryption and split preset and avoids filename collision
        draft.request.format = .tarGz
        #expect(!draft.isEncryptionEnabled)
        #expect(draft.splitPreset == .off)
        #expect(draft.resolvedSplitVolumeSize == nil)
        #expect(draft.request.archiveName == "report (2)")
        #expect(draft.canStart)

        // Switching to a single-file stream (.gz) preserves full filename in default base name
        draft.request.format = .gz
        #expect(draft.request.archiveName == "report.txt")
        #expect(draft.canStart)

        // Custom archive names are preserved across format switches
        draft.updateArchiveName("custom-name")
        draft.request.format = .zip
        #expect(draft.request.archiveName == "custom-name")

        // Single-source draft with empty archiveName is rejected even if isSeparateArchivesMode is toggled on
        draft.isSeparateArchivesMode = true
        draft.updateArchiveName("   ")
        #expect(!draft.isEffectiveSeparateArchivesMode)
        #expect(!draft.canStart)
        #expect(throws: CompressionDraftError.emptyArchiveName) {
            _ = try draft.buildRequests()
        }
    }

    @Test("Split Archive presets and custom volume sizes validate accurately")
    func splitVolumeValidationAndResolution() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("movie.bin")
        try Data("bytes".utf8).write(to: file)

        var draft = try CompressionDraft(request: CompressionRequest.makeDefault(for: [file]))
        draft.splitPreset = .mb100
        #expect(draft.resolvedSplitVolumeSize == .megabytes(100))

        draft.splitPreset = .gb1
        #expect(draft.resolvedSplitVolumeSize == .gigabytes(1))

        draft.splitPreset = .custom
        draft.customSplitValue = "0"
        #expect(draft.hasInvalidCustomSplitSize)
        #expect(!draft.canStart)
        #expect(throws: CompressionDraftError.invalidSplitVolumeSize) {
            _ = try draft.buildRequests()
        }

        draft.customSplitValue = " 250 "
        draft.customSplitUnit = .megabytes
        #expect(!draft.hasInvalidCustomSplitSize)
        #expect(draft.resolvedSplitVolumeSize == .megabytes(250))

        let built = try draft.buildRequests()
        #expect(built.count == 1)
        #expect(built[0].splitVolumeSize == .megabytes(250))
    }

    @Test("Encryption validation enforces matching non-empty passwords and header-encryption capability")
    func encryptionValidationAndSnapshot() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("notes.md")
        try Data("secret".utf8).write(to: file)

        var draft = try CompressionDraft(request: CompressionRequest.makeDefault(for: [file]))
        draft.request.format = .zip
        draft.isEncryptionEnabled = true
        draft.encryptHeaders = true
        draft.password = "alpha"
        draft.confirmPassword = "beta"

        #expect(draft.passwordMismatch)
        #expect(!draft.canStart)
        #expect(throws: CompressionDraftError.invalidEncryptionPassword) {
            _ = try draft.buildRequests()
        }

        draft.confirmPassword = "alpha"
        #expect(!draft.passwordMismatch)
        #expect(draft.canStart)

        let zipRequests = try draft.buildRequests()
        #expect(zipRequests[0].encryption == ArchiveEncryption(password: "alpha", encryptHeaders: false))

        draft.request.format = .sevenZip
        let sevenZipRequests = try draft.buildRequests()
        #expect(sevenZipRequests[0].encryption == ArchiveEncryption(password: "alpha", encryptHeaders: true))

        draft.clearPasswords()
        #expect(draft.password.isEmpty)
        #expect(draft.confirmPassword.isEmpty)
    }

    @Test("Exclusion Rules assemble presets and custom globs and are omitted for single-file streams")
    func exclusionRulesAssembly() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("data.json")
        try Data("{}".utf8).write(to: file)

        var draft = try CompressionDraft(request: CompressionRequest.makeDefault(for: [file]))
        draft.setExclusionPreset(.git, enabled: true)
        draft.setExclusionPreset(.nodeModules, enabled: true)
        draft.customExclusionInput = "*.log, *.tmp"

        let zipRequests = try draft.buildRequests()
        #expect(!zipRequests[0].exclusionRules.isEmpty)
        #expect(zipRequests[0].exclusionRules.contains(try #require(ExclusionRule(pattern: "*.log"))))
        #expect(zipRequests[0].exclusionRules.contains(try #require(ExclusionRule(pattern: ".git"))))

        draft.request.format = .gz
        let gzRequests = try draft.buildRequests()
        #expect(gzRequests[0].exclusionRules.isEmpty)
    }

    @Test("Separate Archives Mode expands multi-source draft with collision-safe names and reverts stream format when turned off")
    func separateArchivesExpansionAndFormatRevert() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = dir.appendingPathComponent("a.txt")
        let second = dir.appendingPathComponent("b.txt")
        try Data("1".utf8).write(to: first)
        try Data("2".utf8).write(to: second)
        // Pre-create collision for a.txt.gz
        try Data("existing".utf8).write(to: dir.appendingPathComponent("a.txt.gz"))

        var draft = try CompressionDraft(request: CompressionRequest.makeDefault(for: [first, second]))
        #expect(draft.canUseSeparateArchivesMode)
        #expect(!draft.canUseSingleFileFormats)

        draft.isSeparateArchivesMode = true
        #expect(draft.canUseSingleFileFormats)
        draft.request.format = .gz

        let expanded = try draft.buildRequests()
        #expect(expanded.count == 2)
        #expect(expanded[0].outputURL.lastPathComponent == "a.txt (2).gz")
        #expect(expanded[1].outputURL.lastPathComponent == "b.txt.gz")

        // Turning Separate Archives Mode off reverts single-file stream format back to .zip
        draft.isSeparateArchivesMode = false
        #expect(draft.request.format == .zip)
        #expect(draft.canStart)
    }

    @Test("BatchOperationRunner executes expanded CompressionDraft requests and handles cancellation")
    @MainActor
    func batchOperationRunnerExecutesAndCancelsExpandedRequests() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = dir.appendingPathComponent("one.txt")
        let second = dir.appendingPathComponent("two.txt")
        try Data("1".utf8).write(to: first)
        try Data("2".utf8).write(to: second)

        var draft = try CompressionDraft(request: CompressionRequest.makeDefault(for: [first, second]))
        draft.isSeparateArchivesMode = true
        let requests = try draft.buildRequests()
        #expect(requests.count == 2)

        let runner = BatchOperationRunner()
        let outcome = await runner.run(
            items: requests,
            itemLabel: { "\($0.archiveName).\($0.format.fileExtension)" }
        ) { req, context in
            let onProgress = context.beginAttempt(expectedBytes: 100)
            onProgress(OperationProgress(percentage: 100))
            return req.outputURL
        }

        if case .completed(let urls) = outcome {
            #expect(urls.map(\.lastPathComponent) == ["one.zip", "two.zip"])
        } else {
            Issue.record("Expected completed outcome for expanded requests")
        }

        // Verify external Task.cancel() mid-batch returns .cancelled cleanly
        let cancelRunner = BatchOperationRunner()
        let secondStarted = AsyncStream<Void>.makeStream()
        let cancelTask = Task { @MainActor in
            await cancelRunner.run(
                items: requests,
                itemLabel: { "\($0.archiveName).\($0.format.fileExtension)" }
            ) { req, _ in
                if req.archiveName == "two" {
                    secondStarted.continuation.yield()
                    try await Task.sleep(for: .seconds(10))
                }
                return req.outputURL
            }
        }
        for await _ in secondStarted.stream {
            cancelTask.cancel()
            break
        }
        let cancelledOutcome = await cancelTask.value
        if case .cancelled = cancelledOutcome {
            #expect(true)
        } else {
            Issue.record("Expected cancelled outcome when task is cancelled externally")
        }
    }
}
