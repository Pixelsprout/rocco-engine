# Research: contact and screen-space AO in a forward renderer with no normal target

Date: 2026-11-30.
Status: open. Answers dex `cdefdjo3`. Feeds the grilling `wiwezsv6` and the build task `597hchv0`.
"This engine today" describes the engine on the research date. This note decides nothing.

## Summary

- Every screen-space method in this note can run from depth alone. Each one rebuilds the normal from depth when no normal target exists: SAO, HBAO, ASSAO, CACAO, XeGTAO, Filament and Unity URP all do this. The cost is a few extra depth taps and wrong normals at depth edges.
- GTAO is the method that best matches a ray-traced reference. XeGTAO is its public implementation and needs no TAA: it uses a 5x5 spatial denoiser. It costs 0.56 ms at 1080p on an RTX 2060 and 1.4 ms at 4K on an RTX 3070, at full resolution.
- ASSAO is the method behind Godot's Forward+ SSAO. It costs 0.28 to 1.12 ms at 1080p and 1.21 to 4.65 ms at 4K on a GTX 1080. It is a pixel-shader method and has a documented forward path that rebuilds normals.
- Godot's Compatibility renderer ships the cheapest option: one full-screen pass, depth only, no normals, no blur, about 0.6 ms at 1080p on a GTX 1650 Ti. It multiplies the final colour, so it also darkens direct light.
- To touch only ambient light, Godot Forward+, Bevy, Filament and Unity URP all draw depth before the lit pass, compute AO into a texture, and sample it in the lit shader. Each takes `min(baked occlusion, screen AO)` for the indirect terms.
- Unity URP documents the cheaper "After Opaque" choice: reuse the existing depth, skip the prepass, and multiply after the opaque pass. Unity warns that it over-darkens areas that also have baked occlusion. This is the path that fits rocco's Scene_Depth today.
- Analytic capsule occluders (Unreal capsule shadows) need no depth and no normal target, have no screen-space halos, and apply to ambient light only. Unreal reports 0.29 ms at 1080p for one character with 10 capsules on a Radeon 7870. Capsules cannot model a mane.
- No primary source gives a per-pass AO cost on any Apple M-series GPU. The build task must measure that.

## Question

The build task "Contact or screen-space ambient occlusion" (`597hchv0`) wants soft dark creases between the legs, under the belly and under the mane of the unicorn. It wants an optional pass with a measured cost. Which method fits a small forward renderer with no normal target, what does it need, how does it touch ambient light only, and what do Godot, Bevy and Filament ship?

## This engine today

- The Main pass draws lit parts into an HDR image and ends at `engine/frame_render.odin:436`. After it, `prepare_post` asks which inputs the enabled Post effects declare. Only then does `frame_render_depth` re-render Scene_Depth (`engine/frame_render.odin:438-444`, `engine/frame_render.odin:1054-1076`).
- Scene_Depth is single-sample R32F in the 0 to 1 reversed range. Every backend samples it with a nearest, non-filtering sampler, because WebGPU cannot filter R32F (`docs/guides/shader-contract.md:520-526`).
- Transparent Blend geometry does not write scene depth (`docs/guides/shader-contract.md:527`). A Blend mane would neither cast nor receive screen-space AO.
- The contract has no normal target and no history buffer. "Normals, motion vectors, history, arbitrary passes, and custom sky shaders require later contract versions" (`docs/guides/shader-contract.md:538`).
- The baked occlusion map scales the ambient and environment terms only (`engine/shaders/basic.glsl:318-326`). Fog is applied inside the lit shader (`engine/shaders/basic.glsl:378`).
- The lit shader uses view slots 0 to 14. Views 15 to 31 are reserved and free (`docs/guides/shader-contract.md:234-249`). Each of views 0 to 11 has a sampler, so all 12 sampler slots are taken: sokol has `SG_MAX_SAMPLER_BINDSLOTS = 12` and `SG_MAX_TEXTURE_SAMPLER_PAIRS = 32` (`sokol-odin/sokol/c/sokol_gfx.h:2463-2465` at pin `baf5f3e`). A new AO view must share an existing sampler through a texture-sampler pair.
- sokol supports compute passes on Metal, D3D11, desktop GL and WebGPU (`sokol_gfx.h:818-826`). rocco compiles GL shaders as `glsl430` (`engine/shader.odin:184`), which the compute path requires (`sokol_gfx.h:927-929`).
- The engine has per-pass GPU timestamps on D3D11 only, with rows for Main, Scene_Depth and Post (`engine/gpu_timing.odin:8-15`). It has no GPU pass timer on Metal.

## 1. The methods compared

### Quality, artefacts and temporal needs

