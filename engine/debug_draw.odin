package engine

import "core:math"
import "core:math/linalg"
import "core:slice"
import "system"

// The Vocabulary docs for Debug and guide/scene.md give this number.
DEBUG_LINE_LIMIT :: 16384
// Scales a line's depth toward the camera, so a line on a surface shows.
DEBUG_LINE_DEPTH_SCALE :: f32(1.001)
DEBUG_CIRCLE_LINES :: 24
DEBUG_BOX_LINES :: 12
DEBUG_SPHERE_LINES :: 3 * DEBUG_CIRCLE_LINES
DEBUG_CAPSULE_LINES :: 4 * DEBUG_CIRCLE_LINES + 4
// The largest finite value of a half float, which the colour target holds.
DEBUG_COLOR_MAX :: f32(65504)
DEBUG_TEXT_FONT :: Text_Font.AtkinsonHyperlegible
DEBUG_COLLIDER_COLOR :: [4]f32{0.1, 1, 0.3, 1}

#assert(DEBUG_BOX_LINES == 12 && DEBUG_SPHERE_LINES == 72 && DEBUG_CAPSULE_LINES == 100)

// from and to are clip positions in front of the near plane. The shader
// widens the line between them.
Debug_Line_Instance :: struct {
	from:  [4]f32,
	to:    [4]f32,
	color: [4]f32,
}

// The lines of one Frame. count includes the lines that the camera cannot
// see, so the limit cuts at the same line wherever the camera is.
@(private = "file")
Debug_Lines :: struct {
	view_proj: Mat4,
	lines:     [dynamic]Debug_Line_Instance,
	count:     int,
	dropped:   bool,
}

// The lines to submit, those that test depth first. colliders are at their
// world Poses. A Scene with no debug lines allocates nothing.
debug_lines_frame :: proc(fr: ^Frame_Render, debug: Debug, colliders: []Collider, view_proj: Mat4) -> (lines: []Debug_Line_Instance, tested: int) {
	scene_lines := debug.lines.elements[:debug.lines.length]
	if len(scene_lines) == 0 && len(colliders) == 0 {
		return
	}
	d := Debug_Lines {
		view_proj = view_proj,
		lines     = make([dynamic]Debug_Line_Instance, 0, min(len(scene_lines) + DEBUG_BOX_LINES * len(colliders), DEBUG_LINE_LIMIT), context.temp_allocator),
	}
	kept := scene_lines[:min(len(scene_lines), DEBUG_LINE_LIMIT)]
	d.dropped = len(kept) < len(scene_lines)
	for depth in ([2]Debug_Line_Depth{.Tested, .OnTop}) {
		for line in kept {
			if line.depth == depth {
				debug_line_push(&d, vec3_array(line.from), vec3_array(line.to), {line.color.r, line.color.g, line.color.b, line.color.a})
			}
		}
		if depth == .Tested {
			tested = len(d.lines)
		}
	}
	for collider in colliders {
		if d.dropped {
			break
		}
		debug_collider_push(&d, collider)
	}
	if d.dropped && !fr.debug_logged {
		fr.debug_logged = true
		system.eprintfln("a Scene has more than %v debug lines; the host draws the first ones", DEBUG_LINE_LIMIT)
	}
	return d.lines[:], tested
}

@(private = "file")
debug_line_push :: proc(d: ^Debug_Lines, from, to: [3]f32, color: [4]f32) {
	if d.count == DEBUG_LINE_LIMIT {
		d.dropped = true
		return
	}
	d.count += 1
	a := d.view_proj * [4]f32{from.x, from.y, from.z, 1}
	b := d.view_proj * [4]f32{to.x, to.y, to.z, 1}
	a.z *= DEBUG_LINE_DEPTH_SCALE
	b.z *= DEBUG_LINE_DEPTH_SCALE
	// x - x is 0 only for a finite x.
	if a - a != 0 || b - b != 0 || color - color != 0 {
		return
	}
	// The near plane is where reversed depth reaches w.
	room_a, room_b := a.w - a.z, b.w - b.z
	if room_a < 0 && room_b < 0 {
		return
	}
	if room_a < 0 {
		a = linalg.lerp(a, b, room_a / (room_a - room_b))
	} else if room_b < 0 {
		b = linalg.lerp(b, a, room_b / (room_b - room_a))
	}
	// Rounding can leave a cut end just past the near plane.
	a.z, b.z = min(a.z, a.w), min(b.z, b.w)
	c := linalg.clamp(color, 0, DEBUG_COLOR_MAX)
	c.a = min(c.a, 1)
	append(&d.lines, Debug_Line_Instance{from = a, to = b, color = c})
}

