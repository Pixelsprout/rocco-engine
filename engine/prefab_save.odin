package engine

import "core:fmt"
import "core:slice"
import "system"

// The new values of the node whose local id is id. The file keeps its own
// value of a nil field, and of each field of the kind and each property that
// is not in the lists. What the node does not have changes nothing: a field of
// another kind, and a property with another name or another type.
Prefab_Placement :: struct {
	id:         u64,
	name:       Maybe(string),
	pos:        Maybe([3]f32),
	rot:        Maybe([4]f32),
	scale:      Maybe([3]f32),
	fields:     []Prefab_Field,
	properties: []Prefab_Property,
}

// One field of a kind. Two kinds can share one, such as the range of a Point
// Light and of a Speaker.
Prefab_Field :: union {
	Prefab_Tint,
	Prefab_Casts_Shadow,
	Prefab_Color,
	Prefab_Range,
	Prefab_Half_Size,
	Prefab_Radius,
	Prefab_Half_Height,
	Prefab_Sound,
	Prefab_Gain,
}
Prefab_Tint :: distinct [3]f32
Prefab_Casts_Shadow :: distinct bool
Prefab_Color :: distinct [3]f32
Prefab_Range :: distinct f32
Prefab_Half_Size :: distinct [3]f32
Prefab_Radius :: distinct f32
Prefab_Half_Height :: distinct f32
Prefab_Sound :: distinct string
Prefab_Gain :: distinct f32

// Where an added or a moved node goes. No parent is the top level.
Prefab_Spot :: struct {
	parent: Maybe(u64),
	place:  Prefab_Place,
}

// nil is the last child. A Prefab_After whose node is not in the parent is the
// last child too: only the order is lost.
Prefab_Place :: union {
	Prefab_First,
	Prefab_After,
}
Prefab_First :: struct {}
Prefab_After :: distinct u64

// The parent field of node is not used.
Prefab_Add :: struct {
	node: Prefab_File_Node,
	to:   Prefab_Spot,
}
Prefab_Delete :: distinct u64
Prefab_Move :: struct {
	id: u64,
	to: Prefab_Spot,
}

Prefab_Edit :: union {
	Prefab_Placement,
	Prefab_Add,
	Prefab_Delete,
	Prefab_Move,
}

Prefab_Save_Not_Loaded :: struct {}
Prefab_Save_Unknown_Node :: distinct u64
Prefab_Save_Not_Finite :: distinct u64
Prefab_Save_Duplicate_Id :: distinct u64
// id is the node to add or to move, and parent is where it should go.
Prefab_Save_Unknown_Parent :: struct { id, parent: u64 }
Prefab_Save_Not_Group :: struct { id, parent: u64 }
Prefab_Save_Into_Itself :: struct { id, parent: u64 }
// The added node id places prefab, which contains the saved Prefab.
Prefab_Save_Contains_Itself :: struct { id: u64, prefab: string }
Prefab_Save_Bad_Prefab :: distinct string
Prefab_Save_Not_Supported :: distinct string
Prefab_Save_Write_Failed :: distinct string

// nil is a success. A text lives in the temp allocator.
Prefab_Save_Error :: union {
	Prefab_Save_Not_Loaded,
	Prefab_Save_Unknown_Node,
	Prefab_Save_Not_Finite,
	Prefab_Save_Duplicate_Id,
	Prefab_Save_Unknown_Parent,
	Prefab_Save_Not_Group,
	Prefab_Save_Into_Itself,
	Prefab_Save_Contains_Itself,
	Prefab_Save_Bad_Prefab,
	Prefab_Save_Not_Supported,
	Prefab_Save_Write_Failed,
}

