# Research: how other engines stream a world

Date: 2026-12-14.
Status: open. Feeds the World streaming map (dex `o94blwas`), answers dex `wqenemqq`.
It feeds the grillings "How an author cuts a world into regions" (`wxw5hnhg`) and "Engine distance culling and mesh LODs" (`oyc6wc8n`).

This note decides nothing.
It reports what Unreal, Unity, Godot and Bevy do, and lists what rocco can take.
Sources are the engines' own documentation and source code.
Unreal and Unity sources are current documentation pages on the date above.
Godot source is pinned at commit `f2547cf`. Bevy source is pinned at tag `v0.20.1`.

## Summary

| Question | Unreal World Partition | Unity (Entities, Addressables) | Godot 4 | Bevy 0.20 |
| --- | --- | --- | --- | --- |
| Who cuts regions | A tool. The author builds one map, and the engine splits it into grid cells. | The author, by hand: one subscene or scene per region, sections inside it. | The author, by hand: one scene per chunk. No built-in partition. | The author, by hand: one scene or glTF per chunk. No built-in partition. |
| Who decides what loads | The engine, by distance to streaming sources. Game code adds sources and toggles Data Layers. | Game code. The official samples load sections by distance in game systems. | Game code. | Game code. |
| What a far region shows | HLOD proxies, built offline, streamed on their own coarser grid or always loaded. | Nothing built in for regions. The official sample loads a low-detail section at long range. Per-object LOD Groups. | Visibility ranges show a coarse mesh far away. They do not load anything. | `VisibilityRange` shows a coarse mesh far away. It does not load anything. |
| Where load work runs | Loader threads read and create objects. The game thread registers components under ms-per-frame limits. | A background thread reads and deserializes. The main thread integrates under a ms-per-frame limit. | `WorkerThreadPool` tasks. With no threads, the load runs in full on the calling thread. | `IoTaskPool` tasks. On wasm, tasks run on the main thread. GPU upload can have a bytes-per-frame limit. |
| Determinism during a load | Not lockstep. The server owns state and replicates it. Replays record replicated state. A source can stall the game thread if cells are slow. | Not lockstep. Load results arrive "a few frames later". A flag makes a load synchronous. Netcode waits for the client to report a section ready. | Nothing built in. | Nothing built in. |

No engine here offers what rocco needs on all four counts: game-driven loads, a budgeted load with no host thread, and replay from an input log.
The parts exist separately, and the last section maps them onto rocco.

## Unreal Engine: World Partition and HLODs

### Cutting the world

The author edits one map.
World Partition stores it as "a single persistent level separated into grid cells", and the cells come from a runtime grid. [World Partition][ue-wp]
The grid's **Cell Size** is "the size of the smallest grid cells used to generate the streaming levels", 12,800 cm by default.
The **Loading Range** is the range from a streaming source within which cells load, 25,600 cm by default. [World Partition][ue-wp]
The default runtime hash is a loose hierarchical grid. The page advises one partition, because several partitions can cost performance. [World Partition][ue-wp]
So the author does not cut regions by hand. A tool cuts them when it builds the streaming levels.

The author can opt an actor out. With **Is Spatially Loaded** off, an actor loads "regardless of streaming sources". [World Partition][ue-wp]
Data Layers group actors across cells. "Data Layers act as a filter on top of that streaming." [Data Layers][ue-dl]
Each unique set of runtime Data Layers in a cell makes its own streaming level, and the page warns that many combinations cost streaming performance. [Data Layers][ue-dl]

### Who decides

The engine decides by distance.
"The state of a World Partition cell is determined by nearby streaming sources." [World Partition][ue-wp]
Each player controller is a source by default. A **World Partition Streaming Source** component adds more sources, and Blueprint can enable or disable them. [World Partition][ue-wp]
A cell has three states: Unloaded, Loaded and Activated. "The Loaded state is used to stage content and pay its performance costs early." [World Partition][ue-wp]
If several sources touch a cell, the cell takes the highest priority and the highest target state. [World Partition][ue-wp]

