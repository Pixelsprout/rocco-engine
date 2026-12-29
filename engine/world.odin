package engine

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strconv"
import "core:strings"
import "system"

CHUNK_PREFIX :: "chunk/"
// The slack in a whole number of cells or squares, for f32 sidecars.
WORLD_WHOLE_SLACK :: 1e-3

// A Prefab with a chunks field that a Load named directly (ADR 0052). It
// lives while its Prefab is loaded. squares runs by row, then column, and
// square_of gives the square of each node of the Prefab, or -1 for a Group.
// The World holds one ref on its heightfield, or has 0. With tile_step above
// 0 it cuts into tiles of tile_step cells a side, and sample (0, 0) is the
// corner of square tile_corner.
World :: struct {
	prefab:      u32,
	name:        string,
	size:        f32,
	squares:     []World_Square,
	square_of:   []i32,
	heightfield: u32,
	tile_step:   int,
	tile_corner: [2]i32,
 far_ground: []Far_Ground_Piece,
 far_image: u32,
 far_placements: [dynamic]Draw_Transform,
}

// names are the asset names of the square's nodes, once each. They belong to
// the World's Prefab.
World_Square :: struct {
	column: i32,
	row:    i32,
	chunk:  string,
	names:  []string,
	tile:   bool,
}

// A Chunk that a loaded Pack holds. An empty name marks a free slot. The id
// of slot i is i + 1.
Chunk_Slot :: struct {
	name: string,
	refs: int,
}

@(private = "file")
Square_Cell :: struct {
	column: i32,
	row:    i32,
}

// Groups the World's nodes into squares by the origin of each node, with the
// World at the identity pose. A nested Prefab goes whole to its origin's
// square. A square that holds a whole Heightfield tile has content too. A
// World already in the list stays as it is.
world_add :: proc(p: ^Packs, prefab: u32, asset: ^Prefab_Asset) {
	if _, found := world_lookup(p, prefab); found {
		return
	}
	size := asset.chunk_size
	field_id := world_heightfield(p, asset)
	tile_step: int
	tile_corner: [2]i32
	tiles: [2]i32
	if field, has_field := heightfield_lookup(&p.heightfields, field_id); has_field {
		p.heightfields.refs[heightfield_slot(field_id)] += 1
		reason: string
		tile_step, tile_corner, reason = world_tile_cut(size, field)
		if reason != "" && asset.name not_in p.logged_tiles {
			p.logged_tiles[strings.clone(asset.name, p.allocator)] = {}
			system.eprintfln("World %q cannot cut %q into Heightfield tiles: %v; its loaded gives the whole grid", asset.name, field.name, reason)
		}
		if tile_step > 0 {
			tiles = {i32((field.columns - 1) / tile_step), i32((field.rows - 1) / tile_step)}
		}
	}
	spaces := make([]Prefab_Space, len(asset.nodes), context.temp_allocator)
	cells := make([]Square_Cell, len(asset.nodes), context.temp_allocator)
	found := make(map[Square_Cell]struct {}, context.temp_allocator)
	for node, i in asset.nodes {
		parent := Prefab_Space{rot = 1, scale = PREFAB_SCALE_ONE}
		if node.parent >= 0 {
			parent = spaces[node.parent]
		}
		local := Prefab_Space{node.pos, quaternion(w = node.rot[3], x = node.rot[0], y = node.rot[1], z = node.rot[2]), node.scale}
		spaces[i] = prefab_compose(parent, local)
		_,is_scatter:=node.kind.(Prefab_File_Scatter)
		if _, is_group := node.kind.(Prefab_File_Group); is_group || is_scatter {
			continue
		}
		cells[i] = {column = i32(math.floor(spaces[i].pos.x / size)), row = i32(math.floor(spaces[i].pos.z / size))}
		found[cells[i]] = {}
	}
	for row in 0 ..< tiles.y {
		for column in 0 ..< tiles.x {
			found[{column = tile_corner.x + column, row = tile_corner.y + row}] = {}
		}
	}
	order := make([dynamic]Square_Cell, 0, len(found), context.temp_allocator)
	for cell in found {
		append(&order, cell)
	}
	slice.sort_by(order[:], proc(a, b: Square_Cell) -> bool { return a.row < b.row || a.row == b.row && a.column < b.column })

	name := strings.trim_prefix(asset.name, PREFAB_PREFIX)
	world := World {
		prefab      = prefab,
		name        = strings.clone(name, p.allocator),
		size        = size,
		squares     = make([]World_Square, len(order), p.allocator),
		square_of   = make([]i32, len(asset.nodes), p.allocator),
		heightfield = field_id,
		tile_step   = tile_step,
		tile_corner = tile_corner,
	}
	names := make([][dynamic]string, len(order), context.temp_allocator)
	for cell, i in order {
		tile := [2]i32{cell.column, cell.row} - tile_corner
		world.squares[i] = {
			column = cell.column,
			row    = cell.row,
			chunk  = fmt.aprintf("%v%v/%v_%v", CHUNK_PREFIX, name, cell.column, cell.row, allocator = p.allocator),
			tile   = tile.x >= 0 && tile.x < tiles.x && tile.y >= 0 && tile.y < tiles.y,
		}
		names[i] = make([dynamic]string, context.temp_allocator)
	}
	for node, i in asset.nodes {
		_,is_scatter:=node.kind.(Prefab_File_Scatter)
		if _, is_group := node.kind.(Prefab_File_Group); is_group || is_scatter {
			world.square_of[i] = -1
			continue
		}
		square, _ := slice.binary_search_by(order[:], cells[i], proc(a, b: Square_Cell) -> slice.Ordering {
			if a.row != b.row { return .Less if a.row < b.row else .Greater }
			if a.column != b.column { return .Less if a.column < b.column else .Greater }
			return .Equal
		})
		world.square_of[i] = i32(square)
		node_asset := Prefab_Asset{nodes = asset.nodes[i:i + 1]}
		for asset_name in prefab_asset_names(node_asset, context.temp_allocator) {
			if !slice.contains(names[square][:], asset_name) {
				append(&names[square], asset_name)
			}
		}
	}
	for &square, i in world.squares {
		square.names = slice.clone(names[i][:], p.allocator)
	}
	far_ground_init(p, &world, asset.far_ground)
	append(&p.worlds, world)
	p.world_revision += 1
}

