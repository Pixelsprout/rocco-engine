# Forest tree asset check, 2026-12-18

Question: Do the supplied tree meshes satisfy the forest asset requirements and render with CC0 replacement foliage?

The eight prepared meshes pass bounds, index, material, image, and accessor checks.
Native and WebGPU previews show all four species, both mesh tiers, and four baked impostors.
The source exporter revision remains unknown.
The user confirmed unchanged Ash settings; confirmation of the other preset settings remains pending.

Machine: `Mac.localdomain`, arm64, macOS 27.2.1 (26B131).
Asset commit: `57502fc45a737fbd47d3f93871c65501a3296cf3`.
The host used pinned Odin `dev-2026-11:9a6991685` and Roc `0.1.0-RC2`.
The web check used Chrome `159.0.8154.108` and the pinned Emscripten toolchain.
The [JSON summary](forest-tree-assets-2026-12-18.json) records source hashes, output hashes, scales, counts, and capture hashes.

| Species | LOD0 triangles | LOD1 triangles | LOD0 height | LOD1 height |
| --- | ---: | ---: | ---: | ---: |
| Ash | 11,072 | 4,464 | 20.000 m | 20.266 m |
| Aspen | 7,200 | 2,594 | 16.000 m | 16.189 m |
| Oak | 13,806 | 6,694 | 18.000 m | 18.265 m |
| Pine | 19,392 | 7,648 | 22.000 m | 22.274 m |

Aspen's reduced count rounds to the specified 2.6k.
Each pair uses its full mesh scale to preserve trunk alignment.
Larger reduced cards increase crown bounds slightly.
All leaves use Mask, cutoff 0.5, and double-sided rendering.
Each replacement PNG has 1024-by-1024 RGBA pixels and both opaque and transparent pixels.
Each embedded leaf image matches its standalone PNG exactly.
Every geometry, index, normal, and UV accessor matches the supplied source bytes exactly.

The [asset README](../../examples/forest/assets/meshes/README.md) records presets, reference seeds, scales, preparation steps, credits, and the full MIT notice.
The pinned upstream reference is `dcf309bd86bd521083d9c70f01f2de45fdc7c457`.
The website exports do not establish their exact exporter revision or seed.
The saved reference presets document defaults without proving the website revision.

The replacement foliage uses ambientCG [LeafSet001](https://ambientcg.com/view?id=LeafSet001), [LeafSet016](https://ambientcg.com/view?id=LeafSet016), and [LeafSet019](https://ambientcg.com/view?id=LeafSet019).
The primary [ambientCG license](https://docs.ambientcg.com/license/) confirms CC0 1.0 Universal for these assets.
The replacement leaves use those downloads; they do not reuse the original exported leaf images.

A close Pine check found foliage loss with the source cutoff 0.3.
The mesh retained foliage, but the baked impostor lost most needles.
The prepared Pine uses cutoff 0.5 to match the impostor coverage threshold.
The repeated close capture shows a green crown and branches on the Pine impostor.
The final distant captures show Pine foliage on native and WebGPU.
The impostor has less crown detail than the mesh at close range.
The final LOD set switches to the impostor at 150 m.

## Commands and raw captures

Raw files remain under the ignored folder `docs/evidence/raw/tree-import/`.
The temporary validator and preview sources remain there for local review.
No export script or preview game is committed.

```sh
/private/tmp/forest-image-venv/bin/python docs/evidence/raw/tree-import/validate.py
sh scripts/toolchain.sh run roc scripts/build.roc host
cp docs/evidence/raw/tree-import/all-preview-main.roc examples/forest/main.roc
sh scripts/toolchain.sh run roc scripts/build.roc game forest
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot forest docs/evidence/raw/tree-import/all-native-accepted.png 240
sh scripts/toolchain.sh run roc scripts/build.roc web forest
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot --web forest docs/evidence/raw/tree-import/all-web-accepted.png 300
rm examples/forest/main.roc
```

The validator checks GLB length, accessor bounds, unchanged source accessor bytes, PNG properties, image embedding, and output hashes.
Preparation measured transformed positions and checked index ranges.
`validation.json` and `prepared-all.json` contain the raw results.

The preview places Ash, Aspen, Oak, and Pine from left to right.
Each foreground pair shows LOD0 then LOD1.
Four trees behind the pairs use the final impostor tier at more than 150 m.
An agent read both final captures and confirmed visible foliage and trunks for every species and tier.
The native capture is 960 by 540 pixels.
The WebGPU capture is 960 by 453 pixels.

The close Pine capture is `pine-close-cutoff-half.png`, at 1280 by 720 pixels.
Its left, middle, and right trees show full mesh, reduced mesh, and impostor.
That temporary check used 5 m and 20 m transitions to inspect the impostor near the camera.
The final asset transitions remain 30 m and 150 m.

The fresh native host build and both game builds passed.
The browser log contains `The game is ready.` and a clean game exit.
The importer reports missing bark tangents for the supplied exports and generates them.
The temporary scene draws fallback meshes before its asynchronous load completes.
The final captures show loaded assets.

This check proves asset import and appearance; it does not measure the full forest performance gate.