Game code has two levers on top of distance.
It can move or toggle streaming sources.
It can set a runtime Data Layer to Unloaded, Loaded or Activated "using Blueprints or C++", through `UDataLayerManager`. [Data Layers][ue-dl]
The older level streaming API also lets game code call Load Stream Level and Unload Stream Level by name. [Level streaming][ue-ls]

### What a far region shows

World Partition HLODs fill the gap.
The HLOD system groups static meshes by HLOD Layer and generates "a single proxy mesh and Material". [HLOD][ue-hlod]
"Content in unloaded cells is replaced with HLODs." [HLOD][ue-hlod]
A build step makes them: Build > Build HLODs, or the `WorldPartitionHLODsBuilder` commandlet. It skips HLOD actors whose source actors did not change. [HLOD][ue-hlod]
Layer types include Instancing (meshes become instanced static meshes), Merged Mesh, and Simplified Mesh (merged, then simplified). [HLOD][ue-hlod]
Each HLOD layer has its own **Cell Size** and **Loading Range**, or it is **Always Loaded**. A **Parent Layer** chains layers into a hierarchy. [HLOD][ue-hlod]
So far detail is itself streamed content, on a coarser grid with a longer range.

### Spreading a load over frames

Unreal splits a load into a threaded part and a game-thread part with time limits.
With the async loading thread on, "parts of the loading process are delegated to worker threads that run asynchronously alongside the game thread". [Async loading][ue-async]
Each flush "requires worker threads to synchronize with the game thread", and the page says to avoid them. [Async loading][ue-async]
The project streaming settings give per-frame budgets: [Streaming settings][ue-stream-settings]

- **Async Loading Time Limit**: "Maximum amount of time to spend doing asynchronous loading, in miliseconds per frame."
- **Actor Initialization Update Time Limit**: maximum time for actor registration during level streaming, in ms per frame.
- **Components Registration Granularity**: how many components register before the engine checks the time limit again.
- **Component Unregister Update Time Limit**: the same budget for unloading.

World Partition also caps concurrency: `wp.Runtime.MaxLoadingStreamingCells` "limits the number of World Partition streaming cells that load at the same time", 4 by default. [World Partition][ue-wp]

### Determinism while a load is in flight

Unreal does not run lockstep.
"The server, as the host of the game, holds the one, true, authoritative game state", and replication sends that state to clients. [Networking][ue-net]
Only the server changes replicated Data Layers. Client calls on them are ignored. [Data Layers][ue-dl]
The replay system uses "a `DemoNetDriver` to read data drawn from the built-in replication system". [Replays][ue-replay]
So a replay replays state, not inputs, and load timing does not change the simulation.
When streaming falls behind, a source can stall the game: **Streaming Source Should Block On Slow Streaming** "blocks (stalls the game thread) when cells are not loading fast enough". A runtime partition has the same switch, off by default. [World Partition][ue-wp]

## Unity: Entities subscenes and Addressables

### Cutting the world

The author cuts by hand.
In Entities, a subscene is "nothing more than an attachment point, to conveniently load entity scenes". [Scenes overview][unity-scenes]
Inside an entity scene, entities fall into sections, "with section 0 the default". [Scene sections][unity-sections]
The author adds a `SceneSectionComponent` to a GameObject, which sets the section of it and all its children. A custom baking system can also assign sections. [Scene sections][unity-sections]
"Section 0 must always load first." A component can reference entities in its own section or in section 0. Other references become `Entity.Null` on load. [Scene sections][unity-sections]
With classic scenes, `Addressables.LoadSceneAsync` loads a scene by address, and the documented example loads it additively. [Addressables scenes][unity-addr-scene]

### Who decides

Game code decides.
A system calls `SceneSystem.LoadSceneAsync`, or adds `RequestSceneLoaded` to a section's meta entity and removes it to unload. [Load a scene][unity-load] [Scene sections][unity-sections]
The engine has no distance policy.
Unity's official Entities samples put it in game code. The StreamingVolume sample loads subscenes when the player enters volumes. The Complete sample "streams tiles based on the player position with a basic LOD solution": game systems measure each tile's distance and load or unload sections. [Samples README][unity-samples]

