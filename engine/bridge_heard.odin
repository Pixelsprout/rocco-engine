#+build !freestanding
package engine

import "core:container/queue"
import "core:fmt"
import "core:mem"
import "core:strings"

// The lines that a slow Observer can fall behind before it loses the oldest.
BRIDGE_HEARD_MAX_BYTES :: 1 * mem.Megabyte
// One send holds about this much, so a slow Observer keeps no copy of all lines.
BRIDGE_HEARD_SEND_BYTES :: 64 * mem.Kilobyte

// The newest event lines of the run, once for all Observers. Each Observer
// keeps the number of the line that it gets next, so a slow one costs nothing.
Bridge_Heard :: struct {
	lines: queue.Queue(string),
	// The number of the oldest line in lines.
	first: u64,
	bytes: int,
}

bridge_heard_init :: proc(h: ^Bridge_Heard, allocator: mem.Allocator) {
	queue.init(&h.lines, allocator = allocator)
}

bridge_heard_destroy :: proc(h: ^Bridge_Heard, allocator: mem.Allocator) {
	for queue.len(h.lines) > 0 {
		delete(queue.pop_front(&h.lines), allocator)
	}
	queue.destroy(&h.lines)
}

bridge_heard_end :: proc(h: ^Bridge_Heard) -> u64 {
	return h.first + u64(queue.len(h.lines))
}

// Keeps the newest line, however long it is.
bridge_heard_push :: proc(h: ^Bridge_Heard, line: string, allocator: mem.Allocator) {
	queue.push_back(&h.lines, strings.clone(line, allocator))
	h.bytes += len(line)
	for h.bytes > BRIDGE_HEARD_MAX_BYTES && queue.len(h.lines) > 1 {
		old := queue.pop_front(&h.lines)
		h.bytes -= len(old)
		h.first += 1
		delete(old, allocator)
	}
}

// Appends the next lines for one Observer to out, and moves next past them.
bridge_heard_take :: proc(h: ^Bridge_Heard, next: ^u64, out: ^[dynamic]u8) {
	if next^ < h.first {
		buf: [64]u8
		append(out, fmt.bprintf(buf[:], "{{\"event\":\"lost\",\"count\":%v}}\n", h.first - next^))
		next^ = h.first
	}
	for next^ < bridge_heard_end(h) && len(out) < BRIDGE_HEARD_SEND_BYTES {
		append(out, queue.get(&h.lines, next^ - h.first))
		append(out, '\n')
		next^ += 1
	}
}
