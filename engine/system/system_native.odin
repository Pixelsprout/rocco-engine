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
get_env :: os.get_env
is_absolute_path :: os.is_absolute_path
lookup_env :: os.lookup_env
open :: os.open
read :: os.read
read_all_directory_by_path :: os.read_all_directory_by_path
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
// cut could leave path empty.
replace_file :: proc(path: string, data: []byte) -> Error {
	temp := fmt.tprintf("%v.tmp", path)
	file := os.open(temp, {.Write, .Create, .Trunc}) or_return
	_, err := os.write(file, data)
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

// system_windows.odin reads files with no shared temp arena.
when ODIN_OS != .Windows {
	read_entire_file :: os.read_entire_file
}
