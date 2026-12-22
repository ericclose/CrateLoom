<p align="center">
  <img src="assets/AppIcon.svg" width="112" height="112" alt="CrateLoom Icon">
</p>

<h1 align="center">CrateLoom</h1>

<p align="center">
  <strong>A native macOS desktop archiving application for creating, encrypting, inspecting, and modifying Archives directly from Finder or its Unified File Browser.</strong>
</p>

<p align="center">
  <a href="https://github.com/ericclose/CrateLoom/releases"><img src="https://img.shields.io/github/v/release/ericclose/CrateLoom?display_name=tag&style=flat-square" alt="Latest Release"></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue?style=flat-square" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20(arm64)-black?style=flat-square" alt="Apple Silicon arm64">
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square" alt="Swift 6.0">
</p>

<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

---

## Features

### Unified File Browser
- **Seamless Local & Archive Navigation**: Browse local directories and drill directly into **Archives** and **Nested Archives** as if they were folders, with Back/Forward history, breadcrumbs, and **Sidebar Bookmarks**.
- **List & Icons Views**: Switch between a high-performance AppKit table view and a visual icon grid, paired with live folder filtering and recursive in-**Archive** search.
- **Inspector Pane & Action Dock**: Collapsible trailing **Inspector Pane** displaying format badges, thumbnails, capability status, and metadata; floating bottom **Action Dock** with contextual shortcuts (`Space` to preview, `Return` to open or extract).
- **Legacy Filename Encoding**: Automatically detects legacy ZIP encodings (such as GB18030 / Shift-JIS) with manual reload overrides.

### In-Place Editing & Isolated Writeback
- **Structural Editing**: Add, delete, rename (with fast in-process ZIP renaming), and create folders inside **Editable Archives** (`.zip`, `.7z`).
- **Edit Workspace**: Open an **Entry** in any external macOS app inside an isolated temporary **Edit Workspace** that monitors file saves and prompts (or automatically writes back) updates into the **Editable Archive**.
- **Preview Cache Isolation**: Read-only inspection and **Nested Archive** browsing extract strictly into a disposable **Preview Cache** that never writes changes back.

### Compression, Encryption & Conversion
- **Compression Request Sheet**: Choose target format, compression level, **Separate Archives Mode**, **Split Archive** volume sizes, and **Exclusion Rules** (`.git`, `node_modules`, build artifacts, Python caches, or custom glob patterns).
- **Encryption & Header Encryption**: Protect `.zip` and `.7z` **Archives** with passwords, including `.7z` **Header Encryption** to conceal **Entry** names until unlocked in an **Archive Session**.
- **Archive Conversion**: Batch-repack existing **Archives** of any supported format into `.zip`, `.7z`, or TAR variants with configurable compression level and encryption via an automatically cleaned staging area.

### Smart Extraction, Security & Verification
- **Smart Extraction & Forced-Folder Extraction**: Automatically avoids scattering multiple top-level **Entries** into the destination folder, with interactive conflict resolution (`Replace`, `Overwrite if Newer`, `Keep Both`, `Skip`).
- **Extraction Boundary Hardening**: Post-extraction validation blocks Zip-Slip path traversal, escaping symlinks, and external hardlinks; in-process binary parsers enforce strict overflow and memory caps.
- **Archive Integrity Test & Checksums**: Verify every **Entry** decodes cleanly without extracting to disk, and compute `SHA-256`, `SHA-1`, and `CRC-32` **Checksums** from the browser or Finder.

### Native macOS & Finder Integration
- **Finder Right-Click Menu & Quick Actions**: Top-level Finder Sync menu for **Quick Compression**, **Compression Request**, **Smart Extraction**, **Forced-Folder Extraction**, **Archive Integrity Test**, and **Checksum** (with optional external storage support), plus an always-available macOS Services fallback.
- **In-Process Quick Look Extension**: Press `Space` on any **Archive** in Finder to inspect its **Entry** list, sizes, and encryption status without spawning external subprocesses.
- **Non-Blocking Progress HUD**: Floating overlay showing real-time throughput, ETA, pause/resume, and cancellation without blocking the **Unified File Browser**.
- **Guided Onboarding & Localization**: First-launch setup wizard with visual SVG extension guides, Light/Dark/Automatic appearance, and English / Simplified Chinese localization.

---

## Supported Formats

| Category | Formats | Capabilities |
|---|---|---|
| **Editable Archives** | `.zip`, `.7z` | Create, browse, preview, extract, encrypt (`.7z` supports **Header Encryption**), add/delete/rename **Entries**, external **Edit Workspace** writeback, **Split Archives**, **Archive Conversion** |
| **Read-Only Archives (TAR & Compressed TAR)** | `.tar`, `.tar.gz` / `.tgz`, `.tar.bz2` / `.tbz2` / `.tbz`, `.tar.xz` / `.txz`, `.tar.zst` / `.tzst` | Create, browse, preview, extract, **Archive Integrity Test**, **Archive Conversion** |
| **Read-Only Archives (RAR & Single-File Streams)** | `.rar`, `.gz` / `.gzip`, `.zst` / `.zstd`, `.xz`, `.bz2` / `.bzip2`, `.lzma` | Browse, preview, extract, **Archive Integrity Test**, **Archive Conversion** (source); single-file `.gz`/`.zst`/`.xz`/`.bz2` also creatable |
| **Read-Only Archives (Disk & Package Containers)** | `.iso`, `.dmg`, `.cab`, `.xar`, `.pkg`, `.deb`, `.rpm`, `.cpio`, `.wim` | Browse, preview, extract, **Archive Integrity Test**, **Archive Conversion** (source) |
| **Split Archives** | `.7z.001`, `.zip.001`, `.rar.001`, `.001` | Create (`.7z`/`.zip`), browse, extract, **Archive Integrity Test** |

