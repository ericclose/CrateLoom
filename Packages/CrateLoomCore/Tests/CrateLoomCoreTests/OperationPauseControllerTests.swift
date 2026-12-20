import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Synchronized Pause & Resume (SIGSTOP/SIGCONT) Tests")
struct OperationPauseControllerTests {

    @Test("Freezes active elapsed time while paused and resumes without inflating elapsed duration")
    func freezesElapsedTimeWhilePaused() {
        let controller = OperationPauseController()
        let t0 = Date(timeIntervalSince1970: 1000)

        #expect(controller.activeElapsedSeconds(since: t0, at: t0.addingTimeInterval(5)) == 5)

        // Pause at t=5s; at t=15s active elapsed must remain frozen at 5s.
        controller.pause(at: t0.addingTimeInterval(5))
        #expect(controller.isPaused)
        #expect(controller.activeElapsedSeconds(since: t0, at: t0.addingTimeInterval(15)) == 5)

        // Resume at t=15s; at t=20s active elapsed must be 10s (5s + 5s), not 20s.
        controller.resume(at: t0.addingTimeInterval(15))
        #expect(!controller.isPaused)
        #expect(controller.activeElapsedSeconds(since: t0, at: t0.addingTimeInterval(20)) == 10)

        // Resetting elapsed clock for next batch item starts clean.
        let tNext = t0.addingTimeInterval(20)
        controller.resetElapsedClock(at: tNext)
        #expect(controller.activeElapsedSeconds(since: tNext, at: tNext.addingTimeInterval(3)) == 3)
    }

    @Test("Pauses (SIGSTOP) and resumes (SIGCONT) a running subprocess cleanly")
    func pausesAndResumesRunningSubprocess() async throws {
        let controller = OperationPauseController()

        let task = Task {
            try await OperationPauseController.withController(controller) {
                try await SevenZipRunner.runStreaming(
                    executableURL: URL(fileURLWithPath: "/bin/sleep"),
                    arguments: ["0.35"],
                    onOutputChunk: nil
                )
            }
        }

        // Wait until the child process is registered.
        let deadline = Date().addingTimeInterval(3)
        while controller.activeProcessCount == 0 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(controller.activeProcessCount == 1)

        controller.pause()
        #expect(controller.isPaused)
        try await Task.sleep(for: .milliseconds(120))
        // Process is still running (suspended), not terminated.
        #expect(controller.activeProcessCount == 1)

        controller.resume()
        #expect(!controller.isPaused)

        let result = try await task.value
        #expect(result.exitCode == 0)
        #expect(controller.activeProcessCount == 0)
    }

    @Test("Cancelling a paused piped operation sends SIGCONT before SIGTERM and terminates cleanly without zombies")
    func cancellingPausedPipedOperationTerminatesCleanly() async throws {
        let controller = OperationPauseController()

        let task = Task {
            try await OperationPauseController.withController(controller) {
                try await SevenZipRunner.runPiped(
                    executableURL: URL(fileURLWithPath: "/bin/sleep"),
                    firstArguments: ["30"],
                    secondExecutableURL: URL(fileURLWithPath: "/bin/sleep"),
                    secondArguments: ["30"]
                )
            }
        }

        let deadline = Date().addingTimeInterval(3)
        while controller.activeProcessCount < 2 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(controller.activeProcessCount == 2)

        // Pause both stages of the pipeline, then cancel.
        controller.pause()
        #expect(controller.isPaused)
        try await Task.sleep(for: .milliseconds(80))

        controller.resumeAllForCancellation()
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected CancellationError when cancelling a paused piped operation")
        } catch is CancellationError {
            // Expected
        }

        #expect(controller.activeProcessCount == 0)
        #expect(!controller.isPaused)
    }
}
