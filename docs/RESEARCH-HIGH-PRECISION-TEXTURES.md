# Research: 16-bit and HDR textures on Metal, D3D11, GL and WebGPU

Date: 2026-11-30.
Status: open. Answers dex `13gh095p`. Feeds the grillings `kzbkri59` (Images that hold data) and `5vagfn7d` (sky banding), and the build tasks `p31acx2f`, `lxbms3r6` and `gx253n5e`.

This note decides nothing. It records what the sources say on the date above.

Pins used: sokol at `sokol-odin` `baf5f3e` (it mirrors floooh/sokol `744fdac`; the vendored `sokol_gfx.h` and `sokol_app.h` are byte-identical to upstream at that commit), Odin `dev-2026-11`, emsdk 7.0.0 with its emdawnwebgpu port (Dawn `v20260423.175430`), the WebGPU and WGSL Editor's Drafts of 28 November 2026.

## Summary

- **Native is easy.** Metal (macOS), D3D11 (feature level 11.0 and up) and GL 4.3 core all sample and filter R16, RG16, RGBA16 unorm, R16F, RG16F, RGBA16F, RGB9E5 and R32F. sokol exposes all of them on those backends.
- **WebGPU core** samples and filters R16F, RG16F, RGBA16F and RGB9E5 with no feature. R32F is core but filterable only with `float32-filterable`.
- **16-bit unorm on WebGPU** needs `texture-formats-tier1`, and it is never filterable there (sample type `unfilterable-float` only). sokol marks it sample, blend and render, with no filter.
- **Tier2 includes tier1.** The spec makes a device created with tier2 also have tier1, and Chrome and WebKit do the same. sokol_app requests only tier2, so a browser with tier1 but no tier2 (Safari 26.2 to 26.5) gives rocco no R16.
- **Shipping:** Chrome 142 ships both tiers (Windows, macOS, ChromeOS, Android; Linux follows its WebGPU rollout). Safari ships tier1 from 26.2 and tier2 from 27.0, on Apple silicon and other ARM64 devices only, not on Intel Macs.
- **Decoders:** Odin `core:image/png` already decodes 16-bit PNG to 16 bits; rocco throws away the low byte. Odin has no Radiance `.hdr` or OpenEXR decoder in `core:image`. On the Web build, `stbi_load_16_from_memory` is already compiled in; `.hdr` needs `STBI_ONLY_HDR`, which costs about 5.6 KB of wasm code. For EXR, tinyexr v3 (pure C11, BSD-3, WASM-capable) and Odin's `vendor:OpenEXRCore` (no wasm build) exist.
- **WGSL uniformity:** `textureSample` in non-uniform control flow is an error by default, but sokol-shdc puts `diagnostic(off, derivative_uniformity);` at the top of every WGSL module, so Tint, WebKit and Naga all accept it. The result is then an indeterminate value. A hook that wants automatic LOD must call it only in uniform control flow, or take `dFdx`/`dFdy` at the top level and sample with explicit gradients.

## 1. Format support per backend

Key: **S+F** means sample and linear filter. **S** means sample only. **No** means not available. "sokol" is what `sg_query_pixelformat()` reports at the pin.

| Format | Metal (macOS, Apple silicon) | D3D11 (FL 11.0+) | GL 4.3 core (Linux) | WebGPU spec | sokol on WebGPU |
| --- | --- | --- | --- | --- | --- |
| R16 unorm | S+F | S+F | S+F | S, needs tier1 | S (also blend, render) if tier1 |
| RG16 unorm | S+F | S+F | S+F | S, needs tier1 | S if tier1 |
| RGBA16 unorm | S+F | S+F | S+F | S, needs tier1 | S if tier1 |
| R16F | S+F | S+F | S+F | S+F | S+F |
| RG16F | S+F | S+F | S+F | S+F | S+F |
| RGBA16F | S+F | S+F | S+F | S+F | S+F |
| RGB9E5 | S+F (sokol: sample and filter only, not renderable) | S+F | S+F (not renderable) | S+F (not renderable) | S+F |
| R32F | S+F | S+F | S+F | S; S+F with `float32-filterable` | S+F if the device has `float32-filterable`, else S |

### Metal

