# 0050: Every Image has a mip chain, and its linear copy keeps 16 bits

Status: accepted, 2026-12-01. Grilled in Images that hold data (kzbkri59).

## Context

ADR 0024 gave an Image one level, because UI icons draw near their own
size and mipmaps blur pixel art. Surface shaders now sample Images too. A
tiling ground texture shimmers at a distance, so the unicorn game plans to
keep its tiling layers in .glb files for their mipmaps. The host decodes
every PNG to 8 bits, so the game packs each 16-bit height into R and G and
samples it with four nearest taps.

Each Image uploads two copies: an sRGB copy, and a linear copy with no edge
bleed. A texture declaration's `colour_space` picks the copy. The host
loads an Image before any Surface shader binds it, so a choice made at
load cannot come from a declaration.

## Decision

- When the host loads an Image, it makes a full mip chain on the CPU for
  both copies. The sRGB chain averages in linear light. No Import setting
  turns this on or off. A Bake can make the chains for shipped output
  later (ADR 0044).
- UI Panels, particle sprites and Material override textures read level 0
  only, so nothing that draws now changes.
- A texture declaration's `sampler_policy` takes an optional `mip`:
  `nearest` or `linear`. With `mip`, `sample_NAME` in the fragment stage
  uses the GPU's LOD. Without it, `sample_NAME` reads level 0. The vertex
  stage always reads level 0. `sample_NAME_grad(uv, dx, dy)` is for code
  in non-uniform flow.
- `sampler_policy` takes an optional `anisotropy` from 1 to 16, with 1 as
  the default. A value above 1 needs linear `min`, `mag` and `mip`.
- An Image that holds data, such as heights, is an Image and not a new
  kind. A declaration binds it with `colour_space: "linear"`.
- The linear copy keeps the bit depth of the PNG. A 16-bit PNG's linear
  copy is RGBA16 on native backends. On the Web build it is RGBA32F if the
  device has float32-filterable, else RGBA16F, and the host logs the loss
  of precision once for each Image. The sRGB copy keeps the high byte. A
  grey PNG fills R, G and B.
- The contract stays 1, because no lane, block or binding changes. The
  shader tools write `mip` and `anisotropy` only when the author sets
  them, so other assets still load on an older host. An asset that sets
  them fails on an older host, because that host's loader rejects unknown
  sampler fields. This is the one limit on "additive" in ADR 0048.

## Considered options

- Mipmaps from a Bake only. Rejected: the host always reads source files.
- Mipmaps that each Image turns on with an Import setting. Rejected: an
  author who forgets the setting gets shimmer, and the declaration already
  decides whether a draw reads the chain.
- `sample_NAME` with automatic LOD for every texture. Rejected: it is a
  breaking change. Automatic LOD in non-uniform flow is also undefined on
  WebGPU, and sokol-shdc turns off that diagnostic.
- A data kind, such as `data/`, or an Import setting that drops the sRGB
  copy and the chain. Deferred to the heightmap asset that the game gets
  in `loaded` (x39zh0ue), when the CPU needs the values or the memory
  matters.
- RGBA16F on every backend. Rejected: about 11 bits, a 2 cm step at 40 m.
- RGBA16 with an unfilterable sample type on the Web build. Rejected: it
  is a new binding type, and Safari 26.2 to 26.5 do not have the format.
- A fixed anisotropy, or one level for the game at Launch. Rejected: the
  declaration owns every other sampler choice.

## Consequences

- Each copy of every Image costs about a third more memory, and the load
  costs CPU time.
- A data Image carries an sRGB copy and a chain that it never reads.
- A Pack Image's chain does not keep the alpha coverage of a Mask cutoff,
  because the cutoff comes from a Material after the load. Leaves that a
  `mip` declaration samples get thinner at a distance.
