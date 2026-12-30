import FreeCamera
import LocalIds
import Nodes
import cam.Camera
import editor.Branch
import editor.Editor
import editor.Edits
import linalg.Quat
import linalg.Vec3
import pf.Draw
import pf.ManifestEntry
import pf.Vocabulary exposing [Manifest]

## Changes which nodes the open Prefab has. Each one gives the Commands for the
## Shell, so one undo takes it back.
Arrange := [].{

	## What the person asks to do with the nodes of the open Prefab.
	Arranging : [Place(Str), Duplicate, Delete, NewGroup]

	## A row of the Tree that the person let go on the Group `to`, or below the rows
	## for the top level. `Arrange.move` says if the node can go there.
	Drop : [NoDrop, Drop({ path : Editor.Path, to : Editor.Path })]

	## Deletes the selected nodes with all that is in them.
	delete : Editor.Context -> List(Editor.Command)
	delete = |context| outermost(context.selection).map(|path| DeleteNode(path))

	## Adds a node that shows `asset`, as the last one of the top level, and
	## selects it. `at` is its place in the Prefab.
	place : Editor.Context, { asset : Str, at : Vec3.Vec3, ids : LocalIds } -> { commands : List(Editor.Command), ids : LocalIds }
	place = |{ prefab, .. }, { asset, at, ids }| {
		kind = if (asset.starts_with("prefab/")) Prefab(asset) else Draw({ mesh: asset, tint: Draw.default.tint, glow: Draw.default.glow, casts_shadow: Draw.default.casts_shadow })
		add_last(prefab, { name: Arrange.short(asset), kind, at, ids })
	}

	## Says if `asset` can go into the Prefab `open`. The host refuses a save with
	## a Prefab in itself.
	check : Manifest, { open : Str, asset : Str } -> [Allowed, NotLoaded, Refused(Str)]
	check = |manifest, { open, asset }| match manifest.find_first(|entry| entry.name == asset) {
		_ if asset == open => Refused("${Arrange.short(open)} cannot go into itself.")
		Err(NotFound) => NotLoaded
		Ok({ id: 0, .. }) => Refused("${asset} did not load.")
		Ok({ content: World(_), .. }) => Refused("${Arrange.short(asset)} is a World.")
		Ok(_) => match way_to(manifest, { open, asset, tried: [] }).way {
			[] => Allowed
			[first] => Refused("${Arrange.short(first)} has ${Arrange.short(open)} in it.")
			[first, .. as rest] => Refused("${Arrange.short(first)} has ${Arrange.short(open)} in it, through ${Str.join_with(rest.map(Arrange.short), " and ")}.")
		}
	}

	## The point of the ground in the middle of the view. If the ground is not
	## there or very far, it is the ground below the point that the camera looks at.
	spot : Camera.View, FreeCamera.Area -> Vec3.Vec3
	spot = |camera, { window, left, top, right, bottom }| {
		reach = Vec3.length(Vec3.sub(camera.target, camera.eye))
		on_ground = match Camera.unproject(camera, window, { x: (left + right) / 2.0, y: (top + bottom) / 2.0 }) {
			Ok({ origin, dir }) => {
				steps = -origin.y / dir.y
				if (dir.y != 0.0 and steps > 0.0 and steps < reach * 4.0) Vec3.add(origin, Vec3.scale(dir, steps)) else camera.target
			}
			Err(SeesNothing) => camera.target
		}
		hundredth = |value| (value * 100.0 + 0.5).div_floor_by(1.0) / 100.0
		{ x: hundredth(on_ground.x), y: 0.0, z: hundredth(on_ground.z) }
	}

	## Adds an empty Group as the last node of the top level and selects it. It is at
	## the origin, so what moves into it keeps its numbers.
	new_group : Editor.Context, LocalIds -> { commands : List(Editor.Command), ids : LocalIds }
	new_group = |{ prefab, .. }, ids| add_last(prefab, { name: "Group", kind: Group, at: Vec3.zero, ids })

	## Moves a node with all that is in it into the Group `to`, or to the top level
	## for an empty Path, as the last one there. The node keeps its place in the
	## Scene and becomes the selection. `Refused` says why it cannot, and `Stays` is a
	## move that changes nothing.
	move : Editor.Context, { path : Editor.Path, to : Editor.Path } -> [Stays, Moves(List(Editor.Command)), Refused(Str)]
	move = |{ prefab, .. }, { path, to }| {
		{ node, .. } = Editor.resolve(prefab, path) ?? return Stays
		if to == path or to == path.drop_last(1) {
			return Stays
		}
		group = if to.is_empty() {
			"the top level"
		} else {
			match Editor.resolve(prefab, to) {
				Ok({ node: { name, .. }, .. }) if to.starts_with(path) => return Refused("${node.name} cannot go into ${name}, which is in it.")
				Ok({ node: { name, kind, .. }, .. }) => if (kind == Group) name else return Refused("${name} is not a Group.")
				Err(NotFound) => return Stays
			}
		}
		old = { pos: node.pos, rot: node.rot, scale: node.scale }
		found = Nodes.under(Nodes.world(prefab, to), { world: Nodes.world(prefab, path), old }) ?? return Refused("${group} has a scale of 0.")
		is_collider = match node.kind {
			Collider(_) => True
			_ => False
		}
		if is_collider and Vec3.length(Vec3.sub(found.pose.scale, node.scale)) > 0.001 {
			Refused("${node.name} is a Collider, so it has no scale to keep its size.")
		} else if found.shape == Slants and (is_collider or Editor.has_scale(node.kind)) {
			Refused("${node.name} is turned and ${group} is stretched, so ${node.name} would slant.")
		} else {
			change = { path, to, place: Last, pose: found.pose }
			Moves([MoveNode(change), Select([Branch.moved_path(change)])])
		}
	}

	## Puts a copy of each selected node right after it and selects the copies. A
	## copy has new ids and a name of its own, and the nodes in it keep theirs.
	duplicate : Editor.Context, LocalIds -> { commands : List(Editor.Command), ids : LocalIds }
	duplicate = |{ prefab, selection, .. }, ids| {
		made = outermost(selection).fold(
			{ prefab, ids, commands: [], paths: [] },
			|done, path| match Branch.of(prefab, path) {
				Ok({ nodes: [root, .. as rest], .. }) => {
					named = { ..root, name: free_name(root.name, beside(done.prefab, path)) }
					copy = with_new_ids([named].concat(rest), { ids: done.ids, nodes: done.prefab.nodes })
					branch = { nodes: copy.nodes, place: After(path) }
					{
						prefab: Branch.add(done.prefab, branch) ?? done.prefab,
						ids: copy.ids,
						commands: done.commands.append(AddNodes(branch)),
						paths: done.paths.concat(copy.nodes.take_first(1).map(|node| node.path)),
					}
				}
				_ => done
			},
		)
		{ commands: if (made.paths.is_empty()) [] else made.commands.append(Select(made.paths)), ids: made.ids }
	}

	## What `arranging` changes in the open Prefab, and the ids after it. A Place
	## waits for its asset in `Placing`, so it changes nothing here.
	run : Editor.Context, { arranging : [Nothing, Arrange(Arranging)], ids : LocalIds } -> { commands : List(Editor.Command), ids : LocalIds }
	run = |context, { arranging, ids }| match arranging {
		Arrange(Delete) => { commands: Arrange.delete(context), ids }
		Arrange(Duplicate) => Arrange.duplicate(context, ids)
		Arrange(NewGroup) => Arrange.new_group(context, ids)
		Arrange(Place(_)) | Nothing => { commands: [], ids }
	}

	## What a drop in the Tree changes, or the notice that says why it cannot.
	drop : Editor.Context, Drop -> { commands : List(Editor.Command), refused : List(Str) }
	drop = |context, dropped| match dropped {
		Drop(row) => match Arrange.move(context, row) {
			Moves(commands) => { commands, refused: [] }
			Refused(why) => { commands: [], refused: ["Not moved. ${why}"] }
			Stays => { commands: [], refused: [] }
		}
		NoDrop => { commands: [], refused: [] }
	}

	## The name of an asset without its folder.
	short : Str -> Str
	short = |name| name.split_last("/").map_ok(|{ after, .. }| after) ?? name
}

