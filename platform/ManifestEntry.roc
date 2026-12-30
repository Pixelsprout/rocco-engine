import Vocabulary exposing [PrefabNode, Vec3, WorldGrid]

## Gives an entry of a Manifest for tests. The host builds the real ones.
ManifestEntry := [].{

	## An entry with no name, the id 0 and nothing in it. Start from it with a record update, and give the list of entries to `loaded` in a test.
	empty : { scatters : List(Vocabulary.ChunkScatter), name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, bounds : { min : Vec3, max : Vec3 }, clips : List({ name : Str, id : U32, duration : F32 }), content : [Plain, Prefab(List(PrefabNode)), World({ nodes : List(PrefabNode), grid : WorldGrid }), Heightfield(Vocabulary.Heightfield)] }
	empty = {
		name: "",
		id: 0,
		duration: 0.0,
		size: { w: 0, h: 0 },
		bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } },
		clips: [],
		scatters: [],
		content: Plain,
	}
}

## The empty entry can be in a Manifest, and it has no id.
expect {
	manifest : Vocabulary.Manifest
	manifest = [ManifestEntry.empty]
	manifest.map(|{ id, .. }| id) == [0]
}
