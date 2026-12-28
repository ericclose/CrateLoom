# CrateLoom verification map

This directory is the maintained source for verifying the user-facing behavior of CrateLoom. Read this index before driving the app, then follow the matching feature file as the recipe.

## Baseline preconditions

- Run on macOS 14.0+ (Apple Silicon `arm64`) with Xcode 16+, `xcodegen`, `zstd`, and `7zz` installed.
- Set a unique `RUN_ID` (for example `export RUN_ID="verify-$(date +%Y%m%d-%H%M%S)"`).
- Build the app and UI test runner once: `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh build --run-id "${RUN_ID}"`.
- Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh doctor --run-id "${RUN_ID}"` and require `DOCTOR OK`.
- Never drive two desktop UI scenarios concurrently; `verify-crateloom.sh` enforces `/tmp/crateloom-verify.lock`.

## Driving conventions

- Drive every desktop journey through `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive <scenario> --run-id "${RUN_ID}"`.
- Address UI controls by `AccessibilityID` handles (from `App/Sources/AccessibilityIdentifiers.swift`) and real keyboard shortcuts (`Space`, `Return`, `⌥⌘I`), never raw screen coordinates.
- Always run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh cleanup --run-id "${RUN_ID}"` after finishing or failing a run. Cleanup removes `/tmp/crateloom-verify-${RUN_ID}-dd` and locks while preserving `build/verification/${RUN_ID}/`.

## Proof and skip reporting

- Capture both the action state (sheet/prompt/menu) and the resulting state (updated browser, unlocked Archive, or file written on disk).
- Desktop UI proof includes PNG screenshots in `build/verification/${RUN_ID}/screenshots/`, the `.xcresult` bundle, and the scenario log.
- Mutation proof (compression, conversion, bookmark pinning) verifies the resulting filesystem artifact or persisted state.
- Report any unreachable entry point (such as macOS Finder Sync right-click extension menus requiring System Settings approval) with the exact unmet precondition rather than claiming it was verified through another path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order:

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify-crateloom` starts with `Preconditions:` and uses labeled bullets pairing each action with its exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [Local browsing and Sidebar Bookmarks](./local-browsing.md) covers local directory browsing, List/Icons switching, the floating Action Dock, and pinning Sidebar Bookmarks.
- [Compression and Exclusion Rules](./compression.md) covers the Compression Request sheet, Exclusion Rules disclosure, compression execution, and on-disk Archive verification.
- [Archive browsing, Inspector, Preview Guard, and Encryption](./archive-browsing.md) covers opening Archives, List/Icons views, the Inspector Pane, in-Archive search, binary Quick Info guard, and encrypted `.7z` unlock.
- [Archive Conversion](./archive-conversion.md) covers batch Archive Conversion configuration, execution, and collision-safe output verification.
- [Settings and Onboarding Wizard](./settings-and-onboarding.md) covers all Settings sections, appearance/language controls, extension SVG setup guides, Preview Cache clearing, and first-launch onboarding progression.
