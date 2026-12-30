package engine

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import "system"

@(rodata)
PREFAB_POSE_KEYS := [3]string{"pos", "rot", "scale"}
// A new Pose field goes after these, where prepare.py writes it.
@(rodata)
PREFAB_HEAD_KEYS := [4]string{"id", "name", "tags", "properties"}

// The new name and placement of the node whose local id is id. The file
// keeps its own value of a nil field.
Prefab_Placement :: struct {
	id:    u64,
	name:  Maybe(string),
	pos:   Maybe([3]f32),
	rot:   Maybe([4]f32),
	scale: Maybe([3]f32),
}

Prefab_Save_Not_Loaded :: struct {}
Prefab_Save_Unknown_Node :: distinct u64
Prefab_Save_Not_Finite :: distinct u64
Prefab_Save_Bad_Prefab :: distinct string
Prefab_Save_Not_Supported :: distinct string
Prefab_Save_Write_Failed :: distinct string

// nil is a success. A text lives in the temp allocator.
Prefab_Save_Error :: union {
	Prefab_Save_Not_Loaded,
	Prefab_Save_Unknown_Node,
	Prefab_Save_Not_Finite,
	Prefab_Save_Bad_Prefab,
	Prefab_Save_Not_Supported,
	Prefab_Save_Write_Failed,
}

// text[start:end] becomes new. An insert has start == end.
@(private = "file")
Text_Edit :: struct {
	start: int,
	end:   int,
	new:   string,
}

// Where one node's name and Pose stand in the text. Every node has a name. numbers holds the span of each
// number of pos, rot and scale; a field that is not there has none. after
// is the end of the last member that a new field follows, and gap is the
// white space in front of that member's key.
@(private = "file")
Node_Text :: struct {
	id:      u64,
	name:    [2]int,
	numbers: [3][dynamic][2]int,
	after:   int,
	gap:     string,
}

// The tokenizer sees only text that prefab_file_parse accepted, so no step
// checks for an error or the end of the text.
@(private = "file")
Node_Scan :: struct {
	tokens: json.Tokenizer,
	token:  json.Token,
	found:  map[u64]Node_Text,
}

// Writes the placements into the Prefab's file and puts the result in the
// table under the same id. Each loaded Pack that holds the Prefab then loads
// again. On an error nothing changes. name reaches the file system only as
// the name of a loaded Prefab, which came from the scan of an assets folder.
prefab_save :: proc(p: ^Packs, name: string, placements: []Prefab_Placement) -> Prefab_Save_Error {
	if !system.CAN_REPLACE_FILES {
		return Prefab_Save_Not_Supported("a web page cannot save a Prefab")
	}
	id, found := prefab_table_find(&p.prefabs, name)
	if !found || !pack_any_holds(p, {.Prefab, id}) {
		return Prefab_Save_Not_Loaded{}
	}
	old, _ := prefab_lookup(&p.prefabs, id)
	path := asset_path(.Prefab, pack_dir(p, .Prefab, name), name)
	bytes, read_err := system.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return Prefab_Save_Bad_Prefab(fmt.tprintf("%v: %v", path, system.error_string(read_err)))
	}
	text, err := prefab_save_text(string(bytes), placements)
	if err != nil {
		if reason, bad := err.(Prefab_Save_Bad_Prefab); bad {
			return Prefab_Save_Bad_Prefab(fmt.tprintf("%v: %v", path, reason))
		}
		return err
	}
	asset, reason := prefab_file_parse(text, p.prefabs.allocator)
	if reason != "" {
		return Prefab_Save_Bad_Prefab(fmt.tprintf("%v: %v", path, reason))
	}
	// The squares of a World come from its node positions, and other Packs
	// hold its Chunks.
	if old.chunk_size > 0 || asset.chunk_size > 0 {
		prefab_asset_destroy(asset, p.prefabs.allocator)
		return Prefab_Save_Not_Supported(fmt.tprintf("%v is a World", name))
	}
	if text != string(bytes) {
		if write_err := system.replace_file(path, transmute([]byte)text); write_err != nil {
			prefab_asset_destroy(asset, p.prefabs.allocator)
			return Prefab_Save_Write_Failed(fmt.tprintf("%v: %v", path, system.error_string(write_err)))
		}
	}
	same_names := slice.equal(prefab_asset_names(old^, context.temp_allocator), prefab_asset_names(asset, context.temp_allocator))
	prefab_table_replace(&p.prefabs, id, asset)
	p.prefab_revision += 1
	pack_reload_holders(p, name, id, same_names)
	return nil
}

