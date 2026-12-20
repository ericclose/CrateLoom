import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Idle Quit Coordinator Tests")
@MainActor
struct IdleQuitCoordinatorTests {
    @MainActor
    private final class State {
        var enabled = true
        var visibleWindows = 0
        var activeOperations = 0
        var terminatedCount = 0
    }

    private func waitUntil(
        timeout: TimeInterval = 2.0,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    @Test("Terminates after grace interval when enabled, zero windows visible, and no active operations")
    func terminatesAfterGracePeriodWhenIdle() async throws {
        let state = State()
        let controller = IdleQuitController(
            graceInterval: .milliseconds(50),
            isEnabled: { state.enabled },
            snapshotProvider: {
                IdleActivitySnapshot(
                    visibleWindowCount: state.visibleWindows,
                    activeOperationCount: state.activeOperations
                )
            },
            onTerminate: { state.terminatedCount += 1 }
        )

        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == true)
        #expect(state.terminatedCount == 0)

        try await waitUntil { state.terminatedCount == 1 && !controller.isGraceTimerActive }
        #expect(state.terminatedCount == 1)
        #expect(controller.isGraceTimerActive == false)
    }

    @Test("Cancels pending termination if a new window opens or handoff arrives during grace period")
    func cancelsTerminationDuringGracePeriod() async throws {
        let state = State()
        let controller = IdleQuitController(
            graceInterval: .milliseconds(250),
            isEnabled: { state.enabled },
            snapshotProvider: {
                IdleActivitySnapshot(
                    visibleWindowCount: state.visibleWindows,
                    activeOperationCount: state.activeOperations
                )
            },
            onTerminate: { state.terminatedCount += 1 }
        )

        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == true)

        state.visibleWindows = 1
        controller.cancelPendingTermination()
        #expect(controller.isGraceTimerActive == false)

        try await Task.sleep(for: .milliseconds(300))
        #expect(state.terminatedCount == 0)
    }

    @Test("Does not terminate while background operations remain active")
    func respectsActiveBackgroundOperations() async throws {
        let state = State()
        state.activeOperations = 1
        let controller = IdleQuitController(
            graceInterval: .milliseconds(40),
            isEnabled: { state.enabled },
            snapshotProvider: {
                IdleActivitySnapshot(
                    visibleWindowCount: state.visibleWindows,
                    activeOperationCount: state.activeOperations
                )
            },
            onTerminate: { state.terminatedCount += 1 }
        )

        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == false)

        try await Task.sleep(for: .milliseconds(80))
        #expect(state.terminatedCount == 0)

        // Once the operation completes, evaluating again starts the grace timer and terminates
        state.activeOperations = 0
        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == true)

        try await waitUntil { state.terminatedCount == 1 }
        #expect(state.terminatedCount == 1)
    }

    @Test("Does not terminate and cancels pending timer when preference is disabled")
    func respectsDisabledPreference() async throws {
        let state = State()
        let controller = IdleQuitController(
            graceInterval: .milliseconds(80),
            isEnabled: { state.enabled },
            snapshotProvider: {
                IdleActivitySnapshot(
                    visibleWindowCount: state.visibleWindows,
                    activeOperationCount: state.activeOperations
                )
            },
            onTerminate: { state.terminatedCount += 1 }
        )

        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == true)

        state.enabled = false
        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == false)

        try await Task.sleep(for: .milliseconds(120))
        #expect(state.terminatedCount == 0)
    }

    @Test("Re-validates idle state after grace interval even without an explicit cancel call")
    func revalidatesAfterGracePeriodWithoutExplicitCancel() async throws {
        let state = State()
        let controller = IdleQuitController(
            graceInterval: .milliseconds(200),
            isEnabled: { state.enabled },
            snapshotProvider: {
                IdleActivitySnapshot(
                    visibleWindowCount: state.visibleWindows,
                    activeOperationCount: state.activeOperations
                )
            },
            onTerminate: { state.terminatedCount += 1 }
        )

        controller.evaluateIdleState()
        #expect(controller.isGraceTimerActive == true)

        // Mutate state immediately without calling cancelPendingTermination() so the timer
        // must re-validate the snapshot when the grace period elapses.
        state.visibleWindows = 1

        try await waitUntil { !controller.isGraceTimerActive }
        #expect(state.terminatedCount == 0)
        #expect(controller.isGraceTimerActive == false)
    }
}
