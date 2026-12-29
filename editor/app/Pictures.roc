import linalg.Vec3
import mesh.Mesh
import pf.Light
import pf.Prefab
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, Node, PrefabNode, Rgb, SmallScene]

## The pictures of the Prefabs in the Assets Pane.
##
## A picture needs the meshes of its Prefab only while the host draws it. So
## each Prefab gets a Pack of its own, one after the other, and the Pack goes
## when the picture is there. The chosen Prefab keeps its Pack, because its
## preview turns.
Pictures :: { count : U64, clear : Rgb, entries : List(Entry) }.{

	## `id` is the one of the asset in the list, and of its Small Scene.
	Wanted : { id : U64, name : Str }

	none : Pictures
	none = { count: 0, clear: Scene.empty.environment.clear, entries: [] }

	## Loads what the Pane shows, the chosen Prefab first, and unloads the rest.
	## `list` has the Prefabs whose picture is in the view, because the host draws
	## no other one.
	## `drawn` is `QueryResults.ui.drawn`. A new `clear` colour makes each picture
	## again. Nothing new loads while `is_busy`.
	step : Pictures, { chosen : List(Wanted), list : List(Wanted), clear : Rgb, drawn : List(U64), is_busy : Bool } -> { pictures : Pictures, commands : List(Command) }
	step = |pictures, { chosen, list, clear, drawn, is_busy }| {
		wanted = List.join([chosen, list.drop_if(|each| chosen.contains(each))])
		is_wanted = |entry| wanted.any(|each| each.name == entry.name)
		is_chosen = |entry| chosen.any(|each| each.name == entry.name)
		is_new_clear = clear != pictures.clear
		looked = pictures.entries.map(
			|entry| {
				is_there = entry.is_asked and drawn.contains(entry.id)
				is_fresh = entry.is_broken or (!is_new_clear and (entry.is_fresh or is_there))
				{ ..entry, is_fresh, has_picture: entry.has_picture or is_there, is_asked: !is_new_clear and entry.is_asked }
			},
		)
		# The newest first, so the oldest go when there are too many.
		ordered = List.join([
			wanted.map(|each| looked.find_first(|entry| entry.name == each.name) ?? new_entry(each)),
			looked.drop_if(is_wanted),
		])
		is_done = |entry| match entry.pack {
			NoPack => False
			Loading(_) => !is_wanted(entry)
			Loaded(_) => entry.is_broken or (!is_chosen(entry) and (entry.is_fresh or !is_wanted(entry)))
		}
		done = ordered.keep_if(is_done).concat(ordered.drop_first(limit))
		left = ordered.take_first(limit).map(|entry| if (is_done(entry)) { ..entry, pack: NoPack, is_asked: False } else entry)
		is_at_work = left.any(
			|entry| match entry.pack {
				NoPack => False
				Loading(_) => True
				Loaded(_) => entry.is_drawing() and list.any(|each| each.name == entry.name)
			},
		)
		needs_pack = |entry| entry.pack == NoPack and is_wanted(entry) and (!entry.is_fresh or (is_chosen(entry) and !entry.is_broken))
		next = if (is_busy or is_at_work) Err(NotFound) else left.find_first(needs_pack)
		{ count, entries, loads } = match next {
			Ok({ name, .. }) => {
				number = pictures.count + 1
				pack = "${prefix}${number.to_str()}"
				{
					count: number,
					entries: left.map(|entry| if (entry.name == name) { ..entry, pack: Loading(pack) } else entry),
					loads: [Load({ pack, assets: [name] })],
				}
			}
			Err(_) => { count: pictures.count, entries: left, loads: [] }
		}
		{
			pictures: { count, clear, entries: entries.map(|entry| { ..entry, is_asked: entry.is_drawing() }) },
			commands: done.keep_oks(|entry| entry.pack_name()).map(|name| Unload(name)).concat(loads),
		}
	}

	## Gets each `loaded` of the host. A Prefab whose nodes changed, or one that
	## holds it, needs a new picture.
	loaded : Pictures, { pack : Str, manifest : Manifest } -> Pictures
	loaded = |pictures, { pack, manifest }| {
		files = prefabs(manifest)
		is_changed = |{ name, nodes }| files.any(|file| file.name == name and file.nodes != nodes)
		entries = pictures.entries.map(
			|entry| if entry.pack_name() == Ok(pack) {
				is_same = entry.files == files and entry.is_fresh
				subject = subject_of(manifest, entry.name)
				read = { ..entry, pack: Loaded(pack), files, subject, is_asked: False }
				if (subject.prefab == 0) { ..read, is_broken: True, is_fresh: True, has_picture: False } else { ..read, is_broken: False, is_fresh: is_same }
			} else if entry.files.any(is_changed) {
				{ ..entry, is_fresh: False, is_asked: False }
			} else {
				entry
			},
		)
		{ ..pictures, entries }
	}

	## True for a Pack that `step` loads.
	is_own : Str -> Bool
	is_own = |pack| pack.starts_with(prefix)

	## The Small Scene of each picture, and the one that turns with the id
	## `preview`. A picture without its Pack stays as it is.
	scenes : Pictures, { chosen : List(Wanted), preview : U64, turn : Turn } -> List(SmallScene)
	scenes = |{ entries, clear, .. }, { chosen, preview, turn }| {
		still = entries.keep_oks(
			|entry| if entry.is_drawing() {
				Ok(scene_of(entry.subject, { id: entry.id, clear, turn: at_rest, update: OnChange }))
			} else if entry.has_picture {
				Ok(scene_of(entry.subject, { id: entry.id, clear, turn: at_rest, update: Keep }))
			} else {
				Err(NoPicture)
			},
		)
		turning = entries.keep_if(|entry| entry.is_loaded() and !entry.is_broken and chosen.any(|each| each.name == entry.name)).map(
			|entry| scene_of(entry.subject, { id: preview, clear, turn, update: OnChange }),
		)
		turning.concat(still)
	}

	## The ids of the Prefabs that did not load.
	broken : Pictures -> List(U64)
	broken = |{ entries, .. }| entries.keep_if(|entry| entry.is_broken).map(|entry| entry.id)

	## The angles of the preview in radians, on top of those of a picture in the
	## list.
	Turn : { yaw : F32, pitch : F32 }

	is_eq : _
}

