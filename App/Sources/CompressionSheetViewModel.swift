import AppKit
import CrateLoomCore
import SwiftUI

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

    var isEncryptionEnabled = false
    var password = ""
    var confirmPassword = ""
    var encryptHeaders = true

    private var baseArchiveName: String
    private var hasCustomArchiveName = false
    private(set) var isCompressing = false
    private(set) var progress = CompressionProgress(percentage: 0)
    private(set) var compressionStartDate: Date?
    var errorMessage: String?

    private var activeTask: Task<URL, Error>?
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

    var canUseSingleFileFormats: Bool {
        CompressionFormat.isSingleFileStreamEligible(for: request.sources)
    }

    var passwordMismatch: Bool {
        isEncryptionEnabled && !confirmPassword.isEmpty && password != confirmPassword
    }

    var canStart: Bool {
        guard !isCompressing,
              !request.archiveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !request.sources.isEmpty
        else {
            return false
        }
        if request.format.isSingleFileStream && !canUseSingleFileFormats {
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
        panel.prompt = "Choose"

        if panel.runModal() == .OK, let url = panel.url {
            request.destinationDirectory = url
        }
    }

    func startCompression(onComplete: @escaping (URL) -> Void) {
        guard canStart else { return }
        isCompressing = true
        errorMessage = nil
        progress = CompressionProgress(percentage: 0)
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

        let task = Task { [engineProvider] () -> URL in
            let engine = try engineProvider()
            return try await engine.compress(snapshot) { update in
                Task { @MainActor [weak self] in
                    self?.progress = update
                }
            }
        }
        activeTask = task

        Task {
            defer {
                isCompressing = false
                compressionStartDate = nil
                activeTask = nil
            }
            do {
                let outputURL = try await task.value
                password = ""
                confirmPassword = ""
                onComplete(outputURL)
            } catch is CancellationError {
                progress = CompressionProgress(percentage: 0)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancelCompression() {
        activeTask?.cancel()
    }

    private func recomputeUniqueNameIfNeeded() {
        let unique = CompressionRequest.uniqueArchiveName(
            base: baseArchiveName,
            format: request.format,
            in: request.destinationDirectory
        )
        if request.archiveName != unique {
            request.archiveName = unique
        }
    }
}
