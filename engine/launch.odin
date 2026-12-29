package engine

// A Group pairing map past this would take hundreds of megabytes at init.
GROUP_LIMIT :: 1 << 20
LAUNCH_RULE_ZERO :: "must be above zero"
LAUNCH_RULE_UI_QUADS :: "must be at most 16384, so a u16 index reaches every UI vertex"
LAUNCH_RULE_MESHES :: "must be at least 5, for the Fallback mesh and the four Primitives"
LAUNCH_RULE_SKIES :: "must be at least 2, for the reserved slot and one sky"
LAUNCH_RULE_SOUNDS :: "must be at least 2, for the reserved slot and one Sound"
LAUNCH_RULE_IMAGES :: "must be at least 2, for the reserved slot and one Image"
LAUNCH_RULE_SLOTS :: "must be at most 65536, so each slot gets an id"
LAUNCH_RULE_DRAWS :: "must be at most 272645, so the uniform buffer size fits sokol's int"
LAUNCH_RULE_GROUPS :: "must be at most 1048576"
LAUNCH_RULE_SHADOW_MAP :: "must be from 8 to 16384 texels"
LAUNCH_RULE_CASCADES :: "must be at most 4"
LAUNCH_RULE_STORE :: "must be empty, or 1 to 64 lower-case letters, digits, - and _"
// The rules above spell these numbers out.
#assert(UI_QUAD_LIMIT == 16384 && len(Primitive) == 5 && SKY_CAPACITY_MIN == 2 && SOUND_CAPACITY_MIN == 2 && IMAGE_CAPACITY_MIN == 2)
#assert(STORE_NAME_LIMIT == 64)
#assert(SLOT_LIMIT == 65536 && DRAW_LIMIT == 272645 && GROUP_LIMIT == 1048576 && MAX_CASCADES == 4)
// GL flattens each uniform block to vec4. A skinned vertex shader needs its
// vertex block and the whole skin block, and a package shader adds
// game_vertex. GL 4.3 promises only 256 vec4, but Mesa and the desktop
// drivers give more.
SKINNED_VERTEX_UNIFORM_VEC4 :: (size_of(Vs_Params) + size_of(Skin_Params)) / 16
PACKAGE_SKINNED_VERTEX_UNIFORM_VEC4 :: (SHADER_ENGINE_VERTEX_SIZE + SHADER_ENGINE_SKIN_SIZE + SHADER_GAME_VERTEX_SIZE) / 16
LAUNCH_GL_NEED_SHADER :: "a skinned package shader"
#assert(SKINNED_VERTEX_UNIFORM_VEC4 == 268 && size_of(Shadow_Vs_Params) <= size_of(Vs_Params))
#assert(PACKAGE_SKINNED_VERTEX_UNIFORM_VEC4 == 288 && SHADER_ENGINE_SKIN_SIZE == size_of(Skin_Params))
// LAUNCH_GL_NEED_SHADER names the larger need.
#assert(PACKAGE_SKINNED_VERTEX_UNIFORM_VEC4 > SKINNED_VERTEX_UNIFORM_VEC4)

// pf.Launch.default on the host side. Keep it equal to platform/Launch.roc.
launch_default :: proc() -> Launch {
	return {
		window = {width = 960, height = 540, title = roc_str_from_slice("rocco"), fullscreen = false, high_dpi = true, samples = .X4, vsync = true},
		step_hz = 120,
		shadow_map = 2048,
		shadow_cascades = 1,
		capacity = {meshes = 64, skies = 16, images = 256, draws = 16384, groups = 1024, ui_quads = 16384, sounds = 64, voices = 64},
		assets = roc_str_from_slice(""),
		store = roc_str_from_slice(""),
	}
}

