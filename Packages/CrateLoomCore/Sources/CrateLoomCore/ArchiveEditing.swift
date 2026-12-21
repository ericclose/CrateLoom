import Foundation

extension ArchiveEngine {
    public func addSources(
        _ sources: [URL],
        into targetDirectoryPath: String = "",
        in archiveURL: URL,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil,
        onConflict: ConflictHandler? = nil
    ) async throws {
        guard !sources.isEmpty else {
            throw ArchiveEngineError.emptySources
        }
        let format = try requireEditableFormat(for: archiveURL)

        try await performAtomicEdit(on: archiveURL) { tempArchiveURL in
            let currentContents = try await openArchive(at: tempArchiveURL, password: password)
            var existingPaths = currentContents.allEntryIDs
            let normalizedTarget = ArchiveContents.normalizeDirectoryPath(targetDirectoryPath)

            let fm = FileManager.default
            let stageDir = archiveURL.deletingLastPathComponent()
                .appendingPathComponent(".CrateLoom-StageAdd-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stageDir) }

            let destFolderInStage = normalizedTarget.isEmpty
                ? stageDir
                : stageDir.appendingPathComponent(normalizedTarget, isDirectory: true)
            try fm.createDirectory(at: destFolderInStage, withIntermediateDirectories: true)

            let resolver = ConflictResolver(handler: onConflict)
            var stagedRelativePaths: [String] = []
            var pathsToDeleteBeforeAdd: [String] = []

            for source in sources {
                try Task.checkCancellation()
                let baseName = source.lastPathComponent
                let candidateArchivePath = normalizedTarget.isEmpty ? baseName : "\(normalizedTarget)/\(baseName)"

                let finalName: String
                if existingPaths.contains(candidateArchivePath) {
                    var isDir: ObjCBool = false
                    fm.fileExists(atPath: source.path, isDirectory: &isDir)
                    let existingEntry = currentContents.entry(for: candidateArchivePath)
                    let incomingAttrs = try? fm.attributesOfItem(atPath: source.path)
                    let conflict = FileConflict(
                        name: baseName,
                        destinationPath: candidateArchivePath,
                        isDirectory: existingEntry?.isDirectory ?? isDir.boolValue,
                        existingSize: existingEntry?.isDirectory == true ? nil : existingEntry?.uncompressedSize,
                        existingModifiedDate: existingEntry?.modifiedDate,
                        incomingSize: isDir.boolValue ? nil : (incomingAttrs?[.size] as? NSNumber)?.uint64Value,
                        incomingModifiedDate: incomingAttrs?[.modificationDate] as? Date
                    )
                    switch await resolver.resolve(conflict) {
                    case .replace:
                        finalName = baseName
                        if !pathsToDeleteBeforeAdd.contains(candidateArchivePath) {
                            pathsToDeleteBeforeAdd.append(candidateArchivePath)
                        }
                    case .overwriteIfNewer:
                        if conflict.isIncomingNewer {
                            finalName = baseName
                            if !pathsToDeleteBeforeAdd.contains(candidateArchivePath) {
                                pathsToDeleteBeforeAdd.append(candidateArchivePath)
                            }
                        } else {
                            continue
                        }
                    case .keepBoth:
                        finalName = Self.uniqueEntryName(
                            baseName: baseName,
                            in: normalizedTarget,
                            existingPaths: existingPaths,
                            isDirectory: isDir.boolValue
                        )
                    case .skip:
                        continue
                    }
                } else {
                    finalName = baseName
                }

                let stagedItemURL = destFolderInStage.appendingPathComponent(finalName)
                if fm.fileExists(atPath: stagedItemURL.path) {
                    try fm.removeItem(at: stagedItemURL)
                }
                try fm.copyItem(at: source, to: stagedItemURL)
                let relPath = normalizedTarget.isEmpty ? finalName : "\(normalizedTarget)/\(finalName)"
                existingPaths.insert(relPath)
                if !stagedRelativePaths.contains(relPath) {
                    stagedRelativePaths.append(relPath)
                }
            }

            guard !stagedRelativePaths.isEmpty else { return }

            if !pathsToDeleteBeforeAdd.isEmpty {
                var delArgs = ["d"]
                if let password, !password.isEmpty {
                    delArgs.append("-p\(password)")
                }
                delArgs.append(contentsOf: [tempArchiveURL.path, "--"])
                delArgs.append(contentsOf: pathsToDeleteBeforeAdd)
                let delResult = try await SevenZipRunner.runStreaming(
                    executableURL: sevenZipURL,
                    arguments: delArgs,
                    onOutputChunk: nil
                )
                guard delResult.exitCode == 0 else {
                    throw classifyFailure(result: delResult, archiveURL: archiveURL, passwordProvided: password != nil)
                }
            }

            var addArgs = ["a", "-t\(format.rawValue)", "-mmt=on", "-bsp1", "-bb1"]
            addArgs.append(contentsOf: Self.encryptionArguments(for: format, password: password))
            addArgs.append(tempArchiveURL.path)
            addArgs.append(contentsOf: stagedRelativePaths)

            let (tracker, chunkHandler) = Self.makeProgressHandler(onProgress: onProgress)
            let addResult = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: addArgs,
                currentDirectoryURL: stageDir,
                onOutputChunk: chunkHandler
            )
            try Task.checkCancellation()
            guard addResult.exitCode == 0 else {
                throw classifyFailure(result: addResult, archiveURL: archiveURL, passwordProvided: password != nil)
            }
            tracker.finish()
        }
    }

