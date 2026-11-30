# Research: shadow filters sized in world units

Date: 2026-11-30.
Status: open. Answers dex `q22alm3i`. Feeds the grilling `qglkmakq` and the build task `6s1zvmu3` (Soft shadows sized in world units). This note lives on the branch `research/world-unit-soft-shadows` and is not merged.
"This engine today" describes the engine on the research date.

## Question

The unicorn game wants wide, soft contact shadows with a radius in metres. Today `Pcf5` is the widest filter, at 2 texels, with comparison sampling and cascades. Compare PCF with a radius in world units, PCSS, and the VSM family (VSM, EVSM, ESM). For each, record quality, cost per pixel, light bleeding and cascade seams. Find which methods work under the D3D11 rule on SampleCmp, what SPIRV-Cross emits, and whether each backend can read one depth texture with a comparison sampler and as plain depth in the same pass.

## Summary

- **PCF with a world radius is the smallest change.** Convert the radius to texels per cascade (`r_texels = r_metres / texel_size`), sample a fixed-count disc (Vogel or Poisson), and rotate it per pixel with interleaved gradient noise. Godot, Bevy and the MJP sample all scale their kernel per cascade in this way ([Godot][godot-blur], [Bevy][bevy-jimenez], [MJP][mjp-disc]).
- **A fixed tap count over a wide radius trades banding for noise.** With rocco's cascades, 0.25 m is about 11 texels in cascade 0 and about 1.4 texels in cascade 3 (estimate below). Rocco has no TAA, so rotated-disc noise would stay on screen. Wide kernels also need a receiver-plane depth bias ([Microsoft][ms-csm], [NVIDIA 2008][nv08wp]).
- **The D3D11 rule goes away if the shader uses the level-zero compare.** `sample_c_lz` "can be used inside varying flow control", unlike `sample_c` ([Microsoft][ms-sample-c-lz]). With `textureLod(sampler2DArrayShadow, ..., 0.0)` and `GL_EXT_texture_shadow_lod` in the source, sokol-shdc emits `SampleCmpLevelZero`, `textureSampleCompareLevel`, `sample_compare(..., level(0))` and a zero-gradient `textureGrad` (tested, section 5). The engine could then sample the second cascade only in the blend band, and PCSS could exit early.
- **PCSS gives contact hardening but needs a plain depth read of the same map.** WebGPU, D3D11, Metal and GL core all allow this in one pass. sokol_gfx does not allow a `DEPTH` texture slot to pair with a non-comparison sampler, so the engine would need a second texture slot of type `unfilterable_float` that views the same image (section 5).
- **For a directional light, PCSS works naturally in world units.** Godot computes the search radius as the distance along the light times `tan(angular size)`, then multiplies by `1 / cascade width` ([Godot][godot-pcss-cascade]).
- **VSM, EVSM and ESM filter cheaply per pixel but need new passes and memory.** They need a colour moments target, blur passes per cascade, and 2 to 4 times the memory of the depth map. VSM has light bleeding. EVSM4 needs 16 bytes per texel at fp32 and, on the Web, the optional `float32-filterable` feature ([LVSM 2008][lvsm08], [WebGPU][wgpu-f32f]). For a world radius, the blur width in texels differs per cascade.
- **Other engines.** Unity URP ships fixed tent kernels in texels. HDRP and Godot ship PCSS driven by a light size (angular diameter for the Sun, a radius for local lights). Unreal VSM uses ray-marched shadow map samples sized by Source Angle or Source Radius. Bevy ships PCSS behind a feature flag with `soft_shadow_size`. None of them exposes a fixed penumbra width in metres. Godot's PCF comes closest: it scales its kernel to keep the first split's width in world units ([Godot][godot-blur]).

### This engine today

- `Shadow.filter` is `Hard`, `Pcf3` or `Pcf5`, a radius of 0, 1 or 2 texels (`engine/shadow_settings.odin:55-62`, `platform/Vocabulary.roc:504-506`). The host puts the radius in `fog_color.w` (`engine/frame_render.odin:390`).
- `sun_visibility_in` loops over a `(2r+1)^2` grid of `texture(sampler2DArrayShadow, ...)` taps. Each tap compares 2 x 2 texels in hardware (`engine/shaders/basic.glsl:211-234`). The sampler is LINEAR with `compare = GREATER_EQUAL`, on a reverse-Z `.DEPTH` array (`engine/render.odin:342-372`).
- With 2 to 4 cascades, `sun_visibility` always samples the current and the next cascade, then mixes them over the blend band. The comment says D3D needs uniform control flow around SampleCmp (`engine/shaders/basic.glsl:241-267`).
- `cascade_view` pads each cascade by `2 * (filter_radius + 1)` texels and snaps it to whole texels (`engine/cascade.odin:92-114`). The texel size per cascade is `2 * sphere.radius / (size - padding)`.
- The generated shaders call `SampleCmp` (HLSL), `textureSampleCompare` (WGSL) and `sample_compare` (MSL). Every WGSL module starts with `diagnostic(off, derivative_uniformity)` (decoded from `engine/shader_basic.odin`).
- The default `shadow_map` is 2048 and the default cascade count is 1 (`engine/launch.odin:35-36`). The engine has no temporal antialiasing.

## 1. PCF with a radius in world units

### Metres to texels per cascade

A cascade is an orthographic view, so one texel covers a fixed world width. In rocco, `texel = 2 * half / size`, where `half = sphere.radius * size / (size - padding)` (`engine/cascade.odin:94-99`). A radius `r` in metres is `r / texel_c` texels in cascade `c`.

Estimate, derived here from `cascade_splits`, `cascade_slice_near` and `cascade_sphere` with assumed inputs (60 degree vertical field of view, 16:9, near 0.1, 4 cascades, distance 150, weight 0.5, blend 0.1, map 2048, padding for Pcf5):

| Cascade | Depth range (m) | Texel (cm) | 0.25 m in texels | 1 m in texels |
| --- | --- | --- | --- | --- |
| 0 | 0.1 to 19.1 | 2.2 | 11.3 | 45 |
| 1 | 17.2 to 39.5 | 4.6 | 5.5 | 22 |
| 2 | 37.4 to 68.3 | 7.9 | 3.2 | 13 |
| 3 | 65.4 to 150 | 17.3 | 1.4 | 6 |

