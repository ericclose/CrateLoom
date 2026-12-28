import Foundation

public enum ArchiveFormat: String, Sendable, Equatable, CaseIterable {
    case zip
    case sevenZip = "7z"
    case tar
    case tarGz = "tar.gz"
    case tarBz2 = "tar.bz2"
    case tarXz = "tar.xz"
    case tarZst = "tar.zst"
    case rar
    case gz
    case zst
    case xz
    case bz2
    case lzma
    case iso
    case dmg
    case cab
    case xar
    case pkg
    case deb
    case rpm
    case cpio
    case wim
    case splitVolume = "001"

    public var isEditable: Bool {
        self == .zip || self == .sevenZip
    }

    public var isCompressedTar: Bool {
        switch self {
        case .tarGz, .tarBz2, .tarXz, .tarZst:
            return true
        default:
            return false
        }
    }

    public var isSingleFileStream: Bool {
        switch self {
        case .gz, .zst, .xz, .bz2, .lzma:
            return true
        default:
            return false
        }
    }

    public static var supportedFileExtensions: [String] {
        [
            "zip", "7z", "tar",
            "gz", "gzip", "tgz",
            "bz2", "bzip2", "tbz2", "tbz",
            "xz", "txz",
            "zst", "zstd", "tzst",
            "rar", "lzma",
            "iso", "dmg", "cab", "xar", "pkg", "deb", "rpm", "cpio", "wim",
            "001",
        ]
    }

    /// Returns `true` when `name` is a safe single-component filename (non-empty, not `.` or `..`,
    /// and free of path separators or NUL bytes).
    public static func isSafeArchiveName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && trimmed != "."
            && trimmed != ".."
            && !trimmed.contains("/")
            && !trimmed.contains("\\")
            && !trimmed.contains("\0")
    }

    private static let compoundSuffixes = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst",
        ".7z.001", ".zip.001", ".rar.001",
    ]

    private static let singleFileStreamSuffixes = [
        ".zst", ".zstd", ".gz", ".gzip", ".bz2", ".bzip2", ".xz", ".lzma",
    ]

    /// Formats a collision-numbered filename while preserving `ext` (e.g. `"report (2).pdf"`).
    public static func numberedFilename(stem: String, ext: String, counter: Int) -> String {
        ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
    }

    /// Splits a filename into `(stem, extensionWithoutLeadingDot)` while preserving compound
    /// archive suffixes (such as `.tar.gz`, `.7z.001`, and wrapped single-file streams like
    /// `report.pdf.zst`) and keeping dotfiles extensionless.
    public static func splitStemAndExtension(
        from filename: String,
        isDirectory: Bool = false
    ) -> (stem: String, ext: String) {
        guard !isDirectory else { return (filename, "") }
        let lower = filename.lowercased()
        for suffix in compoundSuffixes where lower.hasSuffix(suffix) {
            let stem = String(filename.dropLast(suffix.count))
            guard !stem.isEmpty else { return (filename, "") }
            let ext = String(filename.suffix(suffix.count - 1))
            return (stem, ext)
        }
        for suffix in singleFileStreamSuffixes where lower.hasSuffix(suffix) {
            let inner = String(filename.dropLast(suffix.count))
            guard !inner.isEmpty else { return (filename, "") }
            let outerExt = String(filename.suffix(suffix.count - 1))
            let (innerStem, innerExt) = splitSimpleExtension(from: inner)
            if !innerExt.isEmpty {
                return (innerStem, "\(innerExt).\(outerExt)")
            }
            return (inner, outerExt)
        }
        return splitSimpleExtension(from: filename)
    }

    private static func splitSimpleExtension(from filename: String) -> (stem: String, ext: String) {
        let ext = (filename as NSString).pathExtension
        guard !ext.isEmpty else { return (filename, "") }
        let stem = (filename as NSString).deletingPathExtension
        guard !stem.isEmpty else { return (filename, "") }
        return (stem, ext)
    }

    public static func stripArchiveExtension(from filename: String) -> String {
        let lower = filename.lowercased()
        let candidate: String
        if let matched = compoundSuffixes.first(where: { lower.hasSuffix($0) }) {
            candidate = String(filename.dropLast(matched.count))
        } else {
            let stem = (filename as NSString).deletingPathExtension
            candidate = stem.isEmpty ? filename : stem
        }
        return isSafeArchiveName(candidate) ? candidate : "Archive"
    }

    public static func detect(from url: URL) -> ArchiveFormat? {
        let lowerName = url.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") {
            return .tarGz
        }
        if lowerName.hasSuffix(".tar.bz2") || lowerName.hasSuffix(".tbz2") || lowerName.hasSuffix(".tbz") {
            return .tarBz2
        }
        if lowerName.hasSuffix(".tar.xz") || lowerName.hasSuffix(".txz") {
            return .tarXz
        }
        if lowerName.hasSuffix(".tar.zst") || lowerName.hasSuffix(".tzst") {
            return .tarZst
        }
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "7z": return .sevenZip
        case "tar": return .tar
        case "rar": return .rar
        case "gz", "gzip": return .gz
        case "zst", "zstd": return .zst
        case "xz": return .xz
        case "bz2", "bzip2": return .bz2
        case "lzma": return .lzma
        case "iso": return .iso
        case "dmg": return .dmg
        case "cab": return .cab
        case "xar": return .xar
        case "pkg": return .pkg
        case "deb": return .deb
        case "rpm": return .rpm
        case "cpio": return .cpio
        case "wim": return .wim
        case "001": return .splitVolume
        default:
            return nil
        }
    }
}