// The World whose Prefab has this id.
world_lookup :: proc(p: ^Packs, prefab: u32) -> (^World, bool) {
	if prefab == 0 {
		return nil, false
	}
	for &world in p.worlds {
		if world.prefab == prefab {
			return &world, true
		}
	}
	return nil, false
}

// Drops the World of a Prefab that unloads. Its Chunk Packs stay, and the
// first such drop of each World logs once.
world_drop :: proc(p: ^Packs, prefab: u32) {
	for &world, i in p.worlds {
		if world.prefab != prefab {
			continue
		}
		prefix := fmt.tprintf("%v%v/", CHUNK_PREFIX, world.name)
		for slot in p.chunks {
			if slot.refs == 0 || !strings.has_prefix(slot.name, prefix) {
				continue
			}
			if world.name not_in p.logged_world_unloads {
				p.logged_world_unloads[strings.clone(world.name, p.allocator)] = {}
				system.eprintfln("World \"%v%v\" unloads while a Pack holds its Chunk %q; the Chunk Packs stay and their nodes draw nothing", PREFAB_PREFIX, world.name, slot.name)
			}
			break
		}
		if world.heightfield != 0 {
			slot := heightfield_slot(world.heightfield)
			p.heightfields.refs[slot] -= 1
			if p.heightfields.refs[slot] == 0 {
				heightfield_table_remove(&p.heightfields, slot)
			}
		}
		world_destroy(p, &world)
		ordered_remove(&p.worlds, i)
		p.world_revision += 1
		return
	}
}

world_destroy :: proc(p: ^Packs, world: ^World) {
 far_ground_destroy(p, world)
	for square in world.squares {
		delete(square.chunk, p.allocator)
		delete(square.names, p.allocator)
	}
	delete(world.squares, p.allocator)
	delete(world.square_of, p.allocator)
	delete(world.name, p.allocator)
}

// Whether each square's Chunk is held by a loaded Pack, in the temp allocator.
world_resident :: proc(p: ^Packs, world: ^World) -> []bool {
	resident := make([]bool, len(world.squares), context.temp_allocator)
	for square, i in world.squares {
		id, found := chunk_find(p, square.chunk)
		resident[i] = found && p.chunks[id - 1].refs > 0
	}
	return resident
}

