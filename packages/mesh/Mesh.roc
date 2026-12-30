## Turns mesh names into the mesh ids that a Draw carries.
Mesh := [].{

	## The name-to-id list that `loaded` gets for one Pack. It has the same
	## shape as `Vocabulary.Manifest`.
	Manifest : List({ name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, bounds : { min : { x : F32, y : F32, z : F32 }, max : { x : F32, y : F32, z : F32 } }, clips : List({ name : Str, id : U32, duration : F32 }), scatters : List({ scatter : Str, meshes : List({ mesh : Str, points : List({ x : F32, y : F32, z : F32, yaw : F32, scale : F32 }) }) }), content : [Plain, Prefab(List(PrefabNode)), World({ nodes : List(PrefabNode), grid : WorldGrid }), Heightfield(Heightfield)] })

	## One node of a Prefab in a Manifest entry. It has the same shape as
	## `Vocabulary.PrefabNode`.
	PrefabNode : { path : List(U64), name : Str, tags : List(Str), properties : List({ name : Str, value : Property }), pos : { x : F32, y : F32, z : F32 }, rot : { x : F32, y : F32, z : F32, w : F32 }, scale : { x : F32, y : F32, z : F32 }, kind : PrefabKind }

	## A typed value on a Prefab node. It has the same shape as
	## `Vocabulary.Property`.
	Property : [Bool(Bool), I64(I64), F32(F32), Str(Str), Vec3({ x : F32, y : F32, z : F32 }), Rgba({ r : F32, g : F32, b : F32, a : F32 }), Asset(Str)]

	## What a Prefab node is. It has the same shape as `Vocabulary.PrefabKind`.
	PrefabKind : [Scatter({ scatter : Str, tint : { r : F32, g : F32, b : F32 }, glow : { r : F32, g : F32, b : F32 }, casts_shadow : Bool }), Group, Draw({ mesh : Str, tint : { r : F32, g : F32, b : F32 }, glow : { r : F32, g : F32, b : F32 }, casts_shadow : Bool }), Light([Ambient({ r : F32, g : F32, b : F32 }), Directional({ dir : { x : F32, y : F32, z : F32 }, color : { r : F32, g : F32, b : F32 }, shadow : Bool }), Point({ pos : { x : F32, y : F32, z : F32 }, color : { r : F32, g : F32, b : F32 }, range : F32 })]), Collider([Box({ x : F32, y : F32, z : F32 }), Sphere(F32), Capsule({ radius : F32, half_height : F32 })]), Speaker({ sound : Str, gain : F32, pitch : F32, range : F32, repeat : [Loop, Once] }), Prefab(Str), Marker]

	## The squares of a World in a Manifest entry. It has the same shape as
	## `Vocabulary.WorldGrid`.
	WorldGrid : { size : F32, squares : List({ column : I32, row : I32, tile : [Tile, NoTile] }) }

	## A grid of heights in a Manifest entry. It has the same shape as
	## `Vocabulary.Heightfield`.
	Heightfield : { columns : U64, rows : U64, cell : F32, scale : F32, origin : { x : F32, y : F32, z : F32 }, values : List(U16) }

	## The meshes that the engine builds itself. Each fits the unit cube around
	## its origin. The plane faces up, and the cylinder stands on the y axis
	## with closed caps. Size one with the Draw's `scale`. A loaded file has no
	## tag. Give its `mesh/` name to `resolve`.
	Primitive : [Cube, Sphere, Plane, Cylinder]

	## The fixed mesh id of a Primitive: cube 1, sphere 2, plane 3, cylinder 4.
	## The Primitives load at startup and never unload, so you need no Pack.
	primitive : Primitive -> U32
	primitive = |p| match p {
		Cube => 1
		Sphere => 2
		Plane => 3
		Cylinder => 4
	}

	## The mesh id of a name in the Manifest, such as `"mesh/pip"`. Call it once, in `loaded`, and keep
	## the id in your Model. A name that the engine did not load gives 0, the
	## Fallback mesh, with no message.
	resolve : Manifest, Str -> U32
	resolve = |manifest, name| match List.find_first(manifest, |m| m.name == name) {
		Ok(m) => m.id
		Err(NotFound) => 0
	}

	## The Clip id of a Clip of a skinned mesh, by the mesh's name and the
	## Clip's name in the file. Call it once, in `loaded`, and keep the id in
	## your Model for a Draw's `pose`. A mesh or Clip name that is not in the
	## Manifest gives 0, which draws the bind pose, with no message.
	clip : Manifest, Str, Str -> U32
	clip = |manifest, mesh_name, clip_name| {
		clips = match List.find_first(manifest, |m| m.name == mesh_name) {
			Ok(m) => m.clips
			Err(NotFound) => []
		}
		match List.find_first(clips, |c| c.name == clip_name) {
			Ok(c) => c.id
			Err(NotFound) => 0
		}
	}

	## The duration in seconds of the Clip with this Clip id, the time of its
	## last key. Give it to `Pose.loop` to repeat the Clip. Clip id 0, or an id
	## that is not in the Manifest, gives 0.
	clip_duration : Manifest, U32 -> F32
	clip_duration = |manifest, clip_id| {
		clips = List.join_map(manifest, |m| m.clips)
		match List.find_first(clips, |c| c.id == clip_id and clip_id != 0) {
			Ok(c) => c.duration
			Err(NotFound) => 0.0
		}
	}

	## The time in seconds of the fade Clip at the same normalized phase as
	## `time` in the main Clip: `time / main duration * fade duration`. Give it
	## to a Pose's `fade_time` so that both Clips put the same foot down at the
	## same moment. A Clip id that is not in the Manifest, or a Clip with
	## duration 0, gives 0.
	synced_time : Manifest, U32, F32, U32 -> F32
	synced_time = |manifest, main_clip, time, fade_clip| {
		main_duration = clip_duration(manifest, main_clip)
		if (main_duration == 0.0) 0.0 else time / main_duration * clip_duration(manifest, fade_clip)
	}
}