So a fixed radius in metres means a wide kernel near the camera and a narrow one far away. The unicorn game's work-around (`shadow_map` 512) makes each texel 4 times wider, which moves all of these numbers down by 4.

Padding (derived here). If the padding is `r` in world units plus one texel for the bilinear footprint, then `texel = 2 * (R + r) / (size - 2)`. The world radius adds to the sphere radius, which is simpler than the current texel padding. The Microsoft CSM article gives the same rule in texels: pad "the outer rim of the cascade by one-half the size of the PCF kernel", both in the cascade selection and in the projection ([Microsoft][ms-csm]).

### Tap patterns

- **Grid with bilinear compare taps.** Each compare fetch already returns a 2 x 2 bilinear PCF result ([Microsoft][ms-csm], [NVIDIA GDC 2008][nv08gdc]). A uniform or tent kernel of radius `r` texels takes about `(r+1)^2` fetches: URP uses 4 taps for Low, 9 for a 5x5 tent and 16 for a 7x7 tent ([URP Shadows.hlsl][urp-shadows-tent]). Bevy's default "Gaussian" filter uses Castaño's method, "9 samples ... to achieve the same as a regular 5x5 filter kernel" ([Bevy][bevy-filter-enum]). The cost grows with the square of the radius, so this does not scale to 11 or 45 texels.
- **Poisson disc.** NVIDIA's PCSS sample uses a fixed 16-point Poisson disc for both the blocker search and the filter. Its text says irregular spacing reduces "banding without unduly increasing the number of samples" ([NVIDIA 2008][nv08wp]). MJP's sample rotates a Poisson disc per pixel with a random rotation texture ([MJP Mesh.hlsl][mjp-disc]).
- **Vogel disc (golden-angle spiral).** Point `i` of `n` sits at radius `sqrt(i + 0.5) / sqrt(n)` and angle `i * 2.4` radians. Godot builds its PCF and PCSS kernels this way ([Godot get_vogel_disk][godot-vogel]). The pattern comes from Vogel's sunflower model ([Vogel 1979][vogel79]). The count can change without a new table, which a Poisson set does not allow. URP master and Unity's core PCSS use a Fibonacci spiral, which is the same family ([URP Shadows.hlsl][urp-shadows-disk], [Unity PCSS.hlsl][unity-pcss]).
- **Rotation by interleaved gradient noise (IGN).** Jimenez's Call of Duty talk pairs "Interleaved Gradient Noise" with "a spiral-like sampling pattern" in an 8-tap shadow filter ([Jimenez 2014][jimenez14]). Godot rotates its Vogel disc by IGN of `gl_FragCoord` ([Godot][godot-ign]). Bevy's `Temporal` filter uses "8 samples in spiral pattern, randomly-rotated by interleaved gradient noise" ([Bevy][bevy-filter-enum]). URP master rotates its disc by IGN too ([URP Shadows.hlsl][urp-shadows-disk]).

### Tap counts, noise and banding

- NVIDIA's whitepaper calls 16 taps for the blocker search and 16 for the filter common, "equal to what many shipping games do today" ([NVIDIA 2008][nv08wp]). The 2005 sketch used 36 search and 64 filter samples ([Fernando 2005][fernando05]).
- Godot's directional quality levels use 1 to 32 PCF taps and 4 to 32 PCSS taps. Soft Medium is 8 PCF taps and 12 PCSS taps ([Godot quality][godot-quality]). Its docs warn that low settings "may result in shadows looking grainy" ([Godot ProjectSettings][godot-projectsettings]).
- "Irregular sampling trades banding for noise" ([NVIDIA GDC 2008][nv08gdc]). A regular grid with too few taps shows steps. A rotated disc shows grain instead.
- Godot adds `taa_frame_count` to the noise input, and Bevy uses `frame_count` only in its temporal mode, so that TAA can average the grain over frames ([Godot][godot-ign], [Bevy][bevy-jimenez]). Bevy's docs say its soft shadows "are rather noisy if not using the temporal mode" ([Bevy DirectionalLight][bevy-soft-size]). Rocco has no TAA, so a static IGN pattern is the realistic choice, and grain will show when the radius is many texels wide.
- Engines clamp the kernel. MJP clamps the scaled filter to `[1, MaxKernelSize]` texels ([MJP Mesh.hlsl][mjp-disc]). Bevy keeps the PCSS blur at 0.5 or more because smaller "will look unacceptably aliased" ([Bevy PCSS][bevy-pcss]). URP master keeps its kernel radius at 0.5 texels or more ([URP ShadowUtils][urp-kernel-percent]).

### Keeping the penumbra the same width across cascade seams

- **Scale the texel radius by the cascade's texel size.** MJP multiplies the filter size by `CascadeScales[cascadeIdx]` and clamps it ([MJP Mesh.hlsl][mjp-disc]). His post says the sample keeps the kernel fixed in world space by scaling it to each cascade, except for the FixedSizePCF mode ([MJP 2013][mjp13]). Bevy turns its offsets into UV with `blur_size / (texel_size * shadow_map_size)`, where `texel_size` is the cascade's world texel size, plus an "empirically chosen fudge factor" ([Bevy][bevy-jimenez], [Bevy cascade.rs][bevy-cascade]).
- **Godot PCF** multiplies the kernel by `split_offsets.x / split_offsets.N`, "with reference to the first split to reduce discrepancy between shadow splits". It skips this scale when split blending is on ([Godot][godot-blur]).
- **Blend band.** Both Microsoft's CSM article and rocco blend two cascade results over a band. Microsoft's shader "performs a dynamic branch so that the vast majority of pixels only read from the current cascade" ([Microsoft][ms-csm]). Rocco samples both cascades everywhere because of the D3D rule (`engine/shaders/basic.glsl:241-267`). Section 5 shows how to lift that rule.
- **Pad each cascade** by half the kernel, as above ([Microsoft][ms-csm]).
- A seam still shows where the far cascade cannot represent the radius. At 1.4 texels in cascade 3, the minimum clamp makes the far penumbra wider than requested, and blocker detail is coarser.

