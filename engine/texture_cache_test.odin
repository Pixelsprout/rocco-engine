#+test
package engine

import sg "../sokol-odin/sokol/gfx"
import "core:hash"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Texture_Fake_GPU :: struct {
	next: u32,
	live_images, live_samplers: map[u32]bool,
	image_formats: map[u32]sg.Pixel_Format,
	// A hash of the bytes that each live image got.
	image_hashes: map[u32]u64,
	sampler_settings: map[u32]Texture_Sampler,
	images_created, images_destroyed, samplers_destroyed: int,
	fail_image_at, image_attempts, fail_sampler_at, sampler_attempts: int,
}

texture_fake_image :: proc(ctx: rawptr, desc: sg.Image_Desc) -> (sg.Image, sg.View, bool) {
	f := (^Texture_Fake_GPU)(ctx)
	f.image_attempts += 1
	if f.image_attempts == f.fail_image_at { return {}, {}, false }
	f.next += 1
	f.live_images[f.next] = true
	f.image_formats[f.next] = desc.pixel_format
	f.image_hashes[f.next] = hash.fnv64a(([^]byte)(desc.data.ptr)[:desc.data.size])
	f.images_created += 1
	return {id = f.next}, {id = f.next}, true
}

texture_fake_image_destroy :: proc(ctx: rawptr, image: sg.Image, _: sg.View) {
	f := (^Texture_Fake_GPU)(ctx)
	assert(f.live_images[image.id])
	delete_key(&f.live_images, image.id)
	delete_key(&f.image_formats, image.id)
	delete_key(&f.image_hashes, image.id)
	f.images_destroyed += 1
}

texture_fake_sampler :: proc(ctx: rawptr, s: Texture_Sampler) -> (sg.Sampler, bool) {
	f := (^Texture_Fake_GPU)(ctx)
	f.sampler_attempts += 1
	if f.sampler_attempts == f.fail_sampler_at { return {}, false }
	f.next += 1
	f.live_samplers[f.next] = true
	f.sampler_settings[f.next] = s
	return {id = f.next}, true
}

texture_fake_sampler_destroy :: proc(ctx: rawptr, sampler: sg.Sampler) {
	f := (^Texture_Fake_GPU)(ctx)
	assert(f.live_samplers[sampler.id])
	delete_key(&f.live_samplers, sampler.id)
	delete_key(&f.sampler_settings, sampler.id)
	f.samplers_destroyed += 1
}

texture_fake_init :: proc(c: ^Texture_Cache, f: ^Texture_Fake_GPU) {
	f.live_images = make(map[u32]bool)
	f.image_formats = make(map[u32]sg.Pixel_Format)
	f.image_hashes = make(map[u32]u64)
	f.live_samplers = make(map[u32]bool)
	f.sampler_settings = make(map[u32]Texture_Sampler)
	c.gpu = {f, texture_fake_image, texture_fake_image_destroy, texture_fake_sampler, texture_fake_sampler_destroy}
}

texture_fake_destroy :: proc(f: ^Texture_Fake_GPU) {
	assert(len(f.live_images) == 0 && len(f.live_samplers) == 0)
	delete(f.live_images)
	delete(f.image_formats)
	delete(f.image_hashes)
	delete(f.live_samplers)
	delete(f.sampler_settings)
}

// The key stands in for the PNG bytes: value picks the bytes and the pixels.
texture_test_data :: proc(cutoff: f32 = 0, value: byte = 127) -> Texture {
	pixels: [16]byte
	for &p in pixels { p = value }
	tex := texture_build(2, 2, pixels[:], {min_filter = .LINEAR, mag_filter = .LINEAR, mipmap_filter = .LINEAR, wrap_u = .REPEAT, wrap_v = .REPEAT, mipmaps = true}, true, context.allocator, cutoff)
	tex.key = texture_key({value}, .Srgb, mipmaps = true, alpha_cutoff = cutoff)
	return tex
}

