# Dual Finder integration via Finder Sync Extension and NSServices

CrateLoom provides Finder multi-selection compression through two channels: a Finder Sync Extension for a top-level right-click menu item, and `NSServices` on the main app as a zero-configuration fallback under Services / Quick Actions. Because macOS requires Finder Sync Extensions to run sandboxed and be explicitly enabled in System Settings, the extension forwards selected paths to the non-sandboxed host app while `NSServices` ensures immediate usability before the extension is enabled.

## Considered Options

- **`NSServices` only**: Rejected as the sole mechanism because it hides the action inside a submenu instead of the top-level Finder context menu.
- **Finder Sync Extension only**: Rejected because new users would have no Finder right-click entry point until they manually enable the extension in System Settings.
