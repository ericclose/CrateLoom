import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ArchiveBrowserViewModel {
    private(set) var contents: ArchiveContents?
    private(set) var isLoading = false
    var selectedEncoding: FilenameEncoding = .automatic
    var errorMessage: String?

    private let engineProvider: () throws -> ArchiveEngine

    init(engineProvider: @escaping () throws -> ArchiveEngine = {
        let sevenZipURL = try ArchiveEngine.resolveSevenZipURL()
        return ArchiveEngine(sevenZipURL: sevenZipURL)
    }) {
        self.engineProvider = engineProvider
    }

    func openArchive(at url: URL, filenameEncoding: FilenameEncoding = .automatic) async {
        isLoading = true
        errorMessage = nil
        selectedEncoding = filenameEncoding
        defer { isLoading = false }

        do {
            let engine = try engineProvider()
            contents = try await engine.openArchive(at: url, filenameEncoding: filenameEncoding)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reload(with encoding: FilenameEncoding) async {
        guard let url = contents?.url else { return }
        await openArchive(at: url, filenameEncoding: encoding)
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.supportedContentTypes
        panel.prompt = "Open"

        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await openArchive(at: url)
            }
        }
    }

    private static let supportedContentTypes: [UTType] = {
        let extensions = ["zip", "7z", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "zst", "tzst", "rar"]
        var types: [UTType] = [.zip, .gzip, .archive]
        for ext in extensions {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }()
}
