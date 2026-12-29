package system

import "core:os"
import "core:strings"
import win32 "core:sys/windows"

// Reads at most three entries, so a folder of many files costs no more. A
// thread can call this: it uses no shared temp arena, as open_read says.
look_at_folder :: proc(path: string) -> (look: Folder_Look, err: Error) {
	if folder := is_folder(path) or_return; !folder { return .Missing, nil }
	if look = first_entry(path) or_return; look == .Empty { return look, nil }
	assets := strings.concatenate({path, `\assets`}, context.temp_allocator)
	if folder := is_folder(assets) or_return; folder { look = .Has_Assets }
	return look, nil
}

@(private = "file")
is_folder :: proc(path: string) -> (yes: bool, err: Error) {
	wide := wide_path(path) or_return
	attributes := win32.GetFileAttributesW(wide)
	if attributes != win32.INVALID_FILE_ATTRIBUTES {
		return attributes & win32.FILE_ATTRIBUTE_DIRECTORY != 0, nil
	}
	switch code := win32.GetLastError(); code {
	case win32.ERROR_FILE_NOT_FOUND, win32.ERROR_PATH_NOT_FOUND, win32.ERROR_INVALID_NAME:
		return false, nil
	case:
		return false, os.Platform_Error(code)
	}
}

@(private = "file")
first_entry :: proc(path: string) -> (look: Folder_Look, err: Error) {
	wide := wide_path(strings.concatenate({path, `\*`}, context.temp_allocator)) or_return
	entry: win32.WIN32_FIND_DATAW
	search := win32.FindFirstFileW(wide, &entry)
	if search == win32.INVALID_HANDLE {
		code := win32.GetLastError()
		// The top folder of an empty drive has no "." entry.
		if code == win32.ERROR_FILE_NOT_FOUND { return .Empty, nil }
		return .Missing, os.Platform_Error(code)
	}
	defer win32.FindClose(search)
	for {
		name := entry.cFileName
		is_dots := name[0] == '.' && (name[1] == 0 || (name[1] == '.' && name[2] == 0))
		if !is_dots { return .Has_Files, nil }
		if !win32.FindNextFileW(search, &entry) { break }
	}
	if code := win32.GetLastError(); code != win32.ERROR_NO_MORE_FILES { return .Missing, os.Platform_Error(code) }
	return .Empty, nil
}
