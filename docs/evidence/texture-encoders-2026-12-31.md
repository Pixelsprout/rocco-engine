# Texture encoders on the village's textures (2026-12-31)

Question: which encoder and which block format can the host use to convert the
textures of a `.glb` file, and how long does it take? For 5woo1r56 and
[ADR 0085](../adr/0085-the-host-imports-glb-textures-and-keeps-a-copy.md).

Machine: Apple M5, 10 cores, macOS 27.2. Rocco commit: 4840b5e7.
Input: the 53 unique textures of `examples/village/assets/**/*.glb`, 182 Mpixel,
or 243 Mpixel with mips.

## Result

The `bc7f` encoder of basis_universal converts all 53 textures with their mips to
BC7 in 0.17 s on 10 threads, or 1.14 s of CPU time on one thread.

PSNR is in dB at level 0. A higher number is closer to the source.

| Encoder | Median s (runs) | Opaque | Mask | Blend | Normal | ORM |
|---|---|---|---|---|---|---|
| basis_universal, bc7f, default | 0.17 (15) | 52.3 | 51.1 | 49.5 | 45.8 | 52.4 |
| basis_universal, bc7e veryfast | 4.1 (7) | 55.4 | 53.1 | 51.7 | 45.7 | 53.5 |
| basis_universal, bc7e basic | 18.1 (3) | 56.7 | 53.8 | 52.0 | 47.4 | 57.7 |
| ISPC Texture Compressor, ultrafast | 0.78 (7) | 52.9 | 51.2 | 49.0 | 40.8 | 49.6 |
| ISPC Texture Compressor, fast | 15.2 (3) | 55.4 | 53.2 | 51.4 | 46.1 | 52.4 |
| BC1, BC3, BC5, and bc7f for ORM | 0.07 (sum of 4 medians) | 44.2 | 44.9 | 45.8 | 49.9 (XY) | 52.4 |

The load average was 1.3 to 3.6 before the runs. The spread of the BC7 runs was under
6%.

| Files, all mips | Raw | LZ4 | zstd-1 |
|---|---|---|---|
| BC7 | 243 MB | 148 MB | 127 MB |
| BC1, BC3, BC5 and BC7 | 202 MB | 125 MB | 108 MB |

LZ4 unpacks the BC7 set in 31 ms on one thread.

## What the crops show

- Opaque and ORM in BC7: no visible difference.
- Opaque in BC1: slight colour noise in the birch bark.
- Mask: a few grey texels at a leaf edge. 0.016% of the texels change side at the cutoff.
- Blend: a faint grey patch of a few texels outside one leaf edge.
- Normal: the birch bark is near noise, and BC7 changes many of its texels a little.

## Versions

- basis_universal 820d071034, Apache-2.0
- bc7enc_rdo b9438627ee, MIT or public domain, `bc7e.ispc` Apache-2.0
- ISPCTextureCompressor 79ddbc9033, MIT, archived in 2024
- etcpak c1339e71a1
- ISPC 1.32.0

## Commands

`bench/build.sh` builds the encoders and `bench/q7.sh` runs the quality pass. They are with
the crops in `docs/evidence/raw/texture-encoders-2026-12-31/` on the owner's Mac. Git
ignores that folder.

## Not checked

- The village in the game with these textures, and its load time with them.
- Speed on Linux and Windows. The basis_universal files compile for both with zig, but
  nobody ran them there or built them with MSVC.
- An upload of BC7 on D3D11, GL or WebGPU. On Metal, a 1008x981 BC7 texture with mips
  passed the API validation.
