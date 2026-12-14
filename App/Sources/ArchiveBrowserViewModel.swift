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
    private(set) var isExtracting = false
    private(set) var extractionProgress = OperationProgress(percentage: 0)
    private(set) var selectedEncoding: FilenameEncoding = .automatic
    private(set) var isSessionUnlocked = false
    var previewURL: URL?
    var passwordPrompt: PasswordPromptState?
    var conflictPrompt: ConflictPromptState?
    var errorMessage: String?

    private var session: ArchiveSession?
    private var activeExtractionTask: Task<Void, Never>?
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

        enum PostUnlockAction {
            case preview(ArchiveEntry)
            case extractAll(URL)
            case extractEntries([ArchiveEntry], URL)
        }
        var postAction: PostUnlockAction?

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
                postAction = .preview(entry)
            case .unlockAndExtractAll(let destination):
                try await unlockActiveSession(with: password)
                postAction = .extractAll(destination)
            case .unlockAndExtractEntries(let entries, let destination):
                try await unlockActiveSession(with: password)
                postAction = .extractEntries(entries, destination)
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

        switch postAction {
        case .preview(let entry):
            await previewEntry(entry)
        case .extractAll(let destination):
            startExtractAll(to: destination)
        case .extractEntries(let entries, let destination):
            startExtractEntries(entries, to: destination)
        case nil:
            break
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

    func entries(for ids: Set<ArchiveEntry.ID>) -> [ArchiveEntry] {
        ids.compactMap { contents?.entry(for: $0) }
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

    func presentExtractAllPanel() {
        guard let destination = chooseDestinationDirectory(prompt: "Extract Here") else { return }
        startExtractAll(to: destination)
    }

    func presentExtractSelectedPanel(entryIDs: Set<ArchiveEntry.ID>) {
        let selected = entries(for: entryIDs)
        guard !selected.isEmpty,
              let destination = chooseDestinationDirectory(prompt: "Extract Selected")
        else { return }
        startExtractEntries(selected, to: destination)
    }

    func startExtractAll(to destination: URL) {
        guard !isExtracting, let activeSession = session else { return }
        runExtractionTask { [weak self] in
            guard let self else { return }
            do {
                let extracted = try await activeSession.extractAll(
                    to: destination,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.extractionProgress = update
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
                if let first = extracted.first {
                    NSWorkspace.shared.activateFileViewerSelecting([first])
                }
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndExtractAll(destination: destination),
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func startExtractEntries(_ selectedEntries: [ArchiveEntry], to destination: URL) {
        guard !isExtracting, !selectedEntries.isEmpty, let activeSession = session else { return }
        runExtractionTask { [weak self] in
            guard let self else { return }
            do {
                let extracted = try await activeSession.extractEntries(
                    selectedEntries,
                    to: destination,
                    onProgress: { update in
                        Task { @MainActor [weak self] in
                            self?.extractionProgress = update
                        }
                    },
                    onConflict: { conflict in
                        await self.promptForConflict(conflict)
                    }
                )
                if !extracted.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(extracted)
                }
            } catch ArchiveEngineError.passwordRequired(let lockedURL) {
                self.passwordPrompt = PasswordPromptState(
                    archiveURL: lockedURL,
                    mode: .unlockAndExtractEntries(entries: selectedEntries, destination: destination),
                    errorMessage: nil
                )
            } catch is CancellationError {
                // Cleanly cancelled
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func cancelExtraction() {
        activeExtractionTask?.cancel()
    }

    func makeDragItemProvider(for entry: ArchiveEntry) -> NSItemProvider {
        let provider = NSItemProvider()
        guard let activeSession = session else { return provider }

        provider.suggestedName = entry.name
        let typeIdentifier = entry.isDirectory ? UTType.folder.identifier : UTType.data.identifier
        provider.registerFileRepresentation(
            forTypeIdentifier: typeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            let dragDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("CrateLoom-Drag-\(UUID().uuidString)", isDirectory: true)
            let task = Task {
                do {
                    let extracted = try await activeSession.extractEntries([entry], to: dragDir)
                    if let url = extracted.first {
                        completion(url, false, nil)
                    } else {
                        completion(nil, false, ArchiveEngineError.entryNotFound(entry.path))
                    }
                } catch {
                    try? FileManager.default.removeItem(at: dragDir)
                    completion(nil, false, error)
                }
            }
            let progress = Progress(totalUnitCount: 1)
            progress.cancellationHandler = { task.cancel() }
            return progress
        }
        return provider
    }

    func closeSession() {
        activeExtractionTask?.cancel()
        activeExtractionTask = nil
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

    private func runExtractionTask(_ operation: @escaping @MainActor () async -> Void) {
        isExtracting = true
        errorMessage = nil
        extractionProgress = CompressionProgress(percentage: 0)
        activeExtractionTask = Task {
            defer {
                isExtracting = false
                activeExtractionTask = nil
            }
            await operation()
        }
    }

    private func promptForConflict(_ conflict: FileConflict) async -> ConflictDecision {
        await withCheckedContinuation { continuation in
            conflictPrompt = ConflictPromptState(conflict: conflict) { [weak self] decision in
                self?.conflictPrompt = nil
                continuation.resume(returning: decision)
            }
        }
    }

    private func chooseDestinationDirectory(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = contents?.url.deletingLastPathComponent()
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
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
