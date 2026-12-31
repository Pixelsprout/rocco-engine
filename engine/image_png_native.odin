#+build !freestanding
package engine

import "core:compress/deflate"
import "core:encoding/endian"
import "core:hash"
import "core:image"
import "core:image/png"

// Returns RGBA8 in context.temp_allocator. A 16-bit channel keeps its high byte.
png_decode :: proc(bytes: []byte) -> (width, height: int, rgba: []byte, ok: bool) {
	width, height, rgba, ok = png_decode_plain(bytes)
	if ok {
		return
	}
	img, err := png.load_from_bytes(bytes, {.alpha_add_if_missing}, context.temp_allocator)
	if err != nil {
		return 0, 0, nil, false
	}
	if img.width <= 0 || img.height <= 0 || img.width > IMAGE_MAX_SIDE || img.height > IMAGE_MAX_SIDE {
		return 0, 0, nil, false
	}
	if img.depth != 8 && img.depth != 16 {
		return 0, 0, nil, false
	}
	src := img.pixels[:]
	stride := img.depth / 8
	channels := img.channels
	count := img.width * img.height
	if channels < 1 || channels > 4 || len(src) < count * channels * stride {
		return 0, 0, nil, false
	}

	rgba = make([]byte, count * 4, context.temp_allocator)
	for i in 0 ..< count {
		px := src[i * channels * stride:]
		switch channels {
		case 1, 2:
			g := png_channel(px, 0, stride)
			rgba[i * 4 + 0], rgba[i * 4 + 1], rgba[i * 4 + 2] = g, g, g
			rgba[i * 4 + 3] = png_channel(px, 1, stride) if channels == 2 else 255
		case 3, 4:
			for k in 0 ..< 3 {
				rgba[i * 4 + k] = png_channel(px, k, stride)
			}
			rgba[i * 4 + 3] = png_channel(px, 3, stride) if channels == 4 else 255
		}
	}
	return img.width, img.height, rgba, true
}

// Returns one value per sample, row-major, in allocator. An 8-bit sample
// widens by 257, so 255 reads 65535.
png_decode_grey16 :: proc(bytes: []byte, allocator := context.allocator) -> (width, height: int, values: []u16, err: string) {
	img, png_err := png.load_from_bytes(bytes, {.do_not_expand_grayscale, .return_metadata}, context.temp_allocator)
	if png_err != nil {
		return 0, 0, nil, "the file does not decode as a PNG"
	}
	if img.width <= 0 || img.height <= 0 || img.width > IMAGE_MAX_SIDE || img.height > IMAGE_MAX_SIDE {
		return 0, 0, nil, "the PNG size is out of range"
	}
	if img.channels != 1 {
		return 0, 0, nil, "the PNG is not grey"
	}
	// stb_image on the web counts a tRNS chunk as an alpha channel.
	if info, has_info := img.metadata.(^image.PNG_Info); has_info {
		for chunk in info.chunks {
			if chunk.header.type == .tRNS {
				return 0, 0, nil, "the PNG is not grey"
			}
		}
	}
	if img.depth != 8 && img.depth != 16 {
		return 0, 0, nil, "the PNG is not 8 or 16 bits"
	}
	count := img.width * img.height
	src := img.pixels[:]
	if len(src) < count * img.depth / 8 {
		return 0, 0, nil, "the PNG has too few samples"
	}

	values = make([]u16, count, allocator)
	for i in 0 ..< count {
		if img.depth == 16 {
			values[i], _ = endian.get_u16(src[i * 2:], endian.PLATFORM_BYTE_ORDER)
		} else {
			values[i] = u16(src[i]) * 257
		}
	}
	return img.width, img.height, values, ""
}

// core:image/png leaves 16-bit channels in native byte order.
@(private = "file")
png_channel :: proc(px: []byte, k, stride: int) -> byte {
	if stride == 2 {
		n, _ := endian.get_u16(px[k * 2:], endian.PLATFORM_BYTE_ORDER)
		return byte(n >> 8)
	}
	return px[k]
}

