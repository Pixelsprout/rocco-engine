package engine

import sg "../sokol-odin/sokol/gfx"
import "arenas"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

// The reserved slot and one sky.
SKY_CAPACITY_MIN :: 2
SKY_PREFIX :: "sky/"

// The file stems of a sky's faces, in the order sokol takes cubemap faces.
// Face px holds the directions nearest +x. Its image's top row is towards +y
// and its left column towards +z; each face follows the same cubemap layout.
SKY_FACES :: [6]string{"px", "nx", "py", "ny", "pz", "nz"}

// The pixels are scratch until the upload: six square faces of side texels,
// RGBA8 sRGB, in SKY_FACES order. The key comes from the six PNG files.
Sky :: struct {
	name:             string,
	key:              Texture_Key,
	side:             int,
	pixels:           []byte,
	live:             bool,
	texture:          Mesh_Texture,
	linear_texture: Mesh_Texture,
	diffuse:          Mesh_Texture,
	specular:         Mesh_Texture,
	lighting:         Sky_Lighting,
	specular_max_lod: f32,
	shared:           ^Texture_Image,
	generation:       u16,
}

// A sky's six PNG files in SKY_FACES order and their key. side is the width
// of the first face, when sized is true.
Sky_Read :: struct {
	key:   Texture_Key,
	side:  int,
	sized: bool,
	files: [len(SKY_FACES)][]byte,
}

// A sky's decoded faces, and its lighting cubes when the decode builds them.
Sky_Decoded :: struct {
	side:     int,
	pixels:   []byte,
	lighting: Sky_Lighting,
}

// What a Frame draws behind its meshes and lights them with: from blended
// toward to by amount. A nil from is no sky. A nil to is no blend, with
// amount 0.
Sky_View :: struct {
	from, to: ^Sky,
	amount:   f32,
}

// Slot 0 is no sky and is never filled. After sky_table_upload, a new sky
// uploads when it is added. Its four GPU copies come from textures, so skies
// with one key share them, and every sky shares the two samplers. The table
// owns each sky's name and pixels. The slots never grow.
Sky_Table :: struct {
	skies:      []Sky,
	textures:   ^Texture_Cache,
	sampler:    sg.Sampler,
	lighting_sampler: sg.Sampler,
	count:      int,
	free:       []int,
	free_count: int,
	logged:     map[u32]struct {},
	uploaded:   bool,
	allocator:  mem.Allocator,
	perm:       mem.Allocator,
}

// The slots come from perm; the names, pixels and log from allocator, which
// must free.
sky_table_init :: proc(t: ^Sky_Table, capacity: int, perm, allocator: mem.Allocator) {
	fmt.assertf(capacity >= SKY_CAPACITY_MIN && capacity <= SLOT_LIMIT, "a sky table of %v slots cannot hold a sky or give each slot an id", capacity)
	t.allocator = allocator
	t.perm = perm
	t.skies = make([]Sky, capacity, perm)
	t.free = make([]int, capacity, perm)
	t.logged = make(map[u32]struct {}, allocator)
	t.count = 1
}

// Releases each sky's copies, so it runs before textures is destroyed.
// sg.shutdown destroys the samplers.
sky_table_destroy :: proc(t: ^Sky_Table) {
	for &sky in t.skies[1:t.count] {
		if sky.live {
			texture_cache_release_copies(t.textures, sky.shared)
			delete(sky.name, t.allocator)
			delete(sky.pixels, t.allocator)
			sky_lighting_delete(sky.lighting, t.allocator)
		}
	}
	delete(t.logged)
	delete(t.skies, t.perm)
	delete(t.free, t.perm)
}

// A sky id packs the slot and generation as a mesh id does.
sky_id :: proc(t: ^Sky_Table, slot: int) -> u32 {
	return u32(t.skies[slot].generation) << MESH_SLOT_BITS | u32(slot)
}

sky_slot :: proc(id: u32) -> int {
	return mesh_slot(id)
}

sky_table_full :: proc(t: ^Sky_Table) -> bool {
	return t.free_count == 0 && t.count == len(t.skies)
}

// Slot 0 holds no sky, so the table holds one sky fewer than its slots.
sky_table_full_reason :: proc(t: ^Sky_Table) -> string {
	return fmt.tprintf("the sky table is full at %v skies", len(t.skies) - 1)
}

sky_table_find :: proc(t: ^Sky_Table, name: string) -> (id: u32, found: bool) {
	for sky, slot in t.skies[1:t.count] {
		if sky.live && sky.name == name {
			return sky_id(t, slot + 1), true
		}
	}
	return 0, false
}

