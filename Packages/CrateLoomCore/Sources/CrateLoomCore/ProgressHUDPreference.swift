import Foundation

/// Persists and reads the user's Progress HUD floating behavior (`Keep on Top`) from `UserDefaults`.
public final class ProgressHUDPreferenceStore: @unchecked Sendable {
    public static let keepOnTopStorageKey = "progressHUDKeepOnTop"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var keepOnTop: Bool {
        get {
            defaults.object(forKey: Self.keepOnTopStorageKey) as? Bool ?? true
        }
        set {
            defaults.set(newValue, forKey: Self.keepOnTopStorageKey)
        }
    }
}
