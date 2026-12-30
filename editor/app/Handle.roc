import FreeCamera
import Nodes
import PropertiesCard
import ScenePane
import cam.Camera
import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Input
import pf.Key
import pf.MouseButton
import pf.Vocabulary exposing [DebugLine]
import ui.Ui

## The arrows, rings and boxes over the selected node that move, turn and scale it
## with the left button. They keep their size on screen and draw on top of the Scene.
##
## A drag goes from the values of the node at the press to the place of the pointer
## now, so a step that the host drops changes nothing, and a turn back ends where it
## started.
Handle :: { over : [NoPart, Over(Part)], drag : [NoDrag, Drag(Dragging), Spent] }.{

	## Where a Handle sits, and what a turn and a scale go around: the middle of what
	## the node draws, or its own place.
	Origin : [Center, Pivot]

	## What a Handle is on. `grid` is the step of a snapped move, in the space of the
	## parent, as the guide of the Placement shows it.
	Target : { prefab : Editor.Prefab, node : Editor.Node, facts : Nodes.Facts, mode : PropertiesCard.Mode, axes : ScenePane.Axes, origin : Origin, grid : F32 }

	On : [Nothing, On(Target)]

	## The camera that drew the Scene under the pointer, and the size of its window.
	Lens : { camera : Camera.View, window : FreeCamera.Window }

	none : Handle
	none = { over: NoPart, drag: NoDrag }

	## Reads the left button of one step and gives the edits of a drag. `seen` is the
	## target in the last view, which the person aims at. `target` has the number
	## that the press can have applied. `is_free` is false while the pointer is for a
	## Panel or for the camera.
	##
	## Escape puts the values from before the drag back. A drag also ends if its node
	## is not the target any more.
	update : Handle, { input : Vocabulary.Input, lens : Lens, seen : On, target : On, is_free : Bool } -> { handle : Handle, commands : List(Editor.Command) }
	update = |handle, { input, lens, seen, target, is_free }| {
		{ x, y, held, .. } = input.pointer
		pointer = { x, y }
		under = |on| match on {
			On(shown) if is_free => part_at(shown, { lens, pointer })
			_ => Err(NoPart)
		}
		still = |next| { handle: next, commands: [] }
		if MouseButton.pressed(input, Left) {
			return match (under(seen), target) {
				(Ok(part), On(now)) => match grab(now, { part, lens, pointer }) {
					Ok(dragging) => still({ over: Over(part), drag: Drag(dragging) })
					Err(NoGrip) => still(Handle.none)
				}
				_ => still(Handle.none)
			}
		}
		match (handle.drag, target) {
			(Drag(dragging), On({ node, .. })) if is_down(input) and node.path == dragging.start.path => if Key.pressed(input, Escape) {
				{ handle: { over: NoPart, drag: Spent }, commands: edits(node, values_of(dragging.start)) }
			} else {
				is_snapped = [LeftControl, RightControl, LeftSuper, RightSuper].any(|key| Key.held(input, key))
				{
					handle,
					commands: match dragged(dragging, { lens, pointer, is_snapped }) {
						Ok(values) => edits(node, values)
						Err(NoGrip) => []
					},
				}
			}
			(Drag(_), _) | (Spent, _) if is_down(input) => still({ over: NoPart, drag: Spent })
			_ => {
				is_busy = !held.is_empty()
				still({ over: if (is_busy) NoPart else under(seen).map_ok(|part| Over(part)) ?? NoPart, drag: NoDrag })
			}
		}
	}

	## True if the drag of the step before goes on in this one, so the pointer, the
	## camera and the keys are for it.
	is_held : Handle, Vocabulary.Input -> Bool
	is_held = |handle, input| handle.drag != NoDrag and is_down(input) and !MouseButton.pressed(input, Left)

	## True from the press on a Handle to the release, also in the step of a tap and
	## after Escape. That press and that release are not for a node.
	is_dragging : Handle -> Bool
	is_dragging = |handle| handle.drag != NoDrag

	## The lines for `Scene.debug`. The part under the pointer has the colour of a text.
	view : Handle, { target : On, lens : Lens, theme : Editor.Theme } -> List(DebugLine)
	view = |handle, { target, lens, theme }| match target {
		Nothing => []
		On(shown) => match frame_of(shown, lens) {
			Err(Behind) => []
			Ok(frame) => {
				stretch = match handle.drag {
					Drag({ start, .. }) if start.path == shown.node.path => ratio(shown.node.scale, start.scale)
					_ => Vec3.one
				}
				parts(shown.mode, frame).join_map(
					|part| {
						color = if (handle.over == Over(part)) theme.ui.text else color_of(part, theme)
						lines_of(part, { frame, mode: shown.mode, stretch }).map(
							|{ from, to, alpha }| { from, to, color: { ..ScenePane.in_scene(color), a: alpha }, depth: OnTop },
						)
					},
				)
			}
		}
	}

	## Two Handles are equal when their states are equal.
	is_eq : _
}

Axis : [X, Y, Z]

# `Along` is an arrow of Move and a box of Scale. `Across` is the square of the two
# axes that are not its axis, and `Around` is a ring. `Even` is the box in the middle.
Part : [Along(Axis), Across(Axis), Around(Axis), Even]

Ray : { origin : Vec3.Vec3, dir : Vec3.Vec3 }

# `size` is the length of an arrow in the Scene, and `pixel` the length of one pixel
# there. `to_eye` goes from the Handle to the camera.
Frame : { at : Vec3.Vec3, rot : Quat.Quat, size : F32, pixel : F32, to_eye : Vec3.Vec3 }