// The Prefab file with each placement written into its node. Only a name or
// a number that reads back as another value changes, and a field is added only
// when its value is not the default. The last value of each field wins. A kind
// that can have no scale in the file gets none. The result lives in the temp
// allocator.
prefab_save_text :: proc(text: string, placements: []Prefab_Placement) -> (out: string, err: Prefab_Save_Error) {
	asset, reason := prefab_file_parse(text, context.temp_allocator)
	if reason != "" {
		return "", Prefab_Save_Bad_Prefab(reason)
	}
	wanted := make(map[u64]Prefab_Placement, context.temp_allocator)
	for p in placements {
		if !prefab_save_finite(p.pos) || !prefab_save_finite(p.rot) || !prefab_save_finite(p.scale) {
			return "", Prefab_Save_Not_Finite(p.id)
		}
		if !prefab_save_has_node(asset, p.id) {
			return "", Prefab_Save_Unknown_Node(p.id)
		}
		merged := wanted[p.id]
		if p.name != nil { merged.name = p.name }
		if p.pos != nil { merged.pos = p.pos }
		if p.rot != nil { merged.rot = p.rot }
		if p.scale != nil { merged.scale = p.scale }
		wanted[p.id] = merged
	}

	s := Node_Scan{tokens = json.make_tokenizer(text, .JSON), found = make(map[u64]Node_Text, context.temp_allocator)}
	prefab_scan_next(&s)
	prefab_scan_root(&s, text)
	edits := make([dynamic]Text_Edit, context.temp_allocator)
	for &node in asset.nodes {
		p := wanted[node.id] or_continue
		at := s.found[node.id]
		if name, is_set := p.name.?; is_set && name != node.name {
			b := strings.builder_make(context.temp_allocator)
			json_write_string(&b, name)
			append(&edits, Text_Edit{at.name[0], at.name[1], strings.to_string(b)})
		}
		prefab_save_field(&edits, at, 0, node.pos, p.pos)
		prefab_save_field(&edits, at, 1, node.rot, p.rot)
		if prefab_kind_has_scale(node.kind) {
			prefab_save_field(&edits, at, 2, node.scale, p.scale)
		}
	}
	// Stable, so new fields at one place keep the order pos, rot, scale.
	slice.stable_sort_by(edits[:], proc(a, b: Text_Edit) -> bool { return a.start < b.start })
	b := strings.builder_make(context.temp_allocator)
	cursor := 0
	for edit in edits {
		strings.write_string(&b, text[cursor:edit.start])
		strings.write_string(&b, edit.new)
		cursor = edit.end
	}
	strings.write_string(&b, text[cursor:])
	return strings.to_string(b), nil
}

@(private = "file")
prefab_save_finite :: proc(value: Maybe([$N]f32)) -> bool {
	for v in value.? or_else {} {
		if math.is_nan(v) || math.is_inf(v) { return false }
	}
	return true
}

@(private = "file")
prefab_save_has_node :: proc(asset: Prefab_Asset, id: u64) -> bool {
	for node in asset.nodes {
		if node.id == id { return true }
	}
	return false
}

@(private = "file")
prefab_save_field :: proc(edits: ^[dynamic]Text_Edit, at: Node_Text, field: int, old: [$N]f32, value: Maybe([N]f32)) {
	new, is_set := value.?
	if !is_set || old == new {
		return
	}
	old := old
	if len(at.numbers[field]) > 0 {
		for span, i in at.numbers[field] {
			if old[i] != new[i] {
				append(edits, Text_Edit{span[0], span[1], prefab_save_number(new[i])})
			}
		}
		return
	}
	numbers: [N]string
	for v, i in new {
		numbers[i] = prefab_save_number(v)
	}
	list := strings.join(numbers[:], ", ", context.temp_allocator)
	append(edits, Text_Edit{at.after, at.after, fmt.tprintf(",%s\"%s\": [%s]", at.gap, PREFAB_POSE_KEYS[field], list)})
}

