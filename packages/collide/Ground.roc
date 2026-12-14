import linalg.Vec3 as V
import Solids

## The height of the ground under a point, in the same step. A Ground is a
## function, so a game can write its own or combine the builders here.
Ground := [].{

	## Asked with `x`, `z` and a height `y`, a Ground answers the highest
	## surface at or below `y` under that point, with its unit normal. Ask
	## from above the foot, such as the foot plus the step height. Terrain is
	## solid all the way down, so `flat` and `heights` answer from any `y`.
	Ground : F32, F32, F32 -> Ground.Surface

	## What a Ground answers: the height and unit normal of a surface, or Miss.
	Surface : [Hit({ y : F32, normal : V.Vec3 }), Miss]

	## A level plane at height `y`.
	flat : F32 -> Ground.Ground
	flat = |y| |_x, _z, _from| Hit({ y, normal: up })

	## A grid of heights. `heights` is row-major: `columns` heights along `+x`
	## for each of `rows` rows along `+z`, `cell` metres apart from `origin`.
	## It has the shape of `Heightfield.Grid` in the platform.
	Grid : { origin : { x : F32, z : F32 }, cell : F32, columns : U64, rows : U64, heights : List(F32) }

	## Terrain from a Grid of heights. Between grid points the height blends
	## bilinearly. A point past the grid misses. A grid smaller than 2 by 2, or
	## a `heights` list of the wrong length, crashes here.
	heights : Ground.Grid -> Ground.Ground
	heights = |grid| {
		check_grid(grid, "Ground.heights")
		last_column = (grid.columns - 1).to_f32()
		last_row = (grid.rows - 1).to_f32()
		|x, z, _from| {
			along_x = (x - grid.origin.x) / grid.cell
			along_z = (z - grid.origin.z) / grid.cell
			if (along_x >= 0.0 and along_x <= last_column and along_z >= 0.0 and along_z <= last_row) blend(grid, { along_x, along_z }) else Miss
		}
	}

	## A square of a World's grid, by its column along `+x` and its row along
	## `+z`. Square (0, 0) starts at the grid origin, and indices can be
	## negative.
	Square : { column : I32, row : I32 }

	## The grid that a World's `loaded` gives: the chunk `size` in metres and
	## each square that has content, with `Tile` on a square that has a
	## Heightfield tile.
	WorldGrid : { size : F32, squares : List({ column : I32, row : I32, tile : [Tile, NoTile] }) }

	## What `tiles` gives: the Ground of the resident tiles, and `covers`,
	## which is false at a point whose square has a tile that is not resident.
	Tiled : { ground : Ground.Ground, covers : F32, F32 -> Bool }

	## Terrain from the resident Heightfield tiles of a World. `tiles` holds
	## the Grid of each resident square. A query finds its square from
	## `origin` by floor division, reads that one tile and blends as `heights`
	## does. A point on the edge of two squares belongs to the square on its
	## `+x` or `+z` side, and tiles that share their edge samples give the same
	## height there. A square with no resident tile misses. A tile that
	## `heights` would reject crashes here.
	##
	## The game asks the Ground only where `covers` is true, and holds the
	## player at a point where it is false, as at a wall. A square with no
	## tile in `grid` is always covered.
	tiles : { origin : { x : F32, z : F32 }, grid : Ground.WorldGrid, tiles : Dict(Ground.Square, Ground.Grid) } -> Ground.Tiled
	tiles = |{ origin, grid, tiles: resident }| {
		if !(grid.size > 0.0) {
			crash "Ground.tiles: the chunk size must be above zero"
		}
		for tile in resident.values() {
			check_grid(tile, "Ground.tiles")
		}
		square_at = |x, z| {
			column: ((x - origin.x) / grid.size).div_floor_by(1.0).to_i32_wrap(),
			row: ((z - origin.z) / grid.size).div_floor_by(1.0).to_i32_wrap(),
		}
		{
			ground: |x, z, _from| match resident.get(square_at(x, z)) {
				Ok(tile) => {
					# Clamped, so a point on the far edge of a square still reads its own tile.
					along_x = F32.max(0.0, F32.min((x - tile.origin.x) / tile.cell, (tile.columns - 1).to_f32()))
					along_z = F32.max(0.0, F32.min((z - tile.origin.z) / tile.cell, (tile.rows - 1).to_f32()))
					blend(tile, { along_x, along_z })
				}
				Err(KeyNotFound) => Miss
			},
			covers: |x, z| {
				square = square_at(x, z)
				match resident.get(square) {
					Ok(_) => Bool.True
					Err(KeyNotFound) => !grid.squares.any(|listed| listed.column == square.column and listed.row == square.row and listed.tile == Tile)
				}
			},
		}
	}

	## The tops of the Solids: the flat top of a box and the upper half of a
	## sphere. A top above the asked height misses, so a character can walk
	## under a platform.
	tops : Solids -> Ground.Ground
	tops = |solids| |x, z, from| {
		below = { min: { x, y: F32.lowest, z }, max: { x, y: from, z } }
		Solids.near(solids, below).fold(Miss, |best, solid| higher(best, top_of(solid, { x, z, from })))
	}

	## The higher answer of two Grounds at each point.
	highest : Ground.Ground, Ground.Ground -> Ground.Ground
	highest = |first, second| |x, z, from| higher(first(x, z, from), second(x, z, from))

	## The surface that a foot falling from height `from` to `to` at `x`, `z`
	## lands on, or Miss if it falls past `to` before it meets one. Ask it
	## after a fast fall, which can move the foot past a thin platform in one
	## step.
	sweep : Ground.Ground, { x : F32, z : F32, from : F32, to : F32 } -> Ground.Surface
	sweep = |ground, { x, z, from, to }| match ground(x, z, from) {
		Hit(hit) if hit.y >= to => Hit(hit)
		_ => Miss
	}
}

