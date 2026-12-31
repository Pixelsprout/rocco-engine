import cam.Camera as Cam
import farming.Farming
import linalg.Quat
import mesh.Mesh as Mesh
import pf.Draw
import pf.Emitter
import pf.Environment
import pf.Light
import pf.Scene
import pf.Vocabulary exposing [Node, Rgb, Vec3]
import Village

## Turns the plain records of the parts into Nodes.
Scenery := [].{

	## Half the side of a plot in metres.
	plot_half : F32
	plot_half = 1.0

	camera : Vocabulary.Camera
	camera = Cam.look_at({ x: 0.0, y: 6.8, z: 6.6 }, { x: 0.0, y: 0.0, z: 0.4 })

	scene : Village -> Vocabulary.Scene
	scene = |village| {
		hour = village.clock.hour()
		{
			..Scene.empty,
			camera,
			nodes: List.join([
				[Draw(part({ mesh: Plane, pos: { x: 0.0, y: 0.0, z: 0.0 }, scale: { x: 60.0, y: 1.0, z: 60.0 }, tint: { r: 0.12, g: 0.24, b: 0.07 } }))],
				lights(hour),
				village.plots.join_map(plot_nodes),
				bell_nodes(village.bell.swing()),
				if (village.weather.is_raining()) [Emitter(rain)] else [],
			]),
			environment: { ..Environment.default, clear: sky(hour) },
		}
	}
}

# 0 at 6 and at 18, 1 at noon, and below 0 at night.
sun_height : F32 -> F32
sun_height = |hour| sun_angle(hour).sin()

sun_angle : F32 -> F32
sun_angle = |hour| (hour - 6.0) / 12.0 * 3.1415927

# The bell hangs from a beam, and turns about it.
bell_nodes : F32 -> List(Node)
bell_nodes = |swing| {
	wood = { r: 0.25, g: 0.13, b: 0.06 }
	brass = { r: 0.8, g: 0.5, b: 0.12 }
	[
		Draw(part({ mesh: Cube, pos: { x: 4.3, y: 1.1, z: -2.4 }, scale: { x: 0.18, y: 2.2, z: 0.18 }, tint: wood })),
		Draw(part({ mesh: Cube, pos: { x: 5.9, y: 1.1, z: -2.4 }, scale: { x: 0.18, y: 2.2, z: 0.18 }, tint: wood })),
		Draw(part({ mesh: Cube, pos: { x: 5.1, y: 2.25, z: -2.4 }, scale: { x: 2.0, y: 0.18, z: 0.2 }, tint: wood })),
		Group(
			{ id: 1, pos: { x: 5.1, y: 2.15, z: -2.4 }, rot: Quat.from_axis_angle({ x: 0.0, y: 0.0, z: 1.0 }, swing * 0.6), selected: False },
			[
				Draw(part({ mesh: Sphere, pos: { x: 0.0, y: -0.45, z: 0.0 }, scale: { x: 0.7, y: 0.8, z: 0.7 }, tint: brass })),
				Draw(part({ mesh: Cylinder, pos: { x: 0.0, y: -0.8, z: 0.0 }, scale: { x: 0.95, y: 0.2, z: 0.95 }, tint: brass })),
			],
		),
	]
}

rain : Vocabulary.Emitter
rain = {
	..Emitter.default,
	id: 1,
	pos: { x: 0.0, y: 5.0, z: 0.0 },
	rate: 900.0,
	lifetime: 0.7,
	start_size: 0.07,
	end_size: 0.07,
	start_colour: { r: 0.6, g: 0.75, b: 1.0, a: 0.9 },
	end_colour: { r: 0.6, g: 0.75, b: 1.0, a: 0.6 },
	velocity: { x: 0.0, y: -7.0, z: 0.0 },
	velocity_spread: { x: 0.1, y: 1.0, z: 0.1 },
	spawn_radius: 5.0,
}

