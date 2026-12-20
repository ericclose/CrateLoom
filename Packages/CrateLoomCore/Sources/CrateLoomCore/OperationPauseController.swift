import Darwin
import Foundation

/// Synchronized Pause / Resume (`SIGSTOP` / `SIGCONT`) controller for single and piped subprocesses.
/// Attach to any async operation tree via `OperationPauseController.withController(_:operation:)`.
public final class OperationPauseController: @unchecked Sendable {
    @TaskLocal public static var current: OperationPauseController?

    private let lock = NSLock()
    private var paused = false
    private var activeProcesses: [ObjectIdentifier: Process] = [:]
    private var pauseWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var pauseStartedAt: Date?
    private var accumulatedPausedSeconds: TimeInterval = 0

    public init() {}

    public static func withController<T>(
        _ controller: OperationPauseController,
        isolation: isolated (any Actor)? = #isolation,
        operation: () async throws -> T
    ) async rethrows -> T {
        try await $current.withValue(controller, operation: operation, isolation: isolation)
    }

    public var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    public var activeProcessCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return activeProcesses.count
    }

    /// Atomically suspends (`SIGSTOP`) all currently running processes tracked by this controller
    /// and freezes elapsed time for throughput/ETA calculation.
    public func pause(at now: Date = Date()) {
        lock.lock()
        guard !paused else {
            lock.unlock()
            return
        }
        paused = true
        pauseStartedAt = now
        let pids = activeProcesses.values.compactMap { proc -> pid_t? in
            proc.isRunning && proc.processIdentifier > 0 ? proc.processIdentifier : nil
        }
        lock.unlock()

        for pid in pids {
            kill(pid, SIGSTOP)
        }
    }

    /// Atomically resumes (`SIGCONT`) all suspended processes tracked by this controller
    /// and unfreezes elapsed time.
    public func resume(at now: Date = Date()) {
        lock.lock()
        guard paused else {
            lock.unlock()
            return
        }
        paused = false
        if let start = pauseStartedAt {
            accumulatedPausedSeconds += max(0, now.timeIntervalSince(start))
            pauseStartedAt = nil
        }
        let pids = activeProcesses.values.compactMap { proc -> pid_t? in
            proc.isRunning && proc.processIdentifier > 0 ? proc.processIdentifier : nil
        }
        let waiters = Array(pauseWaiters.values)
        pauseWaiters.removeAll()
        lock.unlock()

        for pid in pids {
            kill(pid, SIGCONT)
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Resumes all paused processes and waiters right before cancellation so `SIGTERM` is processed immediately.
    public func resumeAllForCancellation() {
        lock.lock()
        paused = false
        pauseStartedAt = nil
        let pids = activeProcesses.values.compactMap { proc -> pid_t? in
            proc.isRunning && proc.processIdentifier > 0 ? proc.processIdentifier : nil
        }
        let waiters = Array(pauseWaiters.values)
        pauseWaiters.removeAll()
        lock.unlock()

        for pid in pids {
            kill(pid, SIGCONT)
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Resets accumulated paused duration when a multi-item batch starts a fresh `startDate`.
    public func resetElapsedClock(at now: Date = Date()) {
        lock.lock()
        accumulatedPausedSeconds = 0
        if paused {
            pauseStartedAt = now
        } else {
            pauseStartedAt = nil
        }
        lock.unlock()
    }

    /// Returns elapsed active seconds since `startDate`, excluding all time spent paused.
    public func activeElapsedSeconds(since startDate: Date, at now: Date = Date()) -> TimeInterval {
        lock.lock()
        let extraPaused: TimeInterval
        if paused, let start = pauseStartedAt {
            extraPaused = max(0, now.timeIntervalSince(start))
        } else {
            extraPaused = 0
        }
        let totalPaused = accumulatedPausedSeconds + extraPaused
        lock.unlock()

        return max(0, now.timeIntervalSince(startDate) - totalPaused)
    }

    func register(_ process: Process) {
        lock.lock()
        activeProcesses[ObjectIdentifier(process)] = process
        let shouldStop = paused && process.isRunning && process.processIdentifier > 0
        let pid = process.processIdentifier
        lock.unlock()

        if shouldStop {
            kill(pid, SIGSTOP)
        }
    }

    func unregister(_ process: Process) {
        lock.lock()
        activeProcesses.removeValue(forKey: ObjectIdentifier(process))
        lock.unlock()
    }

    /// Suspends the calling async task while paused (e.g. between batch items), waking on `resume()` or cancellation.
    func waitIfPaused() async {
        guard isPaused else { return }
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if !paused || Task.isCancelled {
                    lock.unlock()
                    continuation.resume()
                    return
                }
                pauseWaiters[waiterID] = continuation
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let waiter = pauseWaiters.removeValue(forKey: waiterID)
            lock.unlock()
            waiter?.resume()
        }
    }
}
