import Vocabulary
import Material

## Places static points from a Scatter asset.
Scatter := [].{

	## Start with a Scatter id from a Manifest.
	default : Vocabulary.Scatter
	default = { id: 0, scatter: 0, pos: { x: 0, y: 0, z: 0 }, rot: { x: 0, y: 0, z: 0, w: 1 }, tint: { r: 1, g: 1, b: 1 }, glow: { r: 0, g: 0, b: 0 }, casts_shadow: Bool.True, material: Material.default, shader_values: [] }

	## Find a Chunk's points by its full name. Missing entries give an empty list.
	## Positions use the World file's coordinates, including authored node poses.
	find : Vocabulary.Manifest, Str -> List(Vocabulary.ChunkScatter)
	find = |manifest, chunk| match manifest.find_first(|entry| entry.name == chunk) {
		Ok(entry) => entry.scatters
		Err(NotFound) => []
	}
}

## A Chunk returns only the points in its own square.
expect Scatter.find([], "chunk/ground/0_0") == []

expect {
	points = [{ scatter: "scatter/trees", meshes: [{ mesh: "lod/oak", points: [{ x: 1.0, y: 2.0, z: 3.0, yaw: 0.0, scale: 1.0 }] }] }]
	entry = { name: "chunk/ground/0_0", id: 1, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], content: Plain, scatters: points }
	Scatter.find([entry], "chunk/ground/0_0") == points and Scatter.find([entry], "chunk/ground/1_0") == []
}
