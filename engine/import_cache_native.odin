#+build !freestanding
package engine

import "system"

import_place_from_env :: proc(mode: Run_Mode, exit_after_frames: int) -> Import_Place {
	get :: proc(name: string) -> string {
		return system.get_env(name, context.temp_allocator)
	}
	return import_place(get(IMPORT_CACHE_ENV), mode, exit_after_frames, person_system(), get)
}
