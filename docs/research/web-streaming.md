# Research: on-demand Pack loading in the Web build

Date: 2026-12-14.
Status: open. Feeds the grilling "How one Load spreads over Frames" (dex `se2dxrod`) on the World streaming map (dex `o94blwas`).

## Question

What can a rocco Web build do to load a Pack while the game runs?

1. Can the web host fetch each Pack's files on demand, in place of one `index.data` with every asset?
2. Can the web host use threads, and do itch.io and GitHub Pages serve the headers that threads need?
3. Can a worker decode images or glTF for the main thread? Can a worker upload to WebGPU?
4. What does a run-time fetch cost in latency and memory, against data already in `index.data`?

## Short answer

- Yes. Emscripten has three async fetch calls that run on the main thread with no threads: `emscripten_fetch`, `emscripten_async_wget` and `emscripten_async_wget2_data`. A few lines of JS in the host's own library can do the same. The lazy file systems need a worker or a pthread, so they do not fit.
- Threads need `SharedArrayBuffer`, and that needs cross-origin isolation through the COOP and COEP headers. itch.io serves them only behind an opt-in checkbox, with caveats. GitHub Pages cannot set them. Emscripten cannot build one binary that falls back to one thread.
- A plain worker with its own memory can decode and hand bytes back by transfer, with no shared memory. But WebGPU objects cannot move between threads, so the main thread must do every upload.
- A run-time fetch adds at least one network round trip per request, where `index.data` adds none after start. It can lower memory: today the whole `index.data` buffer stays alive for the life of the page. Wasm memory never shrinks, so an Unload frees space for reuse but does not give it back to the browser.

## Today's shape in rocco

These facts come from the checkout at 8a9ef43.

- `scripts/WebData.roc` writes `index.data.js`. It starts `fetch("index.data")` at once. In `preRun` it adds a run dependency, waits for the bytes, and calls `FS_createDataFile` for each asset with `canOwn` true. `main` waits until that dependency goes.
- Emscripten's MEMFS keeps a file written with `canOwn` as a `subarray` view of the given buffer. It does not copy it ([`libmemfs.js`, `write`](https://github.com/emscripten-core/emscripten/blob/main/src/lib/libmemfs.js)). So every MEMFS file is a view into the one `index.data` ArrayBuffer, and that buffer stays alive while any file refers to it.
- The engine reads assets through emscripten's libc `fopen` and `fread` (`engine/system/system_web.odin`). A read copies the file from MEMFS into the wasm heap.
- The web host links with `-sALLOW_MEMORY_GROWTH=1 -sSTACK_SIZE=8MB -sFORCE_FILESYSTEM=1` and `emdawnwebgpu` (`scripts/web/build-host.sh`). It has no `-pthread`, no `-sFETCH`, no Asyncify and no JSPI.
- sokol starts a `requestAnimationFrame` loop and `rocco_web_main` returns (`engine/main_web.odin`). So JS callbacks, such as a fetch that completes, run between Frames on the main thread.
- The web host decodes PNG with stb_image in the wasm heap (`engine/image_png_web.odin`).
- A Pack is a list of asset names that the game gives in its Load (GLOSSARY "Pack"). `pack_load` in `engine/pack.odin` adds each named asset, then walks each Prefab for the assets it reaches. So the full file list of a Pack is known only after its Prefabs are read.
- ADR 0036 deferred "a fetch per Pack" because one preloaded `.data` file was enough for demos. ADR 0038 rejected run-time fetch "for now" because it changes the host and the loader.

## 1. Fetch on demand

### Options that run on the main thread with no threads

