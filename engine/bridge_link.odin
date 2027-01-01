package engine

import "core:encoding/base64"
import "core:encoding/json"
import "core:strings"

BRIDGE_LINK_SHAPE :: `"link" must be an object with "links", "ports" or "port_bytes", as in the step reply`

// The Vocabulary's name of each event with no reason and no count.
@(rodata)
BRIDGE_LINK_FAILURES := #partial [Link_Event_Kind]string {
	.Already_Open  = "AlreadyOpen",
	.No_Runner     = "NoRunner",
	.Not_Supported = "NotSupported",
	.Not_Reached   = "NotReached",
	.Refused       = "Refused",
}

// Adds what one step gets from the Link to record, as one JSON array element.
// The names are the ones of Input and QueryResults.
bridge_link_record :: proc(record: ^strings.Builder, step: u64, delivery: Link_Delivery) {
	if len(delivery.events) + len(delivery.messages) == 0 { return }
	if strings.builder_len(record^) > 0 { strings.write_byte(record, ',') }
	json_key(record, "step", first = true)
	strings.write_u64(record, step)
	json_key(record, "links")
	strings.write_byte(record, '[')
	for event, i in delivery.events {
		if i > 0 { strings.write_byte(record, ',') }
		json_write_link_event(record, event)
	}
	strings.write_byte(record, ']')
	json_key(record, "ports")
	bridge_link_write_messages(record, delivery.messages, .Text)
	json_key(record, "port_bytes")
	bridge_link_write_messages(record, delivery.messages, .Bytes)
	strings.write_byte(record, '}')
}

@(private = "file")
bridge_link_write_messages :: proc(b: ^strings.Builder, messages: []Link_Message, kind: Link_Message_Kind) {
	strings.write_byte(b, '[')
	first := true
	for m in messages {
		if m.kind != kind { continue }
		if !first { strings.write_byte(b, ',') }
		first = false
		json_key(b, "port", first = true)
		json_write_string(b, m.port)
		switch kind {
		case .Text:
			json_key(b, "msg")
			json_write_string(b, m.data)
		case .Bytes:
			json_key(b, "bytes")
			json_write_bytes(b, transmute([]u8)m.data)
		}
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, ']')
}

json_write_link_event :: proc(b: ^strings.Builder, event: Link_Event) {
	switch event.kind {
	case .Opened:
		json_write_string(b, "Opened")
	case .Closed:
		json_write_string(b, "Closed")
	case .Lost:
		json_key(b, "Lost", first = true)
		json_key(b, "sent", first = true)
		strings.write_u64(b, event.sent)
		json_key(b, "received")
		strings.write_u64(b, event.received)
		strings.write_string(b, "}}")
	case .Already_Open, .No_Runner, .Not_Supported:
		json_key(b, "Failed", first = true)
		json_write_string(b, BRIDGE_LINK_FAILURES[event.kind])
		strings.write_byte(b, '}')
	case .Not_Reached, .Refused:
		json_key(b, "Failed", first = true)
		json_key(b, BRIDGE_LINK_FAILURES[event.kind], first = true)
		json_write_string(b, event.why)
		strings.write_string(b, "}}")
	}
}

// Reads the link field of a step request. An entry of a step reply has the same
// shape, so its step is allowed here and not used. The result lives in the
// temp allocator.
bridge_link_read :: proc(value: json.Value) -> (delivery: Link_Delivery, ok: bool) {
	fields := value.(json.Object) or_return
	events := make([dynamic]Link_Event, context.temp_allocator)
	messages := make([dynamic]Link_Message, context.temp_allocator)
	for key, field in fields {
		if key == "step" { continue }
		rows := field.(json.Array) or_return
		for row in rows {
			switch key {
			case "links":
				append(&events, bridge_link_read_event(row) or_return)
			case "ports", "port_bytes":
				append(&messages, bridge_link_read_message(row, .Text if key == "ports" else .Bytes) or_return)
			case:
				return
			}
		}
		if key != "links" && key != "ports" && key != "port_bytes" { return }
	}
	return {events = events[:], messages = messages[:]}, true
}

@(private = "file")
bridge_link_read_event :: proc(value: json.Value) -> (event: Link_Event, ok: bool) {
	#partial switch tag in value {
	case json.String:
		switch tag {
		case "Opened": return {kind = .Opened}, true
		case "Closed": return {kind = .Closed}, true
		}
	case json.Object:
		if len(tag) != 1 { return }
		if lost, is_lost := tag["Lost"].(json.Object); is_lost {
			sent := lost["sent"].(json.Integer) or_return
			received := lost["received"].(json.Integer) or_return
			return {kind = .Lost, sent = u64(sent), received = u64(received)}, sent >= 0 && received >= 0
		}
		#partial switch failed in tag["Failed"] {
		case json.String:
			for kind in ([]Link_Event_Kind{.Already_Open, .No_Runner, .Not_Supported}) {
				if failed == BRIDGE_LINK_FAILURES[kind] { return {kind = kind}, true }
			}
		case json.Object:
			if len(failed) != 1 { return }
			for kind in ([]Link_Event_Kind{.Not_Reached, .Refused}) {
				if why, has_why := failed[BRIDGE_LINK_FAILURES[kind]].(json.String); has_why { return {kind = kind, why = why}, true }
			}
		}
	}
	return
}

@(private = "file")
bridge_link_read_message :: proc(value: json.Value, kind: Link_Message_Kind) -> (m: Link_Message, ok: bool) {
	fields := value.(json.Object) or_return
	m = {kind = kind, port = fields["port"].(json.String) or_return}
	switch kind {
	case .Text:
		m.data = fields["msg"].(json.String) or_return
	case .Bytes:
		text := fields["bytes"].(json.String) or_return
		data, err := base64.decode(text, allocator = context.temp_allocator, options = {.Strict})
		if err != nil { return }
		m.data = string(data)
	}
	return m, true
}