# Adds a node to the top level and selects it. It gets a number if a node there has its name.
add_last : Editor.Prefab, { name : Str, kind : Editor.Kind, at : Vec3.Vec3, ids : LocalIds } -> { commands : List(Editor.Command), ids : LocalIds }
add_last = |prefab, { name: wanted, kind, at, ids }| {
	{ ids: next, id } = ids.fresh(prefab.nodes)
	path = [id]
	taken = beside(prefab, path)
	name = if (taken.contains(wanted)) free_name(wanted, taken) else wanted
	{ commands: [AddNodes({ nodes: [new_node({ path, name, kind, pos: at })], place: Last }), Select([path])], ids: next }
}

new_node : { path : Editor.Path, name : Str, kind : Editor.Kind, pos : Vec3.Vec3 } -> Editor.Node
new_node = |{ path, name, kind, pos }| { path, name, kind, pos, tags: [], properties: [], rot: Quat.identity, scale: Vec3.one }

# The Prefabs from `asset` to `open`, without `open`. A Prefab that is in the way
# already has no other way out. `tried` keeps the walk from going there again.
way_to : Manifest, { open : Str, asset : Str, tried : List(Str) } -> { way : List(Str), tried : List(Str) }
way_to = |manifest, { open, asset, tried }| {
	places = match manifest.find_first(|entry| entry.name == asset).map_ok(|entry| entry.content) {
		Ok(Prefab(nodes)) | Ok(World({ nodes, .. })) => nodes.keep_oks(
			|node| match node.kind {
				Prefab(name) => Ok(name)
				_ => Err(Other)
			},
		)
		_ => []
	}
	if places.contains(open) {
		return { way: [asset], tried }
	}
	places.fold(
		{ way: [], tried: tried.append(asset) },
		|found, name| if !found.way.is_empty() or found.tried.contains(name) {
			found
		} else {
			next = way_to(manifest, { open, asset: name, tried: found.tried })
			{ way: if (next.way.is_empty()) [] else [asset].concat(next.way), tried: next.tried }
		},
	)
}