### Depth bias for wide kernels

- "Depth bias becomes even more important when large PCF kernels are used." A tap far from the centre compares against a texel of a different surface point, so a flat receiver can shadow itself ([Microsoft][ms-csm]).
- The fix is a receiver-plane bias. Offset the compare depth of each tap along the local depth gradient, by an amount that grows with the tap's distance from the centre ([NVIDIA 2008][nv08wp], [Microsoft][ms-csm]). MJP's `UsePlaneDepthBias_` path does this per tap ([MJP Mesh.hlsl][mjp-disc]).
- The gradient comes from `ddx`/`ddy`. With cascades, Microsoft computes the derivative on light-view coordinates that do not depend on the cascade. Otherwise "some pixels in a pixel quad choose a different cascade" and the offsets are "completely wrong" ([Microsoft][ms-csm]). Rocco's normal offset (`shadow.z`, in world units) helps but does not grow with the kernel.

## 2. PCSS

### The algorithm and its cost

- Fernando's three steps: blocker search, penumbra estimate, then PCF with a kernel "proportional to the penumbra estimate". The estimate is `wPenumbra = (dReceiver - dBlocker) * wLight / dBlocker`, from a parallel planes approximation ([Fernando 2005][fernando05]).
- The search region comes from similar triangles: `LightRadius / d = SearchRadius / (d - znear)`. "In practice, 4x4 or 5x5 samples is sufficient" for the search. Hellgate: London used 16 point taps to search and 16 PCF taps ([NVIDIA GDC 2008][nv08gdc]).
- Cost per pixel is about `B` plain reads for the search, plus `N` compare taps when the search finds a blocker. The NVIDIA shader returns 1 early when there is no blocker, "this saves filtering" ([NVIDIA 2008][nv08wp]). That early exit is non-uniform control flow (section 5).
- Too few search samples leave "holes in the penumbra due to missing blockers" ([NVIDIA 2008][nv08wp]).
- PCSS with a VSM, CSM or ESM filter step can use summed-area tables or mip chains so that a variable kernel costs a fixed number of fetches ([NVIDIA GDC 2008][nv08gdc], [NVIDIA 2008][nv08wp]).

### The plain depth read

- The blocker search needs "the actual depth values", not a comparison result ([NVIDIA 2008][nv08wp]). NVIDIA's code reads `tDepthMap.SampleLevel(PointSampler, ...)` for the search and `SampleCmpLevelZero(PCF_Sampler, ...)` for the filter, on the same texture ([NVIDIA 2008][nv08wp]).
- Godot reads the same `texture2D` with `SAMPLER_LINEAR_CLAMP` for the search and with `shadow_sampler` for the filter ([Godot][godot-pcss-fn]). Unity's core PCSS reads `SAMPLE_TEXTURE2D_LOD(shadowMap, pointSampler, ...)` for the search ([Unity PCSS.hlsl][unity-pcss]). Bevy binds a second, non-comparison sampler for the directional shadow array ([Bevy bindings][bevy-bindings-wesl]).
- Section 5 covers the rules per backend and the sokol limit.

### PCSS with cascades and a directional light

- For a light at infinity, `wLight / dBlocker` tends to the light's angular size. The penumbra becomes `w = (dReceiver - dBlocker) * 2 * tan(theta / 2)`, where `theta` is the angular diameter and the depths are distances along the light (derived here from Fernando's formula). Both terms are in metres, so the result is a width in metres.
- In a rocco cascade the light depth is linear. A depth difference in the map is `delta_ndc * (hi.z - lo.z)` metres, with a different `hi.z - lo.z` for each cascade (`engine/cascade.odin:94-114`, derived here). Reverse Z means a blocker has a greater stored depth than the receiver.
- Godot directional PCSS: `test_radius = (range_pos - range_begin) * tan(angular_distance)`, the distance from the cascade's near plane along the light times the angle. It then multiplies by `uv_scale = 1 / cascade width` ([Godot][godot-pcss-cascade], [Godot light_storage][godot-angular], [Godot cull][godot-uvscale]). The search radius therefore covers every blocker that could reach the receiver, in world units, per cascade. Godot samples two cascades only when split blending is on ([Godot][godot-pcss-cascade]).
- Bevy directional PCSS: `search_size / (texel_size * shadow_map_size)` turns the search size into UV per cascade. The blur is `max((z_blocker - depth) * light_size / depth, 0.5)` ([Bevy PCSS][bevy-pcss], [Bevy blocker search][bevy-blocker]).
- Unity HDRP caps the cost with "Max Penumbra Size" and "Max Sampling Distance" ([HDRP Light][hdrp-light]). Unreal clamps the penumbra "to avoid sample divergence from the ray origin" ([Unreal VSM][ue-vsm]). Godot treats `shadow_blur` as "a maximum radius for the penumbra" in Hard mode ([Godot RenderingServer][godot-rs-quality]).
- Problems that come with cascades (from the sources above and the engine code): the search region near the camera can be dozens of texels wide; each cascade must be padded by the search radius as well as the filter radius; two cascades in a blend band can find different blockers because their resolutions differ.

## 3. VSM, EVSM and ESM

### VSM

