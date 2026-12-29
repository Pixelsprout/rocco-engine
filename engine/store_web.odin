#+build freestanding
package engine

import "core:mem"
import "core:strings"

foreign import env "env.o"

@(default_calling_convention = "c")
foreign env {
	rocco_web_store_list :: proc(prefix: [^]u8, prefix_size: i32) -> i32 ---
	rocco_web_store_take :: proc(out: [^]u8) ---
	rocco_web_store_save :: proc(name: [^]u8, name_size: i32, value: [^]u8, value_size: i32) -> i32 ---
	rocco_web_store_remove :: proc(name: [^]u8, name_size: i32) -> i32 ---
}

WEB_STORE_REFUSED :: "the browser did not take the change to localStorage"

// A page has no ROCCO_STORE, and only a page with ?bridge is not on the real
// clock.
store_place_from_env :: proc(mode: Run_Mode) -> Store_Place {
	return {keeps = mode == .Real_Clock}
}

platform_store_read :: proc(s: ^Store, values: ^[dynamic]Saved_Value, allocator: mem.Allocator) {
	prefix := web_store_name(s, "")
	size := rocco_web_store_list(raw_data(prefix), i32(len(prefix)))
	if size <= 0 { return }
	bytes := make([]u8, int(size), context.allocator)
	defer delete(bytes)
	rocco_web_store_take(raw_data(bytes))
	for rest := bytes; len(rest) > 0; {
		key, value: string
		key, rest = web_store_text(rest)
		value, rest = web_store_text(rest)
		if len(key) == 0 || len(key) > STORE_KEY_LIMIT || len(value) > STORE_VALUE_LIMIT { continue }
		append(values, Saved_Value{strings.clone(key, allocator), strings.clone(value, allocator)})
	}
}

platform_store_save :: proc(s: ^Store, key, value: string) -> (why: string) {
	name := web_store_name(s, key)
	return "" if rocco_web_store_save(raw_data(name), i32(len(name)), raw_data(value), i32(len(value))) != 0 else WEB_STORE_REFUSED
}

platform_store_remove :: proc(s: ^Store, key: string) -> (why: string) {
	name := web_store_name(s, key)
	return "" if rocco_web_store_remove(raw_data(name), i32(len(name))) != 0 else WEB_STORE_REFUSED
}

// Games on one site share its localStorage. The name of a Store has no "/", so
// no other Store has a key with this prefix.
@(private = "file")
web_store_name :: proc(s: ^Store, key: string) -> string {
	return strings.concatenate({"rocco/", s.name, "/", key}, context.temp_allocator)
}

// One text of the list: its size in 4 bytes, low byte first, then its UTF-8.
@(private = "file")
web_store_text :: proc(bytes: []u8) -> (text: string, rest: []u8) {
	size := int(bytes[0]) | int(bytes[1]) << 8 | int(bytes[2]) << 16 | int(bytes[3]) << 24
	return string(bytes[4:][:size]), bytes[4 + size:]
}
