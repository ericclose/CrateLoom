# Non-sandboxed direct distribution via DMG

CrateLoom is distributed outside the Mac App Store as a non-sandboxed macOS application packaged in a DMG. Archive workflows require unrestricted access to user-chosen paths across Finder, external-editor round-tripping for in-archive files, and spawning a bundled archive engine binary without App Sandbox security-scoped bookmark friction.

## Considered Options

- **Mac App Store (App Sandbox)**: Rejected because App Sandbox restricts arbitrary filesystem access needed for Finder multi-selection, external editor file watching/repacking, and invoking bundled helper executables cleanly.
