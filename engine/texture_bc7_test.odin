#+test
package engine

import sg "../sokol-odin/sokol/gfx"
import "core:fmt"
import "core:math"
import "core:os"
import "core:testing"

LINEAR_MIPS :: `{"magFilter":9729,"minFilter":9987}`
NEAREST_MIPS :: `{"magFilter":9728,"minFilter":9987}`

// Light to dark shades of one colour, with a little noise. One BC7 block holds
// shades of one colour well, so a low PSNR means a fault and not a hard image.
bc7_test_pixels :: proc(width, height: int) -> []byte {
	rgba := make([]byte, width * height * 4, context.temp_allocator)
	for y in 0 ..< height {
		for x in 0 ..< width {
			shade := 60 + (x + y) * 120 / (width + height) + (x * 7 + y * 13) % 5
			p := rgba[(y * width + x) * 4:]
			p[0] = byte(shade)
			p[1] = byte(shade * 3 / 4)
			p[2] = byte(shade / 2)
			p[3] = 255
		}
	}
	return rgba
}

// Loads one glb and gives the format of the one GPU image it makes.
bc7_loaded_format :: proc(t: ^testing.T, glb: []byte, bc7: bool) -> sg.Pixel_Format {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = glb
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	f.meshes.texture_cache.bc7 = bc7

	pack_request(&f.packs, "room", {"mesh/a"})
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect_value(t, len(f.gpu.image_formats), 1)
	for _, format in f.gpu.image_formats {
		return format
	}
	return .NONE
}

// The RGBA8 texels of one BC7 level.
bc7_test_decode :: proc(level: Image_Level) -> []byte {
	rgba := make([]byte, level.width * level.height * 4, context.temp_allocator)
	across := (level.width + 3) / 4
	for y in 0 ..< level.height {
		for x in 0 ..< level.width {
			block: [64]byte
			rocco_bc7_decode_block(raw_data(block[:]), raw_data(level.pixels[(y / 4 * across + x / 4) * BC7_BLOCK_BYTES:]))
			copy(rgba[(y * level.width + x) * 4:][:4], block[(y % 4 * 4 + x % 4) * 4:][:4])
		}
	}
	return rgba
}

// In dB, over all four channels. A higher number is closer.
bc7_test_psnr :: proc(a, b: []byte) -> f64 {
	sum: f64
	for v, i in a {
		d := f64(v) - f64(b[i])
		sum += d * d
	}
	return 10 * math.log10(255 * 255 * f64(len(a)) / max(sum, 1e-9))
}

@(test)
test_a_converted_texture_is_close_to_its_source_at_each_mip :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// 12 x 20 has mips of 6 x 10, 3 x 5, 1 x 2 and 1 x 1, which do not fill their blocks.
	for size in ([][2]int{{64, 64}, {12, 20}, {4, 4}}) {
		for srgb in ([]bool{true, false}) {
			source := texture_build(size.x, size.y, bc7_test_pixels(size.x, size.y), {mipmaps = true}, srgb, context.temp_allocator)
			converted := texture_to_bc7(source, context.temp_allocator)
			testing.expect_value(t, len(converted.levels), len(source.levels))
			testing.expect(t, texture_valid({format = converted.format, levels = converted.levels}))
			desc := texture_image_desc(converted)
			testing.expect_value(t, int(desc.data.size), len(converted.pixels))
			for level, i in converted.levels {
				decoded := bc7_test_decode(level)
				psnr := bc7_test_psnr(source.levels[i].pixels, decoded)
				testing.expectf(t, psnr > 40, "%v mip %v: %.1f dB", size, i, psnr)
				for j := 3; j < len(decoded); j += 4 {
					testing.expect_value(t, decoded[j], 255)
				}
			}
		}
	}
}

@(test)
test_a_converted_mask_texture_keeps_its_alpha_coverage :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	data, _, err := glb_parse(#load("../examples/mask/assets/meshes/leaf.glb"), context.temp_allocator)
	testing.expect_value(t, err, Glb_Error.None)
	source := data.textures[data.parts[0].texture.? or_else -1]
	testing.expect(t, source.alpha_cutoff > 0)
	converted := texture_to_bc7(source, context.temp_allocator)
	for level, i in converted.levels {
		decoded := bc7_test_decode(level)
		before, after, count := 0, 0, level.width * level.height
		for j := 3; j < len(decoded); j += 4 {
			if f32(source.levels[i].pixels[j]) / 255 >= source.alpha_cutoff { before += 1 }
			if f32(decoded[j]) / 255 >= source.alpha_cutoff { after += 1 }
		}
		testing.expectf(t, after > 0 || before == 0, "mip %v lost its coverage", i)
		testing.expectf(t, abs(after - before) <= count / 100, "mip %v: %v of %v texels pass, not %v", i, after, count, before)
	}
}