# engine/mesh_test.odin pins the same primitive ids, so a change to the slot order fails a test on each side.
expect Mesh.primitive(Cube) == 1
expect Mesh.primitive(Sphere) == 2
expect Mesh.primitive(Plane) == 3
expect Mesh.primitive(Cylinder) == 4

empty_entry : { name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, bounds : { min : { x : F32, y : F32, z : F32 }, max : { x : F32, y : F32, z : F32 } }, clips : List({ name : Str, id : U32, duration : F32 }), scatters : List({ scatter : Str, meshes : List({ mesh : Str, points : List({ x : F32, y : F32, z : F32, yaw : F32, scale : F32 }) }) }), content : [Plain, Prefab(List(PrefabNode)), World({ nodes : List(PrefabNode), grid : WorldGrid }), Heightfield(Heightfield)] }
empty_entry = { name: "", id: 0, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }

manifest : Mesh.Manifest
manifest = [
	{ ..empty_entry, name: "mesh/sprout", id: 4 },
	{ ..empty_entry, name: "mesh/missing", id: 0 },
	{ ..empty_entry, name: "mesh/pip", id: 5, clips: [{ name: "Idle", id: 1, duration: 2.0 }, { name: "Walk", id: 2, duration: 1.0 }] },
	{ ..empty_entry, name: "mesh/crab", id: 6, clips: [{ name: "Walk", id: 3, duration: 0.5 }, { name: "Still", id: 4, duration: 0.0 }] },
]

expect Mesh.resolve(manifest, "mesh/sprout") == 4
expect Mesh.resolve(manifest, "mesh/missing") == 0
expect Mesh.resolve(manifest, "mesh/sprotu") == 0
expect Mesh.resolve([], "mesh/sprout") == 0

expect Mesh.clip(manifest, "mesh/pip", "Idle") == 1
expect Mesh.clip(manifest, "mesh/pip", "Walk") == 2
expect Mesh.clip(manifest, "mesh/crab", "Walk") == 3
expect Mesh.clip(manifest, "mesh/pip", "Run") == 0
expect Mesh.clip(manifest, "mesh/sprout", "Walk") == 0
expect Mesh.clip(manifest, "mesh/pi", "Walk") == 0

expect Mesh.clip_duration(manifest, 1) == 2.0
expect Mesh.clip_duration(manifest, 3) == 0.5
expect Mesh.clip_duration(manifest, 9) == 0.0
expect Mesh.clip_duration(manifest, 0) == 0.0
expect Mesh.clip_duration([], 1) == 0.0

expect Mesh.synced_time(manifest, 2, 0.25, 1) == 0.5
expect Mesh.synced_time(manifest, 1, 1.5, 3) == 0.375
expect Mesh.synced_time(manifest, 2, 0.0, 3) == 0.0
expect Mesh.synced_time(manifest, 9, 0.25, 1) == 0.0
expect Mesh.synced_time(manifest, 2, 0.25, 9) == 0.0
expect Mesh.synced_time(manifest, 0, 0.25, 1) == 0.0
expect Mesh.synced_time(manifest, 4, 0.25, 1) == 0.0
expect Mesh.synced_time(manifest, 2, 0.25, 4) == 0.0
