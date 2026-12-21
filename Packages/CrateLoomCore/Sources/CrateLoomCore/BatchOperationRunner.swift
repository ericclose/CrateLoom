import Foundation

/// Live state snapshot emitted by `BatchOperationRunner` for Progress HUD adapters.
public struct BatchOperationSnapshot: Sendable, Equatable {
    public var itemIndex: Int
    public var totalItems: Int
    public var currentItemLabel: String
    public var progress: OperationProgress
    public var startDate: Date
    public var throughputEstimator: ThroughputEstimator
    public var isPaused: Bool

    public init(
        itemIndex: Int = 0,
        totalItems: Int = 0,
        currentItemLabel: String = "",
        progress: OperationProgress = OperationProgress(percentage: 0),
        startDate: Date = Date(),
        throughputEstimator: ThroughputEstimator = ThroughputEstimator(totalBytes: 0),
        isPaused: Bool = false
    ) {
        self.itemIndex = itemIndex
        self.totalItems = totalItems
        self.currentItemLabel = currentItemLabel
        self.progress = progress
        self.startDate = startDate
        self.throughputEstimator = throughputEstimator
        self.isPaused = isPaused
    }
}

/// Terminal outcome returned by `BatchOperationRunner.run(...)`.
public enum BatchOperationOutcome<Output: Sendable>: Sendable {
    case completed([Output])
    case cancelled
    case failed(itemLabel: String?, error: any Error)
}

/// Narrow async password prompt adapter for encrypted batch Archive operations.
public protocol BatchPasswordPrompter: Sendable {
    @MainActor
    func promptPassword(for archiveURL: URL, errorMessage: String?) async -> String?
}

/// Narrow lifecycle adapter for reporting active background batch operations to idle-quit coordination.
public protocol BatchActivityObserver: Sendable {
    @MainActor
    func beginActivity()

    @MainActor
    func endActivity()
}

/// Per-item execution context passed to `BatchOperationRunner` item closures.
@MainActor
public struct BatchItemContext {
    private let runner: BatchOperationRunner

    init(runner: BatchOperationRunner) {
        self.runner = runner
    }

    /// Starts a fresh progress attempt with a new token, resetting elapsed pause clock and throughput estimator.
    /// Stale callbacks from previous attempts (for example after a wrong-password retry) are ignored.
    public func beginAttempt(expectedBytes: UInt64) -> @Sendable (OperationProgress) -> Void {
        runner.beginAttempt(expectedBytes: expectedBytes)
    }

    /// Runs an Archive operation with password-required and wrong-password retry handling.
    /// Returns `nil` when the user cancels the password prompt.
    public func withPasswordRetry<T>(
        archiveURL: URL,
        prompter: any BatchPasswordPrompter,
        wrongPasswordMessage: String = "Incorrect password. Please try again.",
        operation: (_ password: String?) async throws -> T
    ) async throws -> T? {
        var passwordError: String?
        var enteredPassword: String?

        while true {
            try Task.checkCancellation()
            do {
                return try await operation(enteredPassword)
            } catch ArchiveEngineError.passwordRequired {
                try Task.checkCancellation()
                let supplied = await prompter.promptPassword(for: archiveURL, errorMessage: passwordError)
                try Task.checkCancellation()
                guard let supplied else { return nil }
                enteredPassword = supplied
                passwordError = nil
            } catch ArchiveEngineError.wrongPassword {
                try Task.checkCancellation()
                passwordError = wrongPasswordMessage
                let supplied = await prompter.promptPassword(for: archiveURL, errorMessage: passwordError)
                try Task.checkCancellation()
                guard let supplied else { return nil }
                enteredPassword = supplied
            }
        }
    }
}

/// Deep batch execution runner shared across standalone Progress HUD operations
/// (Extraction, Compression, Archive Integrity Test, and Archive Conversion).
@MainActor
public final class BatchOperationRunner {
    public let pauseController: OperationPauseController
    public private(set) var snapshot: BatchOperationSnapshot
    public var onSnapshotChange: (@MainActor (BatchOperationSnapshot) -> Void)?

