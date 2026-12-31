#+test
package engine

import "core:image/png"
import "core:math"
import "core:math/rand"
import "core:slice"
import "core:testing"

// Writes the test image in frame memory.
png_make :: proc(width, height, color_type: int, pixels: []byte, depth := 8) -> []byte {
	return png_encode(width, height, pixels, color_type, depth, context.temp_allocator)
}

@(test)
test_png_decode_gives_rgba8_with_opaque_alpha_for_rgb :: proc(t: ^testing.T) {
	width, height, rgba, ok := png_decode(png_make(2, 1, PNG_RGB, {10, 20, 30, 40, 50, 60}))
	testing.expect(t, ok)
	testing.expect_value(t, width, 2)
	testing.expect_value(t, height, 1)
	testing.expect_value(t, len(rgba), 8)
	want := [8]byte{10, 20, 30, 255, 40, 50, 60, 255}
	for b, i in rgba {
		testing.expect_value(t, b, want[i])
	}
}

@(test)
test_png_decode_spreads_gray_over_rgb :: proc(t: ^testing.T) {
	_, _, rgba, ok := png_decode(png_make(1, 1, PNG_GRAY, {77}))
	testing.expect(t, ok)
	testing.expect_value(t, len(rgba), 4)
	want := [4]byte{77, 77, 77, 255}
	for b, i in rgba {
		testing.expect_value(t, b, want[i])
	}
}

@(test)
test_png_decode_keeps_the_high_byte_of_a_16_bit_channel :: proc(t: ^testing.T) {
	_, _, rgba, ok := png_decode(png_make(1, 1, PNG_RGB, {0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc}, depth = 16))
	testing.expect(t, ok)
	want := [4]byte{0x12, 0x56, 0x9a, 255}
	for b, i in rgba {
		testing.expect_value(t, b, want[i])
	}
}

@(test)
test_png_decode_rejects_bytes_that_are_not_a_png :: proc(t: ^testing.T) {
	_, _, _, ok := png_decode(transmute([]byte)string("not a png"))
	testing.expect(t, !ok)
}

@(test)
test_image_bleed_gives_each_transparent_pixel_the_colour_of_its_nearest_visible_pixel :: proc(t: ^testing.T) {
	// One row: opaque red, two transparent black, opaque blue.
	rgba := []byte{255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255}
	image_bleed(4, 1, rgba)
	want := []byte{255, 0, 0, 255, 255, 0, 0, 0, 0, 0, 255, 0, 0, 0, 255, 255}
	for b, i in rgba {
		testing.expectf(t, b == want[i], "byte %v is %v, want %v", i, b, want[i])
	}
}

@(test)
test_image_bleed_averages_the_visible_pixels_at_equal_distance :: proc(t: ^testing.T) {
	rgba := []byte{255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 255, 255}
	image_bleed(3, 1, rgba)
	want := []byte{255, 0, 0, 255, 128, 0, 128, 0, 0, 0, 255, 255}
	for b, i in rgba {
		testing.expectf(t, b == want[i], "byte %v is %v, want %v", i, b, want[i])
	}
}

@(test)
test_image_bleed_reaches_corners_and_far_pixels_wave_by_wave :: proc(t: ^testing.T) {
	// 4 x 3, transparent except one opaque green pixel at (1, 1). The far
	// column x = 3 is two waves out.
	rgba := make([]byte, 4 * 3 * 4, context.temp_allocator)
	rgba[(1 * 4 + 1) * 4 + 1] = 200
	rgba[(1 * 4 + 1) * 4 + 3] = 255
	image_bleed(4, 3, rgba)
	for i in 0 ..< 4 * 3 {
		testing.expectf(t, rgba[i * 4 + 1] == 200, "pixel %v green is %v", i, rgba[i * 4 + 1])
		alpha: byte = 255 if i == 1 * 4 + 1 else 0
		testing.expectf(t, rgba[i * 4 + 3] == alpha, "pixel %v alpha is %v", i, rgba[i * 4 + 3])
	}
}

@(test)
test_image_bleed_keeps_partly_transparent_pixels_and_an_image_with_no_visible_pixel :: proc(t: ^testing.T) {
	faint := []byte{10, 20, 30, 1, 40, 50, 60, 255}
	image_bleed(2, 1, faint)
	want := []byte{10, 20, 30, 1, 40, 50, 60, 255}
	for b, i in faint {
		testing.expect_value(t, b, want[i])
	}

	hidden := []byte{10, 20, 30, 0, 40, 50, 60, 0}
	image_bleed(2, 1, hidden)
	want_hidden := []byte{10, 20, 30, 0, 40, 50, 60, 0}
	for b, i in hidden {
		testing.expect_value(t, b, want_hidden[i])
	}
}

