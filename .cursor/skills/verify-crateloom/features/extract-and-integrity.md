# Extract, Integrity Test, and Checksum

Standalone utility workflows let a user extract Archives (`Smart Extraction` or `Forced-Folder Extraction`), run an `Archive Integrity Test`, or compute `SHA-256`/`SHA-1`/`CRC-32` `Checksums` in compact dedicated windows without opening the main browser.

## Sub-features

- `extract-here-smart` extracts a multi-root Archive into a dedicated folder named after the Archive (and a single-root Archive directly).
- `extract-to-folder` always wraps extracted Entries in a folder named after the Archive.
- `integrity-test-window` tests an Archive without writing files to disk and renders a non-collapsed report window.
- `checksum-window` computes digests for one or more files and renders a non-collapsed scrollable `Checksums` window.

## How to get to it (user POV)

- Right-click an Archive in Finder → `CrateLoom` → `Extract Here`, `Extract to "<name>/"`, `Extract to…`, or `Test Archive Integrity`.
- Right-click any regular file or Archive in Finder → `Checksum` → `SHA-256`, `SHA-1`, `CRC-32`, or `All`.
- Select items in CrateLoom's Unified File Browser and click `Extract`, `Test`, or `Checksum` in the toolbar or context menu.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "$RUN_ID"` reports all `OK`.
- `/tmp/crateloom-verify-$RUN_ID/fixtures/sample.zip` exists (seeded by `launch`).

- **Drive Checksum (All).** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "$RUN_ID" --action checksum --algorithm all --path "/tmp/crateloom-verify-$RUN_ID/fixtures/alpha.txt" --path "/tmp/crateloom-verify-$RUN_ID/fixtures/beta.txt" --wait 2.0`. The `Checksums (All)` window opens with height ≥ 280 and stays alive.
- **Drive Archive Integrity Test.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "$RUN_ID" --action test --path "/tmp/crateloom-verify-$RUN_ID/fixtures/sample.zip" --wait 2.0`. The integrity test window opens and stays alive without extracting files.
- **Drive Smart Extraction (`extract-here`).** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "$RUN_ID" --action extract-here --path "/tmp/crateloom-verify-$RUN_ID/fixtures/sample.zip" --wait 2.5`. `/tmp/crateloom-verify-$RUN_ID/fixtures/sample/alpha.txt` and `sample/nested/readme.md` are extracted cleanly on disk.
- **Capture proof.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh evidence --run-id "$RUN_ID" --name "extract-and-integrity" --check-file "/tmp/crateloom-verify-$RUN_ID/fixtures/sample/alpha.txt"`. Evidence records `EXISTS .../sample/alpha.txt` and non-collapsed window bounds.

## Gotchas

- `sample.zip` has two top-level Entries (`alpha.txt` and `nested/`), so `Smart Extraction` wraps them inside `fixtures/sample/`.
- `checksum` and `test` windows stay open until closed; `extract-here` auto-closes on completion and reveals extracted files in Finder.
