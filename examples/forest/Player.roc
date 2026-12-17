import cam.Camera as Cam
import collide.Ground
import collide.Solids
import controller.Controller
import pf.Key
import pf.Vocabulary exposing [Vec3]

Player :: State.{
	new : Player
	new = Player.(
		{
			body: Controller.new(walk_tuning, { ..walk_start, y: 31.0 }),
			mode: Fly,
			yaw: north,
			pitch: -0.09,
		},
	)

	step : Player, { input : Vocabulary.Input, dt : F32, space : Player.Space } -> Player
	step = |Player.(state), controls| Player.(advance(state, controls))

	camera : Player -> Vocabulary.Camera
	camera = |Player.(state)| view_from(state)

	Space : { ground : Ground.Ground, trunks : Vec3 -> Solids }
}

State : { body : Controller.Controller, mode : Mode, yaw : F32, pitch : F32 }

Mode : [Walk, Fly, TourWaiting, TourWalk(F32), TourFly({ from : Vec3, time : F32 }), TourCorner]

eye_height : F32
eye_height = 1.8

walk_start : Vec3
walk_start = { x: -1.0, y: 12.0, z: 12.0 }

corner : Vec3
corner = { x: -960.0, y: 40.0, z: -960.0 }

centre : Vec3
centre = { x: 0.0, y: 12.0, z: 0.0 }

north : F32
north = F32.pi

walk_tuning : Controller.Tuning
walk_tuning = { ..Controller.default_tuning, height: eye_height, radius: 0.3, gallop: 4.0, turn: 400.0 }

advance : State, { input : Vocabulary.Input, dt : F32, space : Player.Space } -> State
advance = |model, { input, dt, space }| {
	if Key.pressed(input, P) {
		return { ..model, body: Controller.new(walk_tuning, walk_start), mode: TourWaiting, yaw: north, pitch: 0.0 }
	}
	if Key.pressed(input, F) {
		mode = if (model.mode == Fly) Walk else Fly
		at = eye(model.body, model.mode)
		pos = if (mode == Walk) { ..at, y: at.y - eye_height } else at
		return { ..model, body: Controller.new(walk_tuning, pos), mode }
	}
	ground = space.ground
	match model.mode {
		TourWaiting => match ground(walk_start.x, walk_start.z, walk_start.y) {
			Hit({ y, .. }) => { ..model, body: Controller.new(walk_tuning, { ..walk_start, y }), mode: TourWalk(0.0) }
			Miss => model
		}
		TourWalk(time) => {
			player = walk(model.body, { move: { x: 0.0, z: -1.0 }, dt, space })
			if time + dt >= 6.0 {
				from = eye(player, Walk)
				{ ..model, body: { ..player, pos: from }, mode: TourFly({ from, time: 0.0 }) }
			} else {
				{ ..model, body: player, mode: TourWalk(time + dt) }
			}
		}
		TourFly(flight) => fly_tour(model, { ..flight, time: flight.time + dt })
		TourCorner => model
		Walk | Fly => manual_move(model, { input, dt, space })
	}
}

clamp : F32, { low : F32, high : F32 } -> F32
clamp = |value, { low, high }| F32.max(low, F32.min(high, value))

manual_move : State, { input : Vocabulary.Input, dt : F32, space : Player.Space } -> State
manual_move = |model, { input, dt, space }| {
	yaw = model.yaw + Key.axis(input, Right, Left) * dt * 1.8
	pitch = clamp(model.pitch + Key.axis(input, Down, Up) * dt * 1.4, { low: -1.4, high: 1.4 })
	forward = Key.axis(input, S, W)
	right = Key.axis(input, A, D)
	move = { x: forward * yaw.sin() - right * yaw.cos(), z: forward * yaw.cos() + right * yaw.sin() }
	player = if model.mode == Walk {
		walk(model.body, { move, dt, space })
	} else {
		at = model.body.pos
		speed = 30.0 * dt / F32.max(1.0, (move.x * move.x + move.z * move.z).sqrt())
		y = at.y + Key.axis(input, Q, E) * 18.0 * dt
		pos = {
			x: clamp(at.x + move.x * speed, { low: -1023.0, high: 1023.0 }),
			y: clamp(y, { low: 17.0, high: 300.0 }),
			z: clamp(at.z + move.z * speed, { low: -1023.0, high: 1023.0 }),
		}
		{ ..model.body, pos }
	}
	{ ..model, body: player, yaw, pitch }
}

fly_tour : State, { from : Vec3, time : F32 } -> State
fly_tour = |model, { from, time }| {
	across = clamp((time - 1.0) / 10.0, { low: 0.0, high: 1.0 })
	rise = F32.min(1.0, time)
	pos = {
		x: from.x + (corner.x - from.x) * across,
		y: from.y + (corner.y - from.y) * rise,
		z: from.z + (corner.z - from.z) * across,
	}
	player = { ..model.body, pos }
	if across >= 1.0 {
		{ ..model, body: { ..player, pos: corner }, mode: TourCorner, yaw: F32.pi / 4.0, pitch: -0.02 }
	} else {
		{ ..model, body: player, mode: TourFly({ from, time }), yaw: -2.36, pitch: -0.10 }
	}
}

walk : Controller.Controller, { move : { x : F32, z : F32 }, dt : F32, space : Player.Space } -> Controller.Controller
walk = |player, { move, dt, space }| {
	at = player.pos
	ground = space.ground
	if ground(at.x, at.z, at.y) == Miss {
		return player
	}
	trunks = space.trunks
	solids = trunks(at)
	intent = { move: { x: move.x, y: move.z }, jump_pressed: Bool.False, jump_held: Bool.False }
	next = Controller.step(player, intent, ground, solids, dt)
	if (ground(next.pos.x, next.pos.z, next.pos.y) == Miss) player else next
}

eye : Controller.Controller, Mode -> Vec3
eye = |player, mode| match mode {
	Walk | TourWaiting | TourWalk(_) => { ..player.pos, y: player.pos.y + eye_height }
	_ => player.pos
}

view_from : State -> Vocabulary.Camera
view_from = |model| {
	at = eye(model.body, model.mode)
	target = if model.mode == TourCorner {
		centre
	} else {
		{ x: at.x + model.yaw.sin() * model.pitch.cos(), y: at.y + model.pitch.sin(), z: at.z + model.yaw.cos() * model.pitch.cos() }
	}
	Cam.look_at(at, target)
}