// The square of a Chunk id, while its World is loaded.
world_chunk_square :: proc(p: ^Packs, id: u32) -> (world: ^World, square: ^World_Square, ok: bool) {
	if id == 0 || int(id) > len(p.chunks) {
		return
	}
	world_name, column, row := chunk_name_parse(p.chunks[id - 1].name) or_return
	return world_square(p, world_name, column, row)
}

// The heightfield of a World that could not cut it into tiles, for a line of
// the World's Manifest. The name belongs to the heightfield.
world_whole_line :: proc(p: ^Packs, prefab: u32) -> (line: Manifest_Line, ok: bool) {
	world := world_lookup(p, prefab) or_return
	if world.tile_step > 0 {
		return
	}
	field := heightfield_lookup(&p.heightfields, world.heightfield) or_return
	return {name = field.name, id = world.heightfield}, true
}

// The Heightfield tile of a Manifest line that names a Chunk, with its values
// in the temp allocator.
world_line_tile :: proc(p: ^Packs, line: Manifest_Line) -> (tile: Heightfield, ok: bool) {
	if pack_kind(line.name) != .Chunk {
		return
	}
	world, square := world_chunk_square(p, line.id) or_return
	if !square.tile {
		return
	}
	field := heightfield_lookup(&p.heightfields, world.heightfield) or_return
	return world_tile(field, world, square^), true
}

// The tile shares its edge samples with each neighbour, so a query inside
// the square reads this tile alone. Its values live in the temp allocator.
world_tile :: proc(field: ^Heightfield, world: ^World, square: World_Square) -> Heightfield {
	side := world.tile_step + 1
	first_column := int(square.column - world.tile_corner.x) * world.tile_step
	first_row := int(square.row - world.tile_corner.y) * world.tile_step
	values := make([]u16, side * side, context.temp_allocator)
	for row in 0 ..< side {
		start := (first_row + row) * field.columns + first_column
		copy(values[row * side:][:side], field.values[start:][:side])
	}
	return {
		name    = square.chunk,
		columns = side,
		rows    = side,
		cell    = field.cell,
		scale   = field.scale,
		origin  = {f32(square.column) * world.size, field.origin.y, f32(square.row) * world.size},
		values  = values,
	}
}

// A heightfield cuts into tiles only when a square holds a whole number of
// cells and the origin lies on a square corner. reason, in the temp
// allocator, says why it does not.
world_tile_cut :: proc(size: f32, field: ^Heightfield) -> (step: int, corner: [2]i32, reason: string) {
	cells := size / field.cell
	if cells < 0.5 || !world_whole(cells) {
		return 0, {}, fmt.tprintf("chunks.size %v m is not a whole number of cells of %v m", size, field.cell)
	}
	at := [2]f32{field.origin.x / size, field.origin.z / size}
	if !world_whole(at.x) || !world_whole(at.y) {
		return 0, {}, fmt.tprintf("its origin (%v, %v) does not lie on a corner of the %v m squares", field.origin.x, field.origin.z, size)
	}
	return int(math.round(cells)), {i32(math.round(at.x)), i32(math.round(at.y))}, ""
}

chunk_find :: proc(p: ^Packs, name: string) -> (id: u32, found: bool) {
	for slot, i in p.chunks {
		if slot.name == name {
			return u32(i + 1), true
		}
	}
	return 0, false
}

// A Chunk keeps its id while a Pack holds it. A Chunk of an empty square or
// of a World that is not loaded gets id 0 and logs once, but a later Load
// tries it again, because the World can load in between.
chunk_asset_id :: proc(p: ^Packs, who, name: string) -> Held_Asset {
	if id, found := chunk_find(p, name); found {
		return {.Chunk, id}
	}
	reason := ""
	if world_name, column, row, parsed := chunk_name_parse(name); !parsed {
		reason = "which is not chunk/<world>/<column>_<row>"
	} else if _, _, has_square := world_square(p, world_name, column, row); !has_square {
		if _, has_world := world_by_name(p, world_name); has_world {
			reason = fmt.tprintf("but square (%v, %v) of World \"%v%v\" is empty", column, row, PREFAB_PREFIX, world_name)
		} else {
			reason = fmt.tprintf("but World \"%v%v\" is not loaded", PREFAB_PREFIX, world_name)
		}
	}
	if reason != "" {
		if name not_in p.logged_chunks {
			p.logged_chunks[strings.clone(name, p.allocator)] = {}
			system.eprintfln("%v names %q, %v; its id is 0", who, name, reason)
		}
		return {.Chunk, 0}
	}
	for &slot, i in p.chunks {
		if slot.name == "" {
			slot = {name = strings.clone(name, p.allocator)}
			return {.Chunk, u32(i + 1)}
		}
	}
	append(&p.chunks, Chunk_Slot{name = strings.clone(name, p.allocator)})
	return {.Chunk, u32(len(p.chunks))}
}

