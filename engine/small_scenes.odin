package engine

import "core:math"
import "core:mem"
import "core:slice"
import "system"

SMALL_SCENE_LIMIT :: 64
// On the real clock, a list of new pictures fills over several Frames.
SMALL_SCENES_PER_FRAME :: 2
SMALL_SCENE_SIZE_LIMIT :: 2048
SMALL_SCENE_POINT_LIMIT :: 16
SMALL_SCENE_SKINS :: 32
// The lights of each pipeline, the sky and the tone map take uniform space
// that no part draw reserves, so each Small Scene gives up this many draws.
SMALL_SCENE_SPARE_DRAWS :: 1

#assert(SMALL_SCENE_SPARE_DRAWS * (DRAW_UNIFORM_SLOTS + CASCADE_UNIFORM_SLOTS) >= (2 * len(SCENE_ORDER_PIPELINES) + 1) * LIGHTS_UNIFORM_SLOTS + 3)

// The part draws and the skin blocks that the main Scene left of the Frame.
Small_Scene_Room :: struct {
	draws: int,
	skins: int,
}

// hash names what the picture shows. waited counts the Frames since the
// picture went out of date.
Small_Scene_Slot :: struct {
	id:     u64,
	live:   bool,
	drawn:  bool,
	hash:   u64,
	waited: int,
}

// A picture to draw in this Frame.
@(private = "file")
Small_Scene_Due :: struct {
	slot:   int,
	scene:  ^Small_Scene,
	size:   [2]i32,
	hash:   u64,
	waited: int,
}

@(private = "file")
Small_Scene_Shown :: struct {
	slot: int,
	size: [2]i32,
}

Small_Scene_Log :: enum {
	Too_Many,
	Duplicate_Id,
	Unknown_Id,
	Draws_Over_Room,
	Skins_Over_Room,
	Points_Over_Limit,
}

// render has its own placed Draws and logs, and no previous Scene to pair
// with. limited is set for a run on the real clock.
Small_Scenes :: struct {
	render:  Frame_Render,
	skins:   []Skin_Params,
	cache:   Prefab_Cache,
	buffers: Prefab_Buffers,
	slots:   [SMALL_SCENE_LIMIT]Small_Scene_Slot,
	live:    int,
	limited: bool,
	logged:  bit_set[Small_Scene_Log],
}

// Allocates nothing until the first Small Scene.
small_scenes_init :: proc(ss: ^Small_Scenes, allocator: mem.Allocator) {
	fr := &ss.render
	fr.allocator = allocator
	fr.lod_stats.allocator = allocator
	fr.placed.allocator = allocator
	fr.attach_logged.allocator = allocator
	fr.scatter_cache.allocator = allocator
	fr.scatter_instances.allocator = allocator
	prefab_cache_init(&ss.cache, allocator)
	prefab_buffers_init(&ss.buffers, allocator)
}

small_scenes_destroy :: proc(ss: ^Small_Scenes) {
	ss.render.skins = ss.skins
	frame_render_destroy(&ss.render)
	prefab_cache_destroy(&ss.cache)
	prefab_buffers_destroy(&ss.buffers)
}

// Draws the pictures that are out of date and visible, and gives each
// Small_Scene quad of ui its picture. Runs outside a pass, after the UI's
// layout and before the first pass of the main Scene.
small_scenes_frame :: proc(ss: ^Small_Scenes, main: ^Frame_Render, scenes: []Small_Scene, room: Small_Scene_Room, meshes: ^Mesh_Table, skies: ^Sky_Table, ui: ^Ui, window: Ui_Window, span: ^Span_Tick) {
	clear(&ui.drawn)
	if len(scenes) == 0 && ss.live == 0 && len(ui.small_panels) == 0 {
		return
	}
	small_scenes_match(ss, main, scenes)
	shown := small_scenes_shown(ss, ui)

	due := make([dynamic]Small_Scene_Due, 0, len(shown), context.temp_allocator)
	for show in shown {
		slot := &ss.slots[show.slot]
		scene := small_scene_find(scenes, slot.id)
		if scene.update == .Keep {
			slot.waited = 0
			continue
		}
		hash := small_scene_hash(scene, show.size, main.packs)
		if slot.drawn && slot.hash == hash {
			slot.waited = 0
			continue
		}
		slot.waited += 1
		append(&due, Small_Scene_Due{show.slot, scene, show.size, hash, slot.waited})
	}
	small_scenes_draw(ss, main, due[:], room, meshes, skies, span)

	for show in shown {
		slot := &ss.slots[show.slot]
		if slot.drawn && slot.waited == 0 {
			append(&ui.drawn, slot.id)
		}
	}
	for panel in ui.small_panels {
		quad := &ui.quads[panel.quad]
		index, found := small_scene_slot(ss, panel.id)
		if !found && small_scene_find(scenes, panel.id) == nil {
			small_scene_log(ss, .Unknown_Id, "a Panel shows Small Scene id %v, which Scene.small_scenes does not have; it draws nothing", panel.id)
		}
		if found && ss.slots[index].drawn {
			quad.image = u32(index)
		} else {
			quad.kind, quad.color = .Rect, {}
		}
	}
}

