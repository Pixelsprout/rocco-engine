#+build freestanding
package engine

// A page has no folder of the person.
platform_start_folder :: proc() -> string {
	return ""
}
