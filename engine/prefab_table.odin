package engine

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

PREFAB_PREFIX :: "prefab/"

// The asset lives on the heap, so a pointer from prefab_lookup stays valid
// while the slots grow.
Prefab_Slot :: struct {
	asset:      ^Prefab_Asset,
	generation: u16,
}

// Slot 0 is no Prefab and is never filled. The slots grow with the asset
// count, up to SLOT_LIMIT, because no Launch capacity sizes them. refs has
// one count per slot for the Packs.
Prefab_Table :: struct {
	slots:     [dynamic]Prefab_Slot,
	free:      [dynamic]int,
	refs:      [dynamic]int,
	allocator: mem.Allocator,
}

// Allocates nothing until the first Prefab arrives.
prefab_table_init :: proc(t: ^Prefab_Table, allocator: mem.Allocator) {
	t^ = {allocator = allocator}
	t.slots.allocator = allocator
	t.free.allocator = allocator
	t.refs.allocator = allocator
}

prefab_table_destroy :: proc(t: ^Prefab_Table) {
	for slot in t.slots {
		if slot.asset != nil {
			prefab_asset_destroy(slot.asset^, t.allocator)
			free(slot.asset, t.allocator)
		}
	}
	delete(t.slots)
	delete(t.free)
	delete(t.refs)
}

// A Prefab id packs the slot and generation as a mesh id does.
prefab_id :: proc(t: ^Prefab_Table, slot: int) -> u32 {
	return u32(t.slots[slot].generation) << MESH_SLOT_BITS | u32(slot)
}

prefab_slot :: proc(id: u32) -> int {
	return mesh_slot(id)
}

prefab_table_full :: proc(t: ^Prefab_Table) -> bool {
	return len(t.free) == 0 && len(t.slots) >= SLOT_LIMIT
}

prefab_table_find :: proc(t: ^Prefab_Table, name: string) -> (id: u32, found: bool) {
	for slot, i in t.slots {
		if slot.asset != nil && slot.asset.name == name {
			return prefab_id(t, i), true
		}
	}
	return 0, false
}

// Takes the asset, which must come from t.allocator, and sets its name. A
// full table frees the asset and gives id 0.
prefab_table_add :: proc(t: ^Prefab_Table, name: string, asset: Prefab_Asset) -> u32 {
	asset := asset
	if prefab_table_full(t) {
		prefab_asset_destroy(asset, t.allocator)
		return 0
	}
	if len(t.slots) == 0 {
		append(&t.slots, Prefab_Slot{})
		append(&t.refs, 0)
	}
	slot: int
	if len(t.free) > 0 {
		slot = pop(&t.free)
	} else {
		slot = len(t.slots)
		append(&t.slots, Prefab_Slot{})
		append(&t.refs, 0)
	}
	asset.name = strings.clone(name, t.allocator)
	t.slots[slot].asset = new_clone(asset, t.allocator)
	return prefab_id(t, slot)
}

// Puts another asset of the same name in the slot of a live id. The id stays,
// so each Pack and Scene that holds it now reads asset, which must come from
// t.allocator.
prefab_table_replace :: proc(t: ^Prefab_Table, id: u32, asset: Prefab_Asset) {
	old := t.slots[prefab_slot(id)].asset
	replacement := asset
	replacement.name = strings.clone(old.name, t.allocator)
	prefab_asset_destroy(old^, t.allocator)
	old^ = replacement
}

// Frees the asset and adds 1 to the slot's generation, so an id kept from
// it no longer finds a Prefab.
prefab_table_remove :: proc(t: ^Prefab_Table, slot: int) {
	fmt.assertf(slot >= 1 && slot < len(t.slots) && t.slots[slot].asset != nil, "Prefab slot %v holds no Prefab", slot)
	entry := &t.slots[slot]
	prefab_asset_destroy(entry.asset^, t.allocator)
	free(entry.asset, t.allocator)
	entry^ = {generation = entry.generation + 1}
	append(&t.free, slot)
}

// Id 0 and an id that is stale or past the table find nothing, and log
// nothing.
prefab_lookup :: proc(t: ^Prefab_Table, id: u32) -> (^Prefab_Asset, bool) {
	slot := prefab_slot(id)
	if id != 0 && slot < len(t.slots) && t.slots[slot].asset != nil && prefab_id(t, slot) == id {
		return t.slots[slot].asset, true
	}
	return nil, false
}

// The sorted names of the cycle's Prefabs, so a cycle has one key whichever
// Prefab a walk entered it at. chain runs from the outermost Prefab to the
// one that names repeat, and repeat is on it.
prefab_cycle_key :: proc(chain: []string, repeat: string, allocator: mem.Allocator) -> string {
	start, _ := slice.linear_search(chain, repeat)
	members := slice.clone(chain[start:], context.temp_allocator)
	slice.sort(members)
	return strings.join(members, ", ", allocator)
}

// prefab/<stem> for each .json file in dir, sorted.
prefab_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
	entries, err := system.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("cannot read %v: %v; no Prefab can load from it", dir, system.error_string(err))
		}
		return nil
	}
	names := make([dynamic]string, 0, len(entries), allocator)
	for e in entries {
		if e.type != .Directory && system.ext(e.name) == ".json" && system.stem(e.name) != "" {
			append(&names, strings.concatenate({PREFAB_PREFIX, system.stem(e.name)}, allocator))
		}
	}
	slice.sort(names[:])
	return names[:]
}

// Reads dir/<name without prefab/>.json into the next free slot. On failure
// the table does not change and reason, in the temp allocator, says why.
prefab_load_file :: proc(t: ^Prefab_Table, dir, name: string) -> (id: u32, reason: string, ok: bool) {
	if prefab_table_full(t) {
		return 0, fmt.tprintf("the Prefab table is full at %v Prefabs", SLOT_LIMIT - 1), false
	}
	path := asset_path(.Prefab, dir, name)
	bytes, read_err := system.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return 0, fmt.tprintf("%v: %v", path, system.error_string(read_err)), false
	}
	return prefab_add_file(t, path, name, bytes)
}

// Parses the bytes of the file at path into the next free slot. The table
// must have room.
prefab_add_file :: proc(t: ^Prefab_Table, path, name: string, bytes: []byte) -> (id: u32, reason: string, ok: bool) {
	asset, err := prefab_file_parse(string(bytes), t.allocator)
	if err != "" {
		return 0, fmt.tprintf("%v: %v", path, err), false
	}
	return prefab_table_add(t, name, asset), "", true
}