| Method | Creases and contact | Main artefacts | Temporal filtering |
| --- | --- | --- | --- |
| Crytek SSAO (sphere samples) | Darkens creases, but also darkens flat surfaces | Self-occlusion on flat ground, halos, cache thrashing | No. Spatial "smart blur" only |
| Normal-oriented hemisphere (StarCraft II) | Removes flat-surface self-occlusion | Noise pattern, off-screen loss, halos | No. Several bilateral blur passes |
| HBAO (2008) | Horizon search gives good creases | Over-occlusion, banding at small step sizes | No. Cross-bilateral blur |
| HBAO+ | Full-resolution detail | Halos behind foreground objects unless a second depth layer is given | No |
| ASSAO and FidelityFX CACAO | Good; adaptive sample count | Haloing if the edge-aware blur is too soft | No |
| SAO (Alchemy AO) | "Grounded contact shadows, fine detail" | High-frequency temporal noise; needs a guard band | No |
| GTAO (Activision) | Matches ray-traced ground truth | Thin features over-occlude; needs a thickness heuristic | Yes. Relies on 6-frame reprojection |
| XeGTAO | Close to ground truth; tuned for thin crevices | Thin-occluder and halo errors grow with radius | Optional. 5x5 spatial denoiser works without TAA |
| Visibility bitmask (GTAO variant) | Lets light pass behind thin surfaces | Needs a constant thickness guess | Not required by the method |
| S4AO (Godot Compatibility) | Basic; assumes a screen-facing normal | View-dependent; no blur | No |
| Analytic capsules and spheres | Soft, stable contact between modelled parts | Self-shadowing on shapes that capsules fit badly | No |

Sources and details:

