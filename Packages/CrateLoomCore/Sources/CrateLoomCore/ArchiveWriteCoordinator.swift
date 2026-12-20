import Foundation

actor ArchiveWriteCoordinator {
    static let shared = ArchiveWriteCoordinator()

    private struct LockState {
        var isLocked = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private var locks: [URL: LockState] = [:]

    func withWriteLock<T: Sendable>(
        for archiveURL: URL,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        let key = archiveURL.resolvingSymlinksInPath().standardizedFileURL
        await acquire(key: key)
        defer { release(key: key) }
        return try await operation()
    }

    private func acquire(key: URL) async {
        var state = locks[key] ?? LockState()
        if !state.isLocked {
            state.isLocked = true
            locks[key] = state
            return
        }

        await withCheckedContinuation { continuation in
            state.waiters.append(continuation)
            locks[key] = state
        }
    }

    private func release(key: URL) {
        guard var state = locks[key] else { return }
        if !state.waiters.isEmpty {
            let next = state.waiters.removeFirst()
            locks[key] = state
            next.resume()
        } else {
            locks.removeValue(forKey: key)
        }
    }
}
