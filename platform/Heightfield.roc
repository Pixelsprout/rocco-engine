import Vocabulary exposing [Manifest]

## Reads the heightfields that a Pack loads.
Heightfield := [].{

	## A heightfield's grid in metres: the record that `Ground.heights` in the
	## collide package takes. `heights` is row-major, with `columns` heights
	## along `+x` for each of `rows` rows along `+z`, `cell` metres apart from
	## `origin`.
	Grid : { origin : { x : F32, z : F32 }, cell : F32, columns : U64, rows : U64, heights : List(F32) }

	## The grid of the heightfield with this name, such as
	## `heightfield/world`. A Chunk name, such as `chunk/world/0_0`, gives the
	## Chunk's Heightfield tile. A name that is not in the Manifest, that is
	## not a heightfield, or whose files did not load, gives `Missing`.
	find : Manifest, Str -> Try(Vocabulary.Heightfield, [Missing])
	find = |manifest, name| match manifest.find_first(|entry| entry.name == name) {
		Ok(entry) =>
			match entry.content {
				Heightfield(field) => Ok(field)
				_ => Err(Missing)
			}
		Err(NotFound) => Err(Missing)
	}

	## The grid in metres. Each height is `origin.y + value * scale`.
	grid : Vocabulary.Heightfield -> Heightfield.Grid
	grid = |field| {
		origin: { x: field.origin.x, z: field.origin.z },
		cell: field.cell,
		columns: field.columns,
		rows: field.rows,
		heights: field.values.map(|value| field.origin.y + value.to_f32() * field.scale),
	}
}

## A 2 by 2 grid gives its four heights from the origin height and the scale,
## up to the largest value.
expect Heightfield.grid(two_by_two) == { origin: { x: 3.0, z: -2.0 }, cell: 0.5, columns: 2, rows: 2, heights: [-1.0, -0.5, 0.0, 32766.5] }

## `find` gives the grid of a heightfield by name.
expect Heightfield.find(manifest, "heightfield/hill") == Ok(two_by_two)

## `find` gives Missing for a missing name, a Plain entry and a Prefab.
expect {
	actual = ["heightfield/none", "heightfield/broken", "prefab/yard"].map(|name| Heightfield.find(manifest, name))
	actual == [Err(Missing), Err(Missing), Err(Missing)]
}

two_by_two : Vocabulary.Heightfield
two_by_two = { columns: 2, rows: 2, cell: 0.5, scale: 0.5, origin: { x: 3.0, y: -1.0, z: -2.0 }, values: [0, 1, 2, 65535] }

# A heightfield whose files did not load keeps its name with `Plain`.
manifest : Manifest
manifest = [
	{ name: "prefab/yard", id: 1, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Prefab([]) },
	{ name: "heightfield/hill", id: 2, duration: 0.0, size: { w: 2, h: 2 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Heightfield(two_by_two) },
	{ name: "heightfield/broken", id: 0, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain },
]
