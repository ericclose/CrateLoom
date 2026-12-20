import AppKit
import CrateLoomCore
import Foundation
import UniformTypeIdentifiers

/// Native `NSFilePromiseProvider` carrying a single Archive Entry and its active `ArchiveSession`.
final class ArchiveFilePromiseProvider: NSFilePromiseProvider {
    let entry: ArchiveEntry
    let session: ArchiveSession

    init(
        entry: ArchiveEntry,
        session: ArchiveSession,
        delegate: NSFilePromiseProviderDelegate
    ) {
        self.entry = entry
        self.session = session

        let fileType: String
        if entry.isDirectory {
            fileType = UTType.folder.identifier
        } else {
            let ext = (entry.name as NSString).pathExtension
            if !ext.isEmpty, let resolved = UTType(filenameExtension: ext)?.identifier {
                fileType = resolved
            } else {
                fileType = UTType.data.identifier
            }
        }
        super.init(fileType: fileType, delegate: delegate)
    }
}

/// Coordinates asynchronous multi-selection `NSFilePromiseProvider` drag-out delivery on a dedicated
/// background `OperationQueue`, reporting locked-Entry or extraction errors back to the main actor.
final class ArchiveFilePromiseCoordinator: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    private let workQueue: OperationQueue
    private let errorHandler: Locked<(@MainActor @Sendable (ArchiveEntry, Error) -> Void)?>

    init(onError: (@MainActor @Sendable (ArchiveEntry, Error) -> Void)? = nil) {
        let queue = OperationQueue()
        queue.name = "com.crateloom.file-promise-drag"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        self.workQueue = queue
        self.errorHandler = Locked(onError)
        super.init()
    }

    func setErrorHandler(_ handler: (@MainActor @Sendable (ArchiveEntry, Error) -> Void)?) {
        errorHandler.value = handler
    }

    private func currentErrorHandler() -> (@MainActor @Sendable (ArchiveEntry, Error) -> Void)? {
        errorHandler.value
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        workQueue
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        fileNameForType fileType: String
    ) -> String {
        guard let provider = filePromiseProvider as? ArchiveFilePromiseProvider else {
            return "ArchiveItem"
        }
        return provider.entry.name
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let provider = filePromiseProvider as? ArchiveFilePromiseProvider else {
            completionHandler(ArchiveEngineError.entryNotFound("unknown"))
            return
        }

        let entry = provider.entry
        let session = provider.session
        let notifyError = currentErrorHandler()

        // Already running on `workQueue` (off the main thread); wait synchronously inside this background
        // operation so `OperationQueue.maxConcurrentOperationCount` naturally bounds concurrent extractions.
        let semaphore = DispatchSemaphore(value: 0)
        let resultBox = Locked<Error?>(nil)

        Task.detached(priority: .userInitiated) {
            do {
                try await ArchiveDragPromiseDeliverer.deliver(
                    entry: entry,
                    from: session,
                    to: url
                )
            } catch {
                resultBox.value = error
            }
            semaphore.signal()
        }

        semaphore.wait()

        if let error = resultBox.value {
            if let notifyError {
                Task { @MainActor in
                    notifyError(entry, error)
                }
            }
            completionHandler(error)
        } else {
            completionHandler(nil)
        }
    }
}
