package engine

import "arenas"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

// What a DrawRay tests of a mesh. It is apart from Mesh.data, which goes at
// the upload. The Mesh_Parts of the mesh are ranges of indices. A rigid mesh
// has no influences.
Mesh_Triangles :: struct {
	positions:  [][3]f32,
	influences: []Influence,
	indices:    []u16,
}

mesh_triangles_make :: proc(data: Mesh_Data, allocator: mem.Allocator) -> Mesh_Triangles {
	positions := make([][3]f32, len(data.vertices), allocator)
	for v, i in data.vertices {
		positions[i] = v.pos
	}
	return {positions = positions, influences = slice.clone(data.influences, allocator), indices = slice.clone(data.indices, allocator)}
}

mesh_triangles_delete :: proc(triangles: Mesh_Triangles, allocator: mem.Allocator) {
	delete(triangles.positions, allocator)
	delete(triangles.influences, allocator)
	delete(triangles.indices, allocator)
}

// The triangles of a live mesh, which stay with it until it unloads. The first
// call for a mesh that loaded before any DrawRay reads its file again. Not ok
// when the file cannot give them, which logs once.
mesh_triangles_of :: proc(p: ^Packs, m: ^Mesh) -> (triangles: ^Mesh_Triangles, ok: bool) {
	if m.triangles.positions == nil && !m.triangles_missing {
		reason := mesh_triangles_read(p, m)
		if reason != "" {
			m.triangles_missing = true
			system.eprintfln("a DrawRay cannot read the triangles of %q: %v; it tests the box of the mesh", m.name, reason)
		}
	}
	return &m.triangles, !m.triangles_missing
}

// The scratch has its own arena, because a file can be larger than the Frame
// allocator.
@(private = "file")
mesh_triangles_read :: proc(p: ^Packs, m: ^Mesh) -> (reason: string) {
	allocator := p.meshes.allocator
	scratch: arenas.Arena
	defer arenas.destroy(&scratch)
	context.temp_allocator = arenas.allocator(&scratch)
	if strings.has_prefix(m.name, PRIMITIVE_PREFIX) {
		for name, primitive in PRIMITIVE_NAMES {
			if name == m.name {
				m.triangles = mesh_triangles_make(primitive_build(primitive, context.temp_allocator), allocator)
			}
		}
		return ""
	}
	bytes, read_err := system.read_entire_file(asset_path(.Mesh, pack_dir(p, .Mesh, m.name), m.name), context.temp_allocator)
	if read_err != nil {
		return "its file is not there"
	}
	data, _, err := glb_parse(bytes, context.temp_allocator, textures = false)
	if err != .None {
		return GLB_ERROR_REASONS[err]
	}
	if len(data.indices) != m.index_count || (len(data.influences) > 0) != mesh_skinned(m) {
		return "its file changed after the Load"
	}
	m.triangles = mesh_triangles_make(data, allocator)
	return ""
}
