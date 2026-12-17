# LOD sets

Build the host with `roc scripts/build.roc host`.
Build the example with `roc scripts/build.roc game lod`.

The three Draws name one LOD set. The near tier is a cube. The middle tier is a sphere. The far tier is a cylinder.

The JSON file in `assets/lods/` lists each tier and its distance limit.
Load the LOD set and each mesh tier in your base Pack.
The LOD set does not load its mesh tiers.
Primitives need no Load.

The host scales distance by the largest Draw scale axis and the camera field of view.
The last distance limit culls the Draw.
An unloaded tier uses the nearest loaded tier, with coarser tiers first.
A cascade picks its tier from the cascade's near distance.

Use the Bridge `stats` op to read visible Draws per tier and casters per cascade.
The Spans CSV includes the same counters.

The ground World keeps its Far ground while the near square's Chunk loads.
The grey square is the near mesh. The green squares are Far ground.
Their shared edge has no gap on native or WebGPU.
See [Far ground](../../guide/streaming.md) for the World fields and resource reserve.
The [verification report](../../docs/evidence/far-ground-2026-12-17.md) records the checks.

The orange Draw sits inside the first fade band. Its cube and sphere share complementary screen pixels.
A fade uses sixteen fixed Bayer levels. Repeat Bridge steps keep the same pixels.
Scene depth uses the same coverage. Selection uses the tier with the larger weight.
The last tier fades to nothing before its cull distance.
Bridge `stats` also reports `draws_in_band`.

The four green cubes come from `scatter/shapes`.
The host draws their sealed instance buffer without adding Draw entries.
A Scatter node starts from `Scatter.default` and names the asset id from its Manifest.
Changing its Pose or colours builds a new buffer while the old buffer draws.
Scatter points cast shadows but do not enter selection coverage.

The host reserves 256 simultaneous Scatter placements and 4096 part batches per pass.
If either reserve is exhausted, the host logs the failure once.
The combined Scatter and bake reserves reduce the maximum `capacity.draws` to 272645.

The [Scatter evidence report](../../docs/evidence/scatter-2026-12-17.md) records its checks.

The World also places a Scatter with an authored translation.
The near Chunk's loaded callback reads `Scatter.find` and logs its point count once.
[The callback check](../../docs/evidence/scatter-manifest-2026-12-17.md) records the native result.

The base Load also bakes `lod/bake` and `lod/bake-custom`.
The custom bake uses `shader/BakeProof` with its default width parameter and a cutout Surface hook.
The native check in `checks/impostor-bake` shows both atlas maps and checks mip coverage.
Its Spans capture records one upload unit per Frame to show each bake stage.

[The bake check report](../../docs/evidence/impostor-bake-2026-12-17.md) records atlas output, mip coverage, and upload timings.

The white impostor intersects the ground through its atlas depth.
The small elevated cube casts its reduced-tier shadow across that surface.
The custom cutout uses its authored lighting hook and ignores Draw material and shader values.
The orange sphere shows a mesh-to-impostor fade.
The impostor keeps Draw tint and glow.

`checks/impostor-draw` verifies two persistent instances with independent transforms and tint.
The callback accepts a Surface_Instance buffer, its first record, and its record count.
[The draw report](../../docs/evidence/impostor-draw-2026-12-17.md) records native and WebGPU checks.

The green Scatter also names `lod/scatter`.
Its near cubes change to spheres and then to baked cube impostors.
One point crosses the cube-to-sphere fade band.
Camera groups that cross a tier use one shared transient instance buffer.
Shadow cascades draw whole groups from persistent buffers.
The Bridge `stats` reply includes Scatter points per tier and per cascade.
