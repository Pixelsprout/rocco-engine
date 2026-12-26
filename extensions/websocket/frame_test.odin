#+test
package rocco_websocket

import "core:strings"
import "core:testing"

// RFC 6455 section 5.7: a masked text frame that holds "Hello".
@(test)
test_frame_write_masks_as_the_rfc_example :: proc(t: ^testing.T) {
	out: [dynamic]byte
	defer delete(out)
	frame_write(&out, .Text, transmute([]byte)string("Hello"), {0x37, 0xfa, 0x21, 0x3d})
	testing.expect_value(t, string(out[:]), "\x81\x85\x37\xfa\x21\x3d\x7f\x9f\x4d\x51\x58")
}

@(test)
test_frame_write_uses_the_shortest_length :: proc(t: ^testing.T) {
	cases := []struct {
		size, header: int,
		length:       byte,
	}{{125, 6, 125}, {126, 8, 126}, {65535, 8, 126}, {65536, 14, 127}}
	for c in cases {
		out: [dynamic]byte
		defer delete(out)
		payload := make([]byte, c.size)
		defer delete(payload)
		frame_write(&out, .Binary, payload, {})
		testing.expect_value(t, len(out), c.header + c.size)
		testing.expect_value(t, out[1], 0x80 | c.length)
	}
}

// A frame cut at any byte is not complete, and the whole one reads back.
@(test)
test_frame_read_waits_for_the_whole_frame :: proc(t: ^testing.T) {
	bytes := make([]byte, 4 + 300)
	defer delete(bytes)
	bytes[0], bytes[1], bytes[2], bytes[3] = 0x82, 126, 1, 44
	for n in 0 ..< len(bytes) {
		_, size, bad := frame_read(bytes[:n])
		testing.expect_value(t, size, 0)
		testing.expect(t, bad == nil)
	}
	frame, size, bad := frame_read(bytes)
	testing.expect(t, bad == nil)
	testing.expect_value(t, size, 304)
	testing.expect_value(t, len(frame.payload), 300)
	testing.expect_value(t, frame.opcode, Opcode.Binary)
	testing.expect(t, frame.fin)
}

@(test)
test_frame_read_refuses_what_a_server_must_not_send :: proc(t: ^testing.T) {
	cases := []struct {
		bytes: string,
		code:  u16,
	} {
		{"\xc1\x00", CLOSE_PROTOCOL_ERROR}, // a reserved bit
		{"\x83\x00", CLOSE_PROTOCOL_ERROR}, // opcode 3
		{"\x81\x80", CLOSE_PROTOCOL_ERROR}, // a mask
		{"\x09\x00", CLOSE_PROTOCOL_ERROR}, // a split ping
		{"\x89\x7e", CLOSE_PROTOCOL_ERROR}, // a long ping
		{"\x82\x7f\x00\x00\x00\x00\x00\x10\x00\x01", CLOSE_TOO_BIG},
		{"\x82\x7f\xff\xff\xff\xff\xff\xff\xff\xff", CLOSE_TOO_BIG},
	}
	for c in cases {
		_, size, bad := frame_read(transmute([]byte)c.bytes)
		violation, is_bad := bad.?
		testing.expectf(t, is_bad, "%q passed", c.bytes)
		testing.expect_value(t, violation.code, c.code)
		testing.expect_value(t, size, 0)
	}
}

@(test)
test_close_payload_cuts_the_reason_between_characters :: proc(t: ^testing.T) {
	buffer: [CONTROL_LIMIT]byte
	long := strings.repeat("é", 100, context.temp_allocator)
	code, reason, bad := close_read(close_payload(&buffer, 3000, long))
	testing.expect(t, bad == nil)
	testing.expect_value(t, code, 3000)
	testing.expect_value(t, reason, long[:122])
}

@(test)
test_close_read_checks_the_code_and_the_reason :: proc(t: ^testing.T) {
	code, _, bad := close_read(nil)
	testing.expect(t, bad == nil)
	testing.expect_value(t, code, CLOSE_NO_CODE)
	cases := []struct {
		payload: string,
		code:    u16,
	}{{"\x03", CLOSE_PROTOCOL_ERROR}, {"\x03\xed", CLOSE_PROTOCOL_ERROR}, {"\x03\xee", CLOSE_PROTOCOL_ERROR}, {"\x03\xe8\xff", CLOSE_BAD_TEXT}}
	for c in cases {
		_, _, bad = close_read(transmute([]byte)c.payload)
		violation, is_bad := bad.?
		testing.expectf(t, is_bad, "%q passed", c.payload)
		testing.expect_value(t, violation.code, c.code)
	}
}