public struct ArchiveEntry: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let uncompressedSize: UInt64
    public let compressedSize: UInt64?
    public let modifiedDate: Date?
    public let isEncrypted: Bool
    public let children: [ArchiveEntry]?

    public init(
        path: String,
        name: String,
        isDirectory: Bool,
        uncompressedSize: UInt64,
        compressedSize: UInt64?,
        modifiedDate: Date?,
        isEncrypted: Bool = false,
        children: [ArchiveEntry]? = nil
    ) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.uncompressedSize = uncompressedSize
        self.compressedSize = compressedSize
        self.modifiedDate = modifiedDate
        self.isEncrypted = isEncrypted
        self.children = children
    }

    func replacingPath(_ newPath: String) -> ArchiveEntry {
        ArchiveEntry(
            path: newPath,
            name: (newPath as NSString).lastPathComponent,
            isDirectory: isDirectory,
            uncompressedSize: uncompressedSize,
            compressedSize: compressedSize,
            modifiedDate: modifiedDate,
            isEncrypted: isEncrypted,
            children: children
        )
    }

    public var containsEncryptedDescendant: Bool {
        if isEncrypted { return true }
        return children?.contains(where: \.containsEncryptedDescendant) ?? false
    }

    /// Returns `true` when this Entry is a file whose extension corresponds to a supported Nested Archive format.
    public var isNestedArchive: Bool {
        guard !isDirectory,
              let detected = ArchiveFormat.detect(from: URL(fileURLWithPath: name))
        else {
            return false
        }
        return detected != .splitVolume
    }
}

public struct ArchiveContents: Sendable, Equatable {
    public let url: URL
    public let format: ArchiveFormat
    public let filenameEncoding: FilenameEncoding
    public let rootEntries: [ArchiveEntry]
    public let isReadOnlyOverride: Bool
    public let hasEncryptedEntries: Bool
    let baseOverallStatistics: ArchiveStatistics
    private let entriesByID: [ArchiveEntry.ID: ArchiveEntry]
    let flatSearchIndex: [(lowercasedPath: String, entry: ArchiveEntry)]

    public var isEditable: Bool { !isReadOnlyOverride && format.isEditable }

    var allEntryIDs: Set<ArchiveEntry.ID> {
        Set(entriesByID.keys)
    }

    public func entry(for id: ArchiveEntry.ID) -> ArchiveEntry? {
        entriesByID[id]
    }

    public static func == (lhs: ArchiveContents, rhs: ArchiveContents) -> Bool {
        lhs.url == rhs.url
            && lhs.format == rhs.format
            && lhs.filenameEncoding == rhs.filenameEncoding
            && lhs.rootEntries == rhs.rootEntries
            && lhs.isReadOnlyOverride == rhs.isReadOnlyOverride
    }

