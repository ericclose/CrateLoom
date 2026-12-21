import Foundation

/// App-level language override persisted in UserDefaults (`AppleLanguages` + CrateLoom's own key).
public enum AppLanguagePreference: String, CaseIterable, Sendable, Equatable, Identifiable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public var id: String { rawValue }

    /// The `AppleLanguages` array written to `UserDefaults`, or `nil` when following the macOS system language.
    public var appleLanguagesValue: [String]? {
        switch self {
        case .system:
            return nil
        case .english:
            return ["en"]
        case .simplifiedChinese:
            return ["zh-Hans"]
        }
    }
}

/// Persists and synchronizes the user's preferred app language with `UserDefaults` (`AppleLanguages`).
public final class AppLanguageStore: @unchecked Sendable {
    public static let storageKey = "appLanguagePreference"
    public static let appleLanguagesKey = "AppleLanguages"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var language: AppLanguagePreference {
        get {
            guard let rawValue = defaults.string(forKey: Self.storageKey),
                  let resolved = AppLanguagePreference(rawValue: rawValue) else {
                return .system
            }
            return resolved
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.storageKey)
            if let appleLanguages = newValue.appleLanguagesValue {
                defaults.set(appleLanguages, forKey: Self.appleLanguagesKey)
            } else {
                defaults.removeObject(forKey: Self.appleLanguagesKey)
            }
        }
    }
}
