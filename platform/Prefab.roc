import Vocabulary exposing [Manifest, PrefabKind, PrefabNode, Property, Quat, Vec3, WorldGrid]

## Reads the Prefabs that a Pack loads.
Prefab := [].{

	## A Prefab node with its Pose composed into the space given to
	## `Prefab.world`.
	##
	## - `path`: the ids from the placed Prefab's root to the node, through
	##   each nested Prefab. `Prefab.node_id(placed, path)` gives the id the
	##   host uses for it.
	## - `node`: the node as its own Prefab holds it, with its local Path and
	##   Pose.
	## - `pos`, `rot`, `scale`: the composed Pose.
	Placed : { path : List(U64), node : PrefabNode, pos : Vec3, rot : Quat, scale : Vec3 }

	## No move, no turn and a scale of 1. Give it to `Prefab.world` to get
	## Poses in the Prefab's own space, the space of a `Replace` Pose.
	identity : { pos : Vec3, rot : Quat, scale : Vec3 }
	identity = { pos: { x: 0.0, y: 0.0, z: 0.0 }, rot: no_turn, scale: { x: 1.0, y: 1.0, z: 1.0 } }

	## The nodes of the Prefab with this name, such as `prefab/tree`, in
	## pre-order with local Poses. A World gives its whole tree. A name that
	## is not in the Manifest, or that is not a Prefab, gives an empty list.
	nodes : Manifest, Str -> List(PrefabNode)
	nodes = |manifest, name| match manifest.find_first(|entry| entry.name == name) {
		Ok(entry) =>
			match entry.content {
				Prefab(found) => found
				World(found) => found.nodes
				_ => []
			}
		Err(NotFound) => []
	}

	## The grid of the World with this name, such as `prefab/world`: the
	## record that `Streaming.init` in the stream package takes. A name that
	## is not in the Manifest, or that is not a World, gives `Missing`.
	grid : Manifest, Str -> Try(WorldGrid, [Missing])
	grid = |manifest, name| match manifest.find_first(|entry| entry.name == name) {
		Ok(entry) =>
			match entry.content {
				World(found) => Ok(found.grid)
				_ => Err(Missing)
			}
		Err(NotFound) => Err(Missing)
	}

	## Every node of the Prefab named `name`, such as `prefab/yard`, placed at
	## `at`, in pre-order. A nested Prefab node comes first, then its own nodes. A
	## nested Prefab that is already being placed further up stops there: its
	## node is in the list and its nodes are not. A missing name gives an
	## empty list.
	world : Manifest, { name : Str, at : { pos : Vec3, rot : Quat, scale : Vec3 } } -> List(Prefab.Placed)
	world = |manifest, { name, at }| place(manifest, { name, outer: [], placement: at, chain: [name] })

	## The Placed nodes that carry `tag`, in the same order.
	tagged : List(Prefab.Placed), Str -> List(Prefab.Placed)
	tagged = |placed, tag| placed.keep_if(|each| each.node.tags.contains(tag))

	## The value of the property with this name on a node.
	property : PrefabNode, Str -> Try(Property, [Missing])
	property = |node, name| match node.properties.find_first(|each| each.name == name) {
		Ok(found) => Ok(found.value)
		Err(NotFound) => Err(Missing)
	}

	## The id of the node at `path` in the Prefab placed with id `placed`.
	## The host gives each expanded Draw, Collider and Speaker this id, so a
	## game can name one in a Change or a Query. SplitMix64 folds the placed
	## id and each Path id in order, then sets bit 63, which `Id.fresh`
	## never sets.
	node_id : U64, List(U64) -> U64
	node_id = |placed, path|
		path
			.fold(splitmix(placed), |hash, id| splitmix(hash.bitwise_xor(id)))
			.bitwise_or(reserved_bit)
}