    private static func buildIndexes(
        from entries: [ArchiveEntry]
    ) -> ([ArchiveEntry.ID: ArchiveEntry], [(lowercasedPath: String, entry: ArchiveEntry)], Bool, ArchiveStatistics) {
        var byID: [ArchiveEntry.ID: ArchiveEntry] = [:]
        var flat: [(lowercasedPath: String, entry: ArchiveEntry)] = []
        var encrypted = false
        var fileCount = 0
        var folderCount = 0
        var uncompressedTotal: UInt64 = 0
        var compressedTotal: UInt64 = 0
        var allFilesHaveCompressedSize = true

        byID.reserveCapacity(entries.count)
        flat.reserveCapacity(entries.count)
        func visit(_ list: [ArchiveEntry]) {
            for entry in list {
                if entry.isEncrypted { encrypted = true }
                let inserted = byID.updateValue(entry, forKey: entry.id) == nil
                if inserted {
                    if entry.isDirectory {
                        folderCount += 1
                    } else {
                        fileCount += 1
                        let (uSum, uOverflow) = uncompressedTotal.addingReportingOverflow(entry.uncompressedSize)
                        uncompressedTotal = uOverflow ? .max : uSum
                        if let compressed = entry.compressedSize {
                            let (cSum, cOverflow) = compressedTotal.addingReportingOverflow(compressed)
                            compressedTotal = cOverflow ? .max : cSum
                        } else {
                            allFilesHaveCompressedSize = false
                        }
                    }
                }
                flat.append((entry.path.lowercased(), entry))
                if let children = entry.children {
                    visit(children)
                }
            }
        }
        visit(entries)
        let stats = ArchiveStatistics(
            fileCount: fileCount,
            folderCount: folderCount,
            uncompressedSize: uncompressedTotal,
            compressedSize: (fileCount > 0 && allFilesHaveCompressedSize) ? compressedTotal : nil
        )
        return (byID, flat, encrypted, stats)
    }

    public init(
        url: URL,
        format: ArchiveFormat,
        filenameEncoding: FilenameEncoding = .automatic,
        rootEntries: [ArchiveEntry],
        isReadOnlyOverride: Bool = false
    ) {
        self.url = url
        self.format = format
        self.filenameEncoding = filenameEncoding
        self.rootEntries = rootEntries
        self.isReadOnlyOverride = isReadOnlyOverride
        let (byID, flat, encrypted, stats) = Self.buildIndexes(from: rootEntries)
        self.entriesByID = byID
        self.flatSearchIndex = flat
        self.hasEncryptedEntries = encrypted
        self.baseOverallStatistics = stats
    }
}

public enum ArchiveEngineError: Error, Equatable, LocalizedError {
    case sevenZipNotFound(URL)
    case zstdNotFound(URL)
    case unsupportedFormat(URL)
    case emptySources
    case singleFileFormatRequiresSingleFile
    case cannotPreviewDirectory(String)
    case cannotEditDirectory(String)
    case entryNotFound(String)
    case readOnlyArchive(URL)
    case invalidEntryName(String)
    case passwordRequired(URL)
    case wrongPassword(URL)
    case unsafeExtractionPath(entryPath: String, reason: String)
    case processFailed(exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .sevenZipNotFound(let url):
            return "7zz helper not found at \(url.path)"
        case .zstdNotFound(let url):
            return "zstd helper not found at \(url.path)"
        case .unsupportedFormat(let url):
            return "Unsupported archive format: \(url.lastPathComponent)"
        case .emptySources:
            return "No files or folders were selected."
        case .singleFileFormatRequiresSingleFile:
            return "Single-file stream formats (.gz, .zst, .xz, .bz2) can only compress a single regular file."
        case .cannotPreviewDirectory(let path):
            return "Cannot preview directory: \(path)"
        case .cannotEditDirectory(let path):
            return "Cannot open directory for content editing: \(path)"
        case .entryNotFound(let path):
            return "Entry not found in archive: \(path)"
        case .readOnlyArchive(let url):
            return "\(url.lastPathComponent) is a Read-Only Archive and cannot be modified."
        case .invalidEntryName(let name):
            return "Invalid entry name: \(name)"
        case .passwordRequired(let url):
            return "Password required to open \(url.lastPathComponent)."
        case .wrongPassword(let url):
            return "Incorrect password for \(url.lastPathComponent)."
        case .unsafeExtractionPath(let entryPath, let reason):
            return String(
                format: NSLocalizedString(
                    "Security error: Archive entry \"%@\" escapes the extraction destination (%@). Extraction aborted.",
                    comment: "Zip-Slip / unsafe link extraction security error"
                ),
                entryPath,
                reason
            )
        case .processFailed(let exitCode, let stderr):
            return "7zz exited with code \(exitCode): \(stderr)"
        }
    }
}

public struct ArchiveEngine: Sendable {
    public let sevenZipURL: URL
    public let zstdURL: URL?

    public init(sevenZipURL: URL, zstdURL: URL? = nil) {
        self.sevenZipURL = sevenZipURL
        self.zstdURL = zstdURL
    }

