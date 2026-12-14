import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ArchiveBrowserViewModel {
    private(set) var contents: ArchiveContents?
    private(set) var isLoading = false
    var errorMessage: String?

    private let engineProvider: () throws -> ArchiveEngine

    init(engineProvider: @escaping () throws -> ArchiveEngine = {
        let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
        return ArchiveEngine(sevenZipURL: sevenZipURL)
    }) {
        self.engineProvider = engineProvider
    }

    func openArchive(at url: URL) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let engine = try engineProvider()
            contents = try await engine.openArchive(at: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .zip,
            UTType(filenameExtension: "7z") ?? .archive,
        ]
        panel.prompt = "Open"

        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await openArchive(at: url)
            }
        }
    }
}