// Names the first bad field in the game's words and the rule it broke, or ok
// when every field passes. A zero fails before a bound.
launch_check :: proc(launch: Launch) -> (field: string, rule: string, ok: bool) {
	capacity := launch.capacity
	store_text := launch.store
	store := roc_str_string(&store_text)
	switch {
	case launch.window.width == 0:
		return "window.width", LAUNCH_RULE_ZERO, false
	case launch.window.height == 0:
		return "window.height", LAUNCH_RULE_ZERO, false
	case launch.step_hz == 0:
		return "step_hz", LAUNCH_RULE_ZERO, false
	case launch.shadow_map == 0:
		return "shadow_map", LAUNCH_RULE_ZERO, false
	case launch.shadow_cascades == 0:
		return "shadow_cascades", LAUNCH_RULE_ZERO, false
	case capacity.meshes == 0:
		return "capacity.meshes", LAUNCH_RULE_ZERO, false
	case capacity.skies == 0:
		return "capacity.skies", LAUNCH_RULE_ZERO, false
	case capacity.images == 0:
		return "capacity.images", LAUNCH_RULE_ZERO, false
	case capacity.draws == 0:
		return "capacity.draws", LAUNCH_RULE_ZERO, false
	case capacity.groups == 0:
		return "capacity.groups", LAUNCH_RULE_ZERO, false
	case capacity.ui_quads == 0:
		return "capacity.ui_quads", LAUNCH_RULE_ZERO, false
	case capacity.sounds == 0:
		return "capacity.sounds", LAUNCH_RULE_ZERO, false
	case capacity.voices == 0:
		return "capacity.voices", LAUNCH_RULE_ZERO, false
	case capacity.ui_quads > UI_QUAD_LIMIT:
		return "capacity.ui_quads", LAUNCH_RULE_UI_QUADS, false
	case capacity.meshes < len(Primitive):
		return "capacity.meshes", LAUNCH_RULE_MESHES, false
	case capacity.skies < SKY_CAPACITY_MIN:
		return "capacity.skies", LAUNCH_RULE_SKIES, false
	case capacity.images < IMAGE_CAPACITY_MIN:
		return "capacity.images", LAUNCH_RULE_IMAGES, false
	case capacity.sounds < SOUND_CAPACITY_MIN:
		return "capacity.sounds", LAUNCH_RULE_SOUNDS, false
	case capacity.meshes > SLOT_LIMIT:
		return "capacity.meshes", LAUNCH_RULE_SLOTS, false
	case capacity.skies > SLOT_LIMIT:
		return "capacity.skies", LAUNCH_RULE_SLOTS, false
	case capacity.images > SLOT_LIMIT:
		return "capacity.images", LAUNCH_RULE_SLOTS, false
	case capacity.sounds > SLOT_LIMIT:
		return "capacity.sounds", LAUNCH_RULE_SLOTS, false
	case capacity.voices > SLOT_LIMIT:
		return "capacity.voices", LAUNCH_RULE_SLOTS, false
	case capacity.draws > DRAW_LIMIT:
		return "capacity.draws", LAUNCH_RULE_DRAWS, false
	case capacity.groups > GROUP_LIMIT:
		return "capacity.groups", LAUNCH_RULE_GROUPS, false
	case launch.shadow_map < SHADOW_MAP_MIN || launch.shadow_map > SHADOW_MAP_MAX:
		return "shadow_map", LAUNCH_RULE_SHADOW_MAP, false
	case launch.shadow_cascades > MAX_CASCADES:
		return "shadow_cascades", LAUNCH_RULE_CASCADES, false
	case store != "" && !store_name_ok(store):
		return "store", LAUNCH_RULE_STORE, false
	}
	return "", "", true
}

// The sample count of the render target and the pipelines.
msaa_sample_count :: proc(samples: Msaa) -> i32 {
	switch samples {
	case .Off:
		return 1
	case .X2:
		return 2
	case .X4:
		return 4
	case .X8:
		return 8
	}
	return 1
}

// WebGPU takes only 1 or 4 samples per pixel.
msaa_webgpu :: proc(samples: Msaa) -> Msaa {
	return .Off if samples == .Off else .X4
}

// Check the array dimensions before allocating shadow resources.
launch_device_check :: proc(launch: Launch, max_size, max_layers: i32) -> (field, rule: string, ok: bool) {
	if i64(launch.shadow_map) > i64(max_size) {
		return "shadow_map", "exceeds the device shadow array size", false
	}
	if i64(launch.shadow_cascades) > i64(max_layers) {
		return "shadow_cascades", "exceeds the device shadow array layers", false
	}
	return "", "", true
}

// Takes GL_MAX_VERTEX_UNIFORM_COMPONENTS and is not ok when the context
// cannot hold the uniforms of a skinned package shader.
launch_gl_check :: proc(vertex_uniform_components: i32) -> (ok: bool) {
	return int(vertex_uniform_components) / 4 >= PACKAGE_SKINNED_VERTEX_UNIFORM_VEC4
}
