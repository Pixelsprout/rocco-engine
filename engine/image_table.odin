package engine

import sg "../sokol-odin/sokol/gfx"
import "arenas"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

// The reserved slot and one Image.
IMAGE_CAPACITY_MIN :: 2
IMAGE_PREFIX :: "image/"

// The pixels are scratch until the upload: RGBA8 sRGB, top row first, with
// the edge colours bled into each fully transparent pixel. The size stays
// after the upload, for the Manifest. The key comes from the PNG bytes.
Image :: struct {
	name:       string,
	key:        Texture_Key,
	width:      int,
	height:     int,
	pixels:     []byte,
	linear_pixels: []byte,
	live:       bool,
	image:      sg.Image,
	view:       sg.View,
	linear_image: sg.Image,
	linear_view: sg.View,
	shared:     ^Texture_Image,
	generation: u16,
}

// Slot 0 is no Image and is never filled. After image_table_upload, a new
// Image uploads when it is added. Every Image shares the two samplers. Its
// two GPU copies come from textures, so Images with one key share them. The
// table owns each Image's name and pixels. The slots never grow.
Image_Table :: struct {
	images:     []Image,
	textures:   ^Texture_Cache,
	count:      int,
	free:       []int,
	free_count: int,
	uploaded:   bool,
	linear:     sg.Sampler,
	nearest:    sg.Sampler,
	logged:     map[u32]struct {},
	allocator:  mem.Allocator,
	perm:       mem.Allocator,
}

// The slots come from perm; the names and pixels from allocator, which must
// free.
image_table_init :: proc(t: ^Image_Table, capacity: int, perm, allocator: mem.Allocator) {
	fmt.assertf(capacity >= IMAGE_CAPACITY_MIN && capacity <= SLOT_LIMIT, "an Image table of %v slots cannot hold an Image or give each slot an id", capacity)
	t.allocator = allocator
	t.perm = perm
	t.images = make([]Image, capacity, perm)
	t.free = make([]int, capacity, perm)
	t.logged = make(map[u32]struct {}, allocator)
	t.count = 1
}

// Releases each Image's copies, so it runs before textures is destroyed.
// sg.shutdown destroys the samplers.
image_table_destroy :: proc(t: ^Image_Table) {
	for &image in t.images[1:t.count] {
		if image.live {
			texture_cache_release_copies(t.textures, image.shared)
			delete(image.name, t.allocator)
			delete(image.pixels, t.allocator)
			delete(image.linear_pixels, t.allocator)
		}
	}
	delete(t.images, t.perm)
	delete(t.free, t.perm)
	delete(t.logged)
}

// An Image id packs the slot and generation as a mesh id does.
image_id :: proc(t: ^Image_Table, slot: int) -> u32 {
	return u32(t.images[slot].generation) << MESH_SLOT_BITS | u32(slot)
}

image_slot :: proc(id: u32) -> int {
	return mesh_slot(id)
}

image_table_full :: proc(t: ^Image_Table) -> bool {
	return t.free_count == 0 && t.count == len(t.images)
}

// Slot 0 holds no Image, so the table holds one Image fewer than its slots.
image_table_full_reason :: proc(t: ^Image_Table) -> string {
	return fmt.tprintf("the Image table is full at %v Images", len(t.images) - 1)
}

image_table_find :: proc(t: ^Image_Table, name: string) -> (id: u32, found: bool) {
	for image, slot in t.images[1:t.count] {
		if image.live && image.name == name {
			return image_id(t, slot + 1), true
		}
	}
	return 0, false
}

// Keeps the slot's generation, so an Image in a reused slot gets a new id.
// name and pixels must come from t.allocator.
image_table_add :: proc(t: ^Image_Table, name: string, width, height: int, pixels: []byte, linear_pixels: []byte = nil, key: Texture_Key = {}) -> (slot: int, ok: bool) {
	if image_table_full(t) {
		return 0, false
	}
	if t.free_count > 0 {
		t.free_count -= 1
		slot = t.free[t.free_count]
	} else {
		slot = t.count
		t.count += 1
	}
	t.images[slot] = {name = name, key = key, width = width, height = height, pixels = pixels, linear_pixels = linear_pixels, live = true, generation = t.images[slot].generation}
	if t.uploaded {
		image_upload(t, &t.images[slot])
	}
	return slot, true
}

// Empties the slot and adds 1 to its generation, so an id kept from it no
// longer finds an Image. The shared samplers stay.
image_table_remove :: proc(t: ^Image_Table, slot: int) {
	fmt.assertf(slot >= 1 && slot < t.count && t.images[slot].live, "Image slot %v holds no Image", slot)
	image := &t.images[slot]
	texture_cache_release_copies(t.textures, image.shared)
	delete(image.name, t.allocator)
	delete(image.pixels, t.allocator)
	delete(image.linear_pixels, t.allocator)
	image^ = {generation = image.generation + 1}
	t.free[t.free_count] = slot
	t.free_count += 1
}

