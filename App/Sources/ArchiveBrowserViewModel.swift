import AppKit
import CrateLoomCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ArchiveBrowserViewModel {
    private(set) var contents: ArchiveContents?
    private(set) var isLoading = false
    private(set) var isUnlocking = false
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    var previewURL: URL?
    var passwordPrompt: PasswordPromptState?
    var errorMessage: String?

    private var session: ArchiveSession?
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
        defer { isLoading = false }

        do {
            let engine = try engineProvider()
            let reusingExisting = session?.archiveURL.standardizedFileURL == url.standardizedFileURL
            let candidateSession = reusingExisting ? session! : ArchiveSession(archiveURL: url, engine: engine)

            do {
                let loaded = try await candidateSession.open(filenameEncoding: filenameEncoding)
                if !reusingExisting {
                    previewURL = nil
                    await session?.close()
                    session = candidateSession
                }
                contents = loaded
                selectedEncoding = loaded.filenameEncoding
                isSessionUnlocked = await candidateSession.hasVerifiedPassword
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .openArchive(session: candidateSession, encoding: filenameEncoding),
                    errorMessage: nil
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestUnlockForCurrentArchive() {
        guard let url = contents?.url else { return }
        passwordPrompt = PasswordPromptState(
            archiveURL: url,
            mode: .unlockCurrent,
            errorMessage: nil
        )
    }

    func submitPassword(_ password: String) async {
        guard var prompt = passwordPrompt else { return }
        isUnlocking = true

        var entryToPreviewAfterUnlock: ArchiveEntry?
        do {
            switch prompt.mode {
            case .openArchive(let candidateSession, let encoding):
                let loaded = try await candidateSession.open(
                    password: password,
                    filenameEncoding: encoding
                )
                if session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL {
                    previewURL = nil
                    await session?.close()
                    session = candidateSession
                }
                contents = loaded
                selectedEncoding = loaded.filenameEncoding
                isSessionUnlocked = await candidateSession.hasVerifiedPassword
            case .unlockCurrent:
                try await unlockActiveSession(with: password)
            case .unlockAndPreview(let entry):
                try await unlockActiveSession(with: password)
                entryToPreviewAfterUnlock = entry
            }
            passwordPrompt = nil
            isUnlocking = false
        } catch ArchiveEngineError.wrongPassword {
            isUnlocking = false
            prompt.errorMessage = "Incorrect password. Please try again."
            passwordPrompt = prompt
            return
        } catch {
            isUnlocking = false
            prompt.errorMessage = error.localizedDescription
            passwordPrompt = prompt
            return
        }

        if let entry = entryToPreviewAfterUnlock {
            await previewEntry(entry)
        }
    }

    func cancelPasswordPrompt() {
        passwordPrompt = nil
    }

    func reload(with encoding: FilenameEncoding) async {
        guard let url = contents?.url else { return }
        await openArchive(at: url, filenameEncoding: encoding)
    }

    func entry(for id: ArchiveEntry.ID?) -> ArchiveEntry? {
        guard let id else { return nil }
        return contents?.entry(for: id)
    }

    func previewEntry(_ entry: ArchiveEntry) async {
        guard !entry.isDirectory, let activeSession = session else { return }
        errorMessage = nil

        do {
            previewURL = try await activeSession.extractForPreview(entry: entry)
        } catch ArchiveEngineError.passwordRequired(let lockedURL) {
            passwordPrompt = PasswordPromptState(
                archiveURL: lockedURL,
                mode: .unlockAndPreview(entry: entry),
                errorMessage: nil
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func closeSession() {
        previewURL = nil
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

    private func unlockActiveSession(with password: String) async throws {
        guard let activeSession = session else { return }
        try await activeSession.verifyAndStorePassword(password)
        isSessionUnlocked = await activeSession.hasVerifiedPassword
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
