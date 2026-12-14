import AppKit
import CrateLoomCore
import SwiftUI

@MainActor
@Observable
final class CompressionSheetViewModel {
    let sources: [URL]
    var destinationDirectory: URL
    var archiveName: String
    var format: EditableArchiveFormat {
        didSet {
            if oldValue != format {
                archiveName = CompressionRequest.uniqueArchiveName(
                    base: archiveName,
                    format: format,
                    in: destinationDirectory
                )
            }
        }
    }
    var excludeMacOSMetadata: Bool

    private(set) var isCompressing = false
    private(set) var progress = CompressionProgress(percentage: 0)
    var errorMessage: String?

    private var activeTask: Task<URL, Error>?
    private let engineProvider: () throws -> ArchiveEngine

    init(
        request: CompressionRequest,
        engineProvider: @escaping () throws -> ArchiveEngine = {
            let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
            return ArchiveEngine(sevenZipURL: sevenZipURL)
        }
    ) {
        self.sources = request.sources
        self.destinationDirectory = request.destinationDirectory
        self.archiveName = request.archiveName
        self.format = request.format
        self.excludeMacOSMetadata = request.excludeMacOSMetadata
        self.engineProvider = engineProvider
    }

    var currentRequest: CompressionRequest {
        CompressionRequest(
            sources: sources,
            destinationDirectory: destinationDirectory,
            archiveName: archiveName,
            format: format,
            excludeMacOSMetadata: excludeMacOSMetadata
        )
    }

    var canStart: Bool {
        !isCompressing && !archiveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sources.isEmpty
    }

    func chooseDestinationDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destinationDirectory
        panel.prompt = "Choose"

        if panel.runModal() == .OK, let url = panel.url {
            destinationDirectory = url
            archiveName = CompressionRequest.uniqueArchiveName(
                base: archiveName,
                format: format,
                in: destinationDirectory
            )
        }
    }

    func startCompression(onComplete: @escaping (URL) -> Void) {
        guard canStart else { return }
        isCompressing = true
        errorMessage = nil
        progress = CompressionProgress(percentage: 0)

        let request = currentRequest
        let task = Task { [engineProvider] () -> URL in
            let engine = try engineProvider()
            return try await engine.compress(request) { update in
                Task { @MainActor [weak self] in
                    self?.progress = update
                }
            }
        }
        activeTask = task

        Task {
            defer {
                isCompressing = false
                activeTask = nil
            }
            do {
                let outputURL = try await task.value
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
}
