import cam.Camera
import linalg.Vec3
import pf.Input
import pf.Key
import pf.MouseButton
import pf.Vocabulary

## A camera that the person looks, flies, orbits, pans and zooms with. It names no
## Prefab, so each Pane that draws a Scene can keep one.
##
## The pivot is the point that an orbit goes around. It is always in the middle of
## the Area, so a Pane that changes its size shows the same view.
FreeCamera :: { pivot : Vec3.Vec3, yaw : F32, pitch : F32, distance : F32, fov_y : F32, drag : [NoDrag, Drag(Dragging)] }.{

	Window : { width : F32, height : F32 }

	## The edges of the Pane in the window, in logical pixels. The Scene fills the
	## whole window behind it.
	Area : { window : Window, left : F32, top : F32, right : F32, bottom : F32 }

	## A camera at the eye of `view` that has the target as its pivot.
	from_view : Camera.View -> FreeCamera
	from_view = |{ eye, target, fov_y, .. }| {
		arm = Vec3.sub(target, eye)
		flat = (arm.x * arm.x + arm.z * arm.z).sqrt()
		{
			pivot: target,
			yaw: F32.atan2({ x: arm.z, y: arm.x }),
			pitch: F32.atan2({ x: flat, y: -arm.y }),
			distance: Vec3.length(arm),
			fov_y,
			drag: NoDrag,
		}
	}

	## The Camera for `Scene.camera`. Give it to `Camera.unproject` with the size of
	## the window for the ray under the pointer.
	view : FreeCamera, Area -> Camera.View
	view = |camera, area| {
		{ eye, target, .. } = place(camera, area)
		{ eye, target, up: Camera.world_up, fov_y: camera.fov_y }
	}

	## The length of one pixel at the depth of `point`, for a shape that keeps its
	## size on screen.
	pixel_at : Camera.View, { window : Window, point : Vec3.Vec3 } -> F32
	pixel_at = |{ eye, target, fov_y, .. }, { window, point }| {
		forward = Vec3.normalize(Vec3.sub(target, eye))
		pixel(Vec3.dot(Vec3.sub(point, eye), forward), { fov_y, height: window.height })
	}

	## Moves the camera with the pointer and the keys of one step. A drag starts in
	## the Area and goes on outside it.
	##
	## `is_free` is false while a Panel over the Scene, such as a card or an open
	## menu, has the pointer. `is_typing` is true while a text field has the keys.
	update : FreeCamera, { input : Vocabulary.Input, area : Area, is_free : Bool, is_typing : Bool, dt : F32 } -> FreeCamera
	update = |camera, { input, area: pane, is_free, is_typing, dt }| {
		is_over = is_free and FreeCamera.is_in(pane, input)
		dragged = follow(camera, { input, area: pane, is_over })
		flown = if (is_typing) dragged else fly(dragged, { input, dt })
		wheel = input.pointer.wheel.dy
		if (is_over and wheel != 0.0) zoom(flown, { wheel, pointer: input.pointer, area: pane }) else flown
	}

	## Puts a sphere in the middle of the Area and as large as fits in it. The view
	## keeps its direction.
	frame : FreeCamera, { center : Vec3.Vec3, reach : F32 } -> FreeCamera
	frame = |camera, { center, reach }| { ..camera, pivot: center, distance: within_limits(reach / (camera.fov_y / 2.0).sin()) }

	## Goes to the pivot and the distance of `other`. The view keeps its direction.
	go_to : FreeCamera, FreeCamera -> FreeCamera
	go_to = |camera, { pivot, distance, .. }| { ..camera, pivot, distance }

	## True from the press to the release of a drag that moves the camera, also in
	## the step of a tap. That press and that release are not for a node.
	is_dragging : FreeCamera -> Bool
	is_dragging = |camera| camera.drag != NoDrag

	## True while the pointer is in the Pane, also over a card in it.
	is_in : Area, Vocabulary.Input -> Bool
	is_in = |{ left, top, right, bottom, .. }, { pointer: { x, y, inside, .. }, .. }| inside and x >= left and x < right and y >= top and y < bottom

	## Two cameras are equal when their states are equal.
	is_eq : _

	## Each of these is a command key on each system.
	command_keys : List(Key)
	command_keys = [LeftControl, RightControl, LeftSuper, RightSuper]
}

Dragging : { kind : [Look, Orbit, Pan], button : U8, x : F32, y : F32 }

Place : { eye : Vec3.Vec3, target : Vec3.Vec3, forward : Vec3.Vec3, right : Vec3.Vec3, up : Vec3.Vec3, unit : F32 }

