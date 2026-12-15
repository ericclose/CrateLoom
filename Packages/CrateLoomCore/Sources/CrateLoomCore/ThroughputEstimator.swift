import Foundation

/// Formatted real-time throughput speed and estimated remaining time for an in-flight archive operation.
public struct ThroughputEstimate: Sendable, Equatable {
    public let bytesPerSecond: Double?
    public let remainingSeconds: TimeInterval?
    public let formattedSpeed: String?
    public let formattedETA: String?

    public static let empty = ThroughputEstimate(
        bytesPerSecond: nil,
        remainingSeconds: nil,
        formattedSpeed: nil,
        formattedETA: nil
    )

    public init(
        bytesPerSecond: Double?,
        remainingSeconds: TimeInterval?,
        formattedSpeed: String?,
        formattedETA: String?
    ) {
        self.bytesPerSecond = bytesPerSecond
        self.remainingSeconds = remainingSeconds
        self.formattedSpeed = formattedSpeed
        self.formattedETA = formattedETA
    }

    /// Compact single-line summary combining speed and ETA (e.g. `"42.5 MB/s · ~18s left"`).
    public var compactSummary: String? {
        switch (formattedSpeed, formattedETA) {
        case let (speed?, eta?):
            return "\(speed) · \(eta)"
        case let (speed?, nil):
            return speed
        case let (nil, eta?):
            return eta
        case (nil, nil):
            return nil
        }
    }
}

/// Pure EWMA-smoothed throughput and ETA estimator for compression, extraction, and Archive Integrity Test progress.
public struct ThroughputEstimator: Sendable, Equatable {
    public static let defaultMinimumElapsedSeconds: TimeInterval = 0.5
    public static let defaultSmoothingAlpha: Double = 0.35
    public static let maximumDisplayableETASeconds: TimeInterval = 7 * 24 * 3600

    public let totalBytes: UInt64
    public let minimumElapsedSeconds: TimeInterval
    public let smoothingAlpha: Double

    private var smoothedBytesPerSecond: Double?
    private var lastSampleElapsed: TimeInterval?
    private var lastSampleBytes: Double?

    public init(
        totalBytes: UInt64,
        minimumElapsedSeconds: TimeInterval = defaultMinimumElapsedSeconds,
        smoothingAlpha: Double = defaultSmoothingAlpha
    ) {
        self.totalBytes = totalBytes
        self.minimumElapsedSeconds = max(0, minimumElapsedSeconds)
        self.smoothingAlpha = min(1, max(0.05, smoothingAlpha))
    }

    /// Records a progress update and returns the updated smoothed throughput and ETA estimate.
    @discardableResult
    public mutating func update(percentage: Int, elapsedSeconds: TimeInterval) -> ThroughputEstimate {
        let clampedPct = max(0, min(100, percentage))
        guard totalBytes > 0,
              elapsedSeconds.isFinite,
              elapsedSeconds >= minimumElapsedSeconds,
              clampedPct > 0
        else {
            return .empty
        }

        let total = Double(totalBytes)
        let processed = total * (Double(clampedPct) / 100.0)
        let avgRate = processed / elapsedSeconds

        let updatedRate: Double
        if let prevElapsed = lastSampleElapsed,
           let prevBytes = lastSampleBytes,
           elapsedSeconds > prevElapsed + 0.2
        {
            let deltaTime = elapsedSeconds - prevElapsed
            let deltaBytes = processed - prevBytes
            if deltaBytes > 0 {
                let instantRate = deltaBytes / deltaTime
                let baseline = smoothedBytesPerSecond ?? avgRate
                updatedRate = smoothingAlpha * instantRate + (1.0 - smoothingAlpha) * baseline
            } else {
                // Progress stalled at the same percentage while time advanced: blend smoothly toward overall average.
                let baseline = smoothedBytesPerSecond ?? avgRate
                updatedRate = min(baseline, avgRate)
            }
        } else {
            updatedRate = smoothedBytesPerSecond ?? avgRate
        }

        guard updatedRate.isFinite, updatedRate > 0 else {
            return .empty
        }

        smoothedBytesPerSecond = updatedRate
        if lastSampleElapsed == nil || elapsedSeconds > (lastSampleElapsed ?? 0) + 0.2 {
            lastSampleElapsed = elapsedSeconds
            lastSampleBytes = processed
        }

        return makeEstimate(rate: updatedRate, processed: processed, total: total, clampedPct: clampedPct)
    }

