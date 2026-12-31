package engine

import "core:slice"
import "core:strings"
import "core:mem"

STORE_ENV :: "ROCCO_STORE"
STORE_NAME_LIMIT :: 64
STORE_KEY_LIMIT :: 64
STORE_VALUE_LIMIT :: 1 << 20

// Where a run keeps its Stores. The zero value keeps nothing.
Store_Place :: struct {
	keeps:   bool,
	dir:     string,
	// Why a run that keeps values has no dir. Each write gives it.
	problem: string,
}

// The Store that the Launch names. With no name, each write fails.
Store :: struct {
	name:      string,
	place:     Store_Place,
	// The folder of this Store in place.dir. The web has none.
	dir:       string,
	allocator: mem.Allocator,
}

Saved_Value :: struct {
	key:   string,
	value: string,
}

Store_Problem :: enum {
	None,
	Bad_Key,
	No_Store,
	Too_Large,
	Write_Failed,
}

// The folder of the person holds the Stores of a run on the real clock only.
// The other modes are for replays, tests and Drivers. Such a run must not
// depend on one machine's values or change them, so it keeps nothing unless
// ROCCO_STORE names a folder.
store_place :: proc(folder: string, mode: Run_Mode, system: Person_System, get: proc(name: string) -> string) -> Store_Place {
	if folder != "" {
		return {keeps = true, dir = folder}
	}
	if mode != .Real_Clock {
		return {}
	}
	dir, problem := store_person_dir(system, get)
	return {keeps = true, dir = dir, problem = problem}
}

store_person_dir :: proc(system: Person_System, get: proc(name: string) -> string) -> (dir, problem: string) {
	switch system {
	case .Windows:
		dir = get("APPDATA")
		return dir, "APPDATA is not set" if dir == "" else ""
	case .MacOS:
		home := get("HOME")
		if home == "" { return "", "HOME is not set" }
		return strings.concatenate({home, "/Library/Application Support"}, context.temp_allocator), ""
	case .Other:
		// The XDG rules ignore a relative path.
		if data := get("XDG_DATA_HOME"); strings.has_prefix(data, "/") { return data, "" }
		home := get("HOME")
		if home == "" { return "", "HOME is not set" }
		return strings.concatenate({home, "/.local/share"}, context.temp_allocator), ""
	}
	return
}

// The name becomes a folder name, so it holds no character that a file system
// treats in its own way.
store_name_ok :: proc(name: string) -> bool {
	for char in transmute([]u8)name {
		if !store_char_plain(char) { return false }
	}
	return len(name) > 0 && len(name) <= STORE_NAME_LIMIT
}

store_open :: proc(place: Store_Place, name: string, allocator: mem.Allocator) -> Store {
	s := Store{name = strings.clone(name, allocator), place = place, allocator = allocator}
	s.place.dir = strings.clone(place.dir, allocator)
	s.place.problem = strings.clone(place.problem, allocator)
	if name != "" && place.dir != "" {
		// The prefix keeps the Store out of another program's folder, and no
		// name with it is a Windows device.
		s.dir = strings.concatenate({place.dir, "/rocco-", name}, allocator)
	}
	return s
}

store_close :: proc(s: ^Store) {
	delete(s.name, s.allocator)
	delete(s.place.dir, s.allocator)
	delete(s.place.problem, s.allocator)
	delete(s.dir, s.allocator)
	s^ = {}
}

// Every value, sorted by key, because a folder lists its files in any order.
// It logs and leaves out a value that it cannot read.
store_read :: proc(s: ^Store, allocator: mem.Allocator) -> []Saved_Value {
	values := make([dynamic]Saved_Value, allocator)
	if s.name != "" && s.place.keeps {
		platform_store_read(s, &values, allocator)
	}
	slice.sort_by(values[:], proc(a, b: Saved_Value) -> bool {return a.key < b.key})
	return values[:]
}

store_values_destroy :: proc(values: []Saved_Value, allocator: mem.Allocator) {
	for saved in values {
		delete(saved.key, allocator)
		delete(saved.value, allocator)
	}
	delete(values, allocator)
}

// why lives in the temp allocator.
store_save :: proc(s: ^Store, key, value: string) -> (problem: Store_Problem, why: string) {
	problem = store_check(s, key)
	if problem == .None && len(value) > STORE_VALUE_LIMIT {
		problem = .Too_Large
	}
	if problem != .None || !s.place.keeps {
		return
	}
	why = s.place.problem if s.place.problem != "" else platform_store_save(s, key, value)
	return .None if why == "" else .Write_Failed, why
}

// Removing a key that the Store does not have is a success.
store_remove :: proc(s: ^Store, key: string) -> (problem: Store_Problem, why: string) {
	problem = store_check(s, key)
	if problem != .None || !s.place.keeps {
		return
	}
	why = s.place.problem if s.place.problem != "" else platform_store_remove(s, key)
	return .None if why == "" else .Write_Failed, why
}

@(private = "file")
store_check :: proc(s: ^Store, key: string) -> Store_Problem {
	if s == nil || s.name == "" { return .No_Store }
	if len(key) == 0 || len(key) > STORE_KEY_LIMIT { return .Bad_Key }
	return .None
}

// Upper case is not plain, because some disks ignore case.
store_char_plain :: proc(char: u8) -> bool {
	switch char {
	case 'a' ..= 'z', '0' ..= '9', '-', '_':
		return true
	}
	return false
}
