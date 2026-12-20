# Full in-process Quick Look inspection via pure-Swift parsers and embedded decompression dylibs

macOS enforces the strict `quicklook-preview.sb` App Sandbox on Quick Look preview extensions, blocking `fork`/`exec` of external helpers (`7zz`) with `EPERM` even when the host application is non-sandboxed (ADR-0001). To let Finder Spacebar Quick Look list **Entries** across all major **Archive** formats without spawning subprocesses, `CrateLoomQuickLook.appex` inspects Archives entirely in-process:

- Pure-Swift direct readers handle `.zip` (including ZIP64), `.tar` (ustar/GNU/PAX), and `.rar` (RAR4/RAR5 entry listing plus Header Encryption detection) using `FileHandle.seek` with O(entries) I/O.
- Embedded signed decompression libraries (`liblzma.5.dylib` and `libzstd.1.dylib` inside `CrateLoomQuickLook.appex/Contents/Frameworks/`, alongside macOS system `zlib` and `libbz2`) power in-process `.7z` header decompression (`kEncodedHeader` LZMA/LZMA2 + `7zAES` Header Encryption detection) and streaming decompression of `.tar.gz`, `.tar.bz2`, `.tar.xz`, and `.tar.zst`.
- Compressed TAR streams abandon the hard 128 MB file-size rejection in favor of incremental 64 KB chunk streaming with an early-stop budget (200 displayed Entries or ~1.5 s wall time), keeping Finder previews instant and memory-bounded even on multi-gigabyte Archives.

## Considered Options
- **Fallback placeholder card for everything except `.zip` and `.tar`**: Rejected because developers frequently press Spacebar on `.7z`, `.rar`, `.tar.gz`, and `.tar.zst` Archives in Finder and expect real Entry previews.
- **Bundle full `libarchive` inside `CrateLoomQuickLook.appex`**: Rejected because `libarchive` pulls in a large C dependency graph and still lacks full RAR5/7z Header Encryption parity compared to our focused Swift parsers + already-bundled `liblzma`/`libzstd`.

## Consequences
- Build packaging must embed and sign `liblzma.5.dylib` and `libzstd.1.dylib` inside `CrateLoomQuickLook.appex/Contents/Frameworks/` with `@loader_path` / `@rpath` linkage, and `scripts/verify-release.sh` must verify zero Homebrew path leaks inside `.appex` frameworks.
- `CrateLoomCore` tests can verify every in-process inspector deterministically with `engine: nil`.

