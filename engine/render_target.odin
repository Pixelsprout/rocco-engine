package engine

import sg "../sokol-odin/sokol/gfx"

// The Main pass draws linear colour above 1, so the tone map can roll it off.
HDR_COLOR_FORMAT :: sg.Pixel_Format.RGBA16F
// Every backend can read RGBA8 back to the CPU.
TARGET_COLOR_FORMAT :: sg.Pixel_Format.RGBA8
// The swapchain's depth format, so the depth test gives the same result.
TARGET_DEPTH_FORMAT :: sg.Pixel_Format.DEPTH_STENCIL
// One image per bloom mip, and a black image to bind when there is no mip.
BLOOM_IMAGES :: BLOOM_MIP_LIMIT + 1
TARGET_BASE_IMAGES :: 5 + BLOOM_IMAGES
TARGET_IMAGES :: TARGET_BASE_IMAGES + POST_TARGET_IMAGES
// hdr, color, and one layer per bloom image.
TARGET_LAYERS :: 2 + BLOOM_IMAGES
// Each image but the black one has an attachment view, and each layer adds
// a texture view.
TARGET_VIEWS :: TARGET_BASE_IMAGES - 1 + TARGET_LAYERS + POST_TARGET_VIEWS

// One pass's colour: the image it resolves into, the MSAA image it draws
// into, a texture view of the resolved image, and the pass attachments. With
// one sample the pass draws into the resolved image and msaa stays empty.
Target_Layer :: struct {
	image:       sg.Image,
	msaa:        sg.Image,
	texture:     sg.View,
	attachments: sg.Attachments,
}

// The first count mips have one sample each and the size from
// bloom_mip_size. black is a 1 x 1 image to bind when there is no mip.
Bloom_Chain :: struct {
	mips:        [BLOOM_MIP_LIMIT]Target_Layer,
	count:       int,
	black:       Target_Layer,
	sampler:     sg.Sampler,
	prefilter:   sg.Pipeline,
	down:        sg.Pipeline,
	up:          sg.Pipeline,
	draw_action: sg.Pass_Action,
	add_action:  sg.Pass_Action,
}

// The colour image has the swapchain's physical size and a readable format,
// so a screenshot can read it back. The Main pass's depth image has the
// sample count of the Launch. dpi sizes the bloom mips.
Render_Target :: struct {
	post: Post_Targets,
	hdr_read: sg.View,
	composite: sg.Pipeline,
	size:        [2]i32,
	dpi:         f32,
	samples:     i32,
	hdr:         Target_Layer,
	color:       Target_Layer,
	depth:       sg.Image,
	bloom:       Bloom_Chain,
	sampler:     sg.Sampler,
	tone_map:    sg.Pipeline,
	blit:        sg.Pipeline,
	post_action: sg.Pass_Action,
	copy_action: sg.Pass_Action,
}

// Makes only the bloom's black image. render_target_fit makes the others at
// the first Main pass.
render_target_init :: proc(t: ^Render_Target, samples: i32) {
	t.samples = samples
	t.sampler = sg.make_sampler({min_filter = .NEAREST, mag_filter = .NEAREST, wrap_u = .CLAMP_TO_EDGE, wrap_v = .CLAMP_TO_EDGE, label = "target"})
	// The tone map and the copy cover every pixel, so nothing needs a clear.
	t.post_action = {colors = {0 = {load_action = .DONTCARE}}}
	t.copy_action = {colors = {0 = {load_action = .DONTCARE}}, depth = {load_action = .DONTCARE}, stencil = {load_action = .DONTCARE}}
	bloom_chain_init(&t.bloom)
	t.tone_map = tone_map_pipeline_make(samples)
	t.composite = sg.make_pipeline({shader = sg.make_shader(blit_shader_desc(sg.query_backend())), sample_count = samples, colors = {0 = {pixel_format = TARGET_COLOR_FORMAT}}, depth = {pixel_format = .NONE}, cull_mode = .NONE})
	// The swapchain has one sample. Its formats are the pipeline defaults.
	t.blit = sg.make_pipeline(
		{
			shader = sg.make_shader(blit_shader_desc(sg.query_backend())),
			sample_count = 1,
			depth = {compare = .ALWAYS},
			cull_mode = .NONE,
			label = "blit",
		},
	)
}

tone_map_pipeline_make :: proc(samples: i32) -> sg.Pipeline {
	return sg.make_pipeline(
		{
			shader = sg.make_shader(tone_map_shader_desc(sg.query_backend())),
			sample_count = samples,
			colors = {0 = {pixel_format = TARGET_COLOR_FORMAT}},
			depth = {pixel_format = .NONE},
			cull_mode = .NONE,
			label = "tone-map",
		},
	)
}

