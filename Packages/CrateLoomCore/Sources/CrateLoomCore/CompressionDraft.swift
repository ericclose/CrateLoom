import Foundation

/// Preset options for **Split Archive** volume sizing in the **Compression Request** sheet.
public enum SplitVolumePreset: String, Sendable, Equatable, CaseIterable, Identifiable {
    case off
    case mb100
    case mb500
    case gb1
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .mb100: return "100 MB"
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        case .custom: return "Custom…"
        }
    }
}

public enum CompressionDraftError: LocalizedError, Equatable, Sendable {
    case emptySources
    case emptyArchiveName
    case invalidArchiveName
    case invalidSingleFileFormat
    case invalidSplitVolumeSize
    case invalidEncryptionPassword

    public var errorDescription: String? {
        switch self {
        case .emptySources:
            return "Select at least one file or folder to compress."
        case .emptyArchiveName:
            return "Enter a name for the Archive."
        case .invalidArchiveName:
            return "Archive name cannot contain path separators or be '.' or '..'."
        case .invalidSingleFileFormat:
            return "Single-file stream formats require a regular file source."
        case .invalidSplitVolumeSize:
            return "Enter a positive whole number for the volume size."
        case .invalidEncryptionPassword:
            return "Enter and confirm a matching password to encrypt the Archive."
        }
    }
}

/// Deep planning and validation module for **Compression Request** configuration.
/// Owns format-switch invariants, **Split Archive** resolution, **Exclusion Rule** assembly,
/// password validation, unique output naming, and **Separate Archives Mode** expansion.
public struct CompressionDraft: Sendable, Equatable {
    public var request: CompressionRequest {
        didSet {
            let formatChanged = oldValue.format != request.format
            let destChanged = oldValue.destinationDirectory != request.destinationDirectory
            if formatChanged {
                if !request.format.supportsEncryption {
                    isEncryptionEnabled = false
                }
                if !request.format.supportsSplitVolumes {
                    splitPreset = .off
                }
                reconcileArchiveNameForFormatChange(from: oldValue.format, to: request.format)
            }
            if formatChanged || destChanged {
                recomputeUniqueNameIfNeeded()
            }
        }
    }

    public var isSeparateArchivesMode: Bool = false {
        didSet {
            if !isSeparateArchivesMode && request.format.isSingleFileStream && !canUseSingleFileFormats {
                request.format = .zip
            }
        }
    }

    public var splitPreset: SplitVolumePreset = .off {
        didSet {
            if oldValue != splitPreset {
                recomputeUniqueNameIfNeeded()
            }
        }
    }

    public var customSplitValue: String = "200" {
        didSet {
            if splitPreset == .custom && oldValue != customSplitValue {
                recomputeUniqueNameIfNeeded()
            }
        }
    }
    public var customSplitUnit: SplitVolumeUnit = .megabytes

    public var isEncryptionEnabled: Bool = false
    public var password: String = ""
    public var confirmPassword: String = ""
    public var encryptHeaders: Bool = true

    /// Strictly scoped to the current **Compression Request**; never persisted.
    public var selectedExclusionPresets: Set<ExclusionRulePreset> = []
    public var customExclusionInput: String = ""

    private var baseArchiveName: String
    private var hasCustomArchiveName: Bool = false
    private var autoAppendedSourceExtension: String?

    public init(request: CompressionRequest) {
        self.request = request
        self.baseArchiveName = request.archiveName
        if let encryption = request.encryption, request.format.supportsEncryption {
            self.isEncryptionEnabled = true
            self.password = encryption.password
            self.confirmPassword = encryption.password
            self.encryptHeaders = encryption.encryptHeaders
        }
        if let split = request.splitVolumeSize, request.format.supportsSplitVolumes {
            switch (split.value, split.unit) {
            case (100, .megabytes): self.splitPreset = .mb100
            case (500, .megabytes): self.splitPreset = .mb500
            case (1, .gigabytes): self.splitPreset = .gb1
            default:
                self.splitPreset = .custom
                self.customSplitValue = "\(split.value)"
                self.customSplitUnit = split.unit
            }
        }
        if !request.exclusionRules.isEmpty {
            let patternSet = Set(request.exclusionRules.map(\.pattern))
            var matchedPatterns: Set<String> = []
            for preset in ExclusionRulePreset.allCases {
                let presetPatterns = preset.patterns.compactMap { ExclusionRule(pattern: $0)?.pattern }
                if !presetPatterns.isEmpty && presetPatterns.allSatisfy({ patternSet.contains($0) }) {
                    self.selectedExclusionPresets.insert(preset)
                    matchedPatterns.formUnion(presetPatterns)
                }
            }
            let remaining = request.exclusionRules
                .map(\.pattern)
                .filter { !matchedPatterns.contains($0) }
            self.customExclusionInput = remaining.joined(separator: ", ")
        }
    }

    public var canUseSeparateArchivesMode: Bool {
        request.sources.count > 1
    }

    public var isEffectiveSeparateArchivesMode: Bool {
        isSeparateArchivesMode && canUseSeparateArchivesMode
    }

    public var format: CompressionFormat {
        request.format
    }

    public var isSingleFileStream: Bool {
        request.format.isSingleFileStream
    }

    public var supportsEncryption: Bool {
        request.format.supportsEncryption
    }

    public var supportsHeaderEncryption: Bool {
        request.format.supportsHeaderEncryption
    }