# What the pointer holds. A ring that the camera sees from its side has no angle under
# the pointer, so the pointer pulls it along the line where it took it.
Grip : [
	Line({ at : Vec3.Vec3, dir : Vec3.Vec3, from : F32 }),
	Plane({ normal : Vec3.Vec3, from : Vec3.Vec3 }),
	Screen(ScenePane.At),
]

# `start` is the node at the press, `outer` the Pose of its parent and `center` the
# place of the Handle in the space of the node.
Dragging : { part : Part, mode : PropertiesCard.Mode, grip : Grip, frame : Frame, start : Editor.Node, outer : Editor.Pose, center : Vec3.Vec3, grid : F32 }

# Pixels.
arrow_length : F32
arrow_length = 90.0

ring_radius : F32
ring_radius = 80.0

# An arrow leaves the middle free for the box there and for the mark of a Light.
arrow_start : F32
arrow_start = 14.0

square_start : F32
square_start = 26.0

square_end : F32
square_end = 44.0

box_half : F32
box_half = 6.0

near_enough : F32
near_enough = 7.0

# An arrow within 10 degrees of the view, and a square from its side, are too short to aim at.
end_on : F32
end_on = 0.985

side_on : F32
side_on = 0.17

ring_segments : U64
ring_segments = 48

# Of the camera's far plane. A pointer near the horizon must not throw a node away.
farthest : F32
farthest = 5000.0

turn_step : F32
turn_step = pi / 12.0

scale_step : F32
scale_step = 0.1

least_scale : F32
least_scale = 0.01

pi : F32
pi = 3.1415927

# The step of the release still belongs to the drag.
is_down : Vocabulary.Input -> Bool
is_down = |input| MouseButton.held(input, Left) or MouseButton.released(input, Left)

parts : PropertiesCard.Mode, Frame -> List(Part)
parts = |mode, frame| {
	each = [X, Y, Z]
	facing = |axis| Vec3.dot(dir_of(frame, axis), frame.to_eye).abs()
	arrows = each.keep_if(|axis| facing(axis) < end_on).map(|axis| Along(axis))
	match mode {
		Select => []
		Move => arrows.concat(each.keep_if(|axis| facing(axis) > side_on).map(|axis| Across(axis)))
		Rotate => each.map(|axis| Around(axis))
		Scale => arrows.append(Even)
	}
}

unit_of : Axis -> Vec3.Vec3
unit_of = |axis| match axis {
	X => { x: 1.0, y: 0.0, z: 0.0 }
	Y => { x: 0.0, y: 1.0, z: 0.0 }
	Z => { x: 0.0, y: 0.0, z: 1.0 }
}

on_axis : Axis, F32 -> Vec3.Vec3
on_axis = |axis, value| match axis {
	X => { ..Vec3.one, x: value }
	Y => { ..Vec3.one, y: value }
	Z => { ..Vec3.one, z: value }
}

others_of : Axis -> { a : Axis, b : Axis }
others_of = |axis| match axis {
	X => { a: Y, b: Z }
	Y => { a: Z, b: X }
	Z => { a: X, b: Y }
}

dir_of : Frame, Axis -> Vec3.Vec3
dir_of = |{ rot, .. }, axis| Quat.rotate(unit_of(axis), rot)

color_of : Part, Editor.Theme -> Ui.Rgba
color_of = |part, { axes, guide, .. }| match part {
	Along(X) | Across(X) | Around(X) => axes.x
	Along(Y) | Across(Y) | Around(Y) => axes.y
	Along(Z) | Across(Z) | Around(Z) => axes.z
	Even => guide
}

frame_of : Handle.Target, Handle.Lens -> Try(Frame, [Behind])
frame_of = |{ prefab, node, facts, axes, origin, mode, .. }, { camera, window }| {
	pose = Nodes.world(prefab, node.path)
	at = Nodes.out(pose, center_of(facts, origin))
	_ = Camera.project(camera, window, at)?
	pixel = FreeCamera.pixel_at(camera, { window, point: at })
	Ok({
		at,
		# A scale along other axes than those of the node would be a shear.
		rot: if (axes == Local or mode == Scale) pose.rot else Quat.identity,
		size: arrow_length * pixel,
		pixel,
		to_eye: Vec3.normalize(Vec3.sub(camera.eye, at)),
	})
}

center_of : Nodes.Facts, Handle.Origin -> Vec3.Vec3
center_of = |{ center, .. }, origin| if (origin == Center) center else Vec3.zero

# The part of the Handle under the pointer, which is the nearest one on screen. A
# square gives way to an arrow in front of it.
part_at : Handle.Target, { lens : Handle.Lens, pointer : ScenePane.At } -> Try(Part, [NoPart])
part_at = |target, { lens: { camera, window } as lens, pointer }| {
	frame = frame_of(target, lens) ? |_| NoPart
	projector = Camera.projector_for(camera, window) ? |_| NoPart
	place = |point| Camera.project_with(projector, point)
	far = |{ from, to }| match (place(from), place(to)) {
		(Ok(a), Ok(b)) => to_line(pointer, (a, b))
		_ => near_enough + 1.0
	}
	nearest = parts(target.mode, frame).fold(
		{ part: Err(NoPart), far: near_enough },
		|best, part| {
			away = match part {
				Along(axis) => far(shaft(frame, { axis, stretch: 1.0 }))
				Around(axis) => ring(frame, axis).map(far).fold(near_enough + 1.0, F32.min)
				Across(axis) => if (is_inside(corners(frame, axis).keep_oks(place), pointer)) near_enough - 3.0 else near_enough + 1.0
				Even => match place(frame.at) {
					Ok(at) if (at.x - pointer.x).abs() <= box_half + 2.0 and (at.y - pointer.y).abs() <= box_half + 2.0 => 0.0
					_ => near_enough + 1.0
				}
			}
			if (away <= best.far) { part: Ok(part), far: away } else best
		},
	)
	nearest.part
}