| Option | What it does | Fit for rocco |
| --- | --- | --- |
| `emscripten_fetch` with `-sFETCH` | Async by default. `onsuccess`, `onerror` and `onprogress` callbacks. With `EMSCRIPTEN_FETCH_LOAD_TO_MEMORY` the bytes are at `fetch->data`, `fetch->numBytes`. `emscripten_fetch_close` frees them, and it aborts a fetch in flight. `EMSCRIPTEN_FETCH_PERSIST_FILE` can keep the file in IndexedDB for later visits. A synchronous fetch needs `-pthread` or `--proxy-to-worker` ([Fetch API](https://emscripten.org/docs/api_reference/fetch.html)). The setting defaults to off ([settings](https://emscripten.org/docs/tools_reference/settings_reference.html)). | Good. Async, abortable, gives bytes in the wasm heap. Adds one link flag. |
| `emscripten_async_wget(url, file, onload, onerror)` | "Loads a file from a URL asynchronously" and writes it to the emulated file system at `file` ([emscripten.h](https://emscripten.org/docs/api_reference/emscripten.h.html)). | Good. The engine's `fopen` path stays as it is. Unload can `unlink` the file. |
| `emscripten_async_wget2_data` | Writes to a buffer in memory. A flag says whether the runtime frees the buffer after `onload`. It has `onprogress` and returns a handle that can abort the request. The docs call it experimental ([emscripten.h](https://emscripten.org/docs/api_reference/emscripten.h.html)). | Works. "Experimental" is a risk. |
| A custom JS function in the host's JS library, or in `rocco.js` | Calls `fetch()`, then copies the bytes into the heap or MEMFS, and calls back into wasm. | Works. Most control, such as one request for a Pack archive. More code that rocco owns. |
| More `file_packager` data files | "You can load multiple datafiles by running the file packager on each and loading the .js outputs." Each `.js` "must be loaded before loading your main compiled code" ([Packaging files](https://emscripten.org/docs/porting/files/packaging_files.html)). | Start time only. Not a run-time load. |

### Options that do not fit

- `FS.createLazyFile` loads a file on first access with a synchronous XHR. The docs warn that "this cannot work for JavaScript in regular HTML pages (but it works within Web Workers)" ([Filesystem API](https://emscripten.org/docs/api_reference/Filesystem-API.html)). The engine runs on the page's main thread.
- WASMFS's fetch backend serves reads as range requests. Its header says it "cannot be called on the browser main thread because it might deadlock while waiting for its dedicated worker thread to be spawned" ([`wasmfs.h`](https://github.com/emscripten-core/emscripten/blob/main/system/include/emscripten/wasmfs.h)). It needs threads.
- `WORKERFS` "is only for use when running code inside a worker" ([Filesystem API](https://emscripten.org/docs/api_reference/Filesystem-API.html)).
- Asyncify or JSPI would let a blocking `fopen` wait for a fetch. Asyncify "can cause the Wasm output to be much larger", with a speed cost of "something like 50% or so". During a wait, event handlers can run compiled code, and it is "not safe to start an async operation while another is already running" ([Asyncify](https://emscripten.org/docs/porting/asyncify.html)). A blocking read inside a Frame is what Load must not do, so this solves the wrong problem.

### What to fetch: a file per asset, or a file per Pack

- An asset can belong to more than one Pack (GLOSSARY "Pack"). A file per asset never downloads a shared asset twice. A file per Pack does, unless the build splits shared assets out.
- itch.io limits a game to "1,000 individual files after extraction", 200 MB per file and 500 MB in all ([itch.io HTML5 docs](https://itch.io/docs/creators/html5)). A world with many regions can pass 1,000 files with a file per asset. A file per Pack, or per region, stays under it.
- One big file with a byte range per asset is possible. But "if range requests are not supported, an 200 OK status is sent back and the entire response body is transmitted" ([MDN Range requests](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Range_requests)). The itch.io CDN also gzips `.glb`, `.wav` and other types that come uncompressed ([itch.io HTML5 docs](https://itch.io/docs/creators/html5)). This note did not check how its gzip and range requests mix. Separate files avoid the question.
- The Prefab walk finds more assets only after a Prefab is read. With no index, a Load that names a Prefab costs two round trips or more: the Prefab, then what it reaches. A build step can write each Prefab's closure into an index, so one round trip fetches all of it.

## 2. Threads on the web

### What threads need

- "To use shared memory your document must be in a secure context and cross-origin isolated" ([MDN SharedArrayBuffer](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SharedArrayBuffer)).
- A document is cross-origin isolated when its response has `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` or `credentialless`. The `cross-origin-isolated` Permissions Policy must also allow it ([MDN crossOriginIsolated](https://developer.mozilla.org/en-US/docs/Web/API/Window/crossOriginIsolated)). Its default allowlist is `self` ([MDN Permissions-Policy cross-origin-isolated](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Permissions-Policy/cross-origin-isolated)).
- With `require-corp`, a cross-origin `no-cors` resource loads only if it sends a `Cross-Origin-Resource-Policy` header that allows it. COEP also applies to "resources in `<iframe>`s and nested frames" ([MDN COEP](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cross-Origin-Embedder-Policy)). An itch.io game runs in an iframe ([itch.io HTML5 docs](https://itch.io/docs/creators/html5)).
- A shared `WebAssembly.Memory` has the same requirements as `SharedArrayBuffer` ([MDN SharedArrayBuffer](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SharedArrayBuffer)).

### What Emscripten threads cost

From [Emscripten pthreads](https://emscripten.org/docs/porting/pthreads.html):

- "Pthreads code will not work in deployed environment unless these headers are correctly set."
- "It is not possible to build one binary that would be able to leverage multithreading when available and fall back to single threaded when not." A threaded web host means two web builds.
- The main thread cannot use `Atomics.wait`, so a lock or join there busy-waits. "The bottom line is that on the Web it is bad for the main browser thread to wait on anything else."
- A new worker starts only after the caller returns to the event loop, unless a pool makes the workers before `main`.
- With memory growth, pthreads make "JS accessing the Wasm memory to be slow". The web host grows its memory.

Emscripten's Wasm Workers are lighter than pthreads, but they also build on "shared WebAssembly.Memory (SharedArrayBuffer)" and list the COOP and COEP headers as a need ([Wasm Workers](https://emscripten.org/docs/api_reference/wasm_workers.html)).

### Do the hosts serve the headers?

- **itch.io.** Not by default. An itch.io staff post (2022-04-02) adds a "SharedArrayBuffer support" checkbox under Embed Options, Frame Options. It moves the game to `html.itch.zone` and adds COOP `same-origin`, COEP `require-corp` and CORP `cross-origin` to the game's files. The post warns: "If your game accesses resources on other domains then those requests will fail by default", "any iframe embeds will not work", and the domain change loses saved local storage. Later staff replies say Safari still needs the game in a separate window ([itch.io forum: experimental SharedArrayBuffer support](https://itch.io/t/2025776/experimental-sharedarraybuffer-support)). The official HTML5 docs page does not mention the option ([itch.io HTML5 docs](https://itch.io/docs/creators/html5)).
- **GitHub Pages.** No. The Pages docs list no way to set response headers ([GitHub Pages limits](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits), [About GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/about-github-pages)). In the community request for COOP and COEP, a GitHub reply (2023-07-10) says "This is a scenario we would support with custom headers. No ETA at the moment as to when this feature will be available." The thread has no later answer from GitHub ([community discussion 13309](https://github.com/orgs/community/discussions/13309)). The workaround in that thread is a third-party service worker, and users there report that it fails in some browsers.

## 3. Workers, decode and upload

### A worker with no shared memory

- A plain `Worker` has its own global and its own memory. `postMessage` can transfer an `ArrayBuffer`, and the memory "is literally moved between contexts in a fast and efficient zero-copy operation" ([MDN Transferable objects](https://developer.mozilla.org/en-US/docs/Web/API/Web_Workers_API/Transferable_objects)). `ImageBitmap` and `OffscreenCanvas` are transferable too. This needs no cross-origin isolation.
- Emscripten's older Worker API runs a separately built module (`BUILD_AS_WORKER`) and copies a block of memory to it. The worker "must not be compiled with the `-pthread` flag" ([emscripten.h, Worker API](https://emscripten.org/docs/api_reference/emscripten.h.html)).
- The main wasm heap is not shared with such a worker. A result enters the heap with one copy, for example `HEAPU8.set` from the transferred buffer.

### Image decode in a worker

- A worker can call `createImageBitmap` on a `Blob` ([MDN createImageBitmap](https://developer.mozilla.org/en-US/docs/Web/API/Window/createImageBitmap), which links `WorkerGlobalScope.createImageBitmap`). `OffscreenCanvas` "is available in Web Workers" and has been Baseline since March 2023 ([MDN OffscreenCanvas](https://developer.mozilla.org/en-US/docs/Web/API/OffscreenCanvas)). A 2D `OffscreenCanvas` can turn the bitmap into pixels.
- `ImageData.data` is a `Uint8ClampedArray` for `rgba-unorm8`, or a `Float16Array` for `rgba-float16` ([MDN ImageData.data](https://developer.mozilla.org/en-US/docs/Web/API/ImageData/data)). ADR 0050 keeps 16 bits in the linear copy of an Image. The 8-bit path loses that. The float16 path and the `premultiplyAlpha` and `colorSpaceConversion` options need a check before rocco relies on them.
- The worker could instead run stb_image and the mip chain in its own small wasm module. That keeps today's decode exactly.

### glTF decode in a worker

The browser has no glTF decoder. A worker would run rocco's own parser, built as a separate module, and hand back the vertex and index bytes by transfer.

### Upload must stay on the main thread

- Every WebGPU interface is `[Exposed=(Window, Worker), SecureContext]`, so a worker can make its own device. Only `GPUCompilationMessage`, `GPUCompilationInfo` and `GPUPipelineError` are `Serializable`. `GPUDevice`, `GPUQueue` and `GPUTexture` are not ([WebGPU, CRD 2026-11-16](https://www.w3.org/TR/webgpu/)). So a worker cannot get the main thread's device, and a texture made on one device cannot be used on another.
- sokol makes the device on the main thread for the page's canvas. So the main thread does every upload.
- `writeBuffer` and `writeTexture` take "a copy of the bytes held by the buffer source data" when they are called ([WebGPU, `GPUQueue`](https://www.w3.org/TR/webgpu/)). The caller can free its bytes at once. The copy costs main-thread time in proportion to the size, so a large upload in one Frame is still a long Frame.
- `copyExternalImageToTexture` takes an `ImageBitmap`, `ImageData`, `OffscreenCanvas` and other sources ([WebGPU, `GPUCopyExternalImageSource`](https://www.w3.org/TR/webgpu/)). An `ImageBitmap` from a worker could go to the GPU without the wasm heap. sokol's image API takes bytes, so this path would bypass sokol, and the host would still make the mip chain.

## 4. Latency and memory

### Latency

- Data in `index.data` costs nothing at run time. The page pays for it once, before `main`, and the player waits for every asset before the first Frame.
- A run-time fetch costs at least one round trip, then the transfer time. A Prefab with no closure index costs one more round trip for each level of the walk.
- The itch.io CDN answered over HTTP/2 when this note checked it (`curl --http2` to `html-classic.itch.zone`, 2026-12-14). HTTP/2 carries many requests on one connection, so many small files cost less than they would on HTTP/1.1.
- The browser's HTTP cache can serve a repeat visit. `EMSCRIPTEN_FETCH_PERSIST_FILE` gives explicit control through IndexedDB, where the HTTP cache is "transient" ([Fetch API](https://emscripten.org/docs/api_reference/fetch.html)).
- This note has no measured latency. The measure ticket (dex `accis298`) can time a fetch of one region's files from itch.io.

### Memory

- Today the whole `index.data` ArrayBuffer stays in the JS heap for the life of the page, because MEMFS holds views into it. A load also copies each file into the wasm heap. So each asset is in memory at least twice while it loads, and once in JS for good.
- A run-time fetch holds the JS bytes only until they are copied into the wasm heap. `emscripten_fetch` with `LOAD_TO_MEMORY` puts them in the heap, and `emscripten_fetch_close` frees them. `emscripten_async_wget` keeps them in MEMFS until the host unlinks the file.
- Wasm memory only grows. The `Memory` interface has `grow()` and no way to shrink, and each grow detaches the old `buffer` ([MDN Memory.grow](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/WebAssembly/Memory/grow)). After an Unload, `free` lets the next Load reuse the space, but the page's memory stays at its peak.
- Emscripten's `MAXIMUM_MEMORY` defaults to 2 GB, and the heap overgrows by `MEMORY_GROWTH_GEOMETRIC_STEP` (0.2) ([settings](https://emscripten.org/docs/tools_reference/settings_reference.html)). The web host sets neither, so it gets the defaults. A memory budget for streaming must stay under that peak.

## What this means for rocco

The fixed choices are: the game sends Load and Unload, the engine makes Load non-blocking, and the design needs no host thread. The web platform fits these choices.

1. **One thread is enough to fetch.** An async fetch runs on the main thread, and its callback arrives between Frames. A Load on the web becomes: ask for the files, keep drawing Frames, and continue when the bytes arrive. On native, the same step can be an immediate file read. So one Load state machine can serve both.
2. **Decode and upload are main-thread work on the web.** No thread helps the upload, because WebGPU devices cannot move between threads. Decode can move to a worker only with a second wasm module or the browser's 8-bit decoder. So the Frame budget for decode and upload is the core design question for the grilling, on every target.
3. **The smallest change keeps `fopen`.** `emscripten_async_wget` writes the file into MEMFS. Then `pack.odin` reads it as it does today, and Unload unlinks it. `emscripten_fetch` is the choice if the host wants bytes in the heap, abort and progress.
4. **The build needs a fetch unit and a closure index.** A file per asset shares assets between Packs but meets itch.io's 1,000-file limit in a large world. A file per Pack or region stays under the limit. Either way, an index of each Prefab's closure saves a round trip per walk level.
5. **Keep a small `index.data` for start.** Shaders and the first Pack can stay preloaded, so the first Frame has what it needs. Later Packs come on demand.
6. **Unload frees for reuse, not for the browser.** The memory budget on the web is a peak, under the 2 GB default.
7. **Threads stay out.** They need headers that GitHub Pages cannot send and that itch.io sends only behind an opt-in with Safari and embed caveats. They would also need a second web build. A worker that shares no memory stays possible later as a speed-up, not as a need.
