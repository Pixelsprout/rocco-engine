#+build !freestanding
package engine

import "system"

// "" when the system does not know it, such as after someone removed the folder.
platform_start_folder :: proc() -> string {
	folder, err := system.get_working_directory(context.temp_allocator)
	return folder if err == nil else ""
}
