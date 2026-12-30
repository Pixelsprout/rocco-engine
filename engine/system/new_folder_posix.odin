#+build !freestanding
#+build !windows
package system

import "core:os"

// Gives folder the new path, which is free or an empty folder. rename refuses a
// file, a link and a folder that something filled in the meantime.
move_new_folder :: proc(folder, path: string) -> Error {
	return os.rename(folder, path)
}
