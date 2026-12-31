package engine

import sg "../sokol-odin/sokol/gfx"
import "core:math"
import "core:math/bits"
import "core:mem"

// sokol takes at most 16 mip levels, and a 32768 texel side needs all 16.
IMAGE_MAX_SIDE :: 1 << 15

// A bucket must be narrower than 1 / (255 * 12.92), the smallest range of
// linear values that one sRGB byte covers. Then a bucket holds at most two bytes.
SRGB_BUCKETS :: 4096

// One block holds 4 x 4 texels.
BC7_BLOCK_BYTES :: 16

Texture_Sampler :: struct {
	min_filter:    sg.Filter,
	mag_filter:    sg.Filter,
	mipmap_filter: sg.Filter,
	wrap_u:        sg.Wrap,
	wrap_v:        sg.Wrap,
	mipmaps:       bool,
}

Texture_Format :: enum u8 {
	Rgba8,
	Bc7,
}

// pixels holds texels or BC7 blocks, by the format of the texture.
Image_Level :: struct {
	width, height: int,
	pixels:        []byte,
}

// Level 0 first. Every level's pixels sit in one allocation. Base
// colour is sRGB; a data texture such as metallic-roughness is linear. The
// texture cache shares one GPU image among the textures with one key.
Texture :: struct {
	key:     Texture_Key,
	format:  Texture_Format,
	levels:  []Image_Level,
	pixels:  []byte,
	sampler: Texture_Sampler,
	srgb:    bool,
	alpha_cutoff: f32,
	// The encoded PNG of a texture that waits for its decode job. It has no
	// levels until the decode.
	png:     []byte,
}

// Both directions of the sRGB curve, with no power function for each texel.
Srgb_Tables :: struct {
	to_linear: [256]f32,
	// The smallest linear value that rounds to each byte. No value reaches the last one.
	starts:    [257]f32,
	// The byte at the low end of each bucket.
	buckets:   [SRGB_BUCKETS + 1]byte,
}

// Gives each fully transparent pixel the average colour of the nearest
// pixels that have one, in waves out from the visible pixels. Alpha stays 0.
// Linear filtering then blends a visible edge with its own colour, not with
// the black of the transparent pixels. With no visible pixel, nothing changes.
image_bleed :: proc(width, height: int, rgba: []byte) {
	Reach :: enum u8 {
		None,
		Queued,
		Coloured,
	}
	reach := make([]Reach, width * height, context.temp_allocator)
	wave := make([dynamic]int, context.temp_allocator)
	next := make([dynamic]int, context.temp_allocator)
	for i in 0 ..< width * height {
		if rgba[i * 4 + 3] > 0 {
			reach[i] = .Coloured
			append(&next, i)
		}
	}
	for len(next) > 0 {
		clear(&wave)
		for i in next {
			for j in image_neighbours(width, height, i) {
				if j >= 0 && reach[j] == .None {
					reach[j] = .Queued
					append(&wave, j)
				}
			}
		}
		// A pixel takes its colour only from earlier waves, so the order in a
		// wave does not change the result.
		for i in wave {
			sum: [3]int
			n := 0
			for j in image_neighbours(width, height, i) {
				if j >= 0 && reach[j] == .Coloured {
					sum += {int(rgba[j * 4]), int(rgba[j * 4 + 1]), int(rgba[j * 4 + 2])}
					n += 1
				}
			}
			for k in 0 ..< 3 {
				rgba[i * 4 + k] = byte((sum[k] + n / 2) / n)
			}
		}
		for i in wave {
			reach[i] = .Coloured
		}
		wave, next = next, wave
	}
}

// An sRGB texture uploads as SRGB8A8, so the GPU decodes it to linear before filtering.
texture_upload :: proc(tex: Texture) -> Mesh_Texture {
	desc := texture_image_desc(tex)
	label := desc.label
	image := sg.make_image(desc)
	s := tex.sampler
	return {
		image = image,
		view = sg.make_view({texture = {image = image}}),
		sampler = sg.make_sampler(
			{
				min_filter = s.min_filter,
				mag_filter = s.mag_filter,
				mipmap_filter = s.mipmap_filter,
				wrap_u = s.wrap_u,
				wrap_v = s.wrap_v,
				label = label,
			},
		),
	}
}

texture_image_desc :: proc(tex: Texture) -> sg.Image_Desc {
	label: cstring = "mesh-base-colour" if tex.srgb else "mesh-linear"
	format: sg.Pixel_Format
	switch tex.format {
	case .Rgba8:
		format = .SRGB8A8 if tex.srgb else .RGBA8
	case .Bc7:
		format = .BC7_SRGBA if tex.srgb else .BC7_RGBA
	}
	desc := sg.Image_Desc {
		width        = i32(tex.levels[0].width),
		height       = i32(tex.levels[0].height),
		num_mipmaps  = i32(len(tex.levels)),
		pixel_format = format,
		label        = label,
	}
	desc.data = image_levels_data(tex.levels)
	return desc
}

