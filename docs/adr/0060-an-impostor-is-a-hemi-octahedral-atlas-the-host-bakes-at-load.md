# 0060: An impostor is a hemi-octahedral atlas the host bakes at load

Status: accepted, 2026-12-15. Prototyped for the Forest at distance map
(xh811y3s), ticket nythg6oq. Builds on: ADR 0044, ADR 0048, ADR 0053,
ADR 0058.
Amended by: ADR 0064 (an impostor never casts), for `casts_shadow` and
the shadows an impostor receives.
Amended 2026-12-17: an impostor tier can name its Surface shader.

## Context

ADR 0058 makes the impostor one LOD tier of an LOD set, generated from
the set's first mesh tier. A Load of the set does not load the mesh tiers.
ADR 0044 says a bake is only a speed-up, so the host must be able to make
the impostor from source files.

The prototype (branch `prototype/impostor-tier`, `spikes/impostor-tier/`)
compared four kinds on a 4k-triangle tree in WebGL2: hemi-octahedral with
a 3-frame blend, hemi-octahedral with 1 frame, 8 angles around Y plus a top
view, and crossed cards. It baked each atlas at load.

- The 3-frame octahedral impostor looked closest to the full mesh. The
  1-frame one steps as the view turns. The ring ghosts two trunks between
  angles. The cards show their planes from above.
- A 12 x 12 bake at 2048 took 20 to 75 ms per species in headless Chrome:
  144 draws, then dilation and mips. That is 5 to 17 Frames of 4 ms.
- Two RGBA8 maps with mips take 10.7 MiB per species at 1024 and 42.7 MiB
  at 2048. The engine has no BC compression.

## Decision

- An **impostor** is a camera-facing quad that samples a hemi-octahedral
  atlas of its mesh and blends the three frames closest to the view
  direction. Bake options go in the tier's `impostor` object: `grid`
  (frames per side), `size` (atlas pixels per side), and optional `shader`
  (a Shader asset name, such as `shader/tree`). Without `shader`, the bake
  and impostor draw use the built-in hooks.
- The atlas has two maps: base colour with coverage, and object-space
  normal with depth. Metallic, roughness and occlusion come from the mesh's
  material constants.
  Each source material applies its Mask cutoff before the bake stores unit coverage.
  Atlas filtering and drawing use the common 0.5 threshold.
  This preserves accepted fragments when source materials use different cutoffs.
- **The bake.** A Load of an LOD set bakes its impostor. The Load decodes
  the first mesh tier on a worker, uploads it, bakes, then frees it. The
  full mesh is a transient input of the bake, not a resident asset. If a
  release pre-bake image of the atlas is present, the host uses it and
  skips the bake.
- The upload pass of ADR 0053 gets a third unit kind, the **bake unit**.
  A bake unit draws as many atlas frames as fit in the 4 ms budget, at
  least one. The dilation and the mip chain are bake units too. The mips
  keep the coverage of the base level.
- Until its bake ends, the impostor tier is not loaded, and the ADR 0058
  fallback draws the closest loaded tier.
- **Lighting.** The bake runs the selected shader's `rocco_vertex` and
  `rocco_surface` hooks and writes the Surface fields to the two maps. The
  impostor draw reads the maps into a Surface and calls `rocco_lighting`.
  These are two new Prelude variants. They add programs and change no hook,
  so the contract version stays the same (ADR 0048).
- The LOD Load holds the selected Shader asset. The bake uses its declared
  defaults and the source mesh's imported materials and textures.
  A shader without the required programs logs an error and leaves the
  impostor tier unloaded. Draw overrides do not select the bake shader.
- **Depth.** The impostor always writes the depth that its atlas holds for
  the dominant frame. It meets the ground and other Draws as a volume, not
  a flat quad.
- **Draw fields.** `tint` multiplies the atlas base colour, and `glow` adds
  emission, as on a mesh. A `material` override and `shader_values` do
  nothing on the impostor tier: the bake belongs to the LOD set and uses
  the imported materials and the selected shader's defaults. `casts_shadow` is open.
- The host sets the Camera position in the `camera` lane of uniform
  slot 0, which the impostor vertex stage needs.

## Considered options

- 1-frame octahedral, a ring of angles, or crossed cards. Rejected on the
  look in the prototype, above.
- Bake only when the full mesh is resident. Rejected: the impostor is the
  tier that draws when the full mesh is not resident.
- Require a build-time bake. Rejected: it breaks ADR 0044.
- A third map for occlusion, roughness and metallic. Deferred: 50% more
  memory and no game needs it yet.
- Engine shading only, ignoring Surface shaders. Rejected: an impostor
  would not match its mesh when the mesh uses a Surface shader.
- One atlas per material override. Rejected: memory and bake time grow
  with each variant.
- Depth as a bake option. Rejected: writing depth turns off the early
  depth test for impostor pixels, but the look wins. The Frame budget
  ticket measures the cost.

## Consequences

- The host needs a viewport per atlas cell, an offscreen pass with two
  RGBA8 targets, a dilation pass and a coverage-keeping GPU mip chain.
  None exists today.
- Five species at the default size use about 53 MiB at 1024 or 213 MiB at
  2048. The budget per tier picks the default `size`.
- Shadows from impostors and the fade between tiers stay open on the map.
