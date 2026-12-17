# Forest tree assets

The user supplied the manual exports from [EZ-Tree](https://www.eztree.dev/).
The user confirmed Ash Medium, Aspen Medium, Oak Medium, and Pine Large with unchanged settings and default seeds.
Each species has a full mesh, a reduced mesh, and an LOD set.
The meshes and replacement PNGs are downloaded from the pinned release bundle.
Run `sh scripts/toolchain.sh run roc scripts/tools.roc forest-assets` from the repository root.
The [manifest](../manifest.json) pins the archive URL, SHA-256, and file hashes.
Git tracks the LOD sets, presets, and this provenance notice.
Git ignores downloaded meshes, images, and generated terrain.
No export script is included.

## Source and presets

The checked upstream main revision is `dcf309bd86bd521083d9c70f01f2de45fdc7c457`.
The [upstream presets](https://github.com/dgreenheck/ez-tree/tree/dcf309bd86bd521083d9c70f01f2de45fdc7c457/src/lib/presets) are saved beside the meshes.
The GLBs do not record the deployed website revision or seed.
The reference revision does not establish the exact deployed exporter revision.
The user confirmed unchanged preset settings and default seeds for all four species on 2026-12-18.
The table records seeds from the reference presets; the GLBs contain no independent seed metadata.
The release bundle keeps its original provenance snapshot.
This README records the later confirmation without changing the pinned archive.

| Species | Reference preset | Reference seed | Root scale |
| --- | --- | ---: | ---: |
| Ash | Ash Medium | 36330 | 0.4052038234247795 |
| Aspen | Aspen Medium | 18020 | 0.22768019168479273 |
| Oak | Oak Medium | 35729 | 0.2510873677606594 |
| Pine | Pine Large | 44166 | 0.32109356818265333 |

## Prepared meshes

| Mesh | Triangles | Height (m) |
| --- | ---: | ---: |
| `ash-lod0.glb` | 11,072 | 20.000 |
| `ash-lod1.glb` | 4,464 | 20.266 |
| `aspen-lod0.glb` | 7,200 | 16.000 |
| `aspen-lod1.glb` | 2,594 | 16.189 |
| `oak-lod0.glb` | 13,806 | 18.000 |
| `oak-lod1.glb` | 6,694 | 18.265 |
| `pine-lod0.glb` | 19,392 | 22.000 |
| `pine-lod1.glb` | 7,648 | 22.274 |

LOD0 defines each nominal height.
Both tiers use one root scale to preserve trunk and branch alignment.
Larger reduced leaf cards increase the LOD1 bounds slightly.
Aspen LOD1 has 2,594 triangles, which rounds to the specified 2.6k.
All leaves use Mask transparency and double-sided rendering.
Pine retains its exported cutoff 0.3.
The other species retain cutoff 0.5.
The bake applies each material cutoff before it stores atlas coverage.
The [coverage check](../../../../docs/evidence/impostor-mask-coverage-2026-12-18.md) records the source-cutoff restoration and regression.
The prepared geometry, indices, normals, and UVs match the supplied accessor bytes exactly.
The standalone leaf PNGs also match the embedded replacement images exactly.

The LOD sets live in `../lods/trees/`.
Each uses distances 30, 150, and 1500, with a 12-by-12 impostor atlas at 2048 pixels.
The supplied LOD2 exports are omitted because the last forest tier uses a baked impostor.
The engine finds mesh files directly inside this folder.

## Leaf images and credit

The replacement images use ambientCG assets by Lennart Demes:

- [Leaf Set 001](https://ambientcg.com/view?id=LeafSet001): Ash and Aspen leaf cutouts.
- [Leaf Set 016](https://ambientcg.com/view?id=LeafSet016): Oak leaf cutouts.
- [Leaf Set 019](https://ambientcg.com/view?id=LeafSet019): Pine spray.

ambientCG publishes these assets under [CC0 1.0 Universal](https://docs.ambientcg.com/license/).
The sources are the `1K-PNG` downloads, with Color and Opacity maps combined into RGBA.
The original exported leaf images are replaced completely.
The bark maps retain the EZ-Tree source images under the MIT notice below.

Ash and Aspen use different leaf crops from Leaf Set 001.
Oak uses the upper-left leaf from Leaf Set 016.
Fourteen rotated leaf copies and a painted stem form each hanging broadleaf cluster.
Pine uses the bottom spray from Leaf Set 019, rotated 90 degrees and resized to fit the card.
Each final image is 1024 by 1024 pixels with transparent card margins.
The clusters follow the exported card orientation without changing UVs.
The Aspen material retains its exported yellow tint.

## Preparation checklist

1. Select the named preset on the recorded EZ-Tree revision.
2. Keep the seed fixed for both tiers.
3. Export LOD0 and LOD1 by hand.
4. Measure the full mesh height from its positions.
5. Divide the target height by the full mesh height.
6. Apply that scale to each scene root in both tiers.
7. Combine the CC0 color and opacity maps into leaf card images.
8. Replace the embedded leaf image with the matching PNG.
9. Preserve the geometry and UVs.
10. Preserve each source material cutoff.
11. Check the bounds, indices, triangle counts, and replacement images.
12. Load both tiers and bake each impostor on native and WebGPU.

The user supplied the website exports.
The deployed website revision is unknown.
This checklist cannot establish byte-for-byte export reproduction.
The [asset check report](../../../../docs/evidence/forest-tree-assets-2026-12-18.md) records the preparation checks and preview commands.
The host generates missing bark tangents and reports the source export limitation.

## Upstream notice

The following notice comes from [EZ-Tree's license](https://github.com/dgreenheck/ez-tree/blob/dcf309bd86bd521083d9c70f01f2de45fdc7c457/LICENSE).

MIT License

Copyright (c) 2024 Daniel Greenheck

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
