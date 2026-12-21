import Foundation

/// Single source of truth for CrateLoom's persisted user preferences, canonical defaults,
/// `AppleLanguages` synchronization, and Finder Sync host-domain reads.
public final class AppPreferencesStore: @unchecked Sendable {
    public enum Key {
        public static let autoWritebackEnabled = "autoWritebackEnabled"
        public static let quitWhenIdleEnabled = "quitWhenIdleEnabled"
        public static let moveSourceToTrashAfterExtraction = "moveSourceToTrashAfterExtraction"
        public static let revealOutputInFinder = "revealOutputInFinder"
        public static let appearanceMode = "appAppearanceMode"
        public static let browserViewMode = "browserViewMode"
        public static let progressHUDKeepOnTop = "progressHUDKeepOnTop"
        public static let finderContextMenusOnExternalStorage = "finderContextMenusOnExternalStorage"
        public static let hasDismissedFinderOnboarding = "hasDismissedFinderOnboarding"
        public static let hasCompletedOnboarding = "hasCompletedOnboarding"
        public static let appLanguage = "appLanguagePreference"
        public static let appleLanguages = "AppleLanguages"
    }

    public enum Defaults {
        public static let autoWritebackEnabled = false
        public static let quitWhenIdleEnabled = true
        public static let moveSourceToTrashAfterExtraction = false
        public static let revealOutputInFinder = true
        public static let appearanceMode: AppAppearanceMode = .automatic
        public static let browserViewMode: BrowserViewMode = .list
        public static let progressHUDKeepOnTop = true
        public static let finderContextMenusOnExternalStorage = true
        public static let hasDismissedFinderOnboarding = false
        public static let hasCompletedOnboarding = false
        public static let appLanguage: AppLanguagePreference = .system

        public static var registrationDictionary: [String: Any] {
            [
                Key.autoWritebackEnabled: autoWritebackEnabled,
                Key.quitWhenIdleEnabled: quitWhenIdleEnabled,
                Key.moveSourceToTrashAfterExtraction: moveSourceToTrashAfterExtraction,
                Key.revealOutputInFinder: revealOutputInFinder,
                Key.appearanceMode: appearanceMode.rawValue,
                Key.browserViewMode: browserViewMode.rawValue,
                Key.progressHUDKeepOnTop: progressHUDKeepOnTop,
                Key.finderContextMenusOnExternalStorage: finderContextMenusOnExternalStorage,
                Key.hasDismissedFinderOnboarding: hasDismissedFinderOnboarding,
                Key.hasCompletedOnboarding: hasCompletedOnboarding,
                Key.appLanguage: appLanguage.rawValue,
            ]
        }
    }

    public static let shared = AppPreferencesStore()
    public static let hostAppSuiteName = "com.crateloom.app"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Creates a store reading the host app's preference domain from the sandboxed Finder Sync extension.
    public static func sharedForExtension() -> AppPreferencesStore {
        AppPreferencesStore(defaults: UserDefaults(suiteName: hostAppSuiteName) ?? .standard)
    }

    /// Registers all canonical default values in the backing `UserDefaults` domain.
    public func registerDefaults() {
        defaults.register(defaults: Defaults.registrationDictionary)
    }

    /// Applies deterministic preference overrides for automated UI test launches.
    public func applyUITestingDefaults() {
        quitWhenIdleEnabled = false
        hasDismissedFinderOnboarding = true
        hasCompletedOnboarding = true
        revealOutputInFinder = false
        browserViewMode = .list
    }

    public var autoWritebackEnabled: Bool {
        get { defaults.object(forKey: Key.autoWritebackEnabled) as? Bool ?? Defaults.autoWritebackEnabled }
        set { defaults.set(newValue, forKey: Key.autoWritebackEnabled) }
    }

    public var quitWhenIdleEnabled: Bool {
        get { defaults.object(forKey: Key.quitWhenIdleEnabled) as? Bool ?? Defaults.quitWhenIdleEnabled }
        set { defaults.set(newValue, forKey: Key.quitWhenIdleEnabled) }
    }

    public var moveSourceToTrashAfterExtraction: Bool {
        get {
            defaults.object(forKey: Key.moveSourceToTrashAfterExtraction) as? Bool
                ?? Defaults.moveSourceToTrashAfterExtraction
        }
        set { defaults.set(newValue, forKey: Key.moveSourceToTrashAfterExtraction) }
    }

    public var revealOutputInFinder: Bool {
        get { defaults.object(forKey: Key.revealOutputInFinder) as? Bool ?? Defaults.revealOutputInFinder }
        set { defaults.set(newValue, forKey: Key.revealOutputInFinder) }
    }

    public var appearanceMode: AppAppearanceMode {
        get {
            guard let rawValue = defaults.string(forKey: Key.appearanceMode),
                  let resolved = AppAppearanceMode(rawValue: rawValue) else {
                return Defaults.appearanceMode
            }
            return resolved
        }
        set { defaults.set(newValue.rawValue, forKey: Key.appearanceMode) }
    }

    public var browserViewMode: BrowserViewMode {
        get {
            guard let rawValue = defaults.string(forKey: Key.browserViewMode),
                  let resolved = BrowserViewMode(rawValue: rawValue) else {
                return Defaults.browserViewMode
            }
            return resolved
        }
        set { defaults.set(newValue.rawValue, forKey: Key.browserViewMode) }
    }

    public var progressHUDKeepOnTop: Bool {
        get { defaults.object(forKey: Key.progressHUDKeepOnTop) as? Bool ?? Defaults.progressHUDKeepOnTop }
        set { defaults.set(newValue, forKey: Key.progressHUDKeepOnTop) }
    }

    public var finderContextMenusOnExternalStorage: Bool {
        get {
            defaults.object(forKey: Key.finderContextMenusOnExternalStorage) as? Bool
                ?? Defaults.finderContextMenusOnExternalStorage
        }
        set { defaults.set(newValue, forKey: Key.finderContextMenusOnExternalStorage) }
    }

    public var hasDismissedFinderOnboarding: Bool {
        get {
            defaults.object(forKey: Key.hasDismissedFinderOnboarding) as? Bool
                ?? Defaults.hasDismissedFinderOnboarding
        }
        set { defaults.set(newValue, forKey: Key.hasDismissedFinderOnboarding) }
    }

    public var hasCompletedOnboarding: Bool {
        get { defaults.object(forKey: Key.hasCompletedOnboarding) as? Bool ?? Defaults.hasCompletedOnboarding }
        set { defaults.set(newValue, forKey: Key.hasCompletedOnboarding) }
    }

    public var appLanguage: AppLanguagePreference {
        get {
            guard let rawValue = defaults.string(forKey: Key.appLanguage),
                  let resolved = AppLanguagePreference(rawValue: rawValue) else {
                return Defaults.appLanguage
            }
            return resolved
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.appLanguage)
            if let appleLanguages = newValue.appleLanguagesValue {
                defaults.set(appleLanguages, forKey: Key.appleLanguages)
            } else {
                defaults.removeObject(forKey: Key.appleLanguages)
            }
        }
    }

    public func markOnboardingCompleted() {
        hasCompletedOnboarding = true
    }

    public func resetOnboarding() {
        hasCompletedOnboarding = false
    }

    /// Returns `true` only on a fresh interactive launch when onboarding has not yet been completed,
    /// skipping automated UI tests and direct file-open / Finder handoff launches.
    public func shouldPresentOnboardingOnLaunch(
        isUITesting: Bool,
        handledExternalLaunchAction: Bool
    ) -> Bool {
        !hasCompletedOnboarding && !isUITesting && !handledExternalLaunchAction
    }
}