// Keeps the slot's generation, so a sky in a reused slot gets a new id.
// name and pixels must come from t.allocator.
// A lighting with no levels builds here from the pixels. A sky whose key the
// cache holds needs no pixels and no lighting.
sky_table_add :: proc(t: ^Sky_Table, name: string, side: int, pixels: []byte, key: Texture_Key = {}, lighting: Sky_Lighting = {}) -> (slot: int, ok: bool) {
	if sky_table_full(t) {
		return 0, false
	}
	if t.free_count > 0 {
		t.free_count -= 1
		slot = t.free[t.free_count]
	} else {
		slot = t.count
		t.count += 1
	}
	t.skies[slot] = {name = name, key = key, side = side, pixels = pixels, live = true, generation = t.skies[slot].generation}
	if len(lighting.specular.levels) > 0 {
		t.skies[slot].lighting = lighting
	} else if len(pixels) > 0 {
		t.skies[slot].lighting = sky_lighting_build(side, pixels, t.allocator)
	}
	t.skies[slot].specular_max_lod = f32(sky_lighting_levels(sky_specular_side(side), mipmaps = true) - 1)
	if t.uploaded {
		sky_upload(t, &t.skies[slot])
	}
	return slot, true
}

// Empties the slot and adds 1 to its generation, so an id kept from it draws no sky.
sky_table_remove :: proc(t: ^Sky_Table, slot: int) {
	fmt.assertf(slot >= 1 && slot < t.count && t.skies[slot].live, "sky slot %v holds no sky", slot)
	sky := &t.skies[slot]
	texture_cache_release_copies(t.textures, sky.shared)
	sky_lighting_delete(sky.lighting, t.allocator)
	delete(sky.name, t.allocator)
	delete(sky.pixels, t.allocator)
	sky^ = {generation = sky.generation + 1}
	t.free[t.free_count] = slot
	t.free_count += 1
}

// Needs sokol set up. Makes the two samplers, then uploads each sky.
sky_table_upload :: proc(t: ^Sky_Table) {
	t.sampler = sg.make_sampler({min_filter = .LINEAR, mag_filter = .LINEAR, wrap_u = .CLAMP_TO_EDGE, wrap_v = .CLAMP_TO_EDGE, wrap_w = .CLAMP_TO_EDGE, label = "sky"})
	t.lighting_sampler = sky_lighting_sampler()
	for &sky in t.skies[1:t.count] {
		if sky.live {
			sky_upload(t, &sky)
		}
	}
	t.uploaded = true
}

// Id 0 is no sky and is not logged. A stale or unknown id draws no sky and
// is logged once per run.
sky_resolve :: proc(t: ^Sky_Table, id: u32) -> (sky: ^Sky, ok: bool) {
	if id == 0 {
		return nil, false
	}
	slot := sky_slot(id)
	if slot < t.count && t.skies[slot].live && sky_id(t, slot) == id {
		return &t.skies[slot], true
	}
	if id not_in t.logged {
		t.logged[id] = {}
		stale := slot >= 1 && slot < len(t.skies) && id >> MESH_SLOT_BITS != u32(t.skies[slot].generation)
		if stale {
			system.eprintfln("sky id %v is from an unloaded pack; drawing no sky", id)
		} else {
			system.eprintfln("sky id %v is not in the table; drawing no sky", id)
		}
	}
	return nil, false
}

// The blend needs a clamped amount. An amount of 1 draws to alone, so its
// image-based light needs no blend pass.
sky_view :: proc(t: ^Sky_Table, sky: u32, blend: Sky_Blend) -> (view: Sky_View, has_sky: bool) {
	view.from, _ = sky_resolve(t, sky)
	if blend.to != 0 && blend.amount > 0 {
		if to, ok := sky_resolve(t, blend.to); ok {
			view.to, view.amount = to, blend.amount
		}
	}
	if view.amount == 1 {
		view = {from = view.to}
	}
	return view, view.from != nil || view.to != nil
}

// sky/<dir> for each directory in dir, sorted. A directory with a missing
// face is listed, and fails when a Load asks for it.
sky_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
	entries, err := system.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("cannot read %v: %v; no sky can load from it", dir, system.error_string(err))
		}
		return nil
	}

	names := make([dynamic]string, 0, len(entries), allocator)
	for e in entries {
		if e.type == .Directory {
			append(&names, strings.concatenate({SKY_PREFIX, e.name}, allocator))
		}
	}
	slice.sort(names[:])
	return names[:]
}

// Loads the six faces of dir/<name without sky/> into the next free slot.
// On failure the table does not change and reason says why.
sky_load_dir :: proc(t: ^Sky_Table, dir, name: string) -> (id: u32, reason: string, ok: bool) {
	caller_temp := context.temp_allocator
	if sky_table_full(t) {
		return 0, sky_table_full_reason(t), false
	}
	scratch: arenas.Arena
	defer arenas.destroy(&scratch)
	context.temp_allocator = arenas.allocator(&scratch)
	read: Sky_Read
	read, reason, ok = sky_files_read(dir, name, context.temp_allocator)
	if !ok {
		return 0, strings.clone(reason, caller_temp), false
	}
	decoded: Sky_Decoded
	decoded, reason, ok = sky_decode(dir, name, read.files, t.allocator, lighting = false)
	if !ok {
		return 0, strings.clone(reason, caller_temp), false
	}
	slot, _ := sky_table_add(t, strings.clone(name, t.allocator), decoded.side, decoded.pixels, read.key)
	return sky_id(t, slot), "", true
}

