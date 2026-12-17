# Forest generator

Run this command from the repository root:

```sh
sh scripts/toolchain.sh run roc scripts/tools.roc forest-assets
```

The command downloads the pinned tree bundle and checks its SHA-256 before extraction.
It checks each extracted file before installation.
It then runs the deterministic generator.
The manifest is `../assets/manifest.json`.
The archive cache is `build/forest-assets/<archive SHA-256>.tar.gz`.
Repeated preparation reuses that verified cache without a download.
If the cache fails verification, delete that archive and run the command again.
The command needs Roc, curl, and tar on PATH.
The first preparation needs network access.
Builds do not run preparation automatically.

Generated files and downloaded files are ignored by Git.
Keep the generator, manifest, presets, LOD definitions, and license notices in Git.
Run the generator alone after changing its code:

```sh
sh scripts/toolchain.sh run roc examples/forest/tools/generate.roc
```

The [storage check](../../../docs/evidence/forest-asset-storage-2026-12-18.md) records preparation results.
The [history check](../../../docs/evidence/forest-history-cleanup-2026-12-18.md) records size reduction and maps earlier evidence commits.

The fixed seed is 73129.
The Park-Miller generator uses multiplier 48271 and modulus 2147483647.
Each species has 25,000 uniformly placed points.
Trees occupy a 2000 m square, from -1000 m to 1000 m on both axes.
Their scale ranges from 0.8 to 1.2.
Their yaw ranges from zero to one full turn.
The Scatter names `lod/trees/ash`, `lod/trees/aspen`, `lod/trees/oak`, and `lod/trees/pine`.

Terrain covers a 2048 m square, from -1024 m to 1024 m.
The extra border completes the 128 m Chunks around the tree area.
The heightfield has 257 samples per side, at 8 m spacing.
Each unsigned 16-bit sample represents one centimetre.
A sum of smooth waves makes hills between approximately 3.5 m and 16.5 m.
The ground meshes share the heightfield samples and boundary normals.
Tree heights use bilinear interpolation of those samples.

Each of the 256 squares has one ground GLB with 289 vertices and 512 triangles.
The World Prefab places each mesh at its square centre.
Far ground uses the same heightfield with `cell` 8.
Its Image has the same colour as the near ground.

The tree meshes and LOD sets come from separate tasks.
The generator does not write them.

Run the generator tests with this command:

```sh
sh scripts/toolchain.sh run roc test --opt=dev examples/forest/tools/generate.roc
```