# Keep in step with splitmix64 in engine/prefab_id.odin.
splitmix : U64 -> U64
splitmix = |seed| {
	z = seed.plus_wrap(0x9E3779B97F4A7C15)
	mixed = z.bitwise_xor(z.shr_zf_wrap(30)).times_wrap(0xBF58476D1CE4E5B9)
	mixed_again = mixed.bitwise_xor(mixed.shr_zf_wrap(27)).times_wrap(0x94D049BB133111EB)
	mixed_again.bitwise_xor(mixed_again.shr_zf_wrap(31))
}

reserved_bit : U64
reserved_bit = 9223372036854775808

Space : { pos : Vec3, rot : Quat, scale : Vec3 }

# `chain` holds the Prefabs being placed, outermost first. `open` holds the
# placement and then the composed Pose of each open ancestor by depth.
place : Manifest, { name : Str, outer : List(U64), placement : Space, chain : List(Str) } -> List(Prefab.Placed)
place = |manifest, { name, outer, placement, chain }| {
	var $placed = []
	var $open = [placement]
	for node in Prefab.nodes(manifest, name) {
		depth = node.path.len()
		if depth == 0 {
			crash "Prefab.world: a node has an empty path"
		}
		parent = match $open.get(depth - 1) {
			Ok(found) => found
			Err(OutOfBounds) => crash "Prefab.world: a node comes before its parent"
		}
		pose = compose(parent, { pos: node.pos, rot: node.rot, scale: node.scale })
		path = outer.concat(node.path)
		$open = $open.take_first(depth).append(pose)
		nested = match node.kind {
			Prefab(inner) =>
				if chain.contains(inner) {
					[]
				} else {
					place(manifest, { name: inner, outer: path, placement: pose, chain: chain.append(inner) })
				}
			_ => []
		}
		$placed = $placed.append({ path, node, pos: pose.pos, rot: pose.rot, scale: pose.scale }).concat(nested)
	}
	$placed
}

# Keep in step with prefab_compose in engine/prefab_expand.odin. The scale
# is exact when the child's turn maps axes onto axes.
compose : Space, Space -> Space
compose = |parent, child| {
	moved = rotate(parent.rot, times(parent.scale, child.pos))
	stretch = |axis| length(times(parent.scale, rotate(child.rot, axis)))
	{
		pos: { x: parent.pos.x + moved.x, y: parent.pos.y + moved.y, z: parent.pos.z + moved.z },
		rot: mul(parent.rot, child.rot),
		scale: times(
			child.scale,
			{
				x: stretch({ x: 1.0, y: 0.0, z: 0.0 }),
				y: stretch({ x: 0.0, y: 1.0, z: 0.0 }),
				z: stretch({ x: 0.0, y: 0.0, z: 1.0 }),
			},
		),
	}
}

# The Hamilton product: `b` first, then `a`.
mul : Quat, Quat -> Quat
mul = |a, b| {
	x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
	y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
	z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
	w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
}

rotate : Quat, Vec3 -> Vec3
rotate = |q, v| {
	t = { x: 2.0 * (q.y * v.z - q.z * v.y), y: 2.0 * (q.z * v.x - q.x * v.z), z: 2.0 * (q.x * v.y - q.y * v.x) }
	{
		x: v.x + q.w * t.x + q.y * t.z - q.z * t.y,
		y: v.y + q.w * t.y + q.z * t.x - q.x * t.z,
		z: v.z + q.w * t.z + q.x * t.y - q.y * t.x,
	}
}

times : Vec3, Vec3 -> Vec3
times = |a, b| { x: a.x * b.x, y: a.y * b.y, z: a.z * b.z }

length : Vec3 -> F32
length = |v| (v.x * v.x + v.y * v.y + v.z * v.z).sqrt()

no_turn : Quat
no_turn = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }

## The Prefab's own Group, with an empty Path.
expect Prefab.node_id(1, []) == 10451216379200822465

## One Path id.
expect Prefab.node_id(1, [2]) == 13608149317741381227

## Two Path ids.
expect Prefab.node_id(1, [2, 3]) == 15020427595393229491

## The largest placed id and a zero Path id.
expect Prefab.node_id(18446744073709551615, [0]) == 15979346143236747575