# The distance in pixels from a point to the line between two others.
to_line : ScenePane.At, (ScenePane.At, ScenePane.At) -> F32
to_line = |point, (a, b)| {
	along = { x: b.x - a.x, y: b.y - a.y }
	length = along.x * along.x + along.y * along.y
	part = if (length == 0.0) 0.0 else (((point.x - a.x) * along.x + (point.y - a.y) * along.y) / length).max(0.0).min(1.0)
	(x, y) = (a.x + along.x * part - point.x, a.y + along.y * part - point.y)
	(x * x + y * y).sqrt()
}

# True for a point on the same side of each edge.
is_inside : List(ScenePane.At), ScenePane.At -> Bool
is_inside = |around, { x, y }| {
	sides = around.map_with_index(
		|a, index| {
			b = around.get((index + 1) % around.len()) ?? a
			(b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)
		},
	)
	around.len() == 4 and (sides.all(|side| side >= 0.0) or sides.all(|side| side <= 0.0))
}

grab : Handle.Target, { part : Part, lens : Handle.Lens, pointer : ScenePane.At } -> Try(Dragging, [NoGrip])
grab = |target, { part, lens: { camera, window } as lens, pointer }| {
	{ prefab, node, facts, mode, origin, grid, .. } = target
	frame = frame_of(target, lens) ? |_| NoGrip
	ray = Camera.unproject(camera, window, pointer) ? |_| NoGrip
	grip = match part {
		Even => Screen(pointer)
		Along(axis) => on_line(ray, { at: frame.at, dir: dir_of(frame, axis) })?
		Across(axis) => on_plane(ray, { at: frame.at, normal: dir_of(frame, axis) })?
		Around(axis) => {
			normal = dir_of(frame, axis)
			if Vec3.dot(normal, frame.to_eye).abs() > 0.25 {
				on_plane(ray, { at: frame.at, normal })?
			} else {
				held = nearest_on_ring(frame, { axis, lens, pointer })?
				on_line(ray, { at: held, dir: Vec3.normalize(Vec3.cross(normal, Vec3.sub(held, frame.at))) })?
			}
		}
	}
	Ok({ part, mode, grip, frame, start: node, outer: Nodes.world(prefab, node.path.drop_last(1)), center: center_of(facts, origin), grid })
}

nearest_on_ring : Frame, { axis : Axis, lens : Handle.Lens, pointer : ScenePane.At } -> Try(Vec3.Vec3, [NoGrip])
nearest_on_ring = |frame, { axis, lens: { camera, window }, pointer }| {
	nearest = ring(frame, axis).fold(
		{ point: Err(NoGrip), far: farthest },
		|best, { from, .. }| match Camera.project(camera, window, from) {
			Ok(at) => {
				far = to_line(pointer, (at, at))
				if (far < best.far) { point: Ok(from), far } else best
			}
			Err(Behind) => best
		},
	)
	nearest.point
}

# Where the ray passes a line, as a length from its start.
along_line : Ray, { at : Vec3.Vec3, dir : Vec3.Vec3 } -> Try(F32, [NoGrip])
along_line = |ray, { at, dir }| {
	way = Vec3.sub(at, ray.origin)
	lean = Vec3.dot(dir, ray.dir)
	apart = 1.0 - lean * lean
	if apart < 0.00001 {
		return Err(NoGrip)
	}
	length = (lean * Vec3.dot(ray.dir, way) - Vec3.dot(dir, way)) / apart
	depth = Vec3.dot(ray.dir, way) + length * lean
	if (depth > 0.0 and depth < farthest) Ok(length) else Err(NoGrip)
}

on_line : Ray, { at : Vec3.Vec3, dir : Vec3.Vec3 } -> Try(Grip, [NoGrip])
on_line = |ray, { at, dir } as line| along_line(ray, line).map_ok(|from| Line({ at, dir, from }))

point_on_plane : Ray, { at : Vec3.Vec3, normal : Vec3.Vec3 } -> Try(Vec3.Vec3, [NoGrip])
point_on_plane = |ray, { at, normal }| {
	lean = Vec3.dot(normal, ray.dir)
	if lean.abs() < 0.0001 {
		return Err(NoGrip)
	}
	depth = Vec3.dot(normal, Vec3.sub(at, ray.origin)) / lean
	if (depth > 0.0 and depth < farthest) Ok(Vec3.add(ray.origin, Vec3.scale(ray.dir, depth))) else Err(NoGrip)
}

on_plane : Ray, { at : Vec3.Vec3, normal : Vec3.Vec3 } -> Try(Grip, [NoGrip])
on_plane = |ray, { normal, .. } as plane| point_on_plane(ray, plane).map_ok(|from| Plane({ normal, from }))

