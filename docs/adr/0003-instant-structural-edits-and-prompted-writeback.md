# Instant structural edits with prompted external-edit writeback

Structural edits on an **Editable Archive** (adding, deleting, or renaming **Entries**) commit immediately and atomically to disk rather than buffering behind an explicit Save (`Cmd+S`). Content edits made by external applications happen inside an **Edit Workspace** and surface an in-window prompt to write changes back (with an optional preference for automatic writeback), preventing frequent editor autosaves from repeatedly repacking large archives.

## Considered Options

- **Explicit Save (`NSDocument` / `Cmd+S` staging)**: Rejected because users expect Finder-like immediate feedback for structural archive changes, and batching large binary additions in memory or staging directories adds complexity and risk of lost work.