// Remakes the images when the swapchain changes size, such as on a window
// resize, so the copy stays one texel per pixel. A dpi change alone, such as a
// move to another display, sizes only the bloom mips, so it remakes only the
// mips whose size changed.
render_target_fit :: proc(t: ^Render_Target, size: [2]i32, dpi: f32) {
	if (size == t.size && dpi == t.dpi) || size.x <= 0 || size.y <= 0 {
		return
	}
	if size == t.size {
		bloom_mips_fit(&t.bloom, size, t.dpi, dpi)
		t.dpi = dpi
		return
	}
	render_target_destroy(t)
	t.size = size
	t.dpi = dpi
	t.hdr = target_layer_make(size, t.samples, HDR_COLOR_FORMAT, "target-hdr", "target-hdr-msaa")
	t.color = target_layer_make(size, t.samples, TARGET_COLOR_FORMAT, "target-color", "target-msaa", readable = true)
	t.depth = sg.make_image({usage = {depth_stencil_attachment = true}, width = size.x, height = size.y, pixel_format = TARGET_DEPTH_FORMAT, sample_count = t.samples, label = "target-depth"})
	t.hdr.attachments.depth_stencil = sg.make_view({depth_stencil_attachment = {image = t.depth}})
	bloom_mips_fit(&t.bloom, size, 0, dpi)
}

// Makes each mip whose size at dpi differs from its size at old_dpi, or that
// the chain lacks, and destroys the mips past the new count. A chain with no
// mips, such as after render_target_destroy, gets every mip.
bloom_mips_fit :: proc(c: ^Bloom_Chain, size: [2]i32, old_dpi, dpi: f32) {
	count := bloom_mip_count(size, dpi)
	for i in 0 ..< BLOOM_MIP_LIMIT {
		if i < count && i < c.count && bloom_mip_size(size, old_dpi, i) == bloom_mip_size(size, dpi, i) {
			continue
		}
		target_layer_destroy(&c.mips[i])
		if i < count {
			c.mips[i] = target_layer_make(bloom_mip_size(size, dpi, i), 1, HDR_COLOR_FORMAT, "target-bloom", "")
		}
	}
	c.count = count
}

// Makes the black image, the sampler and the pipelines. render_target_fit
// makes the mips.
bloom_chain_init :: proc(c: ^Bloom_Chain) {
	c.sampler = sg.make_sampler({min_filter = .LINEAR, mag_filter = .LINEAR, wrap_u = .CLAMP_TO_EDGE, wrap_v = .CLAMP_TO_EDGE, label = "bloom"})
	// Each bloom draw covers every pixel, so nothing needs a clear. An Up adds
	// to the mip, so it keeps what the mip holds.
	c.draw_action = {colors = {0 = {load_action = .DONTCARE}}}
	c.add_action = {colors = {0 = {load_action = .LOAD}}}
	// Half floats of 0 are zero bytes.
	black := [4]u16{}
	c.black.image = sg.make_image({width = 1, height = 1, pixel_format = HDR_COLOR_FORMAT, data = {ptr = &black, size = size_of(black)}, label = "bloom-black"})
	c.black.texture = sg.make_view({texture = {image = c.black.image}})
	desc := sg.Pipeline_Desc {
		shader = sg.make_shader(bloom_prefilter_shader_desc(sg.query_backend())),
		sample_count = 1,
		colors = {0 = {pixel_format = HDR_COLOR_FORMAT}},
		depth = {pixel_format = .NONE},
		cull_mode = .NONE,
		label = "bloom-prefilter",
	}
	c.prefilter = sg.make_pipeline(desc)
	desc.shader = sg.make_shader(bloom_down_shader_desc(sg.query_backend()))
	desc.label = "bloom-down"
	c.down = sg.make_pipeline(desc)
	desc.shader = sg.make_shader(bloom_up_shader_desc(sg.query_backend()))
	desc.colors[0].blend = {enabled = true, src_factor_rgb = .ONE, dst_factor_rgb = .ONE, src_factor_alpha = .ONE, dst_factor_alpha = .ZERO}
	desc.label = "bloom-up"
	c.up = sg.make_pipeline(desc)
}

// A readable layer is one a screenshot reads back. WebGPU copies it out, and
// Metal takes a texture of the platform's for it.
target_layer_make :: proc(size: [2]i32, samples: i32, format: sg.Pixel_Format, label, msaa_label: cstring, readable := false) -> (l: Target_Layer) {
	msaa := samples > 1
	desc := sg.Image_Desc {
		usage        = {resolve_attachment = msaa, color_attachment = !msaa},
		width        = size.x,
		height       = size.y,
		pixel_format = format,
		sample_count = 1,
		label        = label,
	}
	when EXPECTED_BACKEND == .WGPU {
		desc.usage.copy_src = readable
	} else {
		if readable {
			desc.mtl_texture = platform_readable_color_texture(size.x, size.y)
		}
	}
	l.image = sg.make_image(desc)
	l.texture = sg.make_view({texture = {image = l.image}})
	if msaa {
		l.msaa = sg.make_image({usage = {color_attachment = true}, width = size.x, height = size.y, pixel_format = format, sample_count = samples, label = msaa_label})
		l.attachments.colors[0] = sg.make_view({color_attachment = {image = l.msaa}})
		l.attachments.resolves[0] = sg.make_view({resolve_attachment = {image = l.image}})
	} else {
		l.attachments.colors[0] = sg.make_view({color_attachment = {image = l.image}})
	}
	return
}

