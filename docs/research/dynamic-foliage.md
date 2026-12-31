# Which techniques from Real-time Path Tracing of Massive Dynamic Foliage could help Rocco?

Date: 2026-12-18.
Status: Open. This note proposes an experiment. It changes no forest settings.

**Keep the forest benchmark as the baseline.** If the camera pass costs too much, test an earlier switch to the impostor for Aspen first.
Check the crown from several angles before changing other species.

I could read the [abstract](https://www.citedrive.com/en/discovery/real-time-path-tracing-of-massive-dynamic-foliage-51/) and the [authors’ HPG presentation](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf).
I could not retrieve the full [ACM article](https://dl.acm.org/doi/10.1145/3820021).
The slide links below identify the technical sources. The calculations and test proposal are specific to Rocco.

## Choose distances from visible error

The authors estimate how much each simplification changes the plant.
They project the error into pixels to derive switch distances.
Their offline optimizer minimizes memory at an assumed planting density.
At runtime, the renderer adjusts for the actual view and wind.
[Offline selection, slide 23](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=23) and [runtime selection, slide 24](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=24).

Rocco already accounts for scale and vertical field of view in [Draw](../../engine/lod.odin#L74) and [Scatter](../../engine/scatter.odin#L291).
Neither calculation includes framebuffer height or an error estimate for the asset.
At twice the resolution along each axis, the same change spans twice as many pixels.
Start by tuning the existing distances at 1080p.
Keep the 1,500 m cull distance separate from this test.

### How much detail does each atlas view have?

All four [tree sets](../../examples/forest/assets/meshes/README.md#prepared-meshes) use 30, 150 and 1,500 m.
The [fade](../adr/0061-an-lod-fade-is-a-screen-space-dither-over-a-distance-band.md) introduces the impostor over the last 10% of the reduced tier.
At unit scale and a [60° vertical view](../../packages/camera/Camera.roc#L13), that band runs from 135 to 150 m.

I verified the four LOD0 files against the [manifest](../../examples/forest/assets/manifest.json).
For each tree, I combined the branch and leaf POSITION bounds and applied the root scale.
The [bake](../../engine/impostor_bake.odin#L168) and [vertex shader](../../platform/shader-tools/contract-v1/impostor_vertex.glsl) use the box diagonal as the side of the impostor quad.
A 2,048 × 2,048 atlas with 12 views per axis gives each view 170 or 171 texels per side.

For a centred tree, the projected side in pixels is approximately `diagonal × 1080 / (2 × distance × tan(30°))`.
The last column models a trial with the reduced tier ending at 120 m.

| Species | LOD0 diagonal | Reduced triangles | Current fade start, 135 m | Trial fade start, 108 m |
| --- | ---: | ---: | ---: | ---: |
| Aspen | 18.69 m | 2,594 | 130 px | 162 px |
| Oak | 24.90 m | 6,694 | 173 px | 216 px |
| Ash | 26.71 m | 4,464 | 185 px | 231 px |
| Pine | 29.47 m | 7,648 | 204 px | 255 px |

These estimates include transparent space. They measure sampling density.
They cannot predict silhouette error, shading error or frame time.
Aspen gives the most room for an earlier switch, but saves the fewest triangles per tree.
Pine offers the largest triangle saving and the greatest magnification.
The [fragment shader](../../platform/shader-tools/contract-v1/impostor_fragment.glsl) blends three views and writes depth, so a larger impostor can cost more pixel work.

## Test the transition

The authors distinguish silhouette error from changes in shading.
Their temporal denoiser smooths some of those changes. [Slide 16](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=16).
Rocco uses a [repeatable Bayer fade](../adr/0061-an-lod-fade-is-a-screen-space-dither-over-a-distance-band.md).
Keep it during the comparison.

1. Record the [forest tour](../../examples/forest/README.md) with the current settings, with shadows on and off.
2. Change only [Aspen’s second `until`](../../examples/forest/assets/lods/trees/aspen.json) from 150 to 120 m in the trial.
3. Capture the same tree at matching camera positions through both fade bands, from ground level and above.
4. Compare each version with a mesh reference at the same pose. Check the outline, gaps between leaves, crown brightness and changes between consecutive frames.
5. Repeat the tour. Compare p95 frame time, submission cost, fade counts, upload bytes and caster triangles by cascade.

[ADR 0063](../adr/0063-a-scatter-draws-from-a-persistent-buffer-by-group-outside-the-per-draw-path.md) sets the timing targets.
[ADR 0064](../adr/0064-a-shadow-cascade-picks-its-own-tier-and-an-impostor-never-casts.md) explains why an earlier impostor can leave shadow cost unchanged.
Each cascade still needs a mesh caster. If shadows dominate, prioritize the shadow distance test.
Keep the earlier switch only if the timing improvement repeats and the captures show acceptable quality.

## What else transfers?

- **Preserve crown density.** The authors compensate for excess coverage when they project twigs onto several planes. [Slides 10–11](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=10).
  Rocco already [applies each material’s cutoff before baking coverage](../evidence/impostor-mask-coverage-2026-12-18.md).
  Use Pine as a regression case for remaining changes across angles and mip levels.
  The paper’s opacity dither and Rocco’s tier fade solve different problems.
- **Limit updates.** The authors update animated plants and plants changing tiers in a partitioned ray tracing structure. [Slide 17](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=17).
  [Scatter](../evidence/scatter-lod-2026-12-17.md) already reuses static groups and stages individual points for groups across a boundary.
  Check the per-point group count and upload bytes before adding another partition scheme.
- **If wind becomes a goal**, preserve the amount of visible motion as branches lose detail. The authors fit displacement variance after merging bones. [Slides 5–6](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=5).
  Test simple crown sway first. Fade it before the static impostor takes over if the remaining movement is small on screen.

The authors use [ray tracing clusters](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=7) and [opacity micromaps](https://highperformancegraphics.org/2026/_assets/slides/Dietger_slides.pdf#page=9) to reduce geometry storage and ray traversal work.
Their results give no timing estimate for Rocco’s raster passes.
