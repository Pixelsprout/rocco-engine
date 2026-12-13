#+test
package engine

import "core:testing"

@(test)
test_png_decode_grey16_keeps_16_bit_values_row_major :: proc(t: ^testing.T) {
	// Two rows of three big-endian samples.
	pixels := []byte{0x00, 0x00, 0x00, 0x01, 0xff, 0xff, 0x12, 0x34, 0x80, 0x00, 0x00, 0x02}
	width, height, values, err := png_decode_grey16(png_make(3, 2, PNG_GRAY, pixels, depth = 16), context.temp_allocator)
	testing.expect_value(t, err, "")
	testing.expect_value(t, width, 3)
	testing.expect_value(t, height, 2)
	want := []u16{0, 1, 65535, 0x1234, 0x8000, 2}
	testing.expect_value(t, len(values), len(want))
	for v, i in values {
		testing.expectf(t, v == want[i], "value %v is %v, want %v", i, v, want[i])
	}
}

@(test)
test_png_decode_grey16_widens_8_bit_grey_by_257 :: proc(t: ^testing.T) {
	width, height, values, err := png_decode_grey16(png_make(3, 1, PNG_GRAY, {0, 1, 255}), context.temp_allocator)
	testing.expect_value(t, err, "")
	testing.expect_value(t, width, 3)
	testing.expect_value(t, height, 1)
	want := []u16{0, 257, 65535}
	testing.expect_value(t, len(values), len(want))
	for v, i in values {
		testing.expectf(t, v == want[i], "value %v is %v, want %v", i, v, want[i])
	}
}

@(test)
test_png_decode_grey16_rejects_a_colour_png :: proc(t: ^testing.T) {
	_, _, values, err := png_decode_grey16(png_make(1, 1, PNG_RGB, {10, 20, 30}), context.temp_allocator)
	testing.expect(t, err != "")
	testing.expect(t, values == nil)
}

@(test)
test_png_decode_grey16_rejects_a_grey_png_with_a_trns_chunk :: proc(t: ^testing.T) {
	plain := png_make(1, 1, PNG_GRAY, {7})
	// The tRNS chunk goes after the signature and the IHDR chunk.
	ihdr_end := len(PNG_SIGNATURE) + 12 + 13
	out := make([dynamic]byte, 0, len(plain) + 14, context.temp_allocator)
	append(&out, ..plain[:ihdr_end])
	png_chunk(&out, "tRNS", {0, 7})
	append(&out, ..plain[ihdr_end:])
	_, _, values, err := png_decode_grey16(out[:], context.temp_allocator)
	testing.expect(t, err != "")
	testing.expect(t, values == nil)
}

@(test)
test_png_decode_grey16_rejects_bytes_that_are_not_a_png :: proc(t: ^testing.T) {
	_, _, values, err := png_decode_grey16(transmute([]byte)string("not a png"), context.temp_allocator)
	testing.expect(t, err != "")
	testing.expect(t, values == nil)
}
