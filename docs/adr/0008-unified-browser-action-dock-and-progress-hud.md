# Unified File Browser with bottom Action Dock, single-card Inspector, and Progress HUD

CrateLoom keeps the **Unified File Browser** as its only primary window. The window uses a compact top bar with an `Icons` and `List` view switcher, edit controls, and search, a bottom floating **Action Dock** for frequent contextual actions, and a single-card **Inspector Pane** with custom vector format badges. Active operations run in a borderless translucent **Progress HUD** with a Keep-on-Top setting. Settings move to a sidebar layout with Light, Dark, and Automatic appearance options, and Quick Look previews share the same Indigo palette. Structural edits still commit immediately as required by ADR-0003.

## Considered options

- **Separate Welcome, Mini, and Archive-only windows.** Rejected because removing local folder navigation breaks the **Unified File Browser** workflow and requires syncing state across multiple window types. *(Note: a one-time first-launch setup onboarding wizard that persists completion and transitions into the Unified File Browser—and is replayable from Settings—is permitted as a non-persistent setup sheet/window.)*
- **Columns view mode alongside Icons and List.** Rejected because SwiftUI column browsers on macOS add layout and keyboard-focus bugs that outweigh their benefit for archive inspection.
- **Draft and Save toolbar workflow.** Rejected because ADR-0003 commits structural edits immediately instead of staging changes behind an explicit Save (`Cmd+S`) command.
- **Keeping all primary actions in the top toolbar and multi-card Inspector.** Rejected because icon-only top bars and repeated Inspector action cards duplicated controls and crowded the window.

## Consequences

- Primary extraction, preview, and compression triggers move from the top toolbar and Inspector cards into the bottom **Action Dock**. The top bar holds only navigation, view switching, edit controls, and search.
- Settings moves from a top `TabView` to a sidebar and grouped-card layout, so `UITests` must update its Settings selectors.