    /// Non-mutating estimate suitable for periodic SwiftUI `TimelineView` redraws between progress callbacks.
    public func currentEstimate(percentage: Int, elapsedSeconds: TimeInterval) -> ThroughputEstimate {
        let clampedPct = max(0, min(100, percentage))
        guard totalBytes > 0,
              elapsedSeconds.isFinite,
              elapsedSeconds >= minimumElapsedSeconds,
              clampedPct > 0
        else {
            return .empty
        }

        let total = Double(totalBytes)
        let processed = total * (Double(clampedPct) / 100.0)
        let avgRate = processed / elapsedSeconds

        // If time has continued advancing without a new progress sample, cap rate by the overall average
        // so stalled operations reflect decelerating throughput rather than freezing at an optimistic peak.
        let effectiveRate: Double
        if let smoothed = smoothedBytesPerSecond {
            if let lastElapsed = lastSampleElapsed, elapsedSeconds > lastElapsed + 1.5 {
                effectiveRate = min(smoothed, avgRate)
            } else {
                effectiveRate = smoothed
            }
        } else {
            effectiveRate = avgRate
        }

        guard effectiveRate.isFinite, effectiveRate > 0 else {
            return .empty
        }

        return makeEstimate(rate: effectiveRate, processed: processed, total: total, clampedPct: clampedPct)
    }

    private func makeEstimate(
        rate: Double,
        processed: Double,
        total: Double,
        clampedPct: Int
    ) -> ThroughputEstimate {
        let speedString = Self.formatSpeed(rate)
        if clampedPct >= 100 {
            return ThroughputEstimate(
                bytesPerSecond: rate,
                remainingSeconds: 0,
                formattedSpeed: speedString,
                formattedETA: nil
            )
        }

        let remainingBytes = max(0, total - processed)
        let rawETA = remainingBytes / rate
        guard rawETA.isFinite, rawETA >= 0, rawETA <= Self.maximumDisplayableETASeconds else {
            return ThroughputEstimate(
                bytesPerSecond: rate,
                remainingSeconds: nil,
                formattedSpeed: speedString,
                formattedETA: nil
            )
        }

        return ThroughputEstimate(
            bytesPerSecond: rate,
            remainingSeconds: rawETA,
            formattedSpeed: speedString,
            formattedETA: Self.formatRemainingTime(rawETA)
        )
    }

    /// Formats a byte-per-second throughput rate using decimal SI units matching macOS Finder (`B/s`, `KB/s`, `MB/s`, `GB/s`).
    public static func formatSpeed(_ bytesPerSecond: Double) -> String? {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0 else { return nil }
        if bytesPerSecond >= 1_000_000_000 {
            return String(format: "%.2f GB/s", bytesPerSecond / 1_000_000_000)
        }
        if bytesPerSecond >= 1_000_000 {
            return String(format: "%.1f MB/s", bytesPerSecond / 1_000_000)
        }
        if bytesPerSecond >= 1_000 {
            return String(format: "%.0f KB/s", bytesPerSecond / 1_000)
        }
        return String(format: "%.0f B/s", max(1, bytesPerSecond))
    }

    /// Formats remaining seconds into a concise human-readable ETA string (e.g. `"~12s left"`, `"~2m 15s left"`).
    public static func formatRemainingTime(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= 0, seconds <= maximumDisplayableETASeconds else {
            return nil
        }
        let rounded = Int(seconds.rounded(.up))
        if rounded <= 1 {
            return "~1s left"
        }
        if rounded < 60 {
            return "~\(rounded)s left"
        }
        let minutes = rounded / 60
        let remSeconds = rounded % 60
        if minutes < 60 {
            return remSeconds == 0 ? "~\(minutes)m left" : "~\(minutes)m \(remSeconds)s left"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes == 0 ? "~\(hours)h left" : "~\(hours)h \(remMinutes)m left"
    }

    /// Computes total regular-file byte size across local files and directories (skipping symlinks to avoid cycles),
    /// exiting early if the current task is cancelled.
    public static func totalByteSize(of urls: [URL]) -> UInt64 {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        var total: UInt64 = 0

        for url in urls {
            if Task.isCancelled { return total }
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: Array(keys),
                    options: []
                ) {
                    for case let childURL as URL in enumerator {
                        if Task.isCancelled { return total }
                        guard let childValues = try? childURL.resourceValues(forKeys: keys),
                              childValues.isSymbolicLink != true,
                              childValues.isRegularFile == true,
                              let size = childValues.fileSize,
                              size > 0
                        else {
                            continue
                        }
                        let (next, overflow) = total.addingReportingOverflow(UInt64(size))
                        total = overflow ? UInt64.max : next
                    }
                }
            } else if values.isRegularFile == true, let size = values.fileSize, size > 0 {
                let (next, overflow) = total.addingReportingOverflow(UInt64(size))
                total = overflow ? UInt64.max : next
            }
        }

        return total
    }

    /// Asynchronously computes total byte size off the caller's actor while propagating Swift Task cancellation.
    public static func computeTotalByteSize(of urls: [URL]) async -> UInt64 {
        let worker = Task.detached(priority: .utility) {
            totalByteSize(of: urls)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
