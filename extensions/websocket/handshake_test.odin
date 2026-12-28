#+test
package rocco_websocket

import "core:testing"

RFC_KEY :: "dGhlIHNhbXBsZSBub25jZQ=="
RFC_ACCEPT :: "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="

@(test)
test_url_parse_reads_the_parts :: proc(t: ^testing.T) {
	cases := []struct {
		text: string,
		url:  Url,
	} {
		{"ws://example.com", {"example.com", 80, "example.com", ""}},
		{"WS://example.com:9001/a?b=c", {"example.com", 9001, "example.com:9001", "/a?b=c"}},
		{"ws://example.com?b", {"example.com", 80, "example.com", "?b"}},
		{"ws://[::1]:81/", {"::1", 81, "[::1]:81", "/"}},
	}
	for c in cases {
		url, _, problem := url_parse(c.text)
		testing.expect_value(t, problem, "")
		testing.expect_value(t, url, c.url)
	}
}

@(test)
test_url_parse_refuses_a_bad_url :: proc(t: ^testing.T) {
	cases := []string{"", "example.com", "http://a", "ws://", "ws://:80", "ws://a:0", "ws://a:65536", "ws://a:x", "ws://a:", "ws://u@a", "ws://a/#f", "ws://a/ b", "ws://a/\r\nX: y", "ws://[::1", "ws://[::1]x"}
	for text in cases {
		_, failure, problem := url_parse(text)
		testing.expectf(t, problem != "", "%q passed", text)
		testing.expect_value(t, failure, Failure.Bad_Url)
	}
	// wss must fail with a word of its own, and never fall back to plain ws.
	_, failure, problem := url_parse("wss://example.com")
	testing.expect(t, problem != "")
	testing.expect_value(t, failure, Failure.Unsupported)
}

@(test)
test_protocols_valid_takes_only_tokens :: proc(t: ^testing.T) {
	for good in ([]string{"", "chat", "chat,v2.json"}) {
		testing.expectf(t, protocols_valid(good), "%q failed", good)
	}
	for bad in ([]string{",", "a,", ",a", "a,,b", "a b", "a\r\nX: y"}) {
		testing.expectf(t, !protocols_valid(bad), "%q passed", bad)
	}
}

@(test)
test_handshake_request_has_the_required_headers :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	url, _, _ := url_parse("ws://example.com:81?q")
	out: [dynamic]byte
	defer delete(out)
	handshake_request(&out, url, "chat,v2", RFC_KEY)
	testing.expect_value(t, string(out[:]), "GET /?q HTTP/1.1\r\nHost: example.com:81\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: " + RFC_KEY + "\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: chat,v2\r\n\r\n")
}

@(test)
test_handshake_check_takes_a_correct_answer :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	protocol, problem := handshake_check("HTTP/1.1 101 Switching Protocols\r\nupgrade: WebSocket\r\nCONNECTION: keep-alive, Upgrade\r\nSec-WebSocket-Accept: " + RFC_ACCEPT + "\r\nSec-WebSocket-Protocol: v2", RFC_KEY, "chat,v2")
	testing.expect_value(t, problem, "")
	testing.expect_value(t, protocol, "v2")
}

@(test)
test_handshake_check_refuses_a_wrong_answer :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	OK :: "HTTP/1.1 101 OK\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
	cases := []string {
		"",
		"HTTP/1.1 404 Not Found",
		"HTTP/1.1 1010",
		OK,
		OK + "Sec-WebSocket-Accept: AAAA",
		"HTTP/1.1 101 OK\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + RFC_ACCEPT,
		"HTTP/1.1 101 OK\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: " + RFC_ACCEPT,
		OK + "Sec-WebSocket-Accept: " + RFC_ACCEPT + "\r\nSec-WebSocket-Protocol: other",
		OK + "Sec-WebSocket-Accept: " + RFC_ACCEPT + "\r\nSec-WebSocket-Extensions: permessage-deflate",
	}
	for head in cases {
		_, problem := handshake_check(head, RFC_KEY, "chat")
		testing.expectf(t, problem != "", "%q passed", head)
	}
}