# The values of the node with the pointer there. They stay as they are while the
# pointer is past the horizon.
dragged : Dragging, { lens : Handle.Lens, pointer : ScenePane.At, is_snapped : Bool } -> Try(Editor.Pose, [NoGrip])
dragged = |{ part, mode, grip, frame, start, .. } as dragging, { lens: { camera, window }, pointer, is_snapped }| {
	ray = Camera.unproject(camera, window, pointer) ? |_| NoGrip
	step_of = |value, step| if (is_snapped) nearest_step(value, step) else value
	match (part, grip) {
		(Along(axis), Line({ at, dir, from })) => {
			by = along_line(ray, { at, dir })? - from
			if mode == Move {
				Ok({ ..values_of(start), pos: Vec3.add(start.pos, shift(dragging, { dir, by, is_snapped })) })
			} else {
				Ok(scaled(dragging, on_axis(axis, factor(by / frame.size, is_snapped))))
			}
		}
		(Across(axis), Plane({ normal, from })) => {
			way = Vec3.sub(point_on_plane(ray, { at: from, normal })?, from)
			{ a, b } = others_of(axis)
			moves = [a, b].map(
				|other| {
					dir = dir_of(frame, other)
					shift(dragging, { dir, by: Vec3.dot(way, dir), is_snapped })
				},
			)
			Ok({ ..values_of(start), pos: moves.fold(start.pos, Vec3.add) })
		}
		(Around(_), Plane({ normal, from })) => {
			first = Vec3.sub(from, frame.at)
			now = Vec3.sub(point_on_plane(ray, { at: from, normal })?, frame.at)
			angle = F32.atan2({ x: Vec3.dot(first, now), y: Vec3.dot(normal, Vec3.cross(first, now)) })
			Ok(turned(dragging, { axis: normal, angle: step_of(angle, turn_step) }))
		}
		(Around(axis), Line({ at, dir, from })) => {
			by = along_line(ray, { at, dir })? - from
			Ok(turned(dragging, { axis: dir_of(frame, axis), angle: step_of(by / (ring_radius * frame.pixel), turn_step) }))
		}
		(Even, Screen(from)) => {
			by = ((pointer.x - from.x) - (pointer.y - from.y)) / arrow_length
			Ok(scaled(dragging, Vec3.scale(Vec3.one, factor(by, is_snapped))))
		}
		_ => Err(NoGrip)
	}
}

nearest_step : F32, F32 -> F32
nearest_step = |value, step| (value / step + 0.5).div_floor_by(1.0) * step

factor : F32, Bool -> F32
factor = |by, is_snapped| if (is_snapped) nearest_step(1.0 + by, scale_step).max(scale_step) else (1.0 + by).max(least_scale)

# A length in the Scene to the numbers of the parent, where the grid is.
shift : Dragging, { dir : Vec3.Vec3, by : F32, is_snapped : Bool } -> Vec3.Vec3
shift = |{ outer, grid, .. }, { dir, by, is_snapped }| {
	local = Nodes.into({ ..outer, pos: Vec3.zero }, dir)
	length = Vec3.length(local)
	moved = by * length
	if (length == 0.0) Vec3.zero else Vec3.scale(local, (if (is_snapped) nearest_step(moved, grid) else moved) / length)
}

turned : Dragging, { axis : Vec3.Vec3, angle : F32 } -> Editor.Pose
turned = |{ start, outer, .. } as dragging, { axis, angle }| if angle == 0.0 {
	values_of(start)
} else {
	turn = Quat.mul(Quat.conjugate(outer.rot), Quat.mul(Quat.from_axis_angle(axis, angle), outer.rot))
	in_place(dragging, { ..values_of(start), rot: Quat.normalize(Quat.mul(turn, start.rot)) })
}

scaled : Dragging, Vec3.Vec3 -> Editor.Pose
scaled = |{ start, .. } as dragging, by| if (by == Vec3.one) values_of(start) else in_place(dragging, { ..values_of(start), scale: Vec3.mul(start.scale, by) })

# Moves the node so that the place of the Handle stays where it is.
in_place : Dragging, Editor.Pose -> Editor.Pose
in_place = |{ frame, outer, center, .. }, values| if center == Vec3.zero {
	values
} else {
	pose = Nodes.within(outer, values)
	pos = Nodes.into(outer, Vec3.sub(frame.at, Nodes.out({ ..pose, pos: Vec3.zero }, center)))
	{ ..values, pos }
}

values_of : Editor.Node -> Editor.Pose
values_of = |{ pos, rot, scale, .. }| { pos, rot, scale }

edits : Editor.Node, Editor.Pose -> List(Editor.Command)
edits = |{ path, .. } as node, { pos, rot, scale }| List.join([
	if (pos == node.pos) [] else [SetPosition(path, pos)],
	if (rot == node.rot) [] else [SetRotation(path, rot)],
	if (scale == node.scale) [] else [SetScale(path, scale)],
])

ratio : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
ratio = |now, first| {
	part = |a, b| if (b == 0.0) 1.0 else a / b
	{ x: part(now.x, first.x), y: part(now.y, first.y), z: part(now.z, first.z) }
}

Edge : { from : Vec3.Vec3, to : Vec3.Vec3 }

shaft : Frame, { axis : Axis, stretch : F32 } -> Edge
shaft = |{ at, size, pixel, .. } as frame, { axis, stretch }| {
	dir = dir_of(frame, axis)
	{ from: Vec3.add(at, Vec3.scale(dir, arrow_start * pixel)), to: Vec3.add(at, Vec3.scale(dir, size * stretch)) }
}

corners : Frame, Axis -> List(Vec3.Vec3)
corners = |{ at, pixel, .. } as frame, axis| {
	{ a, b } = others_of(axis)
	point = |along_a, along_b| Vec3.add(at, Vec3.add(Vec3.scale(dir_of(frame, a), along_a * pixel), Vec3.scale(dir_of(frame, b), along_b * pixel)))
	[point(square_start, square_start), point(square_end, square_start), point(square_end, square_end), point(square_start, square_end)]
}

