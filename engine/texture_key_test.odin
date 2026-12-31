#+test
package engine

import "core:testing"

@(test)
test_texture_key_digest_is_the_sha_256_of_the_png_bytes :: proc(t: ^testing.T) {
	key := texture_key(transmute([]byte)string("abc"), .Srgb, mipmaps = false)
	want := [32]byte{
		0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea, 0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
		0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c, 0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad,
	}
	testing.expect_value(t, key.digest, want)
}

@(test)
test_texture_key_is_equal_only_for_equal_bytes_role_mip_flag_filter_and_cutoff :: proc(t: ^testing.T) {
	png := png_make(2, 1, PNG_RGB, {10, 20, 30, 40, 50, 60})
	base := texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = 0.5)
	testing.expect_value(t, texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = 0.5), base)
	other := png_make(2, 1, PNG_RGB, {10, 20, 30, 40, 50, 61})
	variants := []Texture_Key{
		texture_key(other, .Srgb, mipmaps = true, alpha_cutoff = 0.5),
		texture_key(png, .Linear, mipmaps = true, alpha_cutoff = 0.5),
		texture_key(png, .Srgb_And_Linear, mipmaps = true, alpha_cutoff = 0.5),
		texture_key(png, .Srgb, mipmaps = false, alpha_cutoff = 0.5),
		texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = 0.25),
		texture_key(png, .Srgb, mipmaps = true),
		texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = 0.5, nearest = true),
		texture_key_cube({png, png, png, png, png, png}, .Srgb),
	}
	for variant, i in variants {
		testing.expectf(t, variant != base, "variant %v gives the base key", i)
		for other_variant in variants[i + 1:] { testing.expect(t, variant != other_variant) }
	}
}

// texture_build drops the cutoff without a mip chain, so the key drops it too.
@(test)
test_texture_key_drops_a_cutoff_that_cannot_change_the_image :: proc(t: ^testing.T) {
	png := png_make(1, 1, PNG_RGB, {1, 2, 3})
	plain := texture_key(png, .Srgb, mipmaps = false)
	testing.expect_value(t, texture_key(png, .Srgb, mipmaps = false, alpha_cutoff = 0.5), plain)
	mipped := texture_key(png, .Srgb, mipmaps = true)
	testing.expect_value(t, texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = 0), mipped)
	testing.expect_value(t, texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = 1.5), mipped)
	testing.expect_value(t, texture_key(png, .Srgb, mipmaps = true, alpha_cutoff = -1), mipped)
}

@(test)
test_texture_key_of_a_cube_depends_on_each_face_and_its_place :: proc(t: ^testing.T) {
	a := png_make(1, 1, PNG_RGB, {1, 2, 3})
	b := png_make(1, 1, PNG_RGB, {4, 5, 6})
	base := texture_key_cube({a, a, a, a, a, b}, .Srgb_And_Linear)
	testing.expect_value(t, texture_key_cube({a, a, a, a, a, b}, .Srgb_And_Linear), base)
	testing.expect(t, texture_key_cube({a, a, a, a, b, a}, .Srgb_And_Linear) != base)
	testing.expect(t, texture_key_cube({a, a, a, a, a, a}, .Srgb_And_Linear) != base)
}
