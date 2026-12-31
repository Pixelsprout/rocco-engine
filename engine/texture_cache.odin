package engine

import sg "../sokol-odin/sokol/gfx"
import "core:crypto/sha2"
import "core:mem"
import "system"

TEXTURE_COPIES_MAX :: 4

// How many GPU copies a key's images hold, and in which colour space. A
// Pack Image and a sky upload an sRGB copy and a linear copy of one decode.
Texture_Role :: enum u8 {
	Linear,
	Srgb,
	Srgb_And_Linear,
}

Texture_Shape :: enum u8 {
	Flat,
	Cube,
}

// Known from the encoded PNG before any decode, so a Load can skip the decode
// of a texture the cache already holds. Equal pixels from different bytes get
// two images. Of the sampler, only nearest is part of the key: it keeps the
// image RGBA8.
Texture_Key :: struct {
	digest: [32]byte,
	shape: Texture_Shape,
	role: Texture_Role,
	mipmaps: bool,
	nearest: bool,
	cutoff_bits: u32,
}

// The GPU copies of one key: a glb texture has 1, a Pack Image 2 (sRGB, then
// linear) and a sky 4 (sRGB, linear, diffuse and specular cubes). A sky's
// lighting cubes depend only on its faces, so they share its key.
Texture_Image :: struct {
	key: Texture_Key,
	images: [TEXTURE_COPIES_MAX]sg.Image,
	views: [TEXTURE_COPIES_MAX]sg.View,
	copies: int,
	refs: int,
	payload_bytes: u64,
}

Texture_GPU :: struct {
	ctx: rawptr,
	create_image: proc(rawptr, sg.Image_Desc) -> (sg.Image, sg.View, bool),
	destroy_image: proc(rawptr, sg.Image, sg.View),
	create_sampler: proc(rawptr, Texture_Sampler) -> (sg.Sampler, bool),
	destroy_sampler: proc(rawptr, sg.Sampler),
}

Texture_Cache :: struct {
	entries: map[Texture_Key]^Texture_Image,
	gpu: Texture_GPU,
	// The GPU samples BC7, so a Load can convert a glb texture.
	bc7: bool,
	allocator: mem.Allocator,
	hits, references: u64,
	unique_payload_bytes, referenced_payload_bytes: u64,
}

texture_cache_init :: proc(c: ^Texture_Cache, allocator: mem.Allocator) {
	c.allocator = allocator
	c.gpu = {create_image = texture_gpu_create_image, destroy_image = texture_gpu_destroy_image, create_sampler = texture_gpu_create_sampler, destroy_sampler = texture_gpu_destroy_sampler}
}

// SHA-256 collisions are assumed infeasible. texture_build ignores a cutoff
// outside (0, 1] or without mipmaps, so the key does too.
texture_key :: proc(png: []byte, role: Texture_Role, mipmaps: bool, alpha_cutoff: f32 = 0, nearest := false) -> (key: Texture_Key) {
	key = {shape = .Flat, role = role, mipmaps = mipmaps, nearest = nearest}
	if mipmaps && alpha_cutoff > 0 && alpha_cutoff <= 1 { key.cutoff_bits = transmute(u32)alpha_cutoff }
	hash: sha2.Context_256
	sha2.init_256(&hash)
	sha2.update(&hash, png)
	sha2.final(&hash, key.digest[:])
	return key
}

// The digest covers each face's digest in SKY_FACES order.
texture_key_cube :: proc(faces: [6][]byte, role: Texture_Role) -> (key: Texture_Key) {
	key = {shape = .Cube, role = role}
	hash: sha2.Context_256
	sha2.init_256(&hash)
	for face in faces {
		face_key := texture_key(face, role, mipmaps = false)
		sha2.update(&hash, face_key.digest[:])
	}
	sha2.final(&hash, key.digest[:])
	return key
}