# The half of the ring in front of the Handle. A ring that faces the camera is whole.
ring : Frame, Axis -> List(Edge)
ring = |{ at, pixel, to_eye, .. } as frame, axis| {
	{ a, b } = others_of(axis)
	out = |index| {
		angle = index.to_f32() * 2.0 * pi / ring_segments.to_f32()
		Vec3.add(Vec3.scale(dir_of(frame, a), angle.cos()), Vec3.scale(dir_of(frame, b), angle.sin()))
	}
	place = |way| Vec3.add(at, Vec3.scale(way, ring_radius * pixel))
	(0.U64).until(ring_segments).fold(
		[],
		|edges, index| {
			(from, to) = (out(index), out(index + 1))
			if (Vec3.dot(Vec3.add(from, to), to_eye) >= -0.2) edges.append({ from: place(from), to: place(to) }) else edges
		},
	)
}

Line : { from : Vec3.Vec3, to : Vec3.Vec3, alpha : F32 }

solid : Edge -> Line
solid = |{ from, to }| { from, to, alpha: 1.0 }

shifted : Edge, Vec3.Vec3 -> Edge
shifted = |{ from, to }, way| { from: Vec3.add(from, way), to: Vec3.add(to, way) }

# A debug line is 1.5 pixels wide, so lines side by side make a wider one and a full shape.
thick : Edge, Frame -> List(Line)
thick = |edge, { pixel, to_eye, .. }| {
	side = Vec3.scale(Vec3.normalize(Vec3.cross(Vec3.sub(edge.to, edge.from), to_eye)), 0.6 * pixel)
	[solid(shifted(edge, side)), solid(shifted(edge, Vec3.neg(side)))]
}

# A square that faces the camera.
block : Vec3.Vec3, Frame -> List(Line)
block = |middle, { pixel, to_eye, .. }| {
	right = Vec3.normalize(Vec3.cross(Camera.world_up, to_eye))
	up = Vec3.scale(Vec3.cross(to_eye, right), box_half * pixel)
	edge = { from: Vec3.sub(middle, up), to: Vec3.add(middle, up) }
	List.from_iter((0.U64).to(8)).map(|index| solid(shifted(edge, Vec3.scale(right, (index.to_f32() / 4.0 - 1.0) * (box_half - 0.75) * pixel))))
}

lines_of : Part, { frame : Frame, mode : PropertiesCard.Mode, stretch : Vec3.Vec3 } -> List(Line)
lines_of = |part, { frame, mode, stretch }| {
	{ at, pixel, to_eye, .. } = frame
	match part {
		Even => block(at, frame)
		Around(axis) => ring(frame, axis).join_map(|edge| thick(edge, frame))
		Along(axis) => {
			by = match axis {
				_ if mode == Move => 1.0
				X => stretch.x
				Y => stretch.y
				Z => stretch.z
			}
			{ from, to } = shaft(frame, { axis, stretch: by })
			if mode == Scale {
				thick({ from, to }, frame).concat(block(to, frame))
			} else {
				dir = dir_of(frame, axis)
				neck = Vec3.sub(to, Vec3.scale(dir, 16.0 * pixel))
				side = Vec3.normalize(Vec3.cross(dir, to_eye))
				head = List.from_iter((0.U64).to(10)).map(|index| solid({ from: Vec3.add(neck, Vec3.scale(side, (index.to_f32() - 5.0) * 1.1 * pixel)), to }))
				thick({ from, to: neck }, frame).concat(head)
			}
		}
		Across(axis) => {
			points = corners(frame, axis)
			border = points.map_with_index(|from, index| solid({ from, to: points.get((index + 1) % points.len()) ?? from }))
			{ b, .. } = others_of(axis)
			match points {
				[first, second, ..] => border.concat(
					List.from_iter((1.U64).to(11)).map(
						|index| {
							{ from, to } = shifted({ from: first, to: second }, Vec3.scale(dir_of(frame, b), index.to_f32() * 1.5 * pixel))
							{ from, to, alpha: 0.35 }
						},
					),
				)
				_ => border
			}
		}
	}
}

window : FreeCamera.Window
window = { width: 1440.0, height: 900.0 }

# It looks down at the middle of the house from the front and the right.
lens : Handle.Lens
lens = { camera: Camera.look_at({ x: 18.0, y: 12.0, z: 20.0 }, { x: 8.0, y: 1.0, z: 3.0 }), window }

# A house that draws from its own place to x 4 and z 6, and is 2 high.
house : Editor.Node
house = { path: [1], name: "House", tags: [], properties: [], kind: Group, pos: { x: 6.0, y: 0.0, z: 0.0 }, rot: Quat.identity, scale: Vec3.one }

facts : Nodes.Facts
facts = { path: [1], source: NoSource, draws: 1, box: NoBox, center: { x: 2.0, y: 1.0, z: 3.0 }, reach: 4.0 }

on : PropertiesCard.Mode -> Handle.Target
on = |mode| { prefab: { name: "prefab/yard", nodes: [house] }, node: house, facts, mode, axes: Local, origin: Center, grid: 0.5 }

# The target after the edits of a step.
after : Handle.Target, List(Editor.Command) -> Handle.Target
after = |target, commands| {
	node = commands.fold(
		target.node,
		|now, command| match command {
			SetPosition(_, pos) => { ..now, pos }
			SetRotation(_, rot) => { ..now, rot }
			SetScale(_, scale) => { ..now, scale }
			_ => now
		},
	)
	{ ..target, node, prefab: { ..target.prefab, nodes: target.prefab.nodes.map(|each| if (each.path == node.path) node else each) } }
}

