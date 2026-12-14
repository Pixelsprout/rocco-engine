## The Streaming policy for one World. It picks the Chunks that the game
## loads and unloads from the player's position. Keep one Streaming state in the
## Model, make it with `init` in the World's `loaded`, call `update` each step
## and pass each Pack's `loaded` to `loaded`.
##
## The World sits at the identity pose, so square (0, 0) starts at the
## origin.
Streaming :: {
	load_radius : F32,
	unload_radius : F32,
	max_requests : U64,
	max_chunks : U64,
	world : Str,
	size : F32,
	squares : List(Streaming.Square),
	held : List(Held),
}.{

	## How a Streaming state picks Chunks:
	##
	## - `load_radius`: the policy wants a Chunk when the nearest point of its
	##   square lies within this many metres of the player. Set it to the fog
	##   end.
	## - `unload_radius`: the policy drops a Chunk when the nearest point of its
	##   square lies farther than this. `HalfChunkPastLoad`, the default, is
	##   the load radius plus half a Chunk. A radius below the load radius
	##   crashes in `init`.
	## - `max_requests`: the most Chunk Loads in flight. 4 by default.
	## - `max_chunks`: the most Chunks that are requested or resident at once.
	##   Size the mesh Capacity for it.
	Config := {
		load_radius : F32,
		unload_radius : [HalfChunkPastLoad, Radius(F32)] ?? HalfChunkPastLoad,
		max_requests : U64 ?? 4,
		max_chunks : U64,
	}

	## A square of the World's grid, by its column along `+x` and its row
	## along `+z`. Indices can be negative.
	Square : { column : I32, row : I32 }

	## The grid that the World's `loaded` gives: the chunk `size` in metres
	## and each square that has content, with `Tile` on a square that has a
	## Heightfield tile.
	Grid : { size : F32, squares : List({ column : I32, row : I32, tile : [Tile, NoTile] }) }

	## One Chunk to load or unload. `name` is its Asset name and its Pack
	## name, such as `chunk/world/3_-1`.
	Chunk : { name : Str, column : I32, row : I32 }

	## A Streaming state for the World whose Prefab is `world`, such as
	## `prefab/world`, with the grid from the World's `loaded`. It holds no
	## Chunk yet.
	init : Streaming.Config, { world : Str, grid : Streaming.Grid } -> Streaming
	init = |config, { world, grid }| {
		unload_radius = match config.unload_radius {
			HalfChunkPastLoad => config.load_radius + grid.size / 2.0
			Radius(radius) => radius
		}
		if unload_radius < config.load_radius {
			crash "Streaming.init: the unload radius must not be less than the load radius"
		}
		{
			load_radius: config.load_radius,
			unload_radius,
			max_requests: config.max_requests,
			max_chunks: config.max_chunks,
			world: world.drop_prefix("prefab/"),
			size: grid.size,
			squares: grid.squares.map(|{ column, row, .. }| { column, row }),
			held: [],
		}
	}

	## The Chunks to unload and to load for a player at `x`, `z`. Send each
	## Unload, then each Load, as Commands in that order, and keep the new
	## state. A Chunk past the unload radius unloads, and an Unload of a
	## Chunk that is still loading cancels it. The Loads come nearest first,
	## with the player's own square first. At `max_chunks`, each Load first
	## unloads the farthest resident Chunk beyond the load radius, or waits.
	update : Streaming, { x : F32, z : F32 } -> { stream : Streaming, unloads : List(Streaming.Chunk), loads : List(Streaming.Chunk) }
	update = |stream, { x, z }| {
		distance = |square| distance_to(stream, { square, x, z })
		var $kept = []
		var $dropped = []
		for chunk in stream.held {
			if distance(chunk.square) > stream.unload_radius {
				$dropped = $dropped.append(chunk)
			} else {
				$kept = $kept.append(chunk)
			}
		}
		kept = $kept
		player = {
			column: (x / stream.size).div_floor_by(1.0).to_i32_wrap(),
			row: (z / stream.size).div_floor_by(1.0).to_i32_wrap(),
		}
		wanted = stream.squares
			.keep_if(|square| distance(square) <= stream.load_radius and !kept.any(|chunk| chunk.square == square))
			.map(|square| { square, rank: if (square == player) Player else Other, distance: distance(square), centre: centre_distance(stream, { square, x, z }) })
			.sort_with(nearest_first)
		in_flight = kept.count_if(|chunk| chunk.status == Requested)
		var $evictable = kept
			.keep_if(|chunk| chunk.status == Resident and distance(chunk.square) > stream.load_radius)
			.map(|chunk| { chunk, distance: distance(chunk.square) })
			.sort_with(|a, b| compare(b.distance, a.distance))
			.map(|far| far.chunk)
		var $held = kept
		var $unloads = $dropped
		var $loads = []
		var $free = stream.max_requests - U64.min(in_flight, stream.max_requests)
		for candidate in wanted {
			if $free > 0 {
				room = if ($held.len() < stream.max_chunks) Room else match $evictable {
					[farthest, .. as rest] => {
						$held = $held.drop_if(|chunk| chunk.square == farthest.square)
						$unloads = $unloads.append(farthest)
						$evictable = rest
						Room
					}
					[] => Full
				}
				if room == Room {
					chunk = { square: candidate.square, name: Streaming.chunk_name({ world: stream.world, column: candidate.square.column, row: candidate.square.row }), status: Requested }
					$held = $held.append(chunk)
					$loads = $loads.append(chunk)
					$free = $free - 1
				} else {
					$free = 0
				}
			}
		}
		{ stream: { ..stream, held: $held }, unloads: $unloads.map(to_chunk), loads: $loads.map(to_chunk) }
	}

	## Marks the Chunk of the Pack `pack` as resident. Give it each Pack name
	## that `loaded` gets. A name that the state did not request changes
	## nothing.
	loaded : Streaming, Str -> Streaming
	loaded = |stream, pack| { ..stream, held: stream.held.map(|chunk| if (chunk.name == pack) { ..chunk, status: Resident } else chunk) }

	## The Asset name and Pack name of the Chunk of a square, such as
	## `chunk/world/3_-1`. `world` is the World's Prefab name, with or without
	## `prefab/`.
	chunk_name : { world : Str, column : I32, row : I32 } -> Str
	chunk_name = |{ world, column, row }| "chunk/${world.drop_prefix("prefab/")}/${column.to_str()}_${row.to_str()}"

	## Unloads every requested or loaded Chunk, such as when the player leaves
	## the World. Send each Unload as a Command. The next `update` starts
	## again from no Chunk.
	clear : Streaming -> { stream : Streaming, unloads : List(Streaming.Chunk) }
	clear = |stream| { stream: { ..stream, held: [] }, unloads: stream.held.map(to_chunk) }
}

