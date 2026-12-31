#+build freestanding
package engine

// Every run of a page keeps copies: the browser holds them for the site, and a
// Bridge reaches only a page on this computer.
import_place_from_env :: proc(mode: Run_Mode, exit_after_frames: int) -> Import_Place {
	return {dir = "page", page = true}
}