seen_at : Handle.Lens, Vec3.Vec3 -> ScenePane.At
seen_at = |{ camera, window: size }, point| Camera.project(camera, size, point) ?? { x: -1.0, y: -1.0 }

idle : Vocabulary.Input
idle = { ..Input.empty, window }

pointer_at : ScenePane.At, { held : List(U8), pressed : List(U8), released : List(U8) } -> Vocabulary.Input
pointer_at = |{ x, y }, { held, pressed, released }| { ..idle, pointer: { ..idle.pointer, inside: True, x, y, held, pressed, released } }

down : ScenePane.At -> Vocabulary.Input
down = |at| pointer_at(at, { held: [0], pressed: [0], released: [] })

hold : ScenePane.At -> Vocabulary.Input
hold = |at| pointer_at(at, { held: [0], pressed: [], released: [] })

let_go : ScenePane.At -> Vocabulary.Input
let_go = |at| pointer_at(at, { held: [], pressed: [], released: [0] })

keyed : Vocabulary.Input, Key -> Vocabulary.Input
keyed = |input, key| { ..input, held: [Key.code(key)], pressed: [Key.code(key)] }

State : { handle : Handle, target : Handle.Target, edited : List(U64), lens : Handle.Lens }

start_on : Handle.Target -> State
start_on = |target| { handle: Handle.none, target, edited: [], lens }

send : State, Vocabulary.Input -> State
send = |state, input| {
	{ handle, commands } = state.handle.update({ input, lens: state.lens, seen: On(state.target), target: On(state.target), is_free: True })
	{ ..state, handle, target: after(state.target, commands), edited: state.edited.append(commands.len()) }
}

# Takes the Handle at one point of the Scene and lets it go at another.
drag : State, { from : Vec3.Vec3, to : Vec3.Vec3, keys : List(Key) } -> State
drag = |state, { from, to, keys }| {
	with_keys = |input| { ..input, held: keys.map(Key.code) }
	(first, last) = (seen_at(state.lens, from), seen_at(state.lens, to))
	half = { x: (first.x + last.x) / 2.0, y: (first.y + last.y) / 2.0 }
	[down(first), with_keys(hold(half)), with_keys(hold(last)), with_keys(let_go(last))].fold(state, send)
}

house_middle : Vec3.Vec3
house_middle = { x: 8.0, y: 1.0, z: 3.0 }

# The way from the middle of the house in arrows. An arrow has the length 1.
from_middle : Vec3.Vec3 -> Vec3.Vec3
from_middle = |way| Vec3.add(house_middle, Vec3.scale(way, arrow_length * FreeCamera.pixel_at(lens.camera, { window, point: house_middle })))

is_near : Vec3.Vec3, Vec3.Vec3 -> Bool
is_near = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.002

# Where the middle of what the house draws is now.
middle_of : Handle.Target -> Vec3.Vec3
middle_of = |{ prefab, node, .. }| Nodes.out(Nodes.world(prefab, node.path), facts.center)

## The arrow of an axis takes the node along that axis as far as the pointer goes. With Command or Ctrl it goes in steps of the grid.
expect {
	along = |tool_axis, by| {
		from = from_middle(Vec3.scale(tool_axis, 0.6))
		{ from, to: Vec3.add(from, Vec3.scale(tool_axis, by)) }
	}
	go = |axis, by, keys| {
		{ from, to } = along(axis, by)
		drag(start_on(on(Move)), { from, to, keys }).target.node.pos
	}
	moved = [go(unit_of(X), 2.3, []), go(unit_of(Y), 1.7, []), go(unit_of(Z), -2.2, [])]
	snapped = [go(unit_of(X), 2.3, [LeftControl]), go(unit_of(Y), 1.7, [LeftSuper]), go(unit_of(Z), -2.2, [RightControl])]
	wanted = [{ x: 8.3, y: 0.0, z: 0.0 }, { x: 6.0, y: 1.7, z: 0.0 }, { x: 6.0, y: 0.0, z: -2.2 }]
	moved.map2(wanted, is_near).all(|same| same) and snapped == [{ x: 8.5, y: 0.0, z: 0.0 }, { x: 6.0, y: 1.5, z: 0.0 }, { x: 6.0, y: 0.0, z: -2.0 }]
}

## The square of two axes takes the node along both, and each one snaps.
expect {
	from = from_middle({ x: 0.4, y: 0.0, z: 0.4 })
	to = Vec3.add(from, { x: 1.2, y: 0.0, z: -2.4 })
	free = drag(start_on(on(Move)), { from, to, keys: [] }).target.node.pos
	snapped = drag(start_on(on(Move)), { from, to, keys: [LeftControl] }).target.node.pos
	is_near(free, { x: 7.2, y: 0.0, z: -2.4 }) and snapped == { x: 7.0, y: 0.0, z: -2.5 }
}

on_ring_y : F32 -> Vec3.Vec3
on_ring_y = |degrees| {
	angle = degrees * pi / 180.0
	from_middle(Vec3.scale({ x: angle.sin(), y: 0.0, z: angle.cos() }, ring_radius / arrow_length))
}

