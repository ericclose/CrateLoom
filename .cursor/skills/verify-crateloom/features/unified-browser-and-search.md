# Unified File Browser and Search

The Unified File Browser replaces the empty launch screen with a NanaZip-inspired macOS workspace starting in `~` (Home), letting users browse local directories, drill seamlessly into Archives as folders, step up across the Archive boundary (`⌘↑`), and search recursively inside Archives or filter local folders (`⌘F`).

## Sub-features

- `home-startup` initializes every new main window at `~` with `Home`, `Desktop`, `Downloads`, `Documents`, and `Recent Archives` sidebar shortcuts.
- `open-archive-handoff` opens an Archive via `crateloom://open` in the main browser window and records it in `Recent Archives`.
- `recursive-archive-search` searches all nested Entries by filename and relative path (`⌘F`) and restores the previous folder on clear.
- `local-folder-filter` filters only the current local directory's direct children instantaneously.

## How to get to it (user POV)

- Open CrateLoom directly from Applications, Spotlight, or Dock (always starts at `~`).
- Press `⌘N` for a new browser window or `⌘O` to choose an Archive.
- Double-click local folders or Archives in the table; press `⌘↑` or click breadcrumbs to step up; press `⌘F` to focus the toolbar search field.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "$RUN_ID"` reports all `OK`.
- `/tmp/crateloom-verify-$RUN_ID/fixtures/sample.zip` exists.

- **Verify initial Home window.** Immediately after `launch`, run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh evidence --run-id "$RUN_ID" --name "browser-home"`. A main window titled `Home` (`~1000x620`) is present.
- **Open Archive in browser.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive --run-id "$RUN_ID" --action open --path "/tmp/crateloom-verify-$RUN_ID/fixtures/sample.zip" --wait 1.5`. The main browser window transitions to `sample.zip` and stays alive.
- **Verify navigation & search seams.** Run `CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test --package-path Packages/CrateLoomCore --scratch-path /tmp/crateloom-build --disable-sandbox --no-parallel --filter "UnifiedBrowserNavigationTests|BrowserSearchTests"`. All navigation, breadcrumb, symlink/package, recursive Archive search, and local filter tests pass.
- **Capture proof.** Run `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh evidence --run-id "$RUN_ID" --name "browser-archive-open"`. Evidence records `process_state=ALIVE` and the open `sample.zip` window.

## Gotchas

- Every new main window intentionally starts at `~` (last visited local directory is never persisted).
- Do not double-click an Archive expecting auto-extraction; CrateLoom always opens Archives in the browser and preserves source files.