# Where the camera is in the window. The eye goes back until the part of the Scene
# that a whole 16:9 window shows fits in the Area. `unit` is the length of one
# pixel at the pivot.
place : FreeCamera, FreeCamera.Area -> Place
place = |{ pivot, distance, fov_y, .. } as camera, { window, left, top, right: right_edge, bottom }| {
	{ forward, right, up } = axes(camera)
	depth = distance * F32.max(window.height / F32.max(bottom - top, 1.0), window.height * 16.0 / 9.0 / F32.max(right_edge - left, 1.0))
	unit = pixel(depth, { fov_y, height: window.height })
	target = Vec3.add(
		pivot,
		Vec3.add(
			Vec3.scale(right, (window.width - left - right_edge) / 2.0 * unit),
			Vec3.scale(up, (top + bottom - window.height) / 2.0 * unit),
		),
	)
	{ eye: Vec3.sub(target, Vec3.scale(forward, depth)), target, forward, right, up, unit }
}

# A `yaw` of 0 looks along +z, and a `pitch` above 0 looks down.
axes : FreeCamera -> { forward : Vec3.Vec3, right : Vec3.Vec3, up : Vec3.Vec3 }
axes = |{ yaw, pitch, .. }| {
	forward = { x: yaw.sin() * pitch.cos(), y: -pitch.sin(), z: yaw.cos() * pitch.cos() }
	right = { x: -yaw.cos(), y: 0.0, z: yaw.sin() }
	{ forward, right, up: Vec3.cross(right, forward) }
}

pixel : F32, { fov_y : F32, height : F32 } -> F32
pixel = |depth, { fov_y, height }| 2.0 * depth * (fov_y / 2.0).tan() / F32.max(height, 1.0)

# Radians for each pixel of a look or an orbit.
turn_rate : F32
turn_rate = 0.005

# Straight up and straight down have no right direction.
steepest : F32
steepest = 1.55

# The part of the distance to the pivot that one wheel step leaves.
wheel_step : F32
wheel_step = 0.9

# A flight crosses this part of the distance to the pivot in a second, so it is
# slow near a small thing and fast above the whole Prefab.
fly_rate : F32
fly_rate = 0.6

within_limits : F32 -> F32
within_limits = |distance| distance.max(0.3).min(2000.0)

is_down : Vocabulary.Input, List(Key) -> Bool
is_down = |{ held, pressed, .. }, keys| keys.map(Key.code).any(|code| held.contains(code) or pressed.contains(code))

# The step of the release moves nothing, but it still has the drag.
follow : FreeCamera, { input : Vocabulary.Input, area : FreeCamera.Area, is_over : Bool } -> FreeCamera
follow = |camera, { input, area: pane, is_over }| {
	{ x, y, held, released, .. } = input.pointer
	match camera.drag {
		Drag(last) if held.contains(last.button) => {
			by = { x: x - last.x, y: y - last.y }
			moved = match last.kind {
				Look => look(camera, { by, area: pane })
				Orbit => turn(camera, by)
				Pan => {
					{ right, up, unit, .. } = place(camera, pane)
					{ ..camera, pivot: Vec3.add(camera.pivot, Vec3.add(Vec3.scale(right, -by.x * unit), Vec3.scale(up, by.y * unit))) }
				}
			}
			{ ..moved, drag: Drag({ ..last, x, y }) }
		}
		Drag(last) if released.contains(last.button) => camera
		_ => {
			grab = |kind, button| Drag({ kind, button: MouseButton.code(button), x, y })
			drag_now = if !is_over {
				NoDrag
			} else if MouseButton.pressed(input, Right) {
				grab(Look, Right)
			} else if MouseButton.pressed(input, Middle) {
				grab(Pan, Middle)
			} else if MouseButton.pressed(input, Left) and is_down(input, [LeftAlt, RightAlt]) {
				grab(if (is_down(input, [LeftShift, RightShift])) Pan else Orbit, Left)
			} else {
				NoDrag
			}
			{ ..camera, drag: drag_now }
		}
	}
}

# Turns around the pivot. The view turns right when the pointer goes right, and
# down when it goes down.
turn : FreeCamera, { x : F32, y : F32 } -> FreeCamera
turn = |camera, by| {
	..camera,
	yaw: camera.yaw - by.x * turn_rate,
	pitch: (camera.pitch + by.y * turn_rate).max(-steepest).min(steepest),
}

# Turns around the eye, so the pivot moves.
look : FreeCamera, { by : { x : F32, y : F32 }, area : FreeCamera.Area } -> FreeCamera
look = |camera, { by, area: pane }| {
	turned = turn(camera, by)
	{ ..turned, pivot: Vec3.add(turned.pivot, Vec3.sub(place(camera, pane).eye, place(turned, pane).eye)) }
}

