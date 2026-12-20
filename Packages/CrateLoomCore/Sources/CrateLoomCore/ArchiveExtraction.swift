import Foundation

public enum ExtractionStrategy: Sendable, Equatable {
    /// Smart Extraction: unpack directly when there is a single top-level Entry; otherwise wrap in a folder named after the Archive.
    case smart
    /// Forced-Folder Extraction: always wrap extracted contents in a folder named after the Archive.
    case forcedFolder
}

extension ArchiveEngine {
    public func extractAll(
        from archiveURL: URL,
        to destinationDirectory: URL,
        strategy: ExtractionStrategy = .smart,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        try await withStagingExtraction(
            archiveURL: archiveURL,
            entryPaths: [],
            destinationDirectory: destinationDirectory,
            password: password,
            onProgress: onProgress
        ) { stagingRoot, payloadDir in
            let fm = FileManager.default
            let stagedTopLevel = try fm.contentsOfDirectory(
                at: payloadDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            let resolver = ConflictResolver(handler: onConflict)

            // Smart Extraction wraps only multi-root Archives; Forced-Folder Extraction always wraps in a named folder.
            let shouldWrapInFolder = strategy == .forcedFolder || stagedTopLevel.count > 1
            if !shouldWrapInFolder {
                var placed: [URL] = []
                for entryURL in stagedTopLevel {
                    try Task.checkCancellation()
                    if let finalURL = try await placeStagedEntry(entryURL, into: destinationDirectory, resolver: resolver) {
                        placed.append(finalURL)
                    }
                }
                return placed
            } else {
                let folderName = ArchiveFormat.stripArchiveExtension(from: archiveURL.lastPathComponent)
                let wrappedStage = stagingRoot
                    .appendingPathComponent("wrapped", isDirectory: true)
                    .appendingPathComponent(folderName, isDirectory: true)
                try fm.createDirectory(at: wrappedStage, withIntermediateDirectories: true)
                for entryURL in stagedTopLevel {
                    try Task.checkCancellation()
                    let targetInWrapper = wrappedStage.appendingPathComponent(entryURL.lastPathComponent)
                    try fm.moveItem(at: entryURL, to: targetInWrapper)
                }
                if let finalURL = try await placeStagedEntry(wrappedStage, into: destinationDirectory, resolver: resolver) {
                    return [finalURL]
                }
                return []
            }
        }
    }

    public func extractEntries(
        _ entryPaths: [String],
        from archiveURL: URL,
        to destinationDirectory: URL,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        guard !entryPaths.isEmpty else {
            throw ArchiveEngineError.emptySources
        }

        return try await withStagingExtraction(
            archiveURL: archiveURL,
            entryPaths: entryPaths,
            destinationDirectory: destinationDirectory,
            password: password,
            onProgress: onProgress
        ) { _, payloadDir in
            let fm = FileManager.default
            let resolver = ConflictResolver(handler: onConflict)
            var placed: [URL] = []

            for path in entryPaths {
                try Task.checkCancellation()
                let stagedURL = payloadDir.appendingPathComponent(path).standardizedFileURL
                let rootPrefix = payloadDir.standardizedFileURL.path + "/"
                guard stagedURL.path.hasPrefix(rootPrefix), fm.fileExists(atPath: stagedURL.path) else {
                    continue
                }
                if let finalURL = try await placeStagedEntry(stagedURL, into: destinationDirectory, resolver: resolver) {
                    placed.append(finalURL)
                }
            }
            return placed
        }
    }

    private func withStagingExtraction(
        archiveURL: URL,
        entryPaths: [String],
        destinationDirectory: URL,
        password: String?,
        onProgress: (@Sendable (OperationProgress) -> Void)?,
        place: (_ stagingRoot: URL, _ payloadDir: URL) async throws -> [URL]
    ) async throws -> [URL] {
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveEngineError.unsupportedFormat(archiveURL)
        }

        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        let stagingRoot = destinationDirectory
            .appendingPathComponent(".CrateLoom-Extract-\(UUID().uuidString)", isDirectory: true)
        let payloadDir = stagingRoot.appendingPathComponent("payload", isDirectory: true)
        try fm.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }

