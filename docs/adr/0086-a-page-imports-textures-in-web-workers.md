# 0086: A page imports textures in Web Workers and the browser keeps the copies

Status: accepted, 2026-12-31. Grilled in ymhy58cc. Amends
[ADR 0053](0053-a-load-decodes-on-workers-and-the-main-thread-owns-sokol.md), which gives the
web no workers, and [ADR 0085](0085-the-host-imports-glb-textures-and-keeps-a-copy.md), which
keeps RGBA8 on the web.

## Context

A page decoded each PNG on its main thread and gave the GPU RGBA8. The village showed after
5.3 s, one Frame took up to 1.8 s, and the GPU process of Chrome used 2.2 GB. The
[web report](../evidence/village-web-textures-2026-12-31.md) has the measurements.

BC7 is in 99.99% of the Windows devices that report to web3dsurvey.com, 93.5% of the Macs, 83%
of Linux, 62% of iOS and 35% of Android.

ADR 0053 rejected Web Workers for two reasons: threads that share memory need the COOP and COEP
headers from the server, and a worker cannot call sokol. A worker with its own memory needs no
headers, and a decode does not call sokol.

## Decision

**Each worker has its own instance of the game's wasm.** `rocco.js` gives the compiled module to
the worker, which runs the same job code as the host. Nothing shares memory, so the page needs no
special headers. A job goes out as the bytes of one PNG and comes back as texels.

**A worker takes only the textures of meshes.** Reads need the page's file system, which a worker
does not have. Reads, Images and skies stay on the main thread.

**A page has one worker less than the browser's processor count, from 1 to 8.** They start with
the first job and stop 1 second after the last texture is saved, because the memory of a wasm
instance never gets smaller.

**The rules of ADR 0085 choose BC7 or RGBA8.** A device with no BC7 gets RGBA8 from the workers.

**The browser keeps the copies.** A worker saves each BC7 texture in IndexedDB under the name that
ADR 0085 gives a copy. Above 500 MB it deletes the copies with the oldest last use. Pages on one
origin share the copies.

**Every run of a page keeps copies, also under the Bridge.** ADR 0085 keeps a Driver away from the
folder of the person. A Driver reaches only a page on its own computer, and Chrome runs of the tools
start with an empty profile, so a page needs no such rule.

**A page works without any of this.** If the browser refuses workers, the main thread converts the
textures. If it refuses the storage, the next visit converts them again. Each case logs one
warning.

**On a page, a blocking pass waits for the workers as it waits for a fetch.** The Frame runs no
step, so a Driver sees the same Scenes as in a native run. A native pass still waits in the pass.

## Considered options

- A conversion in the web build. Rejected: the platform must then ship an encoder tool for each
  desktop system, and the download grows from 118 MB to 127 MB or more.
- A small wasm module for the workers. Rejected: a second build of the decoder, the mips and the
  encoder can differ from the host. The module of the game is compiled already.
- ASTC for phones. Deferred to its own ticket: nobody has measured the encoder, and no phone was
  there for a check.
- The Cache API or the origin private file system for the copies. Not measured. IndexedDB keeps the
  size and the last use next to the pixels, and one transaction changes both.

## Consequences

- The page's storage can hold up to 500 MB for an origin.
- The renderer process needs more memory during a Load, and the GPU process needs less all the time.
- `rocco.js` starts index.wasm itself, so that it can keep the compiled module.
- A content security policy needs `worker-src blob:` for the workers.