- **Crytek SSAO.** CryEngine 2 samples "a sphere" around each pixel, tests the samples against the z buffer, and reflects them on a random plane per pixel ([Mittring 2007 course notes, section 8.5.4.3](https://www.advances.realtimerendering.com/s2007/Mittring-Finding_NextGen_CryEngine2(Siggraph07%20Course%20Notes).pdf)). The slides list "Smart blurring (depth buffer)", "texture cache trashing" and "Results depend on asset tessellation and tweaking" ([Mittring 2007 slides](https://www.advances.realtimerendering.com/s2007/Mittring-Finding_NextGen_CryEngine2(Siggraph07).pdf)). Neither source gives a cost.
- **Normal-oriented hemisphere.** StarCraft II found that sphere samples make "the object becomes self-occluding at all times". It flips each offset vector into the hemisphere around the normal when its dot product with the normal is negative ([Filion and McNaughton 2008, section 5.5](https://www.advances.realtimerendering.com/s2008/SIGGRAPH2008%20-%20StarCraftII.pdf)). It down-samples depth to a quarter size on each side for cache efficiency, and sets off-screen samples to a far depth so they never occlude (same source). No cost is given.
- **HBAO.** It integrates horizon angles "inside the hemisphere of radius R oriented towards n". Its low-quality mode uses no normals and subtracts the half-sphere below the surface ([Bavoil and Sainz 2008 whitepaper](https://developer.download.nvidia.com/SDK/10.5/direct3d/Source/ScreenSpaceAO/doc/ScreenSpaceAO.pdf)). The high-quality mode "removes rare false shadowing artifacts and reduces banding artifacts" (same source).
- **HBAO+.** NVIDIA says HBAO+ "doubles the detail level of AO and runs three times faster" than HBAO ([NVIDIA HBAO+ page](https://developer.nvidia.com/rendering-technologies/horizon-based-ambient-occlusion-plus)). "To avoid over-occlusion artifacts, HBAO+ uses a simpler AO approximation than HBAO, similar to" SAO ([HBAO+ product.txt L15](https://github.com/NVIDIAGameWorks/HBAOPlus/blob/ea2885cfa9e07784648a028fdd0cb48a4c85da05/doc/_sources/product.txt#L15)). A second depth layer "enables removing halo artifacts behind foreground characters" ([HBAO+ product.txt L102-L104](https://github.com/NVIDIAGameWorks/HBAOPlus/blob/ea2885cfa9e07784648a028fdd0cb48a4c85da05/doc/_sources/product.txt#L102-L104)).
- **ASSAO.** Its de-noise blur is edge-aware "to prevent the effect bleeding into unrelated background or foreground objects, which causes haloing" ([Intel ASSAO paper](https://www.intel.ie/content/dam/develop/external/us/en/documents/adaptive-screen-space-ambient-occlusion-702913.pdf)). FidelityFX CACAO is "a highly optimised adaptation of the Intel(R) ASSAO" ([AMD CACAO manual](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/combined-adaptive-compute-ambient-occlusion/)).
- **SAO.** It keeps AlchemyAO's "grounded contact shadows, fine detail, and robustness to viewing direction". The authors accept "some high-frequency temporal noise in AO" and note the need for a guard band so off-screen geometry occludes ([McGuire, Mara and Luebke 2012](https://research.nvidia.com/sites/default/files/pubs/2012-06_Scalable-Ambient-Obscurance/McGuire12SAO.pdf)).
- **GTAO.** It matches "the ray-traced ground truth, in just 0.5 ms on a PS4 at 1080p" ([Jimenez et al. 2016](https://www.iryoku.com/downloads/Practical-Realtime-Strategies-for-Accurate-Indirect-Occlusion.pdf), abstract). It samples one direction per pixel, uses a 4x4 bilateral filter, and alternates 6 rotations with reprojection for "96 effective sampled directions per pixel" (same source, section 4). The talk says it had to "heavily rely on temporal filtering to stabilize the image" ([SIGGRAPH 2016 slides](https://blog.selfshadow.com/publications/s2016-shading-course/activision/s2016_pbs_activision_occlusion.pdf), slide 87). "Since we cannot infer thickness from a depth buffer, thin features tend to cast too much occlusion", so the paper adds a thickness heuristic (paper, section 4).
- **XeGTAO.** It "uses only a 5x5 depth-aware spatial denoising filter and relies on TAA for the temporal component, when available" ([XeGTAO README L60](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L60)). It uses a squared sample distribution "to better capture thin crevices" (L70). Thin features at depth edges cast "too much occlusion" and cause "haloing effects", and "the larger the near-field bounding radius setting, the worse the mismatch" (L85).
- **Visibility bitmask.** It replaces the two horizon angles with a bit field, so light can "pass behind surfaces of constant thickness" ([Therrien et al. 2023](https://arxiv.org/abs/2301.11376)). Bevy's SSAO tracking issue marks visibility bitmasks as done ([bevy#8888](https://github.com/bevyengine/bevy/issues/8888)). Filament exposes it as `useVisibilityBitmasks` with a `constThickness` ([Options.h L507-L532](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/include/filament/Options.h#L507-L532)).
- **S4AO.** Its author designed it to "not require half-resolution" and "not require a subsequent blur pass" ([godot#109447](https://github.com/godotengine/godot/pull/109447)). Each sample adds `normalize(vec3(duv, dz)).z`, "How 'directly overhead' is it?" ([s4ao_inc.glsl L54](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/drivers/gles3/shaders/s4ao_inc.glsl#L54)). So it treats every surface as facing the camera.
- **Analytic capsules and spheres.** Unreal's capsule shadows "ground a character to the scene" in indirectly lit areas, where shadow maps work poorly. Unreal warns of self-shadowing artifacts on arbitrary mesh shapes ([Unreal capsule shadows](https://dev.epicgames.com/documentation/en-us/unreal-engine/capsule-shadows-overview-in-unreal-engine)). Iñigo Quilez gives a closed-form, cosine-weighted occlusion of a sphere from a point with a normal. It costs "just an inversesqrt() (RSQ), a dot product and few muls" and has no tessellation artefacts ([Quilez, sphere ambient occlusion](https://iquilezles.org/articles/sphereao/)). Ambient occlusion fields precompute an occlusion field around each rigid occluder and look it up per fragment. They blend `1 - A` per occluder multiplicatively ([Kontkanen and Laine 2005](https://users.aalto.fi/~laines9/publications/kontkanen2005i3d_paper.pdf)), but the paper covers rigid bodies, not skinned ones.
- **Screen-space cone tracing.** Filament adds "ambient shadows from dominant light" by tracing a cone through depth along one light direction (`AmbientOcclusionOptions::Ssct`, [Options.h L479-L505](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/include/filament/Options.h#L479-L505)). It is directional, so it is a contact shadow rather than AO.

What this means for the three unicorn creases (inference from the sources above, not measured):

- Between the legs: legs are thin features at depth edges. Horizon methods over-occlude them and halo behind them (GTAO paper, XeGTAO L85). A small radius reduces this (XeGTAO L85). Capsules fit legs well.
- Under the belly: a concave fold seen from the side. Any hemisphere or horizon method resolves it. A belly capsule over the leg capsules also works.
- Under the mane: screen-space methods see the mane only if it writes depth, so a Blend mane does not count (`shader-contract.md:527`). Capsules cannot model a mane. Baked occlusion in the texture can cover a static mane crease.

### Cost at 1080p and 4K

No source reports an Apple M-series cost. The desktop numbers are below. 4K has four times the pixels of 1080p. In the ASSAO table, 4K costs 4.15 to 4.3 times the 1080p cost on a GTX 1080 (arithmetic from the table).

| Method | GPU | 1080p | 4K or nearest | Source |
| --- | --- | --- | --- | --- |
| GTAO, half resolution, with temporal | PS4 | 0.5 ms (0.35 ms AO, 0.15 ms denoise) | Not given | [GTAO slides 85-88](https://blog.selfshadow.com/publications/s2016-shading-course/activision/s2016_pbs_activision_occlusion.pdf) |
| XeGTAO High, full resolution | RTX 2060 | 0.56 ms | Not given | [README L17](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L17) |
| XeGTAO High, full resolution | RTX 3070 | Not given | 1.4 ms at 3840x2160 | [README L17](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L17) |
| XeGTAO High | Intel i7-1195G7 iGPU | 2.39 ms | Not given | [README L17](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L17) |
| XeGTAO Medium and High | GTX 1050 | 1.5 ms and 2.2 ms | Not given | [README L147](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L147) |
| XeGTAO bent normals | Any | About +25% | About +25% | [README L17](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L17) |
| ASSAO Medium | RTX 2060 | About 0.72 ms | Not given | [README L26](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L26) |
| ASSAO Low / Medium / High / Highest | GTX 1080 | 0.28 / 0.49 / 0.77 / 1.12 ms | 1.21 / 2.25 / 3.15 / 4.65 ms | [ASSAO Table 1](https://www.intel.ie/content/dam/develop/external/us/en/documents/adaptive-screen-space-ambient-occlusion-702913.pdf) |
| ASSAO Low / Medium / High / Highest | RX 480 | 0.64 / 1.01 / 1.34 / 2.07 ms | 2.58 / 4.09 / 4.74 / 7.44 ms | [ASSAO Table 1](https://www.intel.ie/content/dam/develop/external/us/en/documents/adaptive-screen-space-ambient-occlusion-702913.pdf) |
| ASSAO Low / Highest | Iris Pro 580 | 2.4 / 10.4 ms | Not given | [ASSAO Table 1](https://www.intel.ie/content/dam/develop/external/us/en/documents/adaptive-screen-space-ambient-occlusion-702913.pdf) |
| Godot ASSAO, Very Low to Ultra | RTX 4070 Laptop | 0.07 to 0.18 ms (resolution not stated) | Not given | [godot#110997 comment](https://github.com/godotengine/godot/pull/110997) |
| Godot GTAO PR, Very Low to Ultra | RTX 4070 Laptop | 0.05 to 0.26 ms (resolution not stated) | Not given | [godot#110997 comment](https://github.com/godotengine/godot/pull/110997) |
| XeGTAO, same laptop | RTX 4070 Laptop | 0.58 ms (resolution not stated) | Not given | [godot#110997 comment](https://github.com/godotengine/godot/pull/110997) |
| SAO, full resolution | GTX 680 | 1.59 ms | 3.01 ms at 2560x1600 | [SAO Table 3](https://research.nvidia.com/sites/default/files/pubs/2012-06_Scalable-Ambient-Obscurance/McGuire12SAO.pdf) |
| HBAO, half-res AO, full-res blur | GTX 280 | 3.5 ms AO + 2.5 ms blur at 1600x1200 | Full-res AO: 30 ms at 1600x1200 | [HBAO SIGGRAPH 2008 slides](https://developer.download.nvidia.cn/presentations/2008/SIGGRAPH/HBAO_SIG08b.pdf) |
| HBAO+ | Not given | No ms in its docs; "three times faster" than HBAO | Not given | [NVIDIA HBAO+ page](https://developer.nvidia.com/rendering-technologies/horizon-based-ambient-occlusion-plus) |
| S4AO (Godot Compatibility) | GTX 1650 Ti | About 0.6 ms | Not given | [godot#109447](https://github.com/godotengine/godot/pull/109447) |
| S4AO in VR | Meta Quest 3 (tile-based) | 72 fps fell to about 15 fps, later about 36 fps | Not given | [godot#109447 comments](https://github.com/godotengine/godot/pull/109447) |
| Unreal indirect capsule shadows | Radeon 7870 | 0.29 ms for one character with 10 capsules; about 0.05 ms per extra character | Not given | [Unreal capsule shadows](https://dev.epicgames.com/documentation/en-us/unreal-engine/capsule-shadows-overview-in-unreal-engine) |
| Filament high-quality AO upsample | Pixel 4 at 250 MHz | About 2.0 ms extra | Not given | [surface_ambient_occlusion.fs L34-L35](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/shaders/src/surface_ambient_occlusion.fs#L34-L35) |

## 2. Inputs, normals and resolution

| Method | Depth | Normal target | Rebuilds normals from depth | Half resolution | Shader type |
| --- | --- | --- | --- | --- | --- |
| Crytek SSAO | Yes | No | Not needed (sphere) | Not stated | Pixel |
| StarCraft II hemisphere | Yes | Yes (deferred G-buffer) | Not described | Quarter-size depth for sampling | Pixel |
| HBAO 2008 | Yes | Face normals | Yes, from `ddx`/`ddy` of position | Yes, half-res AO, full-res blur | Pixel |
| HBAO+ | Yes | Optional | Yes when none is given | No, "always rendered in full resolution" | Pixel |
| ASSAO | Yes | Optional | Yes, in its "forward path" | No; 2x2 deinterleaved quarter buffers | Pixel |
| CACAO | Yes | Optional | Yes, from depth derivatives | Optional downsampled mode with bilateral upsample | Compute |
| SAO | Yes | No | Yes, from the screen-space gradient | Filament runs it at 0.5 by default | Pixel |
| GTAO paper | Yes | Optional | Yes, "derived from it by differentiation" | Yes, then upsampled | Not stated |
| XeGTAO | Yes | Optional | Yes, built-in generator | No by default; suggests half with bilateral upsample | Compute |
| Bevy SSAO | Yes | Yes (`NormalPrepass`) | No | No | Compute |
| S4AO | Yes | No | No; assumes a screen-facing normal | No | Pixel |
| Capsules (Unreal) | For upsample only | No | Not needed | Yes, with depth-aware upsample | Compute (tiled) |
| Analytic sphere (Quilez) | No | No; uses the lit shader's normal | Not needed | Not needed | In the lit shader |

Sources:

- HBAO computes face normals "using ddx/ddy instructions" because interpolated normals "would generate false occlusion" ([HBAO slides](https://developer.download.nvidia.cn/presentations/2008/SIGGRAPH/HBAO_SIG08b.pdf)). The sample computes its normals "from the eye-space position in the pixel shader, not using interpolated per-vertex normals" ([HBAO whitepaper](https://developer.download.nvidia.com/SDK/10.5/direct3d/Source/ScreenSpaceAO/doc/ScreenSpaceAO.pdf)).
- HBAO+ requires depth and takes normals optionally. Normals "can add normal-mapping details to the AO", "but makes the integration more complex. We recommend starting with input normals disabled" ([HBAO+ product.txt L84-L94](https://github.com/NVIDIAGameWorks/HBAOPlus/blob/ea2885cfa9e07784648a028fdd0cb48a4c85da05/doc/_sources/product.txt#L84-L94)). NVIDIA says HBAO+ "is always rendered in full resolution, from full-resolution depths" ([NVIDIA HBAO+ docs](https://archive.docs.nvidia.com/gameworks/content/gameworkslibrary/visualfx/hbao/product.html)).
- ASSAO: "when forward path is used, only the depth texture is the input while the normalmap is reconstructed from the depth, which adds to the cost and produces slightly different results". It deinterleaves depth "into four quarter-depth buffers" ([Intel ASSAO paper](https://www.intel.ie/content/dam/develop/external/us/en/documents/adaptive-screen-space-ambient-occlusion-702913.pdf)).
- CACAO computes "an `implied` normal from the partial derivatives of a neighborhood of pixels in the depth buffer" and adds a bilateral upsample pass at downscaled resolution ([AMD CACAO manual](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/combined-adaptive-compute-ambient-occlusion/)).
- SAO "requires as input only a standard depth buffer", so "it integrates with both deferred and forward renderers". Its normal is the cross product of the screen-space position gradients (Eq. 4). Face normal recovery "is accurate within 0.2°", better than RGB8 G-buffer normals, but "at depth edges, normal recovery fails" ([SAO paper](https://research.nvidia.com/sites/default/files/pubs/2012-06_Scalable-Ambient-Obscurance/McGuire12SAO.pdf), sections 1, 2.2 and 3.1).
- GTAO takes "only the depth buffer and surface normals (which can be derived from it by differentiation or can be supplied separately)", and computes "on half-resolution, which is later upsampled" ([GTAO paper](https://www.iryoku.com/downloads/Practical-Realtime-Strategies-for-Accurate-Indirect-Occlusion.pdf), sections 3 and 4).
- XeGTAO: "It is always advisable to provide screen space normals to the effect, but in case that is not possible we provide a built-in depth to normal map generator". Its 16-bit viewspace depth "is however not compatible with built-in screen space normal map generator" ([README L136-L137](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L136-L137)). It runs three compute passes "just after the depth data becomes available (after the depth pre-pass or a g-buffer draw)" (L40-L43).
- Filament has three normal rebuilds: derivatives ("essentially results in half-resolution normals"), four depth taps, and an accurate method after Yuwen Wu ([geometry.fs L35-L117](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/src/materials/utils/geometry.fs#L35-L117)).
- Unity URP with Source = Depth "reconstructs the normal vectors using the depth texture". Normal Quality Low, Medium and High take 1, 5 and 9 depth samples ([URP SSAO overview](https://docs.unity.com/en-us/engine/6000.0/manual/lighting-overview/lighting/shadows-in-urp/post-processing-ssao/ssao)). Unity says the depth option is sometimes comparable, "but in certain cases, the Depth Normals option provides a significant increase in quality" ([URP SSAO reference](https://docs.unity.com/en-us/engine/6000.0/manual/lighting-overview/lighting/shadows-in-urp/post-processing-ssao/ssao-renderer-feature-reference)).
- Half resolution and small details. Godot's Half Size "is significantly faster but may miss small details" ([Godot environment docs](https://docs.godotengine.org/en/stable/tutorials/3d/environment_and_post_processing.html)). URP's Downsample "reduces the load on the GPU significantly, but makes the effect less detailed" ([URP SSAO reference](https://docs.unity.com/en-us/engine/6000.0/manual/lighting-overview/lighting/shadows-in-urp/post-processing-ssao/ssao-renderer-feature-reference)). Filament forces full-resolution AO when TAA upscaling is on, because "upscaling doesn't work well with quater-resolution SSAO" ([Renderer.cpp L845-L851](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/src/details/Renderer.cpp#L845-L851)).
- Unreal capsule shadows compute "at half resolution with a depth-aware upsample" and need compute shaders "because of the tiled deferred implementation" ([Unreal capsule shadows](https://dev.epicgames.com/documentation/en-us/unreal-engine/capsule-shadows-overview-in-unreal-engine)).
- Bevy's compute path needs 5 storage textures per stage, and it warns and does not load otherwise ([mod.rs L65-L68](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/ssao/mod.rs#L65-L68)). It does not work on WebGPU "because r16float is not a valid storage texture format" ([bevy#8888](https://github.com/bevyengine/bevy/issues/8888)). A compute version in rocco would need an R32F storage fallback on WebGPU, or a fragment pass.

## 3. Applying AO to ambient light only in a forward renderer

### What engines do

**A. Depth before the lit pass, AO texture sampled in the lit shader.** Godot Forward+, Bevy, Filament and Unity URP (by default) do this.

- Godot Forward+ forces a depth prepass when SSAO is on: `force_depth_pre_pass = ... || using_ssao || ...` ([render_forward_clustered.cpp L2198-L2199](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp#L2198-L2199)). The prepass also writes normal and roughness, and SSAO runs before the opaque pass (L1705, L2275).
- Filament draws a separate "Structure Pass", "a mipmapped depth pass, tuned for SSAO", at the AO resolution, before SSAO and the colour pass ([PostProcessManager.cpp L613-L616](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/src/PostProcessManager.cpp#L613-L616), [Renderer.cpp L1228-L1238](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/src/details/Renderer.cpp#L1228-L1238)). The colour pass then receives `.ssao` (Renderer.cpp L1478-L1480).
- SAO describes the same pattern: the "application's forward or deferred lighting pass then modulates environment an area illumination by A", and the input depth "typically arises from a depth-only prepass" ([SAO paper](https://research.nvidia.com/sites/default/files/pubs/2012-06_Scalable-Ambient-Obscurance/McGuire12SAO.pdf), sections 2 and 2.1).
- Each engine combines the screen AO with baked occlusion by `min`, not by product:
  - Godot: `ao = min(ao, ssao)` ([scene_forward_clustered.glsl L2096-L2103](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L2096-L2103)).
  - Bevy: `diffuse_occlusion = min(diffuse_occlusion, ssao_multibounce)` ([pbr_fragment.wesl L540-L551](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/render/pbr_fragment.wesl#L540-L551)).
  - Filament: `float diffuseAO = min(material.ambientOcclusion, ssao)` ([surface_light_indirect.fs L815-L817](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/shaders/src/surface_light_indirect.fs#L815-L817)).
  - Unity URP: `indirectAmbientOcclusion = min(indirectAmbientOcclusion, occlusion)` ([AmbientOcclusion.hlsl L67-L72](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/ShaderLibrary/AmbientOcclusion.hlsl#L67-L72)).
- Several engines let artists push AO into direct light, which fits a stylised look:
  - Godot's Light Affect is "the screen-space ambient occlusion intensity in direct light" and "not physically accurate" ([Godot environment docs](https://docs.godotengine.org/en/stable/tutorials/3d/environment_and_post_processing.html)). The shader applies `mix(1.0, ao, ao_light_affect)` to direct diffuse and specular ([L2313-L2314](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L2313-L2314), [L3143-L3145](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L3143-L3145)).
  - Unity URP's Direct Lighting Strength sets `directAmbientOcclusion = lerp(1, ssao, strength)` ([AmbientOcclusion.hlsl L36-L47](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/ShaderLibrary/AmbientOcclusion.hlsl#L36-L47)).
  - XeGTAO's sample attenuates "unshadowed direct lighting using the micro-shadowing approximation" ([README L128](https://github.com/GameTechDev/XeGTAO/blob/a5b1686c7ea37788eeb3576b5be47f7c03db532c/README.md?plain=1#L128)).
- Crytek "experimented by applying it on ambient, diffuse and specular shading but we found it works best on ambient only" ([Mittring 2007 course notes](https://www.advances.realtimerendering.com/s2007/Mittring-Finding_NextGen_CryEngine2(Siggraph07%20Course%20Notes).pdf)).

**B. Multiply the lit image after the opaque pass.** Godot Compatibility and Unity URP "After Opaque" do this.

- Godot Compatibility multiplies the scene colour in its post shader: `color.rgb *= s4ao(uv_interp)` ([post.glsl L163-L164](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/drivers/gles3/shaders/effects/post.glsl#L163-L164)). The Godot docs say "SSAO only acts on ambient light", which matches the Forward+ shader but not this post path.
- Unity URP After Opaque blends with `Blend One SrcAlpha` and returns `half4(0, 0, 0, ao)`, so it multiplies the opaque colour by AO ([ScreenSpaceAmbientOcclusion.shader L90-L111](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Shaders/Utils/ScreenSpaceAmbientOcclusion.shader#L90-L111)). Unity's docs say it "can increase performance when used with Depth as the Source", because Unity "does not perform the depth prepass to calculate SSAO and instead uses the existing depth values". "However, this can cause over-darkening of the areas that receive baked occlusion and real-time occlusion." It "can also increase performance on mobile devices that use tile-based rendering" ([URP SSAO reference](https://docs.unity.com/en-us/engine/6000.0/manual/lighting-overview/lighting/shadows-in-urp/post-processing-ssao/ssao-renderer-feature-reference)).

**C. Analytic occluders in the lit shader.** Unreal's forward renderer lists "Screen Space Techniques (SSR, SSAO, Contact Shadows)" as not supported, but lists "Capsule Shadows" as supported ([Unreal forward shading](https://dev.epicgames.com/documentation/en-us/unreal-engine/forward-shading-renderer-in-unreal-engine)). Indirect capsule shadows use precomputed lighting samples and darken indirect light only ([Unreal capsule shadows](https://dev.epicgames.com/documentation/en-us/unreal-engine/capsule-shadows-overview-in-unreal-engine)).

### What each choice costs in rocco

These costs follow from the engine facts above. They are estimates, not measurements.

- **B, multiply after Main (fits today's contract).**
  - Depth: reuse the existing Scene_Depth re-render. It already exists when another Post asks for it. Otherwise it is one new depth-only geometry pass.
  - Passes: one AO pass, plus one or two blur passes, at the Post stage before bloom (`engine/frame_render.odin:444`).
  - Bindings: none new in the lit shader. The Post contract already provides scene colour (view 0) and scene depth (view 1).
  - Quality cost: it darkens direct sunlight, emissive and fog as well as ambient light, because fog is already in the HDR colour (`basic.glsl:378`). It stacks on the baked occlusion map. Unity names this over-darkening.
- **A, depth before Main, AO sampled in the lit shader.**
  - Depth: move the Scene_Depth re-render before Main, or add a half-resolution "structure" pass as Filament does. If no Post needs Scene_Depth, this is a new depth-only geometry pass every frame, with vertex, skinning and Mask alpha work.
  - Passes: the AO and blur passes run between the depth pass and Main, so Main waits on them.
  - Bindings: one new view in a free slot (15 to 31). It must reuse an existing sampler, because all 12 sampler slots are taken. A `texelFetch` or nearest read at `gl_FragCoord` fits, since Scene_Depth already uses nearest sampling.
  - Contract: the platform fingerprint covers views and texture-sampler pairs, so the change needs a new contract version and a game rebuild (`docs/guides/shader-contract.md:138-142`). The engine wrapper owns lighting resources (`docs/guides/shader-contract.md:444-447`), so game Surface hooks need no change.
  - Quality: it touches only the ambient and environment terms, and combines with the baked map by `min`, as all four engines do.
  - MSAA: Scene_Depth is single-sample, so AO is per pixel. HBAO+ writes "a per-pixel AO value ... to all samples" of an MSAA target and reports no objectionable artefacts ([HBAO+ product.txt L108-L123](https://github.com/NVIDIAGameWorks/HBAOPlus/blob/ea2885cfa9e07784648a028fdd0cb48a4c85da05/doc/_sources/product.txt#L108-L123)). Bevy instead refuses to run with MSAA on ([mod.rs L510-L513](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/ssao/mod.rs#L510-L513)).
- **C, capsules in the lit shader.**
  - Depth: none. Bindings: a small per-draw or per-scene capsule list in an existing uniform or storage block.
  - Cost: per pixel and per capsule. Unreal reports 0.29 ms for one character with 10 capsules at 1080p on a Radeon 7870, using a half-resolution tiled pass.
  - Authoring: capsules per bone, like Unreal's Shadow Physics Asset. A mane needs another method.
- **Measurement.** The D3D11 GPU timer already splits Main, Scene_Depth and Post (`engine/gpu_timing.odin:15`). It can measure A and B on the Windows RTX machine. The M5 has no engine GPU pass timer today, so the build task must add one or use a Metal capture.

## 4. What Godot, Bevy and Filament ship

### Godot 4

- **Forward+ SSAO** is a port of Intel's ASSAO: the shader header reads "2016-09-07: filip.strugar@intel.com: first commit" and "2020-12-05: clayjohn: convert to Vulkan and Godot" ([ssao.glsl L16-L17](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/shaders/effects/ssao.glsl#L16-L17)). It reads the prepass normal buffer (`source_normal`, L73) and runs in compute.
- It applies SSAO to ambient light, combined with baked AO by `min`, with an optional multi-bounce fit from Jimenez et al. ([scene_forward_clustered.glsl L2096-L2103 and L2207-L2221](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L2207-L2221)). Light Affect pushes AO into direct light.
- Project settings offer Quality, Half Size, Adaptive Target and Blur Passes ([Godot environment docs](https://docs.godotengine.org/en/stable/tutorials/3d/environment_and_post_processing.html)).
- **SSIL** (screen-space indirect lighting) is Forward+ only. It scales ambient light by `1 - ssil.a` and adds `ssil.rgb * albedo` ([L2268-L2275](https://github.com/godotengine/godot/blob/7c97c297793ce4711679491d34693a5719a79ebe/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl#L2268-L2275)). The docs give no SSIL cost beyond "at the cost of performance".
- **Compatibility SSAO (S4AO)**, merged in November 2025 and available "since Godot 4.6", has "a different look, but should perform significantly better on low-end devices compared to SSAO in Forward+". Only Radius and Intensity apply there ([Godot environment docs](https://docs.godotengine.org/en/stable/tutorials/3d/environment_and_post_processing.html)). It multiplies the post colour (see section 3).
- **Reported cost.** Godot's docs give no ms. Its contributors report:
  - S4AO: about 0.6 ms at 1080p on a GTX 1650 Ti.
  - S4AO in VR: a Quest 3 fell from 72 fps to about 15 fps, later about 36 fps ([godot#109447](https://github.com/godotengine/godot/pull/109447)).
  - Forward+ ASSAO: 0.07 to 0.18 ms on an RTX 4070 Laptop, resolution not stated. A GTAO pull request costs 0.05 to 0.26 ms on the same laptop, and was closed unmerged ([godot#110997](https://github.com/godotengine/godot/pull/110997)).

### Bevy

- `ScreenSpaceAmbientOcclusion` is "heavily based on XeGTAO v1.30 from Intel" ([ssao.wesl L4-L5](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/ssao/ssao.wesl#L4-L5)). It requires `DepthPrepass` and `NormalPrepass` ([mod.rs L113](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/ssao/mod.rs#L113)).
- It runs three compute passes at full resolution: depth preprocess with 5 mips, GTAO, and a spatial denoise ([mod.rs](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/ssao/mod.rs)). Quality levels run from Low, 4 samples per pixel, to Ultra, 54 samples per pixel (L172-L175).
- It "does not apply to direct lighting, such as point or directional lights" (L97). Bevy "strongly recommended" TAA because it "greatly reduces SSAO noise" (L106-L108). It is "not supported on `WebGL2`, and is not currently supported on `WebGPU`" (L110), and requires `Msaa::Off` (L512).
- The lit shader takes `min` with the material occlusion, applies the GTAO multi-bounce fit, and derives specular occlusion from SSAO ([pbr_fragment.wesl L540-L551](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/render/pbr_fragment.wesl#L540-L551), [utils.wesl L3-L11](https://github.com/bevyengine/bevy/blob/370b958dc0867308d2fe671007e60d8619b33b13/crates/bevy_pbr/src/ssao/utils.wesl#L3-L11)).
- Bevy reports no cost. The 0.11 release notes give none ([Bevy 0.11](https://bevy.org/news/bevy-0-11/)). The original pull request lists half resolution with a bilateral upsample as future work ([bevy#7402](https://github.com/bevyengine/bevy/pull/7402)).

### Filament

- `AmbientOcclusionOptions` offers SAO (the default) or GTAO, with `resolution = 0.5f` by default, a bilateral filter, upsampling quality, optional bent normals, SSCT and visibility bitmasks ([Options.h L440-L533](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/include/filament/Options.h#L440-L533)). SSAO is `enabled = false` by default.
- It renders a separate half-resolution depth "Structure Pass" before SSAO and the colour pass (section 3). It rebuilds normals from that depth ([sao.mat L143-L149](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/src/materials/ssao/sao.mat#L143-L149), [geometry.fs](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/filament/src/materials/utils/geometry.fs#L35-L117)).
- The lit shader upsamples the AO texture with a bilateral filter, takes `min` with the material AO, and applies it to indirect diffuse and specular with multi-bounce terms. SSAO is skipped on blended materials ([surface_ambient_occlusion.fs](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/shaders/src/surface_ambient_occlusion.fs#L26-L70), [surface_light_indirect.fs L815-L853](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/shaders/src/surface_light_indirect.fs#L815-L853)).
- The only cost in the source is that the high-quality upsample "adds about 2.0ms @ 250MHz on Pixel 4" ([surface_ambient_occlusion.fs L34-L35](https://github.com/google/filament/blob/863e7d72420e99f4efbed8cafa6a343f3407018d/shaders/src/surface_ambient_occlusion.fs#L34-L35)).

### Also checked

- **Unity URP** offers Depth or Depth Normals as the source, Downsample, After Opaque, Direct Lighting Strength and three blur qualities. It rates Downsample and Blur Quality as "Very high" performance impact ([URP SSAO reference](https://docs.unity.com/en-us/engine/6000.0/manual/lighting-overview/lighting/shadows-in-urp/post-processing-ssao/ssao-renderer-feature-reference)). Its current source also has a GTAO pass with "compute shader and raster-fragment fallback" ([GTAOPass.cs](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/Passes/ScreenSpaceAmbientOcclusion/GTAOPass.cs)).
- **Unreal** supports capsule shadows but not SSAO in its forward renderer (section 3).

## Gaps

- No primary source gives a per-pass AO cost on any Apple M-series GPU. The closest data is from tile-based mobile GPUs: the Quest 3 frame rate drop in godot#109447, Filament's Pixel 4 note, and Unity's After Opaque note. These are not Apple GPUs.
- RTX numbers exist only for XeGTAO (RTX 2060 at 1080p, RTX 3070 at 4K) and for Godot contributors' RTX 4070 Laptop tests without a stated resolution. No source gives an RTX 2000-series cost at 4K, or a cost on the RTX in the Windows reference machine.
- HBAO+ documents no ms figures. NVIDIA gives only "three times faster" than HBAO.
- Crytek SSAO and the StarCraft II hemisphere method publish no cost.
- The FidelityFX CACAO pages read for this note give no performance table.
- Iwanicki's "Lighting Technology of The Last of Us" (SIGGRAPH 2013) could not be opened: the author's link and a disc mirror returned 404, and the ACM copy returned 403. A search index of the talk says it computes ambient occlusion from ellipsoid or sphere occluders analytically, as the fraction of the hemisphere a sphere covers. This note could not confirm the details or the cost.
- Unreal's capsule page does not say how the indirect mode behaves with a movable sky light, or how forward shading computes it.
- No source tests whether half-resolution AO keeps a crease as narrow as the gap between two unicorn legs. Godot and Unity only warn that half resolution "may miss small details".
- No engine read for this note splits ambient light into a second render target and composites AO later. Its bandwidth cost is unmeasured.
- The cost of moving Scene_Depth before Main is unmeasured. The existing Scene_Depth batching evidence is a CPU diagnostic (`docs/evidence/scene-depth-batching-metal-2026-11-06.json`).