# W and S go along the view. Q and E go straight down and up in the Scene.
fly : FreeCamera, { input : Vocabulary.Input, dt : F32 } -> FreeCamera
fly = |camera, { input, dt }| {
	is_command = is_down(input, FreeCamera.command_keys)
	match camera.drag {
		Drag({ kind: Look, .. }) if !is_command => {
			{ forward, right, .. } = axes(camera)
			way = |key, dir| if (Key.held(input, key)) dir else Vec3.zero
			sum = [
				way(W, forward),
				way(S, Vec3.neg(forward)),
				way(D, right),
				way(A, Vec3.neg(right)),
				way(E, Camera.world_up),
				way(Q, Vec3.neg(Camera.world_up)),
			].fold(Vec3.zero, Vec3.add)
			speed = (camera.distance * fly_rate).max(2.0).min(40.0)
			{ ..camera, pivot: Vec3.add(camera.pivot, Vec3.scale(Vec3.normalize(sum), speed * dt)) }
		}
		_ => camera
	}
}

# The point under the pointer, at the depth of the pivot, keeps its place.
zoom : FreeCamera, { wheel : F32, pointer : { x : F32, y : F32, ..pointer }, area : FreeCamera.Area } -> FreeCamera
zoom = |camera, { wheel, pointer, area: pane }| {
	{ right, up, unit, .. } = place(camera, pane)
	# A mouse on Windows gives 4 for one notch, and a fast swipe more than 10.
	distance = within_limits(camera.distance * wheel_step.pow(wheel.max(-5.0).min(5.0)))
	to_pointer = Vec3.add(
		Vec3.scale(right, (pointer.x - (pane.left + pane.right) / 2.0) * unit),
		Vec3.scale(up, ((pane.top + pane.bottom) / 2.0 - pointer.y) * unit),
	)
	{ ..camera, distance, pivot: Vec3.add(camera.pivot, Vec3.scale(to_pointer, 1.0 - distance / camera.distance)) }
}

# The Scene pane of the first window: 1100 by 560 pixels, up and right of the middle.
area : FreeCamera.Area
area = { window: { width: 1440.0, height: 900.0 }, left: 304.0, top: 64.0, right: 1420.0, bottom: 624.0 }

middle = { x: 862.0, y: 344.0 }

start : FreeCamera
start = FreeCamera.from_view(Camera.look_at({ x: 6.0, y: 24.0, z: 26.0 }, { x: 0.0, y: 1.0, z: -5.0 }))

# Where a point of the Scene lands in the window, by the lens of the host.
seen : FreeCamera, Vec3.Vec3 -> { x : F32, y : F32 }
seen = |camera, point| match Camera.project(FreeCamera.view(camera, area), area.window, point) {
	Ok(at) => at
	Err(Behind) => { x: -1.0, y: -1.0 }
}

is_close : F32, F32 -> Bool
is_close = |a, b| (a - b).abs() < 0.2

is_at : { x : F32, y : F32 }, { x : F32, y : F32 } -> Bool
is_at = |a, b| is_close(a.x, b.x) and is_close(a.y, b.y)

## The target of the first view is in the middle of the Pane, and all that a 16:9 window shows fits in it, for a narrow and a wide Pane.
expect {
	ahead = FreeCamera.from_view(Camera.look_at({ x: 0.0, y: 0.0, z: 10.0 }, Vec3.zero))
	fits = |pane, center| {
		at = |point| Camera.project(FreeCamera.view(ahead, pane), pane.window, point)
		match (at(Vec3.zero), at({ x: -10.2, y: 0.0, z: 0.0 }), at({ x: 0.0, y: 5.7, z: 0.0 })) {
			(Ok(target), Ok(edge), Ok(top)) => is_at(target, center) and edge.x > pane.left and top.y > pane.top
			_ => False
		}
	}
	fits(area, middle) and fits({ ..area, left: 704.0, bottom: 880.0 }, { x: 1062.0, y: 472.0 })
}

still : Vocabulary.Input
still = { ..Input.empty, window: area.window, pointer: { ..Input.empty.pointer, inside: True, x: middle.x, y: middle.y } }

at_point : { x : F32, y : F32 }, Vocabulary.Input -> Vocabulary.Input
at_point = |{ x, y }, input| { ..input, pointer: { ..input.pointer, x, y } }

send : FreeCamera, Vocabulary.Input -> FreeCamera
send = |camera, input| camera.update({ input, area, is_free: True, is_typing: False, dt: 0.1 })

