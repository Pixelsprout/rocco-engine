#+build !freestanding
package engine

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import "system"

// No name with this prefix is a Windows device, such as con.
STORE_FILE_PREFIX :: "value-"

@(rodata)
STORE_HEX := "0123456789abcdef"

store_place_from_env :: proc(mode: Run_Mode) -> Store_Place {
	get :: proc(name: string) -> string {
		return system.get_env(name, context.temp_allocator)
	}
	return store_place(get(STORE_ENV), mode, person_system(), get)
}

// One file holds one value, and its name holds the key. So one broken file
// loses one value, and two programs can write different keys at one time.
platform_store_read :: proc(s: ^Store, values: ^[dynamic]Saved_Value, allocator: mem.Allocator) {
	if s.place.problem != "" {
		system.eprintfln("the Store %q has no folder: %v", s.name, s.place.problem)
		return
	}
	files, err := system.read_all_directory_by_path(s.dir, context.temp_allocator)
	if err != nil {
		if err != .Not_Exist {
			system.eprintfln("the host cannot read the Store in %v: %v", s.dir, system.error_string(err))
		}
		return
	}
	for file in files {
		key := store_key_of(file.name) or_continue
		path := fmt.tprintf("%v/%v", s.dir, file.name)
		value, why := store_read_file(path, allocator)
		if why != "" {
			system.eprintfln("the Store leaves out %v: %v", path, why)
			continue
		}
		append(values, Saved_Value{strings.clone(key, allocator), value})
	}
}

platform_store_save :: proc(s: ^Store, key, value: string) -> (why: string) {
	if err := store_make_folder(s.dir); err != nil {
		return fmt.tprintf("%v: %v", s.dir, system.error_string(err))
	}
	path := store_path(s, key)
	if err := system.replace_file(path, transmute([]byte)value); err != nil {
		return fmt.tprintf("%v: %v", path, system.error_string(err))
	}
	return ""
}

platform_store_remove :: proc(s: ^Store, key: string) -> (why: string) {
	path := store_path(s, key)
	if err := os.remove(path); err != nil && os.exists(path) {
		return fmt.tprintf("%v: %v", path, system.error_string(err))
	}
	return ""
}

@(private = "file")
store_read_file :: proc(path: string, allocator: mem.Allocator) -> (value, why: string) {
	info, stat_err := os.stat(path, context.temp_allocator)
	if stat_err != nil { return "", system.error_string(stat_err) }
	if info.type != .Regular { return "", "it is not a file" }
	if info.size > STORE_VALUE_LIMIT { return "", "it is too large" }
	bytes, read_err := system.read_entire_file(path, allocator)
	if read_err != nil { return "", system.error_string(read_err) }
	if !utf8.valid_string(string(bytes)) {
		delete(bytes, allocator)
		return "", "it is not UTF-8"
	}
	return string(bytes), ""
}

// Starts at the last folder. A sandbox can refuse a mkdir of an existing
// folder above the ones that it allows.
@(private = "file")
store_make_folder :: proc(path: string) -> os.Error {
	if path == "" || os.is_directory(path) { return nil }
	parent, _ := os.split_path(path)
	if parent != path {
		store_make_folder(parent) or_return
	}
	err := os.make_directory(path, os.perm(0o700))
	// Another program can make the folder at the same time.
	return nil if os.is_directory(path) else err
}

@(private = "file")
store_path :: proc(s: ^Store, key: string) -> string {
	return fmt.tprintf("%v/%v", s.dir, store_file_name(key))
}

// Each byte that is not plain becomes "%" and two lower-case digits. So a key
// cannot leave the folder, and two keys never share a file on a disk that
// ignores case or joins accents.
@(private = "file")
store_file_name :: proc(key: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, STORE_FILE_PREFIX)
	for char in transmute([]u8)key {
		if store_char_plain(char) {
			strings.write_byte(&b, char)
		} else {
			strings.write_byte(&b, '%')
			strings.write_byte(&b, STORE_HEX[char >> 4])
			strings.write_byte(&b, STORE_HEX[char & 15])
		}
	}
	return strings.to_string(b)
}

// Not ok for a file that store_file_name did not name, such as the temporary
// file of a write that a crash stopped.
@(private = "file")
store_key_of :: proc(name: string) -> (key: string, ok: bool) {
	if !strings.has_prefix(name, STORE_FILE_PREFIX) { return }
	text := name[len(STORE_FILE_PREFIX):]
	b := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(text); i += 1 {
		char := text[i]
		if char == '%' {
			if i + 2 >= len(text) { return }
			high, low := strings.index_byte(STORE_HEX, text[i + 1]), strings.index_byte(STORE_HEX, text[i + 2])
			if high < 0 || low < 0 { return }
			char = u8(high << 4 | low)
			i += 2
		}
		strings.write_byte(&b, char)
	}
	key = strings.to_string(b)
	return key, len(key) > 0 && len(key) <= STORE_KEY_LIMIT && utf8.valid_string(key) && store_file_name(key) == name
}