Held : { square : Streaming.Square, name : Str, status : [Requested, Resident] }

to_chunk : Held -> Streaming.Chunk
to_chunk = |held| { name: held.name, column: held.square.column, row: held.square.row }

# The distance from the player to the nearest point of a square.
distance_to : Streaming, { square : Streaming.Square, x : F32, z : F32 } -> F32
distance_to = |stream, { square, x, z }| {
	left = square.column.to_f32() * stream.size
	near = square.row.to_f32() * stream.size
	dx = F32.max(0.0, F32.max(left - x, x - (left + stream.size)))
	dz = F32.max(0.0, F32.max(near - z, z - (near + stream.size)))
	(dx * dx + dz * dz).sqrt()
}

# Breaks ties between squares at the same nearest distance.
centre_distance : Streaming, { square : Streaming.Square, x : F32, z : F32 } -> F32
centre_distance = |stream, { square, x, z }| {
	dx = (square.column.to_f32() + 0.5) * stream.size - x
	dz = (square.row.to_f32() + 0.5) * stream.size - z
	(dx * dx + dz * dz).sqrt()
}

nearest_first : { square : Streaming.Square, rank : [Player, Other], distance : F32, centre : F32 }, { square : Streaming.Square, rank : [Player, Other], distance : F32, centre : F32 } -> [Before, Same, After]
nearest_first = |a, b| match (a.rank, b.rank) {
	(Player, Other) => Before
	(Other, Player) => After
	_ => [compare(a.distance, b.distance), compare(a.centre, b.centre), compare(a.square.row.to_f32(), b.square.row.to_f32()), compare(a.square.column.to_f32(), b.square.column.to_f32())]
		.find_first(|order| order != Same) ?? Same
}