@(test)
test_texture_cache_shares_images_and_keeps_samplers_per_use :: proc(t: ^testing.T) {
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	tex := texture_test_data(); defer texture_delete(tex, context.allocator)
	a, ok := texture_cache_acquire(&c, tex); testing.expect(t, ok)
	tex.sampler.wrap_u = .CLAMP_TO_EDGE
	tex.sampler.mag_filter = .NEAREST
	b, second := texture_cache_acquire(&c, tex); testing.expect(t, second)
	testing.expect_value(t, a.image, b.image)
	testing.expect_value(t, a.view, b.view)
	testing.expect(t, a.sampler != b.sampler)
	testing.expect_value(t, f.sampler_settings[a.sampler.id].wrap_u, sg.Wrap.REPEAT)
	testing.expect_value(t, f.sampler_settings[b.sampler.id].wrap_u, sg.Wrap.CLAMP_TO_EDGE)
	testing.expect_value(t, f.sampler_settings[b.sampler.id].mag_filter, sg.Filter.NEAREST)
	testing.expect_value(t, c.unique_payload_bytes, u64(20))
	testing.expect_value(t, c.referenced_payload_bytes, u64(40))
	texture_cache_release(&c, a)
	testing.expect(t, f.live_images[b.image.id])
	texture_cache_release(&c, b)
	testing.expect_value(t, f.images_destroyed, 1)
	testing.expect_value(t, f.samplers_destroyed, 2)
	testing.expect_value(t, c.references, u64(0))
	testing.expect_value(t, c.unique_payload_bytes, u64(0))
	testing.expect_value(t, c.referenced_payload_bytes, u64(0))
}

@(test)
test_texture_cache_separates_each_part_of_the_key :: proc(t: ^testing.T) {
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	tex := texture_test_data(); defer texture_delete(tex, context.allocator)
	acquired := make([dynamic]Mesh_Texture); defer delete(acquired)
	base, ok := texture_cache_acquire(&c, tex); testing.expect(t, ok); append(&acquired, base)
	keys := []Texture_Key{
		texture_key({126}, .Srgb, mipmaps = true),
		texture_key({127}, .Linear, mipmaps = true),
		texture_key({127}, .Srgb_And_Linear, mipmaps = true),
		texture_key({127}, .Srgb, mipmaps = false),
		texture_key({127}, .Srgb, mipmaps = true, alpha_cutoff = 0.5),
		texture_key({127}, .Srgb, mipmaps = true, alpha_cutoff = 0.25),
	}
	for key in keys {
		changed := tex
		changed.key = key
		got, valid := texture_cache_acquire(&c, changed); testing.expect(t, valid)
		testing.expect(t, got.image != base.image)
		append(&acquired, got)
	}
	testing.expect_value(t, len(c.entries), 7)
	for texture in acquired { texture_cache_release(&c, texture) }
	testing.expect_value(t, len(c.entries), 0)
}

// The key comes from the PNG bytes, so no pixel compare follows the decode.
@(test)
test_texture_cache_shares_one_image_for_one_key_whatever_the_pixels :: proc(t: ^testing.T) {
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	first := texture_test_data(value = 10); defer texture_delete(first, context.allocator)
	second := texture_test_data(value = 20); defer texture_delete(second, context.allocator)
	second.key = first.key
	a, _ := texture_cache_acquire(&c, first)
	b, _ := texture_cache_acquire(&c, second)
	testing.expect_value(t, a.image, b.image)
	testing.expect_value(t, f.images_created, 1)
	testing.expect_value(t, c.hits, u64(1))
	texture_cache_release(&c, a)
	texture_cache_release(&c, b)
}

@(test)
test_texture_cache_refuses_a_texture_without_a_key :: proc(t: ^testing.T) {
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	tex := texture_test_data(); defer texture_delete(tex, context.allocator)
	tex.key = {}
	_, ok := texture_cache_acquire(&c, tex)
	testing.expect(t, !ok)
	testing.expect_value(t, f.images_created, 0)
	testing.expect_value(t, len(f.live_samplers), 0)
}

