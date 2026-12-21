import Foundation
import Testing
@testable import CrateLoomCore

@MainActor
private final class FakeActivityObserver: BatchActivityObserver {
    private(set) var begins = 0
    private(set) var ends = 0

    func beginActivity() {
        begins += 1
    }

    func endActivity() {
        ends += 1
    }
}

@MainActor
private final class ScriptedPasswordPrompter: BatchPasswordPrompter {
    private var responses: [String?]
    private(set) var receivedPrompts: [(url: URL, errorMessage: String?)] = []

    init(responses: [String?]) {
        self.responses = responses
    }

    func promptPassword(for archiveURL: URL, errorMessage: String?) async -> String? {
        receivedPrompts.append((archiveURL, errorMessage))
        guard !responses.isEmpty else { return nil }
        return responses.removeFirst()
    }
}

private struct SyntheticBatchError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

@Suite("Batch Operation Runner Tests")
struct BatchOperationRunnerTests {
    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(1),
        _ predicate: () -> Bool
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !predicate() && clock.now < deadline {
            await Task.yield()
        }
    }

    @Test("Gates stale progress tokens across items, resets progress between items, and balances activity observer")
    @MainActor
    func gatesStaleProgressTokensAndBalancesActivity() async {
        let clockBox = Locked(Date(timeIntervalSince1970: 1_000))
        let runner = BatchOperationRunner(now: { clockBox.value })
        let observer = FakeActivityObserver()
        var staleCallback: (@Sendable (OperationProgress) -> Void)?

        let outcome = await runner.run(
            items: ["first.zip", "second.zip"],
            itemLabel: { $0 },
            activityObserver: observer
        ) { item, context in
            if item == "first.zip" {
                let firstProgress = context.beginAttempt(expectedBytes: 1_000_000)
                staleCallback = firstProgress
                clockBox.value = Date(timeIntervalSince1970: 1_002)
                firstProgress(OperationProgress(percentage: 40, currentEntry: "a.txt"))
                await waitUntil { runner.snapshot.progress.percentage == 40 }
                #expect(runner.snapshot.progress.percentage == 40)
                return "done-1"
            } else {
                // Moving to item 2 must reset progress and rotate token before beginAttempt.
                #expect(runner.snapshot.progress.percentage == 0)
                #expect(runner.snapshot.progress.currentEntry == nil)
                staleCallback?(OperationProgress(percentage: 99, currentEntry: "stale.txt"))

                let secondProgress = context.beginAttempt(expectedBytes: 2_000_000)
                staleCallback?(OperationProgress(percentage: 98, currentEntry: "stale-2.txt"))
                clockBox.value = Date(timeIntervalSince1970: 1_005)
                secondProgress(OperationProgress(percentage: 25, currentEntry: "b.txt"))
                await waitUntil { runner.snapshot.progress.percentage == 25 }
                #expect(runner.snapshot.progress.percentage == 25)
                #expect(runner.snapshot.progress.currentEntry == "b.txt")
                return "done-2"
            }
        }

        guard case .completed(let outputs) = outcome else {
            Issue.record("Expected .completed outcome")
            return
        }
        #expect(outputs == ["done-1", "done-2"])
        #expect(observer.begins == 1)
        #expect(observer.ends == 1)
    }

    @Test("Excludes paused duration from active elapsed clock across togglePause pause and resume")
    @MainActor
    func excludesPausedTimeAcrossPauseAndResume() async {
        let clockBox = Locked(Date(timeIntervalSince1970: 2_000))
        let runner = BatchOperationRunner(now: { clockBox.value })

        let outcome = await runner.run(
            items: ["archive.7z"],
            itemLabel: { $0 }
        ) { _, context -> Double? in
            let onProgress = context.beginAttempt(expectedBytes: 10_000_000)

            // 2 seconds of active work
            clockBox.value = Date(timeIntervalSince1970: 2_002)
            runner.togglePause()
            #expect(runner.snapshot.isPaused == true)
            #expect(runner.pauseController.isPaused == true)

            // 10 seconds spent paused
            clockBox.value = Date(timeIntervalSince1970: 2_012)
            runner.togglePause()
            #expect(runner.snapshot.isPaused == false)
            #expect(runner.pauseController.isPaused == false)

            // 3 more seconds of active work -> total active elapsed should be 5s (not 15s)
            clockBox.value = Date(timeIntervalSince1970: 2_015)
            onProgress(OperationProgress(percentage: 50, currentEntry: "payload.bin"))
            await waitUntil { runner.snapshot.progress.percentage == 50 }

            return runner.pauseController.activeElapsedSeconds(
                since: runner.snapshot.startDate,
                at: clockBox.value
            )
        }

        guard case .completed(let elapsedSamples) = outcome, let activeElapsed = elapsedSamples.first else {
            Issue.record("Expected .completed with elapsed sample")
            return
        }
        #expect(abs(activeElapsed - 5.0) < 0.01)
    }

    @Test("Retries passwordRequired and wrongPassword until valid password succeeds")
    @MainActor
    func retriesEncryptedOperationsUntilValidPassword() async {
        let runner = BatchOperationRunner()
        let prompter = ScriptedPasswordPrompter(responses: ["bad-pass", "good-pass"])
        let archiveURL = URL(fileURLWithPath: "/tmp/secret.7z")

        let outcome: BatchOperationOutcome<String> = await runner.run(
            items: [archiveURL],
            itemLabel: { $0.lastPathComponent }
        ) { url, context in
            try await context.withPasswordRetry(
                archiveURL: url,
                prompter: prompter,
                wrongPasswordMessage: "Wrong password!"
            ) { password in
                guard let password else {
                    throw ArchiveEngineError.passwordRequired(url)
                }
                if password != "good-pass" {
                    throw ArchiveEngineError.wrongPassword(url)
                }
                return "unlocked:\(password)"
            }
        }

        guard case .completed(let outputs) = outcome else {
            Issue.record("Expected .completed outcome")
            return
        }
        #expect(outputs == ["unlocked:good-pass"])
        #expect(prompter.receivedPrompts.count == 2)
        #expect(prompter.receivedPrompts[0].errorMessage == nil)
        #expect(prompter.receivedPrompts[1].errorMessage == "Wrong password!")
    }

    @Test("Skips item cleanly when user cancels password prompt")
    @MainActor
    func skipsItemWhenPasswordPromptCancelled() async {
        let runner = BatchOperationRunner()
        let prompter = ScriptedPasswordPrompter(responses: [nil])
        let archiveURL = URL(fileURLWithPath: "/tmp/locked.zip")

        let outcome: BatchOperationOutcome<String> = await runner.run(
            items: [archiveURL],
            itemLabel: { $0.lastPathComponent }
        ) { url, context in
            try await context.withPasswordRetry(archiveURL: url, prompter: prompter) { _ in
                throw ArchiveEngineError.passwordRequired(url)
            }
        }

        guard case .completed(let outputs) = outcome else {
            Issue.record("Expected .completed([]) when password prompt is cancelled")
            return
        }
        #expect(outputs.isEmpty)
        #expect(prompter.receivedPrompts.count == 1)
    }

    @Test("Reports failing item label on error and balances activity observer")
    @MainActor
    func reportsFailingItemLabelAndBalancesActivityOnError() async {
        let runner = BatchOperationRunner()
        let observer = FakeActivityObserver()

        let outcome: BatchOperationOutcome<String> = await runner.run(
            items: ["ok.zip", "corrupt.7z"],
            itemLabel: { $0 },
            activityObserver: observer
        ) { item, _ in
            if item == "corrupt.7z" {
                throw SyntheticBatchError(message: "CRC mismatch")
            }
            return item
        }

        guard case .failed(let label, let error) = outcome else {
            Issue.record("Expected .failed outcome")
            return
        }
        #expect(label == "corrupt.7z")
        #expect((error as? SyntheticBatchError) == SyntheticBatchError(message: "CRC mismatch"))
        #expect(observer.begins == 1)
        #expect(observer.ends == 1)
    }

    @Test("Binds OperationPauseController task-local, resumes on cancellation, and returns .cancelled even if teardown throws non-CancellationError")
    @MainActor
    func bindsPauseControllerAndResumesOnCancellation() async {
        let runner = BatchOperationRunner()
        let observer = FakeActivityObserver()
        var sawBoundController = false
        var enteredContinuation: CheckedContinuation<Void, Never>?

        let entered = Task { @MainActor in
            await withCheckedContinuation { continuation in
                enteredContinuation = continuation
            }
        }

        let task = Task { @MainActor in
            await runner.run(
                items: ["long.7z"],
                itemLabel: { $0 },
                activityObserver: observer
            ) { _, _ -> String? in
                sawBoundController = (OperationPauseController.current === runner.pauseController)
                runner.togglePause()
                #expect(runner.snapshot.isPaused == true)
                #expect(runner.pauseController.isPaused == true)
                enteredContinuation?.resume()
                enteredContinuation = nil
                do {
                    try await Task.sleep(for: .seconds(10))
                } catch {
                    // Simulate subprocess teardown throwing a non-CancellationError after cancel.
                    throw SyntheticBatchError(message: "Process terminated by signal")
                }
                return "never"
            }
        }

        await entered.value
        task.cancel()
        let outcome = await task.value

        guard case .cancelled = outcome else {
            Issue.record("Expected .cancelled outcome when task was cancelled")
            return
        }
        #expect(sawBoundController == true)
        #expect(runner.snapshot.isPaused == false)
        #expect(runner.pauseController.isPaused == false)
        #expect(observer.begins == 1)
        #expect(observer.ends == 1)
    }
}
