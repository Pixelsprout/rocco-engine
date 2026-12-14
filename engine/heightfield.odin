package engine

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

HEIGHTFIELD_PREFIX :: "heightfield/"
@(rodata)
HEIGHTFIELD_SIDECAR_KEYS := [?]string{"cell", "scale", "origin"}

// The grid of a greyscale PNG and its sidecar. values is row-major: columns
// run along +x and rows along +z, with PNG row 0 first. The sample at column
// c and row r lies at origin + (c * cell, value * scale, r * cell). The host
// keeps it on the CPU only, for the Manifest.
Heightfield :: struct {
	name:    string,
	columns: int,
	rows:    int,
	cell:    f32,
	scale:   f32,
	origin:  [3]f32,
	values:  []u16,
}

// The field lives on the heap, so a pointer from heightfield_lookup stays
// valid while the slots grow.
Heightfield_Slot :: struct {
	field:      ^Heightfield,
	generation: u16,
}

// Slot 0 is no heightfield and is never filled. The slots grow with the
// asset count, up to SLOT_LIMIT, because no Launch capacity sizes them. refs
// has one count per slot for the Packs.
Heightfield_Table :: struct {
	slots:     [dynamic]Heightfield_Slot,
	free:      [dynamic]int,
	refs:      [dynamic]int,
	allocator: mem.Allocator,
}

// The import settings from a heightfield's sidecar file.
Heightfield_Sidecar :: struct {
	cell:   f32,
	scale:  f32,
	origin: [3]f32,
}

// Allocates nothing until the first heightfield arrives.
heightfield_table_init :: proc(t: ^Heightfield_Table, allocator: mem.Allocator) {
	t^ = {allocator = allocator}
	t.slots.allocator = allocator
	t.free.allocator = allocator
	t.refs.allocator = allocator
}

heightfield_table_destroy :: proc(t: ^Heightfield_Table) {
	for slot in t.slots {
		if slot.field != nil {
			heightfield_free(t, slot.field)
		}
	}
	delete(t.slots)
	delete(t.free)
	delete(t.refs)
}

// A heightfield id packs the slot and generation as a mesh id does.
heightfield_id :: proc(t: ^Heightfield_Table, slot: int) -> u32 {
	return u32(t.slots[slot].generation) << MESH_SLOT_BITS | u32(slot)
}

heightfield_slot :: proc(id: u32) -> int {
	return mesh_slot(id)
}

heightfield_table_full :: proc(t: ^Heightfield_Table) -> bool {
	return len(t.free) == 0 && len(t.slots) >= SLOT_LIMIT
}

heightfield_table_full_reason :: proc() -> string {
	return fmt.tprintf("the heightfield table is full at %v heightfields", SLOT_LIMIT - 1)
}

heightfield_table_find :: proc(t: ^Heightfield_Table, name: string) -> (id: u32, found: bool) {
	for slot, i in t.slots {
		if slot.field != nil && slot.field.name == name {
			return heightfield_id(t, i), true
		}
	}
	return 0, false
}

// Takes the field, whose name and values must come from t.allocator. The
// caller checks that the table is not full.
heightfield_table_add :: proc(t: ^Heightfield_Table, field: Heightfield) -> u32 {
	assert(!heightfield_table_full(t))
	if len(t.slots) == 0 {
		append(&t.slots, Heightfield_Slot{})
		append(&t.refs, 0)
	}
	slot: int
	if len(t.free) > 0 {
		slot = pop(&t.free)
	} else {
		slot = len(t.slots)
		append(&t.slots, Heightfield_Slot{})
		append(&t.refs, 0)
	}
	t.slots[slot].field = new_clone(field, t.allocator)
	return heightfield_id(t, slot)
}

// Frees the field and adds 1 to the slot's generation, so an id kept from
// it no longer finds a heightfield.
heightfield_table_remove :: proc(t: ^Heightfield_Table, slot: int) {
	fmt.assertf(slot >= 1 && slot < len(t.slots) && t.slots[slot].field != nil, "heightfield slot %v holds no heightfield", slot)
	entry := &t.slots[slot]
	heightfield_free(t, entry.field)
	entry^ = {generation = entry.generation + 1}
	append(&t.free, slot)
}

// Id 0 and an id that is stale or past the table find nothing, and log
// nothing.
heightfield_lookup :: proc(t: ^Heightfield_Table, id: u32) -> (^Heightfield, bool) {
	slot := heightfield_slot(id)
	if id != 0 && slot < len(t.slots) && t.slots[slot].field != nil && heightfield_id(t, slot) == id {
		return t.slots[slot].field, true
	}
	return nil, false
}