        try await runExtraction(
            format: format,
            archiveURL: archiveURL,
            entryPaths: entryPaths,
            payloadDir: payloadDir,
            password: password,
            onProgress: onProgress
        )

        try Task.checkCancellation()
        return try await place(stagingRoot, payloadDir)
    }

    private func runExtraction(
        format: ArchiveFormat,
        archiveURL: URL,
        entryPaths: [String],
        payloadDir: URL,
        password: String?,
        onProgress: (@Sendable (OperationProgress) -> Void)?
    ) async throws {
        let passwordArg = "-p\(password ?? "")"
        let progressTracker = SevenZipProgressTracker(onProgress: onProgress)
        let stdoutChunkHandler: (@Sendable (String) -> Void)?
        let stderrChunkHandler: (@Sendable (String) -> Void)?
        if onProgress != nil {
            stdoutChunkHandler = { chunk in
                progressTracker.consume(chunk, streamID: 0)
            }
            stderrChunkHandler = { chunk in
                progressTracker.consume(chunk, streamID: 1)
            }
        } else {
            stdoutChunkHandler = nil
            stderrChunkHandler = nil
        }

        let result: SevenZipProcessResult
        if format.isCompressedTar {
            var firstArgs = ["x", "-so", "-mmt=on"]
            if onProgress != nil {
                firstArgs.append("-bsp2")
            }
            firstArgs.append(contentsOf: [passwordArg, archiveURL.path])

            var secondArgs = ["x", "-y", "-mmt=on", "-bb1", "-si", "-ttar", "-o\(payloadDir.path)"]
            if !entryPaths.isEmpty {
                secondArgs.append("--")
                secondArgs.append(contentsOf: entryPaths)
            }
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: firstArgs,
                secondArguments: secondArgs,
                onOutputChunk: stdoutChunkHandler,
                onFirstStderrChunk: stderrChunkHandler
            )
        } else {
            var args = ["x", "-y", "-mmt=on", "-bsp1", "-bb1", passwordArg, "-o\(payloadDir.path)", archiveURL.path]
            if !entryPaths.isEmpty && !format.isSingleFileStream {
                args.append("--")
                args.append(contentsOf: entryPaths)
            }
            result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                onOutputChunk: stdoutChunkHandler
            )
        }

        try Task.checkCancellation()

        guard result.exitCode == 0 else {
            throw classifyFailure(result: result, archiveURL: archiveURL, passwordProvided: password != nil)
        }
        progressTracker.finish()
    }

    private func placeStagedEntry(
        _ stagedURL: URL,
        into destinationDirectory: URL,
        resolver: ConflictResolver
    ) async throws -> URL? {
        let fm = FileManager.default
        let targetURL = destinationDirectory.appendingPathComponent(stagedURL.lastPathComponent)

        if !fm.fileExists(atPath: targetURL.path) {
            try fm.moveItem(at: stagedURL, to: targetURL)
            return targetURL
        }

        var isDir: ObjCBool = false
        fm.fileExists(atPath: targetURL.path, isDirectory: &isDir)
        let conflict = FileConflict(
            name: targetURL.lastPathComponent,
            destinationPath: targetURL.path,
            isDirectory: isDir.boolValue
        )

        switch await resolver.resolve(conflict) {
        case .replace:
            try fm.removeItem(at: targetURL)
            try fm.moveItem(at: stagedURL, to: targetURL)
            return targetURL
        case .keepBoth:
            let uniqueURL = ConflictNameGenerator.uniqueURL(for: targetURL)
            try fm.moveItem(at: stagedURL, to: uniqueURL)
            return uniqueURL
        case .skip:
            return nil
        }
    }
}
