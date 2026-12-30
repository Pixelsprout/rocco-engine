package system

import "core:os"
import win32 "core:sys/windows"

// Gives folder the new path, which is free or an empty folder. os.rename can
// replace a file, and it refuses an empty folder.
move_new_folder :: proc(folder, path: string) -> Error {
	from := wide_path(folder) or_return
	to := wide_path(path) or_return
	attributes := win32.GetFileAttributesW(to)
	exists := attributes != win32.INVALID_FILE_ATTRIBUTES
	// RemoveDirectoryW removes a link to a folder too.
	if exists && attributes & win32.FILE_ATTRIBUTE_REPARSE_POINT != 0 { return .Exist }
	// It refuses a file and a folder that holds something.
	if exists && !win32.RemoveDirectoryW(to) { return os.Platform_Error(win32.GetLastError()) }
	if win32.MoveFileExW(from, to, 0) { return nil }
	err := os.Platform_Error(win32.GetLastError())
	if exists { win32.CreateDirectoryW(to, nil) }
	return err
}
