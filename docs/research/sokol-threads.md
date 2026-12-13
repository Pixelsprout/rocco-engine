# Research: sokol_gfx calls off the main thread, and upload cost

Date: 2026-12-14.
Status: Open. Answers dex `boy1gxja` and feeds the threaded loader design for world streaming.

The question: which `sg_*` calls can run off the main thread, can a worker prepare data so that the main-thread call is cheap, what does an upload cost per backend, and what would a threaded web build need?

Sources. Header line numbers refer to `sokol-odin/sokol/c/sokol_gfx.h` and its sibling headers at the sokol-odin pin `baf5f3e` (generated from upstream sokol `744fdac`, 2026-10-26).
Issue and blog quotes are from floooh, the sokol author, unless the note says otherwise.

## Short answer

- sokol_gfx is single-threaded. Every `sg_*` call, `sg_alloc_*` included, must run on the thread that called `sg_setup`. No backend is an exception.
- The documented loader pattern is: allocate a handle on the main thread, load and prepare the data on another thread, then pass the data back and call `sg_init_*` on the main thread.
- A worker can do everything up to a packed byte range. The main-thread call is then a backend create plus a full copy of those bytes. It is never only a handle swap.
- `sg_update_image`, `sg_update_buffer` and `sg_append_buffer` no longer exist in this pin. The new update model gives two ways to split one upload over several frames: `write_unsealed` images, and a staging buffer with `sg_copy_buffer_to_image`.
- Neither sokol nor its issues publish creation costs per backend. The engine must measure them.
- On the web, the Odin target that rocco uses has no threads. Threads would need emscripten pthreads, COOP and COEP headers, and all sokol and WebGPU calls would still stay on the main thread.

## 1. Which calls must run on the owning thread

### sokol_gfx has no thread safety at all

