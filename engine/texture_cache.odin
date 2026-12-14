package engine

import sg "../sokol-odin/sokol/gfx"
import "core:crypto/sha2"
import "core:mem"
import "system"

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
// two images. The sampler is not part of the key.
Texture_Key :: struct {
	digest: [32]byte,
	shape: Texture_Shape,
	role: Texture_Role,
	mipmaps: bool,
	cutoff_bits: u32,
}

Texture_Image :: struct {
	key: Texture_Key,
	image: sg.Image,
	view: sg.View,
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
texture_key :: proc(png: []byte, role: Texture_Role, mipmaps: bool, alpha_cutoff: f32 = 0) -> (key: Texture_Key) {
	key = {shape = .Flat, role = role, mipmaps = mipmaps}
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

// sokol takes 1 to 16 levels, and each must hold RGBA8 texels.
texture_payload :: proc(tex: Texture) -> (payload: u64, ok: bool) {
	if len(tex.levels) == 0 || len(tex.levels) > 16 { return }
	for level in tex.levels {
		if level.width <= 0 || level.height <= 0 || level.width > IMAGE_MAX_SIDE || level.height > IMAGE_MAX_SIDE || len(level.pixels) != level.width * level.height * 4 { return 0, false }
		payload += u64(len(level.pixels))
	}
	return payload, true
}

texture_cache_acquire :: proc(c: ^Texture_Cache, tex: Texture) -> (result: Mesh_Texture, ok: bool) {
	key := tex.key
	payload, valid := texture_payload(tex)
	if !valid || key.digest == {} { return }
	sampler, sampler_ok := c.gpu.create_sampler(c.gpu.ctx, tex.sampler)
	if !sampler_ok { return }
	entry, found := c.entries[key]
	if !found {
		image, view, image_ok := c.gpu.create_image(c.gpu.ctx, texture_image_desc(tex))
		if !image_ok { c.gpu.destroy_sampler(c.gpu.ctx, sampler); return }
		entry = new(Texture_Image, c.allocator)
		entry^ = {key = key, image = image, view = view, payload_bytes = payload}
		if c.entries == nil { c.entries = make(map[Texture_Key]^Texture_Image, c.allocator) }
		c.entries[key] = entry
		c.unique_payload_bytes += payload
	} else { c.hits += 1 }
	entry.refs += 1
	c.references += 1
	c.referenced_payload_bytes += entry.payload_bytes
	return {image = entry.image, view = entry.view, sampler = sampler, shared = entry}, true
}

// Parts borrow Mesh_Texture values. Only the owning mesh slot releases its reference.
texture_cache_release :: proc(c: ^Texture_Cache, tex: Mesh_Texture) {
	entry := tex.shared
	if entry == nil { return }
	c.gpu.destroy_sampler(c.gpu.ctx, tex.sampler)
	entry.refs -= 1
	c.references -= 1
	c.referenced_payload_bytes -= entry.payload_bytes
	if entry.refs == 0 {
		delete_key(&c.entries, entry.key)
		c.unique_payload_bytes -= entry.payload_bytes
		c.gpu.destroy_image(c.gpu.ctx, entry.image, entry.view)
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
	ordinary, cutoff: int
	for key in c.entries { if key.cutoff_bits == 0 { ordinary += 1 } else { cutoff += 1 } }
	system.eprintfln("texture_cache live_images=%v references=%v hits=%v unique_payload_bytes=%v referenced_payload_bytes=%v native_allocated_bytes=%v ordinary_images=%v cutoff_images=%v", len(c.entries), c.references, c.hits, c.unique_payload_bytes, c.referenced_payload_bytes, texture_cache_native_bytes(c), ordinary, cutoff)
}