# The names of the nodes with the same parent as the one at `path`.
beside : Editor.Prefab, Editor.Path -> List(Str)
beside = |{ nodes, .. }, path| nodes.keep_if(|node| node.path.len() == path.len() and node.path.starts_with(path.drop_last(1))).map(|node| node.name)

# The nodes come parent first, so the new Path of a parent is there for its children.
with_new_ids : List(Editor.Node), { ids : LocalIds, nodes : List(Editor.Node) } -> { nodes : List(Editor.Node), ids : LocalIds }
with_new_ids = |branch, { ids, nodes }| {
	outside = branch.first().map_ok(|node| node.path.drop_last(1)) ?? []
	made = branch.fold(
		{ ids, ways: [{ from: outside, to: outside }], nodes: [] },
		|done, node| {
			{ ids: next, id } = done.ids.fresh(nodes)
			above = done.ways.find_last(|way| way.from == node.path.drop_last(1)).map_ok(|way| way.to) ?? outside
			path = above.append(id)
			{ ids: next, ways: done.ways.append({ from: node.path, to: path }), nodes: done.nodes.append({ ..node, path }) }
		},
	)
	{ nodes: made.nodes, ids: made.ids }
}

# "HouseA" and "HouseA 2" both give the lowest number from 2 that no other node has.
free_name : Str, List(Str) -> Str
free_name = |name, taken| {
	base = match name.split_last(" ") {
		Ok({ before, after }) if before.trim() != "" and after != "" and after.to_utf8().all(|digit| digit >= '0' and digit <= '9') => before
		_ => name
	}
	numbered = |number| {
		wanted = "${base} ${number.to_str()}"
		if (taken.contains(wanted)) numbered(number + 1) else wanted
	}
	numbered(2.U64)
}

