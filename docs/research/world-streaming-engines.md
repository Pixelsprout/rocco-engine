# Research: how Godot 4, Unity and Unreal stream an open world

Date: 2026-12-14.
Status: open. Feeds the world streaming design (dex `8lfb5xp6`).

Versions read: Godot 4.8 (docs "stable" and source tag `4.8-stable`), Unity 6 (6000.0 docs, Addressables 2.x, Entities 1.4) and Unreal Engine 5 (current dev.epicgames.com docs).
Every fact below links to the page or source file that states it.
"Not confirmed" marks a point that no primary source we read states.

## Summary table

| Question | Godot 4.8 | Unity 6 | Unreal 5 |
| --- | --- | --- | --- |
| Worker threads | Resource load and node build on a WorkerThreadPool task | Read and deserialize on a loading thread | Parts of load on worker threads; texture and Nanite streaming on workers |
| Main thread | `add_child` into the live tree | "Integration", including GPU upload for textures and meshes | Load by default, plus actor and component registration |
| Per-Frame budget | None by time; staging buffer stalls when full | 2, 4, 10 or 50 ms integration; 1 to 33 ms upload slice | 5 ms async load, 5 ms actor registration, 1 ms unregister |
| Ready signal | Poll `load_threaded_get_status` | `AsyncOperation.completed`, `isDone`, `progress` | `OnLevelLoaded`, `OnLevelShown`, `IsStreamingCompleted` |
| Placeholder while loading | Nothing (manual visibility ranges); texture mip streaming is experimental | Lower texture mips | HLOD for unloaded cells; lower mips; Nanite on demand |
| Radii | None built in | None built in | Cell 128 m, loading range 256 m by default |
| Hysteresis | Visibility range margin (draw only) | Not confirmed | 2 s unload delay for volumes; HLOD unload 5 Frames late |
| Player outruns loader | `load_threaded_get` blocks | `LoadScene` or `WaitForCompletion` block and stutter | Optional block on slow streaming, by distance ratio |
| Determinism | `--fixed-fps` fixes delta, not load timing | `captureDeltaTime` fixes delta, not load timing | Tests wait with latent commands; replays duplicate levels |

## Godot 4.8

S = `https://github.com/godotengine/godot/blob/4.8-stable/`.
D = `https://docs.godotengine.org/en/stable/`.

### Thread split

