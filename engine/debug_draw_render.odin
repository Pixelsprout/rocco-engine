package engine

import sg "../sokol-odin/sokol/gfx"

// In logical pixels.
DEBUG_LINE_WIDTH :: f32(1.5)

Debug_Line_Gpu :: struct {
	instances: sg.Buffer,
	pips:      [Debug_Line_Depth]sg.Pipeline,
}

debug_line_gpu_init :: proc(g: ^Debug_Line_Gpu, samples: i32) {
	g.instances = sg.make_buffer({size = DEBUG_LINE_LIMIT * size_of(Debug_Line_Instance), usage = {vertex_buffer = true, write_transient = true}, label = "debug-lines"})
	shader := sg.make_shader(debug_line_shader_desc(sg.query_backend()))
	for depth in Debug_Line_Depth {
		desc := debug_line_pipeline_desc(samples, depth)
		desc.shader = shader
		g.pips[depth] = sg.make_pipeline(desc)
	}
}

debug_line_pipeline_desc :: proc(samples: i32, depth: Debug_Line_Depth) -> sg.Pipeline_Desc {
	return {
		sample_count = samples,
		depth = {pixel_format = TARGET_DEPTH_FORMAT, compare = .GREATER_EQUAL if depth == .Tested else .ALWAYS},
		colors = {0 = {pixel_format = HDR_COLOR_FORMAT, blend = {enabled = true, src_factor_rgb = .ONE, dst_factor_rgb = .ONE_MINUS_SRC_ALPHA, src_factor_alpha = .ONE, dst_factor_alpha = .ONE_MINUS_SRC_ALPHA}}},
		cull_mode = .NONE,
		layout = {
			buffers = {0 = {stride = size_of(Debug_Line_Instance), step_func = .PER_INSTANCE}},
			attrs = {ATTR_debug_line_start_clip = {format = .FLOAT4}, ATTR_debug_line_stop_clip = {format = .FLOAT4}, ATTR_debug_line_color = {format = .FLOAT4}},
		},
		label = "debug-lines",
	}
}

// A game that never draws a debug line never makes the buffer or the
// pipelines.
renderer_debug_lines :: proc(ctx: rawptr, lines: []Debug_Line_Instance, tested: int, window: Ui_Window) {
	r := (^Renderer)(ctx)
	g := &r.debug_lines
	if g.instances.id == 0 {
		debug_line_gpu_init(g, r.sample_count)
	}
	buffer_write(g.instances, lines)
	params := Debug_Line_Vs_Params{screen = {window.size.x, window.size.y, DEBUG_LINE_WIDTH * window.dpi, 0}}
	starts := [Debug_Line_Depth]int{.Tested = 0, .OnTop = tested}
	counts := [Debug_Line_Depth]int{.Tested = tested, .OnTop = len(lines) - tested}
	for depth in ([2]Debug_Line_Depth{.Tested, .OnTop}) {
		if counts[depth] == 0 {
			continue
		}
		renderer_apply_pipeline(r, g.pips[depth])
		sg.apply_bindings({vertex_buffers = {0 = g.instances}, vertex_buffer_offsets = {0 = i32(starts[depth] * size_of(Debug_Line_Instance))}})
		sg.apply_uniforms(UB_debug_line_vs_params, {ptr = &params, size = size_of(params)})
		sg.draw(0, 6, i32(counts[depth]))
	}
}
