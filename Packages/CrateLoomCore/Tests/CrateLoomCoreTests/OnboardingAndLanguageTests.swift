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
}