// Headless draws no picture. It lists each Small Scene in a Panel as drawn,
// so a game takes the same steps.
small_scenes_headless :: proc(ui: ^Ui, scenes: []Small_Scene) {
	clear(&ui.drawn)
	for panel in ui.small_panels {
		if small_scene_find(scenes, panel.id) != nil && !slice.contains(ui.drawn[:], panel.id) {
			append(&ui.drawn, panel.id)
		}
	}
}

// Frees the slot of each id that left, then gives each new id a free one.
@(private = "file")
small_scenes_match :: proc(ss: ^Small_Scenes, main: ^Frame_Render, scenes: []Small_Scene) {
	for &slot, i in ss.slots {
		if slot.live && small_scene_find(scenes, slot.id) == nil {
			if slot.drawn && main.submits.drop_picture != nil {
				main.submits.drop_picture(main.submits.ctx, i)
			}
			slot = {}
			ss.live -= 1
		}
	}
	for &scene, i in scenes {
		if _, found := small_scene_slot(ss, scene.id); found {
			if small_scene_find(scenes, scene.id) != &scenes[i] {
				small_scene_log(ss, .Duplicate_Id, "Scene.small_scenes has id %v twice; the host draws the first", scene.id)
			}
			continue
		}
		if ss.live == SMALL_SCENE_LIMIT {
			small_scene_log(ss, .Too_Many, "a Scene has %v Small Scenes; the host draws %v", len(scenes), SMALL_SCENE_LIMIT)
			return
		}
		for &slot in ss.slots {
			if !slot.live {
				slot = {id = scene.id, live = true}
				ss.live += 1
				break
			}
		}
	}
}

// Each Small Scene in a visible Panel, once, at the size of its first Panel.
@(private = "file")
small_scenes_shown :: proc(ss: ^Small_Scenes, ui: ^Ui) -> []Small_Scene_Shown {
	shown := make([dynamic]Small_Scene_Shown, 0, len(ui.small_panels), context.temp_allocator)
	seen: bit_set[0 ..< SMALL_SCENE_LIMIT]
	for panel in ui.small_panels {
		index, found := small_scene_slot(ss, panel.id)
		if !found || index in seen {
			continue
		}
		seen += {index}
		rect := ui.quads[panel.quad].panel
		append(&shown, Small_Scene_Shown{index, small_scene_size(rect.zw)})
	}
	return shown[:]
}

// Past the limit the picture keeps its shape.
small_scene_size :: proc(panel: [2]f32) -> [2]i32 {
	scale := min(SMALL_SCENE_SIZE_LIMIT / max(panel.x, panel.y, 1), 1)
	return {max(i32(math.round(panel.x * scale)), 1), max(i32(math.round(panel.y * scale)), 1)}
}

@(private = "file")
small_scene_find :: proc(scenes: []Small_Scene, id: u64) -> ^Small_Scene {
	for &scene in scenes {
		if scene.id == id {
			return &scene
		}
	}
	return nil
}

@(private = "file")
small_scene_slot :: proc(ss: ^Small_Scenes, id: u64) -> (index: int, found: bool) {
	for slot, i in ss.slots {
		if slot.live && slot.id == id {
			return i, true
		}
	}
	return
}

@(private = "file")
small_scene_log :: proc(ss: ^Small_Scenes, what: Small_Scene_Log, format: string, args: ..any) {
	if what not_in ss.logged {
		ss.logged += {what}
		system.eprintfln(format, ..args)
	}
}