texture_level_count :: proc(width, height: int, mipmaps: bool) -> int {
	return int(bits.log2(uint(max(width, height)))) + 1 if mipmaps else 1
}

texture_levels_size :: proc(format: Texture_Format, width, height: int, mipmaps: bool) -> (size: int) {
	for i in 0 ..< texture_level_count(width, height, mipmaps) {
		size += image_level_size(format, max(width >> uint(i), 1), max(height >> uint(i), 1))
	}
	return
}

// The levels of a texture over its packed pixels, level 0 first. Not ok when the
// pixels have another size.
texture_levels :: proc(format: Texture_Format, width, height: int, mipmaps: bool, pixels: []byte, allocator: mem.Allocator) -> (levels: []Image_Level, ok: bool) {
	levels = make([]Image_Level, texture_level_count(width, height, mipmaps), allocator)
	rest := pixels
	for &level, i in levels {
		w, h := max(width >> uint(i), 1), max(height >> uint(i), 1)
		size := image_level_size(format, w, h)
		if size > len(rest) { return nil, false }
		level = {width = w, height = h, pixels = rest[:size]}
		rest = rest[size:]
	}
	return levels, len(rest) == 0
}

image_level_size :: proc(format: Texture_Format, width, height: int) -> int {
	switch format {
	case .Rgba8:
		return width * height * 4
	case .Bc7:
		return (width + 3) / 4 * ((height + 3) / 4) * BC7_BLOCK_BYTES
	}
	return 0
}

// A nearest filter is often pixel art, which BC7 can smear. D3D11 refuses a
// block format whose level 0 is not whole blocks.
texture_converts :: proc(width, height: int, sampler: Texture_Sampler, gpu_bc7: bool) -> bool {
	return gpu_bc7 && !texture_nearest(sampler) && width % 4 == 0 && height % 4 == 0
}

// The filter between mips does not count: it does not show the texels as squares.
texture_nearest :: proc(s: Texture_Sampler) -> bool {
	return s.min_filter == .NEAREST || s.mag_filter == .NEAREST
}

// sokol takes every mip level as one packed range, so each level must
// follow the one before it in memory.
image_levels_data :: proc(levels: []Image_Level) -> sg.Range {
	size := 0
	for level in levels {
		assert(raw_data(level.pixels) == rawptr(uintptr(raw_data(levels[0].pixels)) + uintptr(size)))
		size += len(level.pixels)
	}
	return {ptr = raw_data(levels[0].pixels), size = uint(size)}
}

// Copies rgba into level 0. Each further level averages 2 x 2 texels of the one
// before, down to 1 x 1. An sRGB texture averages its colour in linear light. An
// odd side drops its last texel.
// With borrow, level 0 is rgba itself, so the texture can convert but not upload.
texture_build :: proc(width, height: int, rgba: []byte, sampler: Texture_Sampler, srgb: bool, allocator: mem.Allocator, alpha_cutoff: f32 = 0, borrow := false) -> Texture {
	count := 1
	base := width * height * 4
	total := 0 if borrow else base
	if sampler.mipmaps {
		w, h := width, height
		for w > 1 || h > 1 {
			w, h = max(w / 2, 1), max(h / 2, 1)
			total += w * h * 4
			count += 1
		}
	}

	tex := Texture {
		levels  = make([]Image_Level, count, allocator),
		pixels  = make([]byte, total, allocator),
		sampler = sampler,
		srgb    = srgb,
		alpha_cutoff = alpha_cutoff if count > 1 && alpha_cutoff > 0 && alpha_cutoff <= 1 else 0,
	}
	offset := 0
	tex.levels[0] = {width = width, height = height, pixels = rgba[:base]}
	if !borrow {
		copy(tex.pixels, rgba[:base])
		tex.levels[0].pixels = tex.pixels[:base]
		offset = base
	}

	tables: Srgb_Tables
	if srgb && count > 1 {
		srgb_tables_init(&tables)
	}
	for i in 1 ..< count {
		src := tex.levels[i - 1]
		w, h := max(src.width / 2, 1), max(src.height / 2, 1)
		dst := Image_Level{width = w, height = h, pixels = tex.pixels[offset:][:w * h * 4]}
		offset += w * h * 4
		stride := src.width * 4
		// A side of 1 texel has no second texel, so it reads the first one twice.
		right := 4 if src.width > 1 else 0
		below := stride if src.height > 1 else 0
		assert(len(src.pixels) == src.height * stride)
		#no_bounds_check for y in 0 ..< h {
			upper := raw_data(src.pixels[2 * y * stride:])
			lower := upper[below:]
			out := raw_data(dst.pixels[y * w * 4:])
			for x in 0 ..< w {
				a, b, c, d := upper[x * 8:], upper[x * 8 + right:], lower[x * 8:], lower[x * 8 + right:]
				texel := out[x * 4:]
				if srgb {
					for k in 0 ..< 3 {
						sum := tables.to_linear[a[k]] + tables.to_linear[b[k]] + tables.to_linear[c[k]] + tables.to_linear[d[k]]
						texel[k] = srgb8_from_linear(&tables, sum / 4)
					}
				} else {
					for k in 0 ..< 3 {
						texel[k] = byte((int(a[k]) + int(b[k]) + int(c[k]) + int(d[k]) + 2) / 4)
					}
				}
				texel[3] = byte((int(a[3]) + int(b[3]) + int(c[3]) + int(d[3]) + 2) / 4)
			}
		}
		tex.levels[i] = dst
	}
	if alpha_cutoff > 0 && alpha_cutoff <= 1 {
		texture_preserve_alpha(tex, alpha_cutoff)
	}
	return tex
}


