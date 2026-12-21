import Foundation

/// Presentation mode for the Unified File Browser content canvas.
public enum BrowserViewMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case icons
    case list

    public var id: String { rawValue }
}

/// Persists and reads the user's `BrowserViewMode` selection from a `UserDefaults` backing store.
public final class BrowserViewModeStore: @unchecked Sendable {
    public static let storageKey = "browserViewMode"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var mode: BrowserViewMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.storageKey),
                  let resolved = BrowserViewMode(rawValue: rawValue) else {
                return .list
            }
            return resolved
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.storageKey)
        }
    }
}