- sokol on macOS sets R16, RG16, RGBA16, R16F, RG16F, RGBA16F and R32F to "all" (sample, filter, blend, render, MSAA). It sets RGB9E5 to sample and filter only. `sokol-odin/sokol/c/sokol_gfx.h:16907-16980`. On iOS sokol leaves the 16-bit unorm formats without MSAA and R32F without filter (same lines).
- Apple's current table lists R16Unorm, RG16Unorm, RGBA16Unorm, R16Float, RG16Float, RGBA16Float as "All" (which includes Filter) from Apple4, and RGB9E5Float as "All" from Apple3. M1 is Apple7 and M2 is Apple8. [Metal Feature Set Tables, 23 Oct 2026, pages 12 to 14](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf).
- R32Float has Filter only from Apple9 (M3 and later) in the current table. Footnote 6 says some Apple7 and Apple8 GPUs also filter 32-bit float and points to `MTLDevice.supports32BitFloatFiltering`. [Same PDF, page 13 and footnote 6](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf).
- The June 2024 edition still had a Mac2 column, with R32Float "All" for Mac2. It says "For Mac devices with Apple silicon, the MTLDevice instance for the Apple GPU reports that it also supports Mac2 GPU family because the devices support the union of both feature families." That is why sokol can mark R32F "all" on every Mac. [Metal Feature Set Tables, 5 June 2024, archived](https://web.archive.org/web/2024id_/https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf). The same edition lists RGB9E5Float as Filter only on Mac2, which matches sokol's conservative "sample and filter" on macOS.
- Metal's note: "All graphics and compute kernels can read or sample a texture with any pixel format." [Current PDF, page 12](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf).

### D3D11

- sokol does not hard-code D3D11. It calls `CheckFormatSupport` for every format at start-up and sets `sample` from `D3D11_FORMAT_SUPPORT_TEXTURE2D` and `filter` from `D3D11_FORMAT_SUPPORT_SHADER_SAMPLE`. `sokol_gfx.h:14621-14677`.
- sokol_app creates the device at feature level 11.1 or 11.0. `sokol-odin/sokol/c/sokol_app.h:8948`.
- At feature level 11.0, Microsoft marks Texture2D, "Shader sample (any filter)" and Mipmap as "Hardware support required" for `R16_UNORM`, `R16G16_UNORM`, `R16G16B16A16_UNORM`, `R16_FLOAT`, `R16G16_FLOAT`, `R16G16B16A16_FLOAT`, `R32_FLOAT` and `R9G9B9E5_SHAREDEXP`. [Format support for Direct3D feature level 11.0 hardware](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/format-support-for-direct3d-11-0-feature-level-hardware). So the runtime query should report S+F for all eight on any device sokol accepts.

### GL core

- sokol_app asks for GL 4.3 core on Linux (4.1 on macOS). `sokol_app.h:3564-3571`.
- sokol GL core: R16, RG16, RGBA16 "all" (`#if !defined(SOKOL_GLES3)`), RGB9E5 sample and filter (`sokol_gfx.h:10904-10950`). R16F, RG16F, RGBA16F "all" (`10953-10963`). R32F "all", because `_sg_gl_init_caps_glcore` hard-codes `has_texture_float_linear = true; // FIXME???` (`11162-11170`, `10965-10993`).
- The GL 4.6 core spec checks the "Req. tex." column of Table 8.12 for R16, RG16, RGBA16, R16F, RG16F, RGBA16F, R32F and RGB9_E5. RGB9_E5 has no "Req. rend." mark. [OpenGL 4.6 core spec, section 8.5.1 and Table 8.12, pages 207 to 210](https://raw.githubusercontent.com/KhronosGroup/OpenGL-Registry/main/specs/gl/glspec46.core.pdf).
- Desktop GL has no per-format filter cap for these formats. A texture is incomplete with a linear filter only if its internal format is integer, stencil, or depth-stencil in stencil mode. [Same spec, section 8.17 Texture Completeness, page 269](https://raw.githubusercontent.com/KhronosGroup/OpenGL-Registry/main/specs/gl/glspec46.core.pdf).

### WebGPU (spec, Chrome, Safari)

- Spec table, plain color formats: `r16unorm`, `rg16unorm`, `rgba16unorm` have Required Feature `"texture-formats-tier1"` and sample type `"unfilterable-float"` only. `r16float`, `rg16float`, `rgba16float` need no feature and allow `"float","unfilterable-float"`. `r32float` is `"float"` only if `"float32-filterable"` is enabled, else `"unfilterable-float"`. [WebGPU §26.1.1](https://gpuweb.github.io/gpuweb/#plain-color-formats).
- `rgb9e5ufloat` is a packed format. "All of these formats are filterable. None of these formats are renderable or support multisampling." [WebGPU §26.1.3](https://gpuweb.github.io/gpuweb/#packed-formats).
- sokol on WebGPU: R16F, RG16F, RGBA16F "all"; RGB9E5 sample and filter; R32F sample, filter and render with `Float32Filterable`, else sample and render; R16, RG16, RGBA16 (and the snorm forms) `_sg_pixelformat_sbr` (sample, blend, render, no filter) only if the device has `TextureFormatsTier1`. `sokol_gfx.h:19246-19313`, helpers at `9833-9898`.
- sokol_app requests `Float32Filterable` and `TextureFormatsTier2` when the adapter has them. `sokol_app.h:4239-4250`.
- Chrome added `float32-filterable` in Chrome 119. [What's New in WebGPU (Chrome 119)](https://developer.chrome.com/blog/new-in-webgpu-119). WebKit adds it when `device.supports32BitFloatFiltering` is true. [WebKit HardwareCapabilities.mm](https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebGPU/WebGPU/HardwareCapabilities.mm#L160-L163).
- sokol's validation layer enforces the WebGPU rule on every backend: a shader texture of sample type FLOAT needs a format whose `filter` cap is true. `sokol_gfx.h:26581-26586`. Unfilterable textures need `@image_sample_type <tex> unfilterable_float` and `@sampler_type <smp> nonfiltering` in the sokol-shdc source. `sokol_gfx.h:1139-1177`. rocco's post-shader wrapper already does this for its depth inputs. `platform/shader-tools/wrappers.py:13, 152-154`.
- A stale comment: the WebGPU notes in `sokol_gfx.h:2338-2339` still say R16, RG16 and RGBA16 "are not supported in WebGPU". The code at `19298-19308` enables them with tier1.

## 2. WebGPU texture-formats tiers

### Does tier2 include tier1?

Yes.

- The spec lists `"texture-formats-tier2"` as requiring `"texture-formats-tier1"`, and says "In a new device, devices created with F2 will also implicitly enable F1." [WebGPU §3.6.1.2 Feature Dependencies](https://gpuweb.github.io/gpuweb/#feature-dependencies). The new-device steps extend the requested features with their dependencies and then set `device.[[features]]` to that set. [WebGPU, "a new device"](https://gpuweb.github.io/gpuweb/#a-new-device). An adapter that has tier2 must also have tier1. [WebGPU §4.2.1](https://gpuweb.github.io/gpuweb/#adapter-capability-guarantees).
- The tier2 entry itself starts with "Enables "texture-formats-tier1"". [WebGPU §25.20](https://gpuweb.github.io/gpuweb/#texture-formats-tier2).
- Chrome: "enabling "texture-formats-tier2" at device creation automatically enables "texture-formats-tier1"." [What's New in WebGPU (Chrome 142)](https://developer.chrome.com/blog/new-in-webgpu-142).
- WebKit adds tier1 to the device features when tier2 is requested. [WebKit commit 316561@main, WebGPUAdapterImpl.cpp](https://github.com/WebKit/WebKit/commit/7acb7e51d3a86bbbf7bebcf52abf3f3d28a59e93).
- The emdawnwebgpu port in emsdk 7.0.0 implements `wgpuDeviceHasFeature` as `device.features.has(...)` and maps enum 19 to `texture-formats-tier1`. `~/tools/emsdk/upstream/emscripten/cache/ports/emdawnwebgpu/emdawnwebgpu_pkg/webgpu/src/library_webgpu.js:1928-1931`, `library_webgpu_enum_tables.js:613-614`. So sokol_gfx's tier1 check sees tier1 when sokol_app asked for tier2.

### What tier1 adds

Tier1 adds `r16unorm`, `r16snorm`, `rg16unorm`, `rg16snorm`, `rgba16unorm`, `rgba16snorm` "with the RENDER_ATTACHMENT, blendable, multisampling capabilities and the STORAGE_BINDING capability" (read-only and write-only). It also adds render, blend, multisample and resolve to the 8-bit snorm formats, and storage access to more formats. Tier2 adds `"read-write"` storage access. [WebGPU §25.19 and §25.20](https://gpuweb.github.io/gpuweb/#texture-formats-tier1).

### Is r16unorm filterable under tier1?

No. The spec gives the 16-bit unorm formats sample type `"unfilterable-float"` only. [WebGPU §26.1.1](https://gpuweb.github.io/gpuweb/#plain-color-formats).

- Dawn gives the norm16 formats `UnfilterableFloat` unless the device has `Unorm16TextureFormats` or `Unorm16Filterable`. [Dawn Format.cpp:491-495](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/dawn/native/Format.cpp#L491-L495). Both are Dawn-only names that are not in the spec's `GPUFeatureName` enum, and `Unorm16Filterable` is marked `FeatureSafety::Unsafe`. [Dawn Features.cpp:477-481](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/dawn/native/Features.cpp#L477-L481). A web page cannot request them.
- WebKit's bind-group check lists `R16unorm`, `Rg16unorm` and `Rgba16unorm` as `FormatType_Float | FormatType_UnfilterableFloat`, so Safari appears to accept a filtering binding that the spec and Chrome reject. [WebKit BindGroup.mm:879-885](https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebGPU/WebGPU/BindGroup.mm#L879-L885). The Safari 27.0 branch has the same lines. Portable code must not rely on it.

### Which browsers ship the tiers

| Browser | tier1 | tier2 | Where |
| --- | --- | --- | --- |
| Chrome | 142 | 142 | Windows, macOS, ChromeOS, Android, Android WebView at ship. Linux gets it with WebGPU on Linux. |
| Safari | 26.2 (released 12 Dec 2025) | 27.0 (released 14 Sep 2026) | ARM64 builds only: Apple silicon Macs, iOS, iPadOS, visionOS. Not Intel Macs. |

- Chrome: the 142 post announces both features. [What's New in WebGPU (Chrome 142)](https://developer.chrome.com/blog/new-in-webgpu-142). The intent to ship names Chrome 142 and lists "Windows, Mac, Android, Android WebView, ChromeOS", with Linux to follow WebGPU on Linux. [blink-dev: Intent to Ship](https://groups.google.com/a/chromium.org/g/blink-dev/c/4RXrc7Z5rto).
- Chrome Linux: WebGPU rollout starts in Chrome 144 with Intel Gen12+ on Vulkan [Chrome 144 post](https://developer.chrome.com/blog/new-in-webgpu-144#webgpu_on_linux) and adds NVIDIA on Wayland in 147 to 148 [Chrome 147-148 post](https://developer.chrome.com/blog/new-in-webgpu-147-148#webgpu_on_linux_nvidia).
- Dawn per backend: D3D12 always enables tier1, and tier2 when `R8_UNORM` has typed UAV load and store [PhysicalDeviceD3D12.cpp:176, 283-286](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/dawn/native/d3d12/PhysicalDeviceD3D12.cpp#L176). Metal always enables tier1, and tier2 with `MTLReadWriteTextureTier2` [PhysicalDeviceMTL.mm:756, 819-821](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/dawn/native/metal/PhysicalDeviceMTL.mm#L756). Vulkan enables both only if `shaderStorageImageExtendedFormats` is on and the 16-bit and snorm formats are color-attachment and blendable [PhysicalDeviceVk.cpp:619-646](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/dawn/native/vulkan/PhysicalDeviceVk.cpp#L619-L646).
- Safari tier1: added in [299147@main](https://commits.webkit.org/299147@main) ("supported on all Apple devices which support WebGPU"), then limited to `#if CPU(ARM64)` in [299569@main](https://commits.webkit.org/299569@main) after "crashes with some tier1 formats on Intel". The `safari-7623.1.14-branch` has the ARM64-only tier1 line [HardwareCapabilities.mm](https://github.com/WebKit/WebKit/blob/safari-7623.1.14-branch/Source/WebGPU/WebGPU/HardwareCapabilities.mm#L142-L144), and Apple lists Safari 26.2 as build `20623.1.14` [Safari 26.2 release notes](https://developer.apple.com/documentation/safari-release-notes/safari-26_2-release-notes). The `safari-7622.2.11-branch` (Safari 26.1, `20622.2.11`) has no tier line.
- Safari tier2: added in [316561@main](https://commits.webkit.org/316561@main) (6 July 2026), because a site "assumed enabling all features also enabled texture-formaters-tier2". The `safari-7625.1.29.10-branch` has both lines under `CPU(ARM64)` [HardwareCapabilities.mm](https://github.com/WebKit/WebKit/blob/safari-7625.1.29.10-branch/Source/WebGPU/WebGPU/HardwareCapabilities.mm#L144-L147), and Apple lists Safari 27.0 as build `20625.1.29` [Safari 27 release notes](https://developer.apple.com/documentation/safari-release-notes/safari-27-release-notes). The `safari-7624.*` branches (Safari 26.4 and 26.5) have tier1 only.
- Neither Safari release note names the tier features. The versions above come from the branches.

### What this means for sokol

sokol_app requests tier2 and never tier1 (`sokol_app.h:4247-4250`; upstream sokol master of 21 Nov 2026 is the same). So R16 reaches rocco on Chrome 142+ where the adapter has tier2, and on Safari 27+ on ARM64. On Safari 26.2 to 26.5 the adapter has tier1 only, sokol_app requests nothing, and `sg_query_pixelformat(SG_PIXELFORMAT_R16)` reports no support. Asking for tier1 when the adapter lacks tier2 would need a sokol_app change.

## 3. Decoders

### Native (Odin)

- **16-bit PNG:** `core:image/png` decodes 16-bit PNGs to 16 bits (`img.depth == 16`) and byte-swaps them to native order on little-endian hosts. [png.odin:803, 1620-1630 at dev-2026-11](https://github.com/odin-lang/Odin/blob/dev-2026-11/core/image/png/png.odin#L1620-L1630). rocco then keeps only the high byte: `engine/image_png_native.odin:7, 44-52` ("A 16-bit channel keeps its high byte"). So the native path needs no new decoder, only a 16-bit output.
- **Radiance .hdr and OpenEXR:** `core:image` has loaders for BMP, BNG, JPEG, NetPBM, PNG, QOI and TGA. `core:image/general.odin` only detects `.EXR` and `.HDR` file types; nothing registers a loader for them. [general.odin:88-96, 175-178, 225-228](https://github.com/odin-lang/Odin/blob/dev-2026-11/core/image/general.odin#L88-L96).
- **PFM:** `core:image/netpbm` reads and writes PFM (Portable Float Map, 32-bit float, 1 or 3 channels). [netpbm/doc.odin](https://github.com/odin-lang/Odin/blob/dev-2026-11/core/image/netpbm/doc.odin). It is uncompressed, but it is a float format Odin can already read.
- **vendor:stb/image:** the Odin binding exposes `load_16_from_memory` and `loadf_from_memory` [stb_image.odin:91, 98](https://github.com/odin-lang/Odin/blob/dev-2026-11/vendor/stb/image/stb_image.odin#L91-L99). Odin builds `stb_image.c` with no `STBI_ONLY_*` flag, so it includes the HDR decoder. Windows ships a prebuilt `.lib` and macOS a prebuilt `.a`; Linux must run `vendor/stb/src/build_stb.sh` first, because the Linux release copies `vendor/` without building it. [build_stb.sh](https://github.com/odin-lang/Odin/blob/dev-2026-11/vendor/stb/src/build_stb.sh), [nightly.yml](https://github.com/odin-lang/Odin/blob/master/.github/workflows/nightly.yml). The same `stb_image.c` could also be compiled by rocco's own build, as the Web build does.
- **vendor:OpenEXRCore:** Odin ships bindings to OpenEXRCore 3.5 (BSD-3-Clause). Windows links a prebuilt `OpenEXRCore-3_5.lib`; macOS links a prebuilt `darwin/OpenEXRCore-3_5.a` plus `system:c++`, because "The library contains C++ code (OpenJPH, for the HTJ2K and LJ2K codecs)"; other systems link `system:OpenEXRCore-3_5`. [exr_base.odin:1-24](https://github.com/odin-lang/Odin/blob/dev-2026-11/vendor/OpenEXRCore/exr_base.odin#L1-L24). There is no wasm build of it in Odin.

### Web build (stb_image)

The Web host compiles `stb_image.c` with `-DSTBI_NO_STDIO -DSTBI_ONLY_PNG` (`scripts/web/build-host.sh:50`) and declares only `stbi_load_from_memory` and `stbi_image_free` (`engine/image_png_web.odin:11-15`). The Web host cannot use `core:image/png`, because `png_os.odin` is built for every target but `js` and imports `core:os` (`#+build !js`) and rocco's engine is `freestanding_wasm32`. [png_os.odin](https://github.com/odin-lang/Odin/blob/dev-2026-11/core/image/png/png_os.odin).

- **16-bit PNG:** stb_image v2.30 reads "PNG 1/2/4/8/16-bit-per-channel" (`stb_image.h:24`). `stbi_load_16_from_memory` is part of the core API and is not gated by the `STBI_ONLY_*` flags (`stb_image.h:442-446`). `llvm-nm` on the current object shows `T stbi_load_16_from_memory`. An 8-bit PNG loaded this way is widened with `(v << 8) + v`, so 255 becomes 0xffff (`stb_image.h:1206-1220`). rocco only needs a foreign declaration.
- **Radiance .hdr:** stb_image reads Radiance RGBE (`#?RADIANCE` or `#?RGBE`, `FORMAT=32-bit_rle_rgbe`) through `stbi_loadf` (`stb_image.h:279-300, 7086-7332`). `STBI_ONLY_PNG` defines `STBI_NO_HDR` unless `STBI_ONLY_HDR` is also set (`stb_image.h:549-583`). Add `-DSTBI_ONLY_HDR` to keep the HDR decoder.
- **stbi_loadf on a PNG** does not keep 16 bits. It goes through the 8-bit path and then applies the LDR-to-HDR gamma (default 2.2) (`stb_image.h:1459-1477, 1869`). Use `stbi_load_16_from_memory` for 16-bit data.
- **stb_image has no OpenEXR decoder.** stb_image is MIT or public domain (end of `stb_image.h`).

Measured wasm cost (emcc 7.0.0, `-O2 -DSTBI_NO_STDIO`, `llvm-size` of the object before the final link, Odin's `vendor/stb/src/stb_image.c`):

| Flags | code (text) bytes | data bytes |
| --- | --- | --- |
| `STBI_ONLY_PNG` (today, release mode) | 29,273 | 2,573 |
| `STBI_ONLY_PNG STBI_ONLY_HDR` | 34,837 | 2,744 |
| no `STBI_ONLY_*` (all decoders) | 95,928 | 4,452 |

Adding the HDR decoder costs about 5.6 KB of code and pulls in `ldexp`. Dropping `STBI_ONLY_PNG` entirely costs about 67 KB of code. These are object sizes; the final Roc link may drop some unused code.

### EXR options

- **tinyexr v3** (v3.4.0, 7 Nov 2026): "a pure-C11 library with a public C API in `include/exr.h`". Codecs NONE, RLE, ZIP, ZIPS, PIZ, PXR24, B44/B44A, ZSTD, HTJ2K; "DWAA/DWAB intentionally unsupported". The core is "freestanding-capable" (only `<stdint.h>`, `<stddef.h>`, `<limits.h>`), file I/O is optional, and it builds for Emscripten WASM. License: core BSD-3-Clause; optional vendored zstd BSD-3-Clause and libdeflate MIT; WASM builds use the in-tree deflate. [tinyexr README](https://github.com/syoyo/tinyexr/blob/release/README.md). Note it is no longer the single-header C++ library of v1.
- **OpenEXRCore** through `vendor:OpenEXRCore` (above): the reference implementation, native only.

## 4. WGSL uniformity and automatic LOD

### What the spec says

- `textureSample`, `textureSampleBias`, `textureSampleCompare` and the derivative builtins (`dpdx`, `dpdy`, `fwidth` and their coarse and fine forms) trigger `derivative_uniformity` when uniformity analysis cannot prove uniform control flow. Its default severity is **error**. [WGSL §2.3.2 Filterable Triggering Rules](https://gpuweb.github.io/gpuweb/wgsl/#filterable-triggering-rules), [§17.7.8 textureSample](https://gpuweb.github.io/gpuweb/wgsl/#texturesample).
- "If one of these functions is called in non-uniform control flow, then the result is an indeterminate value." [WGSL §15.6.2 Derivatives](https://gpuweb.github.io/gpuweb/wgsl/#derivatives).
- `textureSampleLevel` ("explicit mip level") and `textureSampleGrad` ("explicit gradients") carry no uniformity rule. [§17.7.12](https://gpuweb.github.io/gpuweb/wgsl/#texturesamplegrad), [§17.7.13](https://gpuweb.github.io/gpuweb/wgsl/#texturesamplelevel).
- A global `diagnostic(off,derivative_uniformity);` turns the rule off for the whole module; `@diagnostic(...)` can also scope it to a function, block, `if`, `switch` or loop. [WGSL §2.3.3 Diagnostic Filtering](https://gpuweb.github.io/gpuweb/wgsl/#diagnostic-filtering).
- An entry point starts in uniform control flow, and control flow is uniform again after an `if` that started uniform. [WGSL §15.2 Uniformity](https://gpuweb.github.io/gpuweb/wgsl/#uniformity). `discard` turns the invocation into a helper invocation, and a quad that ends early "is not considered to produce non-uniform control flow". [§9.4.11](https://gpuweb.github.io/gpuweb/wgsl/#discard-statement), [§15.4](https://gpuweb.github.io/gpuweb/wgsl/#fragment-shaders-helper-invocations).

### What sokol-shdc emits

- sokol-shdc translates SPIR-V to WGSL with Tint and sets `spirv_options.allow_non_uniform_derivatives = true; // FIXME? => this allow texture sample calls inside dynamic if blocks`. [sokol-tools spirvcross.cc:476-478](https://github.com/floooh/sokol-tools/blob/5dd1001e9ed5571aa1c1ae3404073662bc71c232/src/shdc/spirvcross.cc#L476-L478).
- With that option, Tint's SPIR-V reader adds `diagnostic(off, derivative_uniformity)` to the module. [tint-extract parse.cc:90-94](https://github.com/floooh/tint-extract/blob/98b5f3e68d8e6ffed3629e94799fbb3a9b813da2/src/tint/lang/spirv/reader/ast_parser/parse.cc#L90-L94).
- rocco's committed WGSL has it at the top of each module (`engine/shader_basic.odin:21721` and 27 more; `engine/shader_particles.odin:765, 925`), and already calls `textureSample` (`engine/shader_basic.odin:22066, 22272`). sokol's own note: "The sokol shader compiler generally adds `diagnostic(off, derivative_uniformity);` into the WGSL output." (`sokol_gfx.h:2333-2334`; its claim that only Chrome recognizes it is out of date, see WebKit below).
- GLSL `texture()` becomes WGSL `textureSample`, `textureLod()` becomes `textureSampleLevel`, and `textureGrad()` becomes `textureSampleGrad` (seen in the generated WGSL above; the mapping is Tint's).

### What each compiler does

- **Tint (Chrome, Dawn):** a call to a derivative builtin, `textureSample`, `textureSampleBias` or `textureSampleCompare` gets a "required to be uniform" tag at the severity of the `derivative_uniformity` filter at that call, and no tag when the filter is `off`. [uniformity.cc:1817-1828](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/tint/lang/wgsl/resolver/uniformity.cc#L1817-L1828). Failures are errors by default (`kUniformityFailuresAsError = true`). [uniformity.h:49](https://github.com/google/dawn/blob/afdeef949122882257993ac2d154b64095949386/src/tint/lang/wgsl/resolver/uniformity.h#L49). So without the directive, a non-uniform `textureSample` fails shader-module creation in Chrome; with it, the module compiles.
- **WebKit (Safari):** the WGSL compiler had no uniformity pass until [309007@main](https://commits.webkit.org/309007@main) (10 March 2026) added `UniformityAnalysis.cpp`. The file is absent in the Safari 26.0, 26.2, 26.4 and 26.5 branches and present in the Safari 27.0 branch. The pass starts from the module's `derivative_uniformity` severity (default error) and honors function and statement filters. [UniformityAnalysis.cpp:322, 437-453](https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebGPU/WGSL/UniformityAnalysis.cpp#L322). So Safari 26 accepts any placement; Safari 27 behaves like Chrome.
- **Naga (Firefox, wgpu):** `const DISABLE_UNIFORMITY_REQ_FOR_FRAGMENT_STAGE: bool = true;` sets the `DERIVATIVE` and `IMPLICIT_LEVEL` requirement bits to zero, so Naga does not reject non-uniform derivatives. It also parses `derivative_uniformity` filters. [naga/src/valid/analyzer.rs:21-35, 900-925](https://github.com/gfx-rs/wgpu/blob/7d6a6fce9993b6df8b9a5a329e2f7b2b776f9704/naga/src/valid/analyzer.rs#L21-L35).
- **Native backends:** GLSL: "Implicit derivatives are undefined within non-uniform control flow". [GLSL 4.60 §8.9 Texture Functions](https://raw.githubusercontent.com/KhronosGroup/OpenGL-Registry/main/specs/gl/GLSLangSpec.4.60.pdf). Microsoft's flow-control page states the same rule for pixel shaders and gives the standard fix: compute coordinates and gradients outside the varying branch, then sample with explicit gradients (`texldd`) or explicit LOD (`texldl`) inside it. [Flow Control Limitations](https://learn.microsoft.com/en-us/windows/win32/direct3dhlsl/dx9-graphics-reference-asm-ps-instructions-flow-control).

### What rocco does today

- A Surface shader's `sample_<name>(uv)` is `textureLod(..., 0.0)` and `sample_<name>_lod(uv, lod)` is `textureLod(..., lod)` (`platform/shader-tools/wrappers.py:103-104`). Both become `textureSampleLevel`, so neither has a uniformity rule, and neither picks a mip by itself.
- The hook `rocco_surface(s, surface_input())` is called at the top level of `surface_color` and `surface_coverage`, after a closed `if` on a uniform (`platform/shader-tools/contract-v1/surface.glsl:176-182, 258-261`). Each fragment `main` calls those first and `discard`s after (`wrappers.py:134-138`). So the hook is entered in uniform control flow. `imported_surface()` already samples with `texture()` in the same place (`surface.glsl:162-172`).
- The post-shader wrapper's `sample_<name>` uses `texture()` (implicit LOD) (`wrappers.py:154`).

### What an automatic-LOD hook needs to stay valid

1. Compile: today every browser compiles any placement, because of the module directive. If sokol-shdc ever stops emitting it, Chrome and Safari 27+ reject a `textureSample` that the analysis cannot prove uniform.
2. Correct results: call the implicit-LOD sample only in uniform control flow. In practice that means at the top level of the hook, not inside an `if`, loop or early `return` whose condition depends on a varying, a texture value, or anything else not uniform. Otherwise the result is an indeterminate value on WebGPU and undefined in GLSL.
3. For sampling inside such a branch: take `dFdx(uv)` and `dFdy(uv)` at the top level of the hook, then call `textureGrad` (WGSL `textureSampleGrad`) inside the branch. Or compute an LOD from those gradients and call `sample_<name>_lod`. The derivatives themselves are subject to the same uniformity rule, so they must be taken at the top level too.
4. Mipmaps need a filterable format for trilinear filtering. On WebGPU, R16 unorm (and R32F without `float32-filterable`) needs a non-filtering sampler, so the mip is picked by nearest selection and the texel is not filtered.

## Gaps

- I ran no browser. Every browser claim comes from specs, release notes and source code. I did not test R16 on Chrome or Safari, nor a non-uniform `textureSample` on Safari 27.
- The Safari versions come from matching WebKit branch names (`safari-7623.1.14`, `safari-7625.1.29.*`) to the build numbers in Apple's release notes (`20623.1.14`, `20625.1.29`). Apple's notes do not name the tier features.
- WebKit's apparent acceptance of a filtering binding for 16-bit unorm is read from source, not tested.
- Chrome on Linux: tier support depends on the Vulkan driver passing Dawn's checks. I did not confirm which Linux GPUs get it. I did not check whether Chrome exposes tier1 on Intel Macs, where WebKit disabled it after crashes.
- Apple's current table has no Mac2 column. R32F filtering on M1 and M2 Macs rests on the June 2024 table's Mac2 column and its "union" note, which sokol also assumes.
- D3D11: I did not query a real device. I found no Microsoft Learn page for the FXC errors on gradients in loops (X3570, X4014); the flow-control page cited above is the Direct3D 9 shader-model page.
- The stb_image sizes are object sizes before the final link.
- Firefox was not researched beyond Naga.
- I did not check whether `core:image/netpbm` builds for `freestanding_wasm32`.
