#+build freestanding
package engine

import "core:mem"

// A page keeps RGBA8: it decodes on its main thread, and many phones have no BC7.
texture_gpu_bc7 :: proc() -> bool {
	return false
}

texture_to_bc7 :: proc(_: Texture, _: mem.Allocator) -> Texture {
	unreachable()
}
