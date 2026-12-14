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
        isLoading = true
        defer { isLoading = false }

        do {
            switch prompt.mode {
            case .openArchive(let candidateSession, let encoding):
                let loaded = try await candidateSession.open(
                    password: password,
                    filenameEncoding: encoding
                )
                if session?.archiveURL.standardizedFileURL != candidateSession.archiveURL.standardizedFileURL {
                    await session?.close()
                    session = candidateSession
                }
                contents = loaded
                selectedEncoding = loaded.filenameEncoding
                isSessionUnlocked = await candidateSession.hasVerifiedPassword
            case .unlockCurrent:
                guard let activeSession = session else { return }
                try await activeSession.verifyAndStorePassword(password)
                isSessionUnlocked = await activeSession.hasVerifiedPassword
            case .unlockAndPreview(let entry):
                guard let activeSession = session else { return }
                try await activeSession.verifyAndStorePassword(password)
                isSessionUnlocked = await activeSession.hasVerifiedPassword
                passwordPrompt = nil
                previewURL = try await activeSession.extractForPreview(entry: entry)
                return
            }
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
        passwordPrompt = nil
    }

    func reload(with encoding: FilenameEncoding) async {
        guard let url = contents?.url else { return }
        await openArchive(at: url, filenameEncoding: encoding)
    }

    func entry(for id: ArchiveEntry.ID?) -> ArchiveEntry? {
        guard let id, let rootEntries = contents?.rootEntries else { return nil }
        return findEntry(id: id, in: rootEntries)
    }

    func previewEntry(_ entry: ArchiveEntry) async {
        guard !entry.isDirectory, let activeSession = session else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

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

    private func findEntry(id: ArchiveEntry.ID, in entries: [ArchiveEntry]) -> ArchiveEntry? {
        for entry in entries {
            if entry.id == id { return entry }
            if let children = entry.children, let match = findEntry(id: id, in: children) {
                return match
            }
        }
        return nil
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
