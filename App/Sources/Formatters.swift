import Foundation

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
