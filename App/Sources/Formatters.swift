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

    static func formatRemainingTime(_ seconds: TimeInterval?) -> String? {
        guard let seconds,
              seconds.isFinite,
              seconds >= 0,
              seconds <= ThroughputEstimator.maximumDisplayableETASeconds
        else {
            return nil
        }
        let rounded = Int(seconds.rounded(.up))
        if rounded <= 1 {
            return String(localized: "~1s left")
        }
        if rounded < 60 {
            return String(localized: "~\(rounded)s left")
        }
        let minutes = rounded / 60
        let remSeconds = rounded % 60
        if minutes < 60 {
            return remSeconds == 0
                ? String(localized: "~\(minutes)m left")
                : String(localized: "~\(minutes)m \(remSeconds)s left")
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes == 0
            ? String(localized: "~\(hours)h left")
            : String(localized: "~\(hours)h \(remMinutes)m left")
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
            let localizedETA = estimate.formattedETA != nil
                ? AppFormatters.formatRemainingTime(estimate.remainingSeconds)
                : nil
            let summary: String? = switch (estimate.formattedSpeed, localizedETA) {
            case let (speed?, eta?): "\(speed) · \(eta)"
            case let (speed?, nil): speed
            case let (nil, eta?): eta
            case (nil, nil): nil
            }
            let label = summary.map { "\(elapsedText) · \($0)" } ?? elapsedText
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }
}
