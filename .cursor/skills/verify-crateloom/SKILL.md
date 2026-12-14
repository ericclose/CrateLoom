---
name: verify-crateloom
description: "Verify CrateLoom's native macOS desktop app, standalone Finder handoff windows, Unified File Browser, bundled 7zz/zstd helpers, and embedded Finder/Quick Look extensions by building, launching a PID-tracked instance, driving real crateloom:// actions, capturing evidence, and cleaning up scratch state."
---

# Verify CrateLoom

Drive the real built macOS `dist/CrateLoom.app` bundle the way a user does (direct launch, `crateloom://` Finder handoff URLs, bundled `7zz`/`zstd` helpers, and embedded `.appex` plugins) and capture verifiable evidence before cleaning up.

Read the feature map index at [`features/README.md`](./features/README.md) before driving a feature.

## Isolation constraint

macOS LaunchServices routes `crateloom://` URLs by bundle identifier (`com.crateloom.app`). **Two instances cannot safely share URL handoffs side-by-side.** The helper refuses to launch if another `CrateLoom` process is already running; never double-drive a user's live session.

## Launch

1. Ensure the Release bundle and DMG are freshly built and verified (only required when sources changed since the last build):
   ```bash
   ./scripts/package-dmg.sh
   ```
2. Choose a unique run ID and launch a PID-tracked instance with isolated scratch fixtures (`/tmp/crateloom-verify-<id>/`) and a separate evidence directory (`/tmp/crateloom-evidence-<id>/`):
   ```bash
   RUN_ID="run-$(date +%s)"
   .cursor/skills/verify-crateloom/scripts/verify-crateloom.sh launch --run-id "${RUN_ID}"
   ```
   **Ready signal:** stdout prints `LAUNCHED pid=<pid> scratch=... evidence=...` after the binary stays alive past cold-start initialization and seeded fixtures (`alpha.txt`, `beta.txt`, `nested/readme.md`, `sample.zip`) exist in `/tmp/crateloom-verify-${RUN_ID}/fixtures/`.

## Doctor

Run this read-only check before driving any feature or whenever behavior looks off:

```bash
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh doctor --run-id "${RUN_ID}"
```

It verifies:
- `dist/CrateLoom.app` exists.
- Bundled `Contents/Helpers/7zz` and `Contents/Helpers/zstd` are executable.
- Both `CrateLoomFinderExtension.appex` and `CrateLoomQuickLook.appex` are present and pass `codesign --verify --strict`.
- The exact PID recorded in `/tmp/crateloom-verify-${RUN_ID}/app.pid` is alive and running `dist/CrateLoom.app/Contents/MacOS/CrateLoom`.

## Drive

Drive real user entry points via `verify-crateloom.sh drive` (which dispatches real `crateloom://` handoff URLs through `open -a dist/CrateLoom.app` and verifies the tracked PID stays alive without crashing):

- **Compress with Options (multi-item):**
  ```bash
  .cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "${RUN_ID}" \
    --action compress \
    --path "/tmp/crateloom-verify-${RUN_ID}/fixtures/alpha.txt" \
    --path "/tmp/crateloom-verify-${RUN_ID}/fixtures/beta.txt"
  ```
- **Quick Compression (`.zip` or `.7z`):**
  ```bash
  .cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "${RUN_ID}" \
    --action quick-compress --format zip \
    --path "/tmp/crateloom-verify-${RUN_ID}/fixtures/alpha.txt"
  ```
- **Smart Extraction (`extract-here`) / Forced-Folder (`extract-to-folder`):**
  ```bash
  .cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "${RUN_ID}" \
    --action extract-here \
    --path "/tmp/crateloom-verify-${RUN_ID}/fixtures/sample.zip"
  ```
- **Archive Integrity Test (`test`) / Checksum (`checksum`):**
  ```bash
  .cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "${RUN_ID}" \
    --action checksum --algorithm all \
    --path "/tmp/crateloom-verify-${RUN_ID}/fixtures/alpha.txt" \
    --path "/tmp/crateloom-verify-${RUN_ID}/fixtures/beta.txt"
  ```
- **Core engine & domain seam tests (sandbox-safe):**
  ```bash
  CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test \
    --package-path Packages/CrateLoomCore \
    --scratch-path /tmp/crateloom-build \
    --disable-sandbox --no-parallel
  ```

## Evidence

Capture evidence into `/tmp/crateloom-evidence-${RUN_ID}/` **before** running cleanup:

```bash
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh evidence \
  --run-id "${RUN_ID}" \
  --name "<feature-id>" \
  --check-file "<expected-output-path>"
```

Proof standards:
- Exercise the real `dist/CrateLoom.app` binary and real `crateloom://` URL handoffs (not test-only shortcuts).
- Record both the driven action and the resulting state: live PID, window list/bounds (`CGWindowListCopyWindowInfo`), and filesystem side effects (e.g., created Archive verified with `dist/CrateLoom.app/Contents/Helpers/7zz t <archive>`, or extracted files matching source bytes).
- For bundle/extension claims, include `./scripts/verify-release.sh` output.

## Cleanup

Always tear down ONLY the PID started by this run (never `killall CrateLoom`):

```bash
.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh cleanup --run-id "${RUN_ID}"
```

Cleanup sends `SIGTERM` to `/tmp/crateloom-verify-${RUN_ID}/app.pid`, deletes `/tmp/crateloom-verify-${RUN_ID}/`, and **preserves** `/tmp/crateloom-evidence-${RUN_ID}/`. Confirm evidence files still exist in `/tmp/crateloom-evidence-${RUN_ID}/` after cleanup.

## Helpers

- [`scripts/verify-crateloom.sh`](./scripts/verify-crateloom.sh): executable harness (`launch`, `doctor`, `drive`, `evidence`, `cleanup`).
- [`scripts/package-dmg.sh`](../../../../scripts/package-dmg.sh) and [`scripts/verify-release.sh`](../../../../scripts/verify-release.sh): Release build, ad-hoc/Developer ID signing, DMG packaging, and bundle/extension verification.