up : V.Vec3
up = { x: 0.0, y: 1.0, z: 0.0 }

higher : Ground.Surface, Ground.Surface -> Ground.Surface
higher = |a, b| match (a, b) {
	(Hit(first), Hit(second)) => if (second.y > first.y) b else a
	(Miss, _) => b
	(_, Miss) => a
}

top_of : Solids.Solid, { x : F32, z : F32, from : F32 } -> Ground.Surface
top_of = |solid, { x, z, from }| {
	answer = match solid {
		Box({ center, half_extents, yaw }) => {
			dx = x - center.x
			dz = z - center.z
			local_x = dx * yaw.cos() - dz * yaw.sin()
			local_z = dx * yaw.sin() + dz * yaw.cos()
			if (local_x.abs() <= half_extents.x and local_z.abs() <= half_extents.z) Hit({ y: center.y + half_extents.y, normal: up }) else Miss
		}
		Sphere({ center, radius }) => {
			dx = x - center.x
			dz = z - center.z
			rise_squared = radius * radius - dx * dx - dz * dz
			if rise_squared < 0.0 {
				Miss
			} else {
				rise = rise_squared.sqrt()
				Hit({ y: center.y + rise, normal: V.scale({ x: dx, y: rise, z: dz }, 1.0 / radius) })
			}
		}
	}
	match answer {
		Hit(hit) if hit.y <= from => answer
		_ => Miss
	}
}

check_grid : Ground.Grid, Str -> {}
check_grid = |grid, caller| {
	if grid.columns < 2 or grid.rows < 2 {
		crash "${caller}: the grid needs at least 2 columns and 2 rows"
	}
	if grid.heights.len() != grid.columns * grid.rows {
		crash "${caller}: heights must hold columns * rows values"
	}
}

# The surface at a point `along_x` and `along_z` cells from the grid origin,
# which must lie on the grid.
blend : Ground.Grid, { along_x : F32, along_z : F32 } -> Ground.Surface
blend = |grid, { along_x, along_z }| {
	# The last row and column belong to the cell before them.
	column = F32.min(along_x.div_floor_by(1.0), (grid.columns - 2).to_f32())
	row = F32.min(along_z.div_floor_by(1.0), (grid.rows - 2).to_f32())
	fx = along_x - column
	fz = along_z - row
	at = |dx, dz| match grid.heights.get((row.to_u64_wrap() + dz) * grid.columns + column.to_u64_wrap() + dx) {
		Ok(height) => height
		Err(OutOfBounds) => crash "Ground: a cell corner lies past the heights"
	}
	h00 = at(0, 0)
	h10 = at(1, 0)
	h01 = at(0, 1)
	h11 = at(1, 1)
	y = (h00 * (1.0 - fx) + h10 * fx) * (1.0 - fz) + (h01 * (1.0 - fx) + h11 * fx) * fz
	slope_x = ((h10 - h00) * (1.0 - fz) + (h11 - h01) * fz) / grid.cell
	slope_z = ((h01 - h00) * (1.0 - fx) + (h11 - h10) * fx) / grid.cell
	Hit({ y, normal: V.normalize({ x: -slope_x, y: 1.0, z: -slope_z }) })
}

is_near : V.Vec3, V.Vec3 -> Bool
is_near = |a, b| V.length(V.sub(a, b)) < 0.0001