    public static func resolveSevenZipURL(bundleURL: URL = Bundle.main.bundleURL) throws -> URL {
        let resolved = resolveHelperURL(named: "7zz", bundleURL: bundleURL)
        if FileManager.default.isExecutableFile(atPath: resolved.path) {
            return resolved
        }
        throw ArchiveEngineError.sevenZipNotFound(resolved)
    }

    public static func resolveZstdURL(bundleURL: URL = Bundle.main.bundleURL) throws -> URL {
        let resolved = resolveHelperURL(named: "zstd", bundleURL: bundleURL)
        if FileManager.default.isExecutableFile(atPath: resolved.path) {
            return resolved
        }
        throw ArchiveEngineError.zstdNotFound(resolved)
    }

    private static func resolveHelperURL(named helperName: String, bundleURL: URL) -> URL {
        let bundled = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent(helperName, isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        if bundleURL.pathExtension.lowercased() == "appex" {
            let containingApp = bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            return containingApp
                .appendingPathComponent("Contents", isDirectory: true)
                .appendingPathComponent("Helpers", isDirectory: true)
                .appendingPathComponent(helperName, isDirectory: false)
        }
        return bundled
    }

    private func resolvedZstdURL() throws -> URL {
        if let zstdURL {
            guard FileManager.default.isExecutableFile(atPath: zstdURL.path) else {
                throw ArchiveEngineError.zstdNotFound(zstdURL)
            }
            return zstdURL
        }
        let sibling = sevenZipURL.deletingLastPathComponent().appendingPathComponent("zstd", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: sibling.path) {
            return sibling
        }
        return try Self.resolveZstdURL()
    }

    public func openArchive(
        at url: URL,
        filenameEncoding: FilenameEncoding = .automatic,
        password: String? = nil
    ) async throws -> ArchiveContents {
        guard let format = ArchiveFormat.detect(from: url) else {
            throw ArchiveEngineError.unsupportedFormat(url)
        }

        // Fast in-process opening for unencrypted .zip and .tar Archives avoids spawning 7zz.
        // Falls back cleanly to 7zz on encrypted, multi-disk, or unrecognized edge cases.
        if password == nil {
            if format == .zip,
               let fastContents = InProcessZipReader.readContents(at: url, filenameEncoding: filenameEncoding),
               !fastContents.hasEncryptedEntries
            {
                return fastContents
            }
            if format == .tar,
               let fastContents = InProcessTarReader.readContents(at: url, filenameEncoding: filenameEncoding)
            {
                return fastContents
            }
        }

        let passwordArg = "-p\(password ?? "")"
        let result: SevenZipProcessResult
        if format.isCompressedTar {
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: ["x", "-so", passwordArg, url.path],
                secondArguments: ["l", "-slt", "-si", "-ttar"]
            )
        } else {
            result = try await SevenZipRunner.run(
                executableURL: sevenZipURL,
                arguments: ["l", "-slt", passwordArg, url.path]
            )
        }

        guard result.exitCode == 0 else {
            throw classifyFailure(result: result, archiveURL: url, passwordProvided: password != nil)
        }

        let output = String(decoding: result.stdout, as: UTF8.self)
        var flatEntries = SevenZipListingParser.parse(output)
        if format == .zip {
            flatEntries = ZipFilenameDecoder.apply(encoding: filenameEncoding, to: flatEntries, zipURL: url)
        }
        if format.isSingleFileStream && flatEntries.isEmpty {
            let inferredName = ArchiveFormat.stripArchiveExtension(from: url.lastPathComponent)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let packedSize = (attrs?[.size] as? NSNumber)?.uint64Value
            let modified = attrs?[.modificationDate] as? Date
            flatEntries = [
                ArchiveEntry(
                    path: inferredName,
                    name: inferredName,
                    isDirectory: false,
                    uncompressedSize: packedSize ?? 0,
                    compressedSize: packedSize,
                    modifiedDate: modified
                )
            ]
        }
        let rootEntries = EntryTreeBuilder.build(from: flatEntries)

        return ArchiveContents(
            url: url,
            format: format,
            filenameEncoding: filenameEncoding,
            rootEntries: rootEntries
        )
    }

    public func verifyPassword(_ password: String, for url: URL) async throws {
        guard ArchiveFormat.detect(from: url) != nil else {
            throw ArchiveEngineError.unsupportedFormat(url)
        }
        let result = try await SevenZipRunner.run(
            executableURL: sevenZipURL,
            arguments: ["t", "-mmt=on", "-p\(password)", url.path]
        )
        guard result.exitCode == 0 else {
            throw classifyFailure(result: result, archiveURL: url, passwordProvided: true)
        }
    }