// Writes the edits into the Prefab's file and puts the result in the
// table under the same id. Each loaded Pack that holds the Prefab then loads
// again. On an error nothing changes. name reaches the file system only as
// the name of a loaded Prefab, which came from the scan of an assets folder.
prefab_save :: proc(p: ^Packs, name: string, edits: []Prefab_Edit) -> Prefab_Save_Error {
	if !system.CAN_REPLACE_FILES {
		return Prefab_Save_Not_Supported("a web page cannot save a Prefab")
	}
	id, found := prefab_table_find(&p.prefabs, name)
	if !found || !pack_any_holds(p, {.Prefab, id}) {
		return Prefab_Save_Not_Loaded{}
	}
	old, _ := prefab_lookup(&p.prefabs, id)
	path := asset_path(.Prefab, pack_dir(p, .Prefab, name), name)
	bytes, read_err := system.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return Prefab_Save_Bad_Prefab(fmt.tprintf("%v: %v", path, system.error_string(read_err)))
	}
	text, err := prefab_save_text(string(bytes), edits)
	if err != nil {
		if reason, bad := err.(Prefab_Save_Bad_Prefab); bad {
			return Prefab_Save_Bad_Prefab(fmt.tprintf("%v: %v", path, reason))
		}
		return err
	}
	asset, reason := prefab_file_parse(text, p.prefabs.allocator)
	if reason != "" {
		return Prefab_Save_Bad_Prefab(fmt.tprintf("%v: %v", path, reason))
	}
	// The squares of a World come from its node positions, and other Packs
	// hold its Chunks.
	if old.chunk_size > 0 || asset.chunk_size > 0 {
		prefab_asset_destroy(asset, p.prefabs.allocator)
		return Prefab_Save_Not_Supported(fmt.tprintf("%v is a World", name))
	}
	for node in asset.nodes {
		instance := node.kind.(Prefab_File_Instance) or_continue
		if prefab_edits_add(edits, node.id) && prefab_places(p, instance.prefab, name) {
			err = Prefab_Save_Contains_Itself{node.id, fmt.tprint(instance.prefab)}
			prefab_asset_destroy(asset, p.prefabs.allocator)
			return err
		}
	}
	if text != string(bytes) {
		if write_err := system.replace_file(path, transmute([]byte)text); write_err != nil {
			prefab_asset_destroy(asset, p.prefabs.allocator)
			return Prefab_Save_Write_Failed(fmt.tprintf("%v: %v", path, system.error_string(write_err)))
		}
	}
	same_names := slice.equal(prefab_asset_names(old^, context.temp_allocator), prefab_asset_names(asset, context.temp_allocator))
	prefab_table_replace(&p.prefabs, id, asset)
	p.prefab_revision += 1
	pack_reload_holders(p, name, id, same_names)
	return nil
}

@(private = "file")
prefab_edits_add :: proc(edits: []Prefab_Edit, id: u64) -> bool {
	for edit in edits {
		if add, is_add := edit.(Prefab_Add); is_add && add.node.id == id { return true }
	}
	return false
}

// If the Prefab from is wanted or places it, also through other Prefabs. It
// reads the files and not the table, because from may be in no loaded Pack and
// a file may be newer. A file that cannot be read places nothing, as in a Load.
@(private = "file")
prefab_places :: proc(p: ^Packs, from, wanted: string) -> bool {
	context.allocator = context.temp_allocator
	seen := make(map[string]struct {})
	queue := make([dynamic]string)
	append(&queue, from)
	for len(queue) > 0 {
		name := pop(&queue)
		if name == wanted {
			return true
		}
		// Only a name from the scan of an assets folder reaches the file system.
		if name in seen || !slice.contains(p.on_disk, name) {
			continue
		}
		seen[name] = {}
		bytes, read_err := system.read_entire_file(asset_path(.Prefab, pack_dir(p, .Prefab, name), name), context.temp_allocator)
		if read_err != nil { continue }
		asset, _ := prefab_file_parse(string(bytes))
		for node in asset.nodes {
			if instance, is_instance := node.kind.(Prefab_File_Instance); is_instance { append(&queue, instance.prefab) }
		}
	}
	return false
}