## Every node id sets bit 63.
expect {
	ids = [
		Prefab.node_id(0, []),
		Prefab.node_id(1, []),
		Prefab.node_id(1, [2]),
		Prefab.node_id(1, [2, 3]),
		Prefab.node_id(18446744073709551615, [0]),
	]
	ids.all(|id| id.bitwise_and(reserved_bit) == reserved_bit)
}

## The order of the Path ids changes the id.
expect Prefab.node_id(1, [2, 3]) != Prefab.node_id(1, [3, 2])

## The identity Pose.
expect Prefab.identity == { pos: { x: 0.0, y: 0.0, z: 0.0 }, rot: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, scale: { x: 1.0, y: 1.0, z: 1.0 } }

## `nodes` finds a Prefab by name.
expect Prefab.nodes(yard, "prefab/outer").map(|each| each.path) == [[1], [1, 2], [1, 3]]

## `nodes` gives nothing for a missing name or an asset that is not a Prefab.
expect Prefab.nodes(yard, "prefab/none").is_empty() and Prefab.nodes(yard, "mesh/box").is_empty()

## A World gives its tree to `nodes` and `world`, and its grid to `grid`.
expect {
	field = [{ ..fake_entry("prefab/field", []), content: World({ nodes: [fake_node({ path: [5], kind: Marker, pos: origin, rot: no_turn, scale: unit })], grid: field_grid }) }]
	Prefab.nodes(field, "prefab/field").map(|each| each.path) == [[5]] and Prefab.world(field, { name: "prefab/field", at: placement }).len() == 1 and Prefab.grid(field, "prefab/field") == Ok(field_grid)
}

## `grid` gives Missing for a plain Prefab and a missing name.
expect Prefab.grid(yard, "prefab/outer") == Err(Missing) and Prefab.grid(yard, "prefab/none") == Err(Missing)

## `world` walks nested Prefabs in pre-order with full Paths.
expect Prefab.world(yard, { name: "prefab/outer", at: placement }).map(|each| each.path) == [[1], [1, 2], [1, 2, 7], [1, 3]]

## A node inside a nested Prefab has three Path ids and keeps its own node.
expect {
	draws = Prefab.world(yard, { name: "prefab/outer", at: placement }).keep_if(|each| each.node.name == "box")
	draws.map(|each| each.path) == [[1, 2, 7]] and draws.map(|each| each.node.path) == [[7]]
}

## `world` composes two levels with a non-uniform scale and quarter turns.
expect {
	placed = Prefab.world(yard, { name: "prefab/outer", at: placement })
	expected = [
		{ pos: { x: 10.0, y: 2.0, z: 0.0 }, rot: no_turn, scale: { x: 1.0, y: 2.0, z: 3.0 } },
		{ pos: { x: 11.0, y: 2.0, z: 0.0 }, rot: quarter_y, scale: { x: 6.0, y: 2.0, z: 1.0 } },
		{ pos: { x: 11.0, y: 4.0, z: -6.0 }, rot: { x: 0.5, y: 0.5, z: -0.5, w: 0.5 }, scale: { x: 6.0, y: 1.0, z: 4.0 } },
		{ pos: { x: 10.0, y: 2.0, z: 3.0 }, rot: no_turn, scale: { x: 1.0, y: 2.0, z: 3.0 } },
	]
	placed.len() == expected.len() and placed.map2(expected, is_near).all(|each| each)
}

## `world` with `identity` gives Poses in the Prefab's own space.
expect {
	draws = Prefab.world(yard, { name: "prefab/inner", at: Prefab.identity })
	draws.map2([{ pos: { x: 1.0, y: 1.0, z: 0.0 }, rot: quarter_x, scale: { x: 1.0, y: 1.0, z: 2.0 } }], is_near) == [True]
}

## A missing name gives no nodes, and a missing nested Prefab keeps only its node.
expect {
	broken = [fake_entry("prefab/broken", [fake_node({ path: [4], kind: Prefab("prefab/none"), pos: origin, rot: no_turn, scale: unit })])]
	Prefab.world(yard, { name: "prefab/none", at: placement }).is_empty() and Prefab.world(broken, { name: "prefab/broken", at: placement }).map(|each| each.path) == [[4]]
}

