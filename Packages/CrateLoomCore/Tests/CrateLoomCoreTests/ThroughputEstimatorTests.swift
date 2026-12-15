import Foundation
import Testing
@testable import CrateLoomCore

@Suite("Throughput & ETA Estimator Tests")
struct ThroughputEstimatorTests {
    @Test("Computes smoothed speed and remaining ETA across a normal progress sequence")
    func computesNormalProgressSequence() {
        var estimator = ThroughputEstimator(totalBytes: 100_000_000) // 100 MB

        // Too early (< 0.5s) -> empty
        #expect(estimator.update(percentage: 10, elapsedSeconds: 0.2) == .empty)

        // 20% at 2.0s -> 20 MB / 2s = 10.0 MB/s, 80 MB left -> 8s left
        let at20 = estimator.update(percentage: 20, elapsedSeconds: 2.0)
        #expect(at20.formattedSpeed == "10.0 MB/s")
        #expect(at20.formattedETA == "~8s left")
        #expect(at20.compactSummary == "10.0 MB/s · ~8s left")
        #expect((at20.remainingSeconds ?? -1) >= 7.9 && (at20.remainingSeconds ?? 99) <= 8.1)

        // 50% at 5.0s -> steady 10.0 MB/s, 50 MB left -> 5s left
        let at50 = estimator.update(percentage: 50, elapsedSeconds: 5.0)
        #expect(at50.formattedSpeed == "10.0 MB/s")
        #expect(at50.formattedETA == "~5s left")

        // 100% at 10.0s -> speed preserved, ETA cleared, remainingSeconds == 0
        let at100 = estimator.update(percentage: 100, elapsedSeconds: 10.0)
        #expect(at100.formattedSpeed == "10.0 MB/s")
        #expect(at100.remainingSeconds == 0)
        #expect(at100.formattedETA == nil)
    }

    @Test("Handles zero-byte, 0%, negative, NaN, and infinite inputs without invalid numbers")
    func handlesZeroByteAndInvalidInputs() {
        var zeroEstimator = ThroughputEstimator(totalBytes: 0)
        #expect(zeroEstimator.update(percentage: 50, elapsedSeconds: 5.0) == .empty)
        #expect(zeroEstimator.currentEstimate(percentage: 50, elapsedSeconds: 5.0) == .empty)

        var normalEstimator = ThroughputEstimator(totalBytes: 50_000_000)
        #expect(normalEstimator.update(percentage: 0, elapsedSeconds: 3.0) == .empty)
        #expect(normalEstimator.update(percentage: -10, elapsedSeconds: 3.0) == .empty)
        #expect(normalEstimator.update(percentage: 50, elapsedSeconds: -1.0) == .empty)
        #expect(normalEstimator.update(percentage: 50, elapsedSeconds: .nan) == .empty)
        #expect(normalEstimator.update(percentage: 50, elapsedSeconds: .infinity) == .empty)
        #expect(normalEstimator.currentEstimate(percentage: 50, elapsedSeconds: .nan) == .empty)
    }

    @Test("Decays speed cleanly when progress stalls without producing NaN or negative ETA")
    func handlesStalledProgressCleanly() throws {
        var estimator = ThroughputEstimator(totalBytes: 100_000_000) // 100 MB

        let initial = estimator.update(percentage: 25, elapsedSeconds: 2.5) // 10 MB/s, ~8s left
        let initialSpeed = try #require(initial.bytesPerSecond)
        let initialETA = try #require(initial.remainingSeconds)

        // Progress stalls at 25% while elapsed time climbs to 10s
        let stalled = estimator.update(percentage: 25, elapsedSeconds: 10.0)
        let stalledSpeed = try #require(stalled.bytesPerSecond)
        let stalledETA = try #require(stalled.remainingSeconds)
        #expect(stalledSpeed.isFinite && stalledSpeed > 0)
        #expect(stalledSpeed < initialSpeed)
        #expect(stalledETA.isFinite && stalledETA > initialETA)

        // Non-mutating TimelineView tick further into the stall (25s) also decays cleanly
        let ticked = estimator.currentEstimate(percentage: 25, elapsedSeconds: 25.0)
        let tickedSpeed = try #require(ticked.bytesPerSecond)
        let tickedETA = try #require(ticked.remainingSeconds)
        #expect(tickedSpeed < stalledSpeed)
        #expect(tickedETA > stalledETA)
    }

    @Test("Formats speed units, remaining times, and sums directory byte sizes skipping symlinks")
    func formatsUnitsAndComputesTotalByteSize() throws {
        #expect(ThroughputEstimator.formatSpeed(512) == "512 B/s")
        #expect(ThroughputEstimator.formatSpeed(42_500) == "42 KB/s" || ThroughputEstimator.formatSpeed(42_500) == "43 KB/s")
        #expect(ThroughputEstimator.formatSpeed(15_400_000) == "15.4 MB/s")
        #expect(ThroughputEstimator.formatSpeed(1_250_000_000) == "1.25 GB/s")
        #expect(ThroughputEstimator.formatSpeed(0) == nil)
        #expect(ThroughputEstimator.formatSpeed(.nan) == nil)

        #expect(ThroughputEstimator.formatRemainingTime(0.4) == "~1s left")
        #expect(ThroughputEstimator.formatRemainingTime(45) == "~45s left")
        #expect(ThroughputEstimator.formatRemainingTime(135) == "~2m 15s left")
        #expect(ThroughputEstimator.formatRemainingTime(3900) == "~1h 5m left")
        #expect(ThroughputEstimator.formatRemainingTime(ThroughputEstimator.maximumDisplayableETASeconds + 10) == nil)

        let tempDir = try TestSupport.makeTempDir(prefix: "CrateLoom-ByteSize")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let subDir = tempDir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let fileA = tempDir.appendingPathComponent("a.bin")
        let fileB = subDir.appendingPathComponent("b.bin")
        try Data(repeating: 1, count: 1200).write(to: fileA)
        try Data(repeating: 2, count: 800).write(to: fileB)
        try FileManager.default.createSymbolicLink(
            at: subDir.appendingPathComponent("loop-link"),
            withDestinationURL: tempDir
        )

        #expect(ThroughputEstimator.totalByteSize(of: [tempDir]) == 2000)
    }
}