is_hit_at : Ground.Surface, { y : F32, normal : V.Vec3 } -> Bool
is_hit_at = |answer, { y, normal }| match answer {
	Hit(hit) => (hit.y - y).abs() < 0.0001 and is_near(hit.normal, normal)
	Miss => Bool.False
}

## Flat ground answers its height at any point, even from below it.
expect {
	ground = Ground.flat(0.5)
	is_hit_at(ground(3.0, -2.0, 10.0), { y: 0.5, normal: up }) and is_hit_at(ground(3.0, -2.0, -4.0), { y: 0.5, normal: up })
}

ramp : Ground.Ground
ramp = Ground.heights({ origin: { x: 0.0, z: 0.0 }, cell: 2.0, columns: 3, rows: 2, heights: [0.0, 1.0, 2.0, 0.0, 1.0, 2.0] })

## A height grid answers its corner heights.
expect is_hit_at(ramp(4.0, 2.0, 9.0), { y: 2.0, normal: V.normalize({ x: -0.5, y: 1.0, z: 0.0 }) })

## Between corners a height grid blends the heights, and its normal leans back from the slope.
expect is_hit_at(ramp(1.0, 1.0, 9.0), { y: 0.5, normal: V.normalize({ x: -0.5, y: 1.0, z: 0.0 }) })

## A height grid blends on both axes.
expect {
	bump = Ground.heights({ origin: { x: 0.0, z: 0.0 }, cell: 1.0, columns: 2, rows: 2, heights: [0.0, 2.0, 0.0, 4.0] })
	is_hit_at(bump(0.25, 0.75, 9.0), { y: 0.875, normal: V.normalize({ x: -3.5, y: 1.0, z: -0.5 }) })
}

## A point past the edge of a height grid misses.
expect ramp(4.5, 1.0, 9.0) == Miss and ramp(1.0, -0.1, 9.0) == Miss

slab : Solids.Solid
slab = Box({ center: { x: 0.0, y: 1.45, z: 0.0 }, half_extents: { x: 1.0, y: 0.05, z: 1.0 }, yaw: 0.0 })

ball : Solids.Solid
ball = Sphere({ center: { x: 5.0, y: 1.0, z: 0.0 }, radius: 1.0 })

shelf : Ground.Ground
shelf = Ground.tops(Solids.build([slab, ball], 2.0))

## The top of a box answers from above it.
expect is_hit_at(shelf(0.5, -0.5, 3.0), { y: 1.5, normal: up })

## A point below the top of a box does not see the top.
expect shelf(0.5, -0.5, 1.45) == Miss and shelf(5.0, 0.0, 1.9) == Miss

## The top of a sphere curves, and its normal points out from the centre.
expect is_hit_at(shelf(5.0, 0.0, 3.0), { y: 2.0, normal: up }) and is_hit_at(shelf(5.6, 0.0, 3.0), { y: 1.8, normal: { x: 0.6, y: 0.8, z: 0.0 } })

## A turned box has its top where the turn puts it: its long local `+x` runs along (0.8, 0, -0.6).
expect {
	turned = Ground.tops(Solids.build([Box({ center: { x: 0.0, y: 0.5, z: 0.0 }, half_extents: { x: 2.0, y: 0.5, z: 0.25 }, yaw: 0.6435011 })], 2.0))
	is_hit_at(turned(1.2, -0.9, 3.0), { y: 1.0, normal: up }) and turned(1.2, 0.9, 3.0) == Miss
}

## The higher of two Grounds wins, and a miss in one leaves the other.
expect {
	ground = Ground.highest(Ground.flat(0.0), shelf)
	is_hit_at(ground(0.5, 0.5, 3.0), { y: 1.5, normal: up }) and is_hit_at(ground(0.5, 0.5, 1.0), { y: 0.0, normal: up }) and is_hit_at(ground(20.0, 0.0, 3.0), { y: 0.0, normal: up })
}

## A fast fall past a 0.1 m platform in one step lands on it.
expect {
	falling = { x: 0.3, z: 0.2, from: 2.0, to: 0.2 }
	is_hit_at(Ground.sweep(shelf, falling), { y: 1.5, normal: up }) and shelf(falling.x, falling.z, falling.to) == Miss
}

## A fall that stops above the platform does not reach it.
expect Ground.sweep(shelf, { x: 0.3, z: 0.2, from: 2.0, to: 1.7 }) == Miss

# Two 2 m squares at 1 m samples. The left tile's last column is 4 and the
# right tile's first column is 9, so a query that read both tiles would blend
# the two.
left_tile : Ground.Grid
left_tile = { origin: { x: 0.0, z: 0.0 }, cell: 1.0, columns: 3, rows: 3, heights: [0.0, 2.0, 4.0, 0.0, 2.0, 4.0, 0.0, 2.0, 4.0] }

