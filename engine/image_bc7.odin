package engine

import sg "../sokol-odin/sokol/gfx"
import "core:c"
import "core:mem"
import "core:sync"

when ODIN_OS == .Darwin {
	foreign import bc7 "../build/basisu/bc7_macos_arm64.a"
} else when ODIN_OS == .Linux {
	foreign import bc7 "../build/basisu/bc7_linux_x64.a"
} else when ODIN_OS == .Windows {
	foreign import bc7 "../build/basisu/bc7_windows_x64.lib"
} else {
	// scripts/web/build-host.sh compiles it into the web host.
	foreign import bc7 "env.o"
}

@(private = "file")
g_bc7_once: sync.Once

// scripts/basisu/rocco_bc7.cpp defines these.
@(default_calling_convention = "c")
foreign bc7 {
	rocco_bc7_init :: proc() ---
	rocco_bc7_encode :: proc(blocks: [^]byte, rgba: [^]byte, width, height: c.int32_t) ---
	rocco_bc7_decode_block :: proc(rgba: [^]byte, block: [^]byte) ---
}

// Needs sokol set up.
texture_gpu_bc7 :: proc() -> bool {
	colour, data := sg.query_pixelformat(.BC7_SRGBA), sg.query_pixelformat(.BC7_RGBA)
	return colour.sample && colour.filter && data.sample && data.filter
}

// Converts each level of an RGBA8 texture. A mip under 4 texels fills its
// block with copies of its last texel. A worker thread can call this.
texture_to_bc7 :: proc(tex: Texture, allocator: mem.Allocator) -> Texture {
	sync.once_do(&g_bc7_once, proc() { rocco_bc7_init() })
	total := 0
	for level in tex.levels {
		total += image_level_size(.Bc7, level.width, level.height)
	}
	out := tex
	out.format = .Bc7
	out.pixels = make([]byte, total, allocator)
	out.levels = make([]Image_Level, len(tex.levels), allocator)
	offset := 0
	for level, i in tex.levels {
		size := image_level_size(.Bc7, level.width, level.height)
		out.levels[i] = {width = level.width, height = level.height, pixels = out.pixels[offset:][:size]}
		rocco_bc7_encode(raw_data(out.levels[i].pixels), raw_data(level.pixels), c.int32_t(level.width), c.int32_t(level.height))
		offset += size
	}
	return out
}
