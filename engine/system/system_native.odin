#+build !freestanding
package system

import "core:fmt"
import "core:os"

// A web page cannot write its files, so a caller checks this first.
CAN_REPLACE_FILES :: true

Error :: os.Error
File :: os.File
File_Flags :: os.File_Flags
File_Info :: os.File_Info
File_Type :: os.File_Type

args := os.args

close :: os.close
error_string :: os.error_string
exit :: os.exit
ext :: os.ext
file_size :: os.file_size
get_absolute_path :: os.get_absolute_path
get_env :: os.get_env
get_relative_path :: os.get_relative_path
get_working_directory :: os.get_working_directory
is_absolute_path :: os.is_absolute_path
is_file :: os.is_file
lookup_env :: os.lookup_env
lstat :: os.lstat
make_directory :: os.make_directory
open :: os.open
read :: os.read
read_all_directory_by_path :: os.read_all_directory_by_path
remove :: os.remove
split_path :: os.split_path
stem :: os.stem
write :: os.write
write_entire_file :: os.write_entire_file

eprintfln :: fmt.eprintfln
eprintln :: fmt.eprintln
printfln :: fmt.printfln
println :: fmt.println

// Writes data to path.tmp and renames it over path, so path holds either
// its old bytes or all of data. The sync comes before the rename, or a power
// cut could leave path empty. The file keeps its mode, and a new one gets
// 0644. On Windows the only such bit is read-only, and the rename refuses a
// read-only file.
replace_file :: proc(path: string, data: []byte) -> Error {
	mode := os.perm(0o644)
	when ODIN_OS != .Windows {
		old, open_err := os.open(path)
		if open_err == nil {
			defer os.close(old)
			info := os.fstat(old, context.temp_allocator) or_return
			mode = info.mode
		} else if open_err != .Not_Exist {
			return open_err
		}
	}
	temp := fmt.tprintf("%v.tmp", path)
	file := os.open(temp, {.Write, .Create, .Trunc}, mode + {.Write_User}) or_return
	_, err := os.write(file, data)
	when ODIN_OS != .Windows {
		// The umask and an old temporary file can both change the mode of open.
		if err == nil {
			err = os.fchmod(file, mode)
		}
	}
	if err == nil {
		err = os.sync(file)
	}
	if close_err := os.close(file); err == nil {
		err = close_err
	}
	if err == nil {
		err = os.rename(temp, path)
	}
	if err != nil {
		_ = os.remove(temp)
	}
	return err
}

// Refuses a path that exists, also a link.
write_new_file :: proc(path: string, data: []byte) -> Error {
	file := os.open(path, {.Write, .Create, .Excl}, os.perm(0o644)) or_return
	_, err := os.write(file, data)
	if err == nil { err = os.sync(file) }
	if close_err := os.close(file); err == nil { err = close_err }
	return err
}

// system_windows.odin reads files with no shared temp arena.
when ODIN_OS != .Windows {
	read_entire_file :: os.read_entire_file
}