- `load_threaded_request` adds the load as a native task on the WorkerThreadPool: "WorkerThreadPool::get_singleton()->add_native_task(&ResourceLoader::_run_load_task". [S/core/io/resource_loader.cpp#L845](https://github.com/godotengine/godot/blob/4.8-stable/core/io/resource_loader.cpp#L845)
- The loader thread is marked safe for building nodes: "Thread-safe either if it's the current thread or a brand new one." [S/core/io/resource_loader.cpp#L523-L532](https://github.com/godotengine/godot/blob/4.8-stable/core/io/resource_loader.cpp#L523-L532)
- The live scene tree stays on the main thread: "Interacting with the active scene tree is not thread-safe." The docs show `node.add_child.call_deferred(child_node)`. [D/tutorials/performance/thread_safe_apis.html](https://docs.godotengine.org/en/stable/tutorials/performance/thread_safe_apis.html)
- A game can build a subtree off the main thread: "parts of a scene can be built or instantiated in a thread, then added in the main thread". [Same page](https://docs.godotengine.org/en/stable/tutorials/performance/thread_safe_apis.html)
- A finished load still needs the main thread once. It queues resource "changed" connections on the main MessageQueue: "On non-main threads, we have to queue and call it done when processed." [S/core/io/resource_loader.cpp#L1134](https://github.com/godotengine/godot/blob/4.8-stable/core/io/resource_loader.cpp#L1134)
- With single-threaded rendering, some loads wait for a main loop iteration: "Some servers may need a new engine iteration to allow the load to progress." [S/core/io/resource_loader.cpp#L1157](https://github.com/godotengine/godot/blob/4.8-stable/core/io/resource_loader.cpp#L1157)
- RenderingServer creates a texture directly from any thread if the rasterizer allows it. Otherwise it queues the call to the server thread. [S/servers/rendering/rendering_server_default.h#L139](https://github.com/godotengine/godot/blob/4.8-stable/servers/rendering/rendering_server_default.h#L139)
- The RenderingDevice renderers allow async creation (`can_create_resources_async() const override { return true; }`). The GLES3 Compatibility renderer does not. [renderer_compositor_rd.h#L149](https://github.com/godotengine/godot/blob/4.8-stable/servers/rendering/renderer_rd/renderer_compositor_rd.h#L149), [rasterizer_gles3.h#L129](https://github.com/godotengine/godot/blob/4.8-stable/drivers/gles3/rasterizer_gles3.h#L129)
- RenderingDevice uploads the first data of a new buffer or texture through "transfer workers" with their own command buffers. [S/servers/rendering/rendering_device.cpp](https://github.com/godotengine/godot/blob/4.8-stable/servers/rendering/rendering_device.cpp)
- The docs still warn: "You should avoid calling functions involving direct interaction with the GPU on other threads, such as creating new textures". [D/tutorials/performance/thread_safe_apis.html](https://docs.godotengine.org/en/stable/tutorials/performance/thread_safe_apis.html)

### Per-Frame budget

- Godot has no time budget per Frame for GPU upload. We found none in the docs or source.
- `rendering/rendering_device/staging_buffer/max_size_mb` (default 128) is a memory cap: "If the amount of data being uploaded or downloaded exceeds this amount, the GPU will stall and wait for previous frames to finish." [D/classes/class_projectsettings.html](https://docs.godotengine.org/en/stable/classes/class_projectsettings.html)
- When the staging buffer is full, the source stalls on older Frames. A comment says a loader thread could block instead, but that is "not currently implemented". [S/servers/rendering/rendering_device.cpp](https://github.com/godotengine/godot/blob/4.8-stable/servers/rendering/rendering_device.cpp)
- `PackedScene.instantiate` and `Node.add_child` have no time slicing. Neither page mentions it, and `scene/resources/packed_scene.cpp` has no budget logic. [D/classes/class_packedscene.html](https://docs.godotengine.org/en/stable/classes/class_packedscene.html), [D/classes/class_node.html](https://docs.godotengine.org/en/stable/classes/class_node.html#class-node-method-add-child)

### API the game sees

- `load_threaded_request(path, type_hint, use_sub_threads=false, cache_mode=1)` starts the load. [D/classes/class_resourceloader.html](https://docs.godotengine.org/en/stable/classes/class_resourceloader.html)
- `load_threaded_get_status` returns INVALID_RESOURCE, IN_PROGRESS, FAILED or LOADED. Its optional array gets "the ratio of completion ... (between 0.0 and 1.0)". [Same page](https://docs.godotengine.org/en/stable/classes/class_resourceloader.html)
- No signal fires when a load ends. The game polls: "call it during different frames (e.g., in Node._process(), instead of a loop)". [Same page](https://docs.godotengine.org/en/stable/classes/class_resourceloader.html)

### What draws when content is not resident

- Godot 4.8 has experimental texture streaming, off by default: "This system dynamically loads and unloads texture mipmaps based on visibility". It needs textures imported with streaming support. [D/classes/class_projectsettings.html](https://docs.godotengine.org/en/stable/classes/class_projectsettings.html), [D/classes/class_texturestreaming.html](https://docs.godotengine.org/en/stable/classes/class_texturestreaming.html)
- Its budgets are `max_ops_per_second` (default 200) and `memory_budget_mb` (default 512). [D/classes/class_projectsettings.html](https://docs.godotengine.org/en/stable/classes/class_projectsettings.html)
- Mesh streaming does not exist. The proposal is open. [Proposal #6109](https://github.com/godotengine/godot-proposals/issues/6109)
- Visibility ranges give a manual HLOD: "a group of houses ... turns into a single MeshInstance3D that represents a less detailed group of houses". These only change drawing. They load nothing. [D/tutorials/3d/visibility_ranges.html](https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html)

### Hysteresis and radii

- Godot has no built-in world streaming radius. Two proposals ask for one. [Proposal #1197](https://github.com/godotengine/godot-proposals/issues/1197), [Proposal #11728](https://github.com/godotengine/godot-proposals/issues/11728)
- The visibility range margin is the only built-in hysteresis: "If visibility_range_fade_mode is VISIBILITY_RANGE_FADE_DISABLED, this acts as a hysteresis distance." [D/classes/class_geometryinstance3d.html](https://docs.godotengine.org/en/stable/classes/class_geometryinstance3d.html)

### Player outruns the loader

- `load_threaded_get` blocks: "the calling thread will be blocked until the resource has finished loading." [D/classes/class_resourceloader.html](https://docs.godotengine.org/en/stable/classes/class_resourceloader.html)
- On the main thread the wait loops with 1 ms sleeps and flushes the message queue. [S/core/io/resource_loader.cpp#L970](https://github.com/godotengine/godot/blob/4.8-stable/core/io/resource_loader.cpp#L970)

### Determinism

- `--fixed-fps` "disables real-time synchronization". `--write-movie` forces it. [D/tutorials/editor/command_line_tutorial.html](https://docs.godotengine.org/en/stable/tutorials/editor/command_line_tutorial.html), [S/main/main.cpp](https://github.com/godotengine/godot/blob/4.8-stable/main/main.cpp)
- The timer then uses `p_process_step = 1.0 / fixed_fps;`. [S/main/main_timer_sync.cpp#L434](https://github.com/godotengine/godot/blob/4.8-stable/main/main_timer_sync.cpp#L434)
- Not confirmed: anything that makes threaded load completion deterministic. Fixed FPS fixes the delta. Worker threads still finish in wall-clock time.

## Unity 6

### Thread split

- Async loads "do data read and deserialization on a separate background loading thread and object integration on a main thread." For "textures, meshes", integration "means uploading data to the GPU". [Application.backgroundLoadingPriority](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/application/backgroundloadingpriority)
- The async upload pipeline uploads "time-sliced asynchronous texture and mesh data uploads on the render thread". [QualitySettings.asyncUploadTimeSlice](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/qualitysettings/asyncuploadtimeslice)
- That pipeline streams data "using multiple threads, over the course of several frames" through "a fixed-sized ring buffer". The sync pipeline works "mainly on the main thread, in a single frame". [Texture and mesh loading](https://docs.unity.com/en-us/engine/6000.0/manual/materials-and-shaders/textures/texture-loading/loading-textureand-mesh-data-introduction/data)
- A texture takes the async path only if it "is not read/write enabled" and "is not in the Resources folder". [Make data compatible](https://docs.unity.com/en-us/engine/6000.0/manual/materials-and-shaders/textures/texture-loading/loading-textureand-mesh-data-introduction/make-compatible)

### Per-Frame budget

- `backgroundLoadingPriority` caps main-thread integration per Frame: Low 2 ms, BelowNormal 4 ms, Normal 10 ms, High 50 ms. The default is BelowNormal. It is "the maximum time all asynchronous operations can spend within a single frame on a main thread." [Application.backgroundLoadingPriority](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/application/backgroundloadingpriority)
- `asyncUploadTimeSlice` is CPU time per Frame for upload: "The minimum value is 1 millisecond and the maximum value is 33 milliseconds." Unused time goes to other work. [QualitySettings.asyncUploadTimeSlice](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/qualitysettings/asyncuploadtimeslice)
- `asyncUploadBufferSize` is 2 to 2047 MB. Unity grows the buffer for a large asset, at a cost. [QualitySettings.asyncUploadBufferSize](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/qualitysettings/asyncuploadbuffersize)
- `asyncUploadPersistentBuffer` defaults to true. [QualitySettings.asyncUploadPersistentBuffer](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/qualitysettings/asyncuploadpersistentbuffer)
- Not confirmed: the default time slice and buffer size. The pages we read do not state them.

### API the game sees

- `SceneManager.LoadSceneAsync` with `LoadSceneMode.Additive` adds a scene to the loaded scenes. [LoadSceneAsync](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/scenemanagement/scenemanager/loadsceneasync), [LoadSceneMode.Additive](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/scenemanagement/loadscenemode/additive)
- With `allowSceneActivation = false`, "Unity stops AsyncOperation.progress at 0.9, and AsyncOperation.isDone remains false." Also "the AsyncOperation queue is stalled". [allowSceneActivation](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/asyncoperation/allowsceneactivation)
- `AsyncOperation.completed` fires "just after MonoBehaviour.Update() methods have run". A handler added late is "invoked next frame, even if the operation is able to complete synchronously." [AsyncOperation.completed](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/asyncoperation/completed)
- `UnloadSceneAsync` does not free assets. The game calls `Resources.UnloadUnusedAssets`. [UnloadSceneAsync](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/scenemanagement/scenemanager/unloadsceneasync)
- Addressables `PercentComplete` "Returns an equally weighted total percentage of all the sub-operations". [AsyncOperationHandle](https://docs.unity3d.com/Packages/com.unity.addressables@2.3/manual/AddressableAssetsAsyncOperationHandle.html)
- Entities `SceneSystem.LoadSceneAsync` creates only the scene entity at first. The content is "ready a few frames later." [Entities: loading scenes](https://docs.unity3d.com/Packages/com.unity.entities@1.4/manual/streaming-loading-scenes.html)
- Entities sections load and unload one at a time, "but section 0 must always load first." [Entities: scene sections](https://docs.unity3d.com/Packages/com.unity.entities@1.4/manual/streaming-scene-sections.html)

### What draws when content is not resident

- Mipmap streaming loads only the needed mip levels. Under a tight budget, "Unity loads lower-resolution mipmap levels for some of the textures." [Mipmap streaming introduction](https://docs.unity.com/en-us/engine/6000.0/manual/materials-and-shaders/textures/texture-loading/texture-streaming/introduction)
- The docs warn: "This can cause textures to pop or load slowly." [Configure mipmap streaming](https://docs.unity.com/en-us/engine/6000.0/manual/materials-and-shaders/textures/texture-loading/texture-streaming/configure)
- Not confirmed: a built-in HLOD for unloaded scenes. We found no Unity page for one.

### Hysteresis and radii

- Not confirmed: a built-in load or unload radius. No scene, Addressables or Entities page mentions one. Entities sections load only when code requests them. [Entities: scene sections](https://docs.unity3d.com/Packages/com.unity.entities@1.4/manual/streaming-scene-sections.html)
- LOD Group switches by screen size, not distance. [LOD transitions](https://docs.unity.com/en-us/engine/6000.3/manual/analysis/graphics-performance-profiling/lod/lod-group/lod-transitions-lod-group)

### Player outruns the loader

- `SceneManager.LoadScene` "forces all previous AsyncOperations to complete". The scene loads in the next Frame: "This semi-asynchronous behavior can cause frame stuttering". [SceneManager.LoadScene](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/scenemanagement/scenemanager/loadscene)
- Addressables `WaitForCompletion` "blocks the current program execution thread" and "can cause frame hitches". [Synchronous Addressables](https://docs.unity3d.com/Packages/com.unity.addressables@2.7/manual/SynchronousAddressables.html)
- Entities has a `BlockOnStreamIn` flag: "Unity performs the loading of the scene synchronously." [Entities: loading scenes](https://docs.unity3d.com/Packages/com.unity.entities@1.4/manual/streaming-loading-scenes.html)

### Determinism

- A Play Mode test runs as a coroutine and can `yield return` an AsyncOperation. [UnityTest](https://docs.unity3d.com/Packages/com.unity.test-framework@1.5/api/UnityEngine.TestTools.UnityTestAttribute.html), [Yield instructions](https://docs.unity3d.com/6000.4/Documentation/Manual/coroutines-yield-instructions.html)
- `Time.captureDeltaTime` makes `Time.time` advance "regardless of real time". [Time.captureDeltaTime](https://docs.unity.com/en-us/engine/6000.0/script-reference/unityengine/time/capturedeltatime)
- Not confirmed: how async loads behave under capture time. No page says that load completion follows game time.

## Unreal Engine 5

U = `https://dev.epicgames.com/documentation/en-us/unreal-engine/`.
The console variable defaults come from the [console variables reference](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-console-variables-reference) (CV below).

### Thread split

- By default "loading happens synchronously on a single thread called the game thread", and "parts of the loading process are delegated to worker threads". [Asynchronous level loading](https://dev.epicgames.com/documentation/en-us/unreal-engine/asynchronous-level-loading-in-unreal-engine)
- The event-driven loader "is enabled by default" in cooked builds. [Streaming settings](https://dev.epicgames.com/documentation/en-us/unreal-engine/streaming-settings-of-the-unreal-engine-project-settings)
- The texture streamer "uses an async worker thread to reduce the workload on the game thread". [Texture streaming overview](https://dev.epicgames.com/documentation/en-us/unreal-engine/texture-streaming-overview-for-unreal-engine)
- `r.Nanite.Streaming.Async` (default 1) does "most of the Nanite streaming on an asynchronous worker thread instead of the rendering thread." [CV](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-console-variables-reference)
- Not confirmed from a rendered page: the Zen loader thread model, and which thread runs PostLoad, component registration, BeginPlay and RHI upload.

### Per-Frame budget

All from [CV](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-console-variables-reference):

- `s.AsyncLoadingTimeLimit` = 5: "Maximum amount of time to spend doing asynchronous loading (ms per frame)."
- `s.PriorityAsyncLoadingExtraTime` = 15: "Additional time to spend asynchronous loading during a high priority load."
- `s.LevelStreamingActorsUpdateTimeLimit` = 5: "Maximum allowed time to spend for actor registration steps during level streaming (ms per frame)."
- `s.LevelStreamingComponentsRegistrationGranularity` = 10 components per batch. `s.LevelStreamingAddPrimitiveGranularity` = 120.
- `s.UnregisterComponentsTimeLimit` = 1 ms per Frame: "If this is zero then we don't timeslice".
- `r.Streaming.FramesForFullUpdate` = 5: "Texture streaming is time sliced per frame."
- `r.Nanite.Streaming.MaxPageInstallsPerFrame` = 128. `r.Nanite.Streaming.StreamingPoolSize` = 512 MB.

### API the game sees

- `ULevelStreaming` has `ShouldBeLoaded` and `ShouldBeVisible`, the delegates `OnLevelLoaded` ("Called when level is streamed in") and `OnLevelShown`, and `IsLevelLoaded()`. [LevelStreaming (Python API)](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/class/LevelStreaming)
- `LoadStreamLevel` takes `bMakeVisibleAfterLoad`, `bShouldBlockOnLoad` and a latent action. [GameplayStatics (Python API)](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/class/GameplayStatics), [Loading levels in C++](https://dev.epicgames.com/documentation/en-us/unreal-engine/loading-and-unloading-levels-using-cplusplus-in-unreal-engine)
- `WorldPartitionSubsystem.IsAllStreamingCompleted()` "Returns true if world partition is done streaming levels, adding them to the world or removing them from the world". `IsStreamingCompleted` takes a query state and sources. [WorldPartitionSubsystem (Python API)](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/class/WorldPartitionSubsystem)
- "Streaming sources are components that define a position in the world and trigger the loading of cells around them." Each player controller is one by default. [World Partition](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)
- A cell has two target states. Loaded: "The content is in memory but not visible. The cell's actors exist in the world but do not tick or collide." Activated: in memory, visible, ticking. [World Partition](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)
- Not confirmed: a progress percentage. The docs show only boolean completion queries.

### What draws when content is not resident

- "Content in unloaded cells is replaced with HLODs." [World Partition HLOD](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-hierarchical-level-of-detail-in-unreal-engine)
- HLOD warm-up exists "To avoid showing a low-resolution texture or mesh when the world transitions between a cell's content and its HLOD". [Same page](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-hierarchical-level-of-detail-in-unreal-engine)
- Textures "Load visible mips first". Over budget, the streamer drops "one mip at a time". [Texture streaming overview](https://dev.epicgames.com/documentation/en-us/unreal-engine/texture-streaming-overview-for-unreal-engine)
- Nanite: "Data is streamed in on demand so that only visible detail needs to reside in memory." [Nanite](https://dev.epicgames.com/documentation/en-us/unreal-engine/nanite-virtualized-geometry-in-unreal-engine)

### Hysteresis and radii

- Defaults: Cell Size "12,800 cm by default". Loading Range "The range from a streaming source within which cells are loaded. 25,600 cm by default." [World Partition](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)
- A source with no shape "uses a sphere with a radius equal to the loading range". Shapes can scale the range or use a sector. [World Partition](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine), [StreamingSourceShape](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/class/StreamingSourceShape)
- Each HLOD level "doubles the cell size and loading range of the partition below it by default". HLOD warm-up "delays the unloading of a cell by 5 frames". [World Partition HLOD](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-hierarchical-level-of-detail-in-unreal-engine)
- Level streaming volumes: "hysteresis has been added to unloading requests. No hysteresis exists for loading requests". "The default unloading hysteresis is 2.0 seconds." [Level streaming volumes](https://dev.epicgames.com/documentation/en-us/unreal-engine/level-streaming-volumes-reference-in-unreal-engine)
- Not confirmed: a separate World Partition unload range beyond the loading range.

### Player outruns the loader

- The partition setting "Blocks loading when the cells of this partition are not loading fast enough. Disabled by default." [World Partition](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)
- A player controller option makes "the streaming source blocks (stalls the game thread) when cells are not loading fast enough." [Same page](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)
- `wp.Runtime.BlockOnSlowStreamingRatio` = 0.25 is the "Ratio of DistanceToCell / LoadingRange" that triggers a block. `wp.Runtime.BlockOnSlowStreamingWarningFactor` = 2 warns before that. [CV](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-console-variables-reference)
- `FlushLevelStreaming` "Flushes level streaming in blocking fashion and returns when all sub-levels are loaded / visible / hidden". [GameplayStatics (Python API)](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/class/GameplayStatics)

### Determinism

- Automation: "in game, loading a map happens on the next frame, so Latent Commands must be used to ensure consistent behavior". [Automation technical guide (5.3)](https://dev.epicgames.com/documentation/en-us/unreal-engine/automation-technical-guide?application_version=5.3)
- CQTest: "Using a timed-wait can introduce flakiness due to variable runtimes". Tests wait on a condition instead. [CQTest](https://dev.epicgames.com/documentation/en-us/unreal-engine/cqtest-test-framework-for-unreal-engine)
- Replays sort levels into "Static Levels, Dynamic Source Levels, and Dynamic Duplicated Levels". Playback shows the duplicates so "the game can continue playing". [DemoNetDriver and streamers](https://dev.epicgames.com/documentation/en-us/unreal-engine/demonetdriver-and-streamers-in-unreal-engine)
- Not confirmed: how replays treat World Partition streaming.

## Implications for rocco-engine

- All three engines read and decode on worker threads. Only the final step runs on the main thread.
- Unity and Unreal cap that final step with a time budget in each Frame. Godot has no such cap.
- A budget of about 4 to 5 ms per Frame is the common default. Unity uses 4 ms and Unreal uses 5 ms.
- The host should upload one Pack in slices across Frames, so that no Frame goes over 33 ms.
- Unity and Unreal report readiness as an event or flag. The host can send `loaded` the same way.
- Unreal and Unity have a "loaded but not shown" state. Rocco can keep a Pack loaded and let the game choose when to show it.
- Unreal unloads late (2 s for volumes, 5 Frames for HLOD) and loads at once. Rocco can use a larger unload radius than load radius.
- When the player outruns the loader, Unreal blocks only if the player is close to an unloaded cell. Rocco should block on purpose, at a set distance, and report it.
- No engine doc we read makes load timing deterministic. Rocco tests should step until `loaded` arrives, not count Frames.
- A coarse stand-in for an unloaded chunk, like an HLOD, needs its own Pack. Rocco can add one later.