- floooh, 2019: "sokol_app.h and sokol_gfx.h expect that all functions are called from the same thread, calling functions from different threads will most likely result in data corruption." ([floooh/sokol#222](https://github.com/floooh/sokol/issues/222#issuecomment-541557391))
- The reporter in that issue called `sg_init_buffer` from worker threads after `sg_alloc_buffer` on the main thread. The D3D11 backend asserted or crashed silently. ([#222](https://github.com/floooh/sokol/issues/222))
- All state lives in one unguarded global, `static _sg_state_t _sg;` (`sokol_gfx.h:8363`). The header contains no mutex, atomic or thread note for sokol_gfx.
- `sg_alloc_image` (`sokol_gfx.h:28161-28166`) pops a slot from the pool free queue with no lock (`_sg_pool_alloc_index`, `sokol_gfx.h:8537-8548`). So `sg_alloc_*` is not safe off the owning thread either.
- sokol_app calls every callback on one thread. That thread may differ from the thread that ran `sokol_main` (`sokol_app.h:231-232`).
- floooh, 2022, on a request for asynchronous `sg_make_image`: "Resource creation in a parallel thread probably won't be implemented in the 'default implementation', because it adds a great deal of complexity". He adds that background upload "would only make sense for uploading 'cold data' that isn't need right away in the current frame". ([#629](https://github.com/floooh/sokol/issues/629#issuecomment-1033570540))
- floooh, 2026, on game threads: worker code "would not call into system APIs, only read from and write to memory". ([#1452](https://github.com/floooh/sokol/issues/1452#issuecomment-3979986201))
- `sokol_cmdbuf.h` is new in this pin. It records `apply`, `draw` and `dispatch` calls outside a pass and replays them inside a pass (`sokol_cmdbuf.h:37-52`). It does not record resource creation or uploads, and it says nothing about threads. It is not a loader-thread tool.

### Per call

| Call | What it changes | Thread |
| --- | --- | --- |
| `sg_alloc_image`, `sg_alloc_buffer`, `sg_alloc_view` | Pool free queue in `_sg` | Owning thread |
| `sg_init_image`, `sg_init_buffer`, `sg_make_*` | Pool slot, backend object, copy of the initial data | Owning thread |
| `sg_write_image_unsealed`, `sg_write_buffer_unsealed`, `sg_seal_*` | Backend copy into an unsealed resource | Owning thread |
| `sg_write_buffer_transient`, `sg_copy_buffer_to_image` | Staging memory, backend copy or blit | Owning thread, copies outside passes (`sokol_gfx.h:1470`) |
| `sg_fail_*`, `sg_destroy_*` | Pool slot, backend release | Owning thread |
| `sg_update_image`, `sg_update_buffer`, `sg_append_buffer` | Removed on 2026-10-04 ([CHANGELOG](https://github.com/floooh/sokol/blob/master/CHANGELOG.md), [PR #1608](https://github.com/floooh/sokol/pull/1608)) | Not in this pin |

### Each backend adds its own reason

These reasons hold even if sokol gained a lock.

- **Metal.** Every created texture or buffer goes into a shared `NSMutableArray` id pool through `_sg_mtl_add_resource` (`sokol_gfx.h:16775-16786`). Apple's `MTLDevice` conforms to `Sendable` ([MTLDevice](https://developer.apple.com/documentation/metal/mtldevice)), but sokol's bookkeeping around it is not guarded.
- **D3D11.** sokol_app creates the device with `D3D11_CREATE_DEVICE_SINGLETHREADED` (`sokol_app.h:8944`). Microsoft: with this flag, "if you use this flag and your application calls methods of Direct3D 11 interfaces from multiple threads, undefined behavior might result" ([D3D11_CREATE_DEVICE_FLAG](https://learn.microsoft.com/en-us/windows/win32/api/d3d11/ne-d3d11-d3d11_create_device_flag)). Without the flag, `ID3D11Device` is thread-safe but the immediate context is not ([Introduction to Multithreading in Direct3D 11](https://learn.microsoft.com/en-us/windows/win32/direct3d11/overviews-direct3d-11-render-multi-thread-intro)). sokol also fills one global `subres_data` array for every texture create (`sokol_gfx.h:7680-7681`, `14761-14787`). Unsealed writes and staging copies call `UpdateSubresource` on the immediate context (`sokol_gfx.h:16104`, `16163`).
- **GL.** "A rendering context can be current to only one thread at a time." ([wglMakeCurrent](https://learn.microsoft.com/en-us/windows/win32/api/wingdi/nf-wingdi-wglmakecurrent)) sokol's GL image create binds the texture through its own state cache, then calls `glTexStorage*` and `glTexSubImage*` (`sokol_gfx.h:12093-12124`, `11857-11874`, `11984-12007`).
- **WebGPU.** See section 4.

### The documented loader pattern

- The header section "RESOURCE CREATION AND DESTRUCTION IN DETAIL" (`sokol_gfx.h:2096-2256`) describes two-step creation for "loading data asynchronously from a slow data source" (`sokol_gfx.h:2149-2153`).
- Call `sg_alloc_*` early. "Such an 'incomplete' handle can be used in most sokol-gfx rendering functions without doing any harm, sokol-gfx will simply skip any rendering operation that involve resources which are not in VALID state." (`sokol_gfx.h:2174-2176`)
- Call `sg_init_*` when the data is ready. "Calling an 'alloc function' followed by the matching 'init function' is fully equivalent with calling the 'make function' alone." (`sokol_gfx.h:2190-2194`)
- Call `sg_fail_*` if the load failed (`sokol_gfx.h:2235-2250`).
- Two-step creation "usually only makes sense for buffers, images and views" (`sokol_gfx.h:2252-2256`).
- floooh: "you can load and prepare the mesh data on a separate thread, but when this is done you need to pass the data back to the thread where sokol-gfx is running and create the resource there." ([#222](https://github.com/floooh/sokol/issues/222#issuecomment-541557391))
- The current `loadpng-sapp` sample allocates a view with `sg_alloc_view`, loads the file with sokol_fetch, and in the fetch callback decodes the PNG, calls `sg_make_image`, then `sg_init_view`. The callback runs inside `sfetch_dowork()` in the frame callback, so the decode runs on the main thread. The file header calls this "non-perfect since it happens on the main thread". ([loadpng-sapp.c](https://github.com/floooh/sokol-samples/blob/master/sapp/loadpng-sapp.c))

## 2. What a worker can prepare

### The worker side

A worker can do every step that produces bytes: file read, glTF parse, PNG decode, mip chain build and vertex build.
In rocco these steps call no sokol function today:

- `engine/gltf.odin:932-937` decodes the PNG and builds the mip chain with `texture_build`.
- `engine/image.odin:134` (`texture_build`) writes every mip level into one allocation.
- `engine/image.odin:122-129` (`image_levels_data`) asserts that the levels are packed, so the chain is already one `sg.Range`.

### The main-thread call always copies

On every backend, the create call copies all of the bytes before it returns. There is no call that adopts a CPU buffer.

- Metal: `newTextureWithDescriptor`, then one `replaceRegion` per mip and slice (`sokol_gfx.h:17358-17366`, `17265-17289`, `17254-17261`). Apple: replaceRegion "runs on the CPU and immediately copies the pixel data into the texture" ([replace(region:mipmapLevel:withBytes:bytesPerRow:)](https://developer.apple.com/documentation/metal/mtltexture/replace(region:mipmaplevel:withbytes:bytesperrow:))). Buffers use `newBufferWithBytes` (`sokol_gfx.h:17146-17148`).
- D3D11: one `CreateTexture2D` with a `D3D11_SUBRESOURCE_DATA` entry per mip (`sokol_gfx.h:14803-14807`, `14829`). Buffers use `CreateBuffer` with initial data (`sokol_gfx.h:14724-14730`).
- GL: `glGenTextures`, `glTexStorage2D`, then one `glTexSubImage2D` per mip (`sokol_gfx.h:12093-12124`).
- WebGPU: `wgpuDeviceCreateTexture`, then one `wgpuQueueWriteTexture` per mip (`sokol_gfx.h:20177-20226`, `20151-20175`). Buffers are mapped at creation and filled with `memcpy` (`sokol_gfx.h:20019-20036`).

### Four ways to create a texture

1. **Immutable with data (rocco today).** One `sg_make_image` with the whole packed chain. The simplest path. The whole cost lands in one frame.
2. **Alloc early, init later.** `sg_alloc_image` on the main thread when the load starts, `sg_init_image` with data when the worker is done. The cost is the same as `sg_make_image`. The only gain is a stable handle early. Draws that bind the handle before init are skipped as a whole (`sokol_gfx.h:2174-2176`).
3. **Unsealed image, written over several frames.** Create the image with `usage.write_unsealed` and no data. Call `sg_write_image_unsealed` "per mip-level" (`sokol_gfx.h:1414`), or per region of a level. Then call `sg_seal_image` (`sokol_gfx.h:1328-1466`).
   - The validation for unsealed writes has no frame-index check (`sokol_gfx.h:26939-26955`). The transient writes do have one (`sokol_gfx.h:26932-26933`). So unsealed writes to one image can spread over many frames.
   - Binding an unsealed image "will cause the following sg_draw/sg_dispatch calls to be silently ignored" (`sokol_gfx.h:1460-1462`).
   - A sealed image cannot return to unsealed (`sokol_gfx.h:1464-1466`).
   - On Metal, an unsealed image uses managed or shared storage, not private storage (`sokol_gfx.h:17324-17330`).
   - The changelog says this removes the need "to allocate a large intermediate chunk of system memory to gather all the data before creating the resource" (2026-08-09, [PR #1554](https://github.com/floooh/sokol/pull/1554)).
4. **Staging buffer plus copy.** Create a `copy_dst` image with no data. Write bytes into a staging buffer (`staging_buffer`, `write_transient`, `copy_src`) with `sg_write_buffer_transient`, then call `sg_copy_buffer_to_image` outside a pass (`sokol_gfx.h:1608-1725`).
   - On Metal the copy is a GPU blit into a private texture (`sokol_gfx.h:18690-18700`, `17324-17327`).
   - On D3D11 and WebGPU a staging buffer is plain heap memory (`sokol_gfx.h:14715-14716`, `20016-20017`). The copy becomes `UpdateSubresource` or `wgpuQueueWriteTexture` at copy time (`sokol_gfx.h:16252-16260`, `21052-21070`).
   - On Linux GL a staging buffer is a real GL buffer. The copy binds it to `GL_PIXEL_UNPACK_BUFFER` and calls `glTexSubImage*` from it (`sokol_gfx.h:13620-13650`). Only Apple GL falls back to heap memory, because of a driver bug (`sokol_gfx.h:11791-11796`, `13596-13612`).
   - The staging buffer accepts several writes per frame, "but *only* until the first `sg_copy_*` call in the same frame using this buffer as source" (`sokol_gfx.h:1653-1655`).

### Immutable or dynamic usage

- This pin has no "dynamic" or "stream" image usage. `write_transient` replaced them (changelog 2026-08-30).
- Transient data does not survive the frame (`sokol_gfx.h:307-330`). Transient resources get `SG_NUM_INFLIGHT_FRAMES` (2) backend copies (`sokol_gfx.h:9191`, `9202`, `2457`).
- So streamed assets should be immutable: created with data, unsealed then sealed, or `copy_dst`. `write_transient` suits per-frame data such as rocco's instance buffers (`engine/instances_render.odin:65`, `engine/render.odin:457`).

## 3. Upload cost

### No published numbers

- sokol, its header and its issues give no creation time per backend.
- One user measured slow D3D11 `CreateBuffer` calls for 1024 large voxel meshes. floooh found it "surprising that D3D11's CreateBuffer function would be so slow that it is noticeable" and asked whether D3D debug validation was off. NDEBUG made the times "a lot more stable". ([#222](https://github.com/floooh/sokol/issues/222#issuecomment-541561360))
- The changelog: "many small updates are still much less efficient than few bigger updates" (2026-08-30 entry, [CHANGELOG](https://github.com/floooh/sokol/blob/master/CHANGELOG.md)).
- floooh expects pipeline creation, not image or buffer creation, to be "the slowest operation in the more modern APIs" ([#629](https://github.com/floooh/sokol/issues/629#issuecomment-1033570540)).

### What one call costs, from the code

The main-thread cost is one backend object create plus a copy of every byte. The bytes grow with the mip chain: a full RGBA8 chain is about 4/3 of the base level.
For rocco, a 512 by 512 RGBA8 texture with 10 levels is 1,398,100 bytes of data. Metal allocates 1,425,408 bytes for it ([texture-sharing evidence](../evidence/texture-sharing-2026-11-06.md)).

- Metal: synchronous CPU copy per mip (see section 2). Apple: replaceRegion "doesn't synchronize against any GPU memory operations to the texture".
- D3D11: one create call with all mips. The driver copies the data.
- GL: one `glTexSubImage2D` per mip on the GL thread.
- WebGPU on wasm: each `wgpuQueueWriteTexture` crosses into JavaScript and passes a view of the wasm heap (`library_webgpu.js:2163-2173` in the emdawnwebgpu port that `emsdk` 7.0.0 caches). floooh calls mapped-at-creation buffers "fairly inefficient on WASM because it involves a redundant heap allocation and data copy in the Javascript shim" ([sokol-webgpu blog](https://floooh.github.io/2023/10/16/sokol-webgpu.html)). The header marks the same code `FIXME: inefficient on WASM` (`sokol_gfx.h:20031`). The WebGPU explainer: `writeBuffer` "is reasonably efficient but includes at least an extra copy" ([gpuweb explainer §3.5](https://gpuweb.github.io/gpuweb/explainer/)).
- The header also warns: "Some WebGPU functions currently actually have a higher CPU overhead than similar WebGL2 functions" (`sokol_gfx.h:2265-2268`).

### Limits on uploads

- The old rule of one `sg_update_image` per frame is gone with the call.
- A `write_transient` buffer or image accepts several writes in a frame, but only before it is bound or used as a copy source in that frame (`sokol_gfx.h:318-323`; validation at `26848-26849` and `26932-26933`).
- Unsealed writes have no per-frame rule (see section 2).
- All `sg_copy_*` calls must happen outside passes (`sokol_gfx.h:1470`).
- D3D11: `sg_copy_buffer_to_image` accepts only staging buffers as source (`sokol_gfx.h:1573-1580`).
- WebGPU: `bytes_per_row` must be a multiple of 256 when the source is not a staging buffer (`sokol_gfx.h:1581-1587`). A staging source has no such rule.
- `uniform_buffer_size` is one per-frame buffer on Metal and WebGPU. It defaults to 4 MB, and each `sg_apply_uniforms` call takes at least 256 bytes (`sokol_gfx.h:2295-2304`, `6040`). It does not limit texture or buffer uploads. rocco sizes it from Capacity (`engine/app.odin:140-152`).
- Only the Vulkan backend has fixed staging sizes: `copy_staging_buffer_size` 4 MB and `transient_staging_buffer_size` 16 MB (`sokol_gfx.h:5832-5833`, `5899-5910`). rocco does not use Vulkan.
- Pools are fixed at `sg_setup`. A full pool returns an invalid handle (`sokol_gfx.h:2107-2115`). rocco sets pool sizes from Capacity (`engine/app.odin:140-152`). A streamer must budget pool slots as well as bytes.

## 4. A future web build with threads

### What rocco builds today

- The web host compiles the engine with `odin build ... -target:freestanding_wasm32` and links it with `emcc` without `-pthread` (`scripts/web/build-host.sh:43-71`). The link uses `-sALLOW_MEMORY_GROWTH=1`.
- `core:thread` does not compile for `freestanding_wasm32`. A probe that reads `thread.IS_SUPPORTED` fails with "Undeclared name: _IS_SUPPORTED" (Odin dev-2026-11).
- For `js`, `wasi` and `orca`, `core/thread/thread_other.odin:1-19` sets `_IS_SUPPORTED :: false`, and `_create` calls `unimplemented("core:thread procedure not supported on target")`. So `js_wasm32` compiles but cannot start a thread.
- `core:sync` on wasm waits with `wasm_memory_atomic_wait32`. It panics unless the build enables the `atomics` target feature (`core/sync/futex_wasm.odin:1-17`).
- Odin's own wasm link flags add no shared-memory option (`src/build_settings.cpp:2060-2083` in the Odin source). Threads on the web would come from emscripten pthreads, not from Odin.
- Odin's `js` runtime (`core/sys/wasm/js/odin.js:32-37`) detects a shared memory but has no code to start workers.

### What the browser needs

- `SharedArrayBuffer` needs a secure context and cross-origin isolation ([MDN SharedArrayBuffer](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SharedArrayBuffer)). A shared `WebAssembly.Memory` has the same requirement.
- The headers are `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` or `credentialless` ([MDN Window.crossOriginIsolated](https://developer.mozilla.org/en-US/docs/Web/API/Window/crossOriginIsolated)).
- Emscripten pthreads need `-pthread` at compile and link time, and "Pthreads code will not work in deployed environment unless these headers are correctly set" ([Emscripten pthreads](https://emscripten.org/docs/porting/pthreads.html)).
- "The Web API for atomics does not allow blocking on the main thread." A wait there is a busy-wait. Without `PTHREAD_POOL_SIZE`, a new thread starts only after control returns to the event loop. Pthreads with `ALLOW_MEMORY_GROWTH` make JS access to wasm memory slow. (same page)
- itch.io serves a game with these headers only when the creator ticks the experimental "SharedArrayBuffer support" box. The game then loads from `html.itch.zone`, and iframe embeds of the game stop working. (staff post by leafo, 2022, [itch.io forum](https://itch.io/t/2025776/sharedarraybuffer-enabled); a forum post, not documentation)

### WebGPU and workers

- `navigator.gpu` exists in workers, in secure contexts, with limited browser support ([MDN WorkerNavigator.gpu](https://developer.mozilla.org/en-US/docs/Web/API/WorkerNavigator/gpu)).
- A worker cannot share the page's device. WebGPU "does not _yet_ allow multithreaded use of a single `GPUDevice`" ([gpuweb explainer §3.6](https://gpuweb.github.io/gpuweb/explainer/)).
- In emdawnwebgpu, each C handle indexes a JavaScript object table (`WebGPU.Internals.jsObjects`, `library_webgpu.js:119-162`). Each emscripten pthread is a separate worker with its own JavaScript globals. So a handle that the main thread created does not resolve in a pthread. This is an inference from the code; the emdawnwebgpu README says nothing about threads.
- floooh, on running sokol off the browser main thread with `PROXY_TO_PTHREAD`: "Tbh this looks like too many changes for a too exotic use case". He suggests to "keep everything that talks to browser APIs on the main thread and move everything else to a separate thread". ([#1452](https://github.com/floooh/sokol/issues/1452#issuecomment-3977368477))

So on the web a worker can at most decode. Every sokol call stays on the main thread, as on native.

## Implications for rocco-engine

- Keep every `sg_*` call on the main thread. This rule includes `sg_alloc_image` and `sg_alloc_buffer`.
- Move file reads, glTF parsing, PNG decoding, mip building and vertex building to a worker. These steps call no sokol function today.
- Pass packed byte ranges from the worker to the main thread. The engine already packs each mip chain into one range.
- Expect each upload to copy every byte on the main thread. No backend swaps in a ready buffer.
- Set the per-Frame upload budget in bytes, not in meshes. A full mip chain adds about one third to the base level.
- Use `write_unsealed` images to split a large texture over several Frames. Write some mip levels each Frame, then seal the image.
- Do not bind an image that is only allocated or still unsealed. sokol skips the whole draw, so the mesh disappears for that Frame.
- Measure the upload cost on Metal, D3D11 and GL inside the engine. sokol publishes no numbers.
- Keep the web build single-threaded for now. Its Odin target has no threads, and threads need COOP and COEP headers.
- Plan a web loader that decodes in small slices on the main thread. A browser worker could decode, but it cannot call sokol or use the page's GPUDevice.
