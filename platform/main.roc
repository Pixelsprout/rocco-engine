platform ""
	requires {
		[Model : model] for init : Vocabulary.Config -> { model : model, commands : List(Vocabulary.Command) },
		launch : Vocabulary.Config -> Vocabulary.Launch,
		loaded : Model, Str, Vocabulary.Manifest -> Model,
		step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Vocabulary.Command) },
		view : Model -> Vocabulary.Scene
	}
	exposes [Collider, Config, Debug, Draw, Emitter, Environment, GamepadButton, Heightfield, Id, Image, Input, Key, Launch, Light, ManifestEntry, Material, MouseButton, Port, Pose, Post, Prefab, Query, QueryResults, Scatter, Scene, Shader, Shadow, Sound, Speaker, Vocabulary]
	packages { roc: "0.1.0" }
	provides {
		"roc_drop_model": drop_model_for_host,
		"roc_init": init_for_host,
		"roc_launch": launch_for_host,
		"roc_loaded": loaded_for_host,
		"roc_step": step_for_host,
		"roc_view": view_for_host,
	}
	# A new target also needs its files in the candidate-sdk job of ci.yml and the bundle job of release.yml.
	targets: {
		inputs_dir: "targets/",
		arm64mac: { inputs: ["libhost.a", "sokol_app.a", "sokol_gfx.a", "sokol_glue.a", "sokol_log.a", "clay.a", "miniaudio.a", "bc7.a", "libclang_rt.osx.a", app] },
		x64glibc: { inputs: ["Scrt1.o", "crti.o", "libhost.a", "sokol_app.a", "sokol_gfx.a", "sokol_glue.a", "sokol_log.a", "clay.a", "miniaudio.a", "bc7.a", app, "libX11.so.6", "libXi.so.6", "libXcursor.so.1", "libGL.so.1", "libc.so.6", "libm.so.6", "crtn.o"] },
		x64win: { inputs: ["host.lib", "sokol_app.lib", "sokol_gfx.lib", "sokol_glue.lib", "sokol_log.lib", "clay.lib", "miniaudio.lib", "bc7.lib", app, "ucrtbase.lib", "kernel32.lib", "user32.lib", "gdi32.lib", "shell32.lib", "d3d11.lib", "ws2_32.lib", "ntdll.lib"] },
		wasm32: {
			inputs: ["host.o", app],
			exports: ["__wasm_call_ctors", "main", "__indirect_function_table", "fflush", "emscripten_stack_get_end", "emscripten_stack_get_base", "strerror", "setThrew", "emscripten_stack_init", "emscripten_stack_get_free", "_emscripten_stack_restore", "_emscripten_stack_alloc", "emscripten_stack_get_current", "malloc", "free", "memalign", "__start_em_asm", "__stop_em_asm", "__start_em_js", "__stop_em_js", "__start_em_lib_deps", "__stop_em_lib_deps", "emwgpuCreateAdapter", "emwgpuCreateBindGroup", "emwgpuCreateBindGroupLayout", "emwgpuCreateCommandBuffer", "emwgpuCreateCommandEncoder", "emwgpuCreateComputePassEncoder", "emwgpuCreateComputePipeline", "emwgpuCreateDevice", "emwgpuCreateExternalTexture", "emwgpuCreatePipelineLayout", "emwgpuCreateQuerySet", "emwgpuCreateQueue", "emwgpuCreateRenderBundle", "emwgpuCreateRenderBundleEncoder", "emwgpuCreateRenderPassEncoder", "emwgpuCreateRenderPipeline", "emwgpuCreateSampler", "emwgpuCreateShaderModule", "emwgpuCreateSurface", "emwgpuCreateTexture", "emwgpuCreateTextureView", "emwgpuImportBuffer", "emwgpuOnCompilationInfoCompleted", "emwgpuOnCreateComputePipelineCompleted", "emwgpuOnCreateRenderPipelineCompleted", "emwgpuOnDeviceLostCompleted", "emwgpuOnMapAsyncCompleted", "emwgpuOnPopErrorScopeCompleted", "emwgpuOnRequestAdapterCompleted", "emwgpuOnRequestDeviceCompleted", "emwgpuOnUncapturedError", "emwgpuOnWorkDoneCompleted"],
		},
	}

import Vocabulary exposing [Command, Manifest]

# Only here because every exposes entry needs a matching import.
import GamepadButton
import Key
import Collider
import Light
import Query
import QueryResults
import Config
import Debug
import Draw
import Scatter
import Emitter
import Environment
import Heightfield
import Id
import Image
import Input
import Launch
import ManifestEntry
import MouseButton
import Port
import Pose
import Post
import Prefab
import Scene
import Shadow
import Shader
import Material
import Sound
import Speaker

# A Launch has no Model, so nothing is boxed.
launch_for_host : Vocabulary.Config -> Vocabulary.Launch
launch_for_host = |config| launch(config)

# Model is whatever the app declares under that name. The host holds it as
# one pointer and never reads inside. The host keeps exactly one reference,
# so Roc owns the Model uniquely and step mutates it in place. Interpolation
# happens in the host between two Scenes, paired by draw id; Roc never sees
# a previous Model or an alpha.
init_for_host : Vocabulary.Config -> { model : Box(Model), commands : List(Command) }
init_for_host = |config| {
	started = init(config)
	{ model: Box.box(started.model), commands: started.commands }
}

step_for_host : Box(Model), Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Box(Model), commands : List(Command) }
step_for_host = |boxed, input, results, dt| {
	stepped = step(Box.unbox(boxed), input, results, dt)
	{ model: Box.box(stepped.model), commands: stepped.commands }
}

loaded_for_host : Box(Model), Str, Manifest -> Box(Model)
loaded_for_host = |boxed, pack, manifest| Box.box(loaded(Box.unbox(boxed), pack, manifest))

view_for_host : Box(Model) -> Vocabulary.Scene
view_for_host = |boxed| view(Box.unbox(boxed))

# The host cannot free the Model, because only the compiler knows its layout.
# Dropping the box here frees it and everything inside. Remove this export
# when the glue can emit a payload drop for Box(Model).
drop_model_for_host : Box(Model) -> {}
drop_model_for_host = |_boxed| {}