compare : F32, F32 -> [Before, Same, After]
compare = |a, b| if (a < b) Before else if (a > b) After else Same

# A 5 by 5 block of 10 m squares around the origin, each with content.
block : Streaming.Grid
block = {
	size: 10.0,
	squares: [-2, -1, 0, 1, 2].join_map(|row| [-2, -1, 0, 1, 2].map(|column| { column, row, tile: Tile })),
}

names : List(Streaming.Chunk) -> List(Str)
names = |chunks| chunks.map(|chunk| chunk.name)

## A Chunk's name drops the World's prefab/ and keeps a negative index's sign.
expect [Streaming.chunk_name({ world: "prefab/world", column: 3, row: -1 }), Streaming.chunk_name({ world: "isle", column: -2, row: 0 })] == ["chunk/world/3_-1", "chunk/isle/-2_0"]

## The first update loads the player's square, then the nearest squares, up to four Loads.
expect {
	stream = Streaming.init({ load_radius: 12.0, max_chunks: 32 }, { world: "prefab/world", grid: block })
	{ unloads, loads, .. } = stream.update({ x: 5.0, z: 5.0 })
	unloads == [] and names(loads) == ["chunk/world/0_0", "chunk/world/0_-1", "chunk/world/-1_0", "chunk/world/1_0"]
}

world : Streaming.Config -> Streaming
world = |config| Streaming.init(config, { world: "prefab/world", grid: block })

# Marks every Chunk that the update loads as loaded.
arrive : { stream : Streaming, unloads : List(Streaming.Chunk), loads : List(Streaming.Chunk) } -> Streaming
arrive = |{ stream, loads, .. }| loads.fold(stream, |acc, chunk| acc.loaded(chunk.name))

## A player on the edge of two squares gets the square on the +x side first, then the square on the other side.
expect {
	{ loads, .. } = world({ load_radius: 12.0, max_chunks: 32 }).update({ x: 10.0, z: 5.0 })
	names(loads).take_first(2) == ["chunk/world/1_0", "chunk/world/0_0"]
}

## The policy wants a square when its nearest point lies within the load radius, even when its centre is far.
expect {
	{ loads, .. } = world({ load_radius: 7.1, max_requests: 9, max_chunks: 32 }).update({ x: 5.0, z: 5.0 })
	names(loads) == ["chunk/world/0_0", "chunk/world/0_-1", "chunk/world/-1_0", "chunk/world/1_0", "chunk/world/0_1", "chunk/world/-1_-1", "chunk/world/1_-1", "chunk/world/-1_1", "chunk/world/1_1"]
}

## A square with no content is never loaded.
expect {
	grid = { size: 10.0, squares: [{ column: 0, row: 0, tile: NoTile }, { column: 3, row: 0, tile: Tile }] }
	{ loads, .. } = Streaming.init({ load_radius: 100.0, max_chunks: 32 }, { world: "prefab/sea", grid }).update({ x: 15.0, z: 5.0 })
	names(loads) == ["chunk/sea/0_0", "chunk/sea/3_0"]
}

## A resident Chunk stays until its square lies past the unload radius, the load radius plus half a Chunk by default.
expect {
	start = arrive(world({ load_radius: 12.0, max_requests: 9, max_chunks: 32 }).update({ x: 5.0, z: 5.0 }))
	# Square (-1, 0) ends at x = 0.
	near = start.update({ x: 16.9, z: 5.0 })
	far = near.stream.update({ x: 17.1, z: 5.0 })
	!names(near.unloads).contains("chunk/world/-1_0") and names(far.unloads).contains("chunk/world/-1_0")
}

