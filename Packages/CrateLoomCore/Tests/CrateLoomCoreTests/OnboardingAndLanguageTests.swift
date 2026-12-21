import Foundation
import Testing
@testable import CrateLoomCore

@Suite("OnboardingAndLanguage")
struct OnboardingAndLanguageTests {
    @Test("OnboardingStep progresses cleanly forward and backward across all 3 steps")
    func onboardingStepProgression() {
        #expect(OnboardingStep.stepCount == 3)
        #expect(!OnboardingStep.welcome.canGoBack)
        #expect(!OnboardingStep.welcome.isLastStep)
        #expect(OnboardingStep.welcome.previous == nil)
        #expect(OnboardingStep.welcome.next == .extensions)

        #expect(OnboardingStep.extensions.canGoBack)
        #expect(!OnboardingStep.extensions.isLastStep)
        #expect(OnboardingStep.extensions.previous == .welcome)
        #expect(OnboardingStep.extensions.next == .personalization)

        #expect(OnboardingStep.personalization.canGoBack)
        #expect(OnboardingStep.personalization.isLastStep)
        #expect(OnboardingStep.personalization.previous == .extensions)
        #expect(OnboardingStep.personalization.next == nil)
    }

    @Test("OnboardingPreferenceStore defaults to incomplete and persists completion/reset")
    func onboardingCompletionPersistence() {
        let suiteName = "CrateLoomCoreTests.Onboarding.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = OnboardingPreferenceStore(defaults: defaults)
        #expect(!store.hasCompletedOnboarding)
        #expect(store.shouldPresentOnLaunch(isUITesting: false, handledExternalLaunchAction: false))
        #expect(!store.shouldPresentOnLaunch(isUITesting: true, handledExternalLaunchAction: false))
        #expect(!store.shouldPresentOnLaunch(isUITesting: false, handledExternalLaunchAction: true))

        store.markCompleted()
        let reloaded = OnboardingPreferenceStore(defaults: defaults)
        #expect(reloaded.hasCompletedOnboarding)
        #expect(!reloaded.shouldPresentOnLaunch(isUITesting: false, handledExternalLaunchAction: false))

        reloaded.reset()
        #expect(!OnboardingPreferenceStore(defaults: defaults).hasCompletedOnboarding)
    }

    @Test("AppLanguageStore defaults to system, persists explicit locales, and syncs AppleLanguages")
    func appLanguagePersistenceAndAppleLanguagesSync() {
        let suiteName = "CrateLoomCoreTests.AppLanguage.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppLanguageStore(defaults: defaults)
        #expect(store.language == .system)
        #expect(defaults.persistentDomain(forName: suiteName)?[AppLanguageStore.appleLanguagesKey] == nil)

        store.language = .simplifiedChinese
        #expect(AppLanguageStore(defaults: defaults).language == .simplifiedChinese)
        #expect(defaults.stringArray(forKey: AppLanguageStore.appleLanguagesKey) == ["zh-Hans"])

        store.language = .english
        #expect(AppLanguageStore(defaults: defaults).language == .english)
        #expect(defaults.stringArray(forKey: AppLanguageStore.appleLanguagesKey) == ["en"])

        store.language = .system
        #expect(AppLanguageStore(defaults: defaults).language == .system)
        #expect(defaults.persistentDomain(forName: suiteName)?[AppLanguageStore.appleLanguagesKey] == nil)
    }
}