// The 8 pixels around pixel i. A neighbour past the edge is -1.
@(private = "file")
image_neighbours :: proc(width, height, i: int) -> (out: [8]int) {
	x, y := i % width, i / width
	n := 0
	for dy in -1 ..= 1 {
		for dx in -1 ..= 1 {
			if dx == 0 && dy == 0 {
				continue
			}
			nx, ny := x + dx, y + dy
			out[n] = ny * width + nx if nx >= 0 && nx < width && ny >= 0 && ny < height else -1
			n += 1
		}
	}
	return out
}

texture_delete :: proc(tex: Texture, allocator: mem.Allocator) {
	delete(tex.levels, allocator)
	delete(tex.pixels, allocator)
}

srgb_to_linear :: proc(c: f32) -> f32 {
	return c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
}

srgb_tables_init :: proc(t: ^Srgb_Tables) {
	for &v, i in t.to_linear {
		v = srgb_to_linear(f32(i) / 255)
	}
	for i in 1 ..< 256 {
		t.starts[i] = srgb_to_linear((f32(i) - 0.5) / 255)
	}
	t.starts[256] = math.INF_F32
	value := 0
	for &v, i in t.buckets {
		for t.starts[value + 1] <= f32(i) / SRGB_BUCKETS {
			value += 1
		}
		v = byte(value)
	}
}

// The nearest sRGB byte for a linear value of 0 to 1.
srgb8_from_linear :: #force_inline proc(t: ^Srgb_Tables, c: f32) -> byte {
	value := t.buckets[int(c * SRGB_BUCKETS)]
	return value + 1 if c >= t.starts[int(value) + 1] else value
}

// Adjust only completed mips, so each box filter reads unscaled alpha.
texture_preserve_alpha :: proc(tex: Texture, cutoff: f32) {
	base := tex.levels[0].pixels
	visible := 0
	for i := 3; i < len(base); i += 4 {
		if f32(base[i]) / 255 >= cutoff { visible += 1 }
	}
	if visible == 0 { return }
	coverage := f32(visible) / f32(len(base) / 4)
	for level in tex.levels[1:] {
		histogram: [256]int
		for i := 3; i < len(level.pixels); i += 4 { histogram[level.pixels[i]] += 1 }
		desired := max(1, int(math.round(coverage * f32(level.width * level.height))))
		best := int(math.ceil(cutoff * 255))
		current := 0
		for n in histogram[best:] { current += n }
		error := abs(current - desired) if current > 0 else max(int)
		above := 0
		for threshold := 255; threshold > 0; threshold -= 1 {
			above += histogram[threshold]
			if above > 0 && abs(above - desired) < error {
				best, error = threshold, abs(above - desired)
			}
		}
		if error == max(int) { continue }
		// Quantization must leave the selected alpha bin above the shader cutoff.
		scale := math.ceil(cutoff * 255) / f32(best)
		for i := 3; i < len(level.pixels); i += 4 {
			level.pixels[i] = byte(clamp(math.round(f32(level.pixels[i]) * scale), 0, 255))
		}
	}
}

// The size from a PNG's IHDR chunk, with no decode. ok is false for bytes
// that do not start as a PNG, or a side that png_decode refuses.
png_size :: proc(bytes: []byte) -> (width, height: int, ok: bool) {
	SIGNATURE :: [8]byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}
	signature := SIGNATURE
	if len(bytes) < 24 || string(bytes[:8]) != string(signature[:]) || string(bytes[12:16]) != "IHDR" {
		return 0, 0, false
	}
	read :: proc(b: []byte) -> int { return int(b[0]) << 24 | int(b[1]) << 16 | int(b[2]) << 8 | int(b[3]) }
	width, height = read(bytes[16:]), read(bytes[20:])
	if width <= 0 || height <= 0 || width > IMAGE_MAX_SIDE || height > IMAGE_MAX_SIDE {
		return 0, 0, false
	}
	return width, height, true
}

// The levels of the copy point into its own pixels.
texture_clone :: proc(tex: Texture, allocator: mem.Allocator) -> Texture {
	out := tex
	out.png = nil
	out.pixels = make([]byte, len(tex.pixels), allocator)
	copy(out.pixels, tex.pixels)
	out.levels = make([]Image_Level, len(tex.levels), allocator)
	for level, i in tex.levels {
		offset := int(uintptr(raw_data(level.pixels)) - uintptr(raw_data(tex.pixels)))
		out.levels[i] = {width = level.width, height = level.height, pixels = out.pixels[offset:][:len(level.pixels)]}
	}
	return out
}
