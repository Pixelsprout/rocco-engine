package rocco_websocket

import "base:intrinsics"
import "core:net"
import "core:strings"
import "core:thread"

Dial_State :: enum u32 {
	Running,
	// The thread is done, and the main thread owns the Dial.
	Ready,
	// Nobody waits for it, and the thread owns the Dial.
	Abandoned,
}

// The name lookup and the TCP connect block, so each runs on its own thread.
// No call can stop them, so a Dial that nobody wants is left to end alone.
Dial :: struct {
	host:   string,
	port:   int,
	socket: net.TCP_Socket,
	err:    net.Network_Error,
	state:  Dial_State,
}

dial_start :: proc(host: string, port: int) -> ^Dial {
	d := new(Dial)
	d.host = strings.clone(host)
	d.port = port
	if thread.create_and_start_with_poly_data(d, dial_run, self_cleanup = true) == nil {
		dial_free(d)
		return nil
	}
	return d
}

// Once done is true, the Dial is freed and the caller owns socket.
dial_poll :: proc(d: ^Dial) -> (socket: net.TCP_Socket, err: net.Network_Error, done: bool) {
	if intrinsics.atomic_load(&d.state) != .Ready {
		return
	}
	socket, err = d.socket, d.err
	dial_free(d)
	return socket, err, true
}

dial_abandon :: proc(d: ^Dial) {
	if _, running := intrinsics.atomic_compare_exchange_strong(&d.state, .Running, .Abandoned); !running {
		dial_discard(d)
	}
}

@(private = "file")
dial_run :: proc(d: ^Dial) {
	d.socket, d.err = dial_connect(d.host, d.port)
	if d.err == nil {
		if err := net.set_blocking(d.socket, false); err != nil {
			net.close(d.socket)
			d.err = err
		}
	}
	if _, wanted := intrinsics.atomic_compare_exchange_strong(&d.state, .Running, .Ready); !wanted {
		dial_discard(d)
	}
}

// Tries the IPv4 address first, then the IPv6 one.
@(private = "file")
dial_connect :: proc(host: string, port: int) -> (socket: net.TCP_Socket, err: net.Network_Error) {
	if address := net.parse_address(host); address != nil {
		return net.dial_tcp(net.Endpoint{address, port})
	}
	ep4, ep6 := net.resolve(host) or_return
	err = net.Dial_Error.Host_Unreachable
	for ep in ([2]net.Endpoint{ep4, ep6}) {
		if ep.address == nil {
			continue
		}
		if socket, err = net.dial_tcp(net.Endpoint{ep.address, port}); err == nil {
			return
		}
	}
	return
}

@(private = "file")
dial_discard :: proc(d: ^Dial) {
	if d.err == nil {
		net.close(d.socket)
	}
	dial_free(d)
}

@(private = "file")
dial_free :: proc(d: ^Dial) {
	delete(d.host)
	free(d)
}
