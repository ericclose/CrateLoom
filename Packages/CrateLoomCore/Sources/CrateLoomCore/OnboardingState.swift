import Foundation

/// Steps of CrateLoom's one-time first-launch Welcome & Setup Onboarding Wizard.
public enum OnboardingStep: Int, CaseIterable, Sendable, Equatable, Identifiable {
    case welcome = 0
    case extensions = 1
    case personalization = 2

    public var id: Int { rawValue }

    public static var stepCount: Int { allCases.count }

    public var canGoBack: Bool {
        self != .welcome
    }

    public var isLastStep: Bool {
        self == .personalization
    }

    public var previous: OnboardingStep? {
        OnboardingStep(rawValue: rawValue - 1)
    }

    public var next: OnboardingStep? {
        OnboardingStep(rawValue: rawValue + 1)
    }
}
