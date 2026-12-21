import Foundation

/// App-wide appearance selection persisted in UserDefaults.
public enum AppAppearanceMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case automatic
    case light
    case dark

    public var id: String { rawValue }
}

/// Persists and reads the user's `AppAppearanceMode` selection from a `UserDefaults` backing store.
public final class AppAppearanceStore: @unchecked Sendable {
    public static let storageKey = "appAppearanceMode"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var mode: AppAppearanceMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.storageKey),
                  let resolved = AppAppearanceMode(rawValue: rawValue) else {
                return .automatic
            }
            return resolved
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.storageKey)
        }
    }
}