prefix = "picture "

# The host has room for 64 Small Scenes, and the preview is one of them.
limit : U64
limit = 63

File : { name : Str, nodes : List(PrefabNode) }

Subject : { prefab : U32, centre : Vec3.Vec3, radius : F32 }

# `is_asked` is true after a view that asked the host for a new picture. The
# `drawn` of a step before that is for the old one. `files` are the Prefabs that
# the picture shows. A broken Prefab did not load.
Entry := { id : U64, name : Str, pack : [NoPack, Loading(Str), Loaded(Str)], subject : Subject, files : List(File), is_asked : Bool, is_fresh : Bool, has_picture : Bool, is_broken : Bool }.{
	pack_name : Entry -> Try(Str, [NoName])
	pack_name = |entry| match entry.pack {
		Loading(name) => Ok(name)
		Loaded(name) => Ok(name)
		NoPack => Err(NoName)
	}

	is_loaded : Entry -> Bool
	is_loaded = |entry| match entry.pack {
		Loaded(_) => True
		_ => False
	}

	is_drawing : Entry -> Bool
	is_drawing = |entry| entry.is_loaded() and !entry.is_fresh and !entry.is_broken

	is_eq : _
}

new_entry : Pictures.Wanted -> Entry
new_entry = |{ id, name }| { id, name, pack: NoPack, subject: { prefab: 0, centre: Vec3.zero, radius: 1.0 }, files: [], is_asked: False, is_fresh: False, has_picture: False, is_broken: False }

prefabs : Manifest -> List(File)
prefabs = |manifest| manifest.keep_oks(
	|entry| match entry.content {
		Prefab(nodes) => Ok({ name: entry.name, nodes })
		_ => Err(Other)
	},
)

