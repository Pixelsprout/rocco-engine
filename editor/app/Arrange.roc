import FreeCamera
import LocalIds
import cam.Camera
import editor.Branch
import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Draw
import pf.Vocabulary exposing [Manifest]

## Changes which nodes the open Prefab has. Each one gives the Commands for the
## Shell, so one undo takes it back.
Arrange := [].{

	## Deletes the selected nodes with all that is in them.
	delete : Editor.Context -> List(Editor.Command)
	delete = |context| outermost(context.selection).map(|path| DeleteNode(path))

	## Adds a node that shows `asset`, as the last one of the top level, and
	## selects it. `at` is its place in the Prefab.
	place : Editor.Context, { asset : Str, at : Vec3.Vec3, ids : LocalIds } -> { commands : List(Editor.Command), ids : LocalIds }
	place = |{ prefab, .. }, { asset, at, ids }| {
		{ ids: next, id } = ids.fresh(prefab.nodes)
		path = [id]
		taken = beside(prefab, path)
		name = if (taken.contains(short(asset))) free_name(short(asset), taken) else short(asset)
		kind = if (asset.starts_with("prefab/")) Prefab(asset) else Draw({ mesh: asset, tint: Draw.default.tint, glow: Draw.default.glow, casts_shadow: Draw.default.casts_shadow })
		{ commands: [AddNodes({ nodes: [new_node({ path, name, kind, pos: at })], place: Last }), Select([path])], ids: next }
	}

	## Says if `asset` can go into the Prefab `open`. The host refuses a save with
	## a Prefab in itself.
	check : Manifest, { open : Str, asset : Str } -> [Allowed, NotLoaded, Refused(Str)]
	check = |manifest, { open, asset }| match manifest.find_first(|entry| entry.name == asset) {
		_ if asset == open => Refused("${short(open)} cannot go into itself.")
		Err(NotFound) => NotLoaded
		Ok({ id: 0, .. }) => Refused("${asset} did not load.")
		Ok({ content: World(_), .. }) => Refused("${short(asset)} is a World.")
		Ok(_) => match way_to(manifest, { open, asset, tried: [] }).way {
			[] => Allowed
			[first] => Refused("${short(first)} has ${short(open)} in it.")
			[first, .. as rest] => Refused("${short(first)} has ${short(open)} in it, through ${Str.join_with(rest.map(short), " and ")}.")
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
}

new_node : { path : Editor.Path, name : Str, kind : Editor.Kind, pos : Vec3.Vec3 } -> Editor.Node
new_node = |{ path, name, kind, pos }| { path, name, kind, pos, tags: [], properties: [], rot: Quat.identity, scale: Vec3.one }

short : Str -> Str
short = |name| name.split_last("/").map_ok(|{ after, .. }| after) ?? name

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

expect outermost([[2, 3], [1], [2], [2, 3, 4], [21]]) == [[1], [2], [21]]

expect [("HouseA", ["HouseA"]), ("HouseA 2", ["HouseA", "HouseA 2"]), ("Crate", ["Crate", "Crate 2", "Crate 4"]), ("Barrel2", []), ("Level B", []), (" 7", []), ("7", [])].map(|(name, taken)| free_name(name, taken)) == ["HouseA 2", "HouseA 3", "Crate 3", "Barrel2 2", "Level B 2", " 7 2", "7 2"]

# A Manifest where each Prefab places the ones after its name. An asset with the
# id 0 did not load.
files : List({ name : Str, id : U32, places : List(Str) }) -> Manifest
files = |entries| entries.map(
	|{ name, id, places }| {
		name,
		id,
		duration: 0.0,
		size: { w: 0, h: 0 },
		bounds: { min: Vec3.zero, max: Vec3.zero },
		clips: [],
		scatters: [],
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