- A VSM stores depth and depth squared in two channels. It can be filtered with mipmaps, anisotropic filtering, blurs and summed-area tables ([GPU Gems 3 ch. 8][gpugems3-8], [Donnelly and Lauritzen 2006][vsm06]). A lookup is one filtered fetch plus Chebyshev's bound `p_max = variance / (variance + d^2)` ([GPU Gems 3 ch. 8][gpugems3-8]).
- **Light bleeding.** The bound is an upper bound. It fails when several occluders overlap in the filter region. It is worst "when the ratio of a to b is large": the gap between two occluders is large compared to the gap from the lower occluder to the receiver ([GPU Gems 3 ch. 8][gpugems3-8], [LVSM 2008][lvsm08], [Microsoft][ms-csm]). The usual fix remaps `p_max` with `linstep(Amount, 1, p_max)`. It "is effectively free" but darkens detail when set high ([GPU Gems 3 ch. 8][gpugems3-8]). MJP notes it "results in over-darkening" ([MJP 2013][mjp13]).
- **Precision.** GPU Gems recommends 32-bit float textures and filtering, a minimum variance clamp, and a linear depth metric ([GPU Gems 3 ch. 8][gpugems3-8]). NVIDIA lists R32G32_FLOAT and notes FP16 can work ([NVIDIA GDC 2008][nv08gdc]). An orthographic cascade already has linear depth.
- **Blur cost.** "The cost of blurring the variance shadow map is theoretically linear in the filter width", and a separable blur is "significantly cheaper" than PCF of the same size. Summed-area tables make the lookup independent of width, at a higher setup cost and with precision loss of `log(width x height)` bits ([GPU Gems 3 ch. 8][gpugems3-8]).
- **The whole scene must be in the map.** If receivers are missing, the blur mixes object texels with the far clear value and loses occlusion. CSM and ESM share this limit ([NVIDIA GDC 2008][nv08gdc]).

### EVSM

- EVSM applies `e^(cx)` before taking the two moments, and also the negative warp `-e^(-cx)`. The minimum of the two bounds is used. It has "greatly reduced VSM-like light bleeding" and needs "a single, four-component 32-bit float texture" ([LVSM 2008][lvsm08]).
- MJP's sample clamps the exponent to 42 for fp32 and 5.54 for fp16, "to prevent overflow/underflow" ([MJP VSM.hlsl][mjp-evsm]). A 16-bit EVSM therefore keeps much of VSM's bleeding. MJP calls EVSM4 "4x FP32 components per texel, which is definitely not light in terms of bandwidth" ([MJP 2013][mjp13]).
- MJP measured EVSM4 at 2048 with 4xMSAA, mips, 8xAF and the widest filter at about 11.5 ms more than 7x7 PCF on his test GPU. 1024 maps cost about 3 ms more ([MJP 2013][mjp13]).

### ESM

- ESM stores one channel, `exp(c * z)`, and filters it. The authors use `c = 80` "for 32-bit floating point numbers" ([ESM 2008][esm08]).
- It fails where the receiver is not planar inside the filter region. The paper detects those pixels and falls back to PCF ([ESM 2008][esm08]). NVIDIA lists one R32 channel as its storage ([NVIDIA GDC 2008][nv08gdc]).
- In the paper's test scene ESM used 21 MB against 42 MB for VSM and 170 MB for CSM, with 5x5 Gaussian filtering ([ESM 2008][esm08]).

### What the VSM family would need in rocco

- A colour moments target per cascade, or a conversion pass from the depth map, plus separable blur passes. The shadow pass is depth-only today (`engine/render.odin:342-372`).
- With a radius in metres, the blur width in texels differs per cascade (the table in section 1). Cascade 0 needs the widest blur, which is the most expensive one.
- On the Web, `r32float`, `rg32float` and `rgba32float` are filterable only with the optional `float32-filterable` feature ([WebGPU][wgpu-f32f]). sokol_app requests it when the adapter has it, and sokol_gfx marks the formats filterable only then ([sokol_app][sokol-app-f32f], [sokol_gfx][sokol-gfx-f32f]). `rg16float` and `rgba16float` have the `"float"` sample type without a feature, so they filter, with the fp16 limits above ([WebGPU rg16float][wgpu-rg16f], [WebGPU rgba16float][wgpu-rgba16f]).
- Memory (derived here) for 4 cascades at 2048: depth32 64 MiB, VSM RG32F 128 MiB, EVSM4 RGBA32F 256 MiB, EVSM4 RGBA16F 128 MiB, ESM R32F 64 MiB. Mips add a third. A blur needs one more layer of the same format.
- Moments can be sampled with mips. `Sample` with an implicit LOD then needs uniform control flow, or `SampleGrad` with derivatives taken in uniform flow ([Microsoft][ms-csm]).

## 4. Quality, cost and artefacts per method

Fetches are per shaded pixel for one cascade. "Compare" is one bilinear comparison fetch (2 x 2 texels in hardware).

| Method | Shader fetches | Extra GPU passes | Memory per texel | Quality | Known artefacts |
| --- | --- | --- | --- | --- | --- |
| Hard (today) | 1 compare | none | 4 B (depth32) | aliased edge | stair steps, shimmer |
| Pcf3 / Pcf5 grid (today) | 9 / 25 compare | none | 4 B | fixed width in texels | width changes at each cascade seam |
| Tent grid, Castaño style | about `(r+1)^2` compare (4, 9, 16) | none | 4 B | smooth, uniform width | cost grows with `r^2` ([URP][urp-shadows-tent]) |
| PCF disc, world radius | `N` compare (8 to 32) | none | 4 B | uniform width in metres | grain from rotation, or banding without it; self-shadowing without receiver-plane bias; clamp at far cascades |
| PCSS | `B` plain + `N` compare, early exit with no blocker | none | 4 B | contact hardening | grain; holes when the search misses a blocker; parallel-plane error; cost spikes near the camera ([NVIDIA 2008][nv08wp]) |
| VSM | 1 filtered (2 channels) | moments write, 2 blur passes per cascade, optional mips | 8 B (RG32F) or 4 B (RG16F) | smooth, cheap wide blur | light bleeding; precision; whole scene must be in the map ([GPU Gems 3][gpugems3-8]) |
| EVSM4 | 1 filtered (4 channels) | as VSM | 16 B (fp32) or 8 B (fp16) | best of the family | little bleeding at fp32; fp16 exponent cap 5.54 ([MJP][mjp-evsm]) |
| ESM | 1 filtered (1 channel) | as VSM | 4 B (R32F) | good | errors on non-planar receivers ([ESM 2008][esm08]) |

With 2 to 4 cascades rocco runs the shader fetches twice for every pixel today. With level-zero compares the second run is needed only in the blend band (section 5).

## 5. Backend rules

### D3D11