# The Manifest has no mesh sizes. A Primitive is one unit, and each other Draw
# counts as a mesh of some 4 units that stands on its origin. One that is much
# larger can pass the edge.
subject_of : Manifest, Str -> Subject
subject_of = |manifest, name| {
	balls = Prefab.world(manifest, { name, at: Prefab.identity }).keep_oks(
		|{ pos, scale, node, .. }| {
			size = scale.x.abs().max(scale.y.abs()).max(scale.z.abs())
			match node.kind {
				Draw({ mesh, .. }) if mesh.starts_with("primitive/") => Ok({ pos, reach: Vec3.length(scale) / 2.0 })
				Draw(_) => Ok({ pos: { ..pos, y: pos.y + size * mesh_reach / 2.0 }, reach: size * mesh_reach })
				Collider(Box(half)) => Ok({ pos, reach: size * half.x.max(half.y).max(half.z) })
				_ => Err(Other)
			}
		},
	)
	first = balls.first().map_ok(|ball| ball.pos) ?? Vec3.zero
	low = balls.fold(first, |l, { pos: p, .. }| { x: l.x.min(p.x), y: l.y.min(p.y), z: l.z.min(p.z) })
	high = balls.fold(first, |h, { pos: p, .. }| { x: h.x.max(p.x), y: h.y.max(p.y), z: h.z.max(p.z) })
	centre = Vec3.scale(Vec3.add(low, high), 0.5)
	radius = balls.fold(0.01, |most, { pos, reach }| most.max(Vec3.length(Vec3.sub(pos, centre)) + reach))
	{ prefab: Mesh.resolve(manifest, name), centre, radius }
}

mesh_reach : F32
mesh_reach = 2.0

at_rest : Pictures.Turn
at_rest = { yaw: 0.0, pitch: 0.0 }

fov : F32
fov = 0.6

scene_of : Subject, { id : U64, clear : Rgb, turn : Pictures.Turn, update : [OnChange, Keep] } -> SmallScene
scene_of = |{ prefab, centre, radius }, { id, clear, turn, update }| {
	yaw = 0.6 + turn.yaw
	pitch = (0.45 + turn.pitch).max(-0.3).min(1.5)
	away = { x: yaw.sin() * pitch.cos(), y: pitch.sin(), z: yaw.cos() * pitch.cos() }
	nodes : List(Node)
	nodes = match update {
		Keep => []
		OnChange => [
			Light(Light.ambient({ r: 0.55, g: 0.60, b: 0.72 })),
			Light(Light.sun({ x: -0.45, y: -0.85, z: -0.35 }, { r: 3.0, g: 2.8, b: 2.5 })),
			Prefab({ id: 1, prefab, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: [] }),
		]
	}
	{
		id,
		camera: { ..Scene.empty.camera, eye: Vec3.add(centre, Vec3.scale(away, radius / (fov / 2.0).sin())), target: centre, fov_y: fov },
		nodes,
		environment: { ..Scene.empty.environment, clear, tone_map: Neutral },
		update,
	}
}

# --- Tests ---

white : Rgb
white = { r: 1.0, g: 1.0, b: 1.0 }

crate : Vec3.Vec3 -> PrefabNode
crate = |pos| {
	path: [7],
	name: "Crate",
	tags: [],
	properties: [],
	pos,
	rot: Prefab.identity.rot,
	scale: Prefab.identity.scale,
	kind: Draw({ mesh: "primitive/cube", tint: white, glow: white, casts_shadow: True }),
}

manifest_of : List({ name : Str, id : U32, nodes : List(PrefabNode) }) -> Manifest
manifest_of = |files| files.map(|{ name, id, nodes }| { name, id, clips: [], scatters: [], size: { w: 0, h: 0 }, duration: 0.0, content: Prefab(nodes) })

tree = { id: 1.U64, name: "prefab/tree" }

inn = { id: 2.U64, name: "prefab/inn" }

yard = { id: 3.U64, name: "prefab/yard" }

file : Pictures.Wanted, Vec3.Vec3 -> Manifest
file = |{ id, name }, pos| manifest_of([{ name, id: 40 + id.to_u32_wrap(), nodes: [crate(pos)] }])

# The host gives a file that did not load id 0 and no nodes.
failed_file : Pictures.Wanted -> Manifest
failed_file = |{ name, .. }| [{ name, id: 0, clips: [], scatters: [], size: { w: 0, h: 0 }, duration: 0.0, content: Plain }]

shows = |chosen, list| { chosen: [chosen], list, clear: white, drawn: [], is_busy: False }