@(private = "file")
debug_collider_push :: proc(d: ^Debug_Lines, collider: Collider) {
	centre := vec3_array(collider.pos)
	turn := linalg.matrix3_from_quaternion(quat_of(collider.rot))
	x, y, z := turn[0], turn[1], turn[2]
	switch collider.shape.tag {
	case .Box:
		half := collider.shape.payload.box
		axes := [3][3]f32{x * half.x, y * half.y, z * half.z}
		for axis, i in axes {
			u, v := axes[(i + 1) % 3], axes[(i + 2) % 3]
			for side in ([4][2]f32{{-1, -1}, {-1, 1}, {1, -1}, {1, 1}}) {
				middle := centre + u * side.x + v * side.y
				debug_line_push(d, middle - axis, middle + axis, DEBUG_COLLIDER_COLOR)
			}
		}
	case .Sphere:
		r := collider.shape.payload.sphere
		debug_arc_push(d, centre, x * r, y * r, DEBUG_CIRCLE_LINES)
		debug_arc_push(d, centre, y * r, z * r, DEBUG_CIRCLE_LINES)
		debug_arc_push(d, centre, z * r, x * r, DEBUG_CIRCLE_LINES)
	case .Capsule:
		capsule := collider.shape.payload.capsule
		r, half := capsule.radius, y * capsule.half_height
		for side in ([2]f32{-1, 1}) {
			end := centre + half * side
			debug_arc_push(d, end, x * r, z * r, DEBUG_CIRCLE_LINES)
			debug_arc_push(d, end, x * r, y * r * side, DEBUG_CIRCLE_LINES / 2)
			debug_arc_push(d, end, z * r, y * r * side, DEBUG_CIRCLE_LINES / 2)
		}
		for out in ([4][3]f32{x * r, -x * r, z * r, -z * r}) {
			debug_line_push(d, centre - half + out, centre + half + out, DEBUG_COLLIDER_COLOR)
		}
	}
}

// Starts at centre + u and turns through v. DEBUG_CIRCLE_LINES lines close
// the circle, and half of them make a half circle.
@(private = "file")
debug_arc_push :: proc(d: ^Debug_Lines, centre, u, v: [3]f32, lines: int) {
	from := centre + u
	for i in 1 ..= lines {
		sin, cos := math.sincos(math.TAU * f32(i) / DEBUG_CIRCLE_LINES)
		to := centre + u * cos + v * sin
		debug_line_push(d, from, to, DEBUG_COLLIDER_COLOR)
		from = to
	}
}

// Runs after ui_frame and adds the texts to its quads. The UI keeps its
// quads at the capacity, and the texts move to the front, so the UI draws
// over them.
debug_text_frame :: proc(ui: ^Ui, texts: []Debug_Text, view_proj: Mat4, window: Ui_Window) -> []Ui_Quad {
	ui_count := ui.quad_count
	clear(&ui.clips)
	for &text in texts {
		// Written this way round so a NaN size drops too.
		if !(text.size > 0) {
			continue
		}
		clip := view_proj * [4]f32{text.pos.x, text.pos.y, text.pos.z, 1}
		if !(clip.w >= clip.z && clip.w > 0) {
			continue
		}
		str := roc_str_string(&text.str)
		font_size := ui_px(text.size, window.dpi)
		size := font_measure(DEBUG_TEXT_FONT, str, f32(font_size))
		centre := ([2]f32{clip.x, -clip.y} / clip.w + 1) / 2 * window.size
		at := centre - size / 2
		if !(at.x < window.size.x && at.y < window.size.y && at.x + size.x > 0 && at.y + size.y > 0) {
			continue
		}
		ui_push_text(ui, {at.x, at.y, size.x, size.y}, {
			stringContents = {length = i32(len(str)), chars = raw_data(str)},
			textColor      = ui_color(text.color),
			fontId         = u16(DEBUG_TEXT_FONT),
			fontSize       = font_size,
		})
	}
	quads := ui.quads[:ui.quad_count]
	if ui_count > 0 && ui_count < len(quads) {
		slice.rotate_left(quads, ui_count)
	}
	return quads
}