# A node goes with the Group that holds it.
outermost : Editor.Selection -> Editor.Selection
outermost = |selection| selection.drop_if(|path| selection.any(|other| other != path and path.starts_with(other)))

## A node in a chosen Group is not in the list again, and a number that only starts the same is another node.
expect outermost([[2, 3], [1], [2], [2, 3, 4], [21]]) == [[1], [2], [21]]

## A copy gets the lowest free number from 2, in place of the number that the name has. A number with no space or no name before it belongs to the name.
expect [("HouseA", ["HouseA"]), ("HouseA 2", ["HouseA", "HouseA 2"]), ("Crate", ["Crate", "Crate 2", "Crate 4"]), ("Barrel2", []), ("Level B", []), (" 7", []), ("7", [])].map(|(name, taken)| free_name(name, taken)) == ["HouseA 2", "HouseA 3", "Crate 3", "Barrel2 2", "Level B 2", " 7 2", "7 2"]

# A Manifest where each Prefab places the ones after its name. An asset with the
# id 0 did not load.
files : List({ name : Str, id : U32, places : List(Str) }) -> Manifest
files = |entries| entries.map(
	|{ name, id, places }| {
		..ManifestEntry.empty,
		name,
		id,
		content: if (name.starts_with("prefab/")) Prefab(places.map_with_index(|place, index| new_node({ path: [index], name: "", kind: Prefab(place), pos: Vec3.zero }))) else Plain,
	},
)

## A Prefab that has the open one in it cannot go there, also through another one. The reason names the way. An asset that is not loaded must load first.
expect {
	manifest = files([
		{ name: "prefab/lane", id: 1, places: ["prefab/shed"] },
		{ name: "prefab/street", id: 2, places: ["prefab/tree", "prefab/lane"] },
		{ name: "prefab/town", id: 3, places: ["prefab/street", "prefab/street"] },
		{ name: "prefab/tree", id: 4, places: [] },
		{ name: "mesh/Barrel", id: 5, places: [] },
		{ name: "mesh/broken", id: 0, places: [] },
	])
	["mesh/Barrel", "prefab/tree", "mesh/Crate", "mesh/broken", "prefab/shed", "prefab/lane", "prefab/street", "prefab/town"].map(|asset| Arrange.check(manifest, { open: "prefab/shed", asset })) == [
		Allowed,
		Allowed,
		NotLoaded,
		Refused("mesh/broken did not load."),
		Refused("shed cannot go into itself."),
		Refused("lane has shed in it."),
		Refused("street has shed in it, through lane."),
		Refused("town has shed in it, through street and lane."),
	]
}

## The spot is where the middle of the view meets the ground. A view above the horizon has it in front of the eye, as far as the target.
expect {
	pane = { window: { width: 1000.0, height: 500.0 }, left: 0.0, top: 0.0, right: 1000.0, bottom: 500.0 }
	at = |{ eye, target }| Arrange.spot(Camera.look_at(eye, target), pane)
	[
		at({ eye: { x: 1.0, y: 10.0, z: 10.0 }, target: { x: 1.0, y: 5.0, z: 5.0 } }),
		at({ eye: { x: 0.0, y: 10.0, z: 10.0 }, target: { x: 0.0, y: 10.0, z: 2.0 } }),
		at({ eye: { x: 0.0, y: 10.0, z: 10.0 }, target: { x: 0.0, y: 16.0, z: 2.0 } }),
	] == [{ x: 1.0, y: 0.0, z: 0.0 }, { x: 0.0, y: 0.0, z: 2.0 }, { x: 0.0, y: 0.0, z: 2.0 }]
}