right_tile : Ground.Grid
right_tile = { origin: { x: 2.0, z: 0.0 }, cell: 1.0, columns: 3, rows: 3, heights: [9.0, 9.0, 9.0, 9.0, 9.0, 9.0, 9.0, 9.0, 9.0] }

two_squares : Ground.Tiled
two_squares = Ground.tiles({
	origin: { x: 0.0, z: 0.0 },
	grid: { size: 2.0, squares: [{ column: 0, row: 0, tile: Tile }, { column: 1, row: 0, tile: Tile }] },
	tiles: Dict.empty().insert({ column: 0, row: 0 }, left_tile).insert({ column: 1, row: 0 }, right_tile),
})

## A query reads the one tile of its square and never its neighbour.
expect {
	{ ground, .. } = two_squares
	is_hit_at(ground(1.5, 1.0, 20.0), { y: 3.0, normal: V.normalize({ x: -2.0, y: 1.0, z: 0.0 }) }) and is_hit_at(ground(2.5, 1.0, 20.0), { y: 9.0, normal: up })
}

# A slope that rises 1 m for each metre along +x, cut into two tiles that
# share the samples at x = 2.
slope_tiles : Ground.Tiled
slope_tiles = Ground.tiles({
	origin: { x: 0.0, z: 0.0 },
	grid: { size: 2.0, squares: [{ column: 0, row: 0, tile: Tile }, { column: 1, row: 0, tile: Tile }] },
	tiles: Dict.empty()
		.insert({ column: 0, row: 0 }, { origin: { x: 0.0, z: 0.0 }, cell: 1.0, columns: 3, rows: 3, heights: [0.0, 1.0, 2.0, 0.0, 1.0, 2.0, 0.0, 1.0, 2.0] })
		.insert({ column: 1, row: 0 }, { origin: { x: 2.0, z: 0.0 }, cell: 1.0, columns: 3, rows: 3, heights: [2.0, 3.0, 4.0, 2.0, 3.0, 4.0, 2.0, 3.0, 4.0] }),
})

## A point on a shared edge gives the same height from either tile.
expect {
	{ ground, .. } = slope_tiles
	slope = { y: 2.0, normal: V.normalize({ x: -1.0, y: 1.0, z: 0.0 }) }
	is_hit_at(ground(2.0, 1.0, 20.0), slope) and is_hit_at(ground(1.99999, 1.0, 20.0), { ..slope, y: 1.99999 })
}

## A point on the far edge of a square belongs to the next square, so it misses while that square has no resident tile.
expect {
	{ ground, .. } = Ground.tiles({
		origin: { x: 0.0, z: 0.0 },
		grid: { size: 2.0, squares: [{ column: 0, row: 0, tile: Tile }] },
		tiles: Dict.empty().insert({ column: 0, row: 0 }, left_tile),
	})
	ground(1.0, 2.0, 20.0) == Miss and is_hit_at(ground(1.0, 1.99999, 20.0), { y: 2.0, normal: V.normalize({ x: -2.0, y: 1.0, z: 0.0 }) })
}

## Squares at negative indices read their own tiles.
expect {
	{ ground, .. } = Ground.tiles({
		origin: { x: 10.0, z: 10.0 },
		grid: { size: 2.0, squares: [{ column: -1, row: -2, tile: Tile }] },
		tiles: Dict.empty().insert({ column: -1, row: -2 }, { origin: { x: 8.0, z: 6.0 }, cell: 2.0, columns: 2, rows: 2, heights: [1.0, 1.0, 3.0, 3.0] }),
	})
	is_hit_at(ground(9.0, 7.0, 20.0), { y: 2.0, normal: V.normalize({ x: 0.0, y: 1.0, z: -1.0 }) }) and ground(11.0, 7.0, 20.0) == Miss
}

## covers is false at a square whose tile is pending, and true at a resident tile and at a square with no tile.
expect {
	{ ground, covers } = Ground.tiles({
		origin: { x: 0.0, z: 0.0 },
		grid: { size: 2.0, squares: [{ column: 0, row: 0, tile: Tile }, { column: 1, row: 0, tile: Tile }, { column: 0, row: 1, tile: NoTile }] },
		tiles: Dict.empty().insert({ column: 0, row: 0 }, left_tile),
	})
	actual = [covers(1.0, 1.0), covers(3.0, 1.0), covers(1.0, 3.0), covers(-5.0, -5.0)]
	actual == [Bool.True, Bool.False, Bool.True, Bool.True] and ground(3.0, 1.0, 20.0) == Miss
}