    public func extractSingleEntry(
        _ entryPath: String,
        from archiveURL: URL,
        to destinationDirectory: URL,
        password: String? = nil,
        onProgress: (@Sendable (OperationProgress) -> Void)? = nil
    ) async throws -> URL {
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveEngineError.unsupportedFormat(archiveURL)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        // Fast path for compressed TARs (.tar.gz, .tar.bz2, .tar.xz, .tar.zst):
        // stream in-process and abort decompression the instant `entryPath` is extracted
        // instead of decompressing the entire archive to EOF via `7zz x -so | 7zz x -si`.
        if format.isCompressedTar {
            let cancelledBox = Locked(false)
            let extractedURL: URL? = try await withTaskCancellationHandler {
                try await Task.detached(priority: .userInitiated) {
                    try InProcessTarReader.extractSingleEntryStreaming(
                        entryPath,
                        from: archiveURL,
                        format: format,
                        to: destinationDirectory,
                        isCancelled: { cancelledBox.value || Task.isCancelled },
                        onProgress: onProgress
                    )
                }.value
            } onCancel: {
                cancelledBox.value = true
            }
            if let extractedURL {
                return extractedURL
            }
        }

        let passwordArg = "-p\(password ?? "")"
        let candidateURL = destinationDirectory.appendingPathComponent(entryPath).standardizedFileURL
        let rootPrefix = destinationDirectory.standardizedFileURL.path + "/"

        func cleanupPartialOutput() {
            var st = stat()
            if candidateURL.path.hasPrefix(rootPrefix),
               lstat(candidateURL.path, &st) == 0
            {
                if (st.st_mode & S_IFMT) != S_IFLNK {
                    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: candidateURL.path)
                }
                try? fm.removeItem(at: candidateURL)
            }
        }

        let result: SevenZipProcessResult
        do {
            if format.isCompressedTar {
                result = try await SevenZipRunner.runPiped(
                    executableURL: sevenZipURL,
                    firstArguments: ["x", "-so", "-mmt=on", passwordArg, archiveURL.path],
                    secondArguments: ["x", "-y", "-mmt=on", "-si", "-ttar", "-o\(destinationDirectory.path)", "--", entryPath]
                )
            } else if format.isSingleFileStream {
                result = try await SevenZipRunner.run(
                    executableURL: sevenZipURL,
                    arguments: ["x", "-y", "-mmt=on", passwordArg, "-o\(destinationDirectory.path)", archiveURL.path]
                )
            } else {
                result = try await SevenZipRunner.run(
                    executableURL: sevenZipURL,
                    arguments: ["x", "-y", "-mmt=on", passwordArg, "-o\(destinationDirectory.path)", archiveURL.path, "--", entryPath]
                )
            }
        } catch {
            cleanupPartialOutput()
            throw error
        }

        guard result.exitCode == 0 else {
            cleanupPartialOutput()
            throw classifyFailure(result: result, archiveURL: archiveURL, passwordProvided: password != nil)
        }

        let stderrText = String(data: result.stderr, encoding: .utf8) ?? ""
        let stdoutText = String(data: result.stdout, encoding: .utf8) ?? ""
        if let unsafe = Self.parseDangerousLinkError(from: "\(stderrText)\n\(stdoutText)") {
            cleanupPartialOutput()
            throw unsafe
        }

        // Standalone single-Entry preview must never return a symbolic link (prevents Quick Look host-file exposure
        // and cleans up dangling symlinks rewritten by 7zz).
        var candidateStat = stat()
        if lstat(candidateURL.path, &candidateStat) == 0,
           (candidateStat.st_mode & S_IFMT) == S_IFLNK
        {
            cleanupPartialOutput()
            throw ArchiveEngineError.unsafeExtractionPath(
                entryPath: entryPath,
                reason: "symbolic links cannot be extracted for standalone preview"
            )
        }

        // Validate that the extracted preview target is not an escaping symlink or external hardlink.
        do {
            try Self.validateExtractedLinks(in: destinationDirectory)
        } catch {
            cleanupPartialOutput()
            throw error
        }

