import CrateLoomCore
import Foundation
import SwiftUI

enum AppFormatters {
    @MainActor
    static let byteCount: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    @MainActor
    static func formatBytes(_ byteCount: UInt64) -> String {
        self.byteCount.string(fromByteCount: Int64(clamping: byteCount))
    }
}

enum ElapsedTimeFormatter {
    static func format(from start: Date, to now: Date) -> String {
        let totalSeconds = max(0, Int(now.timeIntervalSince(start)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

/// Renders elapsed time alongside smoothed throughput speed and ETA (e.g. `00:12 · 42.5 MB/s · ~18s left`).
struct ProgressMetricsText: View {
    let startDate: Date
    let percentage: Int
    let estimator: ThroughputEstimator

    var body: some View {
        TimelineView(.periodic(from: startDate, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startDate))
            let elapsedText = ElapsedTimeFormatter.format(from: startDate, to: context.date)
            let estimate = estimator.currentEstimate(percentage: percentage, elapsedSeconds: elapsed)
            let label = estimate.compactSummary.map { "\(elapsedText) · \($0)" } ?? elapsedText
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }
}
