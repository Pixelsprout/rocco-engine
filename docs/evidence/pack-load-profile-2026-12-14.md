# Where one Pack Load spends its time

## Question

Where does a mesh Load spend its time in a release build? Which stages can run off the main thread, and which cost the most? The world streaming map's threading model ticket waits for this answer.

## Result

Texture work costs almost all of the time. Work that must stay on the main thread costs less than 1 %.

| Stage | Round 1 (ms) | Share | Thread |
| --- | ---: | ---: | --- |
| PNG decode (`png_decode`) | 11 116 | 61 % | worker |
| Mip chain (`texture_build` in `glb_texture`) | 4 106 | 22.5 % | worker |
| SHA-256 texture key (`texture_image_key`) | 1 983 | 10.9 % | worker |
| Second mip chain for alpha cutoff | 491 | 2.7 % | worker |
| File read | 193 | 1.1 % | worker |
| Geometry (glTF walk, tangents, parts) | 172 | 0.9 % | worker |
| glTF JSON parse | 3 | 0 % | worker |
| Mesh table bookkeeping | 23 | 0.1 % | main |
| GPU image and sampler create (`sg_make_image`, `sg_make_view`, `sg_make_sampler`) | 103 | 0.6 % | main |
| GPU buffer create (`sg_make_buffer`) | 6 | 0 % | main |
| **All 93 meshes** | **18 210** | | 99.2 % worker |

The three rounds agree within 3 % (18.2 s, 18.2 s, 18.7 s).

- The median mesh costs 159 ms. The heaviest meshes cost about 580 ms each: 23 MB of glb with nine 2048 x 2048 PNG textures (37.75 Mtexel).
- Grass meshes cost about 3 ms each.
- The 93 meshes hold 738 MB of glb, 320 textures and 1166 Mtexel.

### Most decode work is thrown away

The texture cache (texture sharing, 2026-11-06) shares a GPU image between textures with equal pixels. It finds the match only after the decode, the mip chain and the SHA-256.

- 77 of the 93 meshes create no new GPU image: every texture they decode is already in the cache.
- Those 77 meshes spend 13.6 s (73 % of all Load time) on decode, mip chains and hashes that the cache then discards.
- A cache key read before the decode, such as a hash of the PNG bytes, would skip that work.

### Main-thread cost per mesh

- The largest main-thread cost for one mesh is 19.9 ms. That mesh creates nine new 2048 x 2048 images with full mip chains.
- One such image costs about 2.1 ms to create. The cost is the CPU copy of about 22 MB into the Metal texture.
- A per-Frame upload budget of 4 to 5 ms must split a mesh at the texture, not at the mesh.

### Frames

- The village sends one Pack Load per step, and the catch-up loop runs 12 steps in one Frame. Frames 2 to 9 last 0.9 s to 4.9 s.
- The render Span does not grow after a Frame that uploads (p50 5.7 ms, max 7.7 ms in rounds 1 and 2). The GPU does not defer upload cost into later Frames in a way the CPU sees.
- Round 3 shows five render Spans of 11 to 16 ms after the Loads end. Another game ran in the second machine slot during the runs; that is the likely cause.

## Method

- Machine: Apple M5, 10 cores, 16 GB, on AC power. Release host with Spans (`-o:speed`). macOS Metal.
- The other machine slot ran another game ("cliffs") for the whole run.
- Prototype commit `6b4372e` on branch `prototype/pack-load-profile`. It adds timers around each stage in `engine/mesh_load.odin`, `engine/gltf.odin`, `engine/texture_cache.odin` and `engine/mesh.odin`, and prints one CSV line per mesh to stderr.
- Commands, from the prototype worktree:

```sh
sh scripts/toolchain.sh run roc scripts/build.roc inputs --release
sh scripts/toolchain.sh run roc scripts/build.roc host --release --spans
sh scripts/toolchain.sh run roc scripts/build.roc game village
cd examples/village
ROCCO_ASSETS=$PWD/assets ROCCO_SPANS_CSV=roundN.spans.csv ROCCO_EXIT_AFTER_FRAMES=400 \
  taskpolicy -a ./village.bin --retina-1080 2> roundN.log
```

- Three rounds, 5 s apart, with a warm file cache.
- "Geometry" is the `glb_parse` time minus JSON, PNG decode and mip chain. "GPU image" includes the sampler create; a cache hit still creates a sampler.
- Raw logs and Spans CSVs: `docs/evidence/raw/world-streaming/pack-load-profile/` (not in git). Numbers: [pack-load-profile-2026-12-14.json](pack-load-profile-2026-12-14.json).
