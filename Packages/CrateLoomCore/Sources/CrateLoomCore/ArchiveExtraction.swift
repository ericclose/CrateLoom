import Foundation

extension ArchiveEngine {
    public func extractAll(
        from archiveURL: URL,
        to destinationDirectory: URL,
        password: String? = nil,
        onProgress: (@Sendable (CompressionProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveEngineError.unsupportedFormat(archiveURL)
        }

        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        let stagingDir = destinationDirectory
            .appendingPathComponent(".CrateLoom-Extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        try await runExtraction(
            format: format,
            archiveURL: archiveURL,
            entryPaths: [],
            stagingDir: stagingDir,
            password: password,
            onProgress: onProgress
        )

        try Task.checkCancellation()

        let stagedTopLevel = try fm.contentsOfDirectory(
            at: stagingDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        let resolver = ConflictResolver(handler: onConflict)

        // Smart Extraction: 1 top-level Entry -> place directly; multiple -> wrap in folder named after Archive
        if stagedTopLevel.count <= 1 {
            var placed: [URL] = []
            for itemURL in stagedTopLevel {
                if let finalURL = try await placeStagedItem(itemURL, into: destinationDirectory, resolver: resolver) {
                    placed.append(finalURL)
                }
            }
            return placed
        } else {
            let folderName = format.stripArchiveExtension(from: archiveURL.lastPathComponent)
            let wrappedStage = stagingDir.appendingPathComponent(folderName, isDirectory: true)
            try fm.createDirectory(at: wrappedStage, withIntermediateDirectories: true)
            for itemURL in stagedTopLevel {
                let targetInWrapper = wrappedStage.appendingPathComponent(itemURL.lastPathComponent)
                try fm.moveItem(at: itemURL, to: targetInWrapper)
            }
            if let finalURL = try await placeStagedItem(wrappedStage, into: destinationDirectory, resolver: resolver) {
                return [finalURL]
            }
            return []
        }
    }

    public func extractEntries(
        _ entryPaths: [String],
        from archiveURL: URL,
        to destinationDirectory: URL,
        password: String? = nil,
        onProgress: (@Sendable (CompressionProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws -> [URL] {
        guard !entryPaths.isEmpty else {
            throw ArchiveEngineError.emptySources
        }
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveEngineError.unsupportedFormat(archiveURL)
        }

        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        let stagingDir = destinationDirectory
            .appendingPathComponent(".CrateLoom-Extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        try await runExtraction(
            format: format,
            archiveURL: archiveURL,
            entryPaths: entryPaths,
            stagingDir: stagingDir,
            password: password,
            onProgress: onProgress
        )

        try Task.checkCancellation()

        let resolver = ConflictResolver(handler: onConflict)
        var placed: [URL] = []

        for path in entryPaths {
            let stagedURL = stagingDir.appendingPathComponent(path).standardizedFileURL
            let rootPrefix = stagingDir.standardizedFileURL.path + "/"
            guard stagedURL.path.hasPrefix(rootPrefix), fm.fileExists(atPath: stagedURL.path) else {
                continue
            }
            if let finalURL = try await placeStagedItem(stagedURL, into: destinationDirectory, resolver: resolver) {
                placed.append(finalURL)
            }
        }

        return placed
    }

    private func runExtraction(
        format: ArchiveFormat,
        archiveURL: URL,
        entryPaths: [String],
        stagingDir: URL,
        password: String?,
        onProgress: (@Sendable (CompressionProgress) -> Void)?
    ) async throws {
        let passwordArg = "-p\(password ?? "")"
        let progressTracker = SevenZipProgressTracker(onProgress: onProgress)
        let chunkHandler: (@Sendable (String) -> Void)?
        if onProgress != nil {
            chunkHandler = { chunk in
                progressTracker.consume(chunk)
            }
        } else {
            chunkHandler = nil
        }

        let result: SevenZipProcessResult
        if format.isCompressedTar {
            var secondArgs = ["x", "-y", "-si", "-ttar", "-o\(stagingDir.path)"]
            if !entryPaths.isEmpty {
                secondArgs.append("--")
                secondArgs.append(contentsOf: entryPaths)
            }
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: ["x", "-so", passwordArg, archiveURL.path],
                secondArguments: secondArgs
            )
        } else {
            var args = ["x", "-y", "-bsp1", "-bb1", passwordArg, "-o\(stagingDir.path)", archiveURL.path]
            if !entryPaths.isEmpty {
                args.append("--")
                args.append(contentsOf: entryPaths)
            }
            result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                onOutputChunk: chunkHandler
            )
        }

        try Task.checkCancellation()

        guard result.exitCode == 0 else {
            throw classifyFailure(result: result, archiveURL: archiveURL, passwordProvided: password != nil)
        }
        progressTracker.finish()
    }

    private func placeStagedItem(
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