@(test)
test_texture_cache_failure_preserves_other_owners_and_allows_retry :: proc(t: ^testing.T) {
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	tex := texture_test_data(); defer texture_delete(tex, context.allocator)
	owner, _ := texture_cache_acquire(&c, tex)
	f.fail_sampler_at = f.sampler_attempts + 1
	_, sampler_ok := texture_cache_acquire(&c, tex)
	testing.expect(t, !sampler_ok)
	changed := texture_test_data(value = 98); defer texture_delete(changed, context.allocator)
	f.fail_image_at = f.image_attempts + 1
	_, image_ok := texture_cache_acquire(&c, changed)
	testing.expect(t, !image_ok)
	testing.expect(t, f.live_images[owner.image.id])
	testing.expect_value(t, c.references, u64(1))
	testing.expect_value(t, len(f.live_samplers), 1)
	fresh, retry := texture_cache_acquire(&c, changed); testing.expect(t, retry)
	testing.expect(t, fresh.image != owner.image)
	texture_cache_release(&c, owner)
	texture_cache_release(&c, fresh)
}

@(test)
test_texture_references_stay_valid_when_cache_grows :: proc(t: ^testing.T) {
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	owners: [100]Mesh_Texture
	for &owner, i in owners {
		tex := texture_test_data(value = byte(i)); defer texture_delete(tex, context.allocator)
		ok: bool; owner, ok = texture_cache_acquire(&c, tex); testing.expect(t, ok)
	}
	for owner in owners { texture_cache_release(&c, owner) }
	testing.expect_value(t, f.images_destroyed, len(owners))
}

@(test)
test_packs_preserve_shared_images_in_both_unload_orders_and_slot_reuse :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	bytes := textured_glb(png_make(2, 2, PNG_RGBA, {1,2,3,255,1,2,3,255,1,2,3,255,1,2,3,255}), second = `,{"attributes":{"POSITION":0,"NORMAL":1},"indices":3,"material":1}`, material = `{"name":"first","pbrMetallicRoughness":{"baseColorTexture":{"index":0}}},{"name":"second","pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}`)
	files["meshes/a.glb"], files["meshes/b.glb"] = bytes, bytes
	dir := temp_assets_dir(t, files); defer os.remove_all(dir)
	for reverse in 0 ..< 2 {
		table: Mesh_Table; mesh_table_init(&table, 8, context.allocator, context.allocator)
		f: Texture_Fake_GPU; texture_fake_init(&table.texture_cache, &f)
		p: Packs; packs_init(&p, dir, context.allocator)
		skies: Sky_Table; images: Image_Table; audio: Audio
		packs_attach(&p, &table, &skies, &images, &audio, context.allocator)
		for cycle in 0 ..< 4 {
			a, _ := pack_load(&p, "A", {"mesh/a"}, context.temp_allocator)
			b, _ := pack_load(&p, "B", {"mesh/b"}, context.temp_allocator)
			shared, _ := pack_load(&p, "Shared", {"mesh/a"}, context.temp_allocator)
			testing.expect_value(t, a[0].id, shared[0].id)
			testing.expect(t, pack_unload(&p, "Shared"))
			testing.expect_value(t, table.texture_cache.references, u64(0))
			for id in ([]u32{a[0].id, b[0].id}) {
				m, _ := mesh_lookup(&table, id)
				testing.expect(t, mesh_textures_upload(&table, m))
				testing.expect_value(t, m.parts[0].texture.image, m.parts[1].texture.image)
			}
			testing.expect_value(t, table.texture_cache.references, u64(2))
			first := "A" if reverse == 0 else "B"
			last := "B" if reverse == 0 else "A"
			testing.expect(t, pack_unload(&p, first))
			testing.expect_value(t, len(f.live_images), 1)
			testing.expect_value(t, table.texture_cache.references, u64(1))
			testing.expect(t, pack_unload(&p, last))
			testing.expect_value(t, len(f.live_images), 0)
			testing.expect_value(t, table.texture_cache.references, u64(0))
			_, stale := mesh_lookup(&table, a[0].id); testing.expect(t, !stale)
			testing.expect_value(t, f.images_destroyed, cycle + 1)
		}
		packs_destroy(&p)
		mesh_table_destroy(&table)
		texture_fake_destroy(&f)
	}
}