    public func deleteEntries(
        _ entryPaths: [String],
        from archiveURL: URL,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws {
        guard !entryPaths.isEmpty else {
            throw ArchiveEngineError.emptySources
        }
        _ = try requireEditableFormat(for: archiveURL)

        try await performAtomicEdit(on: archiveURL) { tempArchiveURL in
            var args = ["d", "-bsp1", "-bb1"]
            if let password, !password.isEmpty {
                args.append("-p\(password)")
            }
            args.append(contentsOf: [tempArchiveURL.path, "--"])
            args.append(contentsOf: entryPaths)

            let (tracker, chunkHandler) = Self.makeProgressHandler(onProgress: onProgress)
            let result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                onOutputChunk: chunkHandler
            )
            try Task.checkCancellation()
            guard result.exitCode == 0 else {
                throw classifyFailure(result: result, archiveURL: archiveURL, passwordProvided: password != nil)
            }
            tracker.finish()
        }
    }

    public func renameEntry(
        at oldPath: String,
        to newName: String,
        in archiveURL: URL,
        password: String? = nil
    ) async throws {
        let trimmed = try Self.validateEntryName(newName)
        let format = try requireEditableFormat(for: archiveURL)
        let canonicalArchiveURL = archiveURL.resolvingSymlinksInPath().standardizedFileURL

        let normalizedOld = SevenZipListingParser.normalizePath(oldPath)
        let parent = (normalizedOld as NSString).deletingLastPathComponent
        let newPath = parent.isEmpty ? trimmed : "\(parent)/\(trimmed)"
        guard newPath != normalizedOld else { return }

        try await performAtomicEdit(on: archiveURL) { tempArchiveURL in
            if format == .zip && (password == nil || password?.isEmpty == true) {
                let renamedInProcess = try await Task.detached(priority: .userInitiated) {
                    try InProcessZipRenamer.tryRename(
                        from: normalizedOld,
                        to: newPath,
                        sourceArchiveURL: canonicalArchiveURL,
                        tempArchiveURL: tempArchiveURL
                    )
                }.value
                if renamedInProcess {
                    return
                }
            }

            var args = ["rn"]
            if let password, !password.isEmpty {
                args.append("-p\(password)")
            }
            args.append(contentsOf: [tempArchiveURL.path, normalizedOld, newPath])
            let result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                onOutputChunk: nil
            )
            try Task.checkCancellation()
            guard result.exitCode == 0 else {
                throw classifyFailure(result: result, archiveURL: archiveURL, passwordProvided: password != nil)
            }
        }
    }

    public func createFolder(
        named folderName: String,
        in targetDirectoryPath: String = "",
        of archiveURL: URL,
        password: String? = nil
    ) async throws {
        let trimmed = try Self.validateEntryName(folderName)
        let format = try requireEditableFormat(for: archiveURL)
        let normalizedTarget = ArchiveContents.normalizeDirectoryPath(targetDirectoryPath)
        let relativeFolderPath = normalizedTarget.isEmpty ? trimmed : "\(normalizedTarget)/\(trimmed)"

        try await performAtomicEdit(on: archiveURL) { tempArchiveURL in
            let fm = FileManager.default
            let stageDir = archiveURL.deletingLastPathComponent()
                .appendingPathComponent(".CrateLoom-StageDir-\(UUID().uuidString)", isDirectory: true)
            let folderInStage = stageDir.appendingPathComponent(relativeFolderPath, isDirectory: true)
            try fm.createDirectory(at: folderInStage, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stageDir) }

            var args = ["a", "-t\(format.rawValue)"]
            args.append(contentsOf: Self.encryptionArguments(for: format, password: password))
            args.append(tempArchiveURL.path)
            args.append(relativeFolderPath)

            let result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                currentDirectoryURL: stageDir,
                onOutputChunk: nil
            )
            try Task.checkCancellation()
            guard result.exitCode == 0 else {
                throw classifyFailure(result: result, archiveURL: archiveURL, passwordProvided: password != nil)
            }
        }
    }

    public func updateEntry(
        at entryPath: String,
        from localFileURL: URL,
        in archiveURL: URL,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws {
        let normalized = SevenZipListingParser.normalizePath(entryPath)
        let parent = (normalized as NSString).deletingLastPathComponent
        let targetDir = parent == "." ? "" : parent
        try await addSources(
            [localFileURL],
            into: targetDir,
            in: archiveURL,
            password: password,
            onProgress: onProgress,
            onConflict: { _ in ConflictDecision(action: .replace, applyToAll: true) }
        )
    }

    private func requireEditableFormat(for url: URL) throws -> ArchiveFormat {
        guard let format = ArchiveFormat.detect(from: url) else {
            throw ArchiveEngineError.unsupportedFormat(url)
        }
        guard format.isEditable else {
            throw ArchiveEngineError.readOnlyArchive(url)
        }
        return format
    }

    private func performAtomicEdit(
        on archiveURL: URL,
        edit: @Sendable (URL) async throws -> Void
    ) async throws {
        let canonicalArchiveURL = archiveURL.resolvingSymlinksInPath().standardizedFileURL
        try await ArchiveWriteCoordinator.shared.withWriteLock(for: canonicalArchiveURL) {
            try Task.checkCancellation()
            let fm = FileManager.default
            let ext = canonicalArchiveURL.pathExtension
            let tempCopyURL = canonicalArchiveURL.deletingLastPathComponent()
                .appendingPathComponent(".CrateLoom-Edit-\(UUID().uuidString).\(ext)")
            try fm.copyItem(at: canonicalArchiveURL, to: tempCopyURL)
            defer {
                if fm.fileExists(atPath: tempCopyURL.path) {
                    try? fm.removeItem(at: tempCopyURL)
                }
            }

            try await edit(tempCopyURL)
            try Task.checkCancellation()
            _ = try fm.replaceItemAt(canonicalArchiveURL, withItemAt: tempCopyURL)
        }
    }

    private static func validateEntryName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("\\"), trimmed != ".", trimmed != ".." else {
            throw ArchiveEngineError.invalidEntryName(raw)
        }
        return trimmed
    }

    private static func encryptionArguments(for format: ArchiveFormat, password: String?) -> [String] {
        guard let password, !password.isEmpty else { return [] }
        switch format {
        case .zip:
            return ["-mem=AES256", "-p\(password)"]
        case .sevenZip:
            return ["-mhe=on", "-p\(password)"]
        default:
            return []
        }
    }

    private static func makeProgressHandler(
        onProgress: (@Sendable (OperationProgress) -> Void)?
    ) -> (SevenZipProgressTracker, (@Sendable (String) -> Void)?) {
        let tracker = SevenZipProgressTracker(onProgress: onProgress)
        let chunkHandler: (@Sendable (String) -> Void)?
        if onProgress != nil {
            chunkHandler = { chunk in tracker.consume(chunk) }
        } else {
            chunkHandler = nil
        }
        return (tracker, chunkHandler)
    }

    private static func uniqueEntryName(
        baseName: String,
        in targetDirectory: String,
        existingPaths: Set<String>,
        isDirectory: Bool
    ) -> String {
        let ext = isDirectory ? "" : (baseName as NSString).pathExtension
        let stem = isDirectory || ext.isEmpty
            ? baseName
            : (baseName as NSString).deletingPathExtension

        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let fullPath = targetDirectory.isEmpty ? candidate : "\(targetDirectory)/\(candidate)"
            if !existingPaths.contains(fullPath) {
                return candidate
            }
            counter += 1
        }
    }
}