// Must run outside a pass. render_target_tone_map draws first in it.
render_target_begin_post :: proc(t: ^Render_Target) {
	gfx_begin_pass({action = t.post_action, attachments = t.color.attachments, label = "post"})
}

// Must run outside a pass, because each step is a pass. Skips a step whose
// mips the target does not have, such as after the window shrank this Frame.
render_target_bloom :: proc(t: ^Render_Target, step: Bloom_Step) {
	read := -1
	switch step.kind {
	case .Prefilter:
	case .Down:
		read = step.mip - 1
	case .Up:
		read = step.mip + 1
	}
	c := &t.bloom
	if step.mip < 0 || step.mip >= c.count || read >= c.count || (step.kind != .Prefilter && read < 0) {
		return
	}
	pip := c.prefilter
	action := c.draw_action
	src := t.hdr_read if t.hdr_read.id != 0 else t.hdr.texture
	switch step.kind {
	case .Prefilter:
	case .Down:
		pip = c.down
		src = c.mips[read].texture
	case .Up:
		pip = c.up
		action = c.add_action
		src = c.mips[read].texture
	}
	label: cstring = "bloom"
	when GPU_TIMING { label = "bloom-prefilter" if step.kind == .Prefilter else "bloom-down" if step.kind == .Down else "bloom-up" }
	gfx_begin_pass({action = action, attachments = c.mips[step.mip].attachments, label = label})
	sg.apply_pipeline(pip)
	sg.apply_bindings({views = {VIEW_bloom_src_tex = src}, samplers = {SMP_bloom_src_smp = c.sampler}})
	switch step.kind {
	case .Prefilter:
		size := bloom_mip_size(t.size, t.dpi, 0)
		params := Bloom_Prefilter_Params {
			threshold     = step.threshold,
			knee          = step.knee,
			target_width  = f32(size.x),
			target_height = f32(size.y),
		}
		sg.apply_uniforms(UB_bloom_prefilter_params, {ptr = &params, size = size_of(params)})
	case .Down:
	case .Up:
		size := bloom_mip_size(t.size, t.dpi, step.mip)
		params := Bloom_Up_Params {
			target_width  = f32(size.x),
			target_height = f32(size.y),
		}
		sg.apply_uniforms(UB_bloom_up_params, {ptr = &params, size = size_of(params)})
	}
	sg.draw(0, 3, 1)
	gfx_end_pass()
}

// Covers every pixel of the Post pass, so it must draw before the UI. With
// no bloom mip it binds the black image, which a bloom_strength of 0 never reads.
render_target_tone_map :: proc(t: ^Render_Target, params: Tone_Map_Params) {
	tone_map_draw(t, t.tone_map, t.hdr_read if t.hdr_read.id != 0 else t.hdr.texture, params)
}

tone_map_draw :: proc(t: ^Render_Target, pipeline: sg.Pipeline, hdr: sg.View, params: Tone_Map_Params) {
	sg.apply_pipeline(pipeline)
	bloom := t.bloom.mips[0].texture if t.bloom.count > 0 else t.bloom.black.texture
	sg.apply_bindings({views = {VIEW_hdr_tex = hdr, VIEW_bloom_tex = bloom}, samplers = {SMP_hdr_smp = t.sampler, SMP_bloom_smp = t.bloom.sampler}})
	p := params
	sg.apply_uniforms(UB_tone_map_params, {ptr = &p, size = size_of(Tone_Map_Params)})
	sg.draw(0, 3, 1)
}

// Must run outside a pass.
render_target_copy :: proc(t: ^Render_Target, swapchain: sg.Swapchain) {
	gfx_begin_pass({action = t.copy_action, swapchain = swapchain, label = "blit"})
	sg.apply_pipeline(t.blit)
	sg.apply_bindings({views = {VIEW_blit_tex = t.color.texture}, samplers = {SMP_blit_smp = t.sampler}})
	sg.draw(0, 3, 1)
	gfx_end_pass()
}

// Destroys the images and their views. sokol skips an invalid id, so this
// is safe before the first fit. sg.shutdown destroys the rest.
render_target_destroy :: proc(t: ^Render_Target) {
	post_targets_destroy(&t.post)
	t.hdr_read = {}
	target_layer_destroy(&t.hdr)
	target_layer_destroy(&t.color)
	for &mip in t.bloom.mips {
		target_layer_destroy(&mip)
	}
	t.bloom.count = 0
	sg.destroy_image(t.depth)
	t.depth = {}
	t.size = {}
	t.dpi = 0
}

// Also destroys a depth view in the attachments.
target_layer_destroy :: proc(l: ^Target_Layer) {
	sg.destroy_view(l.attachments.colors[0])
	sg.destroy_view(l.attachments.resolves[0])
	sg.destroy_view(l.attachments.depth_stencil)
	sg.destroy_view(l.texture)
	sg.destroy_image(l.msaa)
	sg.destroy_image(l.image)
	l^ = {}
}
