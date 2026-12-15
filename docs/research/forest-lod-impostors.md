# Research: LOD tiers, impostors and dithered fades in shipped engines

Date: 2026-12-15.
Status: open. Feeds the Forest at distance map (dex `xh811y3s`) and its tickets `oyc6wc8n`, `nythg6oq` and `ml4gwiet`. Research ticket: dex `29l8ll0p`.

## Question

How do shipped engines draw a large forest at distance? The note gathers facts for four decisions:

1. The impostor kind, its atlas, its lighting and its cost.
2. When an engine makes the impostor atlas, and how long a bake takes.
3. The fade between LOD tiers, its shadow-pass cost, and how it treats Mask (alpha-tested) leaves.
4. The far proxy past the impostor tier.

## The target these facts feed

From the ticket brief, not decided here:

- A 2 km x 2 km World of 128 m chunks, about 100,000 trees of 3 to 5 species, visible to about 1.5 km.
- 60 FPS on an Apple M5 and an i7-9700F desktop, and a best-effort WebGPU build.
- Full and reduced meshes stream per chunk within a load radius of about 244 m. Impostors and a far proxy stay resident past it.
- The host picks the tier per Draw from the distance to the camera. The engine instances Draws by mesh and surface per pass, and has cascaded shadows, Mask and Blend alpha modes, and a Render (render-to-image) feature.
- [ADR 0044](../adr/0044-an-author-makes-a-pack-from-prefabs.md): "The host always reads source files. A bake is an optional speed-up". So an impostor atlas must be possible to make at load time.

Lines marked "Derived" are arithmetic from the cited numbers and the target above. No source states them.

## 1. Impostor kinds

### Unreal Impostor Baker (Epic, built-in plugin)