# A yard at x 10. The first of its Groups is as wide as 2 units for each one, the
# second is 3 wide and the third is flat. The crate stands outside with a jar in it.
yard : { crate : Editor.Pose, more : List(Editor.Node) } -> Editor.Prefab
yard = |{ crate, more }| {
	group = |path, name, scale| { ..new_node({ path, name, kind: Group, pos: { x: 10.0, y: 0.0, z: 0.0 } }), scale }
	{
		name: "prefab/yard",
		nodes: List.join([
			[
				{ ..group([1], "Even", Vec3.scale(Vec3.one, 2.0)), rot: Quat.from_yaw(quarter) },
				{ ..new_node({ path: [1, 4], name: "Barrel", kind: draw, pos: { x: 1.0, y: 0.0, z: 0.0 } }), rot: Quat.from_yaw(0.5) },
				group([2], "Wide", { x: 3.0, y: 1.0, z: 1.0 }),
				group([2, 5], "Shelf", Vec3.one),
				{ ..new_node({ path: [2, 5, 6], name: "Post", kind: draw, pos: { x: 2.0, y: 1.0, z: 0.0 } }), rot: Quat.from_yaw(0.5) },
				group([3], "Flat", { x: 1.0, y: 0.0, z: 1.0 }),
				{ ..new_node({ path: [7], name: "Crate", kind: Group, pos: crate.pos }), rot: crate.rot, scale: crate.scale },
				{ ..new_node({ path: [7, 8], name: "Jar", kind: draw, pos: { x: 0.0, y: 1.0, z: 0.5 } }), rot: Quat.from_axis_angle({ x: 1.0, y: 0.0, z: 1.0 }, 0.3) },
			],
			more,
		]),
	}
}

draw : Editor.Kind
draw = Draw({ mesh: "primitive/cube", tint: Draw.default.tint, glow: Draw.default.glow, casts_shadow: True })

quarter : F32
quarter = 3.1415927 / 2.0

straight : Editor.Pose
straight = { pos: { x: 10.0, y: 0.0, z: -4.0 }, rot: Quat.identity, scale: { x: 1.0, y: 2.0, z: 4.0 } }

moved : Editor.Prefab, { path : Editor.Path, to : Editor.Path } -> Try(Editor.Prefab, [Stayed(Str)])
moved = |prefab, way| match Arrange.move({ prefab, selection: [], theme: Editor.dark }, way) {
	Moves(commands) => Ok(commands.fold(prefab, Edits.apply))
	Refused(why) => Err(Stayed(why))
	Stays => Err(Stayed(""))
}

# Where the platform shows each node, by its own id. It does not use the maths of the Editor.
shown : Editor.Prefab -> List({ id : U64, pos : Vec3.Vec3, turned : Vec3.Vec3, scale : Vec3.Vec3 })
shown = |prefab| {
	entry = { ..ManifestEntry.empty, name: prefab.name, id: 1 }
	Nodes.placed([entry], prefab).map(|{ path, pos, rot, scale, .. }| { id: path.last() ?? 0, pos, turned: Quat.rotate({ x: 1.0, y: 2.0, z: 3.0 }, rot), scale })
}

# Err names the nodes that are somewhere else.
same_place : Editor.Prefab, { path : Editor.Path, to : Editor.Path } -> Try({}, [Stayed(Str), Elsewhere(List(U64))])
same_place = |prefab, way| {
	(before, after) = (shown(prefab), shown(moved(prefab, way)?))
	is_near = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.0005
	others = before.drop_if(|old| after.any(|new| new.id == old.id and is_near(new.pos, old.pos) and is_near(new.turned, old.turned) and is_near(new.scale, old.scale)))
	if (others.is_empty() and before.len() == after.len()) Ok({}) else Err(Elsewhere(others.map(|each| each.id)))
}

## A moved node gets the numbers of its place in the new parent, with no noise in the last digits. One that goes there and back has its old ones.
expect {
	before = yard({ crate: straight, more: [] })
	into = moved(before, { path: [7], to: [1] })?
	back = moved(into, { path: [1, 7], to: [] })?
	crate = |prefab, path| Editor.resolve(prefab, path).map_ok(|{ node: { pos, scale, .. }, .. }| { pos, scale })
	# The Group turns +x to -z and makes all twice as large.
	(crate(into, [1, 7]), crate(back, [7])) == (Ok({ pos: { x: 2.0, y: 0.0, z: 0.0 }, scale: { x: 0.5, y: 1.0, z: 2.0 } }), Ok({ pos: straight.pos, scale: straight.scale }))
}

