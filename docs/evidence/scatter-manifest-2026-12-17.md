# Chunk Scatter points

Question: Does a Chunk loaded callback receive its square's authored Scatter points?

Result: `examples/lod` reports `game: Chunk Scatter points: 1` after loading `chunk/ground/0_0`.
The native screenshot shows World and standalone Scatter cubes beside LOD tiers, a fade, and Far ground.
The host reports no allocation leaks on shutdown.

Machine: macOS arm64 with Metal.
Commit: `17c79ac`.

Commands:

```sh
sh scripts/toolchain.sh run roc scripts/build.roc host
sh scripts/toolchain.sh run roc scripts/build.roc game lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot lod docs/evidence/raw/scatter-manifest.png 60
```

All 1,092 engine tests passed.
All Roc entry checks and tests passed, including six Scatter module expectations.
Roc lint and pre-push passed.
Tests cover authored Group transforms, square boundaries, Roc ownership, and empty Scatter asset entries.
Native verification found a Scatter upload check that rejected sokol's UNSEALED state.
The upload now accepts UNSEALED buffers, with a regression test for the resource states.

Raw capture and callback output are in `docs/evidence/raw/scatter-manifest.png` and `scatter-manifest.log`.
