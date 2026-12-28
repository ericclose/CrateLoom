# Settings and Onboarding Wizard

Users configure appearance, language, extraction/compression defaults, Finder & Quick Look system extensions (with interactive SVG setup guides), and Preview Cache in Settings, and walk through the 3-step Onboarding Wizard on first launch.

## Sub-features

- `settings-sections` navigates all five Settings sidebar panes (`General`, `Extraction & Compression`, `Finder Integration`, `Preview Cache`, `About`).
- `settings-appearance-and-language` exposes Light/Dark/Automatic appearance buttons, language picker (`SettingsLanguagePicker`), and Welcome Guide launcher (`SettingsShowWelcomeGuideButton`).
- `settings-extension-guides` opens the SVG setup guide sheets from `SettingsFileProviderHelpButton` and `SettingsQuickLookHelpButton` and toggles external storage support (`SettingsExternalStorageToggle`).
- `settings-preview-cache` exposes `ClearPreviewCacheButton`.
- `onboarding-wizard` progresses through Welcome (`OnboardingGetStartedButton`) → Extensions (`ExtensionSetupGuideOpenSettingsButton`, `OnboardingExternalStorageToggle`, `OnboardingNextButton`) → Personalization (`OnboardingFinishButton`) and lands in `LocalFilesTable`.

## How to get to it (user POV)

- Press `⌘,` or choose `CrateLoom → Settings…` from the macOS menu bar.
- Launch CrateLoom for the first time (or click `Show Welcome Guide…` in `Settings → General`) to open the Onboarding Wizard.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "${RUN_ID}"` prints `DOCTOR OK`.

- **Run Settings journey.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test07_SidebarSettingsAndPreviewCache --run-id "${RUN_ID}"`. Walks all 5 Settings sections, opens and closes both extension SVG guide sheets, verifies `ClearPreviewCacheButton`, and captures `07_settings_general.png`, `07_settings_extraction.png`, `07_settings_finder.png`, `07_settings_finder_svg_guide.png`, `07_settings_cache.png`, and `07_settings_about.png`.
- **Run Onboarding Wizard journey.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test08_OnboardingWizardProgression --run-id "${RUN_ID}"`. Steps through all 3 onboarding screens (`08_onboarding_welcome.png`, `08_onboarding_extensions.png`, `08_onboarding_personalization.png`) and confirms transition to `LocalFilesTable`.

## Gotchas

- Clicking `Open System Settings…` opens macOS System Settings externally; the automated onboarding and guide scenarios verify the button exists without launching System Settings so desktop focus stays inside CrateLoom.
- Changing language in Settings persists to `AppleLanguages` in `com.crateloom.app` `UserDefaults` and takes effect on next launch.
