package engine

import "core:bytes"
import "core:encoding/json"
import "core:mem"
import "core:strings"

// A longer request gets an error reply, so a Driver bug cannot fill memory. One
// step can record LINK_WAITING_MAX of text, and JSON writes a control character
// as 6 bytes. A Driver must be able to send that record back.
BRIDGE_MAX_REQUEST :: 128 * mem.Megabyte
BRIDGE_REQUEST_TOO_LONG :: "the request is longer than 128 MiB"
// The most that the host keeps behind a running step, and reads in one Frame
// from a process that does not drive.
BRIDGE_KEPT_MAX :: 1 * mem.Megabyte
BRIDGE_READ_SIZE :: 16 * mem.Kilobyte
// In bytes, so a name always fits where the host keeps it.
BRIDGE_NAME_MAX :: 64
BRIDGE_UNNAMED :: "unnamed"

// What the transport does after a handler returns. Hold sends no reply and
// reads no request of the Driver until bridge_transport_send_held sends the
// reply. Wait sends no reply, and gives the same line again when no process
// drives.
Bridge_Next :: enum {
	Read,
	Stop,
	Hold,
	Wait,
}

// A connection has no role until its first request.
Bridge_Role :: enum {
	Undecided,
	Driver,
	Observer,
}

// A copy with no allocation, because it outlives the request.
Bridge_Name :: struct {
	buf: [BRIDGE_NAME_MAX]u8,
	len: int,
}

// The process at the other end of a connection. name is from its last hello.
Bridge_Peer :: struct {
	role:       Bridge_Role,
	name:       Bridge_Name,
	// Set by hear. next_heard is the number of the next event line it gets.
	hears:      bool,
	next_heard: u64,
	// Set by hello. The run ends when this Driver leaves.
	ends_run:   bool,
}

Json_Line_Status :: enum {
	None,
	Line,
	Too_Long,
}

// Splits the bytes from the socket into lines. A line is valid until the
// next push.
Json_Lines :: struct {
	buf:      [dynamic]u8,
	start:    int,
	// No line ends between start and here.
	searched: int,
	too_long: bool,
}

// Answers one request line. The transport knows no op. It frees the
// context.temp_allocator after each request, and sends reply with a newline.
Bridge_Handler :: #type proc(ctx: rawptr, peer: ^Bridge_Peer, line: string, reply: ^strings.Builder) -> Bridge_Next

json_lines_init :: proc(f: ^Json_Lines, allocator: mem.Allocator) {
	f.buf = make([dynamic]u8, allocator)
}

json_lines_destroy :: proc(f: ^Json_Lines) {
	delete(f.buf)
}

// True if json_lines_next has something to give before the next push.
json_lines_has_next :: proc(f: ^Json_Lines) -> bool {
	return bytes.index_byte(f.buf[f.searched:], '\n') >= 0
}

json_lines_push :: proc(f: ^Json_Lines, data: []u8) {
	remove_range(&f.buf, 0, f.start)
	f.searched -= f.start
	f.start = 0
	append(&f.buf, ..data)
}

// A blank line is skipped. A trailing carriage return is dropped, so a
// Driver on Windows can send CRLF.
json_lines_next :: proc(f: ^Json_Lines) -> (line: string, status: Json_Line_Status) {
	for {
		found := bytes.index_byte(f.buf[f.searched:], '\n')
		if found < 0 {
			if len(f.buf) - f.start > BRIDGE_MAX_REQUEST {
				f.too_long = true
				clear(&f.buf)
				f.start = 0
			}
			f.searched = len(f.buf)
			return "", .None
		}
		end := f.searched + found
		line = string(f.buf[f.start:end])
		f.start = end + 1
		f.searched = f.start
		if f.too_long {
			f.too_long = false
			return "", .Too_Long
		}
		line = strings.trim_suffix(line, "\r")
		if strings.trim_space(line) != "" {
			return line, .Line
		}
	}
}

bridge_name_string :: proc(name: ^Bridge_Name) -> string {
	return string(name.buf[:name.len])
}

// text has at most BRIDGE_NAME_MAX bytes.
bridge_name_set :: proc(name: ^Bridge_Name, text: string) {
	name.len = copy(name.buf[:], text)
}

// Gives the last line of json_lines_next again. start is lines.start from
// before that call.
json_lines_unread :: proc(f: ^Json_Lines, start: int) {
	f.start, f.searched = start, start
}

// Every reply is one object with ok. A failed one also has error.
bridge_reply_error :: proc(reply: ^strings.Builder, message: string) {
	strings.builder_reset(reply)
	strings.write_string(reply, `{"ok":false`)
	bridge_reply_field(reply, "error", message)
	strings.write_byte(reply, '}')
}

// Writes ,"key":value. value is any type that json.marshal takes.
bridge_reply_field :: proc(reply: ^strings.Builder, key: string, value: any) {
	strings.write_byte(reply, ',')
	_ = json.marshal_to_builder(reply, key, {})
	strings.write_byte(reply, ':')
	_ = json.marshal_to_builder(reply, value, {})
}