        guard candidateURL.path.hasPrefix(rootPrefix), fm.fileExists(atPath: candidateURL.path) else {
            throw ArchiveEngineError.entryNotFound(entryPath)
        }
        return candidateURL
    }

    func classifyFailure(
        result: SevenZipProcessResult,
        archiveURL: URL,
        passwordProvided: Bool
    ) -> ArchiveEngineError {
        let stderr = String(data: result.stderr, encoding: .utf8) ?? ""
        let stdout = String(data: result.stdout, encoding: .utf8) ?? ""
        let combined = "\(stderr)\n\(stdout)"
        if combined.contains("Wrong password") || combined.contains("Cannot open encrypted archive") {
            return passwordProvided ? .wrongPassword(archiveURL) : .passwordRequired(archiveURL)
        }
        if let unsafe = Self.parseDangerousLinkError(from: combined) {
            return unsafe
        }
        let message = stderr.isEmpty ? stdout : stderr
        return .processFailed(exitCode: result.exitCode, stderr: message)
    }

    private static func parseDangerousLinkError(from output: String) -> ArchiveEngineError? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let markers = [
                "Dangerous symbolic link path was ignored :",
                "Dangerous link path was ignored :",
                "Dangerous symbolic link :",
                "Dangerous link path :"
            ]
            for marker in markers {
                if let range = line.range(of: marker) {
                    let remainder = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    let parts = remainder.components(separatedBy: " : ")
                    let entryPath = parts.first?.trimmingCharacters(in: .whitespaces) ?? remainder
                    let target = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                    let reason = target.isEmpty
                        ? "dangerous link target"
                        : "link target \"\(target)\" escapes destination"
                    return .unsafeExtractionPath(
                        entryPath: entryPath.isEmpty ? "unknown" : entryPath,
                        reason: reason
                    )
                }
            }
        }
        return nil
    }

    public func compress(
        _ request: CompressionRequest,
        onProgress: (@Sendable (CompressionProgress) -> Void)? = nil
    ) async throws -> URL {
        guard !request.sources.isEmpty else {
            throw ArchiveEngineError.emptySources
        }
        if request.format.isSingleFileStream && !CompressionFormat.isSingleFileStreamEligible(for: request.sources) {
            throw ArchiveEngineError.singleFileFormatRequiresSingleFile
        }

        let fm = FileManager.default
        try fm.createDirectory(at: request.destinationDirectory, withIntermediateDirectories: true)

        let activeSplitVolume = request.format.supportsSplitVolumes ? request.splitVolumeSize : nil
        let tempBaseName = ".CrateLoom-\(UUID().uuidString).tmp.\(request.format.fileExtension)"
        let tempURL = request.destinationDirectory.appendingPathComponent(tempBaseName)
        let matchingTempVolumes: () -> [URL] = {
            let volumePrefix = tempBaseName + "."
            return ((try? fm.contentsOfDirectory(
                at: request.destinationDirectory,
                includingPropertiesForKeys: nil
            )) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(volumePrefix) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
            if activeSplitVolume != nil {
                for file in matchingTempVolumes() {
                    try? fm.removeItem(at: file)
                }
            }
        }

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
        var zstdTracker: ZstdProgressTracker?
        switch request.format {
        case .zip, .sevenZip, .tar:
            var args = ["a", "-t\(request.format.sevenZipTypeFlag)", request.compressionLevel.sevenZipFlag, "-mmt=on", "-bsp1", "-bb1"]
            if request.format.supportsEncryption,
               let encryption = request.encryption,
               !encryption.password.isEmpty {
                switch request.format {
                case .zip:
                    args.append("-mem=AES256")
                case .sevenZip:
                    args.append(encryption.encryptHeaders ? "-mhe=on" : "-mhe=off")
                default:
                    break
                }
                args.append("-p\(encryption.password)")
            }
            if let activeSplitVolume {
                args.append(activeSplitVolume.sevenZipFlag)
            }
            args.append(contentsOf: Self.exclusionFlags(for: request))
            args.append(tempURL.path)
            args.append(contentsOf: request.sources.map(\.path))
            result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                onOutputChunk: stdoutChunkHandler
            )

        case .tarGz, .tarBz2, .tarXz:
            let compressArgs = [
                "a", "-t\(request.format.sevenZipTypeFlag)",
                request.compressionLevel.sevenZipFlag,
                "-mmt=on",
                "-bsp1", "-si", tempURL.path
            ]
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: Self.tarStreamingArguments(for: request, includeProgressOnStderr: onProgress != nil),
                secondArguments: compressArgs,
                onOutputChunk: stdoutChunkHandler,
                onFirstStderrChunk: stderrChunkHandler
            )

        case .tarZst:
            let zstd = try resolvedZstdURL()
            let zstdArgs = [request.compressionLevel.zstdLevelFlag, "-T0", "-q", "-f", "-o", tempURL.path]
            result = try await SevenZipRunner.runPiped(
                executableURL: sevenZipURL,
                firstArguments: Self.tarStreamingArguments(for: request, includeProgressOnStderr: onProgress != nil),
                secondExecutableURL: zstd,
                secondArguments: zstdArgs,
                onOutputChunk: nil,
                onFirstStderrChunk: stderrChunkHandler
            )

        case .gz, .bz2, .xz:
            let onlySource = request.sources[0]
            let args = [
                "a", "-t\(request.format.sevenZipTypeFlag)",
                request.compressionLevel.sevenZipFlag,
                "-mmt=on",
                "-bsp1", "-bb1",
                tempURL.path,
                onlySource.path
            ]
            result = try await SevenZipRunner.runStreaming(
                executableURL: sevenZipURL,
                arguments: args,
                onOutputChunk: stdoutChunkHandler
            )

        case .zst:
            let zstd = try resolvedZstdURL()
            let onlySource = request.sources[0]
            var zstdArgs = [request.compressionLevel.zstdLevelFlag, "-T0"]
            let stderrHandler: (@Sendable (String) -> Void)?
            if let onProgress {
                let tracker = ZstdProgressTracker(entryName: onlySource.lastPathComponent, onProgress: onProgress)
                zstdTracker = tracker
                zstdArgs.append("--progress")
                stderrHandler = { chunk in
                    tracker.consume(chunk)
                }
            } else {
                zstdArgs.append("-q")
                stderrHandler = nil
            }
            zstdArgs.append(contentsOf: ["-f", "-o", tempURL.path, onlySource.path])
            result = try await SevenZipRunner.runStreaming(
                executableURL: zstd,
                arguments: zstdArgs,
                onOutputChunk: nil,
                onStderrChunk: stderrHandler
            )
        }

        try Task.checkCancellation()

        guard result.exitCode == 0 else {
            let stderr = String(data: result.stderr, encoding: .utf8)
                ?? String(data: result.stdout, encoding: .utf8)
                ?? ""
            throw ArchiveEngineError.processFailed(exitCode: result.exitCode, stderr: stderr)
        }

        let finalName = CompressionRequest.uniqueArchiveName(
            base: request.archiveName,
            format: request.format,
            in: request.destinationDirectory,
            isSplit: activeSplitVolume != nil
        )
        let finalURL = CompressionRequest.archiveURL(
            name: finalName,
            format: request.format,
            in: request.destinationDirectory
        )

        if activeSplitVolume != nil {
            let generatedVolumes = matchingTempVolumes()
            if !generatedVolumes.isEmpty {
                var movedVolumes: [URL] = []
                do {
                    for volume in generatedVolumes {
                        let suffix = String(volume.lastPathComponent.dropFirst(tempBaseName.count))
                        let destinationVolume = request.destinationDirectory
                            .appendingPathComponent(finalURL.lastPathComponent + suffix)
                        try fm.moveItem(at: volume, to: destinationVolume)
                        movedVolumes.append(destinationVolume)
                    }
                } catch {
                    for moved in movedVolumes {
                        try? fm.removeItem(at: moved)
                    }
                    throw error
                }
                progressTracker.finish()
                return movedVolumes.first ?? finalURL
            }
        }

        try fm.moveItem(at: tempURL, to: finalURL)
        if let zstdTracker {
            zstdTracker.finish()
        } else {
            progressTracker.finish()
        }
        return finalURL
    }

    private static let macOSMetadataExclusionFlags = ["-xr!.DS_Store", "-xr!__MACOSX", "-xr!._*"]

    static func exclusionFlags(for request: CompressionRequest) -> [String] {
        guard !request.format.isSingleFileStream else { return [] }
        var flags: [String] = []
        var seen = Set<String>()
        if request.excludeMacOSMetadata {
            for flag in macOSMetadataExclusionFlags where seen.insert(flag).inserted {
                flags.append(flag)
            }
        }
        for rule in request.exclusionRules {
            let flag = rule.sevenZipExclusionFlag
            if seen.insert(flag).inserted {
                flags.append(flag)
            }
        }
        return flags
    }

    private static func tarStreamingArguments(
        for request: CompressionRequest,
        includeProgressOnStderr: Bool = false
    ) -> [String] {
        var args = ["a", "-ttar", "-so", "-an"]
        if includeProgressOnStderr {
            args.append("-bsp2")
        }
        args.append(contentsOf: exclusionFlags(for: request))
        args.append(contentsOf: request.sources.map(\.path))
        return args
    }
}

