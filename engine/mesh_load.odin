package engine

import "arenas"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:time"
import "system"

// MESH_PREFIX plus the stem of each .glb file in dir, sorted. These are the mesh names a Load can ask for.
mesh_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
	entries, err := system.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("cannot read %v: %v; no mesh can load from it", dir, system.error_string(err))
		}
		return nil
	}

	names := make([dynamic]string, 0, len(entries), allocator)
	for e in entries {
		if e.type != .Directory && system.ext(e.name) == ".glb" && system.stem(e.name) != "" {
			append(&names, strings.concatenate({MESH_PREFIX, system.stem(e.name)}, allocator))
		}
	}
	slice.sort(names[:])
	return names[:]
}

// Loads dir/<name without mesh/>.glb into the next free slot. On failure the table does not
// change and reason says why. A skipped texture logs and still loads.
mesh_load_file :: proc(t: ^Mesh_Table, dir, name: string) -> (id: u32, reason: string, ok: bool) {
	if mesh_table_full(t) {
		return 0, mesh_table_full_reason(t), false
	}
	g_pack_profile = {}
	total_start := pack_profile_begin()
	defer pack_profile_print(name, time.tick_since(total_start))
	caller_temp := context.temp_allocator
	scratch: arenas.Arena
	defer arenas.destroy(&scratch)
	context.temp_allocator = arenas.allocator(&scratch)
	path := fmt.tprintf("%v/%v.glb", dir, strings.trim_prefix(name, MESH_PREFIX))
	read_start := pack_profile_begin()
	bytes, read_err := system.read_entire_file(path, context.temp_allocator)
	pack_profile_end(.Read, read_start)
	g_pack_profile.file_bytes = len(bytes)
	if read_err != nil {
		return 0, strings.clone(system.error_string(read_err), caller_temp), false
	}
	parse_start := pack_profile_begin()
	data, notes, glb_err := glb_parse(bytes, t.allocator)
	pack_profile_end(.Parse, parse_start)
	if glb_err != .None {
		return 0, GLB_ERROR_REASONS[glb_err], false
	}
	for note in notes {
		system.eprintfln("%v loaded, but %v", path, GLB_NOTE_REASONS[note])
	}
	add_start := pack_profile_begin()
	slot, added := mesh_table_add(t, strings.clone(name, t.allocator), data)
	pack_profile_end(.Add, add_start)
	if !added { return 0, "GPU texture upload failed", false }
	return mesh_id(t, slot), "", true
}