- `SampleCmp` "can be invoked only from a pixel shader" ([SampleCmp][ms-samplecmp]). Its instruction, `sample_c`, runs only in the pixel shader ([sample_c][ms-sample-c]). `sample_c_lz` "behaves like sample_c, except LOD is 0, and derivatives are ignored" ([sample_c_lz][ms-sample-c-lz]), so `sample_c` uses derivatives.
- `SampleCmpLevelZero` "is identical to calling SampleCmp on mipmap level 0 only" ([SampleCmpLevelZero][ms-samplecmplz]). Its instruction, `sample_c_lz`, ignores derivatives. "In Pixel Shaders, this instruction can be used inside varying flow control when the texture coordinates are derived in the shader, unlike sample_c" ([sample_c_lz][ms-sample-c-lz]).
- `GatherCmp` (`gather4_c`) returns the four comparison results unfiltered. It is available in all six stages, compute included, so it does not depend on pixel-quad derivatives (inference from the stage table) ([gather4_c][ms-gather4-c]).
- So PCF with `SampleCmpLevelZero` or `GatherCmp`, PCSS with `Load`/`SampleLevel` reads, and early exits all work in non-uniform flow. Only `SampleCmp` and implicit-LOD `Sample` (VSM with mips) need uniform flow.
- Unity maps its shadow macro to `SampleCmpLevelZero` on D3D11 and WebGPU ([Unity D3D11.hlsl][unity-d3d11], [Unity WebGPU.hlsl][unity-webgpu]). The NVIDIA PCSS code and the MJP sample use `SampleCmpLevelZero` too ([NVIDIA 2008][nv08wp], [MJP Mesh.hlsl][mjp-disc]).

### What SPIRV-Cross emits (tested)

- SPIRV-Cross's HLSL backend emits `.GatherCmp` for a gather on a depth image, `.SampleCmpLevelZero` when the lookup has an explicit LOD or gradient, and `.SampleCmp` otherwise. The source comment says "the only thing we can get in HLSL is SampleCmpLevelZero" ([spirv_hlsl.cpp][spvc-hlsl]).
- Its GLSL backend notes that `textureLod` on `sampler2DArrayShadow` "does not exist in GLSL". With a constant LOD of 0 and no extension it writes `textureGrad` with zero gradients ([spirv_glsl.cpp][spvc-glsl]). GLSL 4.60 has `textureGrad(sampler2DArrayShadow, ...)` but no `textureLod` for that type ([GLSL 4.60 §8.9][glsl460]).
- Test for this note. Small fragment shaders sampled one `texture2DArray` with `sampler2DArrayShadow(...)`, compiled by the local `sokol-shdc` (sokol-tools-bin `11d0cf6`, 2026-08-29) with `-f bare` for `hlsl5`, `metal_macos`, `glsl430` and `wgsl`:

| GLSL source | HLSL 5 | MSL | GLSL 430 | WGSL |
| --- | --- | --- | --- | --- |
| `texture(s, vec4(uv, layer, ref))` | `SampleCmp` | `sample_compare(...)` | `texture` | `textureSampleCompare` |
| `textureLod(s, vec4(...), 0.0)` with `#extension GL_EXT_texture_shadow_lod : require` | `SampleCmpLevelZero` | `sample_compare(..., level(0.0))` | `textureGrad(..., vec2(0.0), vec2(0.0))`, no extension in the output | `textureSampleCompareLevel` |
| `textureGrad(s, vec4(...), vec2(0.0), vec2(0.0))` | `SampleCmpLevelZero` | `sample_compare(..., level(0))` | `textureGrad` | error: "WGSL does not support depth-reference sampling with explicit gradient" |
| `textureGather(s, vec3(uv, layer), ref)` | `GatherCmp` | `gather_compare` | `textureGather` | `textureGatherCompare` |

- So the portable level-zero form is `textureLod(..., 0.0)` with `GL_EXT_texture_shadow_lod` in the source. A zero `textureGrad` breaks the WGSL target, because sokol-shdc uses Tint for WGSL ([sokol-shdc docs][shdc-docs]).
- `texture()` inside a per-pixel `if` also compiled for WGSL. sokol-shdc's WGSL output starts with `diagnostic(off, derivative_uniformity)`, so WebGPU does not reject it, but the WGSL spec says the result is then "an indeterminate value" ([WGSL derivatives][wgsl-deriv]). The engine's committed WGSL carries the same line.

### WebGPU

- **Uniformity.** `textureSample`, `textureSampleBias` and `textureSampleCompare` trigger `derivative_uniformity`, an error by default ([WGSL diagnostics][wgsl-diag]). `textureSampleCompare` must be in a fragment shader ([WGSL textureSampleCompare][wgsl-tsc]). For `textureSampleCompareLevel`, "there is no requirement ... to be invoked in uniform control flow", and it "may be invoked in any shader stage" ([WGSL textureSampleCompareLevel][wgsl-tscl]). `textureGatherCompare` reads four texels from mip level 0 and is not in the derivative list ([WGSL textureGatherCompare][wgsl-tgc]).
- **One depth texture, two kinds of read: yes.** A `texture_depth_2d_array` binding has overloads for `textureSampleCompare*` and `textureGatherCompare` with `sampler_comparison`, for `textureSampleLevel` with a plain `sampler` ([WGSL textureSampleLevel][wgsl-tsl]), and for `textureLoad` with no sampler ([WGSL textureLoad][wgsl-tl]).
- **The sampler limit.** If a texture call uses a `sampler` whose layout type is `"filtering"`, the texture's `sampleType` "must be `float`" ([WebGPU validating GPUProgrammableStage][wgpu-validate]). "Depth textures cannot be used with "filtering" samplers, but can always be used with "comparison" samplers even if they use filtering" ([WebGPU depth formats][wgpu-depth-formats]). So the plain read must use `textureLoad` or a `"non-filtering"` sampler. Bevy declares its PCSS sampler as `SamplerBindingType::Filtering` on a `Depth` texture ([Bevy bindings][bevy-bindings-rs]), which this rule forbids. I did not test whether Bevy's PCSS runs in a browser.
- **Two bindings of one texture.** `depth32float` allows the sample types `"depth"` and `"unfilterable-float"` ([WebGPU depth formats][wgpu-depth-formats]). A `TEXTURE_BINDING` is the `constant` usage, and a list of only `input`, `constant`, `storage-read` or `attachment-read` usages is compatible ([WebGPU resource usages][wgpu-usage]). So two read-only bindings of the shadow array in one pass are valid.
- **Compatibility mode.** Without `"core-features-and-limits"`, `textureLoad` on a depth texture is not allowed, and a depth texture may only use `sampler_comparison` ([WebGPU validating GPUProgrammableStage][wgpu-validate]). PCSS would not work there.