@(test)
test_texture_build_without_mipmaps_keeps_one_level :: proc(t: ^testing.T) {
	rgba := make([]byte, 4 * 4 * 4, context.temp_allocator)
	tex := texture_build(4, 4, rgba, {mipmaps = false}, srgb = true, allocator = context.temp_allocator)
	testing.expect_value(t, len(tex.levels), 1)
	testing.expect_value(t, tex.levels[0].width, 4)
	testing.expect_value(t, tex.levels[0].height, 4)
}

@(test)
test_texture_build_halves_each_mipmap_down_to_1_by_1 :: proc(t: ^testing.T) {
	rgba := make([]byte, 5 * 3 * 4, context.temp_allocator)
	tex := texture_build(5, 3, rgba, {mipmaps = true}, srgb = true, allocator = context.temp_allocator)
	want := [][2]int{{5, 3}, {2, 1}, {1, 1}}
	testing.expect_value(t, len(tex.levels), len(want))
	for level, i in tex.levels {
		testing.expect_value(t, [2]int{level.width, level.height}, want[i])
		testing.expect_value(t, len(level.pixels), level.width * level.height * 4)
	}
}

@(test)
test_texture_image_desc_gives_every_mip_level_as_one_packed_range :: proc(t: ^testing.T) {
	rgba := make([]byte, 4 * 4 * 4, context.temp_allocator)
	tex := texture_build(4, 4, rgba, {mipmaps = true}, srgb = false, allocator = context.temp_allocator)
	desc := texture_image_desc(tex)
	testing.expect_value(t, desc.num_mipmaps, 3)
	testing.expect_value(t, desc.data.ptr, rawptr(raw_data(tex.pixels)))
	testing.expect_value(t, desc.data.size, uint((16 + 4 + 1) * 4))
}

// Half black and half white averages to linear 0.5, which is sRGB 188, not 128.
// Alpha is linear already, so it averages as it is.
@(test)
test_texture_build_averages_mipmaps_in_linear_light :: proc(t: ^testing.T) {
	rgba := []byte{0, 0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 0}
	tex := texture_build(2, 2, rgba, {mipmaps = true}, srgb = true, allocator = context.temp_allocator)
	testing.expect_value(t, len(tex.levels), 2)
	top := tex.levels[1].pixels
	want := [4]byte{188, 188, 188, 128}
	for b, i in top {
		testing.expect_value(t, b, want[i])
	}
}

// Whether got is the nearest byte to the exact sRGB value of a linear value.
// Between two bytes, f32 can round a tie to either one.
@(private = "file")
is_nearest_srgb8 :: proc(got: byte, linear: f64) -> bool {
	encoded := linear * 12.92 if linear <= 0.0031308 else 1.055 * math.pow(linear, 1 / 2.4) - 0.055
	return abs(encoded * 255 - f64(got)) < 0.5001
}

@(private = "file")
exact_linear :: proc(v: byte) -> f64 {
	c := f64(v) / 255
	return c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
}

@(test)
test_srgb_tables_give_the_exact_value_over_the_whole_range :: proc(t: ^testing.T) {
	STEPS :: 1 << 20
	tables: Srgb_Tables
	srgb_tables_init(&tables)
	differ := 0
	for i in 0 ..= STEPS {
		if !is_nearest_srgb8(srgb8_from_linear(&tables, f32(i) / STEPS), f64(i) / STEPS) { differ += 1 }
	}
	testing.expectf(t, differ == 0, "%v of %v values differ", differ, STEPS + 1)
	for i in 0 ..< 256 {
		testing.expect_value(t, srgb8_from_linear(&tables, tables.to_linear[i]), byte(i))
	}
}

// Every pair of byte values, as 2 x 2 blocks of a 512 x 512 texture.
@(test)
test_texture_build_averages_every_pair_of_values_exactly :: proc(t: ^testing.T) {
	rgba := make([]byte, 512 * 512 * 4, context.temp_allocator)
	for y in 0 ..< 512 {
		for x in 0 ..< 512 {
			v := byte(x / 2) if (x + y) % 2 == 0 else byte(y / 2)
			for k in 0 ..< 4 { rgba[(y * 512 + x) * 4 + k] = v }
		}
	}
	for srgb in ([]bool{true, false}) {
		tex := texture_build(512, 512, rgba, {mipmaps = true}, srgb, context.temp_allocator)
		differ := 0
		for y in 0 ..< 256 {
			for x in 0 ..< 256 {
				stored := byte((x + y + 1) / 2)
				got := tex.levels[1].pixels[(y * 256 + x) * 4:][:4]
				colour_ok := is_nearest_srgb8(got[0], (exact_linear(byte(x)) + exact_linear(byte(y))) / 2) if srgb else got[0] == stored
				if !colour_ok || got[1] != got[0] || got[2] != got[0] || got[3] != stored { differ += 1 }
			}
		}
		testing.expectf(t, differ == 0, "srgb %v: %v of 65536 pairs differ", srgb, differ)
	}
}

