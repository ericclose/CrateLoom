import Foundation

public enum ExtractionStrategy: Sendable, Equatable {
    /// Smart Extraction: unpack directly when there is a single top-level Entry; otherwise wrap in a folder named after the Archive.
    case smart
    /// Forced-Folder Extraction: always wrap extracted contents in a folder named after the Archive.
    case forcedFolder
}

extension ArchiveEngine {
    private static let smartExtractionNoiseNames: Set<String> = [".DS_Store", "__MACOSX"]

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

            // Ignore top-level macOS metadata noise (.DS_Store, __MACOSX) when Smart Extraction
            // determines whether the Archive has a single top-level Entry or needs an enclosing folder.
            let meaningfulTopLevel = stagedTopLevel.filter { !Self.smartExtractionNoiseNames.contains($0.lastPathComponent) }
            let smartCandidates = meaningfulTopLevel.isEmpty ? stagedTopLevel : meaningfulTopLevel

            // Smart Extraction wraps only multi-root Archives; Forced-Folder Extraction always wraps in a named folder.
            let shouldWrapInFolder = strategy == .forcedFolder || smartCandidates.count > 1
            if !shouldWrapInFolder {
                for entryURL in smartCandidates {
                    try Self.validateMovedItemBoundary(entryURL, entryPath: entryURL.lastPathComponent)
                }
                var placed: [URL] = []
                for entryURL in smartCandidates {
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
            let resolver = ConflictResolver(handler: onConflict)
            let rootPrefix = payloadDir.standardizedFileURL.path + "/"

            // Deduplicate overlapping selections (e.g. selecting both "dir" and "dir/file.txt")
            // so moving "dir" out of staging never leaves a stale child URL in validatedItems.
            let sortedNormalized = entryPaths
                .map { ArchiveContents.normalizeDirectoryPath($0) }
                .filter { !$0.isEmpty }
                .sorted { $0.count < $1.count }
            var deduplicatedPaths: [String] = []
            for path in sortedNormalized {
                if deduplicatedPaths.contains(where: { $0 == path || path.hasPrefix($0 + "/") }) {
                    continue
                }
                deduplicatedPaths.append(path)
            }

            // Pre-validate every selected item against its own final destination boundary
            // BEFORE moving anything out of staging (prevents flattened relative symlinks from escaping).
            var validatedItems: [URL] = []
            for path in deduplicatedPaths {
                try Task.checkCancellation()
                let stagedURL = payloadDir.appendingPathComponent(path).standardizedFileURL
                var st = stat()
                guard stagedURL.path.hasPrefix(rootPrefix), lstat(stagedURL.path, &st) == 0 else {
                    continue
                }
                try Self.validateMovedItemBoundary(stagedURL, entryPath: path)
                validatedItems.append(stagedURL)
            }

            var placed: [URL] = []
            for stagedURL in validatedItems {
                try Task.checkCancellation()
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
        try Self.validateExtractedLinks(in: payloadDir)
        try Task.checkCancellation()
        return try await place(stagingRoot, payloadDir)
    }

    /// Validates an individual staged file, symlink, or directory against its own final destination boundary
    /// before it is flattened/moved into `destinationDirectory`.
    static func validateMovedItemBoundary(_ stagedURL: URL, entryPath: String) throws {
        var st = stat()
        guard lstat(stagedURL.path, &st) == 0 else { return }
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            let linkTarget = try FileManager.default.destinationOfSymbolicLink(atPath: stagedURL.path)
            let virtualRoot = "/__crateloom_dest__"
            let resolved: String
            if linkTarget.hasPrefix("/") {
                resolved = URL(fileURLWithPath: linkTarget).standardizedFileURL.path
            } else {
                resolved = URL(fileURLWithPath: linkTarget, relativeTo: URL(fileURLWithPath: virtualRoot, isDirectory: true))
                    .standardizedFileURL.path
            }
            if linkTarget.hasPrefix("/") || (resolved != virtualRoot && !resolved.hasPrefix(virtualRoot + "/")) {
                throw ArchiveEngineError.unsafeExtractionPath(
                    entryPath: entryPath,
                    reason: "symlink target \"\(linkTarget)\" escapes destination"
                )
            }
        } else if fileType == S_IFDIR {
            try validateExtractedLinks(in: stagedURL)
        }
    }

    /// Validates every extracted symbolic link and hardlink inside `payloadDir` before any item is moved
    /// into the final destination. Throws `ArchiveEngineError.unsafeExtractionPath` if any resolved link
    /// target escapes `payloadDir` (Zip-Slip / external hardlink protection).
    static func validateExtractedLinks(in payloadDir: URL) throws {
        let fm = FileManager.default
        let canonicalRoot = payloadDir.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"

        func isWithinRoot(_ path: String) -> Bool {
            path == canonicalRoot || path.hasPrefix(rootPrefix)
        }

        func relativeEntryPath(for itemURL: URL) -> String {
            let itemPath = itemURL.standardizedFileURL.path
            let rawPrefix = payloadDir.standardizedFileURL.path
            let prefix = rawPrefix.hasSuffix("/") ? rawPrefix : rawPrefix + "/"
            if itemPath.hasPrefix(prefix) {
                return String(itemPath.dropFirst(prefix.count))
            }
            let canonicalItem = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
            if canonicalItem.hasPrefix(rootPrefix) {
                return String(canonicalItem.dropFirst(rootPrefix.count))
            }
            return itemURL.lastPathComponent
        }

        struct InodeKey: Hashable {
            let dev: dev_t
            let ino: ino_t
        }
        var hardlinkTracker: [InodeKey: (nlink: UInt64, seen: UInt64, firstEntry: String)] = [:]

        guard let enumerator = fm.enumerator(
            at: payloadDir,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
            options: []
        ) else {
            return
        }

        for case let itemURL as URL in enumerator {
            var st = stat()
            guard lstat(itemURL.path, &st) == 0 else { continue }
            let fileType = st.st_mode & S_IFMT

            if fileType == S_IFLNK {
                let entryPath = relativeEntryPath(for: itemURL)
                let linkTarget = try fm.destinationOfSymbolicLink(atPath: itemURL.path)

                let lexicalResolved: String
                if linkTarget.hasPrefix("/") {
                    lexicalResolved = URL(fileURLWithPath: linkTarget).standardizedFileURL.path
                } else {
                    let canonicalParent = itemURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                    lexicalResolved = URL(fileURLWithPath: linkTarget, relativeTo: canonicalParent).standardizedFileURL.path
                }
                let realResolved = URL(fileURLWithPath: lexicalResolved).resolvingSymlinksInPath().standardizedFileURL.path

                if !isWithinRoot(lexicalResolved) || !isWithinRoot(realResolved) {
                    throw ArchiveEngineError.unsafeExtractionPath(
                        entryPath: entryPath,
                        reason: "symlink target \"\(linkTarget)\" escapes destination"
                    )
                }
            } else if fileType == S_IFREG && st.st_nlink > 1 {
                let key = InodeKey(dev: st.st_dev, ino: st.st_ino)
                if var existing = hardlinkTracker[key] {
                    existing.seen += 1
                    hardlinkTracker[key] = existing
                } else {
                    hardlinkTracker[key] = (
                        nlink: UInt64(st.st_nlink),
                        seen: 1,
                        firstEntry: relativeEntryPath(for: itemURL)
                    )
                }
            }
        }

        for info in hardlinkTracker.values where info.seen < info.nlink {
            throw ArchiveEngineError.unsafeExtractionPath(
                entryPath: info.firstEntry,
                reason: "hardlink references a file outside the extraction destination"
            )
        }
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

    static func pathExistsOrSymlink(at url: URL) -> Bool {
        var st = stat()
        return FileManager.default.fileExists(atPath: url.path) || lstat(url.path, &st) == 0
    }

    private func placeStagedEntry(
        _ stagedURL: URL,
        into destinationDirectory: URL,
        resolver: ConflictResolver
    ) async throws -> URL? {
        let fm = FileManager.default
        let targetURL = destinationDirectory.appendingPathComponent(stagedURL.lastPathComponent)

        if !Self.pathExistsOrSymlink(at: targetURL) {
            try fm.moveItem(at: stagedURL, to: targetURL)
            return targetURL
        }

        var isDir: ObjCBool = false
        fm.fileExists(atPath: targetURL.path, isDirectory: &isDir)
        let existingAttrs = try? fm.attributesOfItem(atPath: targetURL.path)
        let incomingAttrs = try? fm.attributesOfItem(atPath: stagedURL.path)
        var incomingIsDir: ObjCBool = false
        fm.fileExists(atPath: stagedURL.path, isDirectory: &incomingIsDir)

        let conflict = FileConflict(
            name: targetURL.lastPathComponent,
            destinationPath: targetURL.path,
            isDirectory: isDir.boolValue,
            existingSize: isDir.boolValue ? nil : (existingAttrs?[.size] as? NSNumber)?.uint64Value,
            existingModifiedDate: existingAttrs?[.modificationDate] as? Date,
            incomingSize: incomingIsDir.boolValue ? nil : (incomingAttrs?[.size] as? NSNumber)?.uint64Value,
            incomingModifiedDate: incomingAttrs?[.modificationDate] as? Date
        )

        switch await resolver.resolve(conflict) {
        case .replace:
            try fm.removeItem(at: targetURL)
            try fm.moveItem(at: stagedURL, to: targetURL)
            return targetURL
        case .overwriteIfNewer:
            if conflict.isIncomingNewer {
                try fm.removeItem(at: targetURL)
                try fm.moveItem(at: stagedURL, to: targetURL)
                return targetURL
            }
            return nil
        case .keepBoth:
            let uniqueURL = ConflictNameGenerator.uniqueURL(for: targetURL)
            try fm.moveItem(at: stagedURL, to: uniqueURL)
            return uniqueURL
        case .skip:
            return nil
        }
    }
}