### Metal

- A `depth2d_array` has `sample` (plain), `sample_compare`, `read` (no sampler), `gather` and `gather_compare` ([MSL 4.1 §6.13.11][msl]). So one depth texture argument can serve both reads.
- `sample_compare` takes a `level` option. In a fragment function, `sample` and `sample_compare` without an explicit LOD or gradient compute an implicit LOD from derivatives ([MSL 4.1 §6.13][msl]). "Derivatives are undefined within nonuniform control flow" ([MSL 4.1 §6.11.1.1][msl]). Level-zero and `read` calls do not depend on derivatives.
- Metal has no compile-time uniformity check like WGSL.

### GL core

- "Implicit derivatives are undefined within non-uniform control flow" ([GLSL 4.60 §8.9][glsl460]). `textureGrad` with zero gradients and `texelFetch` take no implicit derivatives. The gather functions read "from the base level-of-detail" ([GLSL 4.60 §8.9.4][glsl460]).
- A non-shadow lookup on a depth texture with comparison on is undefined, and so is a shadow lookup with comparison off ([GLSL 4.60 §8.9][glsl460]). Comparison mode is sampler state. "When a sampler object is bound to a texture unit, its state supersedes that of the texture object bound to that texture unit" ([GL 4.6 core §8.2, p. 184][glspec46]). So the same texture on two units, one with a compare sampler and one without, is defined.
- `texelFetch` skips all sampler-controlled operations, including "depth comparison" ([GL 4.6 core §11.1.3.2, p. 397-398][glspec46]).
- sokol's GL backend uses sampler objects. It binds one per texture unit and sets `GL_TEXTURE_COMPARE_MODE` to `GL_NONE` when the sampler has no compare function ([sokol_gfx GL sampler][sokol-gl-sampler]).

### sokol, the limit that matters

- sokol_gfx pairs each texture slot with a sampler slot. Its rules: `SG_IMAGESAMPLETYPE_DEPTH => SG_SAMPLERTYPE_COMPARISON`, and `UNFILTERABLE_FLOAT`, `SINT`, `UINT` need `NONFILTERING` ([sokol_gfx docs][sokol-gfx-rules]). Shader creation fails with "image sample type DEPTH can only be used with COMPARISON sampler" otherwise ([sokol_gfx validation][sokol-gfx-validate]).
- Test for this note. Using the same `shadow_tex` with a second, plain sampler (`texelFetch` or `textureLod(sampler2DArray(shadow_tex, depth_smp), ...)`) compiled on all four targets. The reflection paired view 0 (`DEPTH`) with a `FILTERING` sampler, which the rule above rejects.
- What passes the rule: declare a second texture, `@image_sample_type shadow_depth_tex unfilterable_float`, with `@sampler_type depth_smp nonfiltering`, and bind the shadow image to it as well. sokol-shdc then emits `texture_2d_array<f32>` (WGSL), `Texture2DArray<float4>` at `t1` (HLSL), `texture2d_array<float>` (MSL) and `sampler2DArray` (GLSL). `texelFetch` became `Load`, `read` and `textureLoad`. `textureGather` became `GatherRed`, `gather` and `textureGather` (tested here).
- sokol's binding check verifies a depth image only for `DEPTH` slots and filterability only for `FLOAT` slots, so an `UNFILTERABLE_FLOAT` slot accepts the depth image ([sokol_gfx bindings][sokol-gfx-abnd]). Its WebGPU backend creates texture views of depth images with `DepthOnly` aspect ([sokol_gfx WebGPU view][sokol-wgpu-view]). The D3D11 backend creates `.DEPTH` as `R32_TYPELESS` ([sokol_gfx][sokol-d3d11-fmt]).
- The basic shader uses 8 of sokol's 12 sampler slots and 11 of 32 view slots (`engine/shader_basic.odin`, [sokol_gfx limits][sokol-limits]), so one more of each fits.

## 6. What other engines ship

### Unity

- **URP (released docs, 6000.3).** Soft Shadows quality is Low "4 PCF taps", Medium "5x5 tent filter" (the default), High "7x7 tent filter" ([URP asset][urp-asset]). These are fixed widths in shadow map texels. No light size and no world radius.
- **URP master (commit `09e812d`, November 2026).** The code adds PCSS for URP lights, disabled on OpenGL Core and GLES3, and a kernel radius given as a percent of the shadow resolution ([URP ShadowUtils][urp-kernel-percent], [URP PCSS support][urp-pcss-support]). I did not find which Unity release ships this.
- **HDRP.** Directional: Low and Medium use "PCF Tent 5x5 (9 taps)", High uses PCSS. Area lights use EVSM at Medium and PCSS at High ([HDRP asset][hdrp-asset]). PCSS uses the light's Angular Diameter (degrees) for a directional light and Radius for a spot light. It exposes Blocker Sample Count, Filter Sample Count, Min Filter, Max Penumbra Size and Max Sampling Distance ([HDRP Light][hdrp-light]).

### Unreal Engine 5

- Virtual Shadow Maps use Shadow Map Ray Tracing (SMRT). It projects samples along rays "against the virtual shadow map" to get "contact hardening" ([Unreal VSM][ue-vsm]).
- "Shadow rays are distributed based on the light using Source Radius on local lights or Source Angle on Directional Lights." Ray count and samples per ray are console variables. The penumbra is clamped ([Unreal VSM][ue-vsm]).
- The docs contrast SMRT with PCF, which "blurs uniformly" ([Unreal VSM][ue-vsm]).