@(test)
test_texture_build_drops_the_last_texel_of_an_odd_side_and_repeats_a_single_one :: proc(t: ^testing.T) {
	Case :: struct {
		width, height: int,
		values:        []byte,
		want:          []byte,
	}
	cases := []Case {
		{3, 1, {10, 20, 90}, {15}},
		{1, 3, {10, 20, 90}, {15}},
		{3, 3, {10, 20, 90, 30, 40, 90, 90, 90, 90}, {25}},
		{4, 1, {10, 20, 30, 40}, {15, 35}},
		{1, 4, {10, 20, 30, 40}, {15, 35}},
	}
	for c in cases {
		rgba := make([]byte, len(c.values) * 4, context.temp_allocator)
		for v, i in c.values {
			for k in 0 ..< 4 { rgba[i * 4 + k] = v }
		}
		tex := texture_build(c.width, c.height, rgba, {mipmaps = true}, false, context.temp_allocator)
		for v, i in tex.levels[1].pixels {
			testing.expectf(t, v == c.want[i / 4], "%v x %v: byte %v is %v, want %v", c.width, c.height, i, v, c.want[i / 4])
		}
	}
}

@(test)
test_texture_build_keeps_level_0_as_given :: proc(t: ^testing.T) {
	rgba := []byte{1, 2, 3, 4, 5, 6, 7, 8}
	tex := texture_build(2, 1, rgba, {mipmaps = true}, srgb = true, allocator = context.temp_allocator)
	for b, i in tex.levels[0].pixels {
		testing.expect_value(t, b, rgba[i])
	}
}

@(test)
test_texture_build_averages_a_linear_texture_as_stored :: proc(t: ^testing.T) {
	rgba := []byte{0, 0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 0}
	tex := texture_build(2, 2, rgba, {mipmaps = true}, srgb = false, allocator = context.temp_allocator)
	testing.expect(t, !tex.srgb)
	top := tex.levels[1].pixels
	want := [4]byte{128, 128, 128, 128}
	for b, i in top {
		testing.expect_value(t, b, want[i])
	}
}

@(test)
test_mask_mips_keep_thin_coverage_without_changing_base_or_rgb :: proc(t: ^testing.T) {
	rgba := make([]byte, 4 * 4 * 4, context.temp_allocator)
	for i in 0 ..< 16 {
		rgba[i * 4 + 0] = 80
		rgba[i * 4 + 1] = 120
		rgba[i * 4 + 2] = 160
		rgba[i * 4 + 3] = 255 if i % 2 == 0 && i / 4 % 2 == 0 else 0
	}
	plain := texture_build(4, 4, rgba, {mipmaps = true}, false, context.temp_allocator)
	mask := texture_build(4, 4, rgba, {mipmaps = true}, false, context.temp_allocator, alpha_cutoff = 0.6)
	for b, i in mask.levels[0].pixels { testing.expect_value(t, b, rgba[i]) }
	for level, mip in mask.levels[1:] {
		for i in 0 ..< level.width * level.height {
			testing.expect(t, f32(plain.levels[mip + 1].pixels[i * 4 + 3]) / 255 < 0.6)
			testing.expect(t, f32(level.pixels[i * 4 + 3]) / 255 >= 0.6)
			for c in 0 ..< 3 { testing.expect_value(t, level.pixels[i * 4 + c], rgba[c]) }
		}
	}
}

@(test)
test_mask_mips_keep_empty_coverage_empty :: proc(t: ^testing.T) {
	rgba := make([]byte, 4 * 4 * 4, context.temp_allocator)
	for i in 0 ..< 16 { rgba[i * 4 + 3] = 64 }
	mask := texture_build(4, 4, rgba, {mipmaps = true}, false, context.temp_allocator, alpha_cutoff = 0.5)
	for level in mask.levels {
		for i in 0 ..< level.width * level.height { testing.expect_value(t, level.pixels[i * 4 + 3], 64) }
	}
}