asks : Pictures, Pictures.Wanted -> List({ id : U64, update : [OnChange, Keep] })
asks = |pictures, chosen| pictures.scenes({ chosen: [chosen], preview: 99, turn: at_rest }).map(|{ id, update, .. }| { id, update })

# The tree is chosen and loaded, and the host draws it.
first = Pictures.none.step(shows(tree, [tree, inn]))

drawing = first.pictures.loaded({ pack: "picture 1", manifest: file(tree, Vec3.zero) }).step(shows(tree, [tree, inn]))

# The picture of the tree is there, and the inn loads.
second = drawing.pictures.step({ ..shows(tree, [tree, inn]), drawn: [1, 99] })

inn_drawn = second.pictures.loaded({ pack: "picture 2", manifest: file(inn, Vec3.zero) }).step(shows(tree, [tree, inn])).pictures.step({ ..shows(tree, [tree, inn]), drawn: [1, 2, 99] })

## The Packs load one after the other, the chosen one first. A Pack goes when its picture is there, but the chosen one stays.
expect (first.commands, drawing.commands, second.commands, inn_drawn.commands) == (
	[Load({ pack: "picture 1", assets: ["prefab/tree"] })],
	[],
	[Load({ pack: "picture 2", assets: ["prefab/inn"] })],
	[Unload("picture 2")],
)

## The host draws a picture while its Pack is there, then keeps it. The chosen one also has the preview.
expect (asks(first.pictures, tree), asks(drawing.pictures, tree), asks(inn_drawn.pictures, tree)) == (
	[],
	[{ id: 99, update: OnChange }, { id: 1, update: OnChange }],
	[{ id: 99, update: OnChange }, { id: 1, update: Keep }, { id: 2, update: Keep }],
)

## Nothing loads while the open Prefab does, and a row that leaves the view stops its Load.
expect {
	busy = Pictures.none.step({ ..shows(tree, []), is_busy: True })
	gone = second.pictures.step(shows(tree, [tree, yard]))
	(busy.commands, gone.commands) == ([], [Unload("picture 2"), Load({ pack: "picture 3", assets: ["prefab/yard"] })])
}

## The host draws no picture outside the view, so a chosen Prefab in another row holds up no picture.
expect {
	out = first.pictures.loaded({ pack: "picture 1", manifest: file(tree, Vec3.zero) }).step(shows(tree, [inn]))
	(out.commands, asks(out.pictures, tree)) == ([Load({ pack: "picture 2", assets: ["prefab/inn"] })], [{ id: 99, update: OnChange }, { id: 1, update: OnChange }])
}

## A change of the choice loads the new one for its preview and lets the old one go.
expect {
	next = inn_drawn.pictures.step(shows(inn, [tree, inn]))
	(next.commands, asks(next.pictures, inn)) == (
		[Unload("picture 1"), Load({ pack: "picture 3", assets: ["prefab/inn"] })],
		[{ id: 2, update: Keep }, { id: 1, update: Keep }],
	)
}

## After its file changes, a Prefab and each one that holds it get a new picture. The old one stays until then, and its `drawn` does not count for the new one.
expect {
	held = second.pictures.loaded({ pack: "picture 2", manifest: file(inn, Vec3.zero).concat(file(yard, Vec3.zero)) }).step(shows(tree, [tree, inn])).pictures.step({ ..shows(tree, [tree, inn]), drawn: [1, 2, 99] }).pictures
	same = held.loaded({ pack: "prefab 1", manifest: file(yard, Vec3.zero) }).step(shows(tree, [tree, inn]))
	changed = held.loaded({ pack: "prefab 1", manifest: file(yard, { x: 1.0, y: 0.0, z: 0.0 }) }).step({ ..shows(tree, [tree, inn]), drawn: [1, 2, 99] })
	again = changed.pictures.loaded({ pack: "picture 3", manifest: file(inn, Vec3.zero) }).step({ ..shows(tree, [tree, inn]), drawn: [1, 2, 99] })
	(same.commands, changed.commands, asks(changed.pictures, tree), again.commands, again.pictures.step({ ..shows(tree, [tree, inn]), drawn: [1, 2, 99] }).commands) == (
		[],
		[Load({ pack: "picture 3", assets: ["prefab/inn"] })],
		[{ id: 99, update: OnChange }, { id: 1, update: Keep }, { id: 2, update: Keep }],
		[],
		[Unload("picture 3")],
	)
}

