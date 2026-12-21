# CrateLoom

A macOS desktop archiving application for creating, encrypting, inspecting, and modifying archive files directly from Finder or its main window.

## Language

**Archive**:
A single container file holding a hierarchical tree of **Entries**. An **Archive** is either **Editable** (`.zip`, `.7z`) or **Read-Only** (`.tar.*`, `.rar`).
_Avoid_: Compressed file, zip file, tarball, package

**Entry**:
A single file or directory stored at a relative path inside an **Archive**.
_Avoid_: Item, member, node, archived file

**Editable Archive**:
An **Archive** whose format supports creating, encrypting, and modifying **Entries** in place (`.zip` and `.7z`).
_Avoid_: Writable archive, mutable zip

**Read-Only Archive**:
An **Archive** whose format supports browsing, previewing, and extracting **Entries**, but not in-place modification (`.tar`, `.tar.gz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`, `.rar`, single-file streams `.gz`/`.zst`/`.xz`/`.bz2`/`.lzma`, disk/package containers `.iso`/`.dmg`/`.cab`/`.xar`/`.pkg`/`.deb`/`.rpm`/`.cpio`/`.wim`, and **Split Archives**).
_Avoid_: Extract-only archive

**Split Archive**:
An **Archive** divided into fixed-size sequential volume files (such as `.7z.001`/`.7z.002` or `.zip.001`/`.zip.002`) created with a volume size limit or opened from its first volume.
_Avoid_: Multi-part archive, chunked zip, spanned archive

**Separate Archives Mode**:
A **Compression Request** mode that packages each selected source item into its own individual **Archive** rather than combining all sources into one container.
_Avoid_: Batch pack, per-item zip

**Unified File Browser**:
The main window mode that navigates local directories and drills seamlessly into **Archives** as if they were folders, returning to the parent local directory when stepping up from an **Archive** root.
_Avoid_: Dual browser, local explorer, hybrid viewer

**Nested Archive**:
An **Archive** stored as an **Entry** inside another **Archive**, opened read-only via **Preview Cache** so the user can drill in seamlessly and step back out layer by layer.
_Avoid_: Inner zip, sub-archive, embedded archive

**Exclusion Rule**:
A filename or glob pattern (such as `node_modules`, `.git`, or `*.log`) attached to a **Compression Request** to omit matching files and folders from the resulting **Archive**.
_Avoid_: Ignore filter, skip pattern, blacklist

**Compression Request**:
A user-initiated request to package one or more source files or folders into a single **Archive** with chosen format, destination, exclusion rules, and optional encryption.
_Avoid_: Zip task, pack job, compression action

**Header Encryption**:
Encryption of an **Archive**'s **Entry** listing in addition to file contents, preventing inspection of filenames until the password is supplied.
_Avoid_: Filename hiding, metadata lock

**Archive Session**:
The active in-memory session for an open **Archive**, holding its verified password (if encrypted) and tracking open **Edit Workspaces** until the window closes.
_Avoid_: Window state, password cache

**Preview Cache**:
An ephemeral extraction of an **Entry** created solely for read-only inspection and discarded without ever writing changes back to the **Archive**.
_Avoid_: Temp preview, inspection copy

**Edit Workspace**:
An isolated temporary directory holding an **Entry** opened for external editing, monitored for changes that can be written back into its **Editable Archive**.
_Avoid_: Scratch folder, shadow copy, temp edit dir

**Smart Extraction**:
Extracting an **Archive** directly into the destination when it has a single top-level **Entry**, or automatically wrapping its contents in a folder named after the **Archive** when it has multiple top-level **Entries**.
_Avoid_: Auto-folder, unwrap, tar-bomb protection

**Forced-Folder Extraction**:
Extracting an **Archive** into a dedicated folder named after the **Archive** regardless of whether it has one or multiple top-level **Entries**.
_Avoid_: Always-subfolder extract, extract-to-named-dir

**Quick Compression**:
One-click packaging from Finder directly into a `.zip` or `.7z` **Archive** using default settings without opening the **Compression Request** sheet.
_Avoid_: Fast zip, instant pack, silent compress

**Archive Integrity Test**:
Verifying that every **Entry** in an **Archive** decodes without corruption, without writing extracted files to disk.
_Avoid_: Dry-run extract, archive health check

**Checksum**:
A digest (`SHA-256`, `SHA-1`, or `CRC-32`) computed for a file or **Archive** to verify data integrity.
_Avoid_: File fingerprint, hash sum

**Inspector Pane**:
A collapsible trailing sidebar in the **Unified File Browser** displaying a unified detail card with format badges or thumbnails, capability status, and metadata for the active local or **Entry** selection.
_Avoid_: Preview sidebar, detail drawer, properties panel

**Action Dock**:
A floating bottom capsule bar inside the **Unified File Browser** canvas that surfaces high-frequency contextual actions—such as **Smart Extraction**, Quick Look preview, and **Compression Request** triggers—with keyboard shortcut indicators.
_Avoid_: Bottom toolbar, floating buttons, Flow bar

**Progress HUD**:
A compact, borderless floating status overlay for active **Archive** operations (extraction, compression, **Archive Integrity Test**, and **Archive Conversion**) that can optionally stay on top without blocking the **Unified File Browser**.
_Avoid_: Progress modal, status popup, task dialog

**Archive Conversion**:
Repacking one or more existing **Archives** into a target format (with chosen compression level and optional encryption) via an isolated temporary staging area that is cleaned up automatically on completion.
_Avoid_: Recompress, transcode archive, repack job

**Sidebar Bookmark**:
A user-pinned local directory shortcut persisted in the **Unified File Browser** sidebar alongside built-in Locations.
_Avoid_: Favorite folder, pinned path, custom shortcut