---

## Installation

1. Download the latest `CrateLoom-arm64-v*.dmg` from [GitHub Releases](https://github.com/ericclose/CrateLoom/releases).
2. Drag **CrateLoom.app** into `/Applications`.
3. Because CrateLoom is distributed directly without Apple notarization (ad-hoc signed), macOS Gatekeeper may warn that the app is *"damaged and can't be opened"* or cannot be verified on first launch. Clear the quarantine attribute in Terminal before opening:

   ```bash
   xattr -cr /Applications/CrateLoom.app
   ```

4. Launch **CrateLoom** and follow the onboarding wizard (or open **Settings → Finder Integration**) to enable system extensions:
   - **macOS 15+**: *System Settings → General → Login Items & Extensions → Extensions → By App → CrateLoom* — enable **File Provider (Finder Sync)** and **Quick Look**.
   - **macOS 14**: *System Settings → Privacy & Security → Extensions* — enable CrateLoom's Finder and Quick Look extensions.
   - Even before enabling the Finder Sync extension, **"Compress with CrateLoom…"** is immediately available under Finder's *Services / Quick Actions* menu.

**System Requirements**: macOS 14.0 (Sonoma) or later on Apple Silicon (`arm64`).

---

## Building from Source

### Prerequisites
- macOS 14.0+ on Apple Silicon (`arm64`)
- Xcode 16.0+ (Swift 6.0)
- [Homebrew](https://brew.sh) tools: `xcodegen`, `zstd`, and `7zz` (bundled automatically into `CrateLoom.app/Contents/Helpers/` during build; note that `scripts/bundle-7zz.sh` verifies `7zz` against the pinned version and SHA-256 in [scripts/7zz-pin.env](scripts/7zz-pin.env) — pass `SEVENZIP_SOURCE=/path/to/7zz` if your Homebrew version differs)

```bash
brew install xcodegen zstd sevenzip
```

### Generate Project, Build & Test

```bash
# 1. Generate CrateLoom.xcodeproj from project.yml
xcodegen generate

# 2. Run CrateLoomCore unit, property, fuzz, and benchmark tests
swift test --package-path Packages/CrateLoomCore --no-parallel

# 3. Build CrateLoom.app and embedded extensions (Finder Sync & Quick Look)
xcodebuild -project CrateLoom.xcodeproj -scheme CrateLoom -configuration Debug -destination 'platform=macOS' build

# 4. Run end-to-end UI tests (optional)
./scripts/run-ui-tests.sh
```

### Packaging a Release DMG

```bash
# Builds dist/CrateLoom.dmg (or pass --version <ver>) and runs scripts/verify-release.sh automatically
./scripts/package-dmg.sh
```

---

## Architecture

```text
CrateLoom/
├── App/                        # SwiftUI & AppKit macOS app (Unified File Browser, Progress HUD, Settings, Onboarding)
├── Packages/CrateLoomCore/     # Pure SwiftPM core (ArchiveEngine, in-process parsers, state machines) & CrateLoomUI
├── FinderExtension/            # Finder Sync right-click menu extension
├── QuickLookExtension/         # Sandboxed in-process Quick Look preview extension
├── UITests/                    # End-to-end XCUITest suite
├── scripts/                    # Helper bundling (7zz, zstd, Quick Look frameworks), DMG packaging & verification
├── docs/adr/                   # Architecture Decision Records (ADR 0001–0008)
└── GLOSSARY.md                 # Canonical domain terminology
```

Key architectural decisions are documented in [docs/adr/](docs/adr/) and canonical domain vocabulary is defined in [GLOSSARY.md](GLOSSARY.md):

- [ADR-0001](docs/adr/0001-non-sandboxed-direct-distribution.md): Non-sandboxed direct distribution
- [ADR-0002](docs/adr/0002-bundled-7zz-archive-engine.md): Bundled `7zz` archive engine
- [ADR-0003](docs/adr/0003-instant-structural-edits-and-prompted-writeback.md): Instant structural edits & prompted writeback
- [ADR-0004](docs/adr/0004-dual-finder-integration.md): Dual Finder integration (Finder Sync + Services)
- [ADR-0005](docs/adr/0005-swiftpm-core-with-xcodegen-packaging.md): SwiftPM core with XcodeGen packaging
- [ADR-0006](docs/adr/0006-bundle-zstd-helper.md): Bundled `zstd` helper
- [ADR-0007](docs/adr/0007-in-process-quicklook-inspection.md): In-process Quick Look inspection
- [ADR-0008](docs/adr/0008-unified-browser-action-dock-and-progress-hud.md): Unified File Browser Action Dock & Progress HUD