// Frees the slot of a Chunk that no Pack holds any more.
chunk_remove :: proc(p: ^Packs, id: u32) {
	slot := &p.chunks[id - 1]
	delete(slot.name, p.allocator)
	slot^ = {}
	p.world_revision += 1
}

// Splits chunk/<world>/<column>_<row>. The world part can hold "/".
chunk_name_parse :: proc(name: string) -> (world: string, column, row: i32, ok: bool) {
	rest := strings.trim_prefix(name, CHUNK_PREFIX)
	if len(rest) == len(name) {
		return
	}
	slash := strings.last_index_byte(rest, '/')
	if slash <= 0 {
		return
	}
	world = rest[:slash]
	cell := rest[slash + 1:]
	under := strings.index_byte(cell, '_')
	if under < 0 {
		return
	}
	c, c_ok := strconv.parse_i64_of_base(cell[:under], 10)
	r, r_ok := strconv.parse_i64_of_base(cell[under + 1:], 10)
	if !c_ok || !r_ok || c < i64(min(i32)) || c > i64(max(i32)) || r < i64(min(i32)) || r > i64(max(i32)) {
		return
	}
	return world, i32(c), i32(r), true
}

@(private = "file")
world_whole :: proc(x: f32) -> bool {
	return abs(x - math.round(x)) <= WORLD_WHOLE_SLACK
}

// The id of the heightfield that a World names, loaded if no Pack holds it.
// A name that cannot load logs once and gives 0, as an asset does.
@(private = "file")
world_heightfield :: proc(p: ^Packs, asset: ^Prefab_Asset) -> u32 {
	name := asset.heightfield
	if name == "" {
		return 0
	}
	if id, found := heightfield_table_find(&p.heightfields, name); found {
		return id
	}
	if name in p.logged_assets {
		return 0
	}
	// The read job of the World's Load failed, such as a fetch on the web.
	if name in p.uploads.failed {
		failed_name, failed_reason := delete_key(&p.uploads.failed, name)
		p.logged_assets[failed_name] = {}
		system.eprintfln("World %q names %q, which did not load: %v; its Chunks get no Heightfield tiles", asset.name, name, failed_reason)
		delete(failed_reason, p.allocator)
		return 0
	}
	if heightfield_table_full(&p.heightfields) {
		if name not_in p.logged_full {
			p.logged_full[strings.clone(name, p.allocator)] = {}
			system.eprintfln("World %q names %q, but %v; its Chunks get no Heightfield tiles", asset.name, name, heightfield_table_full_reason())
		}
		return 0
	}
	reason := fmt.tprintf("which is not in %v", pack_dirs_text(p, .Heightfield))
	if slice.contains(p.on_disk, name) {
		id, load_reason, ok := heightfield_load_file(&p.heightfields, pack_dir(p, .Heightfield, name), name)
		if ok {
			return id
		}
		reason = fmt.tprintf("which did not load: %v", load_reason)
	}
	p.logged_assets[strings.clone(name, p.allocator)] = {}
	system.eprintfln("World %q names %q, %v; its Chunks get no Heightfield tiles", asset.name, name, reason)
	return 0
}

@(private = "file")
world_by_name :: proc(p: ^Packs, name: string) -> (^World, bool) {
	for &world in p.worlds {
		if world.name == name {
			return &world, true
		}
	}
	return nil, false
}

world_square :: proc(p: ^Packs, world_name: string, column, row: i32) -> (world: ^World, square: ^World_Square, ok: bool) {
	world = world_by_name(p, world_name) or_return
	for &each in world.squares {
		if each.column == column && each.row == row {
			return world, &each, true
		}
	}
	return nil, nil, false
}