### What a far region shows

Entities has no built-in region proxy.
The Complete sample uses sections as detail levels: section 1 high, section 2 medium, section 3 low, and section 0 (the ground) at all levels. Baking stores each section's load distances, and a game system loads the right section for each tile. [Samples README][unity-samples]
For single objects, Unity has the LOD Group component with cross-fade. [LOD Group][unity-lodgroup]
A Unity-Technologies repository, HLODSystem, merges static meshes into one mesh for long range and has an Addressables package. It is a separate project, not part of the engine. [HLODSystem][unity-hlodsystem]

### Spreading a load over frames

The classic loader splits the work by thread.
Async loads "do data read and deserialization on a separate background loading thread and object integration on a main thread". For meshes and textures, integration means the GPU upload. [backgroundLoadingPriority][unity-bgprio]
`Application.backgroundLoadingPriority` caps main-thread integration per frame: Low 2 ms, BelowNormal 4 ms (the default), Normal 10 ms, High 50 ms. [backgroundLoadingPriority][unity-bgprio]
Addressables scene loads go through `SceneManager.LoadSceneAsync`, so the same setting applies. [Addressables scenes][unity-addr-scene]
Holding a scene back with `activateOnLoad = false` "blocks the AsyncOperation queue, including the loading of any other Addressable assets". [Addressables scenes][unity-addr-scene]

Entities streaming is asynchronous by design: "all scene loading in Entities is asynchronous", and "loading large scenes might take several frames". [Streaming overview][unity-stream-overview]
`LoadSceneAsync` creates only the scene entity in the call. The header, sections and content "are ready a few frames later". [Load a scene][unity-load]
`SceneSectionStreamingSystem` caps the work: `ConcurrentSectionStreamCount` 4 by default, and `MaximumWorldsMovedPerUpdate` 1 by default, the number of streaming worlds moved into the main world per update. [SceneSectionStreamingSystem][unity-sss]

On the web, threads are opt-in.
Managed C# threads "aren't supported due to the lack of a multithreaded garbage collection feature in WebAssembly". Native and Burst threads need a project setting and the COOP and COEP headers. [Web multithreading][unity-web-threads]
`WaitForCompletion` does not work on WebGL: "Because WebGL is single-threaded, the tight loop blocks the web request and the operation is never allowed to finish." [Synchronous Addressables][unity-addr-sync]

### Determinism while a load is in flight

Entities says when data arrives depends on system order. Systems that update before the scene group "don't receive the loaded data until the next frame". [Streaming overview][unity-stream-overview]
The `BlockOnStreamIn` flag makes `LoadSceneAsync` load synchronously and return only when the scene is loaded. [Load a scene][unity-load]
Netcode for Entities is server-authoritative, not lockstep. For ghosts placed in a subscene, the client loads the subscene and then "reports to the server that it's ready to stream the pre-spawned ghosts". Server and client compare a CRC of the baseline, and "a mismatch will cause a disconnection". [Ghost spawning][unity-netcode]
So Unity syncs on an explicit "section ready" message, not on a frame number.

## Godot 4

### Cutting the world and who decides

