import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ArchiveBrowserViewModel {
    private(set) var contents: ArchiveContents?
    private(set) var isLoading = false
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    var passwordPrompt: PasswordPromptState?
    var errorMessage: String?

    private var session: ArchiveSession?
    private var pendingEncoding: FilenameEncoding = .automatic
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
        pendingEncoding = filenameEncoding
        defer { isLoading = false }

        do {
            let engine = try engineProvider()
            let activeSession: ArchiveSession
            if let existing = session, existing.archiveURL.standardizedFileURL == url.standardizedFileURL {
                activeSession = existing
            } else {
                await session?.close()
                let newSession = ArchiveSession(archiveURL: url, engine: engine)
                session = newSession
                isSessionUnlocked = false
                activeSession = newSession
            }

            let loaded = try await activeSession.open(filenameEncoding: filenameEncoding)
            contents = loaded
            selectedEncoding = loaded.filenameEncoding
            isSessionUnlocked = await activeSession.hasVerifiedPassword
        } catch ArchiveEngineError.passwordRequired(let lockedURL) {
            passwordPrompt = PasswordPromptState(
                archiveURL: lockedURL,
                requiresOpenOnUnlock: true,
                errorMessage: nil
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestUnlockForCurrentArchive() {
        guard let url = contents?.url else { return }
        passwordPrompt = PasswordPromptState(
            archiveURL: url,
            requiresOpenOnUnlock: false,
            errorMessage: nil
        )
    }

    func submitPassword(_ password: String) async {
        guard var prompt = passwordPrompt, let activeSession = session else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            if prompt.requiresOpenOnUnlock {
                let loaded = try await activeSession.open(
                    password: password,
                    filenameEncoding: pendingEncoding
                )
                contents = loaded
                selectedEncoding = loaded.filenameEncoding
            } else {
                try await activeSession.verifyAndStorePassword(password)
            }
            isSessionUnlocked = await activeSession.hasVerifiedPassword
            passwordPrompt = nil
        } catch ArchiveEngineError.wrongPassword {
            prompt.errorMessage = "Incorrect password. Please try again."
            passwordPrompt = prompt
        } catch {
            prompt.errorMessage = error.localizedDescription
            passwordPrompt = prompt
        }
    }

    func cancelPasswordPrompt() {
        let wasOpening = passwordPrompt?.requiresOpenOnUnlock ?? false
        passwordPrompt = nil
        if wasOpening && contents == nil {
            closeSession()
        }
    }

    func reload(with encoding: FilenameEncoding) async {
        guard let url = contents?.url else { return }
        await openArchive(at: url, filenameEncoding: encoding)
    }

    func closeSession() {
        let current = session
        session = nil
        isSessionUnlocked = false
        Task {
            await current?.close()
        }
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
        var types: [UTType] = [.zip, .gzip, .archive]
        for ext in ArchiveFormat.supportedFileExtensions {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }()
}