## A ring turns the node by the angle that the pointer goes around it, on the spot: the middle stays and the place moves. With the pivot the place stays.
expect {
	turn = |target, keys| drag(start_on(target), { from: on_ring_y(20.0), to: on_ring_y(58.0), keys }).target
	by = |{ node, .. }, degrees| is_near(Quat.rotate(unit_of(Z), node.rot), Quat.rotate(unit_of(Z), Quat.from_yaw(degrees * pi / 180.0)))
	free = turn(on(Rotate), [])
	snapped = turn(on(Rotate), [LeftControl])
	# The ring of the pivot is around the place of the house.
	pivot_lens = { ..lens, camera: { ..lens.camera, eye: Vec3.add(lens.camera.eye, Vec3.sub(house.pos, house_middle)), target: house.pos } }
	at_pivot = |degrees| Vec3.add(on_ring_y(degrees), Vec3.sub(house.pos, house_middle))
	pivot = drag({ ..start_on({ ..on(Rotate), origin: Pivot }), lens: pivot_lens }, { from: at_pivot(20.0), to: at_pivot(58.0), keys: [LeftControl] }).target
	actual =
		\\Free: ${Str.inspect((by(free, 38.0), is_near(middle_of(free), house_middle), free.node.pos != house.pos))}
		\\Snapped: ${Str.inspect((by(snapped, 45.0), is_near(middle_of(snapped), house_middle)))}
		\\Pivot: ${Str.inspect((by(pivot, 45.0), pivot.node.pos == house.pos))}
	actual ==
		\\Free: (True, True, True)
		\\Snapped: (True, True)
		\\Pivot: (True, True)
}

## A box scales its axis and the one in the middle all three, around the middle of the house. A snap gives tenths, and the scale stays above zero.
expect {
	stretch = |axis, by, keys| {
		from = from_middle(Vec3.scale(axis, 0.9))
		drag(start_on(on(Scale)), { from, to: Vec3.add(from, Vec3.sub(from_middle(Vec3.scale(axis, by)), house_middle)), keys }).target
	}
	wide = stretch(unit_of(X), 0.53, [])
	wide_step = stretch(unit_of(X), 0.53, [LeftControl])
	flat = stretch(unit_of(Y), -3.0, [])
	at = seen_at(lens, house_middle)
	even = [down(at), hold({ x: at.x + 45.0, y: at.y }), let_go({ x: at.x + 45.0, y: at.y - 45.0 })].fold(start_on(on(Scale)), send).target
	kept = [wide, wide_step, flat, even].map(|target| is_near(middle_of(target), house_middle))
	near = |{ node: { scale, .. }, .. }, wanted| is_near(scale, wanted)
	actual =
		\\Sizes: ${Str.inspect([near(wide, { x: 1.53, y: 1.0, z: 1.0 }), near(wide_step, { x: 1.5, y: 1.0, z: 1.0 }), near(flat, { x: 1.0, y: 0.01, z: 1.0 }), near(even, { x: 2.0, y: 2.0, z: 2.0 })])}
		\\Same middle: ${Str.inspect(kept)}
	actual ==
		\\Sizes: [True, True, True, True]
		\\Same middle: [True, True, True, True]
}

## Escape gives back the exact values from before the drag. The rest of the drag then does nothing, and it still has the pointer until the button goes up.
expect {
	(from, to) = (seen_at(lens, on_ring_y(20.0)), seen_at(lens, on_ring_y(58.0)))
	held = [down(from), hold(to)].fold(start_on(on(Rotate)), send)
	cancelled = send(held, keyed(hold(to), Escape))
	moved_on = send(cancelled, hold(from))
	up = send(moved_on, let_go(from))
	actual =
		\\Turned: ${Str.inspect(held.target.node != house)}
		\\Back: ${Str.inspect([cancelled, moved_on, up].map(|state| state.target.node == house))}
		\\Drags: ${Str.inspect([held, cancelled, moved_on, up, send(up, idle)].map(|state| state.handle.is_dragging()))}
	actual ==
		\\Turned: True
		\\Back: [True, True, True]
		\\Drags: [True, True, True, True, False]
}

## A press beside the Handle, a tap on it and a pointer that does not move edit nothing. A tap is still for the Handle. A node that is not the target any more ends its drag.
expect {
	at = seen_at(lens, from_middle({ x: 0.6, y: 0.0, z: 0.0 }))
	beside = send(start_on(on(Move)), down({ x: at.x, y: at.y + 60.0 }))
	tap = send(start_on(on(Move)), pointer_at(at, { held: [], pressed: [0], released: [0] }))
	resting = [down(at), hold(at), let_go(at)].fold(start_on(on(Move)), send)
	begun = send(start_on(on(Move)), down(at))
	gone = begun.handle.update({ input: hold({ x: at.x + 50.0, y: at.y }), lens, seen: Nothing, target: Nothing, is_free: True })
	covered = Handle.none.update({ input: down(at), lens, seen: On(on(Move)), target: On(on(Move)), is_free: False }).handle
	actual =
		\\Drags: ${Str.inspect([beside, tap, begun].map(|state| state.handle.is_dragging()).append(covered.is_dragging()))}
		\\Edits: ${Str.inspect([beside, tap, resting].map(|state| state.edited.sum()).append(gone.commands.len()))}
		\\Gone: ${Str.inspect(gone.handle.is_dragging())}
	actual ==
		\\Drags: [False, True, True, False]
		\\Edits: [0, 0, 0, 0]
		\\Gone: True
}

