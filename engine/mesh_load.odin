package engine

import "arenas"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

mesh_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
	names := make([dynamic]string, allocator)
	mesh_names_collect(dir, "", &names)
	slice.sort(names[:])
	return names[:]
}

mesh_names_collect :: proc(dir, relative: string, names: ^[dynamic]string) {
	path := dir
	if relative != "" {
		path = strings.concatenate({dir, "/", relative}, context.temp_allocator)
	}
	entries, err := system.read_all_directory_by_path(path, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("cannot read %v: %v; no mesh can load from it", path, system.error_string(err))
		}
		return
	}

	for e in entries {
		prefix := relative
		if prefix != "" {
			prefix = strings.concatenate({prefix, "/"}, context.temp_allocator)
		}
		if e.type == .Directory {
			// Directory links have a separate type, so recursion cannot follow a link cycle.
			mesh_names_collect(dir, strings.concatenate({prefix, e.name}, context.temp_allocator), names)
		} else if system.ext(e.name) == ".glb" && system.stem(e.name) != "" {
			append(names, strings.concatenate({MESH_PREFIX, prefix, system.stem(e.name)}, names.allocator))
		}
	}
}

// Loads dir/<name without mesh/>.glb into the next free slot. On failure the table does not
// change and reason says why. A skipped texture logs and still loads.
mesh_load_file :: proc(t: ^Mesh_Table, dir, name: string) -> (id: u32, reason: string, ok: bool) {
	if mesh_table_full(t) {
		return 0, mesh_table_full_reason(t), false
	}
	caller_temp := context.temp_allocator
	scratch: arenas.Arena
	defer arenas.destroy(&scratch)
	context.temp_allocator = arenas.allocator(&scratch)
	path := asset_path(.Mesh, dir, name)
	bytes, read_err := system.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return 0, strings.clone(system.error_string(read_err), caller_temp), false
	}
	data, notes, glb_err := glb_parse(bytes, t.allocator)
	if glb_err != .None {
		return 0, GLB_ERROR_REASONS[glb_err], false
	}
	for note in notes {
		system.eprintfln("%v loaded, but %v", path, GLB_NOTE_REASONS[note])
	}
	slot, added := mesh_table_add(t, strings.clone(name, t.allocator), data)
	if !added { return 0, "GPU texture upload failed", false }
	return mesh_id(t, slot), "", true
}

// A copy of everything but the textures, which the caller fills.
mesh_data_clone :: proc(data: Mesh_Data, allocator: mem.Allocator) -> Mesh_Data {
	slots := slice.clone(data.material_slots, allocator)
	for &s in slots {
		s.name = strings.clone(s.name, allocator)
	}
	return {
		vertices         = slice.clone(data.vertices, allocator),
		influences       = slice.clone(data.influences, allocator),
		indices          = slice.clone(data.indices, allocator),
		parts            = slice.clone(data.parts, allocator),
		material_slots   = slots,
		vertex_colors    = slice.clone(data.vertex_colors, allocator),
		vertex_materials = slice.clone(data.vertex_materials, allocator),
		skin             = skin_clone(data.skin, allocator),
	}
}
