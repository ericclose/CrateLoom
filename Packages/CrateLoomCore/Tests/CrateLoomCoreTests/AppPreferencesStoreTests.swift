import Foundation
import Testing
@testable import CrateLoomCore

@Suite("AppPreferencesStore")
struct AppPreferencesStoreTests {
    private func makeIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
        let suiteName = "CrateLoomCoreTests.AppPreferencesStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (suiteName, defaults)
    }

    @Test("Provides canonical defaults when UserDefaults is empty")
    func canonicalDefaultsWhenUnset() {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppPreferencesStore(defaults: defaults)
        #expect(store.autoWritebackEnabled == false)
        #expect(store.quitWhenIdleEnabled == true)
        #expect(store.moveSourceToTrashAfterExtraction == false)
        #expect(store.revealOutputInFinder == true)
        #expect(store.appearanceMode == .automatic)
        #expect(store.browserViewMode == .list)
        #expect(store.progressHUDKeepOnTop == true)
        #expect(store.finderContextMenusOnExternalStorage == true)
        #expect(store.hasDismissedFinderOnboarding == false)
        #expect(store.hasCompletedOnboarding == false)
        #expect(store.appLanguage == .system)
    }

    @Test("registerDefaults populates all canonical defaults in the registration domain")
    func registerDefaultsPopulatesCanonicalValues() {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppPreferencesStore(defaults: defaults)
        store.registerDefaults()

        #expect(defaults.bool(forKey: AppPreferencesStore.Key.autoWritebackEnabled) == false)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.quitWhenIdleEnabled) == true)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.moveSourceToTrashAfterExtraction) == false)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.revealOutputInFinder) == true)
        #expect(defaults.string(forKey: AppPreferencesStore.Key.appearanceMode) == AppAppearanceMode.automatic.rawValue)
        #expect(defaults.string(forKey: AppPreferencesStore.Key.browserViewMode) == BrowserViewMode.list.rawValue)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.progressHUDKeepOnTop) == true)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.finderContextMenusOnExternalStorage) == true)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.hasDismissedFinderOnboarding) == false)
        #expect(defaults.bool(forKey: AppPreferencesStore.Key.hasCompletedOnboarding) == false)
        #expect(defaults.string(forKey: AppPreferencesStore.Key.appLanguage) == AppLanguagePreference.system.rawValue)
    }

    @Test("Persists typed preference updates across store instances and falls back on invalid raw values")
    func typedRoundTripsAndInvalidFallbacks() {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let writer = AppPreferencesStore(defaults: defaults)
        writer.autoWritebackEnabled = true
        writer.quitWhenIdleEnabled = false
        writer.moveSourceToTrashAfterExtraction = true
        writer.revealOutputInFinder = false
        writer.appearanceMode = .dark
        writer.browserViewMode = .icons
        writer.progressHUDKeepOnTop = false
        writer.finderContextMenusOnExternalStorage = false
        writer.hasDismissedFinderOnboarding = true

        let reader = AppPreferencesStore(defaults: defaults)
        #expect(reader.autoWritebackEnabled == true)
        #expect(reader.quitWhenIdleEnabled == false)
        #expect(reader.moveSourceToTrashAfterExtraction == true)
        #expect(reader.revealOutputInFinder == false)
        #expect(reader.appearanceMode == .dark)
        #expect(reader.browserViewMode == .icons)
        #expect(reader.progressHUDKeepOnTop == false)
        #expect(reader.finderContextMenusOnExternalStorage == false)
        #expect(reader.hasDismissedFinderOnboarding == true)

        defaults.set("sepia", forKey: AppPreferencesStore.Key.appearanceMode)
        defaults.set("columns", forKey: AppPreferencesStore.Key.browserViewMode)
        defaults.set("fr", forKey: AppPreferencesStore.Key.appLanguage)

        #expect(reader.appearanceMode == .automatic)
        #expect(reader.browserViewMode == .list)
        #expect(reader.appLanguage == .system)
    }

    @Test("appLanguage atomically synchronizes and clears AppleLanguages")
    func appLanguageSynchronizesAppleLanguages() {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppPreferencesStore(defaults: defaults)
        #expect(store.appLanguage == .system)
        #expect(defaults.persistentDomain(forName: suiteName)?[AppPreferencesStore.Key.appleLanguages] == nil)

        store.appLanguage = .simplifiedChinese
        #expect(AppPreferencesStore(defaults: defaults).appLanguage == .simplifiedChinese)
        #expect(defaults.stringArray(forKey: AppPreferencesStore.Key.appleLanguages) == ["zh-Hans"])

        store.appLanguage = .english
        #expect(AppPreferencesStore(defaults: defaults).appLanguage == .english)
        #expect(defaults.stringArray(forKey: AppPreferencesStore.Key.appleLanguages) == ["en"])

        store.appLanguage = .system
        #expect(AppPreferencesStore(defaults: defaults).appLanguage == .system)
        #expect(defaults.persistentDomain(forName: suiteName)?[AppPreferencesStore.Key.appleLanguages] == nil)
    }

    @Test("Onboarding completion, reset, launch gating, and UI-testing defaults")
    func onboardingAndUITestingDefaults() {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppPreferencesStore(defaults: defaults)
        #expect(!store.hasCompletedOnboarding)
        #expect(store.shouldPresentOnboardingOnLaunch(isUITesting: false, handledExternalLaunchAction: false))
        #expect(!store.shouldPresentOnboardingOnLaunch(isUITesting: true, handledExternalLaunchAction: false))
        #expect(!store.shouldPresentOnboardingOnLaunch(isUITesting: false, handledExternalLaunchAction: true))

        store.markOnboardingCompleted()
        let reloaded = AppPreferencesStore(defaults: defaults)
        #expect(reloaded.hasCompletedOnboarding)
        #expect(!reloaded.shouldPresentOnboardingOnLaunch(isUITesting: false, handledExternalLaunchAction: false))

        reloaded.hasCompletedOnboarding = false
        #expect(!AppPreferencesStore(defaults: defaults).hasCompletedOnboarding)

        reloaded.applyUITestingDefaults()
        #expect(reloaded.quitWhenIdleEnabled == false)
        #expect(reloaded.hasDismissedFinderOnboarding == true)
        #expect(reloaded.hasCompletedOnboarding == true)
        #expect(reloaded.revealOutputInFinder == false)
        #expect(reloaded.browserViewMode == .list)
    }

    @Test("sharedForExtension reads preferences written to the shared host-app suite domain")
    func extensionHostSuiteReads() {
        let suiteName = "CrateLoomCoreTests.HostSuite.\(UUID().uuidString)"
        let hostDefaults = UserDefaults(suiteName: suiteName)!
        defer { hostDefaults.removePersistentDomain(forName: suiteName) }

        let hostStore = AppPreferencesStore(defaults: hostDefaults)
        hostStore.finderContextMenusOnExternalStorage = false

        let extensionReader = AppPreferencesStore.sharedForExtension(suiteName: suiteName)
        #expect(extensionReader.finderContextMenusOnExternalStorage == false)
        #expect(AppPreferencesStore.hostAppSuiteName == "com.crateloom.app")
    }
}
