# Bundle standalone zstd helper alongside 7zz for zstd encoding

CrateLoom's bundled `7zz 26.06` engine natively decodes `.zst` and `.tar.zst` archives, but does not include a zstd encoder. Rather than dropping `.tar.zst`/`.zst` creation or depending on a user-installed Homebrew binary, we bundle the `zstd` CLI alongside `7zz` inside `CrateLoom.app/Contents/Helpers/` together with its required dynamic libraries (`libzstd.1.dylib`, `liblzma.5.dylib`, `liblz4.1.dylib`), rewriting their load paths to `@loader_path/` and re-signing during packaging.

## Considered Options
- **Wait for upstream 7-Zip zstd encoding**: Rejected because users explicitly want `.tar.zst` and `.zst` creation now.
- **Link `libzstd.a` directly in Swift via C interop**: Viable, but spawning the bundled `zstd` helper keeps streaming compression, progress reporting, and cancellation isolated in a subprocess just like `7zz` (ADR-0002), avoiding in-process memory spikes or crashes.

## Consequences
- `scripts/bundle-7zz.sh` (or helper bundling script) must copy `zstd` and rewrite all non-system dylib paths to `@loader_path/`, and `scripts/verify-release.sh` must assert zero `/opt/homebrew` or `/usr/local` load paths across all bundled helpers.
- Creating `.tar.zst` streams `7zz a -ttar -so` into `zstd`, while single-file `.zst` invokes `zstd` directly.