// Any bytes are the filtered rows of some image, so this reaches each filter
// with each kind of neighbour. core:image/png gives the expected texels.
@(test)
test_png_decode_gives_the_same_texels_as_the_core_decoder_for_each_row_filter :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for size in ([][2]int{{1, 1}, {1, 7}, {7, 1}, {5, 11}, {64, 33}, {129, 40}}) {
		for color_type in ([]int{PNG_RGB, PNG_RGBA}) {
			channels := 3 if color_type == PNG_RGB else 4
			row := size.x * channels
			filtered := make([]byte, (row + 1) * size.y, context.temp_allocator)
			for &b in filtered { b = byte(rand.uint32()) }
			for y in 0 ..< size.y { filtered[y * (row + 1)] = byte(y % 5) if y > 0 else byte(rand.uint32() % 5) }
			bytes := png_encode_filtered(size.x, size.y, filtered, color_type, 8, context.temp_allocator)

			want, err := png.load_from_bytes(bytes, {.alpha_add_if_missing}, context.temp_allocator)
			testing.expect(t, err == nil)
			width, height, got, ok := png_decode(bytes)
			testing.expect(t, ok)
			testing.expect_value(t, [2]int{width, height}, size)
			testing.expectf(t, slice.equal(got, want.pixels[:]), "%v with %v channels", size, channels)
		}
	}
}

@(test)
test_png_decode_refuses_a_row_filter_that_does_not_exist :: proc(t: ^testing.T) {
	filtered := make([]byte, 13 * 2, context.temp_allocator)
	filtered[13] = 5
	_, _, _, ok := png_decode(png_encode_filtered(4, 2, filtered, PNG_RGB, 8, context.temp_allocator))
	testing.expect(t, !ok)
}

// A PNG that core:image/png refuses must not load through the fast path.
@(test)
test_png_decode_refuses_and_reads_the_same_chunk_layouts_as_the_core_decoder :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	plain := png_make(4, 4, PNG_RGB, bc7_test_pixels(4, 4)[:48])
	head := plain[:8]
	ihdr := plain[8:33]
	idat := plain[33:len(plain) - 12]
	idat_data := idat[8:len(idat) - 4]
	iend := plain[len(plain) - 12:]
	chunk :: proc(kind: string, data: []byte) -> []byte {
		out := make([dynamic]byte, context.temp_allocator)
		png_chunk(&out, kind, data)
		return out[:]
	}
	broken :: proc(chunk: []byte) -> []byte {
		out := slice.clone(chunk, context.temp_allocator)
		out[len(out) - 1] ~= 1
		return out
	}
	first, second := chunk("IDAT", idat_data[:20]), chunk("IDAT", idat_data[20:])
	text := chunk("tEXt", {'a', 0, 'b'})
	Case :: struct {
		name:  string,
		parts: [][]byte,
		loads: bool,
	}
	cases := []Case{
		{"plain", {head, ihdr, idat, iend}, true},
		{"two IDATs", {head, ihdr, first, second, iend}, true},
		{"text before and after", {head, ihdr, text, idat, text, iend}, true},
		{"a text chunk with a wrong CRC", {head, ihdr, broken(text), idat, iend}, true},
		{"a background colour", {head, ihdr, chunk("bKGD", {0, 1, 0, 2, 0, 3}), idat, iend}, true},
		{"a suggested palette", {head, ihdr, chunk("PLTE", {1, 2, 3}), idat, iend}, true},
		{"IDATs apart", {head, ihdr, first, text, second, iend}, false},
		{"a chunk before IHDR", {head, text, ihdr, idat, iend}, false},
		{"two IHDRs", {head, ihdr, ihdr, idat, iend}, false},
		{"a palette after IDAT", {head, ihdr, idat, chunk("PLTE", {1, 2, 3}), iend}, false},
		{"a palette of 4 bytes", {head, ihdr, chunk("PLTE", {1, 2, 3, 4}), idat, iend}, false},
		{"a background of 2 bytes", {head, ihdr, chunk("bKGD", {0, 1}), idat, iend}, false},
		{"an iPhone PNG", {head, ihdr, chunk("iDOT", {0}), idat, iend}, false},
		{"an IDAT with a wrong CRC", {head, ihdr, broken(idat), iend}, false},
		{"no IDAT", {head, ihdr, iend}, false},
		{"no IEND", {head, ihdr, idat}, false},
	}
	for c in cases {
		bytes := slice.concatenate(c.parts, context.temp_allocator)
		_, err := png.load_from_bytes(bytes, {.alpha_add_if_missing}, context.temp_allocator)
		testing.expectf(t, (err == nil) == c.loads, "%v: the core decoder gives %v", c.name, err)
		_, _, _, ok := png_decode(bytes)
		testing.expectf(t, ok == c.loads, "%v: loads is %v, want %v", c.name, ok, c.loads)
	}
}

// The header names more texels than core:image/png takes, though each side is
// in range. The rows are missing, so only the fast path's own answer counts.
@(test)
test_png_header_past_the_core_texel_limit_is_not_plain :: proc(t: ^testing.T) {
	testing.expect(t, png_size_is_plain(8192, 8192))
	testing.expect(t, !png_size_is_plain(16384, 8192))
	testing.expect(t, !png_size_is_plain(IMAGE_MAX_SIDE + 1, 1))
	testing.expect(t, !png_size_is_plain(0, 4))
}