@(private = "file")
prefab_save_number :: proc(v: f32) -> string {
	b := strings.builder_make(context.temp_allocator)
	json_write_f32(&b, v)
	return strings.to_string(b)
}

@(private = "file")
prefab_scan_next :: proc(s: ^Node_Scan) {
	s.token, _ = json.get_token(&s.tokens)
}

@(private = "file")
prefab_scan_root :: proc(s: ^Node_Scan, text: string) {
	prefab_scan_next(s)
	for s.token.kind != .Close_Brace {
		is_nodes := prefab_scan_key(s) == "nodes"
		if is_nodes { prefab_scan_nodes(s, text) } else { prefab_scan_value(s) }
		if s.token.kind == .Comma { prefab_scan_next(s) }
	}
}

// Each scan starts on the first token of its value and stops on the token
// after it.
@(private = "file")
prefab_scan_nodes :: proc(s: ^Node_Scan, text: string) {
	prefab_scan_next(s)
	for s.token.kind != .Close_Bracket {
		prefab_scan_node(s, text)
		if s.token.kind == .Comma { prefab_scan_next(s) }
	}
	prefab_scan_next(s)
}

@(private = "file")
prefab_scan_node :: proc(s: ^Node_Scan, text: string) {
	node: Node_Text
	for &list in node.numbers {
		list.allocator = context.temp_allocator
	}
	previous_end := s.token.pos.offset + 1
	prefab_scan_next(s)
	for first := true; s.token.kind != .Close_Brace; first = false {
		gap := text[previous_end:s.token.pos.offset]
		if first && !strings.contains(gap, "\n") {
			gap = " "
		}
		key := prefab_scan_key(s)
		if key == "id" {
			node.id, _ = prefab_file_id(prefab_scan_text(s.token))
		}
		if key == "name" {
			node.name = {s.token.pos.offset, s.token.pos.offset + len(s.token.text)}
		}
		field, is_pose := slice.linear_search(PREFAB_POSE_KEYS[:], key)
		end: int
		switch {
		case key == "children":
			prefab_scan_nodes(s, text)
		case is_pose:
			end = prefab_scan_value(s, &node.numbers[field])
		case:
			end = prefab_scan_value(s)
		}
		if is_pose || slice.contains(PREFAB_HEAD_KEYS[:], key) {
			node.after, node.gap = end, gap
		}
		if s.token.kind == .Comma {
			previous_end = s.token.pos.offset + 1
			prefab_scan_next(s)
		}
	}
	s.found[node.id] = node
	prefab_scan_next(s)
}

@(private = "file")
prefab_scan_key :: proc(s: ^Node_Scan) -> string {
	key := prefab_scan_text(s.token)
	prefab_scan_next(s)
	prefab_scan_next(s)
	return key
}

// The end of the value in the text. numbers gets the span of each number.
@(private = "file")
prefab_scan_value :: proc(s: ^Node_Scan, numbers: ^[dynamic][2]int = nil) -> (end: int) {
	depth := 0
	for {
		end = s.token.pos.offset + len(s.token.text)
		#partial switch s.token.kind {
		case .Open_Brace, .Open_Bracket:
			depth += 1
		case .Close_Brace, .Close_Bracket:
			depth -= 1
		case .Integer, .Float:
			if numbers != nil { append(numbers, [2]int{s.token.pos.offset, end}) }
		}
		prefab_scan_next(s)
		if depth == 0 { return }
	}
}

// A key or an id can hold escapes, as any JSON string can.
@(private = "file")
prefab_scan_text :: proc(token: json.Token) -> string {
	text, _ := json.unquote_string(token, .JSON, context.temp_allocator)
	return text
}
