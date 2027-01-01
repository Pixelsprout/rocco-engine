package engine

import "core:bytes"
import "core:mem"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

// The most bytes of one message, without its line end or its header.
LINK_MESSAGE_MAX :: 4 * mem.Megabyte
// More than a line end or a header, and the size that the queue keeps.
LINK_HEADER_COST :: 24
// A header with more digits is no size.
LINK_HEADER_DIGITS :: 12
// A text is one line of JSON, which never starts with it.
LINK_BYTES_MARK :: '#'

// Splits what the Runner sends. A text is one line. A byte message is a line with
// # and its size, and then that many bytes: "#3\nabc".
Link_Reader :: struct {
	buf:       [dynamic]u8,
	start:     int,
	// The bytes before it hold no line end.
	searched:  int,
	// The size of the byte message that comes next, or -1.
	size:      int,
	// The bytes that are left of a byte message that is too long.
	skip:      int,
	// The rest of a line that is too long.
	skip_line: bool,
}

Link_Read_Status :: enum {
	None,
	Message,
	// A message that is too long or not UTF-8.
	Dropped,
	// No later byte has a known meaning.
	Broken,
}

link_reader_init :: proc(f: ^Link_Reader, allocator: mem.Allocator) {
	f.buf = make([dynamic]u8, allocator)
	f.size = -1
}

link_reader_destroy :: proc(f: ^Link_Reader) {
	delete(f.buf)
}

link_reader_reset :: proc(f: ^Link_Reader) {
	clear(&f.buf)
	f^ = {buf = f.buf, size = -1}
}

link_reader_push :: proc(f: ^Link_Reader, data: []u8) {
	remove_range(&f.buf, 0, f.start)
	f.searched -= f.start
	f.start = 0
	append(&f.buf, ..data)
}

// The data of a message is valid until the next push.
link_reader_next :: proc(f: ^Link_Reader) -> (message: Link_Message, status: Link_Read_Status) {
	for {
		left := len(f.buf) - f.start
		if f.skip > 0 {
			skipped := min(f.skip, left)
			link_reader_pass(f, skipped)
			f.skip -= skipped
			return {}, .None if f.skip > 0 else .Dropped
		}
		if f.size >= 0 {
			if left < f.size { return {}, .None }
			data := string(f.buf[f.start:][:f.size])
			link_reader_pass(f, f.size)
			f.size = -1
			return {kind = .Bytes, data = data}, .Message
		}

		found := bytes.index_byte(f.buf[f.searched:], '\n')
		if found < 0 {
			f.searched = len(f.buf)
			// One more for a carriage return.
			if f.skip_line || left > LINK_MESSAGE_MAX + 1 {
				f.skip_line = true
				link_reader_pass(f, left)
			}
			return {}, .None
		}
		line := string(f.buf[f.start:f.searched + found])
		link_reader_pass(f, len(line) + 1)
		if f.skip_line {
			f.skip_line = false
			return {}, .Dropped
		}
		line = strings.trim_suffix(line, "\r")
		switch {
		case line == "":
		case line[0] == LINK_BYTES_MARK:
			size, ok := link_header_size(line[1:])
			if !ok { return {}, .Broken }
			if size > LINK_MESSAGE_MAX {
				f.skip = size
			} else {
				f.size = size
			}
		case len(line) > LINK_MESSAGE_MAX || !utf8.valid_string(line):
			return {}, .Dropped
		case:
			return {kind = .Text, data = line}, .Message
		}
	}
}

@(private = "file")
link_reader_pass :: proc(f: ^Link_Reader, count: int) {
	f.start += count
	f.searched = f.start
}

@(private = "file")
link_header_size :: proc(text: string) -> (size: int, ok: bool) {
	if text == "" || len(text) > LINK_HEADER_DIGITS { return }
	for char in text {
		if char < '0' || char > '9' { return }
	}
	return strconv.parse_int(text, 10)
}

// A text that is not one line, or that looks like a header, would break the
// messages after it.
link_message_fits :: proc(m: Link_Message) -> bool {
	if len(m.data) > LINK_MESSAGE_MAX { return false }
	return m.kind == .Bytes || (strings.index_byte(m.data, '\n') < 0 && (m.data == "" || m.data[0] != LINK_BYTES_MARK))
}

link_message_write :: proc(out: ^[dynamic]u8, m: Link_Message) {
	switch m.kind {
	case .Text:
		append(out, m.data)
		append(out, '\n')
	case .Bytes:
		digits: [LINK_HEADER_DIGITS]u8
		append(out, LINK_BYTES_MARK)
		append(out, strconv.write_int(digits[:], i64(len(m.data)), 10))
		append(out, '\n')
		append(out, m.data)
	}
}