// Needs sokol set up. Makes the two samplers, then uploads each Image.
image_table_upload :: proc(t: ^Image_Table) {
	t.linear = sg.make_sampler({min_filter = .LINEAR, mag_filter = .LINEAR, wrap_u = .CLAMP_TO_EDGE, wrap_v = .CLAMP_TO_EDGE, label = "image-linear"})
	t.nearest = sg.make_sampler({min_filter = .NEAREST, mag_filter = .NEAREST, wrap_u = .CLAMP_TO_EDGE, wrap_v = .CLAMP_TO_EDGE, label = "image-nearest"})
	for &image in t.images[1:t.count] {
		if image.live {
			image_upload(t, &image)
		}
	}
	t.uploaded = true
}

// Id 0 and an id that is stale or past the table find nothing, and log
// nothing.
image_lookup :: proc(t: ^Image_Table, id: u32) -> (image: ^Image, ok: bool) {
	slot := image_slot(id)
	if id != 0 && slot < t.count && t.images[slot].live && image_id(t, slot) == id {
		return &t.images[slot], true
	}
	return nil, false
}

// Id 0, an id past the table and a stale id find no Image and draw the
// checker. Each such id is logged once per run.
image_resolve :: proc(t: ^Image_Table, id: u32) -> (image: ^Image, ok: bool) {
	if found, found_ok := image_lookup(t, id); found_ok {
		return found, true
	}
	if id in t.logged {
		return nil, false
	}
	t.logged[id] = {}
	slot := image_slot(id)
	stale := slot >= 1 && slot < len(t.images) && id >> MESH_SLOT_BITS != u32(t.images[slot].generation)
	if id == 0 {
		system.eprintln("Image id 0 names no Image; drawing the checker")
	} else if stale {
		system.eprintfln("Image id %v is from an unloaded pack; drawing the checker", id)
	} else {
		system.eprintfln("Image id %v is not in the table; drawing the checker", id)
	}
	return nil, false
}

// image/<stem> for each .png file in dir, sorted.
image_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
	entries, err := system.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("cannot read %v: %v; no Image can load from it", dir, system.error_string(err))
		}
		return nil
	}

	names := make([dynamic]string, 0, len(entries), allocator)
	for e in entries {
		if e.type != .Directory && system.ext(e.name) == ".png" && system.stem(e.name) != "" {
			append(&names, strings.concatenate({IMAGE_PREFIX, system.stem(e.name)}, allocator))
		}
	}
	slice.sort(names[:])
	return names[:]
}

// Loads dir/<name without image/>.png into the next free slot. On failure
// the table does not change and reason says why.
image_load_file :: proc(t: ^Image_Table, dir, name: string) -> (id: u32, reason: string, ok: bool) {
	if image_table_full(t) {
		return 0, image_table_full_reason(t), false
	}
	caller_temp := context.temp_allocator
	scratch: arenas.Arena
	defer arenas.destroy(&scratch)
	context.temp_allocator = arenas.allocator(&scratch)
	path := fmt.tprintf("%v/%v.png", dir, strings.trim_prefix(name, IMAGE_PREFIX))
	bytes, read_err := system.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return 0, strings.clone(fmt.tprintf("%v: %v", path, system.error_string(read_err)), caller_temp), false
	}
	key := texture_key(bytes, .Srgb_And_Linear, mipmaps = false)
	width, height, rgba, decoded := png_decode(bytes)
	if !decoded {
		return 0, strings.clone(fmt.tprintf("%v is not a PNG it can read", path), caller_temp), false
	}
	linear_pixels := slice.clone(rgba, t.allocator)
	image_bleed(width, height, rgba)
	slot, _ := image_table_add(t, strings.clone(name, t.allocator), width, height, slice.clone(rgba, t.allocator), linear_pixels, key)
	return image_id(t, slot), "", true
}

// An Image's sRGB copy, then its linear copy. With no linear pixels, both
// copies come from pixels.
image_descs :: proc(width, height: int, pixels, linear_pixels: []byte) -> [2]sg.Image_Desc {
	linear := linear_pixels if linear_pixels != nil else pixels
	return {
		{width = i32(width), height = i32(height), num_mipmaps = 1, pixel_format = .SRGB8A8, data = {ptr = raw_data(pixels), size = uint(len(pixels))}, label = "image"},
		{width = i32(width), height = i32(height), num_mipmaps = 1, pixel_format = .RGBA8, data = {ptr = raw_data(linear), size = uint(len(linear))}, label = "image-linear"},
	}
}

// The pixels are scratch once the GPU has them. An Image has one level.
@(private = "file")
image_upload :: proc(t: ^Image_Table, image: ^Image) {
	descs := image_descs(image.width, image.height, image.pixels, image.linear_pixels)
	if entry, ok := texture_cache_acquire_copies(t.textures, image.key, descs[:]); ok {
		image.shared = entry
		image.image, image.view = entry.images[0], entry.views[0]
		image.linear_image, image.linear_view = entry.images[1], entry.views[1]
	} else {
		system.eprintfln("Image %q did not upload; it draws nothing", image.name)
	}
	delete(image.pixels, t.allocator)
	image.pixels = nil
	delete(image.linear_pixels, t.allocator)
	image.linear_pixels = nil
}
