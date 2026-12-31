package engine

import sg "../sokol-odin/sokol/gfx"

SMALL_SCENE_CLUSTER_INDICES :: CLUSTER_COUNT * SMALL_SCENE_POINT_LIMIT
// The resolved colour, its MSAA image and the depth of the shared target, and
// one image per picture.
SMALL_SCENE_IMAGES :: 3 + SMALL_SCENE_LIMIT
// A picture has an attachment view and a texture view. The shared target has
// four views.
SMALL_SCENE_VIEWS :: 4 + (2 + SMALL_SCENE_CLUSTER_BUFFERS) * SMALL_SCENE_LIMIT
SMALL_SCENE_CLUSTER_BUFFERS :: 3
SMALL_SCENE_BUFFERS :: (SMALL_SCENE_CLUSTER_BUFFERS + len(SCENE_ORDER_PIPELINES)) * SMALL_SCENE_LIMIT

// sokol takes one write to a write_transient buffer in a Frame, so each Small
// Scene of a Frame has buffers of its own.
Small_Scene_Buffers :: struct {
	cluster_buffers: [SMALL_SCENE_CLUSTER_BUFFERS]sg.Buffer,
	cluster_views:   [SMALL_SCENE_CLUSTER_BUFFERS]sg.View,
	instance_slots:  [len(SCENE_ORDER_PIPELINES)]Instance_Slot,
	instances_used:  int,
}

Small_Scene_Picture :: struct {
	layer: Target_Layer,
	size:  [2]i32,
}

// target is shared by every Small Scene and grows to the largest. sets[:used]
// have uploads of this Frame. main_* hold the main Scene's cluster buffers
// while a Small Scene draws.
Small_Scene_Gpu :: struct {
	target:               Target_Layer,
	target_depth:         sg.Image,
	target_size:          [2]i32,
	size:                 [2]i32,
	tone_map:             sg.Pipeline,
	pictures:             [SMALL_SCENE_LIMIT]Small_Scene_Picture,
	picture_count:        int,
	sets:                 [SMALL_SCENE_LIMIT]Small_Scene_Buffers,
	made:                 int,
	used:                 int,
	main_cluster_buffers: [SMALL_SCENE_CLUSTER_BUFFERS]sg.Buffer,
	main_cluster_views:   [SMALL_SCENE_CLUSTER_BUFFERS]sg.View,
	drawing:              bool,
}

renderer_fit_small_scenes :: proc(ctx: rawptr, size: [2]i32) {
	r := (^Renderer)(ctx)
	g := &r.small_scenes
	if size.x <= g.target_size.x && size.y <= g.target_size.y {
		return
	}
	fit := [2]i32{max(size.x, g.target_size.x), max(size.y, g.target_size.y)}
	small_scene_target_destroy(g)
	g.target_size = fit
	g.target = target_layer_make(fit, r.sample_count, HDR_COLOR_FORMAT, "small-scene-hdr", "small-scene-hdr-msaa")
	g.target_depth = sg.make_image({usage = {depth_stencil_attachment = true}, width = fit.x, height = fit.y, pixel_format = TARGET_DEPTH_FORMAT, sample_count = r.sample_count, label = "small-scene-depth"})
	g.target.attachments.depth_stencil = sg.make_view({depth_stencil_attachment = {image = g.target_depth}})
}

// The uploads and the draws up to renderer_picture take the buffers of this
// Small Scene.
renderer_begin_small_scene :: proc(ctx: rawptr, slot: int, size: [2]i32) {
	r := (^Renderer)(ctx)
	g := &r.small_scenes
	set := &g.sets[g.used]
	if g.used == g.made {
		small_scene_buffers_make(set)
		g.made += 1
	}
	g.used += 1
	set.instances_used = 0
	g.main_cluster_buffers, g.main_cluster_views = r.cluster_buffers, r.cluster_views
	r.cluster_buffers, r.cluster_views = set.cluster_buffers, set.cluster_views
	g.size = size
	g.drawing = true
}

// The target can be larger than the picture. Texel (0, 0) of the target is
// texel (0, 0) of the picture on every backend, so the area starts at the
// corner where the backend's rows start.
renderer_begin_small_scene_pass :: proc(r: ^Renderer, clear_colour: Rgb) {
	g := &r.small_scenes
	gfx_begin_pass({action = main_pass_action(clear_colour), attachments = g.target.attachments, label = "small-scene"})
	sg.apply_viewport(0, 0, g.size.x, g.size.y, sg.query_features().origin_top_left)
}

renderer_picture :: proc(ctx: rawptr, slot: int, params: Tone_Map_Params) {
	r := (^Renderer)(ctx)
	g := &r.small_scenes
	r.cluster_buffers, r.cluster_views = g.main_cluster_buffers, g.main_cluster_views
	g.drawing = false
	picture := &g.pictures[slot]
	if picture.size != g.size {
		if picture.size == {} {
			g.picture_count += 1
		}
		target_layer_destroy(&picture.layer)
		picture^ = {layer = target_layer_make(g.size, 1, TARGET_COLOR_FORMAT, "picture", ""), size = g.size}
	}
	if g.tone_map.id == 0 {
		g.tone_map = tone_map_pipeline_make(1)
	}
	gfx_begin_pass({action = r.target.post_action, attachments = picture.layer.attachments, label = "picture"})
	tone_map_draw(&r.target, g.tone_map, g.target.texture, params)
	gfx_end_pass()
	r.applied = {}
}

// The last picture to go takes the shared target and the buffers with it.
renderer_drop_picture :: proc(ctx: rawptr, slot: int) {
	r := (^Renderer)(ctx)
	g := &r.small_scenes
	picture := &g.pictures[slot]
	if picture.size == {} {
		return
	}
	target_layer_destroy(&picture.layer)
	picture^ = {}
	g.picture_count -= 1
	if g.picture_count > 0 {
		return
	}
	small_scene_target_destroy(g)
	for &set in g.sets[:g.made] {
		small_scene_buffers_destroy(&set)
	}
	g.made, g.used = 0, 0
}

@(private = "file")
small_scene_target_destroy :: proc(g: ^Small_Scene_Gpu) {
	target_layer_destroy(&g.target)
	sg.destroy_image(g.target_depth)
	g.target_depth, g.target_size = {}, {}
}

@(private = "file")
small_scene_buffers_make :: proc(set: ^Small_Scene_Buffers) {
	sizes := [SMALL_SCENE_CLUSTER_BUFFERS]uint{SMALL_SCENE_POINT_LIMIT * size_of(Packed_Light), CLUSTER_COUNT * size_of(Cluster_Range), SMALL_SCENE_CLUSTER_INDICES * size_of(u32)}
	for size, i in sizes {
		set.cluster_buffers[i] = sg.make_buffer({size = size, usage = {storage_buffer = true, write_transient = true}, label = "small-scene-clusters"})
		set.cluster_views[i] = sg.make_view({storage_buffer = {buffer = set.cluster_buffers[i]}})
	}
}

@(private = "file")
small_scene_buffers_destroy :: proc(set: ^Small_Scene_Buffers) {
	for i in 0 ..< SMALL_SCENE_CLUSTER_BUFFERS {
		sg.destroy_view(set.cluster_views[i])
		sg.destroy_buffer(set.cluster_buffers[i])
	}
	for slot in set.instance_slots {
		if slot.capacity > 0 {
			sg.destroy_buffer(slot.buffer)
		}
	}
	set^ = {}
}
