# Archive Conversion

Users batch-convert one or more existing Archives into another container format (`.zip`, `.7z`, `.tar.*`) with configurable compression level and optional encryption, writing collision-safe output Archives and cleaning up temporary staging automatically.

## Sub-features

- `convert-sheet` opens the Archive Conversion configuration window for selected Archives.
- `convert-execute` clicks `ConvertSubmitButton` and writes the converted output Archive to disk without overwriting the source Archive.

## How to get to it (user POV)

- Select one or more Archives in the Unified File Browser (local directory mode) and click `Convert…` (`DockConvertButton`) in the Action Dock.
- Open the Archive Conversion flow from the local file context menu.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "${RUN_ID}"` prints `DOCTOR OK`.

- **Run Archive Conversion journey.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test06_BatchArchiveConversion --run-id "${RUN_ID}"`. The harness launches `CrateLoom.app` with `--uitesting --uitesting-convert <fixtureRoot>/convert-me.zip`.
- **Verify UI and on-disk output.** The scenario captures `06_convert_archive_config.png`, clicks `ConvertSubmitButton`, and asserts `<fixtureRoot>/convert-me (2).zip` is created on disk.
- **Inspect proof artifacts.** Verify `PASS: test06_BatchArchiveConversion` and confirm `build/verification/${RUN_ID}/screenshots/06_convert_archive_config.png` exists.

## Gotchas

- Single-file stream formats (`.zst`, `.gz`, `.bz2`, `.xz`) are intentionally excluded as conversion targets; only multi-entry containers are offered.
- Converting to the same format in the same directory uses collision numbering (`convert-me (2).zip`) so the original Archive is never overwritten.