final class SevenZipProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: (@Sendable (CompressionProgress) -> Void)?
    private var lastPercentage = 0
    private var lastEntry: String?
    private var buffers: [Int: String] = [:]

    init(onProgress: (@Sendable (CompressionProgress) -> Void)?) {
        self.onProgress = onProgress
    }

    func consume(_ chunk: String, streamID: Int = 0) {
        guard let onProgress else { return }
        let separators = CharacterSet(charactersIn: "\r\n\u{08}")

        lock.lock()
        var streamBuffer = buffers[streamID, default: ""]
        streamBuffer.append(chunk)
        var emitted: [CompressionProgress] = []

        // Keep any trailing partial segment in `streamBuffer` until a delimiter arrives
        while let range = streamBuffer.rangeOfCharacter(from: separators) {
            let segment = String(streamBuffer[..<range.lowerBound])
            streamBuffer.removeSubrange(..<range.upperBound)
            if let snapshot = parseSegmentLocked(segment) {
                emitted.append(snapshot)
            }
        }
        buffers[streamID] = streamBuffer
        lock.unlock()

        for snapshot in emitted {
            onProgress(snapshot)
        }
    }

    func finish() {
        guard let onProgress else { return }
        lock.lock()
        for key in buffers.keys.sorted() {
            if let remainder = buffers[key], !remainder.isEmpty {
                _ = parseSegmentLocked(remainder)
            }
        }
        buffers.removeAll()
        let entry = lastEntry
        lastPercentage = 100
        lock.unlock()
        onProgress(CompressionProgress(percentage: 100, currentEntry: entry))
    }

    private func parseSegmentLocked(_ raw: String) -> CompressionProgress? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        var updated = false

        // Handles both standalone "45%" and combined "45% 2 + path/file"
        if let pctRange = trimmed.range(of: #"(?:^|\s)(\d{1,3})%"#, options: .regularExpression) {
            let digits = trimmed[pctRange].filter(\.isNumber)
            if let pct = Int(digits) {
                lastPercentage = max(0, min(100, pct))
                updated = true
            }
        }

        // Handles "+ path/file" (add), "- path/file" (extract), "T path/file" (test), and "45% 2 + path/file"
        if trimmed.hasPrefix("+ ") || trimmed.hasPrefix("- ") || trimmed.hasPrefix("T ") {
            let entryPath = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if !entryPath.isEmpty {
                lastEntry = entryPath
                updated = true
            }
        } else if let markerRange = trimmed.range(of: " + ")
            ?? trimmed.range(of: " - ")
            ?? trimmed.range(of: " T ")
        {
            let entryPath = String(trimmed[markerRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !entryPath.isEmpty {
                lastEntry = entryPath
                updated = true
            }
        }

        return updated ? CompressionProgress(percentage: lastPercentage, currentEntry: lastEntry) : nil
    }
}