sky : F32 -> Rgb
sky = |hour| {
	light = sun_height(hour).max(0.0)
	{ r: 0.02 + 0.3 * light, g: 0.03 + 0.5 * light, b: 0.08 + 0.7 * light }
}

lights : F32 -> List(Node)
lights = |hour| {
	height = sun_height(hour)
	shine = if height > 0.0 {
		strength = 2.0 + 4.0 * height
		Light.sun({ x: 0.0 - sun_angle(hour).cos(), y: 0.0 - height - 0.15, z: -0.5 }, { r: strength, g: strength * (0.7 + 0.25 * height), b: strength * (0.45 + 0.45 * height) })
	} else Light.sun({ x: 0.4, y: -1.0, z: -0.5 }, { r: 0.35, g: 0.45, b: 0.8 })
	day = height.max(0.0)
	[Light(shine), Light(Light.ambient({ r: 0.25 + 0.5 * day, g: 0.3 + 0.5 * day, b: 0.45 + 0.45 * day }))]
}

plot_nodes : Village.Plot -> List(Node)
plot_nodes = |{ farming, pos, is_irrigated }| {
	side = Scenery.plot_half * 2.0
	soil = part({ mesh: Cube, pos: { ..pos, y: 0.08 }, scale: { x: side, y: 0.16, z: side }, tint: if (is_irrigated) { r: 0.09, g: 0.045, b: 0.025 } else { r: 0.2, g: 0.11, b: 0.06 } })
	channel = part({ mesh: Cube, pos: { x: pos.x, y: 0.1, z: pos.z - 1.2 }, scale: { x: 2.4, y: 0.12, z: 0.22 }, tint: { r: 0.05, g: 0.25, b: 0.6 } })
	List.join([[Draw(soil)], if (is_irrigated) [Draw(channel)] else [], crop_nodes(farming.view(), pos)])
}

crop_nodes : Farming.View(Village.Crop), Vec3 -> List(Node)
crop_nodes = |plot, pos| match plot {
	Soil => []
	Growing({ crop, growth }) => plants(crop, { pos, size: 0.2 + 0.6 * growth, tint: { r: 0.12, g: 0.4, b: 0.06 } })
	Ripe(crop) => plants(
		crop,
		{
			pos,
			size: 1.0,
			tint: match crop {
				Wheat => { r: 0.85, g: 0.55, b: 0.1 }
				Pumpkin => { r: 0.9, g: 0.25, b: 0.02 }
			},
		},
	)
}

plants : Village.Crop, { pos : Vec3, size : F32, tint : Rgb } -> List(Node)
plants = |crop, { pos, size, tint }| match crop {
	Wheat => [-0.6, -0.2, 0.2, 0.6].join_map(
		|x| [-0.5, 0.0, 0.5].map(
			|z| Draw(part({ mesh: Cylinder, pos: { x: pos.x + x, y: 0.16 + 0.5 * size, z: pos.z + z }, scale: { x: 0.12, y: size, z: 0.12 }, tint })),
		),
	)
	Pumpkin => [
		Draw(part({ mesh: Sphere, pos: { ..pos, y: 0.16 + 0.4 * size }, scale: { x: 1.2 * size, y: 0.85 * size, z: 1.2 * size }, tint })),
		Draw(part({ mesh: Cylinder, pos: { ..pos, y: 0.16 + 0.9 * size }, scale: { x: 0.12, y: 0.25 * size, z: 0.12 }, tint: { r: 0.1, g: 0.25, b: 0.05 } })),
	]
}

part : { mesh : Mesh.Primitive, pos : Vec3, scale : Vec3, tint : Rgb } -> Vocabulary.Draw
part = |{ mesh, pos, scale, tint }| { ..Draw.default, mesh: Mesh.primitive(mesh), pos, scale, tint }

## The sun is highest at noon and below the ground at night.
expect sun_height(12.0) > 0.99 and sun_height(6.0).abs() < 0.001 and sun_height(0.0) < -0.99