// sokol takes 1 to 16 levels, and each must hold all its texels or blocks.
texture_valid :: proc(tex: Texture) -> bool {
	if len(tex.levels) == 0 || len(tex.levels) > 16 { return false }
	for level in tex.levels {
		if level.width <= 0 || level.height <= 0 || level.width > IMAGE_MAX_SIDE || level.height > IMAGE_MAX_SIDE || len(level.pixels) != image_level_size(tex.format, level.width, level.height) { return false }
	}
	return true
}

// A texture with no levels finds only an image that its key already has.
texture_cache_acquire :: proc(c: ^Texture_Cache, tex: Texture) -> (result: Mesh_Texture, ok: bool) {
	if tex.key.digest == {} { return }
	if len(tex.levels) == 0 {
		if tex.key not_in c.entries { return }
	} else if !texture_valid(tex) { return }
	sampler, sampler_ok := c.gpu.create_sampler(c.gpu.ctx, tex.sampler)
	if !sampler_ok { return }
	descs: [1]sg.Image_Desc
	if len(tex.levels) > 0 { descs[0] = texture_image_desc(tex) }
	entry, image_ok := texture_cache_acquire_copies(c, tex.key, descs[:])
	if !image_ok { c.gpu.destroy_sampler(c.gpu.ctx, sampler); return }
	return {image = entry.images[0], view = entry.views[0], sampler = sampler, shared = entry}, true
}

// On a hit the descs are not read. A zero key finds nothing, so an asset
// without a key never shares another's images.
texture_cache_acquire_copies :: proc(c: ^Texture_Cache, key: Texture_Key, descs: []sg.Image_Desc) -> (entry: ^Texture_Image, ok: bool) {
	if key.digest == {} || len(descs) == 0 || len(descs) > TEXTURE_COPIES_MAX { return }
	found: bool
	entry, found = c.entries[key]
	if found {
		c.hits += 1
		entry.refs += 1
		c.references += 1
		c.referenced_payload_bytes += entry.payload_bytes
		return entry, true
	}
	staged := Texture_Image{key = key}
	for desc in descs {
		texture_cache_stage(c, &staged, desc) or_return
	}
	return texture_cache_insert(c, &staged), true
}

// Makes one more GPU copy of a key that the cache does not hold yet, so a
// caller can make the copies of one key over several Frames. On a failure
// it destroys every copy staged holds.
texture_cache_stage :: proc(c: ^Texture_Cache, staged: ^Texture_Image, desc: sg.Image_Desc) -> bool {
	assert(staged.copies < TEXTURE_COPIES_MAX)
	i := staged.copies
	image_ok: bool
	staged.images[i], staged.views[i], image_ok = c.gpu.create_image(c.gpu.ctx, desc)
	if !image_ok {
		texture_cache_unstage(c, staged)
		return false
	}
	staged.copies += 1
	staged.payload_bytes += u64(desc.data.size)
	return true
}

texture_cache_unstage :: proc(c: ^Texture_Cache, staged: ^Texture_Image) {
	for i in 0 ..< staged.copies { c.gpu.destroy_image(c.gpu.ctx, staged.images[i], staged.views[i]) }
	staged^ = {key = staged.key}
}

// Puts a staged key's copies in the cache, with one reference for the
// caller, and empties staged. If the cache holds the key by now, the staged
// copies go and the caller gets a reference to the cache's.
texture_cache_insert :: proc(c: ^Texture_Cache, staged: ^Texture_Image) -> ^Texture_Image {
	if held, found := texture_cache_hold(c, staged.key); found {
		texture_cache_unstage(c, staged)
		return held
	}
	entry := new(Texture_Image, c.allocator)
	entry^ = staged^
	staged^ = {key = staged.key}
	entry.refs = 1
	if c.entries == nil { c.entries = make(map[Texture_Key]^Texture_Image, c.allocator) }
	c.entries[entry.key] = entry
	c.unique_payload_bytes += entry.payload_bytes
	c.references += 1
	c.referenced_payload_bytes += entry.payload_bytes
	return entry
}