// heightfield/<stem> for each .png file in dir, sorted. A sidecar alone
// names nothing.
heightfield_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
	entries, err := system.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("cannot read %v: %v; no heightfield can load from it", dir, system.error_string(err))
		}
		return nil
	}
	names := make([dynamic]string, 0, len(entries), allocator)
	for e in entries {
		if e.type != .Directory && system.ext(e.name) == ".png" && system.stem(e.name) != "" {
			append(&names, strings.concatenate({HEIGHTFIELD_PREFIX, system.stem(e.name)}, allocator))
		}
	}
	slice.sort(names[:])
	return names[:]
}

// Reads dir/<stem>.png and its sidecar dir/<stem>.json into the next free
// slot. On failure the table does not change and reason, in the temp
// allocator, says why.
heightfield_load_file :: proc(t: ^Heightfield_Table, dir, name: string) -> (id: u32, reason: string, ok: bool) {
	if heightfield_table_full(t) {
		return 0, heightfield_table_full_reason(), false
	}
	field: Heightfield
	field, reason, ok = heightfield_read(dir, name, t.allocator)
	if !ok {
		return 0, reason, false
	}
	return heightfield_table_add(t, field), "", true
}

// Reads and decodes the heightfield into allocator. It touches no table, so
// a Load job can run it. reason lives in the temp allocator.
heightfield_read :: proc(dir, name: string, allocator: mem.Allocator) -> (field: Heightfield, reason: string, ok: bool) {
	stem := strings.trim_prefix(name, HEIGHTFIELD_PREFIX)
	sidecar_path := fmt.tprintf("%v/%v.json", dir, stem)
	sidecar_bytes, sidecar_err := system.read_entire_file(sidecar_path, context.temp_allocator)
	if sidecar_err != nil {
		return {}, fmt.tprintf("%v: %v", sidecar_path, system.error_string(sidecar_err)), false
	}
	sidecar, err := heightfield_sidecar_parse(string(sidecar_bytes))
	if err != "" {
		return {}, fmt.tprintf("%v: %v", sidecar_path, err), false
	}
	png_path := fmt.tprintf("%v/%v.png", dir, stem)
	png_bytes, png_err := system.read_entire_file(png_path, context.temp_allocator)
	if png_err != nil {
		return {}, fmt.tprintf("%v: %v", png_path, system.error_string(png_err)), false
	}
	width, height, values, decode_err := png_decode_grey16(png_bytes, allocator)
	if decode_err != "" {
		return {}, fmt.tprintf("%v: %v", png_path, decode_err), false
	}
	if width < 2 || height < 2 {
		delete(values, allocator)
		return {}, fmt.tprintf("%v: the grid is %v by %v; a heightfield needs at least 2 by 2", png_path, width, height), false
	}
	field = Heightfield {
		name    = strings.clone(name, allocator),
		columns = width,
		rows    = height,
		cell    = sidecar.cell,
		scale   = sidecar.scale,
		origin  = sidecar.origin,
		values  = values,
	}
	return field, "", true
}

// A sidecar holds exactly cell, scale and origin. cell and scale must be
// positive, so the grid has a size and the heights rise with the values.
// err lives in the temp allocator.
heightfield_sidecar_parse :: proc(text: string) -> (sidecar: Heightfield_Sidecar, err: string) {
	value, json_err := json.parse_string(text, spec = .JSON, allocator = context.temp_allocator)
	if json_err != nil {
		return {}, fmt.tprintf("the sidecar is not JSON: %v", json_err)
	}
	root, is_object := value.(json.Object)
	if !is_object {
		return {}, "the sidecar is not a JSON object"
	}
	if err = prefab_file_unknown_key(root, HEIGHTFIELD_SIDECAR_KEYS[:], "the sidecar"); err != "" {
		return {}, err
	}
	ok: bool
	if sidecar.cell, ok = prefab_file_number(root["cell"]); !ok || sidecar.cell <= 0 {
		return {}, "cell must be a positive number"
	}
	if sidecar.scale, ok = prefab_file_number(root["scale"]); !ok || sidecar.scale <= 0 {
		return {}, "scale must be a positive number"
	}
	if !prefab_file_numbers(root["origin"], sidecar.origin[:]) {
		return {}, "origin must be 3 numbers"
	}
	return sidecar, ""
}

@(private = "file")
heightfield_free :: proc(t: ^Heightfield_Table, field: ^Heightfield) {
	delete(field.name, t.allocator)
	delete(field.values, t.allocator)
	free(field, t.allocator)
}
