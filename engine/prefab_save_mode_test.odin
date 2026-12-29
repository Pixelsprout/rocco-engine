#+build !windows
#+test
package engine

import "core:fmt"
import "core:os"
import "core:testing"
import "system"

// Windows keeps no such mode, and its rename refuses a read-only file.
@(test)
test_a_replaced_file_keeps_its_mode :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	path := fmt.tprintf("%v/prefabs/yard.json", dir)
	mode :: proc(t: ^testing.T, path: string) -> os.Permissions {
		info, err := os.stat(path, context.temp_allocator)
		testing.expect_value(t, err, nil)
		return info.mode
	}
	for bits in ([]int{0o644, 0o600, 0o664, 0o755}) {
		testing.expect_value(t, os.chmod(path, os.perm(bits)), nil)
		testing.expect_value(t, system.replace_file(path, transmute([]byte)string("{}")), nil)
		testing.expect_value(t, mode(t, path), os.perm(bits))
	}

	added := fmt.tprintf("%v/prefabs/added.json", dir)
	testing.expect_value(t, system.replace_file(added, transmute([]byte)string("{}")), nil)
	testing.expect_value(t, mode(t, added), os.perm(0o644))
}
