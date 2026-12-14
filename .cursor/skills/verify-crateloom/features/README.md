# CrateLoom verification map

This directory is the maintained source for verifying the user-facing behavior of CrateLoom. Read this index before driving the app, then follow the matching feature file as the recipe.

## Baseline preconditions

- Build the latest Release bundle with `./scripts/package-dmg.sh` when source files changed.
- Ensure no other `CrateLoom` process is running; macOS LaunchServices shares `crateloom://` URL routing by bundle ID.
- Start a PID-tracked run with `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh launch --run-id "$RUN_ID"`.
- Seed fixtures exist at `/tmp/crateloom-verify-$RUN_ID/fixtures/` (`alpha.txt`, `beta.txt`, `nested/readme.md`, `sample.zip`).
- Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh doctor --run-id "$RUN_ID"` and require all checks to report `OK`.
- Never drive an instance that was not started by this verification run.

## Driving conventions

- Start every recipe from the baseline state unless its preconditions say otherwise.
- Drive Finder handoffs through `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive` rather than calling internal Swift methods.
- Verify real filesystem side effects (created Archives, extracted files, byte equality, or `7zz t` integrity checks) alongside window presence and process health.
- Run `evidence` before `cleanup`; `cleanup` deletes `/tmp/crateloom-verify-$RUN_ID/` and preserves `/tmp/crateloom-evidence-$RUN_ID/`.

## Proof and skip reporting

- Capture both the driven action and the resulting state (process liveness, window list/dimensions, and disk side effects).
- Record the feature ID and entry point used in the `--name` argument to `evidence`.
- If a path requires macOS UI permissions not available in a headless session (for example, Screen Recording for pixel screenshots or Finder right-click click-through), report the unmet precondition honestly rather than claiming that entry point was verified through another path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior, followed by exactly four H2 sections in this order:

1. `Sub-features` lists short IDs with one line per behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify-crateloom` starts with `Preconditions:` and pairs each user action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [Compress and Quick Compress](./compress-and-quick-compress.md) covers `Compress with Options…`, `Quick Compression`, multi-format creation, Split Archives, and Separate Archives Mode.
- [Extract, Integrity Test, and Checksum](./extract-and-integrity.md) covers `Extract Here`, `Extract to Folder`, `Archive Integrity Test`, and `Checksum` standalone windows.
- [Unified File Browser and Search](./unified-browser-and-search.md) covers `~` startup, sidebar shortcuts, local-to-Archive drill-down, `⌘↑` step-up, and `⌘F` recursive Archive search / local folder filter.
- [Quick Look and Release Packaging](./quick-look-and-packaging.md) covers `CrateLoomQuickLook.appex`, `CrateLoomFinderExtension.appex`, bundled `7zz`/`zstd`, and DMG release verification.
