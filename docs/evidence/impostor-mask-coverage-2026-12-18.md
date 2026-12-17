# Impostor mask coverage, 2026-12-18

Question: Does the impostor preserve fragments that pass each source material's Mask cutoff?

The bake now stores unit coverage after each material applies its cutoff.
The atlas mip chain and the draw retain their common 0.5 threshold.
Materials can use different cutoffs without sharing material metadata.
Both Pine meshes retain their exported cutoff 0.3.

Machine: Apple M5, arm64, macOS 27.2.1 (26B131).
Implementation commit: `1cb0e08`.
The checks used the pinned Odin and Roc compilers and pinned sokol-shdc.
The [JSON summary](impostor-mask-coverage-2026-12-18.json) records results and capture hashes.

The native GPU proof now draws 21 production shader variants over three frames.
It tests authored Surface baking and default Surface baking.
Opacity 0.4 passes cutoff 0.3 and produces unit coverage.
Opacity 0.6 fails cutoff 0.7 and leaves no coverage.
Opacity 0.8 passes cutoff 0.7 and produces unit coverage.
The test fails with the previous bake output: accepted opacity 0.4 remains alpha 102 instead of 255.
The existing impostor, selection, lighting, and outline checks also pass.
The test still compiles all four backend languages.
This local execution proves Metal behavior; CI must execute D3D11 and OpenGL.

The engine suite passes all 1108 tests with vet and strict style.
The shader suite passes 55 tests with two skips.
Roc lint and pre-push checks pass.

The native and WebGPU Pine captures show full mesh, reduced mesh, and impostor from left to right.
An agent read both captures and confirmed foliage on the impostor crown.
The close preview uses temporary 5 m and 20 m transitions.
The committed LOD set retains 30 m and 150 m transitions.
The native capture is 1280 by 720 pixels.
The WebGPU capture is 960 by 453 pixels.
The importer generates missing bark tangents and logs that source limitation.
This check does not measure forest performance.

Raw captures, preview inputs, GPU proof output, and logs remain in `docs/evidence/raw/impostor-coverage/`.
The prior asset report records the earlier cutoff workaround and remains unchanged.

```sh
export ROCCO_SHDC=/Users/braedenfoster/.cache/rocco/shader-tools/11d0cf678105d614d675e6d9bd2aaf3eeff12f8c/sokol-shdc
sh scripts/toolchain.sh run roc scripts/build.roc shaders
SDKROOT=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX26.5.sdk CC=/usr/bin/clang python3 platform/shader-tools/tests/assets/native.py --shdc "$ROCCO_SHDC" --out docs/evidence/raw/impostor-coverage/native-proof
sh scripts/toolchain.sh run odin test engine -vet -strict-style
sh scripts/toolchain.sh run python3 -m unittest discover -s platform/shader-tools/tests
sh scripts/toolchain.sh run roc scripts/tools.roc roc-lint
sh scripts/toolchain.sh run roc scripts/build.roc host
cp docs/evidence/raw/impostor-coverage/pine-preview-main.roc examples/forest/main.roc
cp docs/evidence/raw/impostor-coverage/pine-check.json examples/forest/assets/lods/pine-check.json
sh scripts/toolchain.sh run roc scripts/build.roc game forest
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot forest docs/evidence/raw/impostor-coverage/pine-native.png 240
sh scripts/toolchain.sh run roc scripts/build.roc web forest
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot --web forest docs/evidence/raw/impostor-coverage/pine-web.png 300
rm examples/forest/main.roc examples/forest/assets/lods/pine-check.json
```