## Local arrows follow a turned node and World ones the Prefab. In a turned and scaled Group the node still goes along with the pointer, and a snap is a step in the numbers of the Group.
expect {
	quarter = Quat.from_yaw(pi / 2.0)
	turned_house = { ..house, rot: quarter }
	target = { ..on(Move), prefab: { name: "prefab/yard", nodes: [turned_house] }, node: turned_house, origin: Pivot }
	lens_at = |point| { ..lens, camera: Camera.look_at(Vec3.add(point, { x: 10.0, y: 11.0, z: 17.0 }), point) }
	pull = |on_target, { at, way, keys }| {
		from = Vec3.add(at, Vec3.scale(way, 60.0 * FreeCamera.pixel_at(lens_at(at).camera, { window, point: at })))
		drag({ ..start_on(on_target), lens: lens_at(at) }, { from, to: Vec3.add(from, Vec3.scale(way, 2.2)), keys }).target
	}
	local = pull(target, { at: house.pos, way: { x: 0.0, y: 0.0, z: -1.0 }, keys: [] })
	world = pull({ ..target, axes: World }, { at: house.pos, way: { x: 1.0, y: 0.0, z: 0.0 }, keys: [] })
	yard = { ..house, path: [9], pos: { x: 1.0, y: 0.0, z: 2.0 }, rot: quarter, scale: { x: 2.0, y: 1.0, z: 4.0 } }
	shed = { ..house, path: [9, 1], pos: { x: 1.0, y: 0.0, z: 1.0 } }
	in_yard = { ..target, prefab: { name: "prefab/yard", nodes: [yard, shed] }, node: shed, facts: { ..facts, path: [9, 1] } }
	# The Group sends +z to +x and makes it 4 times as long.
	shed_at = { x: 5.0, y: 0.0, z: 0.0 }
	pulled = pull({ ..in_yard, axes: World }, { at: shed_at, way: { x: 1.0, y: 0.0, z: 0.0 }, keys: [] })
	stepped = pull({ ..in_yard, axes: World }, { at: shed_at, way: { x: 1.0, y: 0.0, z: 0.0 }, keys: [LeftControl] })
	actual =
		\\Local: ${Str.inspect(is_near(local.node.pos, { x: 6.0, y: 0.0, z: -2.2 }))}
		\\World: ${Str.inspect(is_near(world.node.pos, { x: 8.2, y: 0.0, z: 0.0 }))}
		\\In a Group: ${Str.inspect((is_near(Nodes.world(pulled.prefab, [9, 1]).pos, { x: 7.2, y: 0.0, z: 0.0 }), is_near(stepped.node.pos, { x: 1.0, y: 0.0, z: 1.5 })))}
	actual ==
		\\Local: True
		\\World: True
		\\In a Group: (True, True)
}

## A turn and an uneven scale of a node in a Group with an uneven scale also stay on the spot.
expect {
	yard = { ..house, path: [9], pos: { x: 1.0, y: 0.0, z: 2.0 }, rot: Quat.from_yaw(0.4), scale: { x: 2.0, y: 1.0, z: 0.5 } }
	shed = { ..house, path: [9, 1], pos: { x: 1.0, y: 0.0, z: 1.0 }, rot: Quat.from_yaw(0.9), scale: { x: 1.0, y: 1.5, z: 1.0 } }
	target = { ..on(Rotate), prefab: { name: "prefab/yard", nodes: [yard, shed] }, node: shed, facts: { ..facts, path: [9, 1] } }
	at = middle_of(target)
	lens_here = { ..lens, camera: Camera.look_at(Vec3.add(at, { x: 10.0, y: 11.0, z: 17.0 }), at) }
	unit = arrow_length * FreeCamera.pixel_at(lens_here.camera, { window, point: at })
	on_ring : F32 -> Vec3.Vec3
	on_ring = |angle| Vec3.add(at, Vec3.scale({ x: angle.sin(), y: 0.0, z: angle.cos() }, ring_radius / arrow_length * unit))
	turned_shed = drag({ ..start_on(target), lens: lens_here }, { from: on_ring(0.3), to: on_ring(1.2), keys: [] }).target
	way = Quat.rotate(unit_of(X), Nodes.world(target.prefab, [9, 1]).rot)
	from = Vec3.add(at, Vec3.scale(way, 0.8 * unit))
	wide = drag({ ..start_on({ ..target, mode: Scale }), lens: lens_here }, { from, to: Vec3.add(from, Vec3.scale(way, unit)), keys: [] }).target
	is_near(middle_of(turned_shed), at) and turned_shed.node.rot != shed.rot and is_near(middle_of(wide), at) and is_near(wide.node.scale, { x: 2.0, y: 1.5, z: 1.0 })
}

## A Handle is as large on screen near the node as far from it, and it shows the part under the pointer.
expect {
	widths = [1.0, 12.0].map(
		|far| {
			here = { ..lens, camera: { ..lens.camera, eye: Vec3.add(house_middle, Vec3.scale({ x: 10.0, y: 11.0, z: 17.0 }, far)) } }
			points = Handle.none.view({ target: On(on(Move)), lens: here, theme: Editor.dark }).join_map(|{ from, to, .. }| [seen_at(here, from), seen_at(here, to)])
			points.map(|{ x, .. }| x).fold(0.0, F32.max) - points.map(|{ x, .. }| x).fold(10000.0, F32.min)
		},
	)
	over = send(start_on(on(Move)), pointer_at(seen_at(lens, from_middle({ x: 0.6, y: 0.0, z: 0.0 })), { held: [], pressed: [], released: [] })).handle
	marked = over.view({ target: On(on(Move)), lens, theme: Editor.dark }).keep_if(|line| line.color == ScenePane.in_scene(Editor.dark.ui.text))
	match widths {
		[near, distant] => (near - distant).abs() < 12.0 and near > 90.0 and !marked.is_empty() and marked.all(|{ from, .. }| Vec3.dot(Vec3.sub(from, house_middle), unit_of(X)) > 0.0)
		_ => False
	}
}