## A cycle stops at the first repeat of a Prefab on the chain.
expect {
	cycle = [
		fake_entry("prefab/a", [fake_node({ path: [1], kind: Prefab("prefab/b"), pos: origin, rot: no_turn, scale: unit })]),
		fake_entry("prefab/b", [fake_node({ path: [2], kind: Prefab("prefab/a"), pos: origin, rot: no_turn, scale: unit })]),
		fake_entry("prefab/self", [fake_node({ path: [3], kind: Prefab("prefab/self"), pos: origin, rot: no_turn, scale: unit })]),
	]
	Prefab.world(cycle, { name: "prefab/a", at: placement }).map(|each| each.path) == [[1], [1, 2]] and Prefab.world(cycle, { name: "prefab/self", at: placement }).map(|each| each.path) == [[3]]
}

## `world` composes three levels, and each Path runs through all of them.
## prefab/top scales by 2 and prefab/middle turns a quarter about +y, which
## puts the leaf's +x on -z.
expect {
	levels = [
		fake_entry("prefab/top", [fake_node({ path: [1], kind: Prefab("prefab/middle"), pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: no_turn, scale: { x: 2.0, y: 2.0, z: 2.0 } })]),
		fake_entry("prefab/middle", [fake_node({ path: [2], kind: Prefab("prefab/leaf"), pos: { x: 0.0, y: 3.0, z: 0.0 }, rot: quarter_y, scale: unit })]),
		fake_entry("prefab/leaf", [fake_node({ path: [3], kind: Marker, pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: no_turn, scale: unit })]),
	]
	placed = Prefab.world(levels, { name: "prefab/top", at: Prefab.identity })
	double = { x: 2.0, y: 2.0, z: 2.0 }
	expected = [
		{ pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: no_turn, scale: double },
		{ pos: { x: 1.0, y: 6.0, z: 0.0 }, rot: quarter_y, scale: double },
		{ pos: { x: 1.0, y: 6.0, z: -2.0 }, rot: quarter_y, scale: double },
	]
	placed.map(|each| each.path) == [[1], [1, 2], [1, 2, 3]] and placed.map2(expected, is_near) == [True, True, True]
}

## A walk that enters a cycle from outside it stops at the first repeat, and
## the nodes after the cycle still come.
expect {
	entered = [
		fake_entry(
			"prefab/entry",
			[
				fake_node({ path: [1], kind: Prefab("prefab/a"), pos: origin, rot: no_turn, scale: unit }),
				fake_node({ path: [2], kind: Marker, pos: origin, rot: no_turn, scale: unit }),
			],
		),
		fake_entry("prefab/a", [fake_node({ path: [3], kind: Prefab("prefab/b"), pos: origin, rot: no_turn, scale: unit })]),
		fake_entry("prefab/b", [fake_node({ path: [4], kind: Prefab("prefab/a"), pos: origin, rot: no_turn, scale: unit })]),
	]
	Prefab.world(entered, { name: "prefab/entry", at: placement }).map(|each| each.path) == [[1], [1, 3], [1, 3, 4], [2]]
}

## The same Prefab placed twice side by side is not a cycle.
expect {
	twice = [
		fake_entry(
			"prefab/pair",
			[
				fake_node({ path: [1], kind: Prefab("prefab/inner"), pos: origin, rot: no_turn, scale: unit }),
				fake_node({ path: [2], kind: Prefab("prefab/inner"), pos: origin, rot: no_turn, scale: unit }),
			],
		),
		inner,
	]
	Prefab.world(twice, { name: "prefab/pair", at: placement }).map(|each| each.path) == [[1], [1, 7], [2], [2, 7]]
}

## `tagged` keeps the Placed nodes with the tag in their order.
expect Prefab.tagged(Prefab.world(yard, { name: "prefab/outer", at: placement }), "spawn").map(|each| each.path) == [[1, 2, 7], [1, 3]]