### Godot 4 (4.7.2)

- `light_angular_distance` (degrees, DirectionalLight3D only) turns on PCSS. It is Forward+ only ([Light3D][godot-light3d]). `light_size` "in Godot units" gives PCSS for omni and spot lights, on Forward+ and Mobile ([Light3D][godot-light3d]).
- `shadow_blur` scales the constant PCF blur ([Light3D][godot-light3d]). The kernel is a Vogel disc rotated by IGN, with 1 to 32 taps by quality ([Godot][godot-ign], [Godot quality][godot-quality]).
- Directional PCF scales the radius per split relative to split 0, so its width stays near the first split's width in world units ([Godot][godot-blur]). This is the closest any of these engines comes to a fixed width in metres.

### Bevy (0.20.1)

- `ShadowFilteringMethod`: `Hardware2x2`, `Gaussian` (Castaño, 9 taps for a 5x5 kernel, the default) and `Temporal` (Jimenez, 8 spiral taps rotated by IGN) ([Bevy][bevy-filter-enum]).
- `DirectionalLight::soft_shadow_size: Option<f32>` is "the size of the light" for PCSS. It needs the cargo feature `experimental_pbr_pcss` ([Bevy DirectionalLight][bevy-soft-size], [Bevy cargo features][bevy-features]).
- Hardware lookups on array textures use `textureSampleCompareLevel` ([Bevy][bevy-hw]).

### Summary

| Engine | PCF width unit | Light size or angle for PCSS | Fixed width in metres |
| --- | --- | --- | --- |
| Unity URP (released) | texels (3x3, 5x5, 7x7 tent) | no | no |
| Unity HDRP | texels at Low and Medium | Angular Diameter (deg), Radius | no |
| Unreal 5 VSM | not PCF | Source Angle, Source Radius | no |
| Godot 4 | texels scaled per split to split 0 | `light_angular_distance` (deg), `light_size` (units) | close, through the per-split scale |
| Bevy | texels, world-scaled with a fudge factor (Temporal) | `soft_shadow_size` (feature flag) | no |

## Gaps

- **FXC behaviour.** I did not compile the HLSL with D3DCompile on Windows. The claim that `SampleCmp` inside a per-pixel branch fails or warns comes from the documented `sample_c` rule, not from a test. The `SampleCmpLevelZero` output is tested only up to the HLSL text.
- **Metal binding of a depth texture to `texture2d_array<float>`.** The two-slot sokol route binds a `Depth32Float` texture to a `texture2d_array<float>` argument on Metal. MSL 4.1 says `sample_compare` needs a `depth*` type and that `float` textures may hold "single-precision" data ([MSL 4.1 §2.9, p. 42][msl]). I found no Apple text that allows or forbids this binding outright. A runtime test with the Metal validation layer is needed.
- **sokol at runtime.** I compiled the two-slot shader with sokol-shdc but did not create it with sokol_gfx or bind one image to both slots. The WebGPU, GL and D3D11 rules say it is valid. The sokol validation code shows no check that would refuse it.
- **Donnelly and Lauritzen 2006 and Lauritzen's thesis.** The author's site did not resolve and the thesis link returned an HTML page. The VSM facts here come from GPU Gems 3 chapter 8, the Microsoft CSM article and NVIDIA's GDC 2008 slides. The LVSM PDF used is a third-party mirror.
- **Castaño 2013.** I did not read the Witness blog post. Its tap counts come from Bevy's docs and URP's code.
- **Jimenez 2014 slides.** I read only the blog post, not the 400 MB slide deck. The spiral is described there as "spiral-like", not as a Vogel disc.
- **Unreal source.** Epic's renderer source needs an Epic account, so this note did not read it. `r.Shadow.FilterMethod` (PCF or PCSS for classic shadow maps) and `r.Shadow.MaxSoftKernelSize` appear only on community wikis, so they are left out of section 6.
- **URP master release.** The URP PCSS and kernel-radius code is on `master` in November 2026. I did not find release notes that name a Unity version.
- **Cost numbers.** No timings were taken on rocco. The texel table in section 1 uses an assumed camera, not a game's real one.
- **Bevy PCSS on the Web.** Bevy's PCSS sampler breaks the WebGPU filtering rule on paper. I did not check whether wgpu enforces it or whether Bevy turns PCSS off for WebGPU builds.