## A Radius in the Config sets the unload radius.
expect {
	start = arrive(world({ load_radius: 12.0, unload_radius: Radius(12.0), max_requests: 9, max_chunks: 32 }).update({ x: 5.0, z: 5.0 }))
	actual = [names(start.update({ x: 11.9, z: 5.0 }).unloads).contains("chunk/world/-1_0"), names(start.update({ x: 12.1, z: 5.0 }).unloads).contains("chunk/world/-1_0")]
	actual == [Bool.False, Bool.True]
}

## At most max_requests Chunk Loads are in flight, and each loaded frees one.
expect {
	first = world({ load_radius: 12.0, max_requests: 2, max_chunks: 32 }).update({ x: 5.0, z: 5.0 })
	waiting = first.stream.update({ x: 5.0, z: 5.0 })
	after_one = waiting.stream.loaded("chunk/world/0_0").update({ x: 5.0, z: 5.0 })
	actual = [names(first.loads), names(waiting.loads), names(after_one.loads)]
	actual == [["chunk/world/0_0", "chunk/world/0_-1"], [], ["chunk/world/-1_0"]]
}

## A Chunk Load in flight that falls past the unload radius is unloaded, and its request goes to the nearest wanted Chunk.
expect {
	first = world({ load_radius: 12.0, max_requests: 1, max_chunks: 32 }).update({ x: 5.0, z: 5.0 })
	moved = first.stream.update({ x: 25.0, z: 25.0 })
	names(moved.unloads) == ["chunk/world/0_0"] and names(moved.loads) == ["chunk/world/2_2"]
}

## A loaded for a Pack that the Stream did not request changes nothing.
expect {
	first = world({ load_radius: 12.0, max_requests: 1, max_chunks: 32 }).update({ x: 5.0, z: 5.0 })
	names(first.stream.loaded("chunk/world/2_2").loaded("prefab/world").update({ x: 5.0, z: 5.0 }).loads) == []
}

## At max_chunks the policy unloads the farthest resident Chunk beyond the load radius for each Load.
expect {
	start = arrive(world({ load_radius: 12.0, max_requests: 9, max_chunks: 5 }).update({ x: 5.0, z: 5.0 }))
	moved = start.update({ x: 15.0, z: 5.0 })
	names(moved.unloads) == ["chunk/world/-1_0"] and names(moved.loads) == ["chunk/world/1_-1"]
}

## At max_chunks with no resident Chunk beyond the load radius, the policy waits.
expect {
	first = world({ load_radius: 12.0, max_requests: 9, max_chunks: 5 }).update({ x: 5.0, z: 5.0 })
	again = arrive(first).update({ x: 5.0, z: 5.0 })
	names(first.loads).len() == 5 and again.unloads == [] and again.loads == []
}

## On a walk across the grid, requested plus resident Chunks never pass max_chunks.
expect {
	path = [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0].map(|step| { x: -25.0 + step * 4.0, z: -20.0 + step * 3.0 })
	walked = path.fold(
		{ stream: world({ load_radius: 12.0, max_requests: 3, max_chunks: 6 }), held: [], most: 0 },
		|acc, at| {
			{ stream, unloads, loads } = acc.stream.update(at)
			held = acc.held.drop_if(|name| names(unloads).contains(name)).concat(names(loads))
			{ stream: arrive({ stream, unloads, loads }), held, most: U64.max(acc.most, held.len()) }
		},
	)
	walked.most == 6
}

## clear unloads every requested or loaded Chunk, and the next update loads again.
expect {
	start = arrive(world({ load_radius: 12.0, max_requests: 3, max_chunks: 32 }).update({ x: 5.0, z: 5.0 }))
	requested = start.update({ x: 5.0, z: 5.0 })
	{ stream, unloads } = Streaming.clear(requested.stream)
	actual = [names(unloads), names(stream.update({ x: 5.0, z: 5.0 }).loads)]
	actual == [["chunk/world/0_0", "chunk/world/0_-1", "chunk/world/-1_0", "chunk/world/1_0", "chunk/world/0_1", "chunk/world/-1_-1"], ["chunk/world/0_0", "chunk/world/0_-1", "chunk/world/-1_0"]]
}
