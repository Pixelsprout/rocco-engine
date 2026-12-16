# 0061: An LOD fade is a screen-space dither over a distance band

Status: accepted, 2026-12-15. Grilled for the Forest at distance map
(xh811y3s), ticket wuunpexp. Builds on: ADR 0027, ADR 0048, ADR 0058,
ADR 0060.
Amended by: ADR 0064 (a shadow cascade picks its own tier), which
replaces the hard shadow switch at the band middle.
Corrected 2026-12-17 (ticket ez4faelt): the web backend is WebGPU, not
WebGL2. The sample mask reason now rests on MSAA, not on WebGL2.

## Context

ADR 0058 makes the tier pick a pure function of the Camera distance, with
no memory per Draw, and leaves the fade to hide the switch. A Draw id is
optional (ADR 0045), and a repeat Bridge step must give the same pixels.

The engine has no TAA and no Frame counter in any shader. MSAA is 4x, with
no alpha-to-coverage. A game can turn MSAA off, and the web has only 1 or
4 samples per pixel. The 116-byte instance
layout has no spare lane. Shipped engines fade LOD tiers with a screen-door
dither (Unity URP, Unreal, Godot) and often keep the shadow tiers apart
(research note on branch research/forest-lod-impostors).

## Decision

- **Band.** An LOD fade runs over a band of the scaled Camera distance that
  ends at the finer tier's `until`: from `0.9 * until` to `until`. The band
  never starts before the previous tier's `until`. The last tier fades to
  nothing over its own band, so the cull distance stays exact. The width is
  fixed in the host; the LOD set gets no `fade` field yet.
- **Weight.** In the band, the finer tier's weight `w` falls from 1 to 0
  and both tiers draw. `w` is a pure function of the distance, so a repeat
  Bridge step gives the same pixels.
- **Pattern.** A 4x4 Bayer pattern from `gl_FragCoord`, fixed on screen,
  with no per-Frame offset and no texture. The finer tier keeps the pixels
  where the pattern is below `w`, and the coarser tier keeps the rest. Each
  pixel goes to exactly one tier.
- **Data.** The host quantises `w` to 16 levels and puts it in the
  instancing batch key. It writes `+w` for the finer tier and `-w` for the
  coarser tier in the free lane `environment_params.w` of the per-batch
  fragment uniforms. 0 keeps every pixel, as before.
- **Alpha modes.** A fading Opaque part draws through the single-sided Mask
  pipeline with cutoff 0, so Draws outside a band keep the no-discard
  path. A Mask pixel must pass both the cutoff and the dither. A Blend part
  does not dither: it multiplies alpha by `w` or `1 - w`.
- **Where.** The dither test sits in each pass `main()`, beside the Mask
  discard: the Surface shader colour programs, the built-in programs in
  `basic.glsl` and the impostor programs. Hooks cannot see it or turn it
  off.
- **Other passes.** The Shadow and selection passes do not dither. In a
  band they draw the one tier with `w >= 0.5`.
- **Load.** The band applies only between two loaded tiers. A fallback
  tier (ADR 0058) draws at full weight, and an impostor whose bake ends
  appears with no fade.
- **Contract.** The change is additive (ADR 0048): the contract version
  stays 1. An old Shader asset ignores the lane, so in a band both of its
  tiers draw in full.
- The render diagnostics count the Draws inside a fade band.

## Considered options

- A fade over a fixed time after the pick changes. Rejected: it needs
  memory per Draw, which ADR 0058 rejected for hysteresis.
- A band centred on `until`, or past it. Rejected: a tier would draw past
  its own `until`, and the cull would not be exact.
- A hash of object-space or world-space position, as the village grass
  does. Rejected: the two tiers' surfaces differ, so the patterns are not
  complementary and holes appear.
- A blue-noise texture. Rejected: a new binding is a breaking change.
- A per-Frame pattern offset. Rejected: no TAA resolves it, and a repeat
  Bridge step would differ.
- The sample mask for a finer dither. Rejected: it works only with MSAA
  on, and the fade must also work with samples `Off`. One path on every
  backend is simpler.
- A new instance attribute for the weight. Rejected: it grows the stride
  for every Draw and is a breaking change.
- Dithering both tiers in the Shadow pass (URP). Rejected for now: it
  doubles the casters in a band and moves Opaque parts off the
  position-only shadow path. The shadow can pop at the band's middle.
- A new Opaque program with a dither discard. Rejected: the Mask pipeline
  with cutoff 0 does the same with no new program.

## Consequences

- In a band a Draw costs two tiers of Main-pass work, and a fading Opaque
  part takes the Mask path. The frame budget ticket measures it.
- The Bayer pattern is visible on a fading tree while the Camera moves.
- Shadow tiers per cascade stay open on the map and may replace the hard
  switch.
- ADR 0048's warning for a Prelude mismatch is not built, so an old Shader
  asset draws both tiers in a band with no message.