@(test)
test_a_load_converts_a_glb_texture_to_bc7_unless_a_rule_keeps_it_rgba8 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	COLOUR :: `{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}`
	DATA :: `{"pbrMetallicRoughness":{"metallicRoughnessTexture":{"index":0}}}`
	Case :: struct {
		name:          string,
		width, height: int,
		sampler:       string,
		material:      string,
		bc7:           bool,
		want:          sg.Pixel_Format,
	}
	cases := []Case{
		{"colour", 8, 8, LINEAR_MIPS, COLOUR, true, .BC7_SRGBA},
		{"data", 8, 8, LINEAR_MIPS, DATA, true, .BC7_RGBA},
		{"not a power of two", 12, 20, LINEAR_MIPS, COLOUR, true, .BC7_SRGBA},
		{"nearest filter", 8, 8, NEAREST_MIPS, COLOUR, true, .SRGB8A8},
		{"width not a multiple of 4", 6, 8, LINEAR_MIPS, COLOUR, true, .SRGB8A8},
		{"height not a multiple of 4", 8, 9, LINEAR_MIPS, COLOUR, true, .SRGB8A8},
		{"GPU without BC7, colour", 8, 8, LINEAR_MIPS, COLOUR, false, .SRGB8A8},
		{"GPU without BC7, data", 8, 8, LINEAR_MIPS, DATA, false, .RGBA8},
	}
	for c in cases {
		png := png_make(c.width, c.height, PNG_RGBA, bc7_test_pixels(c.width, c.height))
		glb := textured_glb(png, texture = `{"source":0,"sampler":0}`, samplers = fmt.tprintf(`"samplers":[%v],`, c.sampler), material = c.material)
		got := bc7_loaded_format(t, glb, c.bc7)
		testing.expectf(t, got == c.want, "%v: %v, not %v", c.name, got, c.want)
	}
}

@(test)
test_a_load_keeps_a_pack_image_and_a_sky_rgba8 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	png := png_make(8, 8, PNG_RGBA, bc7_test_pixels(8, 8))
	files := make(map[string][]byte, context.temp_allocator)
	files["images/coin.png"] = png
	for name in SKY_FACES {
		files[fmt.tprintf("sky/clear/%v.png", name)] = png
	}
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	f.meshes.texture_cache.bc7 = true

	pack_request(&f.packs, "room", {"image/coin", "sky/clear"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(f.gpu.image_formats), 2 + TEXTURE_COPIES_MAX)
	for _, format in f.gpu.image_formats {
		testing.expect(t, format != .BC7_RGBA && format != .BC7_SRGBA)
	}
}

// A mesh with a pixel-art look and one with a smooth look can share a PNG.
@(test)
test_one_png_with_a_nearest_and_a_linear_sampler_makes_an_image_for_each :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	png := png_make(8, 8, PNG_RGBA, bc7_test_pixels(8, 8))
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/linear.glb"] = textured_glb(png, texture = `{"source":0,"sampler":0}`, samplers = `"samplers":[` + LINEAR_MIPS + `],`)
	files["meshes/nearest.glb"] = textured_glb(png, texture = `{"source":0,"sampler":0}`, samplers = `"samplers":[` + NEAREST_MIPS + `],`)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	f.meshes.texture_cache.bc7 = true

	pack_request(&f.packs, "room", {"mesh/linear", "mesh/nearest"})
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	if len(finished) == 0 { return }
	want := [2]sg.Pixel_Format{.BC7_SRGBA, .SRGB8A8}
	for line, i in finished[0].lines {
		mesh, ok := pack_line_mesh(&f.packs, line)
		testing.expect(t, ok)
		testing.expect_value(t, f.gpu.image_formats[mesh.parts[0].texture.image.id], want[i])
	}
}
