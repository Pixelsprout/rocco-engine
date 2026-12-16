# Research: Tree meshes for the forest example and their licence

Date: 2026-12-16.
Status: open. Feeds the Forest at distance map (dex `xh811y3s`) and the tier budget ticket. Research ticket: dex `ffmq944s`.

## Question

Where can `examples/forest` get 3 to 5 tree species as source meshes that the repo may commit to a public git repo? For each candidate source, the note gathers:

1. The licence text and its terms for a public repo: attribution, redistribution of raw files, share-alike.
2. The triangle count of each tier, or of the mesh to reduce.
3. The file format, and whether the host's glTF importer reads it.
4. The texture sizes.
5. Whether the trunk base sits at the origin with Y up.

## The target these facts feed

From the ticket brief and the ADRs, not decided here:

- About 100,000 trees on a 2 km x 2 km World, at 60 FPS on an Apple M5 and an i7-9700F.
- Tiers: a full mesh, a reduced mesh and a baked hemi-octahedral impostor. An LOD set lists mesh names per tier ([ADR 0058](../adr/0058-an-lod-set-is-a-pack-asset-the-host-picks-a-tier-from.md)). The asset build has no mesh simplifier, so the author supplies both meshes, or the source ships them.
- "A Blend part of a tier mesh that a Scatter places draws nothing" ([ADR 0063](../adr/0063-a-scatter-draws-from-a-persistent-buffer-by-group-outside-the-per-draw-path.md)). So leaves must be Mask (alpha-tested).

Lines marked "Derived" are arithmetic or a reading of the cited facts. No source states them.

## What the host's importer reads

Source: `engine/gltf.odin` and [guide/assets.md](../../guide/assets.md), "Meshes from glTF" and "Alpha modes and glass".

- Only binary glTF 2.0: "A mesh file is a binary glTF (`.glb`) file" in `assets/meshes/`. The loader checks the `glTF` magic and version 2, and reads one JSON chunk and one BIN chunk.
- Every buffer view must be buffer 0, the GLB BIN chunk. A `.gltf` with an external `.bin` does not load as is.
- Textures: only a PNG embedded in the BIN chunk draws. A JPEG gives the note "a texture is a JPEG, so it draws without that texture; export PNG". An image with a `uri` gives "a texture is not an embedded PNG, so it draws without that texture".
- `POSITION`, `NORMAL`, `TEXCOORD_0` and `TANGENT` must be float32. The loader has no `KHR_mesh_quantization`, Draco or meshopt decode. Every primitive must have `NORMAL`.
- A mesh holds at most 65,535 vertices, summed over all its primitives (`GLB_MAX_VERTICES`). Past that, the file fails with `Too_Many_Vertices`.
- At most 16 textures per mesh draw.
- `alphaMode` selects Opaque, Mask or Blend. Mask cuts pixels below `alphaCutoff`, default 0.5. "A double-sided Mask part draws both faces."
- A normal-mapped primitive without `TANGENT` draws with host-made tangents and logs `Generated_Tangents`.
- The loader reads `KHR_materials_unlit`, `KHR_materials_emissive_strength` and `KHR_materials_transmission`. It does not check `extensionsRequired`.

Derived: each source below needs one of two steps before the host reads it. Either the source already ships `.glb` with embedded PNG, or a repack step (Blender, or a glTF tool) writes one.

## 1. EZ-Tree (procedural generator, MIT)

