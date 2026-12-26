package rocco_websocket

import "core:crypto/legacy/sha1"
import "core:encoding/base64"
import "core:fmt"
import "core:strconv"
import "core:strings"

// A longer answer to the upgrade fails the connection.
HANDSHAKE_LIMIT :: 16 * 1024
ACCEPT_GUID :: "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

Url :: struct {
	// An IPv6 address has no brackets here.
	host:   string,
	port:   int,
	// The value of the Host header.
	origin: string,
	// The path and the query.
	target: string,
}

// The words of the failed event. packages/websocket reads them.
Failure :: enum {
	Bad_Url,
	Unsupported,
	Unreachable,
	Rejected,
	Timeout,
}

FAILURE_WORDS := [Failure]string {
	.Bad_Url     = "bad-url",
	.Unsupported = "unsupported",
	.Unreachable = "unreachable",
	.Rejected    = "rejected",
	.Timeout     = "timeout",
}

// The strings of url are borrowed from text. problem is "" on success.
url_parse :: proc(text: string) -> (url: Url, failure: Failure, problem: string) {
	// A byte outside printable ASCII could end the request line early.
	for c in transmute([]byte)text {
		if c <= ' ' || c >= 0x7f {
			return {}, .Bad_Url, "a URL has only printable ASCII and no spaces"
		}
	}
	scheme_end := strings.index(text, "://")
	if scheme_end < 0 {
		return {}, .Bad_Url, "the URL has no scheme"
	}
	switch scheme := text[:scheme_end]; {
	case strings.equal_fold(scheme, "wss"):
		return {}, .Unsupported, "wss needs TLS, which this extension does not have"
	case !strings.equal_fold(scheme, "ws"):
		return {}, .Bad_Url, "the scheme is not ws"
	}
	rest := text[scheme_end + 3:]
	if strings.contains_rune(rest, '#') {
		return {}, .Bad_Url, "a WebSocket URL has no fragment"
	}
	authority_end := strings.index_any(rest, "/?")
	if authority_end < 0 {
		authority_end = len(rest)
	}
	url.origin, url.target = rest[:authority_end], rest[authority_end:]
	if strings.contains_rune(url.origin, '@') {
		return {}, .Bad_Url, "a WebSocket URL has no user name"
	}
	port_text: string
	if strings.has_prefix(url.origin, "[") {
		end := strings.index_byte(url.origin, ']')
		if end < 0 {
			return {}, .Bad_Url, "the IPv6 address has no ]"
		}
		url.host, port_text = url.origin[1:end], url.origin[end + 1:]
		if port_text != "" && port_text[0] != ':' {
			return {}, .Bad_Url, "the port is not a number"
		}
	} else {
		colon := strings.index_byte(url.origin, ':')
		url.host, port_text = url.origin, ""
		if colon >= 0 {
			url.host, port_text = url.origin[:colon], url.origin[colon:]
		}
	}
	if url.host == "" {
		return {}, .Bad_Url, "the URL has no host"
	}
	url.port = 80
	if port_text != "" {
		port, ok := strconv.parse_uint(port_text[1:], 10)
		if !ok || port == 0 || port > 65535 {
			return {}, .Bad_Url, "the port is not a number from 1 to 65535"
		}
		url.port = int(port)
	}
	return url, nil, ""
}

// protocols is a list with commas, or empty. Each name is an HTTP token.
protocols_valid :: proc(protocols: string) -> bool {
	if protocols == "" {
		return true
	}
	rest := protocols
	for name in strings.split_iterator(&rest, ",") {
		if name == "" {
			return false
		}
		for c in transmute([]byte)name {
			switch c {
			case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~':
			case:
				return false
			}
		}
	}
	return !strings.has_suffix(protocols, ",")
}

handshake_request :: proc(out: ^[dynamic]byte, url: Url, protocols, key: string) {
	slash := "" if strings.has_prefix(url.target, "/") else "/"
	append(out, fmt.tprintf("GET %v%v HTTP/1.1\r\nHost: %v\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %v\r\nSec-WebSocket-Version: 13\r\n", slash, url.target, url.origin, key))
	if protocols != "" {
		append(out, fmt.tprintf("Sec-WebSocket-Protocol: %v\r\n", protocols))
	}
	append(out, "\r\n")
}

// In the temp allocator.
accept_of :: proc(key: string) -> string {
	ctx: sha1.Context
	digest: [sha1.DIGEST_SIZE]byte
	sha1.init(&ctx)
	sha1.update(&ctx, transmute([]byte)key)
	sha1.update(&ctx, transmute([]byte)string(ACCEPT_GUID))
	sha1.final(&ctx, digest[:])
	return base64.encode(digest[:], allocator = context.temp_allocator)
}

// Checks the server's answer, up to its empty line. protocol is borrowed from
// head. problem is "" on success, and it is in the temp allocator.
handshake_check :: proc(head, key, protocols: string) -> (protocol, problem: string) {
	lines := head
	status, _ := strings.split_iterator(&lines, "\r\n")
	if !strings.has_prefix(status, "HTTP/1.1 101") || (len(status) > 12 && status[12] != ' ') {
		return "", fmt.tprintf("the server answered %q", status)
	}
	upgrade, connection: bool
	accept: string
	for line in strings.split_iterator(&lines, "\r\n") {
		colon := strings.index_byte(line, ':')
		if colon < 0 {
			return "", "the server sent a header with no colon"
		}
		name, value := line[:colon], strings.trim(line[colon + 1:], " \t")
		switch {
		case strings.equal_fold(name, "Upgrade"):
			upgrade = strings.equal_fold(value, "websocket")
		case strings.equal_fold(name, "Connection"):
			connection ||= list_has(value, "upgrade", fold = true)
		case strings.equal_fold(name, "Sec-WebSocket-Accept"):
			accept = value
		case strings.equal_fold(name, "Sec-WebSocket-Extensions"):
			return "", "the server uses a WebSocket extension that nobody asked for"
		case strings.equal_fold(name, "Sec-WebSocket-Protocol"):
			protocol = value
		}
	}
	if !upgrade || !connection || accept != accept_of(key) {
		return "", "the server's answer is not a WebSocket upgrade"
	}
	if protocol != "" && !list_has(protocols, protocol) {
		return "", fmt.tprintf("the server chose the protocol %q, which nobody asked for", protocol)
	}
	return protocol, ""
}

@(private = "file")
list_has :: proc(list, item: string, fold := false) -> bool {
	rest := list
	for part in strings.split_iterator(&rest, ",") {
		name := strings.trim(part, " \t")
		if name == item || (fold && strings.equal_fold(name, item)) {
			return true
		}
	}
	return false
}
