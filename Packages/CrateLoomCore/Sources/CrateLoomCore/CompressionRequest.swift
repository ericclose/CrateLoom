import Foundation

public enum EditableArchiveFormat: String, Sendable, Equatable, CaseIterable, Identifiable {
    case zip
    case sevenZip = "7z"

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }
    public var sevenZipTypeFlag: String { rawValue }
    public var supportsHeaderEncryption: Bool { self == .sevenZip }

    public var asCompressionFormat: CompressionFormat {
        switch self {
        case .zip: return .zip
        case .sevenZip: return .sevenZip
        }
    }

    public var displayName: String {
        switch self {
        case .zip:
            return "ZIP (.zip)"
        case .sevenZip:
            return "7-Zip (.7z)"
        }
    }
}

public enum CompressionFormatGroup: String, Sendable, Equatable, CaseIterable, Identifiable {
    case popular
    case tarVariants
    case singleFileStreams

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .popular: return "Popular"
        case .tarVariants: return "TAR Variants"
        case .singleFileStreams: return "Single-File Streams"
        }
    }
}

public enum CompressionFormat: String, Sendable, Equatable, CaseIterable, Identifiable {
    // Popular
    case zip
    case sevenZip = "7z"
    case tarGz = "tar.gz"
    case tarZst = "tar.zst"
    // TAR Variants
    case tar
    case tarXz = "tar.xz"
    case tarBz2 = "tar.bz2"
    // Single-File Streams
    case gz
    case zst
    case xz
    case bz2

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var group: CompressionFormatGroup {
        switch self {
        case .zip, .sevenZip, .tarGz, .tarZst:
            return .popular
        case .tar, .tarXz, .tarBz2:
            return .tarVariants
        case .gz, .zst, .xz, .bz2:
            return .singleFileStreams
        }
    }

    public var supportsEncryption: Bool {
        self == .zip || self == .sevenZip
    }

    public var supportsHeaderEncryption: Bool {
        self == .sevenZip
    }

    public var supportsSplitVolumes: Bool {
        self == .zip || self == .sevenZip
    }

    public var isSingleFileStream: Bool {
        switch self {
        case .gz, .zst, .xz, .bz2:
            return true
        case .zip, .sevenZip, .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
            return false
        }
    }

    public var sevenZipTypeFlag: String {
        switch self {
        case .zip: return "zip"
        case .sevenZip: return "7z"
        case .tar: return "tar"
        case .tarGz, .gz: return "gzip"
        case .tarBz2, .bz2: return "bzip2"
        case .tarXz, .xz: return "xz"
        case .tarZst, .zst: return "zstd"
        }
    }

    public var displayName: String {
        switch self {
        case .zip: return "ZIP (.zip)"
        case .sevenZip: return "7-Zip (.7z)"
        case .tarGz: return "TAR GZip (.tar.gz)"
        case .tarZst: return "TAR Zstandard (.tar.zst)"
        case .tar: return "TAR (.tar)"
        case .tarXz: return "TAR XZ (.tar.xz)"
        case .tarBz2: return "TAR BZip2 (.tar.bz2)"
        case .gz: return "GZip (.gz)"
        case .zst: return "Zstandard (.zst)"
        case .xz: return "XZ (.xz)"
        case .bz2: return "BZip2 (.bz2)"
        }
    }

    public static func formats(in group: CompressionFormatGroup) -> [CompressionFormat] {
        allCases.filter { $0.group == group }
    }

    public static func isSingleFileStreamEligible(for sources: [URL]) -> Bool {
        sources.count == 1 && areAllRegularFiles(sources)
    }

    public static func areAllRegularFiles(_ sources: [URL]) -> Bool {
        guard !sources.isEmpty else { return false }
        let fm = FileManager.default
        return sources.allSatisfy { url in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                return false
            }
            return !isDir.boolValue && !url.hasDirectoryPath
        }
    }
}

public enum SplitVolumeUnit: String, Sendable, Equatable, CaseIterable, Identifiable {
    case kilobytes = "k"
    case megabytes = "m"
    case gigabytes = "g"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .kilobytes: return "KB"
        case .megabytes: return "MB"
        case .gigabytes: return "GB"
        }
    }
}