Sources: [dgreenheck/ez-tree](https://github.com/dgreenheck/ez-tree) at commit `dcf309b` (2026-07-16), its [LICENSE](https://github.com/dgreenheck/ez-tree/blob/main/LICENSE), [CHANGELOG.md](https://github.com/dgreenheck/ez-tree/blob/main/CHANGELOG.md), [textures/LICENSE.md](https://github.com/dgreenheck/ez-tree/blob/main/src/app/public/textures/LICENSE.md), and the live demo at [eztree.dev](https://www.eztree.dev).

Licence:

- Code: MIT, "Copyright (c) 2024 Daniel Greenheck". The condition: "The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
- Bark textures: "sourced from ambientcg.com and are released under the Creative Commons CC0 1.0 Universal license". Eleven sets, `Bark001` to `Bark015`.
- Leaf textures: "The leaf textures in `leaves/` are bundled with the EZ-Tree demo app and are licensed under the project's own license (see repository LICENSE)." So they are MIT.
- No share-alike term. MIT permits redistribution with the notice.
- Derived: a committed GLB that embeds an EZ-Tree leaf texture carries MIT material, so the repo keeps the MIT notice beside it. The repo states no licence for generated geometry. See Not found.

Species and tiers:

- Presets: Ash, Aspen, Oak and Pine, each Small, Medium and Large, plus three bushes and a trellis (`src/lib/presets/index.js`).
- Version 2.0.0 (2026-07-16) adds `Tree.generateLODs` and `Tree.createGeometry(detail)`. "All levels are meshed from a single skeleton, so the silhouette is identical across levels". The default levels "reduce to ~40% of the full triangle count at 100 units and ~20% at 250 units".
- The demo has "Export GLB (Full Detail)" and "Export LODs (ZIP)", which "downloads one GLB per LOD level" (CHANGELOG). The live demo's bundle has the "Export LODs (ZIP)" button. The export calls `GLTFExporter.parse(group, ..., { binary: true })` once per level, into `tree_LOD0.glb` to `tree_LOD2.glb` (`src/app/ui.js`).
- npm still lists `1.1.0` as latest, which has no LOD API ([registry](https://registry.npmjs.org/@dgreenheck/ez-tree)).

Triangle counts, measured by this note: `createGeometry` with each `Tree.defaultLODLevels` detail, run under Node with three.js 0.170.0, on each preset's own seed.

| Preset | LOD0 tris (bark + leaves) | LOD1 tris | LOD2 tris | LOD0 vertices | Bounds min to max (x, y, z) |
| --- | --- | --- | --- | --- | --- |
| Ash Medium | 20,000 (9,120 + 10,880) | 8,566 | 4,156 | 28,399 | (-27.3, 0, -23.5) to (33.3, 83.7, 34.6) |
| Ash Large | 21,512 (11,832 + 9,680) | 8,968 | 4,346 | 28,098 | (-40.4, 0, -37.1) to (30.9, 95.8, 45.0) |
| Aspen Medium | 7,200 (5,088 + 2,112) | 2,594 | 1,200 | 7,600 | (-13.8, 0, -14.5) to (14.8, 70.3, 16.9) |
| Oak Medium | 13,806 (3,166 + 10,640) | 6,694 | 3,782 | 24,060 | (-26.7, 0, -27.5) to (22.0, 71.7, 20.7) |
| Oak Large | 22,566 (12,006 + 10,560) | 9,240 | 5,364 | 30,104 | (-45.4, 0, -41.1) to (47.2, 108.1, 35.3) |
| Pine Medium | 19,872 (10,032 + 9,840) | 8,248 | 3,456 | 26,111 | (-14.9, 0, -16.7) to (14.0, 51.1, 13.3) |
| Pine Large | 19,392 (12,192 + 7,200) | 7,648 | 3,012 | 22,217 | (-23.1, 0, -20.7) to (18.9, 68.5, 23.6) |

- LOD1 keeps every 3rd section ring, 0.75 of the radial segments and every 2nd leaf at 1.25 scale. LOD2 keeps every 6th ring, 0.4 of the segments, every 2nd leaf at 1.3 scale, and single billboards in place of double (`Tree.defaultLODLevels`).
- Derived: LOD1 is 36% to 48% of LOD0, and LOD2 is 15% to 27%. Every level is under the 65,535-vertex limit.

Format and materials:

- Leaves: `MeshStandardMaterial` with `side: THREE.DoubleSide` and `alphaTest` from the preset: 0.5 for ash, aspen and oak, 0.3 for pine. three.js `GLTFExporter` writes `alphaMode: 'BLEND'` only for `material.transparent`, else `'MASK'` with `alphaCutoff = material.alphaTest` when `alphaTest > 0`, and `doubleSided: true` for `DoubleSide` (`GLTFExporter.js`, three.js 0.170.0, lines 1623 to 1640). So leaves export as double-sided Mask.
- Bark: metalness 0, roughness 1, with colour, normal and roughness maps when textured. It has no `TANGENT`, because three.js geometry has none, so the host logs `Generated_Tangents`.
- Images: the exporter encodes an image as `map.userData.mimeType`, default `image/png`. The demo loads textures with `THREE.TextureLoader`, which sets no mime type. So the bark JPEGs embed as PNG.
- Texture sizes: leaf PNGs are 1024 x 1024 palette PNGs. The ambientCG bark sets are "1K-JPG"; `Bark001` colour is 512 wide by 1024 high.
- The branches carry a custom `windFactor` attribute. Derived: the exporter writes it as a custom attribute, and the host's loader reads only the attributes it names.

Origin and axis:

- The root branch starts at `new THREE.Vector3()` and grows along +Y. Every preset's minimum Y is 0.00. three.js is Y up.
- Units: Ash Medium is 83.7 units tall. Derived: a 20 m ash needs a scale of about 0.24, set in Blender or in the Draw.

## 2. Quaternius Stylized Nature MegaKit, Standard edition (CC0)

Sources: [quaternius.com pack page](https://quaternius.com/packs/stylizednaturemegakit.html), [itch.io page](https://quaternius.itch.io/stylized-nature-megakit), [OpenGameArt mirror](https://opengameart.org/content/stylized-nature-megakit) of the Standard zip (104.1 MB), and the `License_Standard.txt` inside that zip.

Licence:

- `License_Standard.txt`: "License: CC0 1.0 Universal (CC0 1.0) Public Domain Dedication". The pack page: "Free to use in personal, educational and commercial projects. (CC0 License)".
- CC0 needs no attribution, permits redistribution of raw files, and has no share-alike.
- The Standard edition "only contains a portion of the models (68/116)". Pro has all models. Source adds Unity, Unreal and Godot projects and `.blend` files. Pro and Source are paid ($9.99 and $14.99 on itch.io).

Species and counts, measured by this note from the Standard zip's `glTF/` folder:

| Model family | Variants | Triangles per variant | Vertices per variant | Height (units) |
| --- | --- | --- | --- | --- |
| CommonTree (broadleaf) | 5 | 3,182 to 6,265 | 4,873 to 9,458 | 6.8 to 9.2 |
| Pine | 5 | 1,646 to 4,964 | 2,315 to 6,573 | 7.1 to 10.0 |
| TwistedTree | 5 | 9,134 to 10,104 | 13,407 to 15,647 | 15.5 to 18.8 |
| DeadTree (no leaves) | 5 | 5,648 to 6,557 | 7,499 to 8,635 | 9.2 to 16.1 |

- Example split: CommonTree_1 has 4,345 bark and 1,920 leaf triangles. Pine_1 has 3,177 bark and 770 leaf triangles.
- Cross-check: Poly Pizza lists the Quaternius "Pine" at [poly.pizza/m/Zt62gceKXZ](https://poly.pizza/m/Zt62gceKXZ) with `"Tris":3648` and `"Licence":"CC0 1.0"`. Pine_2 has 3,648 triangles.
- No reduced mesh ships. The pages do not mention LODs.

Format and materials:

- Formats: FBX, OBJ and glTF. The glTF is `.gltf` JSON with one external `.bin` and external PNG files, written by "Khronos glTF Blender I/O v4.0.44".
- Leaves and bark are `alphaMode: MASK`, `alphaCutoff: 0.2`, `doubleSided: true`.
- Bark has a normal map and no `TANGENT`. Attributes are float32 `POSITION`, `NORMAL`, `TEXCOORD_0` and `COLOR_0`.
- Textures, all 8-bit PNG: bark colour and normal maps 2048 x 2048 RGBA. `Leaves_NormalTree_C` and `Leaves_TwistedTree_C` 1024 x 1024 RGBA. `Leaf_Pine_C` 2048 x 2048 RGBA.
- Derived: the host does not read these files as shipped. A repack to `.glb` with embedded PNG is needed, but no geometry change.

Origin and axis:

- Y up. The bark vertices below y = 0.3 centre within 0.04 units of x = 0, z = 0 in each family's first variant. Roots dip to y = -0.24 (y = -0.34 for DeadTree, -0.20 for TwistedTree).

## 3. Kenney Nature Kit (CC0)

Sources: [kenney.nl/assets/nature-kit](https://kenney.nl/assets/nature-kit) and the `License.txt` in its download, "Nature Kit (2.1)", created 2020-04-29.

Licence:

- "License: (Creative Commons Zero, CC0)". "This content is free to use in personal, educational and commercial projects. Support us by crediting Kenney or www.kenney.nl (this is not mandatory)".

Species and counts, measured by this note from `Models/GLTF format/`:

- 330 assets, 66 `tree_*.glb` files: broadleaf (default, oak, fat, plateau, simple, small, tall, thin, detailed, blocks, cone), pine (Default, Ground, Round, Small, Tall), and palm. Most have `_dark` and `_fall` colour variants.
- Triangles per tree: 50 (`tree_fat`) to 456 (`tree_thin_dark`). `tree_detailed` has 402 triangles and 2,274 vertices.
- Four pine pairs differ only in detail: `tree_pineTallA` 78 and `tree_pineTallA_detailed` 134 triangles, B 78 and 166, C 98 and 154, D 98 and 170. They share bounds.

Format and materials:

- `.glb` with one buffer, written by "UniGLTF-1.27". Attributes are float32.
- No textures. Each material is a flat `baseColorFactor`, `OPAQUE`, with `metallicFactor: 1` and `roughnessFactor: 1`. `extensionsUsed` lists `KHR_materials_unlit`, but no material in `tree_oak.glb` uses it.
- Leaves are closed opaque shapes, not cards. There is no Mask part.

Origin and axis:

- Y up. The mesh node has `translation: [0, -0.05, 0]`, so the base is at y = -0.05. Trees are 0.86 to 2.03 units tall.

## Candidates checked and not ranked

### Poly Haven (CC0)

Sources: [polyhaven.com/license](https://polyhaven.com/license), the [Poly Haven API](https://api.polyhaven.com/assets?t=models), and the `.gltf` JSON of three trees.

- Licence: "Our assets are all licensed as CC0". "You can redistribute them, share them around, include them when sharing your own work, or even in a product you sell." "You do not need to give credit".
- Trees in the API: Fir Tree 01, Pine Tree 01, Jacaranda Tree, Island Tree 01 to 03, Tree Small 02, Quiver Tree 01 and 02, Searsia Burchellii, Searsia Lucida, Othonna Cerarioides, and saplings. Most have `"lods": true`.
- The 1k glTF of Jacaranda Tree has one node, `jacaranda_tree_LOD0`, with 3,863,832 triangles and 3,680,496 vertices. Fir Tree 01 holds three trees of 4,176,819, 2,300,624 and 505,494 triangles, each named `_LOD0`. Quiver Tree 01 has 150,124 triangles and 88,548 vertices.
- Leaf materials are `alphaMode: BLEND`. Textures are external JPEGs (`.jpg`, `image/jpeg`) at 1k, 2k, 4k and 8k. The alpha is a separate `leaves_alpha` map.
- Fir Tree 01 lists `KHR_texture_transform` in `extensionsRequired`.
- Y up, base near y = 0. Jacaranda is 19.3 units tall.
- The API `polycount` for Jacaranda is 312,356, and the asset page says "312K" tris. The glTF holds 3.86 M.
- Derived: every glTF checked fails the 65,535-vertex limit, its leaves are Blend, and its textures are JPEG. Only LOD0 is in the glTF. The other LODs are likely in the `.blend` (180 MB at 1k for Jacaranda). This note did not open it.

### Others

- ambientCG: CC0 ("You can include the raw files in your project", [licence](https://docs.ambientcg.com/license/)). Its model list for "tree" has no tree models. It supplies the EZ-Tree bark textures.
- Poly Pizza: an index of low-poly models. Each page states a licence, such as "CC0 1.0", and a triangle count. The Quaternius models it hosts are the MegaKit ones above. Its FAQ URL returned 404.

## Not found

- The Quaternius Pro and Source editions: their tree list and whether they hold LODs. The paid download was not opened. The itch.io free-download flow was not used.
- Poly Haven per-LOD triangle counts, and what the API `polycount` counts. Both need the `.blend`.
- A statement in the EZ-Tree repo on the licence of generated meshes. Only the code and texture licences are stated.
- Real-world units for EZ-Tree presets. The repo calls them "units".

## What this means for the open decisions

This section lists options and trade-offs. The ticket asks for a ranking, so the table gives one, with its reasons.

| Rank | Source | Licence | Species | Full / reduced triangles | Format for the host | For | Against |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | EZ-Tree, exported per LOD | MIT (code, leaves), CC0 (bark) | 4: ash, aspen, oak, pine | LOD0 7,200 to 22,566; LOD1 2,594 to 9,240; LOD2 1,200 to 5,364 | `.glb`, embedded PNG, Mask leaves | Ships the reduced meshes from one skeleton. Base at origin, Y up. Deterministic from a seed and preset | Procedural look. Needs scale, about 0.24. MIT notice in the repo. LOD export is in the demo and 2.0.0 source, not on npm. Host-made bark tangents |
| 2 | Quaternius Stylized Nature MegaKit, Standard | CC0 | 3 with leaves (common, pine, twisted) plus dead | Full 1,646 to 10,104; no reduced mesh | `.gltf` + `.bin` + PNG; repack to `.glb` | Hand-made stylized art. Mask leaves at cutoff 0.2. PNG textures. Origin, Y up. Heights of 7 to 19 units read as metres | Author makes every reduced mesh. Repack step. 2048 bark maps. Host-made bark tangents. Mask on bark too |
| 3 | Kenney Nature Kit | CC0 | Many shapes; broadleaf, pine, palm | 50 to 456; pine `_detailed` and plain pairs, 134 to 170 against 78 to 98 | `.glb` as is | Loads with no repack. Tiny meshes. Pine pairs could serve as full and reduced | No Mask leaves and no textures, so it does not test the Mask path. `metallicFactor: 1` reads as metal. About 1 to 2 units tall |

Inputs for the tier budget ticket:

- Derived: at 100,000 trees, LOD0 counts of 7,200 to 22,566 give 0.72 G to 2.26 G triangles if every tree drew its full mesh. That is the reason for the reduced and impostor tiers, not a frame estimate.
- Derived: EZ-Tree LOD1 is 36% to 48% of LOD0, so its reduced tier is a fixed ratio unless the tier budget ticket passes custom `detail` values to `createGeometry`.
- Derived: Quaternius full meshes, 1,646 to 10,104 triangles, are close to the EZ-Tree LOD1 range (2,594 to 9,240), not the LOD0 range.
- A mixed set is possible: all three are CC0 or MIT, and none is share-alike.
