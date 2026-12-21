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

/// Persists first-launch onboarding completion state and decides whether to show the wizard on launch.
public final class OnboardingPreferenceStore: @unchecked Sendable {
    public static let hasCompletedOnboardingKey = "hasCompletedOnboarding"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var hasCompletedOnboarding: Bool {
        get {
            defaults.bool(forKey: Self.hasCompletedOnboardingKey)
        }
        set {
            defaults.set(newValue, forKey: Self.hasCompletedOnboardingKey)
        }
    }

    public func markCompleted() {
        hasCompletedOnboarding = true
    }

    public func reset() {
        hasCompletedOnboarding = false
    }

    /// Returns `true` only on a fresh interactive launch when onboarding has not yet been completed,
    /// skipping automated UI tests and direct file-open / Finder handoff launches.
    public func shouldPresentOnLaunch(
        isUITesting: Bool,
        handledExternalLaunchAction: Bool
    ) -> Bool {
        !hasCompletedOnboarding && !isUITesting && !handledExternalLaunchAction
    }
}