    private let now: @Sendable () -> Date
    private var activeProgressToken = UUID()

    public init(
        pauseController: OperationPauseController = OperationPauseController(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.pauseController = pauseController
        self.now = now
        self.snapshot = BatchOperationSnapshot(startDate: now())
    }

    public func togglePause() {
        let timestamp = now()
        if snapshot.isPaused {
            pauseController.resume(at: timestamp)
            snapshot.isPaused = false
        } else {
            pauseController.pause(at: timestamp)
            snapshot.isPaused = true
        }
        notifySnapshot()
    }

    public func resumeForCancellation() {
        pauseController.resumeAllForCancellation()
        if snapshot.isPaused {
            snapshot.isPaused = false
            notifySnapshot()
        }
    }

    public func run<Item: Sendable, Output: Sendable>(
        items: [Item],
        itemLabel: @escaping @Sendable (Item) -> String,
        activityObserver: (any BatchActivityObserver)? = nil,
        executeItem: @escaping @MainActor (Item, BatchItemContext) async throws -> Output?
    ) async -> BatchOperationOutcome<Output> {
        activityObserver?.beginActivity()
        defer {
            activeProgressToken = UUID()
            pauseController.resumeAllForCancellation()
            if snapshot.isPaused {
                snapshot.isPaused = false
                notifySnapshot()
            }
            activityObserver?.endActivity()
        }

        let initialLabel = items.first.map(itemLabel) ?? ""
        snapshot = BatchOperationSnapshot(
            itemIndex: 0,
            totalItems: items.count,
            currentItemLabel: initialLabel,
            progress: OperationProgress(percentage: 0),
            startDate: now(),
            throughputEstimator: ThroughputEstimator(totalBytes: 0),
            isPaused: false
        )
        notifySnapshot()

        return await OperationPauseController.withController(pauseController) {
            var outputs: [Output] = []
            var currentLabel: String? = initialLabel.isEmpty ? nil : initialLabel
            let context = BatchItemContext(runner: self)

            do {
                for (index, item) in items.enumerated() {
                    try Task.checkCancellation()
                    let label = itemLabel(item)
                    currentLabel = label
                    activeProgressToken = UUID()
                    snapshot.itemIndex = index
                    snapshot.currentItemLabel = label
                    snapshot.progress = OperationProgress(percentage: 0)
                    notifySnapshot()

                    if let output = try await executeItem(item, context) {
                        outputs.append(output)
                    }
                }

                try Task.checkCancellation()
                return .completed(outputs)
            } catch is CancellationError {
                return .cancelled
            } catch {
                if Task.isCancelled {
                    return .cancelled
                }
                return .failed(itemLabel: currentLabel, error: error)
            }
        }
    }

    fileprivate func beginAttempt(expectedBytes: UInt64) -> @Sendable (OperationProgress) -> Void {
        let token = UUID()
        activeProgressToken = token
        let attemptStart = now()
        pauseController.resetElapsedClock(at: attemptStart)
        snapshot.startDate = attemptStart
        snapshot.progress = OperationProgress(percentage: 0)
        snapshot.throughputEstimator = ThroughputEstimator(totalBytes: expectedBytes)
        notifySnapshot()

        let controller = pauseController
        let nowProvider = now
        return { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.activeProgressToken == token else { return }
                self.snapshot.progress = update
                let elapsed = controller.activeElapsedSeconds(since: self.snapshot.startDate, at: nowProvider())
                self.snapshot.throughputEstimator.update(
                    percentage: update.percentage,
                    elapsedSeconds: elapsed
                )
                self.notifySnapshot()
            }
        }
    }

    private func notifySnapshot() {
        onSnapshotChange?(snapshot)
    }
}
