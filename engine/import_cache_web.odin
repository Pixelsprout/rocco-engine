#+build freestanding
package engine

// A page has no cache folder.
import_place_from_env :: proc(mode: Run_Mode, exit_after_frames: int) -> Import_Place {
	return {}
}
