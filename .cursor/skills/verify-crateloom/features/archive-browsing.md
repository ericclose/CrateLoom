# Archive browsing, Inspector, Preview Guard, and Encryption

Users open an Archive in the Unified File Browser, switch between List and Icons views, inspect metadata in the collapsible Inspector Pane, search recursively across Entries, trigger Spacebar Quick Look (with zero-extraction Quick Info Card protection for binary images), and unlock Header-Encrypted `.7z` Archives.

## Sub-features

- `archive-list-and-grid` renders Entries in `ArchiveEntriesTable` and `ArchiveEntriesGrid` with `DockExtractAllButton`.
- `archive-inspector` toggles the trailing `InspectorPane` via `⌥⌘I`.
- `archive-search` filters Entries recursively via the toolbar search field.
- `binary-preview-guard` intercepts `Space` on `.img` Entries and shows the zero-extraction Quick Info Card instead of extracting gigabytes of binary data.
- `encrypted-unlock` prompts for a password on Header-Encrypted `.7z` Archives and reveals Entries after entering the valid password.

## How to get to it (user POV)

- Double-click an Archive in the Unified File Browser or Finder (`Open with CrateLoom`).
- Choose an Archive from `Recent Archives` in the sidebar or `File → Open…` (`⌘O`).
- Press `⌥⌘I` to toggle the Inspector Pane, `⌘F` to focus search, and `Space` to preview the selected Entry.

## Driving it with verify-crateloom

Preconditions:

- `verify-crateloom.sh doctor --run-id "${RUN_ID}"` prints `DOCTOR OK`.
- Host `7zz` is available for generating encrypted `.7z` fixtures.

- **Run Archive browsing, Inspector, and search.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test03_ArchiveBrowsingSearchAndInspectorPane --run-id "${RUN_ID}"`. Confirms `ArchiveEntriesTable`, `DockExtractAllButton`, `ArchiveEntriesGrid`, `InspectorPane` (`⌥⌘I`), and search filtering for `readme`, producing `03_archive_browsing.png`, `03_archive_icons_grid.png`, `03_archive_inspector_pane.png`, and `03_archive_search.png`.
- **Run binary preview guard.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test04_SpacebarQuickLookAndBinaryQuickInfoCard --run-id "${RUN_ID}"`. Selects `firmware.img`, presses `Space`, and captures `04_binary_quick_info_card.png` before dismissing `Done`.
- **Run encrypted `.7z` unlock.** Execute `.cursor/skills/verify-crateloom/scripts/verify-crateloom.sh drive test05_EncryptedArchiveUnlock --run-id "${RUN_ID}"`. Opens a Header-Encrypted `vault.7z`, captures `05_encrypted_password_prompt.png`, submits `TestPass123`, and verifies `secret.txt` appears in `ArchiveEntriesTable` (`05_encrypted_unlocked.png`).

## Gotchas

- Quick Look Finder extension (`Space` in Finder) runs inside macOS `QuickLookUIService` and is verified separately via `swift test --package-path Packages/CrateLoomCore --no-parallel --filter ArchiveQuickLookSummaryTests`.
- If `04_binary_quick_info_card.png` shows the main table instead of the Quick Info sheet, check that the window had keyboard focus before `Space` was sent.
