# Local browsing and Sidebar Bookmarks

The Unified File Browser opens directly on a local folder, lets users switch between List and Icons views, activates contextual actions in the bottom Action Dock when selecting files, and pins or unpins local folders as Sidebar Bookmarks.

## Sub-features

- `local-list` renders local folders and files inside `LocalFilesTable`.
- `local-action-dock` reveals `DockCompressButton` in the floating Action Dock when a local file is selected.
- `local-view-modes` switches between `LocalFilesGrid` (Icons View) and `LocalFilesTable` (List View).
- `sidebar-bookmarks` pins a folder via right-click `Pin to Sidebar` and removes it via `Unpin from Sidebar`.

## How to get to it (user POV)

- Launch CrateLoom directly (opens the Unified File Browser on Home or the last browsed local directory).
- Click a built-in Location (`Home`, `Desktop`, `Downloads`, `Documents`) or pinned Sidebar Bookmark in the sidebar.
- Press `⇧⌘G` (Go to Folder) to jump to any local path.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "${RUN_ID}"` prints `DOCTOR OK`.
- No other desktop verification run holds `/tmp/crateloom-verify.lock`.

- **Run local browsing journey.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test01_LocalBrowsingAndSidebarBookmarks --run-id "${RUN_ID}"`. The harness launches `CrateLoom.app` with `--uitesting --uitesting-dir <fixtureRoot>` containing `PinnedFolder`, `readme.txt`, and `sample.zip`.
- **Verify Action Dock & view switching.** The scenario clicks `readme.txt` and asserts `DockCompressButton` appears, toggles `Icons View` (`LocalFilesGrid`) and back to `List View` (`LocalFilesTable`), and pins/unpins `PinnedFolder` via the context menu.
- **Inspect proof artifacts.** Verify `PASS: test01_LocalBrowsingAndSidebarBookmarks` and confirm `build/verification/${RUN_ID}/screenshots/` contains `01_local_browsing.png`, `01_local_action_dock.png`, `01_local_icons_grid.png`, and `01_sidebar_bookmark_pinned.png`.

## Gotchas

- `Pin to Sidebar` writes to `com.crateloom.app` `UserDefaults`; the test unpins `PinnedFolder` before finishing, so if the test aborts mid-run, clean up any leftover bookmark.
- Desktop focus steals can dismiss the right-click context menu; do not interact with the mouse or keyboard while the scenario runs.
