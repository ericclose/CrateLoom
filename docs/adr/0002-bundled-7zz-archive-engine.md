# Bundle 7zz binary as the unified archive engine

CrateLoom manages Swift code dependencies with SwiftPM, while embedding the `7zz` (7-Zip) binary inside `CrateLoom.app/Contents/Helpers/` at build time as the single archive engine. Using `7zz` gives consistent support for reading `.tar.*`/`.rar`, creating `.zip`/`.7z` with AES-256 encryption, and performing in-place archive edits without requiring users to install external CLI tools.

## Considered Options

- **In-process `libarchive` via SwiftPM**: Rejected because `libarchive` lacks native in-place modification for `.zip`/`.7z` (requiring full archive rewrites) and has weaker encrypted-write support.
- **Hybrid (`libarchive` for browsing + `7zz` for editing)**: Rejected to avoid maintaining two archive backends with divergent path, encoding, and password semantics.
