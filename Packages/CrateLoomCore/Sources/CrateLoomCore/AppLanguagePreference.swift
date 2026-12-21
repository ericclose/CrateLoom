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
