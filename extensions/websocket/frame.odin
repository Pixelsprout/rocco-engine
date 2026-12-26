package rocco_websocket

import "core:encoding/endian"
import "core:unicode/utf8"

// A larger message from the server closes the connection with code 1009. In
// base64 it still fits the host's port queue.
MESSAGE_LIMIT :: 1024 * 1024
// A control frame carries at most this many bytes.
CONTROL_LIMIT :: 125
// A close frame's reason, after the two bytes of its code.
REASON_LIMIT :: CONTROL_LIMIT - 2

CLOSE_NORMAL :: 1000
CLOSE_GOING_AWAY :: 1001
CLOSE_PROTOCOL_ERROR :: 1002
// Never sent: the peer's close frame had no code.
CLOSE_NO_CODE :: 1005
// Never sent: the connection ended with no close frame.
CLOSE_ABNORMAL :: 1006
CLOSE_BAD_TEXT :: 1007
CLOSE_TOO_BIG :: 1009

Opcode :: enum u8 {
	Continuation = 0,
	Text         = 1,
	Binary       = 2,
	Close        = 8,
	Ping         = 9,
	Pong         = 10,
}

Frame :: struct {
	fin:     bool,
	opcode:  Opcode,
	// Borrowed from the bytes that frame_read got.
	payload: []byte,
}

Violation :: struct {
	code:   u16,
	reason: string,
}

// Reads the server frame at the start of bytes. size is 0 when it is not
// complete yet. A server frame has no mask.
frame_read :: proc(bytes: []byte) -> (frame: Frame, size: int, bad: Maybe(Violation)) {
	if len(bytes) < 2 {
		return
	}
	frame.fin = bytes[0] & 0x80 != 0
	if bytes[0] & 0x70 != 0 {
		return frame, 0, Violation{CLOSE_PROTOCOL_ERROR, "a frame has a reserved bit"}
	}
	switch op := bytes[0] & 0x0f; op {
	case 0, 1, 2, 8, 9, 10:
		frame.opcode = Opcode(op)
	case:
		return frame, 0, Violation{CLOSE_PROTOCOL_ERROR, "a frame has an unknown opcode"}
	}
	if bytes[1] & 0x80 != 0 {
		return frame, 0, Violation{CLOSE_PROTOCOL_ERROR, "a server frame has a mask"}
	}
	length, header := u64(bytes[1] & 0x7f), 2
	if frame.opcode >= .Close && (!frame.fin || length > CONTROL_LIMIT) {
		return frame, 0, Violation{CLOSE_PROTOCOL_ERROR, "a control frame is split or too long"}
	}
	switch length {
	case 126:
		header = 4
		if len(bytes) < header {
			return
		}
		length = u64(endian.unchecked_get_u16be(bytes[2:]))
	case 127:
		header = 10
		if len(bytes) < header {
			return
		}
		length = endian.unchecked_get_u64be(bytes[2:])
	}
	// Checked before the payload arrives, so the buffer stays small.
	if length > MESSAGE_LIMIT {
		return frame, 0, Violation{CLOSE_TOO_BIG, "a message is over 1 MiB"}
	}
	if len(bytes) < header + int(length) {
		return
	}
	size = header + int(length)
	frame.payload = bytes[header:size]
	return
}

// Appends a client frame, which always has a mask.
frame_write :: proc(out: ^[dynamic]byte, opcode: Opcode, payload: []byte, mask: [4]byte) {
	append(out, 0x80 | u8(opcode))
	length: [8]byte
	switch {
	case len(payload) <= CONTROL_LIMIT:
		append(out, 0x80 | u8(len(payload)))
	case len(payload) <= int(max(u16)):
		append(out, 0x80 | 126)
		endian.unchecked_put_u16be(length[:], u16(len(payload)))
		append(out, ..length[:2])
	case:
		append(out, 0x80 | 127)
		endian.unchecked_put_u64be(length[:], u64(len(payload)))
		append(out, ..length[:])
	}
	mask := mask
	append(out, ..mask[:])
	start := len(out)
	append(out, ..payload)
	for &b, i in out[start:] {
		b ~= mask[i % 4]
	}
}

// The payload of a close frame. It cuts the reason at a character that fits.
close_payload :: proc(buffer: ^[CONTROL_LIMIT]byte, code: u16, reason: string) -> []byte {
	endian.unchecked_put_u16be(buffer[:], code)
	reason := reason
	if len(reason) > REASON_LIMIT {
		end := REASON_LIMIT
		for end > 0 && !utf8.rune_start(reason[end]) {
			end -= 1
		}
		reason = reason[:end]
	}
	copy(buffer[2:], reason)
	return buffer[:2 + len(reason)]
}

// reason is borrowed from payload.
close_read :: proc(payload: []byte) -> (code: u16, reason: string, bad: Maybe(Violation)) {
	if len(payload) == 0 {
		return CLOSE_NO_CODE, "", nil
	}
	if len(payload) == 1 {
		return 0, "", Violation{CLOSE_PROTOCOL_ERROR, "a close frame has half a code"}
	}
	code = endian.unchecked_get_u16be(payload)
	if !close_code_sendable(code) {
		return 0, "", Violation{CLOSE_PROTOCOL_ERROR, "a close frame has a code that no endpoint may send"}
	}
	reason = string(payload[2:])
	if !utf8.valid_string(reason) {
		return 0, "", Violation{CLOSE_BAD_TEXT, "a close reason is not UTF-8"}
	}
	return
}

close_code_sendable :: proc(code: u16) -> bool {
	switch code {
	case 1000 ..= 1003, 1007 ..= 1014, 3000 ..= 4999:
		return true
	}
	return false
}
