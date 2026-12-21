# Unified File Browser with bottom Action Dock, single-card Inspector, and Progress HUD

CrateLoom keeps the **Unified File Browser** as its sole primary window model while adopting a minimal top bar (`Icons` / `List` view switcher, edit triggers, and search), a bottom floating **Action Dock** for high-frequency contextual operations, a single-card **Inspector Pane** with custom vector format badges, a borderless translucent **Progress HUD** (with an optional Keep-on-Top preference), sidebar-based Settings with explicit Light/Dark/Automatic appearance selection, and a matching Quick Look preview layout—all anchored on CrateLoom's Indigo brand palette and preserving ADR-0003's immediate structural edits.

## Considered Options

- **Separate Welcome, Mini, and Archive-only windows**: Rejected because dropping local folder navigation would dilute CrateLoom's **Unified File Browser** identity and add multi-window state management overhead.
- **Columns view mode alongside Icons and List**: Rejected because macOS SwiftUI column browsers add disproportionate layout and keyboard-focus complexity with low payoff for archive inspection.
- **Draft/Save toolbar workflow**: Rejected to preserve ADR-0003's immediate atomic structural edits without introducing an explicit Save (`Cmd+S`) staging state.
- **Keeping all primary actions in the top toolbar and multi-card Inspector**: Rejected because icon-only top bars and repeated Inspector action cards created visual clutter and redundant controls.

## Consequences

- Primary extraction, preview, and compression triggers move from the top toolbar and Inspector cards into the bottom **Action Dock**, freeing the top bar for navigation, view switching, and search.
- Settings migrates from a top `TabView` to a sidebar + grouped-card layout, requiring matching updates to `UITests`.