public struct SplitVolumeSize: Sendable, Equatable, Hashable {
    public let value: Int
    public let unit: SplitVolumeUnit

    public init?(value: Int, unit: SplitVolumeUnit) {
        guard value > 0 else { return nil }
        self.value = value
        self.unit = unit
    }

    public static func kilobytes(_ value: Int) -> SplitVolumeSize? {
        SplitVolumeSize(value: value, unit: .kilobytes)
    }

    public static func megabytes(_ value: Int) -> SplitVolumeSize? {
        SplitVolumeSize(value: value, unit: .megabytes)
    }

    public static func gigabytes(_ value: Int) -> SplitVolumeSize? {
        SplitVolumeSize(value: value, unit: .gigabytes)
    }

    public var sevenZipFlag: String {
        "-v\(value)\(unit.rawValue)"
    }
}

public enum CompressionLevel: String, Sendable, Equatable, CaseIterable, Identifiable {
    case store
    case fast
    case normal
    case maximum

    public var id: String { rawValue }

    public var sevenZipFlag: String {
        switch self {
        case .store:
            return "-mx=0"
        case .fast:
            return "-mx=1"
        case .normal:
            return "-mx=5"
        case .maximum:
            return "-mx=7"
        }
    }

    public var zstdLevelFlag: String {
        switch self {
        case .store:
            return "-1"
        case .fast:
            return "-1"
        case .normal:
            return "-3"
        case .maximum:
            return "-19"
        }
    }

    public var displayName: String {
        switch self {
        case .store:
            return "Store"
        case .fast:
            return "Fast"
        case .normal:
            return "Normal"
        case .maximum:
            return "Maximum"
        }
    }
}

public struct OperationProgress: Sendable, Equatable {
    public let percentage: Int
    public let currentEntry: String?

    public init(percentage: Int, currentEntry: String? = nil) {
        self.percentage = max(0, min(100, percentage))
        self.currentEntry = currentEntry
    }
}

public typealias CompressionProgress = OperationProgress

public struct ArchiveEncryption: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var password: String
    /// Applies to `.7z` archives (encrypts entry filenames as well as contents). Default is `true`.
    public var encryptHeaders: Bool

    public init(password: String, encryptHeaders: Bool = true) {
        self.password = password
        self.encryptHeaders = encryptHeaders
    }

    public var description: String {
        "ArchiveEncryption(password: <redacted>, encryptHeaders: \(encryptHeaders))"
    }

    public var debugDescription: String { description }
}

public enum ExclusionRulePreset: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case git
    case nodeModules
    case buildArtifacts
    case pythonCache

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .git:
            return ".git"
        case .nodeModules:
            return "node_modules"
        case .buildArtifacts:
            return "build / dist"
        case .pythonCache:
            return ".venv / __pycache__"
        }
    }

    public var patterns: [String] {
        switch self {
        case .git:
            return [".git"]
        case .nodeModules:
            return ["node_modules"]
        case .buildArtifacts:
            return ["build", "dist"]
        case .pythonCache:
            return [".venv", "__pycache__"]
        }
    }
}

public struct ExclusionRule: Sendable, Equatable, Hashable {
    public let pattern: String

    public init?(pattern rawPattern: String) {
        var normalized = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        while true {
            if normalized.hasPrefix("./") {
                normalized = String(normalized.dropFirst(2))
            } else if normalized.hasPrefix("**/") {
                normalized = String(normalized.dropFirst(3))
            } else if normalized.hasPrefix("/") {
                normalized = String(normalized.dropFirst())
            } else {
                break
            }
        }
        while normalized.hasSuffix("/") {
            normalized = String(normalized.dropLast())
        }
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty,
              normalized != ".",
              normalized != "..",
              !normalized.contains("\0"),
              !normalized.contains("\n"),
              !normalized.contains("\r")
        else {
            return nil
        }
        self.pattern = normalized
    }

