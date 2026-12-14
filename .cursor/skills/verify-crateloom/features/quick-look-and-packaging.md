# Quick Look and Release Packaging

CrateLoom ships a self-contained macOS `.app` and drag-to-Applications `.dmg` bundling `7zz`, `zstd` (plus `@loader_path/` dylibs), `CrateLoomFinderExtension.appex`, and `CrateLoomQuickLook.appex` for instant Spacebar Archive previews in Finder.

## Sub-features

- `quicklook-summary` builds Archive summary statistics and up to 200 Entries (with overflow count), inspects `.zip` completely in-process (sandbox-safe), and renders a locked card for Header Encryption without prompting for a password.
- `bundled-helpers-linkage` verifies `7zz`, `zstd`, `libzstd.1.dylib`, `liblzma.5.dylib`, and `liblz4.1.dylib` execute cleanly with zero `/opt/homebrew` or `/usr/local` linkage.
- `embedded-extensions-signing` verifies `com.crateloom.app.FinderExtension` and `com.crateloom.app.quicklook` carry App Sandbox entitlements and pass strict `codesign --verify`.
- `dmg-packaging` verifies `dist/CrateLoom.dmg` mounts read-only, contains `/Applications` symlink, and passes full bundle verification inside the mounted image.

## How to get to it (user POV)

- Mount `dist/CrateLoom.dmg` and drag `CrateLoom.app` into `/Applications`.
- Select a supported Archive in Finder and press `Space` to preview its summary card and Entries.
- Enable `CrateLoom Finder Extension` in System Settings → Login Items & Extensions → File Providers / Extensions.

## Driving it with verify-crateloom

Preconditions:

- `dist/CrateLoom.app` and `dist/CrateLoom.dmg` have been built via `./scripts/package-dmg.sh`.

- **Run Quick Look core tests.** Run `CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test --package-path Packages/CrateLoomCore --scratch-path /tmp/crateloom-build --disable-sandbox --no-parallel --filter ArchiveQuickLookSummaryTests`. All 5 tests (normal Archive, >200 truncation, Header Encryption, `.appex` helper resolution, and 100% in-process ZIP inspection) pass.
- **Run full release verification.** Run `./scripts/verify-release.sh dist/CrateLoom.app dist/CrateLoom.dmg`. Output ends with `PASS: .../dist/CrateLoom.app` and `PASS: .../dist/CrateLoom.dmg` with exit code `0`.
- **Capture proof.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh doctor --run-id "$RUN_ID"` and redirect `./scripts/verify-release.sh` output into `/tmp/crateloom-evidence-$RUN_ID/release-verification.txt`.

## Gotchas

- `verify-release.sh` mounts `dist/CrateLoom.dmg` via `hdiutil attach`, which requires unsandboxed execution on macOS.
- macOS Finder caches Quick Look and Finder Sync plugins by path via `pluginkit`; after rebuilding, copy `dist/CrateLoom.app` to `/Applications` (or re-register) before testing Spacebar previews interactively in Finder.
