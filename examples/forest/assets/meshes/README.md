# Forest tree assets

## Ash Medium

The user supplied these exports from https://www.eztree.dev/.
The user confirmed the Ash Medium preset with unchanged settings, including the seed.
The upstream preset seed is `36330`.
The reference revision checked on 2026-12-18 is `dcf309bd86bd521083d9c70f01f2de45fdc7c457`.
The GLBs do not record their export revision.
The reference revision does not establish the exact deployed exporter revision.
The checked [preset](https://github.com/dgreenheck/ez-tree/blob/dcf309bd86bd521083d9c70f01f2de45fdc7c457/src/lib/presets/ash_medium.json) is saved beside these meshes as `ash-preset.json`.

| File | Triangles | Height |
| --- | ---: | ---: |
| `ash-lod0.glb` | 11,072 | 20.000 m |
| `ash-lod1.glb` | 4,464 | 20.266 m |

Both root nodes use the scale `0.4052038234247795`.
LOD0 defines the nominal 20 m height.
LOD1 uses the same scale to preserve the trunk and branch alignment.
Its larger leaf cards extend the crown slightly.
The imported leaves use Mask transparency with cutoff 0.5 and double-sided rendering.

The source `tree.glb` has the same geometry as `tree_LOD0.glb`.
The source LOD2 has 2,036 triangles.
The forest specification uses LOD0, LOD1, and a baked impostor, so LOD2 is not included.
The LOD set uses distances 30, 150, and 1500, with a 12-by-12 atlas at 2048 pixels.

Preparation used a temporary local script to add root-node scales.
No export script is included in the repository.
The geometry buffers and embedded textures are unchanged.

## Engine check

A temporary native scene loaded both mesh tiers and baked the 2048-pixel impostor.
The Bridge captured 120 steps at a 1920-by-1080 framebuffer.
An agent inspected the capture and confirmed foliage, trunk geometry, shadows, and the distant impostor.
The importer generated missing tangents for the bark normal map and reported that warning.
Raw inspection data, the capture, and the log are in `docs/evidence/raw/tree-import/`.

## Pending export requirements

The original embedded leaf image remains in these prepared files.
Its CC0 source is unverified, and the specified replacement is not complete.
No ambientCG replacement or credit is claimed.
The exact deployed EZ-Tree exporter revision remains unverified.
Aspen Medium, Oak Medium, and Pine Large exports are also outstanding.
The export ticket remains open.

## Upstream notice

The following notice comes from [EZ-Tree's license](https://github.com/dgreenheck/ez-tree/blob/main/LICENSE).
It does not establish a separate CC0 source for the embedded leaf image.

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