# Presses `button` with `keys` down at `from` and moves the pointer to `to`.
drag : FreeCamera, { button : MouseButton, keys : List(Key), from : { x : F32, y : F32 }, to : { x : F32, y : F32 } } -> FreeCamera
drag = |camera, { button, keys, from, to }| {
	code = [MouseButton.code(button)]
	held = { ..still, held: keys.map(Key.code), pointer: { ..still.pointer, held: code } }
	pressed = send(camera, at_point(from, { ..held, pointer: { ..held.pointer, pressed: code } }))
	send(pressed, at_point(to, { ..held, held: [] }))
}

up_right = { x: middle.x + 100.0, y: middle.y - 50.0 }

is_near : Vec3.Vec3, Vec3.Vec3 -> Bool
is_near = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.001

eye_of : FreeCamera -> Vec3.Vec3
eye_of = |camera| FreeCamera.view(camera, area).eye

## A look turns the view and leaves the eye. The Scene goes left and down when the pointer goes right and up.
expect {
	turned = drag(start, { button: Right, keys: [], from: middle, to: up_right })
	at = seen(turned, start.pivot)
	is_near(eye_of(turned), eye_of(start)) and at.x < middle.x - 50.0 and at.y > middle.y + 25.0
}

## An orbit keeps the pivot in the middle and its distance. A drag to the right takes the eye to the left, and a drag up lowers it.
expect {
	turned = drag(start, { button: Left, keys: [LeftAlt], from: middle, to: up_right })
	far = |camera| Vec3.length(Vec3.sub(eye_of(camera), camera.pivot))
	is_at(seen(turned, start.pivot), middle) and is_close(far(turned), far(start)) and eye_of(turned).y < eye_of(start).y and eye_of(turned).x < eye_of(start).x
}

## A middle drag, and a left one with Alt and Shift, take the point under the pointer along.
expect {
	from = { x: 700.0, y: 500.0 }
	pans = [{ button: Middle, keys: [], from, to: up_right }, { button: Left, keys: [RightAlt, LeftShift], from, to: up_right }]
	pans.map(|pan| is_at(seen(drag(start, pan), start.pivot), { x: middle.x + 262.0, y: middle.y - 206.0 })) == [True, True]
}

## A drag starts in the Pane on no Panel, goes on outside the Pane and ends with its button. A left drag without Alt is not for the camera.
expect {
	press = |button| { ..still, pointer: { ..still.pointer, held: [MouseButton.code(button)], pressed: [MouseButton.code(button)] } }
	outside = at_point({ x: 10.0, y: 10.0 }, press(Right))
	begun = send(start, press(Right))
	gone = send(begun, { ..still, pointer: { ..still.pointer, x: -40.0, y: 10.0, inside: False, held: [1] } })
	released = send(gone, { ..still, pointer: { ..still.pointer, released: [1] } })
	covered = start.update({ input: press(Right), area, is_free: False, is_typing: False, dt: 0.1 })
	tap = send(start, { ..still, held: [Key.code(LeftAlt)], pointer: { ..still.pointer, pressed: [0], released: [0] } })
	states = [begun, gone, released, send(released, still), tap, send(tap, still), send(start, press(Left)), send(start, outside), covered]
	actual =
		\\Drags: ${Str.inspect(states.map(|camera| camera.is_dragging()))}
		\\Moves outside: ${Str.inspect(FreeCamera.view(gone, area) != FreeCamera.view(begun, area))}
		\\Rests after it: ${Str.inspect(FreeCamera.view(send(released, still), area) == FreeCamera.view(gone, area))}
	actual ==
		\\Drags: [True, True, True, False, True, False, False, False, False]
		\\Moves outside: True
		\\Rests after it: True
}

## A look never passes straight up or straight down, where the view would turn over.
expect {
	ends = [1.0, -1.0].map(|way| drag(start, { button: Right, keys: [], from: middle, to: { x: middle.x, y: middle.y + way * 4000.0 } }))
	ends.all(|camera| Camera.projector_for(FreeCamera.view(camera, area), area.window).is_ok())
}

# The point of the Scene under a window position, at the depth of the pivot.
under : FreeCamera, { x : F32, y : F32 } -> Vec3.Vec3
under = |camera, position| match Camera.unproject(FreeCamera.view(camera, area), area.window, position) {
	Ok({ origin, dir }) => {
		{ forward, .. } = place(camera, area)
		Vec3.add(origin, Vec3.scale(dir, Vec3.dot(Vec3.sub(camera.pivot, origin), forward) / Vec3.dot(dir, forward)))
	}
	Err(SeesNothing) => Vec3.zero
}

