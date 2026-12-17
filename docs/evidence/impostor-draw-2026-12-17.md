# Impostor tier drawing

Question: Do ready impostor tiers preserve lighting, depth, fades, and shadows?

Source commit: `c5c8dfa`.
Machine: Apple M5, macOS, Metal, and Chrome WebGPU.
All commands use the pinned toolchain.

## Result

Native and WebGPU captures show the default impostor intersecting the ground as a hemisphere.
The depth map removes its lower half at the ground surface.
The custom cutout uses its authored red lighting hook.
The orange sphere shows the mesh-to-impostor fade.

The elevated cube is the reduced tier of `lod/caster`.
The example sets the shadow distance to 40 metres.
The cascade picks the reduced cube at its slice-near distance.
Its square shadow crosses the white impostor surface.
Two agents inspected the native capture and found no acne.
The default normal bias remains unchanged.

Bridge stats report one tier-1 caster and two Draws in fade bands.
Captures after steps 120 and 121 are byte-identical.
Their SHA-256 is `d796499ef991accb9f697bbc39782042297df44b5aa5e41875ee6ad52905a10d`.

The native GPU fixture draws two persistent Surface_Instance records with different transforms and tint.
Its second Frame draws only record 1 through the same buffer.
The fixture checks the red and blue pixel counts.
It also creates and draws rigid and instanced Scene_Depth and selection programs.
Sokol reports no graphics validation errors.

Engine tests cover ready-atlas fallback, absent mesh residency, ignored material overrides, tint, glow, and pass coverage.
They also cover complementary mesh/impostor weights and finer-mesh shadow fallback.
Impostor placements have no caster geometry.
Cascade tier selection preserves Scene shader values.

## Commands

Build and capture the reference scene:

```sh
sh scripts/toolchain.sh run roc scripts/build.roc host
sh scripts/toolchain.sh run roc scripts/build.roc game lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot lod docs/evidence/raw/impostor-shadow.png 60
sh scripts/toolchain.sh run roc scripts/build.roc web lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot --web lod docs/evidence/raw/impostor-web.png 60
```

Run the persistent-buffer fixture:

```sh
sh scripts/toolchain.sh run odin build examples/lod/checks/impostor-draw -out:/private/tmp/impostor-draw-proof -vet -strict-style
/private/tmp/impostor-draw-proof examples/lod/assets docs/evidence/raw/impostor-instances.png
```

The fixture uses the built-in shader and a two-record persistent buffer.
Custom shaders need their instancing option to draw an instance range.

## Validation

Both Spans configurations passed all 1,103 engine tests.
The shader tool suite passed 54 tests, with two skips.
All 11 existing production mesh and Post variants passed the native GPU proof.
Roc lint and pre-push passed.
Pre-push checked desktop and WebAssembly targets and all Roc entry files.

The production shader proof used the Xcode 26.5 SDK, as the bake report describes.
The dedicated fixture and reference game used the regular pinned build commands.

Raw captures and logs remain in `docs/evidence/raw/`.
The files include `impostor-shadow.png`, `impostor-web.png`, `impostor-instances.png`, and its `.offset.png` capture.
The repeat captures, stats JSON, engine logs, shader log, and pre-push log are beside them.

The built-in package is generated from the same templates as authored shaders.
The contract version remains 1.
Legacy packages remain valid for mesh drawing.
An impostor requires its optional bake and draw programs before the atlas becomes ready.
