import AppKit
import CrateLoomCore
import SwiftUI

/// Thin SwiftUI/AppKit adapter around `CompressionDraft` for the **Compression Request** sheet.
@MainActor
@Observable
final class CompressionSheetViewModel: Identifiable {
    let id = UUID()
    var draft: CompressionDraft
    var errorMessage: String?

    init(request: CompressionRequest) {
        self.draft = CompressionDraft(request: request)
    }

    func chooseDestinationDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = draft.request.destinationDirectory
        panel.prompt = String(localized: "Choose")

        if panel.runModal() == .OK, let url = panel.url {
            draft.request.destinationDirectory = url
        }
    }

    func buildExecutionRequests() -> [CompressionRequest]? {
        errorMessage = nil
        do {
            let requests = try draft.buildRequests()
            draft.clearPasswords()
            return requests
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}