final class ZstdProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let entryName: String
    private let onProgress: @Sendable (CompressionProgress) -> Void
    private var lastPercentage = -1
    private var buffer = ""

    init(entryName: String, onProgress: @escaping @Sendable (CompressionProgress) -> Void) {
        self.entryName = entryName
        self.onProgress = onProgress
    }

    func consume(_ chunk: String) {
        let separators = CharacterSet(charactersIn: "\r\n")

        lock.lock()
        buffer.append(chunk)
        var emitted: [CompressionProgress] = []

        while let range = buffer.rangeOfCharacter(from: separators) {
            let segment = String(buffer[..<range.lowerBound])
            buffer.removeSubrange(..<range.upperBound)
            if let snapshot = parseSegmentLocked(segment) {
                emitted.append(snapshot)
            }
        }
        lock.unlock()

        for snapshot in emitted {
            onProgress(snapshot)
        }
    }

    func finish() {
        lock.lock()
        if !buffer.isEmpty {
            _ = parseSegmentLocked(buffer)
            buffer.removeAll()
        }
        lastPercentage = 100
        lock.unlock()
        onProgress(CompressionProgress(percentage: 100, currentEntry: entryName))
    }

    private func parseSegmentLocked(_ raw: String) -> CompressionProgress? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let range = trimmed.range(of: #"==>\s*(\d{1,3})%"#, options: .regularExpression)
        else {
            return nil
        }
        let digits = trimmed[range].filter(\.isNumber)
        guard let pct = Int(digits) else { return nil }
        let clamped = max(0, min(100, pct))
        guard clamped != lastPercentage else { return nil }
        lastPercentage = clamped
        return CompressionProgress(percentage: clamped, currentEntry: entryName)
    }
}
