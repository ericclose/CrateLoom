# Compression and Exclusion Rules

Users configure a Compression Request (Archive name, format, compression level, destination, Split Archive, encryption, and Exclusion Rules) and execute compression through the non-blocking Progress HUD to produce an Archive on disk.

## Sub-features

- `compress-sheet` opens the Compression Request window for selected local sources.
- `compress-exclusions` expands the Exclusion Rules disclosure row to expose preset and custom glob controls.
- `compress-execute` clicks `CompressSubmitButton` and writes the resulting `.zip` Archive to the destination directory.

## How to get to it (user POV)

- Select files or folders in the Unified File Browser and click `Compress…` (`DockCompressButton`) in the Action Dock.
- Right-click files in Finder and choose `CrateLoom → Compress with Options…` (Finder Sync) or `Services → Compress with CrateLoom…`.
- Drag local files onto the CrateLoom app icon or Unified File Browser window.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "${RUN_ID}"` prints `DOCTOR OK`.
- Bundled `7zz` and `zstd` helpers exist inside `CrateLoom.app/Contents/Helpers/`.

- **Run compression journey.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test02_CompressionOptionsAndExclusionRules --run-id "${RUN_ID}"`. The harness launches `CrateLoom.app` with `--uitesting --uitesting-compress <fixtureRoot>/CompressMe`.
- **Verify disclosure and on-disk output.** The scenario expands `Exclusion Rules`, clicks `CompressSubmitButton`, and polls until `<fixtureRoot>/CompressMe.zip` exists on disk.
- **Inspect proof artifacts.** Verify `PASS: test02_CompressionOptionsAndExclusionRules` and confirm `build/verification/${RUN_ID}/screenshots/` contains `02_compress_options_initial.png` and `02_compress_exclusion_rules_expanded.png`.

## Gotchas

- Single-file stream formats (`.zst`, `.gz`, `.bz2`, `.xz`) are only available for single regular files (or all regular files in Separate Archives Mode); verify extension preservation across those formats with `swift test --package-path Packages/CrateLoomCore --no-parallel --filter CompressionDraftTests`.
- Finder Sync right-click entry points require System Settings extension approval and cannot be driven directly by `XCUITest`; report them as unverified via Finder if asked specifically for Finder menu proof.