    public var sevenZipExclusionFlag: String {
        "-xr!\(pattern)"
    }

    public static func parseCustomPatterns(_ raw: String) -> [ExclusionRule] {
        let separators = CharacterSet(charactersIn: ",\n\r")
        var seen = Set<String>()
        var rules: [ExclusionRule] = []
        for token in raw.components(separatedBy: separators) {
            guard let rule = ExclusionRule(pattern: token),
                  seen.insert(rule.pattern).inserted
            else {
                continue
            }
            rules.append(rule)
        }
        return rules
    }

    public static func combinedRules(
        presets: Set<ExclusionRulePreset>,
        customInput: String = ""
    ) -> [ExclusionRule] {
        var seen = Set<String>()
        var rules: [ExclusionRule] = []
        for preset in ExclusionRulePreset.allCases where presets.contains(preset) {
            for pattern in preset.patterns {
                if let rule = ExclusionRule(pattern: pattern), seen.insert(rule.pattern).inserted {
                    rules.append(rule)
                }
            }
        }
        for rule in parseCustomPatterns(customInput) where seen.insert(rule.pattern).inserted {
            rules.append(rule)
        }
        return rules
    }
}

public struct CompressionRequest: Sendable, Equatable {
    public let sources: [URL]
    public var destinationDirectory: URL
    public var archiveName: String
    public var format: CompressionFormat
    public var compressionLevel: CompressionLevel
    public var excludeMacOSMetadata: Bool
    public var exclusionRules: [ExclusionRule]
    public var encryption: ArchiveEncryption?
    public var splitVolumeSize: SplitVolumeSize?

    public var outputURL: URL {
        Self.archiveURL(name: archiveName, format: format, in: destinationDirectory)
    }

    public static func archiveURL(
        name: String,
        format: CompressionFormat,
        in directory: URL
    ) -> URL {
        directory.appendingPathComponent("\(name).\(format.fileExtension)")
    }

    public init(
        sources: [URL],
        destinationDirectory: URL,
        archiveName: String,
        format: CompressionFormat = .zip,
        compressionLevel: CompressionLevel = .normal,
        excludeMacOSMetadata: Bool = true,
        exclusionRules: [ExclusionRule] = [],
        encryption: ArchiveEncryption? = nil,
        splitVolumeSize: SplitVolumeSize? = nil
    ) {
        self.sources = sources
        self.destinationDirectory = destinationDirectory
        self.archiveName = archiveName
        self.format = format
        self.compressionLevel = compressionLevel
        self.excludeMacOSMetadata = excludeMacOSMetadata
        self.exclusionRules = exclusionRules
        self.encryption = encryption
        self.splitVolumeSize = splitVolumeSize
    }

    public func expandIntoSeparateRequests() throws -> [CompressionRequest] {
        guard !sources.isEmpty else {
            throw ArchiveEngineError.emptySources
        }
        if format.isSingleFileStream && !CompressionFormat.areAllRegularFiles(sources) {
            throw ArchiveEngineError.singleFileFormatRequiresSingleFile
        }

        let isSplit = splitVolumeSize != nil && format.supportsSplitVolumes
        var reservedNames = Set<String>()
        var expanded: [CompressionRequest] = []
        expanded.reserveCapacity(sources.count)

        for source in sources {
            let base = Self.defaultBaseName(
                for: [source],
                format: format,
                destinationDirectory: destinationDirectory
            )
            let uniqueName = Self.uniqueArchiveName(
                base: base,
                format: format,
                in: destinationDirectory,
                isSplit: isSplit,
                excludingNames: reservedNames
            )
            reservedNames.insert(uniqueName.lowercased())
            expanded.append(
                CompressionRequest(
                    sources: [source],
                    destinationDirectory: destinationDirectory,
                    archiveName: uniqueName,
                    format: format,
                    compressionLevel: compressionLevel,
                    excludeMacOSMetadata: excludeMacOSMetadata,
                    exclusionRules: format.isSingleFileStream ? [] : exclusionRules,
                    encryption: format.supportsEncryption ? encryption : nil,
                    splitVolumeSize: isSplit ? splitVolumeSize : nil
                )
            )
        }
        return expanded
    }