// One more reference to the images of a key the cache holds. It is not a
// hit: a Load holds the images until the mesh or Image that uses them uploads.
texture_cache_hold :: proc(c: ^Texture_Cache, key: Texture_Key) -> (entry: ^Texture_Image, ok: bool) {
	entry, ok = c.entries[key]
	if !ok { return nil, false }
	entry.refs += 1
	c.references += 1
	c.referenced_payload_bytes += entry.payload_bytes
	return entry, true
}

// Parts borrow Mesh_Texture values. Only the owning mesh slot releases its reference.
texture_cache_release :: proc(c: ^Texture_Cache, tex: Mesh_Texture) {
	if tex.shared == nil { return }
	c.gpu.destroy_sampler(c.gpu.ctx, tex.sampler)
	texture_cache_release_copies(c, tex.shared)
}

texture_cache_release_copies :: proc(c: ^Texture_Cache, entry: ^Texture_Image) {
	if entry == nil { return }
	entry.refs -= 1
	c.references -= 1
	c.referenced_payload_bytes -= entry.payload_bytes
	if entry.refs == 0 {
		delete_key(&c.entries, entry.key)
		c.unique_payload_bytes -= entry.payload_bytes
		for i in 0 ..< entry.copies { c.gpu.destroy_image(c.gpu.ctx, entry.images[i], entry.views[i]) }
		free(entry, c.allocator)
	}
}

texture_cache_destroy :: proc(c: ^Texture_Cache) {
	assert(len(c.entries) == 0 && c.references == 0)
	delete(c.entries)
	c.entries = nil
}

texture_gpu_create_image :: proc(_: rawptr, desc: sg.Image_Desc) -> (image: sg.Image, view: sg.View, ok: bool) {
	image = sg.make_image(desc)
	if sg.query_image_state(image) != .VALID {
		if image.id != 0 { sg.destroy_image(image) }
		return {}, {}, false
	}
	view = sg.make_view({texture = {image = image}})
	if sg.query_view_state(view) != .VALID {
		if view.id != 0 { sg.destroy_view(view) }
		sg.destroy_image(image)
		return {}, {}, false
	}
	return image, view, true
}

texture_gpu_destroy_image :: proc(_: rawptr, image: sg.Image, view: sg.View) {
	sg.destroy_view(view)
	sg.destroy_image(image)
}

texture_gpu_create_sampler :: proc(_: rawptr, s: Texture_Sampler) -> (sampler: sg.Sampler, ok: bool) {
	sampler = sg.make_sampler({min_filter = s.min_filter, mag_filter = s.mag_filter, mipmap_filter = s.mipmap_filter, wrap_u = s.wrap_u, wrap_v = s.wrap_v, label = "mesh-sampler"})
	if sg.query_sampler_state(sampler) != .VALID {
		if sampler.id != 0 { sg.destroy_sampler(sampler) }
		return {}, false
	}
	return sampler, true
}

texture_gpu_destroy_sampler :: proc(_: rawptr, sampler: sg.Sampler) { sg.destroy_sampler(sampler) }

texture_cache_report :: proc(c: ^Texture_Cache) {
	if value, _ := system.lookup_env("ROCCO_TEXTURE_CACHE_REPORT", context.temp_allocator); value != "1" { return }
	ordinary, cutoff, pack_images, skies: int
	for key in c.entries {
		switch {
		case key.shape == .Cube: skies += 1
		case key.role == .Srgb_And_Linear: pack_images += 1
		case key.cutoff_bits == 0: ordinary += 1
		case: cutoff += 1
		}
	}
	system.eprintfln("texture_cache live_images=%v references=%v hits=%v unique_payload_bytes=%v referenced_payload_bytes=%v native_allocated_bytes=%v ordinary_images=%v cutoff_images=%v pack_images=%v skies=%v", len(c.entries), c.references, c.hits, c.unique_payload_bytes, c.referenced_payload_bytes, texture_cache_native_bytes(c), ordinary, cutoff, pack_images, skies)
}
