import CryptoKit
import Foundation

public struct TrackedEdit: Sendable, Equatable, Identifiable {
    public var id: String { entryPath }
    public let entryPath: String
    public let localURL: URL

    public init(entryPath: String, localURL: URL) {
        self.entryPath = entryPath
        self.localURL = localURL
    }
}

public final class EditWorkspace: @unchecked Sendable {
    public let sessionDirectory: URL

    private struct WatchRecord {
        let tracked: TrackedEdit
        var syncedDigest: Data
        let directorySource: DispatchSourceFileSystemObject?
        let fileSource: DispatchSourceFileSystemObject?
        let onModified: (@Sendable (TrackedEdit) -> Void)?
    }

    private let lock = NSLock()
    private let watchQueue = DispatchQueue(label: "com.crateloom.editworkspace.watch", qos: .utility)
    private var records: [String: WatchRecord] = [:]

    public static var defaultRootDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoom-EditWorkspace", isDirectory: true)
    }

    public init(rootDirectory: URL = defaultRootDirectory) {
        self.sessionDirectory = rootDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    public func ensureDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        return sessionDirectory
    }

    public func track(
        entryPath: String,
        localURL: URL,
        onModified: (@Sendable (TrackedEdit) -> Void)?
    ) {
        let tracked = TrackedEdit(entryPath: entryPath, localURL: localURL)
        let digest = Self.computeDigest(of: localURL) ?? Data()

        let parentDir = localURL.deletingLastPathComponent()
        let dirSource = makeWatcher(for: parentDir, eventMask: [.write, .rename, .attrib]) { [weak self] in
            self?.checkForChange(entryPath: entryPath)
        }
        let fileSource = makeWatcher(for: localURL, eventMask: [.write, .extend, .attrib, .rename]) { [weak self] in
            self?.checkForChange(entryPath: entryPath)
        }

        lock.lock()
        let previous = records[entryPath]
        records[entryPath] = WatchRecord(
            tracked: tracked,
            syncedDigest: digest,
            directorySource: dirSource,
            fileSource: fileSource,
            onModified: onModified
        )
        lock.unlock()

        previous?.directorySource?.cancel()
        previous?.fileSource?.cancel()
    }

    public func trackedEdit(for entryPath: String) -> TrackedEdit? {
        lock.lock()
        defer { lock.unlock() }
        return records[entryPath]?.tracked
    }

    public func snapshotDigest(for entryPath: String) -> Data? {
        lock.lock()
        let url = records[entryPath]?.tracked.localURL
        lock.unlock()
        guard let url else { return nil }
        return Self.computeDigest(of: url)
    }

    public func markSynced(entryPath: String, expectedDigest: Data? = nil) {
        lock.lock()
        guard var record = records[entryPath] else {
            lock.unlock()
            return
        }
        let digest = expectedDigest ?? Self.computeDigest(of: record.tracked.localURL)
        if let digest {
            record.syncedDigest = digest
        }
        records[entryPath] = record
        lock.unlock()
    }

    public func hasUnappliedChanges(for entryPath: String) -> Bool {
        lock.lock()
        let record = records[entryPath]
        lock.unlock()
        guard let record,
              let currentDigest = Self.computeDigest(of: record.tracked.localURL)
        else {
            return false
        }
        return currentDigest != record.syncedDigest
    }

    public func hasUnappliedChanges() -> Bool {
        lock.lock()
        let snapshot = Array(records.values)
        lock.unlock()

        for record in snapshot {
            if let currentDigest = Self.computeDigest(of: record.tracked.localURL),
               currentDigest != record.syncedDigest {
                return true
            }
        }
        return false
    }

    public func cleanup() {
        lock.lock()
        let all = Array(records.values)
        records.removeAll()
        lock.unlock()

        for record in all {
            record.directorySource?.cancel()
            record.fileSource?.cancel()
        }
        try? FileManager.default.removeItem(at: sessionDirectory)
    }

    public static func purgeStaleWorkspaces(in rootDirectory: URL = defaultRootDirectory) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: nil
        ) else {
            return
        }
        for child in children {
            try? fm.removeItem(at: child)
        }
    }

    private func checkForChange(entryPath: String) {
        // Short debounce so atomic rename + write finishes cleanly before hashing
        watchQueue.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let record = self.records[entryPath] else {
                self.lock.unlock()
                return
            }
            let tracked = record.tracked
            let syncedDigest = record.syncedDigest
            let callback = record.onModified
            self.lock.unlock()

            guard let currentDigest = Self.computeDigest(of: tracked.localURL),
                  currentDigest != syncedDigest
            else {
                return
            }
            callback?(tracked)
        }
    }

    private func makeWatcher(
        for url: URL,
        eventMask: DispatchSource.FileSystemEvent,
        handler: @escaping () -> Void
    ) -> DispatchSourceFileSystemObject? {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: eventMask,
            queue: watchQueue
        )
        source.setEventHandler(handler: handler)
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        return source
    }

    private static func computeDigest(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 256 * 1024
        do {
            while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return Data(hasher.finalize())
        } catch {
            return nil
        }
    }
}