    public static func makeDefault(
        for sources: [URL],
        format: CompressionFormat = .zip,
        compressionLevel: CompressionLevel = .normal,
        excludeMacOSMetadata: Bool = true
    ) throws -> CompressionRequest {
        guard let first = sources.first else {
            throw ArchiveEngineError.emptySources
        }

        let destination = defaultDestinationDirectory(for: sources, fallback: first.deletingLastPathComponent())
        let baseName = defaultBaseName(for: sources, format: format, destinationDirectory: destination)
        let uniqueName = uniqueArchiveName(base: baseName, format: format, in: destination)

        return CompressionRequest(
            sources: sources,
            destinationDirectory: destination,
            archiveName: uniqueName,
            format: format,
            compressionLevel: compressionLevel,
            excludeMacOSMetadata: excludeMacOSMetadata
        )
    }

    public static func suggestedArchiveFilename(
        for sources: [URL],
        format: CompressionFormat
    ) -> String {
        guard let first = sources.first else {
            return "Archive.\(format.fileExtension)"
        }
        let destination = defaultDestinationDirectory(for: sources, fallback: first.deletingLastPathComponent())
        let baseName = defaultBaseName(for: sources, format: format, destinationDirectory: destination)
        let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = trimmed.isEmpty ? "Archive" : trimmed
        return "\(sanitized).\(format.fileExtension)"
    }

    public static func uniqueArchiveName(
        base: String,
        format: CompressionFormat,
        in directory: URL,
        isSplit: Bool = false,
        excludingNames: Set<String> = []
    ) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = trimmed.isEmpty ? "Archive" : trimmed
        let fm = FileManager.default
        let existingLowercaseEntries: Set<String> = Set(
            ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? []).map { $0.lowercased() }
        )

        func isAvailable(_ candidate: String) -> Bool {
            if excludingNames.contains(candidate.lowercased()) {
                return false
            }
            let baseURL = archiveURL(name: candidate, format: format, in: directory)
            if ArchiveEngine.pathExistsOrSymlink(at: baseURL) {
                return false
            }
            if isSplit {
                let volumePrefix = baseURL.lastPathComponent.lowercased() + "."
                let hasAnySplitVolume = existingLowercaseEntries.contains { entry in
                    guard entry.hasPrefix(volumePrefix) else { return false }
                    let suffix = entry.dropFirst(volumePrefix.count)
                    return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
                }
                if hasAnySplitVolume {
                    return false
                }
            }
            return true
        }

        if isAvailable(sanitized) {
            return sanitized
        }

        let (stem, innerExt) = format.isSingleFileStream
            ? ArchiveFormat.splitStemAndExtension(from: sanitized, isDirectory: false)
            : (sanitized, "")

        var counter = 2
        while true {
            let candidate = ArchiveFormat.numberedFilename(stem: stem, ext: innerExt, counter: counter)
            if isAvailable(candidate) {
                return candidate
            }
            counter += 1
        }
    }

    public static func defaultBaseName(
        for sources: [URL],
        format: CompressionFormat,
        destinationDirectory: URL
    ) -> String {
        if sources.count == 1, let only = sources.first {
            if format.isSingleFileStream {
                return only.lastPathComponent
            }
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: only.path, isDirectory: &isDir)
            if (exists && isDir.boolValue) || only.hasDirectoryPath {
                return only.lastPathComponent
            }
            let stem = only.deletingPathExtension().lastPathComponent
            return stem.isEmpty ? only.lastPathComponent : stem
        }

        let parentName = destinationDirectory.lastPathComponent
        if parentName.isEmpty || parentName == "/" {
            return "Archive"
        }
        return parentName
    }

    private static func defaultDestinationDirectory(for sources: [URL], fallback: URL) -> URL {
        let parents = Set(sources.map { $0.standardizedFileURL.deletingLastPathComponent() })
        if parents.count == 1, let shared = parents.first {
            return shared
        }
        return fallback.standardizedFileURL
    }
}