    public var activeExclusionRules: [ExclusionRule] {
        ExclusionRule.combinedRules(
            presets: selectedExclusionPresets,
            customInput: customExclusionInput
        )
    }

    public mutating func setExclusionPreset(_ preset: ExclusionRulePreset, enabled: Bool) {
        if enabled {
            selectedExclusionPresets.insert(preset)
        } else {
            selectedExclusionPresets.remove(preset)
        }
    }

    public var canUseSplitVolumes: Bool {
        request.format.supportsSplitVolumes
    }

    public var canUseSingleFileFormats: Bool {
        if isSeparateArchivesMode && canUseSeparateArchivesMode {
            return CompressionFormat.areAllRegularFiles(request.sources)
        }
        return CompressionFormat.isSingleFileStreamEligible(for: request.sources)
    }

    public var resolvedSplitVolumeSize: SplitVolumeSize? {
        guard request.format.supportsSplitVolumes else { return nil }
        switch splitPreset {
        case .off:
            return nil
        case .mb100:
            return .megabytes(100)
        case .mb500:
            return .megabytes(500)
        case .gb1:
            return .gigabytes(1)
        case .custom:
            let trimmed = customSplitValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = Int(trimmed) else { return nil }
            return SplitVolumeSize(value: parsed, unit: customSplitUnit)
        }
    }

    public var hasInvalidCustomSplitSize: Bool {
        request.format.supportsSplitVolumes && splitPreset == .custom && resolvedSplitVolumeSize == nil
    }

    public var passwordMismatch: Bool {
        isEncryptionEnabled && !confirmPassword.isEmpty && password != confirmPassword
    }

    public var canStart: Bool {
        validationError == nil
    }

    public mutating func updateArchiveName(_ newName: String) {
        guard newName != request.archiveName else { return }
        request.archiveName = newName
        baseArchiveName = newName
        hasCustomArchiveName = true
        autoAppendedSourceExtension = nil
    }

    public mutating func clearPasswords() {
        password = ""
        confirmPassword = ""
    }

    /// Validates the draft and expands it into one or more executable **Compression Requests**.
    public func buildRequests() throws -> [CompressionRequest] {
        if let error = validationError {
            throw error
        }

        var snapshot = request
        if isEncryptionEnabled && request.format.supportsEncryption {
            snapshot.encryption = ArchiveEncryption(
                password: password,
                encryptHeaders: request.format.supportsHeaderEncryption ? encryptHeaders : false
            )
        } else {
            snapshot.encryption = nil
        }
        snapshot.splitVolumeSize = resolvedSplitVolumeSize
        snapshot.exclusionRules = request.format.isSingleFileStream ? [] : activeExclusionRules

        if isEffectiveSeparateArchivesMode {
            return try snapshot.expandIntoSeparateRequests()
        }
        return [snapshot]
    }

    private var validationError: CompressionDraftError? {
        guard !request.sources.isEmpty else {
            return .emptySources
        }
        if !isEffectiveSeparateArchivesMode {
            let trimmed = request.archiveName.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return .emptyArchiveName
            }
            if !ArchiveFormat.isSafeArchiveName(trimmed) {
                return .invalidArchiveName
            }
        }
        if request.format.isSingleFileStream && !canUseSingleFileFormats {
            return .invalidSingleFileFormat
        }
        if hasInvalidCustomSplitSize {
            return .invalidSplitVolumeSize
        }
        if isEncryptionEnabled && request.format.supportsEncryption {
            guard !password.isEmpty && password == confirmPassword else {
                return .invalidEncryptionPassword
            }
        }
        return nil
    }

    private mutating func reconcileArchiveNameForFormatChange(
        from oldFormat: CompressionFormat,
        to newFormat: CompressionFormat
    ) {
        if !hasCustomArchiveName {
            baseArchiveName = CompressionRequest.defaultBaseName(
                for: request.sources,
                format: newFormat,
                destinationDirectory: request.destinationDirectory
            )
            autoAppendedSourceExtension = nil
            return
        }

        guard request.sources.count == 1, let onlySource = request.sources.first else { return }
        let trimmed = baseArchiveName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let (_, sourceExt) = ArchiveFormat.splitStemAndExtension(
            from: onlySource.lastPathComponent,
            isDirectory: false
        )
        if !oldFormat.isSingleFileStream && newFormat.isSingleFileStream, !sourceExt.isEmpty {
            if !trimmed.lowercased().hasSuffix(".\(sourceExt.lowercased())") {
                baseArchiveName = "\(trimmed).\(sourceExt)"
                autoAppendedSourceExtension = sourceExt
            }
        } else if oldFormat.isSingleFileStream && !newFormat.isSingleFileStream,
                  let appendedExt = autoAppendedSourceExtension
        {
            if trimmed.lowercased().hasSuffix(".\(appendedExt.lowercased())") {
                baseArchiveName = String(trimmed.dropLast(appendedExt.count + 1))
            }
            autoAppendedSourceExtension = nil
        }
    }

    private mutating func recomputeUniqueNameIfNeeded() {
        guard !baseArchiveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let unique = CompressionRequest.uniqueArchiveName(
            base: baseArchiveName,
            format: request.format,
            in: request.destinationDirectory,
            isSplit: resolvedSplitVolumeSize != nil
        )
        if request.archiveName != unique {
            request.archiveName = unique
        }
    }
}