## The wheel goes toward the point under the pointer, which stays there, and back. It never reaches the pivot, and a Panel or a pointer outside the Pane keeps it.
expect {
	pointer = { x: 1200.0, y: 200.0 }
	wheel = |dy| { ..at_point(pointer, still), pointer: { ..still.pointer, x: pointer.x, y: pointer.y, wheel: { dx: 0.0, dy } } }
	point = under(start, pointer)
	near = send(start, wheel(3.0))
	far = |camera| Vec3.length(Vec3.sub(eye_of(camera), point))
	deep = (0.U64).to(200).fold(start, |camera, _| send(camera, wheel(5.0)))
	actual =
		\\Point stays: ${Str.inspect(is_at(seen(near, point), pointer))}
		\\Nearer: ${Str.inspect(far(near) < far(start) * 0.8)}
		\\Back: ${Str.inspect(is_near(eye_of(send(near, wheel(-3.0))), eye_of(start)))}
		\\Still sees: ${Str.inspect(deep.distance > 0.1)}
		\\Covered: ${Str.inspect(start.update({ input: wheel(3.0), area, is_free: False, is_typing: False, dt: 0.1 }) == start)}
		\\Outside: ${Str.inspect(send(start, at_point({ x: 1430.0, y: 200.0 }, wheel(3.0))) == start)}
	actual ==
		\\Point stays: True
		\\Nearer: True
		\\Back: True
		\\Still sees: True
		\\Covered: True
		\\Outside: True
}

## With the right button down, W and S go along the view, A and D to its sides, and Q and E down and up. Without it, in a text field and with a command key, they go nowhere.
expect {
	looking = { ..still, pointer: { ..still.pointer, held: [1] } }
	begun = send(start, { ..looking, pointer: { ..looking.pointer, pressed: [1] } })
	keys = |held| { ..looking, held: held.map(Key.code) }
	moved = |held| Vec3.sub(eye_of(send(begun, keys(held))), eye_of(begun))
	ahead = Vec3.normalize(Vec3.sub(start.pivot, FreeCamera.view(start, { ..area, left: 20.0, right: 1420.0, top: 170.0, bottom: 730.0 }).eye))
	{ x, y, z } = moved([D])
	still_there = [send(start, { ..still, held: [Key.code(W)] }), send(begun, keys([S, LeftSuper])), begun.update({ input: keys([W]), area, is_free: True, is_typing: True, dt: 0.1 })]
	actual =
		\\Along the view: ${Str.inspect(is_near(Vec3.normalize(moved([W])), ahead) and is_near(moved([S]), Vec3.neg(moved([W]))))}
		\\Right: ${Str.inspect(is_near(moved([A]), { x: -x, y: -y, z: -z }) and seen(send(begun, keys([D])), start.pivot).x < middle.x and y == 0.0)}
		\\Up: ${Str.inspect(moved([E]).y > 1.0 and moved([Q]).y < -1.0 and moved([E]).x.abs() < 0.001)}
		\\Same speed: ${Str.inspect(is_close(Vec3.length(moved([W, D])), Vec3.length(moved([W]))))}
		\\Nowhere: ${Str.inspect(still_there.map(|camera| is_near(eye_of(camera), eye_of(start))))}
	actual ==
		\\Along the view: True
		\\Right: True
		\\Up: True
		\\Same speed: True
		\\Nowhere: [True, True, True]
}

## Framing puts a sphere in the middle, inside the Pane and at least half as high as it, from the same direction.
expect {
	turned = drag(start, { button: Right, keys: [], from: middle, to: up_right })
	center = { x: 8.0, y: 3.0, z: 6.0 }
	framed = turned.frame({ center, reach: 4.0 })
	{ up, .. } = axes(framed)
	top = seen(framed, Vec3.add(center, Vec3.scale(up, 4.0))).y
	home = framed.go_to(start)
	is_at(seen(framed, center), middle) and top > area.top and top < middle.y - 140.0 and (framed.yaw, framed.pitch) == (turned.yaw, turned.pitch) and is_at(seen(home, start.pivot), middle) and home.yaw == turned.yaw
}

## A line of 80 pixels is 80 pixels long at each depth and away from the middle.
expect {
	camera = FreeCamera.view(start, area)
	{ right, .. } = axes(start)
	lengths = [{ x: 0.0, y: 1.0, z: -5.0 }, { x: 4.0, y: 8.0, z: 10.0 }].map(
		|point| {
			end = Vec3.add(point, Vec3.scale(right, 80.0 * FreeCamera.pixel_at(camera, { window: area.window, point })))
			seen(start, end).x - seen(start, point).x
		},
	)
	lengths.map(|length| is_close(length, 80.0)) == [True, True]
}