// Reads the six faces into allocator and keys them. It touches no table, so
// a Load job can run it. reason lives in the temp allocator.
sky_files_read :: proc(dir, name: string, allocator: mem.Allocator) -> (read: Sky_Read, reason: string, ok: bool) {
	stem := strings.trim_prefix(name, SKY_PREFIX)
	for face, i in SKY_FACES {
		path := fmt.tprintf("%v/%v/%v.png", dir, stem, face)
		read_err: system.Error
		read.files[i], read_err = system.read_entire_file(path, allocator)
		if read_err != nil {
			return {}, fmt.tprintf("%v: %v", path, system.error_string(read_err)), false
		}
	}
	read.key = texture_key_cube(read.files, .Srgb_And_Linear)
	width, height: int
	width, height, read.sized = png_size(read.files[0])
	read.sized = read.sized && width == height
	read.side = width
	return read, "", true
}

// Decodes the six faces into allocator, with the lighting cubes when
// lighting is true. It touches no table, so a Load job can run it. reason
// lives in the temp allocator.
sky_decode :: proc(dir, name: string, files: [len(SKY_FACES)][]byte, allocator: mem.Allocator, lighting: bool) -> (out: Sky_Decoded, reason: string, ok: bool) {
	stem := strings.trim_prefix(name, SKY_PREFIX)
	side := 0
	faces: [len(SKY_FACES)][]byte
	for face, i in SKY_FACES {
		path := fmt.tprintf("%v/%v/%v.png", dir, stem, face)
		width, height, rgba, decoded := png_decode(files[i])
		if !decoded {
			return {}, fmt.tprintf("%v is not a PNG it can read", path), false
		}
		if width != height {
			return {}, fmt.tprintf("%v is %v x %v, not square", path, width, height), false
		}
		if i > 0 && width != side {
			return {}, fmt.tprintf("%v is %v texels wide, but %v.png is %v", path, width, SKY_FACES[0], side), false
		}
		side = width
		faces[i] = rgba
	}

	face_size := side * side * 4
	out.side = side
	out.pixels = make([]byte, len(SKY_FACES) * face_size, allocator)
	for face, i in faces {
		copy(out.pixels[i * face_size:], face)
	}
	if lighting {
		out.lighting = sky_lighting_build(side, out.pixels, allocator)
	}
	return out, "", true
}

// The sRGB cube, the linear cube, then the diffuse and specular lighting
// cubes. A sky whose key the cache holds has no lighting, and a hit does not
// read the descs.
sky_descs :: proc(side: int, pixels: []byte, lighting: Sky_Lighting) -> (descs: [TEXTURE_COPIES_MAX]sg.Image_Desc) {
	data := sg.Range{ptr = raw_data(pixels), size = uint(len(pixels))}
	descs[0] = {type = .CUBE, width = i32(side), height = i32(side), num_slices = len(SKY_FACES), num_mipmaps = 1, pixel_format = .SRGB8A8, data = data, label = "sky"}
	descs[1] = {type = .CUBE, width = i32(side), height = i32(side), num_slices = len(SKY_FACES), num_mipmaps = 1, pixel_format = .RGBA8, data = data, label = "sky-linear"}
	if len(lighting.specular.levels) > 0 {
		descs[2] = sky_lighting_desc(lighting.diffuse)
		descs[3] = sky_lighting_desc(lighting.specular)
	}
	return descs
}

// The background keeps source resolution. Lighting uses separate filtered cubes.
@(private = "file")
sky_upload :: proc(t: ^Sky_Table, sky: ^Sky) {
	descs := sky_descs(sky.side, sky.pixels, sky.lighting)
	if entry, ok := texture_cache_acquire_copies(t.textures, sky.key, descs[:]); ok {
		sky.shared = entry
		sky.texture = {image = entry.images[0], view = entry.views[0], sampler = t.sampler}
		sky.linear_texture = {image = entry.images[1], view = entry.views[1], sampler = t.sampler}
		sky.diffuse = {image = entry.images[2], view = entry.views[2], sampler = t.lighting_sampler}
		sky.specular = {image = entry.images[3], view = entry.views[3], sampler = t.lighting_sampler}
	} else {
		system.eprintfln("sky %q did not upload; it draws no sky", sky.name)
	}
	sky_lighting_delete(sky.lighting, t.allocator)
	sky.lighting = {}
	delete(sky.pixels, t.allocator)
	sky.pixels = nil
}
