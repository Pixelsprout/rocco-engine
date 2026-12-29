#+test
package engine

import "core:testing"

@(test)
test_font_measure_one_glyph_at_the_bake_size :: proc(t: ^testing.T) {
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "A", FONT_BAKE_SIZE), [2]f32{16.154839, 32})
}

@(test)
test_font_measure_scales_with_size :: proc(t: ^testing.T) {
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "A", 16), [2]f32{16.154839 / 2, 16})
}

@(test)
test_font_measure_applies_kerning :: proc(t: ^testing.T) {
	a, b, v, kern: f32 = 16.154839, 15.974194, 15.2, -1.7290323
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "AV", FONT_BAKE_SIZE).x, a + kern + v)
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "AB", FONT_BAKE_SIZE).x, a + b)
}

@(test)
test_font_measure_empty_string_is_one_line_high :: proc(t: ^testing.T) {
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "", FONT_BAKE_SIZE), [2]f32{0, 32})
}

@(test)
test_font_measure_outside_ascii_reads_as_question_mark :: proc(t: ^testing.T) {
	question := font_measure(.AtkinsonHyperlegible, "?", FONT_BAKE_SIZE)
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "é", FONT_BAKE_SIZE), question)
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "\t", FONT_BAKE_SIZE), question)
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "\x7f", FONT_BAKE_SIZE), question)
	testing.expect_value(t, font_measure(.AtkinsonHyperlegible, "A€", FONT_BAKE_SIZE), font_measure(.AtkinsonHyperlegible, "A?", FONT_BAKE_SIZE))
}

// The expected numbers come from the hmtx and GPOS tables of the font files.
@(test)
test_font_measure_uses_the_metrics_of_each_font :: proc(t: ^testing.T) {
	near :: proc(t: ^testing.T, got, want: [2]f32, loc := #caller_location) {
		testing.expectf(t, abs(got.x - want.x) < 1e-4 && got.y == want.y, "got %v, want %v", got, want, loc = loc)
	}
	near(t, font_measure(.SpaceGrotesk, "A", FONT_BAKE_SIZE), {15.849530, 32})
	near(t, font_measure(.SpaceGrotesk, "AV", FONT_BAKE_SIZE), {15.849530 - 1.2288401 + 15.523511, 32})
	near(t, font_measure(.JetBrainsMono, "iiii", FONT_BAKE_SIZE), {4 * 14.545455, 32})
	near(t, font_measure(.JetBrainsMono, "AVWA", FONT_BAKE_SIZE), {4 * 14.545455, 32})
}