// Reads the common PNG: 8-bit RGB or RGBA, one image pass, no transparent
// colour. core:image/png reads it too, but takes twice as long. ok is false for
// every other PNG, for a broken one and for each chunk that core can refuse.
@(private = "file")
png_decode_plain :: proc(bytes: []byte) -> (width, height: int, rgba: []byte, ok: bool) {
	signature := PNG_SIGNATURE
	if len(bytes) < len(signature) || string(bytes[:len(signature)]) != string(signature[:]) {
		return
	}
	channels := 0
	idat: []byte
	joined: [dynamic]byte
	joined.allocator = context.temp_allocator
	last := ""
	rest := bytes[len(signature):]
	chunks: for {
		length := int(endian.get_u32(rest, .Big) or_return)
		if len(rest) < length + 12 {
			return
		}
		data := rest[8:][:length]
		sum := endian.get_u32(rest[8 + length:], .Big) or_return
		if hash.crc32(rest[4:][:length + 4]) != sum {
			return
		}
		kind := string(rest[4:8])
		if (channels == 0) != (kind == "IHDR") || length > (png.MAX_IDAT_SIZE if kind == "IDAT" else png.MAX_CHUNK_SIZE) {
			return
		}
		switch kind {
		case "IHDR":
			if length != 13 {
				return
			}
			width, height = int(endian.unchecked_get_u32be(data)), int(endian.unchecked_get_u32be(data[4:]))
			depth, color_type, compression, filter, interlace := data[8], int(data[9]), data[10], data[11], data[12]
			if depth != 8 || compression != 0 || filter != 0 || interlace != 0 {
				return
			}
			switch color_type {
			case PNG_RGB:
				channels = 3
			case PNG_RGBA:
				channels = 4
			case:
				return
			}
			if !png_size_is_plain(width, height) {
				return
			}
		case "IDAT":
			if idat != nil && last != "IDAT" {
				return
			}
			// Most files have one IDAT, which needs no copy.
			if idat == nil {
				idat = data
			} else {
				if len(joined) == 0 {
					reserve(&joined, len(bytes))
					append(&joined, ..idat)
				}
				append(&joined, ..data)
				idat = joined[:]
			}
			if len(idat) > png.MAX_IDAT_SIZE {
				return
			}
		case "PLTE", "tRNS", "bKGD", "iDOT", "CgBI":
			return
		case "IEND":
			break chunks
		}
		last = kind
		rest = rest[length + 12:]
	}

	size := (width * channels + 1) * height
	filtered := make([dynamic]byte, 0, size, context.temp_allocator)
	if deflate.inflate_zlib(&filtered, idat, size) != nil || len(filtered) != size {
		return
	}
	rgba = make([]byte, width * height * 4, context.temp_allocator)
	ok = png_unfilter(rgba, filtered[:], width, height, 3) if channels == 3 else png_unfilter(rgba, filtered[:], width, height, 4)
	return
}

png_size_is_plain :: proc(width, height: int) -> bool {
	return width > 0 && height > 0 && width <= IMAGE_MAX_SIDE && height <= IMAGE_MAX_SIDE && width * height <= image.MAX_DIMENSIONS
}

// Undoes the row filters and writes RGBA8. a is the texel to the left, and c is
// the one above a, as the PNG specification names them. Most rows use filter 4,
// where each texel waits for a, so vector code is slower here.
@(private = "file")
png_unfilter :: proc(rgba, filtered: []byte, width, height: int, $channels: int) -> bool {
	stride := width * channels + 1
	assert(len(rgba) == width * height * 4 && len(filtered) == stride * height)
	above := raw_data(make([]byte, width * 4, context.temp_allocator))
	#no_bounds_check for y in 0 ..< height {
		filter := filtered[y * stride]
		src := raw_data(filtered[y * stride + 1:])
		dst := raw_data(rgba[y * width * 4:])
		a, c: [channels]i32
		switch filter {
		case 0:
			for x in 0 ..< width {
				#unroll for k in 0 ..< channels { dst[x * 4 + k] = src[x * channels + k] }
				when channels == 3 { dst[x * 4 + 3] = 255 }
			}
		case 1:
			for x in 0 ..< width {
				#unroll for k in 0 ..< channels {
					a[k] += i32(src[x * channels + k])
					dst[x * 4 + k] = byte(a[k])
				}
				when channels == 3 { dst[x * 4 + 3] = 255 }
			}
		case 2:
			for x in 0 ..< width {
				#unroll for k in 0 ..< channels { dst[x * 4 + k] = above[x * 4 + k] + src[x * channels + k] }
				when channels == 3 { dst[x * 4 + 3] = 255 }
			}
		case 3:
			for x in 0 ..< width {
				#unroll for k in 0 ..< channels {
					a[k] = ((a[k] + i32(above[x * 4 + k])) >> 1 + i32(src[x * channels + k])) & 255
					dst[x * 4 + k] = byte(a[k])
				}
				when channels == 3 { dst[x * 4 + 3] = 255 }
			}
		case 4:
			for x in 0 ..< width {
				#unroll for k in 0 ..< channels {
					b := i32(above[x * 4 + k])
					to_a, to_b := b - c[k], a[k] - c[k]
					to_c := abs(to_a + to_b)
					to_a, to_b = abs(to_a), abs(to_b)
					guess := b if to_b <= to_c else c[k]
					guess = a[k] if to_a <= min(to_b, to_c) else guess
					c[k] = b
					a[k] = (guess + i32(src[x * channels + k])) & 255
					dst[x * 4 + k] = byte(a[k])
				}
				when channels == 3 { dst[x * 4 + 3] = 255 }
			}
		case:
			return false
		}
		above = dst
	}
	return true
}