Godot has no built-in world partition.
The open proposal "Add a World Partitioning system" (godot-proposals #11728, 2025) and the older "StreamingScene" proposal (#2889) ask for one. [#11728][godot-11728] [#2889][godot-2889]
The large world coordinates page lists, among cases that need no double precision, "games with large worlds, but split into different levels with loading sequences in between". [Large world coordinates][godot-lwc]
So the author cuts scenes by hand, and game code loads and instances them.

### What a far region shows

Visibility ranges give HLOD-style switching.
"A single larger mesh can replace several smaller meshes", which cuts draw calls far away, "but culling opportunities can be preserved when up close." A **Visibility Parent** hides children while the parent is visible. [Visibility ranges][godot-vr]
The page covers only nodes already in the scene. It does not load or stream resources. [Visibility ranges][godot-vr]

### Spreading a load over frames

`ResourceLoader.load_threaded_request` "loads the resource using threads". With `use_sub_threads`, it uses more threads, "but may affect the main thread". [ResourceLoader][godot-rl]
`load_threaded_get` blocks the calling thread if the load is not done. The class reference recommends polling `load_threaded_get_status` "during different frames". [ResourceLoader][godot-rl]
Instancing stays on the main thread and can be slow. A user who built chunk loading reports a 40 to 60 ms stall on each `instance()` call, in the open proposal #1801. [#1801][godot-1801]

With no threads, the load runs whole on the calling thread.
A build without `THREADS_ENABLED` starts the worker pool with zero threads. [main.cpp][godot-main]
`WorkerThreadPool::_post_tasks` then runs each task on the calling thread: "Fall back to processing on the calling thread if there are no worker threads." [worker_thread_pool.cpp][godot-wtp]
Godot 4.3 and later export to the web single-threaded by default, "the preferred and now default way to export your games on the Web". [Exporting for the Web][godot-web]
So on a default web export, a "threaded" request becomes one blocking load in the frame that sends it.

### Determinism while a load is in flight

Godot offers nothing for this. The game polls status and decides.

## Bevy 0.20

### Cutting the world and who decides

Bevy has no world partition and no region type.
The game spawns an entity with `WorldAssetRoot(handle)`, which "will spawn the world as a child of that entity". It was renamed from `SceneRoot` in this release. [components.rs][bevy-components]
The game decides what to load and despawns what it no longer needs.

### What a far region shows

`VisibilityRange` is "also known as hierarchical level of detail or HLOD". It fades between a high-poly mesh, a low-poly mesh and a billboard impostor by camera distance, and it can "replace multiple meshes with a single mesh when the camera is distant". [range.rs][bevy-range]
Like Godot's, it hides and shows entities that exist. It does not load them.

### Spreading a load over frames

`AssetServer` runs each load as a task on `IoTaskPool`. [server/mod.rs][bevy-server]
The game polls `LoadState` (NotLoaded, Loading, Loaded, Failed) or `is_loaded_with_dependencies`. [server/mod.rs][bevy-server]
Each frame, `handle_internal_asset_events` drains every finished load with no budget. [server/mod.rs][bevy-server]
GPU upload has an optional budget. `RenderAssetBytesPerFrame` limits "the amount of data allowed to be transferred from CPU to GPU each frame, preventing choppy frames at the cost of waiting longer for GPU assets". It is a soft limit: "only full assets are written currently". [render_asset.rs][bevy-render-asset]

On wasm, Bevy has no worker threads.
The wasm task pool "just calls `wasm_bindgen_futures::spawn_local` for spawning which just runs tasks on the main thread". [single_threaded_task_pool.rs][bevy-wasm-pool]
A loader yields at each `await`, such as a fetch, but its CPU work runs on the main thread between awaits.

### Determinism while a load is in flight

Bevy core ships no networking, replay or lockstep. The game polls load state and decides.

## What rocco can take

rocco's fixed choices: the game sends Load and Unload for region Packs from pure Roc; the engine makes Load non-blocking; every target, the WebGPU web build included; no host thread required.

### 1. Game-driven loading is the common case

Unity, Godot and Bevy all leave the choice to game code. Unreal is the outlier, and even Unreal gives game code sources and Data Layers.
Unity's Complete sample is the closest match to rocco's plan: a game system measures tile distance and loads or unloads sections. [Samples README][unity-samples]
The planned Roc grid helper can follow it: a pure function from a position and a radius to a set of region Pack names, then a diff against the loaded set that yields Load and Unload Commands.
Unreal's Loaded-versus-Activated split comes free in rocco. The game can Load a Pack early and draw nothing from it until it wants to, because `view` decides what draws.

### 2. A tool can cut the grid while the engine sees only Packs

Unreal shows that one authored map plus a build-time grid split works, with cell size and loading range as the knobs. [World Partition][ue-wp]
For rocco, that split belongs in a Bake step that writes one Pack (or one asset list) per cell. The engine still sees only Packs, as the map's Notes require.
Two Unreal lessons carry over. Keep a way to mark content as not spatial (Unreal's Is Spatially Loaded off), for a Pack the game always holds. Watch layer combinations: each unique Data Layer set per cell becomes its own streaming level. [Data Layers][ue-dl]
Unity's section rule is a useful constraint for cross-region references: refer only within a region or to an always-loaded base. [Scene sections][unity-sections]

### 3. Far detail is another Pack on a coarser grid

Unreal streams HLODs on their own grid with a larger cell and range, or keeps them always loaded. [HLOD][ue-hlod]
Unity's sample loads a low-detail section at long range. [Samples README][unity-samples]
In rocco terms, a far-detail Pack per coarse cell, loaded by the game at a longer radius, needs no new engine noun.
Godot's visibility ranges and Bevy's `VisibilityRange` show the draw-side half: a merged mesh far away, the full meshes close, with a fade or dither margin. That half matters only if the far Pack and the near Pack are both loaded during the handover.
Building the proxy mesh (merge, simplify, instance) is a Bake question. Unreal skips rebuilding a proxy when its sources did not change. [HLOD][ue-hlod]

### 4. Spread a Load with budgets, not threads

Every engine splits a load the same way: read and decode, then integrate (create objects, upload to the GPU), with a per-frame budget on integration.
Unity caps integration in ms per frame, 4 ms by default. Unreal caps async loading and actor registration in ms per frame. Bevy caps GPU upload in bytes per frame. [backgroundLoadingPriority][unity-bgprio] [Streaming settings][ue-stream-settings] [render_asset.rs][bevy-render-asset]
Unreal and Unity also cap concurrency: 4 cells or sections loading at once, and one streaming world moved into the main world per update. [World Partition][ue-wp] [SceneSectionStreamingSystem][unity-sss]
The engines run read and decode on a thread. Two of them show what happens with none:

- Godot with no threads runs the whole load in one call. [worker_thread_pool.cpp][godot-wtp]
- Bevy on wasm runs loader CPU work on the main thread between awaits. [single_threaded_task_pool.rs][bevy-wasm-pool]

Neither engine spreads the decode of one asset across Frames on those targets. With no host thread, rocco must slice decode itself: a job per asset, or per glTF buffer or image, stepped within a Frame budget. Bevy's soft limit is the simplest rule to copy: always finish one whole unit, then stop when the budget is spent. One big unit can still make one long Frame, but the queue always moves.
A thread on desktop can come later behind the same queue, as the map lists under "Not yet specified".
On the web, Unity's warning applies to any blocking wait: a tight loop on the main thread starves the fetch, so a load never finishes. [Synchronous Addressables][unity-addr-sync] The web research ticket (`5iaey9ng`) covers fetch and threads.

### 5. Determinism needs `loaded` to be part of the replay

No engine here keeps an input-log replay exact while a load is in flight. Unreal and Unity Netcode replicate state from a server instead, and Godot and Bevy leave it to the game.
rocco's DESIGN.md says "A log of `(Input, dt)` reproduces any bug." With a non-blocking Load, `loaded` arrives after a number of Fixed steps that depends on disk, network and machine speed. That number then changes the Model.
The prior art suggests three options for the grilling "How one Load spreads over Frames" (`se2dxrod`) to weigh:

- **Record it.** The replay log records the Fixed step at which each `loaded` ran. On replay, the host calls `loaded` at that step and blocks until the Pack is in. This is Unity Netcode's "section ready" message, written to the log in place of the network. [Ghost spawning][unity-netcode]
- **Block in Lockstep.** In Lockstep and Headless runs, the host finishes each Load before the next Fixed step, like Unity's `BlockOnStreamIn` or Unreal's block on slow streaming. Then `loaded` always arrives at the same step. [Load a scene][unity-load] [World Partition][ue-wp]
- **Make it not matter.** The game keeps far-region state in the Model (as the map already decides) and reads a Pack only for meshes, Images and heightfields. Then the step at which `loaded` arrives changes what draws, not the simulation. A heightfield read in `loaded` (ADR 0051) still feeds collision, so this option alone does not cover Ground.

These options are not exclusive. A choice belongs in the grilling and an ADR.

[ue-wp]: https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine
[ue-hlod]: https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition---hierarchical-level-of-detail-in-unreal-engine
[ue-dl]: https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-data-layers-in-unreal-engine
[ue-ls]: https://dev.epicgames.com/documentation/en-us/unreal-engine/level-streaming-overview-in-unreal-engine
[ue-async]: https://dev.epicgames.com/documentation/en-us/unreal-engine/asynchronous-level-loading-in-unreal-engine
[ue-stream-settings]: https://dev.epicgames.com/documentation/en-us/unreal-engine/streaming-settings-of-the-unreal-engine-project-settings
[ue-net]: https://dev.epicgames.com/documentation/en-us/unreal-engine/networking-overview-for-unreal-engine
[ue-replay]: https://dev.epicgames.com/documentation/en-us/unreal-engine/using-the-replay-system-in-unreal-engine
[unity-scenes]: https://docs.unity3d.com/Packages/com.unity.entities@1.3/manual/conversion-scene-overview.html
[unity-sections]: https://docs.unity3d.com/Packages/com.unity.entities@1.3/manual/streaming-scene-sections.html
[unity-load]: https://docs.unity3d.com/Packages/com.unity.entities@1.3/manual/streaming-loading-scenes.html
[unity-stream-overview]: https://docs.unity3d.com/Packages/com.unity.entities@1.0/manual/streaming-overview.html
[unity-sss]: https://docs.unity3d.com/Packages/com.unity.entities@1.0/api/Unity.Scenes.SceneSectionStreamingSystem.html
[unity-samples]: https://github.com/Unity-Technologies/EntityComponentSystemSamples/blob/5f77d4d2ac20d9367506e2ec49bd5618cd21756c/EntitiesSamples/Assets/Streaming/SceneManagement/README.md
[unity-addr-scene]: https://docs.unity3d.com/Packages/com.unity.addressables@2.1/manual/LoadingScenes.html
[unity-addr-sync]: https://docs.unity3d.com/Packages/com.unity.addressables@2.7/manual/SynchronousAddressables.html
[unity-bgprio]: https://docs.unity.com/en-us/engine/current/script-reference/unityengine/application/backgroundloadingpriority
[unity-web-threads]: https://docs.unity.com/en-us/engine/6000.5/manual/platform-specific/webgl/develop/web-multithreading/intro
[unity-netcode]: https://docs.unity3d.com/Packages/com.unity.netcode@1.5/manual/ghost-spawning.html
[unity-lodgroup]: https://docs.unity3d.com/6000.3/Documentation/Manual/class-LODGroup.html
[unity-hlodsystem]: https://github.com/Unity-Technologies/HLODSystem
[godot-11728]: https://github.com/godotengine/godot-proposals/issues/11728
[godot-2889]: https://github.com/godotengine/godot-proposals/issues/2889
[godot-1801]: https://github.com/godotengine/godot-proposals/issues/1801
[godot-lwc]: https://docs.godotengine.org/en/stable/tutorials/physics/large_world_coordinates.html
[godot-vr]: https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html
[godot-rl]: https://docs.godotengine.org/en/stable/classes/class_resourceloader.html
[godot-web]: https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_web.html
[godot-main]: https://github.com/godotengine/godot/blob/f2547cfeeaad81e43a4537c58ee5b27f2eaa19d7/main/main.cpp#L2129-L2142
[godot-wtp]: https://github.com/godotengine/godot/blob/f2547cfeeaad81e43a4537c58ee5b27f2eaa19d7/core/object/worker_thread_pool.cpp#L224-L238
[bevy-components]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_world_serialization/src/components.rs#L12-L23
[bevy-range]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_camera/src/visibility/range.rs#L41-L80
[bevy-server]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_asset/src/server/mod.rs
[bevy-render-asset]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_render/src/render_asset.rs#L505-L527
[bevy-wasm-pool]: https://github.com/bevyengine/bevy/blob/v0.20.1/crates/bevy_tasks/src/single_threaded_task_pool.rs#L29-L33