## `property` finds a value by name and reports a missing name.
expect {
	marker = fake_node({ path: [3], kind: Marker, pos: origin, rot: no_turn, scale: unit })
	lamp = { ..marker, properties: [{ name: "lit", value: Bool(True) }, { name: "colour", value: Asset("image/glow") }] }
	Prefab.property(lamp, "colour") == Ok(Asset("image/glow")) and Prefab.property(lamp, "dim") == Err(Missing)
}

field_grid : WorldGrid
field_grid = { size: 8.0, squares: [{ column: -1, row: 0, tile: NoTile }] }

origin : Vec3
origin = { x: 0.0, y: 0.0, z: 0.0 }

unit : Vec3
unit = { x: 1.0, y: 1.0, z: 1.0 }

half_root : F32
half_root = 0.70710677

quarter_x : Quat
quarter_x = { x: half_root, y: 0.0, z: 0.0, w: half_root }

quarter_y : Quat
quarter_y = { x: 0.0, y: half_root, z: 0.0, w: half_root }

placement : { pos : Vec3, rot : Quat, scale : Vec3 }
placement = { pos: { x: 10.0, y: 0.0, z: 0.0 }, rot: no_turn, scale: { x: 1.0, y: 2.0, z: 3.0 } }

fake_node : { path : List(U64), kind : PrefabKind, pos : Vec3, rot : Quat, scale : Vec3 } -> PrefabNode
fake_node = |{ path, kind, pos, rot, scale }| { path, name: "", tags: [], properties: [], pos, rot, scale, kind }

fake_entry : Str, List(PrefabNode) -> { name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, bounds : { min : Vec3, max : Vec3 }, clips : List({ name : Str, id : U32, duration : F32 }), scatters : List(Vocabulary.ChunkScatter), content : [Plain, Prefab(List(PrefabNode)), World({ nodes : List(PrefabNode), grid : WorldGrid }), Heightfield(Vocabulary.Heightfield)] }
fake_entry = |name, prefab_nodes| { name, id: 1, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Prefab(prefab_nodes) }

# Two levels: prefab/outer places prefab/inner with a quarter turn about +y,
# and prefab/inner turns its Draw a quarter about +x. The expected numbers
# are shared with the Odin test in engine/prefab_expand_test.odin.
inner = fake_entry(
	"prefab/inner",
	[
		{ ..fake_node({ path: [7], kind: Draw({ mesh: "mesh/box", tint: { r: 1.0, g: 1.0, b: 1.0 }, glow: { r: 0.0, g: 0.0, b: 0.0 }, casts_shadow: Bool.True }), pos: { x: 1.0, y: 1.0, z: 0.0 }, rot: quarter_x, scale: { x: 1.0, y: 1.0, z: 2.0 } }), name: "box", tags: ["spawn"] },
	],
)

yard : Manifest
yard = [
	fake_entry(
		"prefab/outer",
		[
			fake_node({ path: [1], kind: Group, pos: { x: 0.0, y: 1.0, z: 0.0 }, rot: no_turn, scale: unit }),
			fake_node({ path: [1, 2], kind: Prefab("prefab/inner"), pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: quarter_y, scale: { x: 2.0, y: 1.0, z: 1.0 } }),
			{ ..fake_node({ path: [1, 3], kind: Marker, pos: { x: 0.0, y: 0.0, z: 1.0 }, rot: no_turn, scale: unit }), tags: ["spawn", "lamp"] },
		],
	),
	inner,
	{ name: "mesh/box", id: 9, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain },
]

is_near : Prefab.Placed, { pos : Vec3, rot : Quat, scale : Vec3 } -> Bool
is_near = |placed, want| {
	close = |a, b| (a - b).abs() < 0.0001
	close(placed.pos.x, want.pos.x) and close(placed.pos.y, want.pos.y) and close(placed.pos.z, want.pos.z)
		and close(placed.rot.x, want.rot.x) and close(placed.rot.y, want.rot.y) and close(placed.rot.z, want.rot.z) and close(placed.rot.w, want.rot.w)
		and close(placed.scale.x, want.scale.x) and close(placed.scale.y, want.scale.y) and close(placed.scale.z, want.scale.z)
}