## Another theme makes each picture again with its colour.
expect {
	dark = { r: 0.0, g: 0.0, b: 0.0 }
	next = inn_drawn.pictures.step({ ..shows(tree, [tree, inn]), clear: dark, drawn: [1, 2, 99] })
	(next.commands, asks(next.pictures, tree), next.pictures.scenes({ chosen: [], preview: 99, turn: at_rest }).map(|scene| scene.environment.clear)) == (
		[],
		[{ id: 99, update: OnChange }, { id: 1, update: OnChange }, { id: 2, update: Keep }],
		[dark, dark],
	)
}

## A Prefab that did not load has no picture and gives its Pack back at once. It holds up no other one and does not load again, also with another theme.
expect {
	dark = { r: 0.0, g: 0.0, b: 0.0 }
	failed = first.pictures.loaded({ pack: "picture 1", manifest: failed_file(tree) }).step(shows(tree, [tree, inn]))
	other = failed.pictures.step({ ..shows(inn, [tree, inn]), clear: dark })
	alone = first.pictures.loaded({ pack: "picture 1", manifest: failed_file(tree) }).step({ ..shows(tree, [tree]), clear: dark })
	actual =
		\\Broken: ${Str.inspect(failed.pictures.broken())}
		\\Asks: ${Str.inspect(asks(failed.pictures, tree))}
		\\Commands: ${Str.inspect(failed.commands)}
		\\Another choice and theme: ${Str.inspect((other.commands, other.pictures.broken()))}
		\\Another theme at once: ${Str.inspect((alone.commands, alone.pictures.step({ ..shows(tree, [tree]), clear: dark }).commands))}
	actual ==
		\\Broken: [1]
		\\Asks: []
		\\Commands: [Unload("picture 1"), Load({ assets: ["prefab/inn"], pack: "picture 2" })]
		\\Another choice and theme: ([], [1])
		\\Another theme at once: ([Unload("picture 1")], [])
}

## The host has room for 64 pictures. So a view of 63 Prefabs has one of each beside the preview, and the pictures outside a view go first.
expect {
	many = List.repeat({}, 70).map_with_index(|_, index| { id: index + 10, name: "prefab/${index.to_str()}" })
	draw = |all, { each, list }| {
		loading = all.step(shows(each, list)).pictures
		pack = "picture ${loading.count.to_str()}"
		loading.loaded({ pack, manifest: file({ ..each, id: 1 }, Vec3.zero) }).step(shows(each, list)).pictures.step({ ..shows(each, list), drawn: [each.id] }).pictures
	}
	seen = many.take_first(63)
	in_view = seen.fold(Pictures.none, |all, each| draw(all, { each, list: seen }))
	later = many.drop_first(63).fold(in_view, |all, each| draw(all, { each, list: many.drop_first(63) }))
	ids = |pictures, chosen| asks(pictures, chosen).map(|{ id, .. }| id)
	(ids(in_view, many.get(62) ?? tree).len(), ids(later, many.last() ?? tree).len(), many.drop_first(63).all(|{ id, .. }| ids(later, tree).contains(id))) == (64, 64, True)
}

## The camera looks at the middle of the Prefab from far enough to see all of it, and a drag turns it around that point.
expect {
	two = manifest_of([{ name: "prefab/tree", id: 5, nodes: [crate({ x: -4.0, y: 0.0, z: 0.0 }), crate({ x: 6.0, y: 2.0, z: 0.0 })] }])
	pictures = first.pictures.loaded({ pack: "picture 1", manifest: two })
	camera = |turn| match pictures.scenes({ chosen: [tree], preview: 99, turn }) {
		[scene, ..] => scene.camera
		[] => Scene.empty.camera
	}
	still = camera(at_rest)
	turned = camera({ yaw: 1.0, pitch: 0.2 })
	reach = |{ eye, target, .. }| Vec3.length(Vec3.sub(eye, target))
	(still.target, turned.target, reach(still) > 18.0, (reach(still) - reach(turned)).abs() < 0.01, turned.eye.y > still.eye.y) == ({ x: 1.0, y: 1.0, z: 0.0 }, { x: 1.0, y: 1.0, z: 0.0 }, True, True, True)
}
