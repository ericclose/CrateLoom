import Foundation

/// App-wide appearance selection persisted in UserDefaults.
public enum AppAppearanceMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case automatic
    case light
    case dark

    public var id: String { rawValue }
}