@(private = "file")
small_scenes_draw :: proc(ss: ^Small_Scenes, main: ^Frame_Render, due: []Small_Scene_Due, room: Small_Scene_Room, meshes: ^Mesh_Table, skies: ^Sky_Table, span: ^Span_Tick) {
	if len(due) == 0 {
		return
	}
	slice.stable_sort_by(due, proc(a, b: Small_Scene_Due) -> bool {
		return a.waited > b.waited
	})
	count := min(len(due), SMALL_SCENES_PER_FRAME) if ss.limited else len(due)
	if main.submits.fit_small_scenes != nil {
		size: [2]i32
		for d in due[:count] {
			size = {max(size.x, d.size.x), max(size.y, d.size.y)}
		}
		main.submits.fit_small_scenes(main.submits.ctx, size)
	}
	fr := &ss.render
	if ss.skins == nil {
		ss.skins = make([]Skin_Params, SMALL_SCENE_SKINS, fr.allocator)
	}
	fr.submits, fr.packs, fr.render_time = main.submits, main.packs, main.render_time
	fr.scene_values = main.scene_values
	left := room
	for d, i in due[:count] {
		if !small_scene_draw(ss, d, &left, first = i == 0, meshes = meshes, skies = skies, span = span) {
			return
		}
		slot := &ss.slots[d.slot]
		slot.drawn, slot.hash, slot.waited = true, d.hash, 0
	}
}

// Not ok leaves the picture for the next Frame, where it goes first and has
// all the room.
@(private = "file")
small_scene_draw :: proc(ss: ^Small_Scenes, d: Small_Scene_Due, left: ^Small_Scene_Room, first: bool, meshes: ^Mesh_Table, skies: ^Sky_Table, span: ^Span_Tick) -> (ok: bool) {
	fr := &ss.render
	fr.stats = {}
	fr.draw_capacity = max(left.draws - SMALL_SCENE_SPARE_DRAWS, 0)
	fr.skins = ss.skins[:clamp(left.skins, 0, len(ss.skins))]
	frame_render_reset(fr, meshes)

	view := frame_render_view(fr, camera_lerp(d.scene.camera, d.scene.camera, 1), f32(d.size.x) / f32(d.size.y))
	fr.camera_view_proj = view.view_proj
	nodes := prefab_expand_nodes(d.scene.nodes, fr.packs, &ss.cache, &ss.buffers)
	walk := frame_render_walk(fr, meshes, nodes.elements[:nodes.length], view, 1, small = true)
	cut := walk.part_draws_seen > fr.draw_capacity || walk.skin_blocks_seen > len(fr.skins)
	if cut && !first {
		return false
	}
	if walk.part_draws_seen > fr.draw_capacity {
		small_scene_log(ss, .Draws_Over_Room, "a Small Scene needs %v mesh part draws, and the main Scene leaves %v; the host draws the first ones", walk.part_draws_seen, fr.draw_capacity)
	}
	if walk.skin_blocks_seen > len(fr.skins) {
		small_scene_log(ss, .Skins_Over_Room, "a Small Scene needs %v skin blocks, and has %v; the host draws the skinned ones that fit", walk.skin_blocks_seen, len(fr.skins))
	}
	left.draws -= walk.part_draws_placed + SMALL_SCENE_SPARE_DRAWS
	left.skins -= walk.skin_blocks
	frame_render_pose(fr, meshes)

	points := walk.lights.points[:]
	if len(points) > SMALL_SCENE_POINT_LIMIT {
		small_scene_log(ss, .Points_Over_Limit, "a Small Scene has more than %v point lights; the host keeps the first ones", SMALL_SCENE_POINT_LIMIT)
		points = points[:SMALL_SCENE_POINT_LIMIT]
	}
	clusters := cluster_build(points, view, {f32(d.size.x), f32(d.size.y)})
	lights := frame_render_lights(&walk.lights, view)
	lights.cluster_grid = clusters.grid
	env := environment_clamp(d.scene.environment, &fr.environment_logged)
	lights.fog_color, lights.fog_ramp = fog_uniform(env.fog)
	sky, has_sky := sky_view(skies, env.sky, {})

	submits := &fr.submits
	if submits.begin_small_scene != nil {
		submits.begin_small_scene(submits.ctx, d.slot, d.size)
	}
	if submits.upload_clusters != nil {
		submits.upload_clusters(submits.ctx, clusters)
	}
	if submits.submit_environment != nil {
		submits.submit_environment(submits.ctx, sky)
	}
	lod_camera_fades(fr, view, fr.scene_values)
	frame_render_begin_pass(fr, .Small_Scene, d.slot, env.clear, span)
	submits.submit_lights(submits.ctx, lights, clusters)
	draw_params := frame_render_camera_draws(fr, view)
	frame_render_solid(fr, draw_params, view)
	if has_sky {
		submits.submit_sky(submits.ctx, sky, {view_proj = view.view_proj}, sky_fs_params(sky, env))
	}
	for b in frame_render_sort_blend_draws(draw_params, view.camera.eye) {
		frame_render_submit_blend_parts(fr, b.params)
	}
	submits.end_pass(submits.ctx)
	if submits.submit_picture != nil {
		submits.submit_picture(submits.ctx, d.slot, {exposure = env.exposure, tone_map = TONE_MAP_SHADER[env.tone_map]})
	}
	return true
}