@(test)
test_glb_files_share_an_image_only_for_equal_png_bytes_and_role :: proc(t: ^testing.T) {
	png := png_make(2, 2, PNG_RGBA, {1,2,3,255,1,2,3,255,1,2,3,255,1,2,3,255})
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/colour.glb"] = textured_glb(png)
	files["meshes/named.glb"] = textured_glb(png, material = `{"name":"other","pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}`)
	files["meshes/data.glb"] = textured_glb(png, material = `{"pbrMetallicRoughness":{"metallicRoughnessTexture":{"index":0}}}`)
	files["meshes/mipped.glb"] = textured_glb(png, texture = `{"source":0,"sampler":0}`, samplers = `"samplers":[{"minFilter":9987}],`)
	dir := temp_assets_dir(t, files); defer os.remove_all(dir)
	table: Mesh_Table; mesh_table_init(&table, 16, context.allocator, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&table.texture_cache, &f)
	p: Packs; packs_init(&p, dir, context.allocator)
	skies: Sky_Table; images: Image_Table; audio: Audio
	packs_attach(&p, &table, &skies, &images, &audio, context.allocator)
	assets, _ := pack_load(&p, "All", {"mesh/colour", "mesh/named", "mesh/data", "mesh/mipped"}, context.temp_allocator)
	parts: [4]Mesh_Part
	for asset, i in assets {
		m, _ := mesh_lookup(&table, asset.id)
		testing.expect(t, mesh_textures_upload(&table, m))
		parts[i] = m.parts[0]
	}
	testing.expect(t, files["meshes/colour.glb"] != nil && !slice.equal(files["meshes/colour.glb"], files["meshes/named.glb"]))
	testing.expect_value(t, parts[1].texture.image, parts[0].texture.image)
	testing.expect(t, parts[2].metallic_roughness.image != parts[0].texture.image)
	testing.expect(t, parts[3].texture.image != parts[0].texture.image)
	testing.expect_value(t, len(table.texture_cache.entries), 3)
	testing.expect(t, pack_unload(&p, "All"))
	packs_destroy(&p)
	mesh_table_destroy(&table)
	texture_fake_destroy(&f)
}

@(test)
test_mesh_partial_texture_upload_releases_cutoff_and_ordinary_references :: proc(t: ^testing.T) {
	table: Mesh_Table; mesh_table_init(&table, 8, context.allocator, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&table.texture_cache, &f)
	defer texture_fake_destroy(&f)
	defer mesh_table_destroy(&table)
	for _ in 0 ..< 3 {
		data := Mesh_Data{textures = make([]Texture, 2)}
		data.textures[0], data.textures[1] = texture_test_data(0.5), texture_test_data(value = 99)
		slot, _ := mesh_table_add(&table, strings.clone("cutout"), data)
		m := &table.meshes[slot]
		f.fail_image_at = f.image_attempts + 3
		testing.expect(t, !mesh_textures_upload(&table, m))
		testing.expect_value(t, table.texture_cache.references, u64(0))
		testing.expect_value(t, len(f.live_samplers), 0)
		testing.expect(t, mesh_textures_upload(&table, m))
		testing.expect(t, m.textures[0].ordinary != nil)
		testing.expect(t, m.textures[0].image != m.textures[0].ordinary.image)
		mesh_table_remove(&table, slot)
	}
}

