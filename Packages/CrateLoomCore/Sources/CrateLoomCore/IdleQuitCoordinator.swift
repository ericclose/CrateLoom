import Foundation

/// Snapshot of currently visible windows and active background operations used for idle-quit checks.
public struct IdleActivitySnapshot: Equatable, Sendable {
    public let visibleWindowCount: Int
    public let activeOperationCount: Int

    public var isIdle: Bool {
        visibleWindowCount == 0 && activeOperationCount == 0
    }

    public init(visibleWindowCount: Int, activeOperationCount: Int) {
        self.visibleWindowCount = max(0, visibleWindowCount)
        self.activeOperationCount = max(0, activeOperationCount)
    }
}

/// Manages a cancellable grace timer that terminates the app when all windows close and no tasks remain active.
@MainActor
public final class IdleQuitController {
    public let graceInterval: Duration
    private let isEnabled: @MainActor () -> Bool
    private let snapshotProvider: @MainActor () -> IdleActivitySnapshot
    private let onTerminate: @MainActor () -> Void

    public private(set) var isGraceTimerActive = false
    private var graceTask: Task<Void, Never>?

    public init(
        graceInterval: Duration = .seconds(3),
        isEnabled: @escaping @MainActor () -> Bool,
        snapshotProvider: @escaping @MainActor () -> IdleActivitySnapshot,
        onTerminate: @escaping @MainActor () -> Void
    ) {
        self.graceInterval = graceInterval
        self.isEnabled = isEnabled
        self.snapshotProvider = snapshotProvider
        self.onTerminate = onTerminate
    }

    deinit {
        graceTask?.cancel()
    }

    public func cancelPendingTermination() {
        graceTask?.cancel()
        graceTask = nil
        isGraceTimerActive = false
    }

    public func evaluateIdleState() {
        guard isEnabled() else {
            cancelPendingTermination()
            return
        }

        let snapshot = snapshotProvider()
        guard snapshot.isIdle else {
            cancelPendingTermination()
            return
        }

        guard graceTask == nil else {
            return
        }

        isGraceTimerActive = true
        let delay = graceInterval
        graceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.graceTask = nil
            self.isGraceTimerActive = false
            guard self.isEnabled(), self.snapshotProvider().isIdle else { return }
            self.onTerminate()
        }
    }
}
