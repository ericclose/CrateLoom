---
name: verify-crateloom
description: "Verify CrateLoom macOS desktop app behavior end-to-end by building the app, checking readiness, driving real XCUITest user journeys, and capturing PNG + xcresult + filesystem evidence. Use when proving UI changes, reproducing desktop regressions, or validating releases on macOS."
---

# Verify CrateLoom

Drive the real `CrateLoom.app` macOS desktop UI (SwiftUI + AppKit, embedded Finder Sync & Quick Look extensions) through its `XCUITest` harness (`CrateLoomUITests/CrateLoomE2ETests`) and capture durable visual + filesystem proof.

Read [`features/README.md`](features/README.md) first to pick the exact feature journey to verify.

## Isolation

macOS UI automation drives the active desktop window session (keyboard focus, clicks, `com.crateloom.app` `UserDefaults`). **Do not run two `verify-crateloom` desktop drives concurrently.** If another `CrateLoom` verification run is active, wait for it to finish rather than double-driving the desktop. Each run isolates its Xcode DerivedData under `/tmp/crateloom-verify-<run-id>-dd` and its proof artifacts under `build/verification/<run-id>/`.

## Launch

Build `CrateLoom.app` (including bundled `7zz` and `zstd` helpers and embedded `CrateLoomFinderExtension.appex` + `CrateLoomQuickLook.appex`) and the `CrateLoomUITests` runner once per run ID:

```bash
export RUN_ID="verify-$(date +%Y%m%d-%H%M%S)"
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh build --run-id "${RUN_ID}"
```

Ready means:
- `build` exits `0` and prints `READY: ...CrateLoom.app`.
- `CrateLoom.app/Contents/Helpers/7zz`, `CrateLoom.app/Contents/Helpers/zstd`, `Contents/PlugIns/CrateLoomFinderExtension.appex`, and `Contents/PlugIns/CrateLoomQuickLook.appex` all exist in the built bundle.
- Because `CrateLoom.app` is a desktop app (not a long-lived server), each `drive` command launches a fresh `CrateLoom.app` instance via `XCTest` with `--uitesting` flags against a fresh temporary fixture directory and terminates it when the scenario finishes.

## Doctor

Run this read-only preflight check before driving or whenever a run behaves unexpectedly:

```bash
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh doctor --run-id "${RUN_ID}"
```

`doctor` verifies without modifying state:
1. Host is macOS `arm64` with `xcodebuild`, `xcodegen`, `xcrun`, and a `7zz` binary available.
2. The built `CrateLoom.app` and `CrateLoomUITests-Runner.app` exist in `/tmp/crateloom-verify-${RUN_ID}-dd`.
3. Both bundled helpers (`7zz`, `zstd`) and both app extensions (`CrateLoomFinderExtension.appex`, `CrateLoomQuickLook.appex`) are present and executable inside `CrateLoom.app`.
4. No conflicting `verify-crateloom` lock file is held by another run.

## Drive

Run any mapped scenario from `CrateLoomUITests/CrateLoomE2ETests` using the built bundle (no rebuild):

```bash
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive <scenario> --run-id "${RUN_ID}"
```

Available scenarios (list via `verify-crateloom.sh list`):
- `test01_LocalBrowsingAndSidebarBookmarks`
- `test02_CompressionOptionsAndExclusionRules`
- `test03_ArchiveBrowsingSearchAndInspectorPane`
- `test04_SpacebarQuickLookAndBinaryQuickInfoCard`
- `test05_EncryptedArchiveUnlock`
- `test06_BatchArchiveConversion`
- `test07_SidebarSettingsAndPreviewCache`
- `test08_OnboardingWizardProgression`

Stable accessibility handles (defined in `App/Sources/AccessibilityIdentifiers.swift`):
- Browser: `LocalFilesTable`, `LocalFilesGrid`, `ArchiveEntriesTable`, `ArchiveEntriesGrid`, `BrowserViewModeSwitcher`, `SidebarList`, `InspectorPane`
- Action Dock & HUD: `ActionDock`, `DockCompressButton`, `DockExtractAllButton`, `DockExtractSelectedButton`, `DockPreviewButton`, `DockTestButton`, `ProgressHUD`, `ProgressHUDCancelButton`
- Sheets: `CompressSubmitButton`, `ConvertSubmitButton`, `ExclusionRulesToggle`, `ExtensionSetupGuideOpenSettingsButton`, `ExtensionSetupGuideDoneButton`
- Settings & Onboarding: `SettingsSectionGeneral`, `SettingsSectionExtraction`, `SettingsSectionFinder`, `SettingsSectionPreviewCache`, `SettingsSectionAbout`, `SettingsAppearanceLight`, `SettingsAppearanceDark`, `SettingsAppearanceAutomatic`, `SettingsLanguagePicker`, `SettingsFileProviderHelpButton`, `SettingsQuickLookHelpButton`, `SettingsExternalStorageToggle`, `ClearPreviewCacheButton`, `OnboardingGetStartedButton`, `OnboardingNextButton`, `OnboardingFinishButton`, `OnboardingExternalStorageToggle`

For non-UI core logic verification alongside desktop proof, run:

```bash
swift test --package-path Packages/CrateLoomCore --no-parallel
```

## Evidence

Proof artifacts are written to `build/verification/${RUN_ID}/` and **survive cleanup**:
- `build/verification/${RUN_ID}/build.log` — full `build-for-testing` output.
- `build/verification/${RUN_ID}/<scenario>.log` — full `test-without-building` transcript and exit status.
- `build/verification/${RUN_ID}/<scenario>.xcresult` — Xcode result bundle with full UI test timeline and attachments.
- `build/verification/${RUN_ID}/screenshots/*.png` — direct PNG screenshots captured before/after actions (plus exported `.xcresult` attachments under `screenshots/<scenario>/`).

Proof standards:
- Drive real user controls (`AccessibilityID` buttons, tables, keyboard shortcuts like `Space` / `⌥⌘I` / `Return`), never internal test-only state setters.
- Capture both the action state (e.g., open sheet / password prompt / expanded rules) and the resulting state (e.g., unlocked table / created archive / navigated browser).
- Verify filesystem side effects (for example, `CompressMe.zip` or `convert-me (2).zip` actually written on disk) in addition to visible UI state.
- `--uitesting` launch flags only select the initial window/fixture directory and suppress the first-launch wizard unless `--uitesting-onboarding` is passed; all compression, extraction, encryption, and UI rendering run through the real production code paths and bundled `7zz`/`zstd` helpers.

## Cleanup

Tear down scratch state (DerivedData, lock file, and any PIDs started by this run) **without deleting `build/verification/${RUN_ID}/`**:

```bash
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh cleanup --run-id "${RUN_ID}"
```

Rules:
- Never kill by process name (`killall CrateLoom` is forbidden); `cleanup` only terminates PIDs recorded by this run.
- Always run `cleanup` even after a failed `build` or `drive` attempt so `/tmp/crateloom-verify-${RUN_ID}-dd` and locks are not left behind.
- After `cleanup`, verify `ls -la build/verification/${RUN_ID}/screenshots/` still contains the captured proof PNGs.

## Helpers

- [`.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh`](scripts/verify-crateloom.sh) — executable driver supporting `build`, `doctor`, `list`, `drive <scenario>`, and `cleanup`. All invocations are shown in the sections above.