## Each node keeps its place in the Scene, and so does all that is in it: into and out of a turned Group, a scaled one and one in another Group. A quarter turn goes into an uneven Group too, and so does a turn around the axis that the two equal sides share.
expect {
	turned = |rot| { ..straight, rot }
	tilted = Quat.from_axis_angle({ x: 1.0, y: 2.0, z: 0.5 }, 0.8)
	ways = [
		(straight, { path: [7], to: [1] }),
		(turned(tilted), { path: [7], to: [1] }),
		(straight, { path: [7], to: [2] }),
		(straight, { path: [7], to: [2, 5] }),
		(turned(Quat.from_yaw(quarter)), { path: [7], to: [2] }),
		(turned(Quat.from_axis_angle({ x: 1.0, y: 0.0, z: 0.0 }, 0.7)), { path: [7], to: [2, 5] }),
		(turned(tilted), { path: [1, 4], to: [] }),
		({ ..turned(tilted), scale: Vec3.scale(Vec3.one, 0.5) }, { path: [1], to: [7] }),
		# The host draws this post with no slant, and the top level can say what it draws.
		(straight, { path: [2, 5, 6], to: [] }),
		(straight, { path: [2, 5, 6], to: [1] }),
		(straight, { path: [2, 5], to: [] }),
	]
	ways.map(|(crate, way)| same_place(yard({ crate, more: [] }), way)) == List.repeat(Ok({}), ways.len())
}

## A turned node does not go into an uneven Group, also not when the uneven one is further out. Nothing goes into a flat one. The reason names both.
expect {
	turned = { ..straight, rot: Quat.from_yaw(0.5) }
	why = |crate, way| moved(yard({ crate, more: [] }), way).map_ok(|_| {})
	[why(turned, { path: [7], to: [2] }), why(turned, { path: [7], to: [2, 5] }), why(straight, { path: [1, 4], to: [2] }), why(straight, { path: [7], to: [3] })] == [
		Err(Stayed("Crate is turned and Wide is stretched, so Crate would slant.")),
		Err(Stayed("Crate is turned and Shelf is stretched, so Crate would slant.")),
		Err(Stayed("Barrel is turned and Wide is stretched, so Barrel would slant.")),
		Err(Stayed("Flat has a scale of 0.")),
	]
}

## A kind without a scale has only a place and a turn to keep, so a lamp goes anywhere. A Collider would change its size, so it stays.
expect {
	node = |kind| { ..new_node({ path: [9], name: "Part", kind, pos: straight.pos }), rot: Quat.from_yaw(0.5) }
	lamp = Light(Point({ pos: Vec3.zero, color: Draw.default.tint, range: 4.0 }))
	box = Collider(Box(Vec3.one))
	why = |kind, to| moved(yard({ crate: straight, more: [node(kind)] }), { path: [9], to }).map_ok(|prefab| shown(prefab).find_first(|each| each.id == 9).map_ok(|{ pos, .. }| Vec3.length(Vec3.sub(pos, straight.pos)) < 0.0005))
	[why(lamp, [2]), why(Marker, [2]), why(box, [7]), why(box, [1])] == [
		Ok(Ok(True)),
		Ok(Ok(True)),
		Err(Stayed("Part is a Collider, so it has no scale to keep its size.")),
		Err(Stayed("Part is a Collider, so it has no scale to keep its size.")),
	]
}

## A Group does not go into itself or into a node in it, and nothing goes into a node that is no Group. A move to the parent that it has changes nothing, so the order stays.
expect {
	before = yard({ crate: straight, more: [] })
	[([2], [2]), ([2], [2, 5]), ([7], [1, 4]), ([2, 5], [2]), ([7], []), ([7], [99]), ([99], [2])].map(|(path, to)| moved(before, { path, to }).map_ok(|_| {})) == [
		Err(Stayed("")),
		Err(Stayed("Wide cannot go into Shelf, which is in it.")),
		Err(Stayed("Barrel is not a Group.")),
		Err(Stayed("")),
		Err(Stayed("")),
		Err(Stayed("")),
		Err(Stayed("")),
	]
}
