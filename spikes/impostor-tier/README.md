# Prototype: the impostor tier (throwaway)

Dex: nythg6oq, on the Forest at distance map (xh811y3s). This folder is a
prototype. Delete it when the ticket closes.

## Verdict (2026-12-15)

The human accepted all of "The design to react to" below, with one change:
the impostor always writes the depth from its atlas (no option). ADR 0060
records the decision.

## Run it

Open `impostor-bench.html` in Chrome. It needs no server and no build.

- **Compare** mode draws one tree in each of five tiers, side by side. Drag
  to orbit. Use the wheel or the slider to change the distance. Hold Space
  to draw the full mesh in every slot, then release it to see the swap.
- **Forest** mode draws 10,000 to 100,000 trees over 2 km x 2 km. It picks
  the tier with the ADR 0058 rule: distance / scale x tan(fov/2) / tan(30°).
- Set **Show frame weights** to see which atlas frames each impostor blends.
- Set **Show atlas** to see the colour and normal+depth maps.
- URL parameters set any control, for example `?mode=forest&fov=8`.

The tree is procedural: 18 branches and Mask leaf cards, 1.4k to 14k
triangles. The bench lights it with one sun and a sky ambient term, and adds
distance fog. It has no shadows. Shadows per tier stay in the fog of the map.

## What the bench measured (headless Chrome, ANGLE on Metal, this Mac)

The 4k-triangle tree, a 2048 atlas and a 12 x 12 hemi-octahedral grid:

| Step | Time |
| --- | --- |
| 144 full-mesh draws into the atlas, 2 targets | 9 to 33 ms |
| 7 dilation passes and the mip chains of 2 maps | 10 to 41 ms |
| Total per species | 20 to 75 ms, so 5 to 17 Frames of 4 ms |

The runs vary a lot, because headless Chrome shares the GPU. Open the bench
in a normal window for better numbers. Dilation costs more than the bake
draws: it is 14 full-atlas passes.

Memory for 2 RGBA8 maps with mips: 42.7 MiB per species at 2048, 10.7 MiB
at 1024. Five species at 2048 is 213 MiB. The engine and the web build have
no BC compression.

## The design to react to

### 1. Impostor kind

Hemi-octahedral, 3-frame blend, as default. Grid 12 x 12.

- Octa 1-frame steps visibly as you orbit.
- Ring 8 + top ghosts: two trunks show between angles, and the top frame
  changes the colour.
- Crossed cards show their planes from above, and the top card lights
  differently.
- Bake options in the LOD set: `{ "impostor": { "grid": 12, "size": 1024 } }`.
  A 1024 atlas gives 85 px frames. A 14 m tree is about 77 px tall at 244 m
  and about 120 px at 150 m. Thus 1024 is enough past 200 m, and 2048 is
  needed if the impostor starts nearer.

### 2. A camera-facing quad for a Draw

The impostor is a new host pipeline, not a Surface shader and not a mesh.

- It draws 4 vertices per Draw, instanced. Per instance it uses the existing
  `Surface_Instance` (model matrix and tint, engine/shader.odin:65).
- The vertex shader needs the Camera position. The `camera` lane in uniform
  slot 0 exists but the host never sets it (engine/shader.odin:61,
  engine/surface_render.odin:50).
- It picks three frames from the view direction in object space. For each
  frame it projects the view ray onto that frame's plane to get the UV
  (`IMP_VS` in the bench).

### 3. The bake at load

The host bakes the atlas in the Load of the LOD set.

- **The full mesh is not resident.** The Load decodes the set's first mesh
  tier on a worker, uploads it, bakes, then frees it. The full mesh is a
  transient input of the bake, not a resident asset.
- **The upload pass gets a third unit kind.** ADR 0053 has two units: one
  image with its mips, and one mesh buffer (engine/pack_upload.odin:566).
  A bake unit draws as many atlas frames as fit in the 4 ms budget, at
  least one.
- **New host work:**
  - a viewport per atlas cell (the host never calls `sg.apply_viewport`);
  - an offscreen pass with 2 RGBA8 targets of any size
    (`target_layer_make`, engine/render_target.odin:170, can make them);
  - a dilation pass;
  - a GPU mip chain. None exists: Images get mips on the CPU
    (engine/image.odin:139). The leaf alpha must keep its coverage in the
    mips, as `texture_preserve_alpha` does on the CPU
    (engine/image.odin:234). Without it, distant impostors thin out.
- A release pre-bake in scripts/build.roc writes the same atlas as an image
  file. The host uses it if present. ADR 0044 holds.
- An LOD set draws its closest loaded tier until the bake ends.

### 4. Lighting and the Shader contract

The atlas holds the result of the mesh's surface, and the draw lights it.

- Map 1: base colour and coverage. Map 2: object-space normal and depth.
- The bake runs the mesh's `rocco_vertex` and `rocco_surface` hooks and
  writes the Surface fields to the 2 targets.
- The impostor draw reads the atlas into a Surface and calls
  `rocco_lighting`, so a sun change lights the impostor correctly.
- Thus the contract gets two Prelude variants: a bake variant and an
  impostor variant. Both add programs and change no hook, so ADR 0048
  allows them without a new contract version.
- Metallic, roughness and occlusion come from the material constants, not
  from a third map. Add a third map only when a game shows the need.
- **Depth from the atlas** (on in the bench) writes the depth of the
  dominant frame. The impostor then meets the ground and other trees as a
  volume, not a flat card. It writes `gl_FragDepth`, which turns off early
  depth test for impostors. Turn it off in the bench to compare.

### 5. What each Draw field means on the impostor tier

| Field | Meaning on the impostor |
| --- | --- |
| tint | Multiplies the atlas base colour, per instance, as on a mesh. Free. |
| glow | Adds emission at draw time, as on a mesh. Free. |
| material | Does nothing. The bake belongs to the LOD set, not to a Draw. Same rule as a slot the tier lacks (ADR 0058). |
| shader_values | Do not reach the impostor. The bake runs the hooks with default values. |
| casts_shadow | Open: the shadows-per-tier fog patch decides it. |

## Not answered here

- Shadows from impostors, and the fade between tiers (wuunpexp).
- A real host measure of the bake in sokol on the M5 and the i7-9700F.
- WebGPU limits on the bake.
