# 0085: The host imports glb textures and keeps a copy

Status: accepted, 2026-12-31. Grilled in 5woo1r56. Amends
[ADR 0044](0044-an-author-makes-a-pack-from-prefabs.md), which says that the host always
reads source files, and [ADR 0053](0053-a-load-decodes-on-workers-and-the-main-thread-owns-sokol.md), which says that a
worker only reads files. A Load worker also marks a copy as used, and one more worker writes
and deletes copies.

## Context

Each start decodes the same PNGs and makes the same mips again. On an M5 this is most of
the 0.95 s that the village needs in release. Godot converts each texture once and shows
nearly the same scene after 0.6 to 0.7 s. The village also holds 1,063 MB of RGBA8 on the
GPU, and Godot holds 433 MB.

The [load report](../evidence/village-load-times-2026-12-30.md) and the
[encoder report](../evidence/texture-encoders-2026-12-31.md) have the measurements. The
[BC7 report](../evidence/village-bc7-2026-12-31.md) has the village with the conversion, and the
[cache report](../evidence/village-import-cache-2026-12-31.md) has it with the copies. A fast
encoder makes BC7 from all textures of the village in 0.17 s, so a conversion does not need
a step of its own.

ADR 0044 rejected baked files beside their sources, because an old one can hide an edit.

## Decision

**The host converts.** A worker turns each texture of a `.glb` file into BC7 with its mips
after the decode. There is no command and no build step, because an author has only Roc
installed. The Editor and every game get this from the host. The encoder is bc7f of
basis_universal.

**Some textures stay RGBA8:**
- a texture with a nearest filter, which is often pixel art,
- a texture whose width or height is not a multiple of 4, which D3D11 refuses,
- every texture on a GPU without BC7.

Images, Heightfields and skies load as before. They cost little, and compression can harm
an icon or a height.

**The host keeps the result in the Import cache.** The next Load reads the copy and skips
the decode, the mips and the conversion.
- The cache is in the cache folder of the person, not in the Project: `~/Library/Caches`
  on macOS, `%LOCALAPPDATA%` on Windows, and `$XDG_CACHE_HOME` or `~/.cache` on Linux.
- The name of a copy is a hash of the PNG bytes, of each choice that changes the result, and
  of the converter version. An edited PNG has another name, so an old copy cannot hide the
  edit.
- A copy holds the same bytes that the conversion gives. A first and a second start show
  the same picture.
- The host writes a copy in the background. It writes to another name first and then renames
  the file, because two games can write the same copy.
- A missing or damaged copy is made again. If the host cannot write the folder, it logs that
  once and the game runs.
- When the cache is larger than 2 GB, the host deletes the copies with the oldest last use.
- Only a run on the real clock with no `ROCCO_EXIT_AFTER_FRAMES` uses the folder of the person.
  Other runs keep no copies unless `ROCCO_IMPORT_CACHE` names a folder, as with a Store.
- At exit the host finishes the copies that wait. The next start then has them all.

**A shipped desktop game holds the source files.** The first start on the player's computer
fills the cache there.

## Considered options

- The cache in the Project, as `.godot` is. Rejected: each worktree would make its own
  copies, and a shipped game or a commit could contain them. The cost is that the copies
  stay when a person deletes the Project, so the cache has a limit.
- A conversion at each Load with no cache. Rejected as the end state: it saves the memory but
  keeps the decode and the mips. It is the first step of the build.
- BC1, BC3 and BC5. Rejected: the files are 17% smaller, but BC1 adds noise to birch bark, and
  BC5 needs new normal code in three shaders. Game Surface shaders contain one of them.
- A slower encoder. Rejected: 4 to 18 s for a difference that is hard to see.
- Only the copies in a shipped game, as Godot does. Deferred: no build step makes a desktop
  release today, and this one would have to write each `.glb` file again.
- An Import setting that turns the conversion off for one texture. Deferred until an author
  rejects a real texture. ADR 0044 has the place for it, a sidecar file.

## Consequences

- The host gains a C++ library, which must build on macOS, Linux and Windows.
- The texture memory of the village falls to about a quarter.
- The key of the texture cache in memory must know the filter, because one PNG can have a
  nearest and a linear texture.
- A game writes files outside its own folder on the player's computer.
- The web keeps RGBA8. A page has no cache folder, it decodes on the main thread, and many
  phones have ETC2 or ASTC and not BC7. It has its own ticket.
- A Bake is still for shipped output only.
