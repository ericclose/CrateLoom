# SwiftPM core package with XcodeGen app and DMG packaging

All archive engine wrappers, domain models, and testable business logic live in a local SwiftPM package (`Packages/CrateLoomCore`) with SwiftPM managing Swift dependencies, while an `XcodeGen` specification (`project.yml`) generates the Xcode project that assembles `CrateLoom.app`, the Finder Sync Extension, the SHA-256-verified bundled `7zz` helper, and the final `CrateLoom.dmg`. This keeps core tests fast via `swift test` and avoids `.xcodeproj` merge conflicts while still supporting full macOS app bundles and extensions.

## Considered Options

- **Pure `Package.swift` executable**: Rejected because SwiftPM alone cannot cleanly assemble macOS `.app` bundles with Finder Sync Extensions, asset catalogs, and signed DMG installers.
- **Hand-maintained `.xcodeproj`**: Rejected because Xcode project files are noisy in git diffs and harder for agents and contributors to maintain reliably.