@(test)
test_mesh_reload_acquires_changed_content_while_previous_mesh_stays_live :: proc(t: ^testing.T) {
	table: Mesh_Table; mesh_table_init(&table, 8, context.allocator, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&table.texture_cache, &f)
	defer texture_fake_destroy(&f)
	defer mesh_table_destroy(&table)
	first_data := Mesh_Data{textures = make([]Texture, 1)}
	first_data.textures[0] = texture_test_data()
	first, _ := mesh_table_add(&table, strings.clone("old"), first_data)
	testing.expect(t, mesh_textures_upload(&table, &table.meshes[first]))
	old_id := mesh_id(&table, first)
	second_data := Mesh_Data{textures = make([]Texture, 1)}
	second_data.textures[0] = texture_test_data(value = 34)
	second, _ := mesh_table_add(&table, strings.clone("changed"), second_data)
	testing.expect(t, mesh_textures_upload(&table, &table.meshes[second]))
	testing.expect(t, table.meshes[first].textures[0].image != table.meshes[second].textures[0].image)
	mesh_table_remove(&table, first)
	testing.expect(t, f.live_images[table.meshes[second].textures[0].image.id])
	reload_data := Mesh_Data{textures = make([]Texture, 1)}
	reload_data.textures[0] = texture_test_data(value = 34)
	reused, _ := mesh_table_add(&table, strings.clone("reload"), reload_data)
	testing.expect_value(t, reused, first)
	testing.expect(t, mesh_textures_upload(&table, &table.meshes[reused]))
	testing.expect_value(t, table.meshes[reused].textures[0].image, table.meshes[second].textures[0].image)
	_, stale := mesh_lookup(&table, old_id); testing.expect(t, !stale)
	mesh_table_remove(&table, second)
	mesh_table_remove(&table, reused)
	testing.expect_value(t, len(table.texture_cache.entries), 0)
}

@(test)
test_headless_mesh_shutdown_needs_no_gpu_and_releases_prepared_data :: proc(t: ^testing.T) {
	table: Mesh_Table; mesh_table_init(&table, 8, context.allocator, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&table.texture_cache, &f)
	defer texture_fake_destroy(&f)
	data := Mesh_Data{textures = make([]Texture, 1)}
	data.textures[0] = texture_test_data(0.5)
	_, added := mesh_table_add(&table, strings.clone("headless"), data)
	testing.expect(t, added)
	testing.expect_value(t, f.images_created, 0)
	mesh_table_destroy(&table)
	testing.expect_value(t, f.samplers_destroyed, 0)
}

// Marks the tables uploaded without sokol, so each add uploads through the fake GPU.
@(test)
test_pack_images_share_copies_only_for_equal_png_bytes :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["a.png"] = png_make(1, 1, PNG_RGBA, {1, 2, 3, 255})
	files["b.png"] = files["a.png"]
	files["c.png"] = png_make(1, 1, PNG_RGBA, {1, 2, 4, 255})
	dir := temp_assets_dir(t, files); defer os.remove_all(dir)
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	table: Image_Table; image_table_init(&table, 4, context.allocator, context.allocator)
	table.textures, table.uploaded = &c, true
	ids: [3]u32
	for name, i in ([]string{"image/a", "image/b", "image/c"}) {
		ok: bool; ids[i], _, ok = image_load_file(&table, dir, name); testing.expect(t, ok)
	}
	a, _ := image_lookup(&table, ids[0])
	b, _ := image_lookup(&table, ids[1])
	other, _ := image_lookup(&table, ids[2])
	testing.expect(t, a.image.id != 0 && a.image != a.linear_image)
	testing.expect_value(t, b.image, a.image)
	testing.expect_value(t, b.linear_image, a.linear_image)
	testing.expect_value(t, b.view, a.view)
	testing.expect(t, other.image != a.image && other.linear_image != a.linear_image)
	testing.expect_value(t, f.images_created, 4)
	image_table_remove(&table, image_slot(ids[0]))
	testing.expect(t, f.live_images[b.image.id] && f.live_images[b.linear_image.id])
	image_table_remove(&table, image_slot(ids[1]))
	testing.expect_value(t, f.images_destroyed, 2)
	image_table_destroy(&table)
	testing.expect_value(t, len(c.entries), 0)
}

