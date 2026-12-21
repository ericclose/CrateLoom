import AppKit
import CrateLoomCore
import SwiftUI

enum SplitVolumePreset: String, CaseIterable, Identifiable {
    case off
    case mb100
    case mb500
    case gb1
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return String(localized: "Off")
        case .mb100: return "100 MB"
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        case .custom: return String(localized: "Custom…")
        }
    }
}

@MainActor
@Observable
final class CompressionSheetViewModel: Identifiable {
    let id = UUID()
    var request: CompressionRequest {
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
                if !hasCustomArchiveName {
                    baseArchiveName = CompressionRequest.defaultBaseName(
                        for: request.sources,
                        format: request.format,
                        destinationDirectory: request.destinationDirectory
                    )
                }
            }
            if formatChanged || destChanged {
                recomputeUniqueNameIfNeeded()
            }
        }
    }

    var isSeparateArchivesMode = false {
        didSet {
            if !isSeparateArchivesMode && request.format.isSingleFileStream && !canUseSingleFileFormats {
                request.format = .zip
            }
        }
    }

    var splitPreset: SplitVolumePreset = .off {
        didSet {
            if oldValue != splitPreset {
                recomputeUniqueNameIfNeeded()
            }
        }
    }
    var customSplitValue = "200"
    var customSplitUnit: SplitVolumeUnit = .megabytes

    var isEncryptionEnabled = false
    var password = ""
    var confirmPassword = ""
    var encryptHeaders = true

    // Strictly scoped to the current Compression Request; never persisted.
    var selectedExclusionPresets: Set<ExclusionRulePreset> = []
    var customExclusionInput = ""

    private var baseArchiveName: String
    private var hasCustomArchiveName = false
    private(set) var isCompressing = false
    private(set) var isPaused = false
    private(set) var pauseController = OperationPauseController()
    private(set) var progress = CompressionProgress(percentage: 0)
    private(set) var separateProgressLabel: String?
    private(set) var compressionStartDate: Date?
    private(set) var throughputEstimator = ThroughputEstimator(totalBytes: 0)
    var errorMessage: String?

    private var activeTask: Task<[URL], Error>?
    private var progressGeneration: UInt64 = 0
    private let engineProvider: () throws -> ArchiveEngine

    init(
        request: CompressionRequest,
        engineProvider: @escaping () throws -> ArchiveEngine = {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            let zstdURL = try? ArchiveEngine.resolveZstdURL()
            return ArchiveEngine(sevenZipURL: sevenZipURL, zstdURL: zstdURL)
        }
    ) {
        self.request = request
        self.baseArchiveName = request.archiveName
        self.engineProvider = engineProvider
    }

    var canUseSeparateArchivesMode: Bool {
        request.sources.count > 1
    }

    var activeExclusionRules: [ExclusionRule] {
        ExclusionRule.combinedRules(
            presets: selectedExclusionPresets,
            customInput: customExclusionInput
        )
    }

    func setExclusionPreset(_ preset: ExclusionRulePreset, enabled: Bool) {
        if enabled {
            selectedExclusionPresets.insert(preset)
        } else {
            selectedExclusionPresets.remove(preset)
        }
    }

    var canUseSplitVolumes: Bool {
        request.format.supportsSplitVolumes
    }

    var canUseSingleFileFormats: Bool {
        if isSeparateArchivesMode && canUseSeparateArchivesMode {
            return CompressionFormat.areAllRegularFiles(request.sources)
        }
        return CompressionFormat.isSingleFileStreamEligible(for: request.sources)
    }

    var resolvedSplitVolumeSize: SplitVolumeSize? {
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

    var hasInvalidCustomSplitSize: Bool {
        request.format.supportsSplitVolumes && splitPreset == .custom && resolvedSplitVolumeSize == nil
    }

    var passwordMismatch: Bool {
        isEncryptionEnabled && !confirmPassword.isEmpty && password != confirmPassword
    }

    var canStart: Bool {
        guard !isCompressing, !request.sources.isEmpty else {
            return false
        }
        if !isSeparateArchivesMode,
           request.archiveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if request.format.isSingleFileStream && !canUseSingleFileFormats {
            return false
        }
        if hasInvalidCustomSplitSize {
            return false
        }
        if isEncryptionEnabled && request.format.supportsEncryption {
            return !password.isEmpty && password == confirmPassword
        }
        return true
    }

    func updateArchiveName(_ newName: String) {
        request.archiveName = newName
        baseArchiveName = newName
        hasCustomArchiveName = true
    }

    func chooseDestinationDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = request.destinationDirectory
        panel.prompt = String(localized: "Choose")

        if panel.runModal() == .OK, let url = panel.url {
            request.destinationDirectory = url
        }
    }

    func startCompression(onComplete: @escaping ([URL]) -> Void) {
        guard canStart else { return }
        isCompressing = true
        errorMessage = nil
        progress = CompressionProgress(percentage: 0)
        separateProgressLabel = nil
        compressionStartDate = Date()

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

        let controller = OperationPauseController()
        pauseController = controller
        isPaused = false

        let runSeparate = isSeparateArchivesMode && canUseSeparateArchivesMode
        let makeProgressCallback: @MainActor (UInt64) -> (@Sendable (CompressionProgress) -> Void) = { [weak self] token in
            { [weak self] update in
                Task { @MainActor [weak self] in
                    guard let self, self.progressGeneration == token else { return }
                    self.progress = update
                    if let start = self.compressionStartDate {
                        self.throughputEstimator.update(
                            percentage: update.percentage,
                            elapsedSeconds: self.pauseController.activeElapsedSeconds(since: start)
                        )
                    }
                }
            }
        }

        let finalSnapshot = snapshot
        let task = Task { [engineProvider] () -> [URL] in
            try await OperationPauseController.withController(controller) {
                let engine = try engineProvider()
                if runSeparate {
                    let items = try finalSnapshot.expandIntoSeparateRequests()
                    var created: [URL] = []
                    created.reserveCapacity(items.count)
                    for (index, itemRequest) in items.enumerated() {
                        try Task.checkCancellation()
                        let itemBytes = await ThroughputEstimator.computeTotalByteSize(of: itemRequest.sources)
                        try Task.checkCancellation()
                        let label = String(localized: "Compressing \(index + 1) of \(items.count): \(itemRequest.outputURL.lastPathComponent)…")
                        let progressCallback = await MainActor.run { () -> (@Sendable (CompressionProgress) -> Void) in
                            self.progressGeneration &+= 1
                            let token = self.progressGeneration
                            self.separateProgressLabel = label
                            self.progress = CompressionProgress(percentage: 0)
                            let now = Date()
                            self.compressionStartDate = now
                            self.pauseController.resetElapsedClock(at: now)
                            self.throughputEstimator = ThroughputEstimator(totalBytes: itemBytes)
                            return makeProgressCallback(token)
                        }
                        let outputURL = try await engine.compress(itemRequest, onProgress: progressCallback)
                        created.append(outputURL)
                    }
                    return created
                } else {
                    let totalBytes = await ThroughputEstimator.computeTotalByteSize(of: finalSnapshot.sources)
                    try Task.checkCancellation()
                    let progressCallback = await MainActor.run { () -> (@Sendable (CompressionProgress) -> Void) in
                        self.progressGeneration &+= 1
                        let token = self.progressGeneration
                        let now = Date()
                        self.compressionStartDate = now
                        self.pauseController.resetElapsedClock(at: now)
                        self.throughputEstimator = ThroughputEstimator(totalBytes: totalBytes)
                        return makeProgressCallback(token)
                    }
                    let outputURL = try await engine.compress(finalSnapshot, onProgress: progressCallback)
                    return [outputURL]
                }
            }
        }
        activeTask = task

        AppIdleQuitCoordinator.shared.beginBackgroundActivity()
        Task {
            defer {
                isCompressing = false
                isPaused = false
                separateProgressLabel = nil
                compressionStartDate = nil
                throughputEstimator = ThroughputEstimator(totalBytes: 0)
                activeTask = nil
                AppIdleQuitCoordinator.shared.endBackgroundActivity()
            }
            do {
                let outputURLs = try await task.value
                password = ""
                confirmPassword = ""
                onComplete(outputURLs)
            } catch is CancellationError {
                progress = CompressionProgress(percentage: 0)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func togglePause() {
        guard isCompressing else { return }
        if isPaused {
            pauseController.resume()
            isPaused = false
        } else {
            pauseController.pause()
            isPaused = true
        }
    }

    func cancelCompression() {
        pauseController.resumeAllForCancellation()
        isPaused = false
        activeTask?.cancel()
    }

    private func recomputeUniqueNameIfNeeded() {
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
