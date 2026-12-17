# Impostor bake at Load

Question: Does a Load produce both atlas maps through bounded upload units, including authored Surface hooks?

Source commit: `56ae3daa0a6f7b5ed90ea112e3db81221f419bf5`.
Machine: Apple M5, macOS 27.2.1, Metal.
The commands use the repository's pinned Odin and Roc.

## Result

The built-in and authored bakes produced complete 12 by 12 atlases at 1024 pixels.
The authored bake used `shader/BakeProof` through `impostor.shader`.
Its default width parameter changed the geometry.
Its Surface hook produced green cutout coverage.
An agent read both atlas images.

The fixture keeps the source outside the resident mesh table.
It checks that the LOD remains unavailable until the bake completes.
It also checks that the LOD's Pack holds its Shader dependency.
A separate run loaded a legacy Shader package without a bake program.
That Shader remained loaded, while its impostor remained unavailable and logged a rebuild warning.

The fixture requests one upload unit per Frame to expose the bake stages.
The built-in run completed its bake in 185 Frames.
The authored run completed its bake in 186 Frames.
Four later Frames checked the remaining mip levels.
The normal upload pass uses its 4 ms budget to submit multiple units.

| CPU upload measurement | Built-in | Authored |
| --- | ---: | ---: |
| Largest atlas-frame unit | 0.473 ms | 0.572 ms |
| Largest postpass unit | 0.394 ms | 0.612 ms |
| Largest complete upload pass, Spans | 2.747 ms | 8.687 ms |

The authored maximum came from Shader read and GPU upload in Frame 2.
It exceeded 4 ms because the upload pass permits one atomic unit even after its budget expires.
These measurements cover CPU submission time, not GPU execution time.
The earlier 8.610 ms observation had no retained raw CSV and does not support this report's numbers.

The fixture checked nearest-filter alpha coverage at mip levels 0 through 4.
The authored coverage was 6.227%, 6.233%, 6.224%, 6.207%, and 6.104%.
The largest difference from level 0 was 0.123 percentage points.
The built-in coverage stayed between 26.128% and 26.359%.

## Commands

Build the example shaders before the native fixture:

```sh
python3 platform/shader-tools/build.py examples/lod/shaders.json --out examples/lod/assets/shaders --helpers /private/tmp/bake-helpers --shdc "$ROCCO_SHDC"
sh scripts/toolchain.sh run odin build examples/lod/checks/impostor-bake -out:/private/tmp/impostor-bake-final.bin -vet -strict-style -define:ROCCO_SPANS=true
/private/tmp/impostor-bake-final.bin examples/lod/assets docs/evidence/raw/impostor-final-atlas.png
/private/tmp/impostor-bake-final.bin examples/lod/assets docs/evidence/raw/impostor-final-custom-atlas.png lod/bake-custom
```

Build and capture the WebGPU example:

```sh
sh scripts/toolchain.sh run roc scripts/build.roc host
sh scripts/toolchain.sh run roc scripts/build.roc game lod
sh scripts/toolchain.sh run roc scripts/build.roc web lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot --web lod docs/evidence/raw/impostor-web.png 2
```

The WebGPU capture completed with both bake assets in the base Load.
The bridge returned a successful screenshot reply.

Run the existing native shader proof with the supported Xcode SDK:

```sh
SDKROOT=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX26.5.sdk CC=/usr/bin/clang python3 platform/shader-tools/tests/assets/native.py --shdc "$ROCCO_SHDC"
```

All 11 production shader variants passed.
The default Command Line Tools 27.2 SDK failed at linking with an unsupported architecture in its framework stubs.
That environment failure preceded shader execution.

## Checks and evidence

Both engine configurations passed all 1,087 tests.
Roc lint passed with the new files staged.
All 21 published Shader compiler tests passed.
Odin checks passed for Windows, Linux, and WebAssembly.
The contract version remains 1.

The small JSON summary records the measured phase maxima and mip coverage.
Raw evidence remains under `docs/evidence/raw/`:

- `impostor-final-atlas.png` and `impostor-final-custom-atlas.png` show both atlas maps.
- `impostor-final-units.csv` and `impostor-final-custom-units.csv` record upload phases.
- Each atlas PNG has a `.csv` Spans capture beside it.
- `impostor-legacy.log` records the expected compatibility warnings.
- `impostor-web.png` and `impostor-web.log` record the WebGPU check.

The atlas keeps two maps.
The first source part supplies the material constants for the entire atlas.
The host reserves 4 MiB of uniform space for bake submissions and yields when that reserve fills.