@(test)
test_skies_share_copies_only_for_equal_faces :: proc(t: ^testing.T) {
	a := png_make(1, 1, PNG_RGBA, {1, 2, 3, 255})
	b := png_make(1, 1, PNG_RGBA, {1, 2, 4, 255})
	files := make(map[string][]byte, context.temp_allocator)
	for face, i in SKY_FACES {
		files[strings.concatenate({"sky/one/", face, ".png"}, context.temp_allocator)] = a
		files[strings.concatenate({"sky/same/", face, ".png"}, context.temp_allocator)] = a
		files[strings.concatenate({"sky/other/", face, ".png"}, context.temp_allocator)] = b if i == 5 else a
	}
	dir := temp_assets_dir(t, files); defer os.remove_all(dir)
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	table: Sky_Table; sky_table_init(&table, 4, context.allocator, context.allocator)
	table.textures, table.uploaded = &c, true
	sky_dir := strings.concatenate({dir, "/sky"}, context.temp_allocator)
	ids: [3]u32
	for name, i in ([]string{"sky/one", "sky/same", "sky/other"}) {
		ok: bool; ids[i], _, ok = sky_load_dir(&table, sky_dir, name); testing.expect(t, ok)
	}
	one, _ := sky_resolve(&table, ids[0])
	same, _ := sky_resolve(&table, ids[1])
	other, _ := sky_resolve(&table, ids[2])
	testing.expect(t, one.texture.image.id != 0)
	for pair in ([][2]Mesh_Texture{{one.texture, same.texture}, {one.linear_texture, same.linear_texture}, {one.diffuse, same.diffuse}, {one.specular, same.specular}}) {
		testing.expect_value(t, pair[1].image, pair[0].image)
	}
	testing.expect(t, other.texture.image != one.texture.image && other.specular.image != one.specular.image)
	testing.expect_value(t, f.images_created, 8)
	sky_table_remove(&table, sky_slot(ids[0]))
	testing.expect(t, f.live_images[same.texture.image.id] && f.live_images[same.specular.image.id])
	sky_table_remove(&table, sky_slot(ids[1]))
	testing.expect_value(t, f.images_destroyed, 4)
	sky_table_destroy(&table)
	testing.expect_value(t, len(c.entries), 0)
}

@(test)
test_a_pack_image_and_a_glb_texture_with_equal_bytes_do_not_share :: proc(t: ^testing.T) {
	png := png_make(1, 1, PNG_RGBA, {1, 2, 3, 255})
	files := make(map[string][]byte, context.temp_allocator)
	files["a.png"] = png
	dir := temp_assets_dir(t, files); defer os.remove_all(dir)
	c: Texture_Cache; texture_cache_init(&c, context.allocator)
	f: Texture_Fake_GPU; texture_fake_init(&c, &f)
	defer texture_fake_destroy(&f)
	defer texture_cache_destroy(&c)
	table: Image_Table; image_table_init(&table, 4, context.allocator, context.allocator)
	table.textures, table.uploaded = &c, true
	id, _, _ := image_load_file(&table, dir, "image/a")
	image, _ := image_lookup(&table, id)
	data, _, _ := glb_parse(textured_glb(png), context.temp_allocator)
	tex, _ := part_texture(data, data.parts[0].texture).?
	mesh_texture, ok := texture_cache_acquire(&c, tex); testing.expect(t, ok)
	testing.expect(t, mesh_texture.image != image.image)
	testing.expect_value(t, len(c.entries), 2)
	texture_cache_release(&c, mesh_texture)
	image_table_destroy(&table)
}