[fernando05]: https://developer.download.nvidia.com/shaderlibrary/docs/shadow_PCSS.pdf
[nv08wp]: https://developer.download.nvidia.com/whitepapers/2008/PCSS_Integration.pdf
[nv08gdc]: https://developer.download.nvidia.com/presentations/2008/GDC/GDC08_SoftShadowMapping.pdf
[vsm06]: https://doi.org/10.1145/1111411.1111440
[gpugems3-8]: https://developer.nvidia.com/gpugems/gpugems3/part-ii-light-and-shadows/chapter-8-summed-area-variance-shadow-maps
[lvsm08]: https://faculty.digipen.edu/~gherron/references/References/ShadowAlgorithms/FilteredShadowMaps/lvsm_web.pdf
[esm08]: https://jankautz.com/publications/esm_gi08.pdf
[jimenez14]: https://www.iryoku.com/next-generation-post-processing-in-call-of-duty-advanced-warfare/
[vogel79]: https://doi.org/10.1016/0025-5564(79)90080-4
[mjp13]: https://therealmjp.github.io/posts/shadow-maps/
[mjp-disc]: https://github.com/TheRealMJP/Shadows/blob/a83ce99377c7b46f2faecfbd7769726004f4db81/Shadows/Mesh.hlsl#L278-L350
[mjp-evsm]: https://github.com/TheRealMJP/Shadows/blob/a83ce99377c7b46f2faecfbd7769726004f4db81/Shadows/VSM.hlsl#L37-L45
[ms-csm]: https://learn.microsoft.com/en-us/windows/win32/dxtecharts/cascaded-shadow-maps
[ms-samplecmp]: https://learn.microsoft.com/en-us/windows/win32/direct3dhlsl/dx-graphics-hlsl-to-samplecmp
[ms-samplecmplz]: https://learn.microsoft.com/en-us/windows/win32/direct3dhlsl/dx-graphics-hlsl-to-samplecmplevelzero
[ms-sample-c]: https://learn.microsoft.com/en-us/windows/win32/direct3dhlsl/sample-c--sm4---asm-
[ms-sample-c-lz]: https://learn.microsoft.com/en-us/windows/win32/direct3dhlsl/sample-c-lz--sm4---asm-
[ms-gather4-c]: https://learn.microsoft.com/en-us/windows/win32/direct3dhlsl/gather4-c--sm5---asm-
[spvc-hlsl]: https://github.com/KhronosGroup/SPIRV-Cross/blob/78b75e2d99ccf038fd525ba1effad3ebe7b6aeb4/spirv_hlsl.cpp#L3989-L4006
[spvc-glsl]: https://github.com/KhronosGroup/SPIRV-Cross/blob/78b75e2d99ccf038fd525ba1effad3ebe7b6aeb4/spirv_glsl.cpp#L8820-L8840
[shdc-docs]: https://github.com/floooh/sokol-tools/blob/master/docs/sokol-shdc.md
[wgsl-diag]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L768-L780
[wgsl-deriv]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L14185-L14205
[wgsl-tsc]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L19260-L19267
[wgsl-tscl]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L19480-L19484
[wgsl-tgc]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L18542-L18598
[wgsl-tl]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L18749-L18758
[wgsl-tsl]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/wgsl/index.bs#L19723-L19733
[wgpu-validate]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/spec/index.bs#L8066-L8088
[wgpu-depth-formats]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/spec/index.bs#L18145-L18230
[wgpu-usage]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/spec/index.bs#L1103-L1145
[wgpu-f32f]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/spec/index.bs#L17414-L17422
[wgpu-rg16f]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/spec/index.bs#L17927-L17930
[wgpu-rgba16f]: https://github.com/gpuweb/gpuweb/blob/8cd78d6b361c10ba3f4011a71e49d8682961b5cf/spec/index.bs#L17986-L17989
[glsl460]: https://registry.khronos.org/OpenGL/specs/gl/GLSLangSpec.4.60.html
[glspec46]: https://registry.khronos.org/OpenGL/specs/gl/glspec46.core.pdf
[msl]: https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf
[sokol-gfx-rules]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L1094-L1100
[sokol-gfx-validate]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L25843-L25852
[sokol-gfx-abnd]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L26581-L26591
[sokol-gl-sampler]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L12189-L12194
[sokol-wgpu-view]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L20701-L20706
[sokol-d3d11-fmt]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L14350
[sokol-gfx-f32f]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L19284-L19292
[sokol-app-f32f]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_app.h#L4239-L4242
[sokol-limits]: https://github.com/floooh/sokol-odin/blob/baf5f3e28f8923a8efbc7007f9720066286e7972/sokol/c/sokol_gfx.h#L2463-L2464
[godot-ign]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/shaders/scene_forward_lights_inc.glsl#L304-L337
[godot-pcss-fn]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/shaders/scene_forward_lights_inc.glsl#L410-L452
[godot-pcss-cascade]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L2355-L2398
[godot-blur]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L2450-L2489
[godot-angular]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/storage_rd/light_storage.cpp#L785-L844
[godot-uvscale]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_scene_cull.cpp#L2348
[godot-vogel]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/renderer_scene_render_rd.cpp#L47-L57
[godot-quality]: https://github.com/godotengine/godot/blob/4.7.2-stable/servers/rendering/renderer_rd/renderer_scene_render_rd.cpp#L1219-L1261
[godot-light3d]: https://github.com/godotengine/godot/blob/4.7.2-stable/doc/classes/Light3D.xml#L57-L118
[godot-projectsettings]: https://github.com/godotengine/godot/blob/4.7.2-stable/doc/classes/ProjectSettings.xml#L3152-L3156
[godot-rs-quality]: https://github.com/godotengine/godot/blob/4.7.2-stable/doc/classes/RenderingServer.xml#L5139-L5142
[bevy-hw]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_pbr/src/render/shadow_sampling.wesl#L8-L25
[bevy-blocker]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_pbr/src/render/shadow_sampling.wesl#L27-L62
[bevy-jimenez]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_pbr/src/render/shadow_sampling.wesl#L149-L205
[bevy-pcss]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_pbr/src/render/shadow_sampling.wesl#L207-L311
[bevy-bindings-wesl]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_pbr/src/render/mesh_view_bindings.wesl#L20-L26
[bevy-bindings-rs]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_pbr/src/render/mesh_view_bindings.rs#L292-L305
[bevy-cascade]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_light/src/cascade.rs#L288-L334
[bevy-soft-size]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_light/src/directional_light.rs#L98-L116
[bevy-filter-enum]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_light/src/lib.rs#L285-L318
[bevy-features]: https://github.com/bevyengine/bevy/blob/v0.20.1/docs/cargo_features.md
[urp-asset]: https://docs.unity.com/en-us/engine/6000.3/manual/render-pipelines/universal-render-pipeline/urp-reference/universalrp-asset
[urp-shadows-tent]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl#L529-L637
[urp-shadows-disk]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl#L423-L466
[urp-kernel-percent]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/ShadowUtils.cs#L957-L963
[urp-pcss-support]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/ShadowUtils.cs#L749-L768
[unity-pcss]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.core/ShaderLibrary/Shadow/PCSS.hlsl#L377-L420
[unity-d3d11]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.core/ShaderLibrary/API/D3D11.hlsl#L139-L140
[unity-webgpu]: https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.core/ShaderLibrary/API/WebGPU.hlsl#L136
[hdrp-asset]: https://docs.unity3d.com/Packages/com.unity.render-pipelines.high-definition@17.0/manual/HDRP-Asset.html
[hdrp-light]: https://docs.unity3d.com/Packages/com.unity.render-pipelines.high-definition@17.0/manual/reference-light-component.html
[ue-vsm]: https://dev.epicgames.com/documentation/en-us/unreal-engine/virtual-shadow-maps-in-unreal-engine
