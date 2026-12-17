# Scatter LOD drawing

Machine: Apple M5, macOS, Metal, and Chrome WebGPU.
All commands use the pinned toolchain.

## Result

The native and WebGPU captures show green Scatter points through three LOD tiers.
The nearest points use cubes.
The next points use spheres.
The farthest points use baked cube impostors.
The point between mesh tiers shows the dithered fade.
The example retains its ground, individual LOD Draws, custom impostor, depth intersection, and reduced caster shadow.
A second agent inspected both captures.

Camera groups inside one tier use persistent instance ranges.
Straddling groups use sphere culling and batches sorted by tier and signed weight.
All placements share one transient GPU buffer and one reusable CPU array.
Colour and Scene_Depth use the same ranges and dither weights.
Selection skips Scatter.
Cascades select whole persistent ranges independently of the camera batches.
An impostor shadow pick falls back to a loaded finer mesh.
Group bounds expand when a larger tier becomes resident.

The Bridge and Spans report tier points, band points, culls, group paths, upload bytes, and cascade points and triangles.
Tier point counters count accepted colour batches, including both sides of a fade.
The total point counter counts accepted primary batches, excluding complementary fade copies.
Band and cull counters describe camera selection before submission.
Blend-only tiers, unsupported shaders, and batches beyond the submit limit add no drawn points.

## Validation

Both Spans configurations passed all 1,107 engine tests.
The tests cover range boundaries, scale selection, per-point fades, distance and sphere culls, and late residency bounds.
The cascade regression checks the persistent buffer identifier and finer mesh fallback outside the camera batches.
It also checks zero shadow fade weight and cascade point and triangle counts.
The point regression checks that Blend-only tiers add no drawn points.

The stress test stages 100,000 fading points from two placements within a fixed 64 MB Frame arena.
It produces 200,000 instances and four batches in one shared staging array.
This test checks memory capacity, not the forest performance gate.

Roc lint and pre-push passed.
Pre-push checked desktop and WebAssembly targets and the Roc entry files.
The native and WebGPU builds completed.
The captures reported no graphics validation errors.

## Commands

```sh
sh scripts/toolchain.sh run odin test engine -vet -strict-style
sh scripts/toolchain.sh run odin test engine -vet -strict-style -define:ROCCO_SPANS=true
sh scripts/toolchain.sh run roc scripts/tools.roc roc-lint
sh scripts/toolchain.sh run roc scripts/tools.roc pre-push
sh scripts/toolchain.sh run roc scripts/build.roc host
sh scripts/toolchain.sh run roc scripts/build.roc game lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot lod docs/evidence/raw/scatter-lod-native.png 120
sh scripts/toolchain.sh run roc scripts/build.roc web lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot --web lod docs/evidence/raw/scatter-lod-web.png 120
```

Engine tests need local Bridge sockets.
Raw captures, logs, and Bridge statistics remain in `docs/evidence/raw/`.