Source: [Impostor Baker Plugin](https://dev.epicgames.com/documentation/en-us/unreal-engine/impostor-baker-plugin-in-unreal-engine) (Epic docs for UE 5.5 to 5.7, page updated 2025-04-15). The plugin started as Ryan Brucks's [ImpostorBaker](https://github.com/ictusbrucks/ImpostorBaker) repo (2018, UE4), which has `HemiOctahedronToUnitVector`, `Impostor_ThreeFrameBlend`, `Impostor_SingleFrame` and `M_CombineNormalsDepth` material functions. Brucks's [shaderbits blog post](https://shaderbits.com/blog/octahedral-impostors) is the original write-up, but its text loads by script and this note could not read it.

- Three types: "Full Sphere Impostor", "Upper Hemisphere Impostor" (views "from above the terrain"), and "Traditional Billboards LOD", which captures "fixed horizontal angles and a single image from above". Billboard "cards facing away fade using a dither effect".
- The two impostor types use one technique: "the impostor material finds the three captured frames closest to the current camera view, and blends between them". The three frames "are rendered onto a single sprite plane".
- Geometry: an impostor is "a sprite card that contains 8 triangles with 9 vertices". Traditional billboards "use 8 cards that contain 72 triangles with 81 total vertices".
- Cost: impostors are "generally much faster to render than billboards because they contain fewer vertices, even though the pixel shader is more expensive ... due to blending the three nearest frames". Mobile "falls back to a single frame sample". Billboards "still have worse overdraws for their masked materials". Billboards give "more resolution in the texture because only nine views are captured (in a 3x3 grid)".
- Fortnite: "we use Upper Hemisphere Imposters for all of our trees when Nanite is disabled". "For distance foliages, we use a value of 12 for the imposter's XY frame distribution ... a total of 144 frames". "Epic Games uses a resolution of 2048 for its projects, such as Fortnite Battle Royal."
- Maps: "The majority of impostors only require BaseColor and Normal." Scalar maps (Specular, Roughness, Metallic, Opacity, Opacity Mask, Depth and others) pack into the channels of one texture. The opacity mask is a "distance field alpha" in BaseColor alpha, and it also masks a built-in subsurface term.
- Depth use: three Parallax Modes. "No Parallax", "Single Sample Parallax" ("similar to Bump Offset"), and "Iterative Parallax: The most expensive option". "Full Iterative Parallax ... chooses the best ray result for each pixel from a neighbor frame".
- Capture: orthographic by default, because "the material with parallax recreates accurate perspective later". Scene Capture Resolution should be "at least twice the resolution of each subframe": a 4096 atlas with 16 frames gives 256 x 256 sub-frames, and the default capture of 512 renders them "at 200% screen percentage".
- The bake also generates "sprite geometry cutouts" from the capture mips, to trim the card to the silhouette.

### Amplify Impostors (Unity asset)

Source: [Amplify Impostors manual](https://wiki.amplify.pt/index.php?title=Unity_Products:Amplify_Impostors/Manual).

- Spherical: latitude-longitude shots, "simpler and faster" shader, no blending, so "popping between frames is fairly noticeable".
- Octahedron: each view has three neighbour frames, which the shader blends. No popping, but the "shader complexity is higher", with ghosting at close range.
- HemiOctahedron: the same number of shots from the upper hemisphere only, which doubles angular precision. It is wrong from below.
- "a value of 16 represents a total 256 different shots". Pixel padding example: 32 px.
- Packed maps: Albedo (RGB) with Alpha Mask (A); Specular (RGB) with Smoothness (A); Object Normals (RGB) with Depth (A); Emission (RGB) with Ambient Occlusion (A).
- Cost: texture sampling and bandwidth are "generally the bottleneck on impostors". Smaller, compressed atlases help. A Custom Shape Editor trims transparent areas to cut overdraw.
- Shadows can look odd up close, because frame blending does not match the binary nature of shadows and light depth differs from camera depth. "Shadow Bias" and "Shadow View" settings tune this.
- Recommended use: replace the last LOD, not all LODs. Unity LOD cross-fade is supported.

### Godot

- Godot 4 has no built-in impostor. The [visibility ranges page](https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html) names a Sprite3D in place of a distant tree as an example.
- [wojtekpil/Godot-Octahedral-Impostors](https://github.com/wojtekpil/Godot-Octahedral-Impostors) (MIT, Godot 3 code: `Spatial`, `yield`, `.shader` files, last push 2021): Full and Hemi sphere modes. Full sphere is "Only useful when the object is visible from below. For standard foliage a hemisphere should be better". Recommended grid 16 and atlas 2048. Maps: albedo, normal, depth, and ORM for the Standard profile. "Depth-based frame blending". Alpha "cut off (scissors) or dithered". A "Light" profile drops metallic, roughness and AO. An optional "shadow mesh" offset mesh fixes the billboard self-shadowing problem.
- [Octahedral Impostor LOD](https://godotengine.org/asset-library/asset/5528) (Godot 4, Forward+ and Mobile, custom licence): "144 baked views per object, blended, with per-pixel depth and normals". Quality modes "Low (1 view), Medium (3 blended views), High (3 blended views + depth parallax)". It switches tiers with Godot visibility ranges.

### Fixed-angle billboards and crossed cards

- Unity [BillboardAsset](https://docs.unity3d.com/560/Documentation/ScriptReference/BillboardAsset.html): images captured "at different view angles, evenly distributed around the Y-axis" (the page's figure shows eight), in one atlas. "SpeedTree billboards select an appropriate image ... according to the current view direction." SpeedTree Modeler exports a normal texture with the same atlas layout. The card mesh can be "more complex than a plain quad" to cut out transparent areas.
- [SpeedTree glossary](https://docs.unity.com/en-us/speedtree-modeler/10/glossary): "The lowest LOD of a SpeedTree is a billboard ... There can either just be one, or many billboards rendered from multiple directions around the tree."
- Horizon Zero Dawn: the tree LOD chain has "billboards involved in LOD four and five ... nothing really special there just cross planes" ([GDC 2018 talk video](https://www.youtube.com/watch?v=wavnKZNSYqU), about 42:40; [GDC Vault entry](https://www.gdcvault.com/play/1025530)). Quotes come from the talk's auto-captions.
- Wicked Engine (open source) draws a fixed-angle billboard that turns about Y only. It captures 36 angles around Y (`impostorCaptureAngles = 36`) at 128 x 128 each, with three maps per angle: albedo, normal and a surface map (occlusion, roughness, metalness, reflectance). It picks one slice per instance by angle, with no blend ([impostor_prepareCS.hlsl](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/shaders/impostor_prepareCS.hlsl), [wiScene.h](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/wiScene.h), [ShaderInterop_Renderer.h](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/shaders/ShaderInterop_Renderer.h)). The pixel shader runs the engine's full tiled lighting on the sampled normal ([impostorPS.hlsl](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/shaders/impostorPS.hlsl)).

### Per-vertex and per-pixel work of a three-frame impostor

The three.ez library is a compact readable example ([agargaro/octahedral-impostor](https://github.com/agargaro/octahedral-impostor)):

- The vertex shader takes the camera direction in impostor space, encodes it to the (hemi-)octahedral grid, picks the three frames and their weights, and projects the view ray onto each frame's plane to get three UVs ([vertex shader](https://github.com/agargaro/octahedral-impostor/blob/HEAD/src/shaders/impostor/octahedral_impostor_shader_vertex.glsl)).
- The fragment shader samples the colour atlas three times and blends by weight. It discards early when one frame dominates and its alpha is below the clamp ([map fragment](https://github.com/agargaro/octahedral-impostor/blob/HEAD/src/shaders/impostor/octahedral_impostor_shader_map_fragment.glsl)). Normals blend from the three normal-depth samples. Parallax is commented out.
- Derived: three-frame blending costs 3 samples per map, so 6 samples for colour plus normal-depth. Single-frame mode costs 2. Each parallax step adds depth reads.

### Derived numbers for the target

- Frame size: 2048 / 12 = about 170 px per frame for 12 x 12. 2048 / 16 = 128 px for 16 x 16.
- On-screen size: with a 60 degree vertical field of view at 1080 px, a 20 m tree is about 77 px tall at 244 m and about 12 px tall at 1.5 km. The tree height and field of view are assumptions.
- Atlas memory per 2048 map: 16 MiB as RGBA8, about 21.3 MiB with mips. A 1-byte-per-texel BC format gives 4 MiB, about 5.3 MiB with mips. Two maps (colour+alpha, normal+depth) for 5 species: about 213 MiB uncompressed or about 53 MiB in BC.
- WebGPU: "All features are optional", and `texture-compression-bc` is one of them ([WebGPU spec](https://www.w3.org/TR/webgpu/#texture-compression-bc)). The default `maxTextureDimension2D` is 8192 and `maxTextureArrayLayers` is 256.
- Vertices for 100,000 trees: 0.9 M as 9-vertex impostors, 8.1 M as 8-card billboards, 0.8 M as two crossed quads.

## 2. When an engine makes the atlas

| Engine or tool | When | How |
| --- | --- | --- |
| Unreal Impostor Baker | Editor, per asset or batch | Scene captures to render targets. Saves textures and a material instance, and can write the impostor as the mesh's last LOD ([docs](https://dev.epicgames.com/documentation/en-us/unreal-engine/impostor-baker-plugin-in-unreal-engine)) |
| Amplify Impostors | Editor | "Bake Impostor" button. Standard baking needs a Deferred pass ([manual](https://wiki.amplify.pt/index.php?title=Unity_Products:Amplify_Impostors/Manual)) |
| Godot plugins | Editor | wojtekpil: renders through a Viewport, one map per pass, then dilates ([baker.gd](https://github.com/wojtekpil/Godot-Octahedral-Impostors/blob/v2.0-new-baker/addons/octahedral_impostors/scripts/baking/baker.gd)). Octahedral Impostor LOD: editor bake, plus a GDScript API `OctaLOD.generate` and `OctaBaker.bake_to_file()` |
| SpeedTree in Unity | Modeler export, then import | The importer makes a BillboardAsset ([BillboardAsset](https://docs.unity3d.com/560/Documentation/ScriptReference/BillboardAsset.html)) |
| Horizon Zero Dawn | Offline | Billboards are hand-built LODs in the asset chain (talk, about 42:40) |
| Wicked Engine | Runtime | `RefreshImpostors` "Call once per frame to re-render out of date impostors" ([wiRenderer.h](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/wiRenderer.h)) |
| three.ez (WebGL) | Runtime | `createTextureAtlas` renders every grid view with the scene renderer into one multiple-render-target target ([createTextureAtlas.ts](https://github.com/agargaro/octahedral-impostor/blob/HEAD/src/utils/createTextureAtlas.ts)) |

Runtime bake details:

- Wicked Engine renders each dirty impostor with an orthographic camera fitted to the mesh bounding sphere. It renders mesh LOD 0, for each of the 36 angles, into 8x MSAA targets for albedo (RGBA8), normal (R11G11B10) and surface (RGBA8). It resolves them, then block-compresses each into a BC3 texture-array slice. The array holds `maxImpostorCount = 8` impostors ([wiRenderer.cpp](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/wiRenderer.cpp), [wiScene.cpp](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/wiScene.cpp)).
- three.ez defaults: `textureSize` 2048, `spritesPerSide` 16 (256 views), hemi-octahedron optional. It swaps each mesh's material for a capture material, renders every cell with viewport and scissor, and returns `albedo` and `normalDepth` textures ([createTextureAtlas.ts](https://github.com/agargaro/octahedral-impostor/blob/HEAD/src/utils/createTextureAtlas.ts)). Its author used it for 200,000 trees on a 3072 x 3072 terrain, with a meshoptimizer LOD from 15 to 100 and an impostor past 100 ([three.js forum](https://discourse.threejs.org/t/a-forest-of-octahedral-impostors/85735)).

Bake time:

- No primary source in this search gives a measured bake time per mesh. The wojtekpil README says only "The slower the graphics processing, the longer the baking time." A runtime billboard tool on the Unity Asset Store recommends baking in the editor because "billboard generation is a performance-intensive process" (secondary).
- Derived: the work is one draw of the full tree mesh per view and per pass. With MRT, 144 views make 144 draws, and 256 views make 256 draws. Five species at 144 views make 720 draws of a full tree mesh. Dilation, mip generation and any compression come on top. Wicked spreads this as a per-frame refresh. three.ez does it in one call.

## 3. The fade between tiers

### How engines fade

- Unity URP: Fade Mode Cross Fade sets `LOD_FADE_CROSSFADE` and passes the blend factor in `unity_LODFade` ([Make LOD transitions smooth](https://docs.unity3d.com/6000.7/Documentation/Manual/analysis/graphics-performance-profiling/lod/lod-group/lod-transitions-lod-group.html)). Two timing modes: a Fade Transition Width over part of each LOD's range (for example, 40% of the LOD0 range), or Animate Cross-fading with one fixed time. The page says a fixed time can reduce the number of transitioning LODs, but makes transitions more visible when the camera and object do not move.
- The URP fade is a screen-door clip. `LODFadeCrossFade` reads a dither texture at `positionCS.xy * _DitheringTextureInvSize` with point sampling and calls `clip` ([LODCrossFade.hlsl](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/ShaderLibrary/LODCrossFade.hlsl)). The pattern is fixed in screen space and has no per-frame offset. Choices are Bayer matrix, blue noise (default), and a "2x2 Stencil" mode that cuts shader variants at a "slightly higher" GPU cost ([UniversalRenderPipelineAsset.cs](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/Data/UniversalRenderPipelineAsset.cs), [UniversalRenderPipeline.cs](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/UniversalRenderPipeline.cs)).
- Unity SpeedTree mode morphs vertices between SpeedTree LODs. It does not support "transitions to billboard LODs. In that case, Unity falls back to cross-fading" (same transitions page).
- Unity terrain trees: `treeBillboardDistance` switches trees to billboards, and `treeCrossFadeLength` sets the distance over which a tree turns from billboard orientation to mesh orientation; at 0 a pop appears ([Terrain.treeCrossFadeLength](https://docs.unity3d.com/2019.2/Documentation/ScriptReference/Terrain-treeCrossFadeLength.html), [Terrain.treeBillboardDistance](https://docs.unity3d.com/2018.1/Documentation/ScriptReference/Terrain-treeBillboardDistance.html)).
- Unreal: a material flag, "Dithered LOD Transition: Whether meshes rendered with this material should support dithered LOD transitions." "Dither Opacity Mask", "When combined with Temporal Anti-Aliasing", gives "limited translucency" ([Material Properties](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-material-properties)).
- Unreal foliage: an End Cull Distance removes whole clusters "abruptly". A Start Cull Distance gives a per-instance `PerInstanceFadeAmount` from 1 to 0 for the material to mask with. "the entire cluster of instances change LODs simultaneously" ([Foliage Mode](https://dev.epicgames.com/documentation/en-us/unreal-engine/foliage-mode-in-unreal-engine)).
- Godot 4 visibility ranges: Fade Mode Disabled uses hysteresis and "provides the best performance as it doesn't force rendering to become transparent during the fade transition". Self "forces transparent rendering on the object during its fade transition, so it has a performance impact" ([Visibility ranges](https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html)). Self and Dependencies are "Only supported when using the Forward+ rendering method" ([GeometryInstance3D.xml](https://github.com/godotengine/godot/blob/2940f7956aa0a23e7486bacfb6182b2b65f6825a/doc/classes/GeometryInstance3D.xml)). The same page gives a manual dither recipe: both margins 0, ranges widened by the fade distance, and a distance-fade dither on both materials. It "is best used with only two LODs". Dithering is "faster to render compared to alpha blending" and has no transparency sorting glitches, but "a \"noisy\" pattern is visible during LOD fade transitions. This may not be as noticeable at higher viewport resolutions or when temporal antialiasing is enabled."
- Godot distance fade: Pixel Alpha "forces the material into the transparency pipeline (which leads, for example, to no shadows)". Pixel Dither renders "only ... a fraction of the pixels". Object Dither uses one value across the object and is faster ([Standard Material 3D](https://docs.godotengine.org/en/stable/tutorials/3d/standard_material_3d.html)).
- Wicked Engine impostors store a per-instance dither value, `max(0, fadeDistance - dist) / radius`, so an impostor dithers in over one bounding radius ([impostor_prepareCS.hlsl](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/shaders/impostor_prepareCS.hlsl)).
- Ghost of Tsushima grass does not dither between its two tiers. "the high LOD blends towards the low LOD as it nears it", and high-LOD tiles drop "three out of every four grass blades before they transition" to tiles twice the size ([GDC talk video](https://www.youtube.com/watch?v=Ibe1JBF5i5Y), about 08:55, auto-captions).

### Cost in the main pass and the shadow pass

- During a cross-fade both LODs draw. URP's `ShadowCasterPass` calls `AlphaDiscard` and then `LODFadeCrossFade(input.positionCS)` ([ShadowCasterPass.hlsl L69-L72](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Shaders/ShadowCasterPass.hlsl#L69-L72)). So both LODs also draw into the shadow map, and the dither runs in shadow-map pixel space. The stencil mode falls back to a dither texture "for the pass that has no stencil such as shadow and motion vector" ([UniversalRenderPipeline.cs](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/UniversalRenderPipeline.cs)). Derived: a cross-fading object makes its shadow casters use the discard path, even for an opaque LOD.
- Unreal: forum reports, not Epic docs, say the shadow passes switch LODs hard while the base pass dithers ([forum](https://forums.unrealengine.com/t/lod-fade-doesnt-fade-shadow/2879285)), and that dithered LOD needs a platform with TAA (secondary, [Cesium blog](https://cesium.com/blog/2022/10/20/smoother-lod-transitions-in-cesium-for-unreal/)).
- Horizon Zero Dawn does not fade LODs in the shadow pass. "every object rendered into cascade 0 will select a LOD as if it is 5 meters from the camera", and cascade 1 "as if it's 25 metres away". The cross-fade between cascades hides the change, which "increases render cost somewhat" but "almost completely solves the problem of shadow popping" (talk, about 43:08 to 45:20).
- Horizon Zero Dawn keeps a separate shadow chain: "two shadow casting meshes where we have six visual meshes". The first shadow LOD has about the triangle count of visual LOD 3. The second "is not alpha tested anymore, it's not animated anymore" (talk, about 45:41 to 50:10). The talk names a first cascade that renders only the player character, cascades 0 and 1 as standard shadow maps that vegetation draws into, and "a distance cascade which uses a height field based system to render out shadows" (about 43:08).
- Impostor shadows: Wicked turns the impostor quads to face the light in the shadow pass ([impostorVS.hlsl](https://github.com/turanszkij/WickedEngine/blob/28b5d21e71ccbf527f5c8091c223e5d99587a2e6/WickedEngine/shaders/impostorVS.hlsl)). Unreal's Shader Debug Mode traces "the camera and the sunlight (by viewing a dithered shadow)" through the frame grid ([Impostor Baker](https://dev.epicgames.com/documentation/en-us/unreal-engine/impostor-baker-plugin-in-unreal-engine)). Amplify and the wojtekpil Godot plugin both name shadow artifacts and add a bias or an offset shadow mesh (section 1).
- Ghost of Tsushima grass shadows: a full shadow pass is "very expensive" per light. They "raise the verts of the terrain to match the height of the grass ... then offset the depth we write out to the shadow map in a dithered pattern". With shadow filtering, the result "roughly matches the shadow density of the grass". Screen-space shadows add the fine detail (talk, about 21:09 to 22:30).

### Mask (alpha-tested) leaves

- URP clips twice in the same fragment: the material's alpha cutoff, then the LOD dither (ShadowCasterPass above). A leaf pixel survives only if it passes both.
- Horizon Zero Dawn: the depth-only prepass for alpha-tested vegetation made a large difference, so "the Alpha tested part needed to run on the cheapest shader possible". Scaling alpha in the shader over distance was "a costly operation". It was replaced by an offline mip chain that scales each mip's alpha to keep the coverage of the base level at the in-game test value 0.5. This gave "a nice drop of almost 2%" on the shadow pass and about 1% on the depth prepass (talk, about 22:50 to 26:55).
- Hashed alpha testing picks the alpha threshold with a hash. This keeps distant alpha-tested geometry from disappearing and gives "stable noise that reduces temporal flicker" ([Wyman and McGuire, I3D 2017](https://research.nvidia.com/publication/2017-02_hashed-alpha-testing)). Godot's Alpha Hash is this method, and it "can cast shadows" ([Standard Material 3D](https://docs.godotengine.org/en/stable/tutorials/3d/standard_material_3d.html), [cutout-shadows note](cutout-shadows.md)).
- Alpha to coverage needs MSAA. Without MSAA, "a fixed dithering pattern is applied on the material's edges, which isn't very effective at smoothing out edges" ([Standard Material 3D](https://docs.godotengine.org/en/stable/tutorials/3d/standard_material_3d.html)).
- SpeedTree names the artifact of an alpha-tested noise fade "Fizzling": pixels "drop out or bring in ... randomly while switching LODs" ([SpeedTree glossary](https://docs.unity.com/en-us/speedtree-modeler/10/glossary)).
- Unreal impostors keep a distance-field alpha, so the mask can be grown or shrunk with "Mask Offset" ([Impostor Baker](https://dev.epicgames.com/documentation/en-us/unreal-engine/impostor-baker-plugin-in-unreal-engine)).

### Temporal stability without TAA

- URP's dither pattern is fixed in screen space (see `LODFadeCrossFade` above). A fixed pattern does not shimmer frame to frame when nothing moves. When the camera moves, the pattern stays on screen while the object moves under it. That last point is derived.
- Unreal's dither features assume TAA ("When combined with Temporal Anti-Aliasing", Material Properties above).
- Godot says the dither pattern "may not be as noticeable at higher viewport resolutions or when temporal antialiasing is enabled".
- Ways to make fewer pixels dither at a time, from the sources above: a fixed fade time (Unity Animate Cross-fading), hysteresis with no fade (Godot Disabled mode), a fixed shadow LOD per cascade (Horizon Zero Dawn), a geometric morph in place of a dither (Unity SpeedTree mode, Ghost of Tsushima grass), and a stable hash on object-space input (hashed alpha testing).

## 4. The far proxy

### Hierarchical LOD (HLOD)

- Unreal World Partition HLOD: "HLOD actors are generated offline and swapped in and out at runtime by the streaming system as their source cells unload and load" ([World Partition HLOD](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-hierarchical-level-of-detail-in-unreal-engine), updated 2026-12-07).
- Layer types: Instancing ("Instanced Static Mesh (ISM) components that use the lowest Level of Detail (LOD) of each asset. No new geometry or materials are generated. This type is ideal for imposter meshes, such as trees and foliage"), Merged Mesh, Simplified Mesh (material baked to one material), Approximated Mesh (voxel remesh, "Suited to dense architecture"), Custom Builder, Custom HLOD Actor.
- Instancing can drop small instances by minimum extent, area or volume. Merged Mesh has "Include Imposters" and "Use Landscape Culling", which removes triangles below the landscape.
- Hierarchy: a Parent Layer merges HLOD0 into HLOD1. "each HLOD Setup doubles the cell size and loading range of the partition below it by default". An Instancing layer cannot be a parent layer.
- Build: Build HLODs runs the `WorldPartitionHLODsBuilder` commandlet in a separate process. It rebuilds only when a hash of the source actors, layer settings and material changes.
- Transition: a warm-up delays a cell's unload by a few frames so the HLOD's textures and Nanite data are ready. Instancing layers do not need it.
- Landscape and water make their HLODs with "dedicated HLOD builders".
- Godot visibility parent: a child hides while its parent is visible, and "the child nodes only become hidden once the parent node is fully faded out". The parent need not be a scene-tree ancestor. MultiMeshInstance3D is the suggested artist-made HLOD for many instances in one draw ([Visibility ranges](https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html)).

### Forest proxies that are not meshes

- Ghost of Tsushima, far grass: view-dependent shading from the grass clumps was "impractically expensive". "so instead we chose to render an artist authored texture at that place in the terrain instead of the underlying material. This approach is inexpensive and works well enough" (talk, about 19:21 to 20:12). This is for grass, not trees.
- Ghost of Yōtei: "improved the appearance of distant mountains by baking models and detailed terrain materials into textures". One distant-mountain view culls "over one million trees, rocks, and bushes ... down to about sixty thousand" ([PlayStation Blog, 2025-10-23](https://blog.playstation.com/?p=411201)).
- Horizon Zero Dawn: the far shadow cascade is a height field, not a shadow map of the trees (talk, about 43:40).
- Ghost of Tsushima: the grass shadow proxy is the terrain mesh raised to the grass height, with dithered depth (section 3).
- Bruneton and Neyret, "Real-time Realistic Rendering and Lighting of Forests" (Eurographics 2012, Computer Graphics Forum 31(2)): two representations, z-fields for near trees and shader-maps for far trees, "with a seamless transition between them". The shader-map is a location-, view- and light-dependent shader on the terrain for the summed sub-pixel effect of the trees ([EG Digital Library](https://diglib.eg.org/handle/10.1111/v31i2pp373-382), abstract only).

### Not found

- Far Cry 5: the GDC 2018 "Terrain Rendering in Far Cry 5" slides are members-only on GDC Vault, and the SIGGRAPH 2018 open-world course notes on lighting have no tree content ([PDF](https://www.advances.realtimerendering.com/s2018/The%20Challenges%20of%20Rendering%20an%20Open%20World%20in%20Far%20Cry%205%20(With%20Notes).pdf)). This note has no Far Cry 5 tree facts.
- Ghost of Tsushima trees: the public talks found cover grass, wind and design. No tree LOD or impostor talk was found.
- A measured impostor bake time per mesh.
- Epic's renderer source for the dithered LOD shadow behaviour (it is behind an Epic account).

## What this means for the open decisions

This section lists options and trade-offs. It does not choose.

### Impostor kind

| Option | For | Against |
| --- | --- | --- |
| Hemi-octahedral, 3-frame blend, 12x12 to 16x16, 2048 atlas | What Fortnite ships for all trees without Nanite. 9 vertices. No view pop. Normal and depth support lighting and parallax | 6 or more texture samples per pixel. Vertex shader picks frames. Wrong from below. Shadows need extra work |
| Hemi-octahedral, single frame | 2 samples per pixel. Unreal's mobile fallback | Visible frame steps as the view turns |
| Fixed angles around Y (Wicked: 36 x 128 px; Unity BillboardAsset) | Simplest shader. Easy to bake | Pops between angles. No top view unless one is added. Wicked does not blend |
| Crossed cards (Horizon Zero Dawn LOD 4 and 5) | Fits the existing mesh path and Mask material. Cheapest pixel cost per card | 8-card versions have 9 times the vertices and more masked overdraw than one impostor card. Lighting depends on card normals |

Inputs to weigh: frame size against on-screen size (about 170 px per frame against about 77 px at 244 m), atlas memory per species (about 5.3 MiB per BC map or 21.3 MiB per RGBA8 map), and whether the WebGPU device has BC.

### When to make the atlas

| Option | For | Against |
| --- | --- | --- |
| Load time with Render, as Wicked and three.ez do | Meets ADR 0044 with no bake step. The atlas always matches the source mesh | Load cost of 144 to 256 full-mesh draws per species, plus dilation and mips. No published timing |
| Load time, spread over frames (Wicked's dirty refresh) | No single long frame | Impostor tier is missing or a placeholder until done |
| Optional build-time bake that the host uses if present, with load-time fallback | Fast loads in release. Matches ADR 0044's "optional speed-up" | Two paths to keep equal. Cache invalidation |
| Editor-only bake (Unreal, Amplify, Godot plugins) | Standard in shipped engines | Breaks ADR 0044 unless a load-time path also exists |

### Fade between tiers

| Option | For | Against |
| --- | --- | --- |
| Screen-door dither with a fixed screen-space pattern (URP) | Stays opaque, no sorting. Stable when the camera is still | Both tiers draw during the fade, in the shadow pass too. Opaque tiers take the discard path. Pattern visible without TAA |
| Dither in the main pass only, hard switch in shadows | Cheaper shadow pass | Shadow pop at the switch (the Unreal forum report) |
| Fixed shadow LOD per cascade (Horizon Zero Dawn) | No shadow pop inside a cascade. Uses the existing cascade blend | Some extra shadow cost. Needs a shadow LOD per cascade |
| Separate, cheaper shadow chain (Horizon Zero Dawn) | Shadow LODs need no alpha test or animation | More assets per species |
| Hysteresis, no fade (Godot Disabled) | Cheapest | Visible pop |
| Short fixed fade time (Unity Animate Cross-fading) | Fewer objects fade at once | Fades are visible while nothing moves |
| Hashed threshold for Mask leaves | Stable noise, keeps distant leaves | Adds noise |

### Far proxy

| Option | For | Against |
| --- | --- | --- |
| Impostors kept as the last tier to 1.5 km, instanced per species | Unreal's Instancing HLOD layer does this for trees. Fits the per-mesh instancing | 100,000 instances need culling and tier selection each frame |
| Merged per-cell proxy (Unreal Merged or Simplified Mesh) | Few draws per cell | Offline build in Unreal. Needs a merge or simplify step at load. Hierarchy rules (cells double per level) |
| Terrain tint or baked texture (Ghost of Tsushima grass, Ghost of Yōtei mountains) | Close to free at draw time | No silhouette or parallax. Needs a bake at load or in authoring |
| Forest shading on terrain (Bruneton and Neyret shader-maps) | Research method with a seamless near-far transition | Not seen in a shipped engine in this search. Complex |
| Height-field shadows for the far cascade (Horizon Zero Dawn) | Far shadows with no tree draws | A separate shadow path |
