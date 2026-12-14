# Compress and Quick Compress

Compression lets a user package one or more local files or folders into a single Archive (11 supported formats, optional AES-256 / Header Encryption, optional Split Archive volumes) or Separate Archives Mode via a standalone window or the Unified File Browser.

## Sub-features

- `compress-options-multi` opens the standalone `Create Archive` options window for multiple files without crashing or flashing the main browser.
- `quick-compress-zip` packages a file directly into a `.zip` Archive via a compact progress window and preserves the source file.
- `quick-compress-7z` packages a file directly into a `.7z` Archive via a compact progress window.
- `expanded-formats-and-split` creates `.tar.zst`/`.zst`/`.tar.gz`/Split Archives and round-trips through open and extract.

## How to get to it (user POV)

- Right-click files or folders in Finder → `CrateLoom` → `Compress to "<name>.zip"`, `Compress to "<name>.7z"`, or `Compress with Options…`.
- Select files in Finder → `Services` / `Quick Actions` → `Compress with CrateLoom…`.
- Select local items in CrateLoom's Unified File Browser and click `Compress…` in the toolbar or context menu.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "$RUN_ID"` reports all `OK`.
- `/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.txt` and `beta.txt` exist and no `alpha.zip` exists yet.

- **Open Compress with Options.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "$RUN_ID" --action compress --path "/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.txt" --path "/tmp/crateloom-verify-$RUN_ID/fixtures/beta.txt" --wait 2.0`. The command prints `OK: Tracked CrateLoom ... remained alive` (no `SIGTRAP` layout crash) and the `Create Archive` window appears at `500x580`.
- **Run Quick Compression (.zip).** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "$RUN_ID" --action quick-compress --format zip --path "/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.txt" --wait 2.5`. `/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.zip` is created on disk and `dist/CrateLoom.app/Contents/Helpers/7zz t "/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.zip"` exits `0`.
- **Verify expanded formats & Split/Separate modes.** Run `CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test --package-path Packages/CrateLoomCore --scratch-path /tmp/crateloom-build --disable-sandbox --no-parallel --filter "ExpandedFormatsTests|SplitAndSeparateArchiveTests"`. All format round-trip and split/separate tests pass.
- **Capture proof.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh evidence --run-id "$RUN_ID" --name "compress-and-quick-compress" --check-file "/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.zip"`. The evidence file records `process_state=ALIVE`, window metadata, and `EXISTS .../alpha.zip`.

## Gotchas

- `Quit Automatically When Idle` defaults to enabled (3-second grace period). After `quick-compress` completes and auto-closes its progress window, wait less than 3 seconds before inspecting PID liveness unless another window is open.
- Never use `killall CrateLoom`; always terminate via `verify-crateloom.sh cleanup --run-id "$RUN_ID"`.
