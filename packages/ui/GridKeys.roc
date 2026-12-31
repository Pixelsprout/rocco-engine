## The keys that move a choice in a grid of cells: the arrows, Home, End, Page Up
## and Page Down. What a way means at an edge is up to the grid.
GridKeys := [].{

	## One move of the choice. `First` and `Last` are the ends of the grid.
	Way : [Left, Right, Up, Down, First, Last, PageBack, PageForward]

	## The key codes, for the `keys` of a KeyRepeat.
	codes : List(U16)
	codes = table.map(|{ code, .. }| code)

	## The ways of the key codes that fired.
	ways : List(U16) -> List(Way)
	ways = |fired| table.keep_if(|{ code, .. }| fired.contains(code)).map(|{ way, .. }| way)
}

# sokol's key codes. The package names no platform, so it cannot use its Key.
table : List({ code : U16, way : GridKeys.Way })
table = [
	{ code: 263, way: Left },
	{ code: 262, way: Right },
	{ code: 265, way: Up },
	{ code: 264, way: Down },
	{ code: 268, way: First },
	{ code: 269, way: Last },
	{ code: 266, way: PageBack },
	{ code: 267, way: PageForward },
]

## Each key has a way, and another key has none.
expect (GridKeys.codes.len(), GridKeys.ways([65, 264, 263])) == (8, [Left, Down])
