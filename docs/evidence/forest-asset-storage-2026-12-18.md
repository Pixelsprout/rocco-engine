# Forest asset storage, 2026-12-18

Question: Can a clean checkout prepare the forest without storing its bulk assets in Git?

The published bundle and generator restore all 273 removed files byte-for-byte.
Repeated preparation gives the same files and reuses the verified archive cache.
A corrupted cached archive fails before any installed or generated file changes.
The command verifies the archive before extraction and checks every member before installation.
Each extraction starts with an empty staging folder.
The archive cache uses its SHA-256 as its filename.

Machine: Apple M5, arm64, macOS 27.2.1.
Implementation commit: `fc91a9ce7434fdd49082002461e3803f47423247`.
The checks used pinned Roc and Odin.
The [JSON summary](forest-asset-storage-2026-12-18.json) records the archive hash and results.

The [release bundle](https://github.com/Pixelsprout/rocco-engine/releases/tag/forest-assets-v1) contains eight tree GLBs, four leaf PNGs, and source notices.
The release tag points to the base main commit.
The [manifest](../../examples/forest/assets/manifest.json) pins its URL and hashes.
The mesh README keeps the pending preset confirmations and unknown deployed exporter revision explicit.

All 1,110 engine tests pass with vet and strict style.
All 397 tools tests pass.
Roc lint passes.
The macOS CI job checks preparation from a clean checkout, repeated preparation, checksum rejection, and unchanged installed files.
It also checks that generated and downloaded assets remain ignored and untracked.

Raw logs and comparison results remain in `docs/evidence/raw/forest-storage/`.

```sh
sh scripts/toolchain.sh run roc scripts/tools.roc forest-assets
sh scripts/toolchain.sh run roc scripts/tools.roc forest-assets
sh scripts/toolchain.sh run roc test scripts/tools.roc
sh scripts/toolchain.sh run odin test engine -vet -strict-style
sh scripts/toolchain.sh run roc scripts/tools.roc roc-lint
```

The clean preparation check deleted the 273 local outputs and the cached archive first.
It compared SHA-256 hashes against the original tracked file bytes after downloading and generating.
The corruption check replaced the cache with invalid bytes and required a nonzero exit with `ChecksumMismatch`.
It compared all installed file hashes before restoring the verified archive.
This check covers asset preparation and does not measure forest rendering performance.
