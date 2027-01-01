package engine

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:reflect"
import "core:slice"
import "core:strings"

@(rodata)
PREFAB_POSE_KEYS := [3]string{"pos", "rot", "scale"}
// A new Pose field goes after these, where prepare.py writes it.
@(rodata)
PREFAB_HEAD_KEYS := [4]string{"id", "name", "tags", "properties"}

// text[start:end] becomes new, or the nodes of list. An insert has start == end.
@(private = "file")
Text_Edit :: struct {
	start: int,
	end:   int,
	new:   string,
	list:  ^Edit_Node,
}

// One node while the edits run, or the root, which is the file itself. The
// children are in the order of the result.
@(private = "file")
Edit_Node :: struct {
	using file: Prefab_File_Node,
	set:        Prefab_Placement,
	// The kind and the properties with the edits in them. file keeps the ones
	// that the text has.
	new_kind:   Prefab_File_Kind,
	new_properties: []Prefab_Property,
	up:         ^Edit_Node,
	children:   [dynamic]^Edit_Node,
	// nil for an added node.
	text:       ^Node_Text,
	// Where the node stands in the file: element index of the list of home.
	home:       ^Edit_Node,
	index:      int,
}

// Where one node and its parts stand in the text. Every node has a name.
// numbers holds the span of each number of pos, rot and scale; a field that is
// not there has none. after is the end of the last member that a new field
// follows, and gap is the white space in front of that member's key.
// group_end and group_gap are the same for the group member. list is the span
// inside the brackets of the child list, and items has each child. kind and
// properties are the spans of those two values.
@(private = "file")
Node_Text :: struct {
	start, end: int,
	// The white space at the start of the line that the node starts on.
	indent:     string,
	name:       [2]int,
	numbers:    [3][dynamic][2]int,
	after:      int,
	gap:        string,
	group_end:  int,
	group_gap:  string,
	kind:       [2]int,
	properties: [2]int,
	has_list:   bool,
	list:       [2]int,
	items:      [dynamic][2]int,
}

// How the file lays out its nodes, for the text of an added node.
@(private = "file")
Prefab_Style :: struct {
	newline:     string,
	colon:       string,
	comma:       string,
	unit:        string,
	// The white space inside the braces of an object on one line.
	pad:         string,
	// Each of these says that the parts stand on lines of their own.
	nodes:       bool,
	members:     bool,
	values:      bool,
	close:       bool,
	// From the indent of a node to its members, its children and the bracket
	// that ends its children.
	member_step: string,
	child_step:  string,
	close_step:  string,
}

// The tokenizer sees only text that prefab_file_parse accepted, so no step
// checks for an error or the end of the text. nodes is in the order of
// Prefab_Asset.nodes.
@(private = "file")
Node_Scan :: struct {
	text:       string,
	tokens:     json.Tokenizer,
	token:      json.Token,
	line_start: int,
	root:       ^Edit_Node,
	nodes:      [dynamic]^Edit_Node,
	colon:      string,
	// From the first node, and from the first value that has something in its
	// brackets.
	pad:        string,
	member_gap: string,
	first_value: string,
}

@(private = "file")
Prefab_Text :: struct {
	text:  string,
	root:  ^Edit_Node,
	ids:   map[u64]^Edit_Node,
	style: Prefab_Style,
}

// One member of a JSON object, or one item of a list, which has no key. gap is
// the white space in front of it.
@(private = "file")
Json_Member :: struct {
	key:   string,
	gap:   string,
	value: [2]int,
}

// Writes a JSON value in the style of the file.
@(private = "file")
Json_Layout :: struct {
	b:      ^strings.Builder,
	style:  ^Prefab_Style,
	levels: [dynamic]Json_Level,
}
@(private = "file")
Json_Level :: struct {
	lines:  bool,
	indent: string,
	count:  int,
}

// The Prefab file with the edits done in list order. Each edit changes only its
// own text: a name or a value that reads back as another one, a field that
// is not the default, or a whole node with the comma beside it. A moved node
// keeps its text but for the indent. The last value of each field wins. A kind
// that can have no scale in the file gets none. The result lives in the temp
// allocator.
prefab_save_text :: proc(text: string, edits: []Prefab_Edit) -> (out: string, err: Prefab_Save_Error) {
	context.allocator = context.temp_allocator
	asset, reason := prefab_file_parse(text)
	if reason != "" {
		return "", Prefab_Save_Bad_Prefab(reason)
	}
	t := prefab_text_read(text, asset)
	for edit in edits {
		switch e in edit {
		case Prefab_Placement:
			prefab_text_set(&t, e) or_return
		case Prefab_Add:
			prefab_text_add(&t, e) or_return
		case Prefab_Delete:
			// A node that is gone already is no error.
			if node, found := t.ids[u64(e)]; found {
				prefab_text_take(node)
				prefab_text_forget(&t, node)
			}
		case Prefab_Move:
			prefab_text_move(&t, e) or_return
		}
	}
	b := strings.builder_make()
	strings.write_string(&b, text[:t.root.text.list[0]])
	prefab_write_list(&t, &b, t.root, t.root.text.indent)
	strings.write_string(&b, text[t.root.text.list[1]:])
	return strings.to_string(b), nil
}

@(private = "file")
prefab_text_set :: proc(t: ^Prefab_Text, p: Prefab_Placement) -> Prefab_Save_Error {
	if !prefab_save_finite(p.pos) || !prefab_save_finite(p.rot) || !prefab_save_finite(p.scale) {
		return Prefab_Save_Not_Finite(p.id)
	}
	for field in p.fields {
		if !prefab_field_finite(field) { return Prefab_Save_Not_Finite(p.id) }
	}
	for property in p.properties {
		if !prefab_property_finite(property) { return Prefab_Save_Not_Finite(p.id) }
	}
	node, found := t.ids[p.id]
	if !found {
		return Prefab_Save_Unknown_Node(p.id)
	}
	for field in p.fields {
		prefab_kind_set(&node.new_kind, field)
	}
	for property in p.properties {
		prefab_properties_set(node.new_properties, property)
	}
	if node.text == nil {
		node.name = p.name.? or_else node.name
		node.pos = p.pos.? or_else node.pos
		node.rot = p.rot.? or_else node.rot
		node.scale = p.scale.? or_else node.scale
		return nil
	}
	if p.name != nil { node.set.name = p.name }
	if p.pos != nil { node.set.pos = p.pos }
	if p.rot != nil { node.set.rot = p.rot }
	if p.scale != nil { node.set.scale = p.scale }
	return nil
}

@(private = "file")
prefab_node_hold :: proc(node: ^Edit_Node, file: Prefab_File_Node) {
	node.file = file
	node.new_kind = file.kind
	node.new_properties = slice.clone(file.properties)
}

@(private = "file")
prefab_kind_set :: proc(kind: ^Prefab_File_Kind, field: Prefab_Field) {
	#partial switch &k in kind {
	case Prefab_File_Draw:
		prefab_look_set(&k.tint, &k.casts_shadow, field)
	case Prefab_File_Scatter:
		prefab_look_set(&k.tint, &k.casts_shadow, field)
	case Prefab_File_Light:
		color, is_color := field.(Prefab_Color)
		switch &light in k {
		case Prefab_File_Ambient:
			if is_color { light.color = ([3]f32)(color) }
		case Prefab_File_Directional:
			if is_color { light.color = ([3]f32)(color) }
		case Prefab_File_Point:
			if is_color { light.color = ([3]f32)(color) }
			if range, is_range := field.(Prefab_Range); is_range { light.range = f32(range) }
		}
	case Prefab_File_Collider:
		switch &shape in k {
		case Prefab_File_Box:
			if half, is_half := field.(Prefab_Half_Size); is_half { shape.half = ([3]f32)(half) }
		case Prefab_File_Sphere:
			if radius, is_radius := field.(Prefab_Radius); is_radius { shape.radius = f32(radius) }
		case Prefab_File_Capsule:
			#partial switch v in field {
			case Prefab_Radius:
				shape.radius = f32(v)
			case Prefab_Half_Height:
				shape.half_height = f32(v)
			}
		}
	case Prefab_File_Speaker:
		#partial switch v in field {
		case Prefab_Sound:
			k.sound = string(v)
		case Prefab_Gain:
			k.gain = f32(v)
		case Prefab_Range:
			k.range = f32(v)
		}
	}
}

@(private = "file")
prefab_look_set :: proc(tint: ^[3]f32, casts_shadow: ^bool, field: Prefab_Field) {
	#partial switch v in field {
	case Prefab_Tint:
		tint^ = ([3]f32)(v)
	case Prefab_Casts_Shadow:
		casts_shadow^ = bool(v)
	}
}

// A game reads the first property with a name, so that one gets the value.
@(private = "file")
prefab_properties_set :: proc(properties: []Prefab_Property, new: Prefab_Property) {
	for &property in properties {
		if property.name != new.name { continue }
		if reflect.union_variant_typeid(property.value) == reflect.union_variant_typeid(new.value) {
			property.value = new.value
		}
		return
	}
}

@(private = "file")
prefab_text_add :: proc(t: ^Prefab_Text, add: Prefab_Add) -> Prefab_Save_Error {
	id := add.node.id
	if !prefab_node_finite(add.node) {
		return Prefab_Save_Not_Finite(id)
	}
	if id in t.ids {
		return Prefab_Save_Duplicate_Id(id)
	}
	parent := prefab_text_parent(t, id, add.to) or_return
	node := new(Edit_Node)
	prefab_node_hold(node, add.node)
	t.ids[id] = node
	prefab_text_put(node, parent, add.to.place)
	return nil
}

@(private = "file")
prefab_text_move :: proc(t: ^Prefab_Text, move: Prefab_Move) -> Prefab_Save_Error {
	node, found := t.ids[move.id]
	if !found {
		return Prefab_Save_Unknown_Node(move.id)
	}
	parent := prefab_text_parent(t, move.id, move.to) or_return
	for above := parent; above != nil; above = above.up {
		if above == node {
			return Prefab_Save_Into_Itself{move.id, parent.id}
		}
	}
	prefab_text_take(node)
	prefab_text_put(node, parent, move.to.place)
	return nil
}

@(private = "file")
prefab_text_parent :: proc(t: ^Prefab_Text, id: u64, to: Prefab_Spot) -> (parent: ^Edit_Node, err: Prefab_Save_Error) {
	parent_id, has_parent := to.parent.?
	if !has_parent {
		return t.root, nil
	}
	node, found := t.ids[parent_id]
	if !found {
		return nil, Prefab_Save_Unknown_Parent{id, parent_id}
	}
	if _, is_group := node.kind.(Prefab_File_Group); !is_group {
		return nil, Prefab_Save_Not_Group{id, parent_id}
	}
	return node, nil
}

@(private = "file")
prefab_text_put :: proc(node, parent: ^Edit_Node, place: Prefab_Place) {
	at := len(parent.children)
	switch p in place {
	case Prefab_First:
		at = 0
	case Prefab_After:
		for child, i in parent.children {
			if child.id == u64(p) { at = i + 1 }
		}
	}
	node.up = parent
	inject_at(&parent.children, at, node)
}

@(private = "file")
prefab_text_take :: proc(node: ^Edit_Node) {
	at, _ := slice.linear_search(node.up.children[:], node)
	ordered_remove(&node.up.children, at)
}

@(private = "file")
prefab_text_forget :: proc(t: ^Prefab_Text, node: ^Edit_Node) {
	delete_key(&t.ids, node.id)
	for child in node.children {
		prefab_text_forget(t, child)
	}
}

@(private = "file")
prefab_save_finite :: proc(value: Maybe([$N]f32)) -> bool {
	v := value.? or_else {}
	return prefab_finite(v[:])
}

@(private = "file")
prefab_finite :: proc(numbers: []f32) -> bool {
	for v in numbers {
		if math.is_nan(v) || math.is_inf(v) { return false }
	}
	return true
}

@(private = "file")
prefab_property_finite :: proc(property: Prefab_Property) -> bool {
	value := property.value
	#partial switch &v in value {
	case f32:
		return prefab_finite({v})
	case [3]f32:
		return prefab_finite(v[:])
	case [4]f32:
		return prefab_finite(v[:])
	}
	return true
}

@(private = "file")
prefab_field_finite :: proc(field: Prefab_Field) -> bool {
	field := field
	switch &v in field {
	case Prefab_Tint:
		return prefab_finite(v[:])
	case Prefab_Color:
		return prefab_finite(v[:])
	case Prefab_Half_Size:
		return prefab_finite(v[:])
	case Prefab_Range:
		return prefab_finite({f32(v)})
	case Prefab_Radius:
		return prefab_finite({f32(v)})
	case Prefab_Half_Height:
		return prefab_finite({f32(v)})
	case Prefab_Gain:
		return prefab_finite({f32(v)})
	case Prefab_Casts_Shadow, Prefab_Sound:
	}
	return true
}

@(private = "file")
prefab_node_finite :: proc(node: Prefab_File_Node) -> bool {
	node := node
	if !prefab_finite(node.pos[:]) || !prefab_finite(node.rot[:]) || !prefab_finite(node.scale[:]) {
		return false
	}
	for property in node.properties {
		prefab_property_finite(property) or_return
	}
	#partial switch &kind in node.kind {
	case Prefab_File_Scatter:
		return prefab_finite(kind.tint[:]) && prefab_finite(kind.glow[:])
	case Prefab_File_Draw:
		return prefab_finite(kind.tint[:]) && prefab_finite(kind.glow[:])
	case Prefab_File_Light:
		switch &light in kind {
		case Prefab_File_Ambient:
			return prefab_finite(light.color[:])
		case Prefab_File_Directional:
			return prefab_finite(light.dir[:]) && prefab_finite(light.color[:])
		case Prefab_File_Point:
			return prefab_finite(light.color[:]) && prefab_finite({light.range})
		}
	case Prefab_File_Collider:
		switch &shape in kind {
		case Prefab_File_Box:
			return prefab_finite(shape.half[:])
		case Prefab_File_Sphere:
			return prefab_finite({shape.radius})
		case Prefab_File_Capsule:
			return prefab_finite({shape.radius, shape.half_height})
		}
	case Prefab_File_Speaker:
		return prefab_finite({kind.gain, kind.pitch, kind.range})
	}
	return true
}

// Writes what stands between the brackets of the parent's child list. A child
// that was in this list keeps the comma and the white space in front of it.
@(private = "file")
prefab_write_list :: proc(t: ^Prefab_Text, b: ^strings.Builder, parent: ^Edit_Node, indent: string) {
	text := t.text
	items: [][2]int
	list: [2]int
	if parent.text != nil && parent.text.has_list {
		items, list = parent.text.items[:], parent.text.list
	}
	if len(parent.children) == 0 {
		if len(items) == 0 { strings.write_string(b, text[list[0]:list[1]]) }
		return
	}
	is_root := parent == t.root
	first, last: string
	if len(items) > 0 {
		first, last = text[list[0]:items[0][0]], text[items[len(items) - 1][1]:list[1]]
	} else if t.style.nodes {
		first = strings.concatenate({t.style.newline, indent, t.style.unit if is_root else t.style.child_step})
		if t.style.close || is_root {
			last = strings.concatenate({t.style.newline, indent, "" if is_root else t.style.close_step})
		}
	}
	between := t.style.comma
	if len(items) > 1 {
		between = text[items[0][1]:items[1][0]]
	} else if strings.contains(first, "\n") {
		between = strings.concatenate({",", first})
	}
	for child, i in parent.children {
		lead := between
		if i == 0 {
			lead = first
		} else if child.home == parent && child.index > 0 {
			lead = text[items[child.index - 1][1]:items[child.index][0]]
		}
		strings.write_string(b, lead)
		at := indent
		if line := strings.last_index_byte(lead, '\n'); line >= 0 {
			at = lead[line + 1:]
		}
		switch {
		case child.text == nil:
			prefab_write_added(t, b, child, at)
		case child.home == parent || child.text.indent == at:
			prefab_write_kept(t, b, child)
		case:
			moved := strings.builder_make()
			prefab_write_kept(t, &moved, child)
			from := strings.concatenate({"\n", child.text.indent})
			to := strings.concatenate({"\n", at})
			// A JSON string holds no raw line break, so each one is layout.
			body, _ := strings.replace_all(strings.to_string(moved), from, to)
			strings.write_string(b, body)
		}
	}
	strings.write_string(b, last)
}

// A node of the file with its new fields and its new children.
@(private = "file")
prefab_write_kept :: proc(t: ^Prefab_Text, b: ^strings.Builder, node: ^Edit_Node) {
	at := node.text
	edits := make([dynamic]Text_Edit)
	if name, is_set := node.set.name.?; is_set && name != node.name {
		quoted := strings.builder_make()
		json_write_string(&quoted, name)
		append(&edits, Text_Edit{start = at.name[0], end = at.name[1], new = strings.to_string(quoted)})
	}
	prefab_save_field(&t.style, &edits, at, 0, node.pos, node.set.pos)
	prefab_save_field(&t.style, &edits, at, 1, node.rot, node.set.rot)
	if prefab_kind_has_scale(node.kind) {
		prefab_save_field(&t.style, &edits, at, 2, node.scale, node.set.scale)
	}
	prefab_save_kind(t, &edits, node)
	prefab_save_properties(t, &edits, node)
	if at.has_list {
		append(&edits, Text_Edit{start = at.list[0], end = at.list[1], list = node})
	} else if len(node.children) > 0 {
		key := fmt.tprintf(",%s\"children\"%s[", at.group_gap, t.style.colon)
		append(&edits, Text_Edit{start = at.group_end, end = at.group_end, new = key})
		append(&edits, Text_Edit{start = at.group_end, end = at.group_end, list = node})
		append(&edits, Text_Edit{start = at.group_end, end = at.group_end, new = "]"})
	}
	// Stable, so new fields at one place keep the order pos, rot, scale.
	slice.stable_sort_by(edits[:], proc(a, b: Text_Edit) -> bool { return a.start < b.start })
	cursor := at.start
	for edit in edits {
		strings.write_string(b, t.text[cursor:edit.start])
		strings.write_string(b, edit.new)
		if edit.list != nil { prefab_write_list(t, b, edit.list, at.indent) }
		cursor = edit.end
	}
	strings.write_string(b, t.text[cursor:at.end])
}

@(private = "file")
prefab_save_field :: proc(style: ^Prefab_Style, edits: ^[dynamic]Text_Edit, at: ^Node_Text, field: int, old: [$N]f32, value: Maybe([N]f32)) {
	new, is_set := value.?
	if !is_set || old == new {
		return
	}
	old := old
	if len(at.numbers[field]) > 0 {
		for span, i in at.numbers[field] {
			if old[i] != new[i] {
				append(edits, Text_Edit{start = span[0], end = span[1], new = prefab_save_number(new[i])})
			}
		}
		return
	}
	numbers: [N]string
	for v, i in new {
		numbers[i] = prefab_save_number(v)
	}
	list := strings.join(numbers[:], style.comma)
	text := fmt.tprintf(",%s\"%s\"%s[%s]", at.gap, PREFAB_POSE_KEYS[field], style.colon, list)
	append(edits, Text_Edit{start = at.after, end = at.after, new = text})
}

@(private = "file")
prefab_save_kind :: proc(t: ^Prefab_Text, edits: ^[dynamic]Text_Edit, node: ^Edit_Node) {
	at := node.text.kind
	#partial switch old in node.kind {
	case Prefab_File_Draw:
		new := node.new_kind.(Prefab_File_Draw)
		prefab_save_member(t, edits, at, "tint", old.tint, new.tint)
		prefab_save_member(t, edits, at, "casts_shadow", old.casts_shadow, new.casts_shadow)
	case Prefab_File_Scatter:
		new := node.new_kind.(Prefab_File_Scatter)
		prefab_save_member(t, edits, at, "tint", old.tint, new.tint)
		prefab_save_member(t, edits, at, "casts_shadow", old.casts_shadow, new.casts_shadow)
	case Prefab_File_Light:
		switch light in old {
		case Prefab_File_Ambient:
			new := node.new_kind.(Prefab_File_Light).(Prefab_File_Ambient)
			prefab_save_member(t, edits, at, "ambient", light.color, new.color)
		case Prefab_File_Directional:
			new := node.new_kind.(Prefab_File_Light).(Prefab_File_Directional)
			prefab_save_member(t, edits, prefab_text_only_value(t.text, at), "color", light.color, new.color)
		case Prefab_File_Point:
			new := node.new_kind.(Prefab_File_Light).(Prefab_File_Point)
			point := prefab_text_only_value(t.text, at)
			prefab_save_member(t, edits, point, "color", light.color, new.color)
			prefab_save_member(t, edits, point, "range", light.range, new.range)
		}
	case Prefab_File_Collider:
		switch shape in old {
		case Prefab_File_Box:
			new := node.new_kind.(Prefab_File_Collider).(Prefab_File_Box)
			prefab_save_member(t, edits, at, "box", shape.half, new.half)
		case Prefab_File_Sphere:
			new := node.new_kind.(Prefab_File_Collider).(Prefab_File_Sphere)
			prefab_save_member(t, edits, at, "sphere", shape.radius, new.radius)
		case Prefab_File_Capsule:
			new := node.new_kind.(Prefab_File_Collider).(Prefab_File_Capsule)
			capsule := prefab_text_only_value(t.text, at)
			prefab_save_member(t, edits, capsule, "radius", shape.radius, new.radius)
			prefab_save_member(t, edits, capsule, "half_height", shape.half_height, new.half_height)
		}
	case Prefab_File_Speaker:
		new := node.new_kind.(Prefab_File_Speaker)
		prefab_save_member(t, edits, at, "sound", old.sound, new.sound)
		prefab_save_member(t, edits, at, "gain", old.gain, new.gain)
		prefab_save_member(t, edits, at, "range", old.range, new.range)
	}
}

@(private = "file")
prefab_save_properties :: proc(t: ^Prefab_Text, edits: ^[dynamic]Text_Edit, node: ^Edit_Node) {
	if slice.equal(node.properties, node.new_properties) {
		return
	}
	for item, i in prefab_scan_members(t.text, node.text.properties) {
		// A property has two members: its name and its value.
		for member in prefab_scan_members(t.text, item.value) {
			if member.key != "name" {
				prefab_save_value(t, edits, member.value, node.properties[i].value, node.new_properties[i].value)
			}
		}
	}
}

// A Light and a Collider hold one member, which says what they are.
@(private = "file")
prefab_text_only_value :: proc(text: string, object: [2]int) -> [2]int {
	return prefab_scan_members(text, object)[0].value
}

// Gives the member of object another value. Each object here has a member that
// the parser asks for, so a new one always has one to follow.
@(private = "file")
prefab_save_member :: proc(t: ^Prefab_Text, edits: ^[dynamic]Text_Edit, object: [2]int, key: string, old, new: Prefab_Property_Value) {
	if old == new {
		return
	}
	members := prefab_scan_members(t.text, object)
	for member in members {
		if member.key == key {
			prefab_save_value(t, edits, member.value, old, new)
			return
		}
	}
	last := members[len(members) - 1]
	gap := last.gap
	if len(members) == 1 && !strings.contains(gap, "\n") {
		gap = " " if strings.has_suffix(t.style.colon, " ") else ""
	}
	text := fmt.tprintf(",%s\"%s\"%s%s", gap, key, t.style.colon, prefab_save_new_value(t, new))
	append(edits, Text_Edit{start = last.value[1], end = last.value[1], new = text})
}

// old and new have one type. Of a list, only the numbers that differ change.
@(private = "file")
prefab_save_value :: proc(t: ^Prefab_Text, edits: ^[dynamic]Text_Edit, span: [2]int, old, new: Prefab_Property_Value) {
	if old == new {
		return
	}
	old, new := old, new
	olds, news: []f32
	#partial switch &v in new {
	case [3]f32:
		olds, news = (&old.([3]f32))[:], v[:]
	case [4]f32:
		olds, news = (&old.([4]f32))[:], v[:]
	case:
		append(edits, Text_Edit{start = span[0], end = span[1], new = prefab_save_new_value(t, new)})
		return
	}
	for item, i in prefab_scan_members(t.text, span) {
		if olds[i] != news[i] {
			append(edits, Text_Edit{start = item.value[0], end = item.value[1], new = prefab_save_number(news[i])})
		}
	}
}

@(private = "file")
prefab_save_new_value :: proc(t: ^Prefab_Text, value: Prefab_Property_Value) -> string {
	b := strings.builder_make()
	numbers :: proc(b: ^strings.Builder, comma: string, values: []f32) {
		strings.write_byte(b, '[')
		for v, i in values {
			if i > 0 { strings.write_string(b, comma) }
			json_write_f32(b, v)
		}
		strings.write_byte(b, ']')
	}
	value := value
	switch &v in value {
	case bool:
		strings.write_string(&b, "true" if v else "false")
	case i64:
		strings.write_i64(&b, v)
	case f32:
		json_write_f32(&b, v)
	case string:
		json_write_string(&b, v)
	case Prefab_Asset_Name:
		json_write_string(&b, string(v))
	case [3]f32:
		numbers(&b, t.style.comma, v[:])
	case [4]f32:
		numbers(&b, t.style.comma, v[:])
	}
	return strings.to_string(b)
}

@(private = "file")
prefab_save_number :: proc(v: f32) -> string {
	b := strings.builder_make()
	json_write_f32(&b, v)
	return strings.to_string(b)
}

// An added node, with the members in the order that prepare.py writes. A field
// with its default value is left out.
@(private = "file")
prefab_write_added :: proc(t: ^Prefab_Text, b: ^strings.Builder, node: ^Edit_Node, indent: string) {
	w := Json_Layout{b = b, style = &t.style}
	append(&w.levels, Json_Level{indent = indent})
	layout_open(&w, '{', t.style.members, t.style.member_step)
	layout_key(&w, "id")
	fmt.sbprintf(b, "\"%016x\"", node.id)
	layout_string(&w, "name", node.name)
	if len(node.tags) > 0 {
		layout_key(&w, "tags")
		layout_open(&w, '[', t.style.values, t.style.unit)
		for tag in node.tags {
			layout_item(&w)
			json_write_string(b, tag)
		}
		layout_close(&w, ']')
	}
	if len(node.new_properties) > 0 {
		layout_key(&w, "properties")
		layout_open(&w, '[', t.style.values, t.style.unit)
		for property in node.new_properties {
			layout_item(&w)
			layout_property(&w, property)
		}
		layout_close(&w, ']')
	}
	if node.pos != 0 { layout_numbers(&w, "pos", node.pos) }
	if node.rot != {0, 0, 0, 1} { layout_numbers(&w, "rot", node.rot) }
	if node.scale != 1 && prefab_kind_has_scale(node.kind) { layout_numbers(&w, "scale", node.scale) }
	layout_kind(&w, node.new_kind)
	if len(node.children) > 0 {
		layout_key(&w, "children")
		strings.write_byte(b, '[')
		prefab_write_list(t, b, node, indent)
		strings.write_byte(b, ']')
	}
	layout_close(&w, '}')
}

@(private = "file")
layout_property :: proc(w: ^Json_Layout, property: Prefab_Property) {
	layout_object(w)
	layout_string(w, "name", property.name)
	switch v in property.value {
	case bool:
		layout_bool(w, "bool", v)
	case i64:
		layout_key(w, "i64")
		strings.write_i64(w.b, v)
	case f32:
		layout_number(w, "f32", v)
	case string:
		layout_string(w, "str", v)
	case [3]f32:
		layout_numbers(w, "vec3", v)
	case [4]f32:
		layout_numbers(w, "rgba", v)
	case Prefab_Asset_Name:
		layout_string(w, "asset", string(v))
	}
	layout_close(w, '}')
}

@(private = "file")
layout_kind :: proc(w: ^Json_Layout, kind: Prefab_File_Kind) {
	look :: proc(w: ^Json_Layout, tint, glow: [3]f32, casts_shadow: bool) {
		if tint != 1 { layout_numbers(w, "tint", tint) }
		if glow != 0 { layout_numbers(w, "glow", glow) }
		if !casts_shadow { layout_bool(w, "casts_shadow", false) }
	}
	switch k in kind {
	case Prefab_File_Instance:
		layout_string(w, "prefab", k.prefab)
		return
	case Prefab_File_Group:
		layout_key(w, "group")
		layout_object(w)
	case Prefab_File_Marker:
		layout_key(w, "marker")
		layout_object(w)
	case Prefab_File_Scatter:
		layout_key(w, "scatter")
		layout_object(w)
		layout_string(w, "scatter", k.scatter)
		look(w, k.tint, k.glow, k.casts_shadow)
	case Prefab_File_Draw:
		layout_key(w, "draw")
		layout_object(w)
		layout_string(w, "mesh", k.mesh)
		look(w, k.tint, k.glow, k.casts_shadow)
	case Prefab_File_Light:
		layout_key(w, "light")
		layout_object(w)
		switch light in k {
		case Prefab_File_Ambient:
			layout_numbers(w, "ambient", light.color)
		case Prefab_File_Directional:
			layout_key(w, "directional")
			layout_object(w)
			layout_numbers(w, "dir", light.dir)
			layout_numbers(w, "color", light.color)
			layout_bool(w, "shadow", light.shadow)
			layout_close(w, '}')
		case Prefab_File_Point:
			layout_key(w, "point")
			layout_object(w)
			layout_numbers(w, "color", light.color)
			layout_number(w, "range", light.range)
			layout_close(w, '}')
		}
	case Prefab_File_Collider:
		layout_key(w, "collider")
		layout_object(w)
		switch shape in k {
		case Prefab_File_Box:
			layout_numbers(w, "box", shape.half)
		case Prefab_File_Sphere:
			layout_number(w, "sphere", shape.radius)
		case Prefab_File_Capsule:
			layout_key(w, "capsule")
			layout_object(w)
			layout_number(w, "radius", shape.radius)
			layout_number(w, "half_height", shape.half_height)
			layout_close(w, '}')
		}
	case Prefab_File_Speaker:
		layout_key(w, "speaker")
		layout_object(w)
		layout_string(w, "sound", k.sound)
		layout_number(w, "gain", k.gain)
		layout_number(w, "pitch", k.pitch)
		layout_number(w, "range", k.range)
		layout_string(w, "repeat", "loop" if k.repeat == .Loop else "once")
	}
	layout_close(w, '}')
}

@(private = "file")
layout_open :: proc(w: ^Json_Layout, bracket: byte, lines: bool, step: string) {
	strings.write_byte(w.b, bracket)
	append(&w.levels, Json_Level{lines = lines, indent = strings.concatenate({w.levels[len(w.levels) - 1].indent, step})})
}

@(private = "file")
layout_object :: proc(w: ^Json_Layout) {
	layout_open(w, '{', w.style.values, w.style.unit)
}

@(private = "file")
layout_item :: proc(w: ^Json_Layout) {
	level := &w.levels[len(w.levels) - 1]
	switch {
	case level.lines:
		if level.count > 0 { strings.write_byte(w.b, ',') }
		strings.write_string(w.b, w.style.newline)
		strings.write_string(w.b, level.indent)
	case level.count > 0:
		strings.write_string(w.b, w.style.comma)
	}
	level.count += 1
}

@(private = "file")
layout_key :: proc(w: ^Json_Layout, key: string) {
	level := w.levels[len(w.levels) - 1]
	layout_item(w)
	if level.count == 0 && !level.lines { strings.write_string(w.b, w.style.pad) }
	json_write_string(w.b, key)
	strings.write_string(w.b, w.style.colon)
}

@(private = "file")
layout_close :: proc(w: ^Json_Layout, bracket: byte) {
	level := pop(&w.levels)
	switch {
	case level.count == 0:
	case level.lines:
		strings.write_string(w.b, w.style.newline)
		strings.write_string(w.b, w.levels[len(w.levels) - 1].indent)
	case bracket == '}':
		strings.write_string(w.b, w.style.pad)
	}
	strings.write_byte(w.b, bracket)
}

@(private = "file")
layout_string :: proc(w: ^Json_Layout, key, value: string) {
	layout_key(w, key)
	json_write_string(w.b, value)
}

@(private = "file")
layout_bool :: proc(w: ^Json_Layout, key: string, value: bool) {
	layout_key(w, key)
	strings.write_string(w.b, "true" if value else "false")
}

@(private = "file")
layout_number :: proc(w: ^Json_Layout, key: string, value: f32) {
	layout_key(w, key)
	json_write_f32(w.b, value)
}

@(private = "file")
layout_numbers :: proc(w: ^Json_Layout, key: string, values: [$N]f32) {
	layout_key(w, key)
	layout_open(w, '[', w.style.values, w.style.unit)
	for v in values {
		layout_item(w)
		json_write_f32(w.b, v)
	}
	layout_close(w, ']')
}

@(private = "file")
prefab_text_read :: proc(text: string, asset: Prefab_Asset) -> Prefab_Text {
	s := Node_Scan{text = text, tokens = json.make_tokenizer(text, .JSON), root = new(Edit_Node)}
	s.root.text = new(Node_Text)
	prefab_scan_next(&s)
	prefab_scan_root(&s)
	t := Prefab_Text{text = text, root = s.root, style = prefab_style(&s)}
	for node, i in s.nodes {
		prefab_node_hold(node, asset.nodes[i])
		t.ids[node.id] = node
	}
	return t
}

// Reads the layout from the first nodes, and takes the layout that prepare.py
// writes for what the file does not show.
@(private = "file")
prefab_style :: proc(s: ^Node_Scan) -> Prefab_Style {
	root := s.root.text
	style := Prefab_Style {
		newline = "\r\n" if strings.contains(s.text, "\r\n") else "\n",
		colon   = ": " if strings.contains(s.colon, "\n") else s.colon,
		unit    = "  ",
		nodes   = s.colon != ":",
		close   = true,
		pad     = "" if strings.contains(s.pad, "\n") else s.pad,
		members = strings.contains(s.member_gap, "\n"),
		values  = strings.contains(s.first_value, "\n"),
	}
	style.comma = ", " if strings.has_suffix(style.colon, " ") else ","
	if len(root.items) == 0 {
		style.unit = prefab_step("", root.indent, style.unit)
	} else {
		style.nodes = false
		for item, i in root.items[:min(2, len(root.items))] {
			lead := s.text[root.list[0] if i == 0 else root.items[0][1]:item[0]]
			if !strings.contains(lead, "\n") { continue }
			style.nodes = true
			style.unit = prefab_step(root.indent, s.root.children[i].text.indent, style.unit)
		}
	}
	if style.members {
		line := s.member_gap[strings.last_index_byte(s.member_gap, '\n') + 1:]
		style.member_step = prefab_step(s.nodes[0].text.indent, line, style.unit)
	}
	style.child_step = strings.concatenate({style.member_step, style.unit})
	style.close_step = style.member_step
	for node in s.nodes {
		at := node.text
		if len(at.items) == 0 || !strings.contains(s.text[at.list[0]:at.items[0][0]], "\n") { continue }
		style.child_step = prefab_step(at.indent, node.children[0].text.indent, style.child_step)
		tail := s.text[at.items[len(at.items) - 1][1]:at.list[1]]
		line := strings.last_index_byte(tail, '\n')
		style.close = line >= 0
		if style.close && strings.has_prefix(tail[line + 1:], at.indent) {
			style.close_step = tail[line + 1 + len(at.indent):]
		}
		break
	}
	return style
}

// What inner has more than outer, or the default if inner is not deeper.
@(private = "file")
prefab_step :: proc(outer, inner, default: string) -> string {
	if len(inner) <= len(outer) || !strings.has_prefix(inner, outer) {
		return default
	}
	return inner[len(outer):]
}

@(private = "file")
prefab_scan_next :: proc(s: ^Node_Scan) {
	end := s.token.pos.offset + len(s.token.text)
	s.token, _ = json.get_token(&s.tokens)
	if line := strings.last_index_byte(s.text[end:max(end, s.token.pos.offset)], '\n'); line >= 0 {
		s.line_start = end + line + 1
	}
}

// The white space at the start of the line of the token.
@(private = "file")
prefab_scan_indent :: proc(s: ^Node_Scan) -> string {
	end := s.line_start
	for end < s.token.pos.offset && (s.text[end] == ' ' || s.text[end] == '\t') {
		end += 1
	}
	return s.text[s.line_start:end]
}

@(private = "file")
prefab_scan_root :: proc(s: ^Node_Scan) {
	prefab_scan_next(s)
	for s.token.kind != .Close_Brace {
		key_end := s.token.pos.offset + len(s.token.text)
		is_nodes := prefab_scan_key(s) == "nodes"
		if s.colon == "" { s.colon = s.text[key_end:s.token.pos.offset] }
		if is_nodes {
			s.root.text.indent = prefab_scan_indent(s)
			prefab_scan_nodes(s, s.root)
		} else {
			prefab_scan_value(s)
		}
		if s.token.kind == .Comma { prefab_scan_next(s) }
	}
}

// Each scan starts on the first token of its value and stops on the token
// after it.
@(private = "file")
prefab_scan_nodes :: proc(s: ^Node_Scan, parent: ^Edit_Node) {
	parent.text.has_list = true
	parent.text.list[0] = s.token.pos.offset + 1
	prefab_scan_next(s)
	for s.token.kind != .Close_Bracket {
		prefab_scan_node(s, parent)
		if s.token.kind == .Comma { prefab_scan_next(s) }
	}
	parent.text.list[1] = s.token.pos.offset
	prefab_scan_next(s)
}

@(private = "file")
prefab_scan_node :: proc(s: ^Node_Scan, parent: ^Edit_Node) {
	node := new(Edit_Node)
	at := new(Node_Text)
	node.text, node.up, node.home, node.index = at, parent, parent, len(parent.children)
	at.start, at.indent = s.token.pos.offset, prefab_scan_indent(s)
	append(&s.nodes, node)
	append(&parent.children, node)
	previous_end := s.token.pos.offset + 1
	prefab_scan_next(s)
	for member := 0; s.token.kind != .Close_Brace; member += 1 {
		gap := s.text[previous_end:s.token.pos.offset]
		if len(s.nodes) == 1 {
			if member == 0 { s.pad = gap }
			if member == 1 { s.member_gap = gap }
		}
		if member == 0 && !strings.contains(gap, "\n") {
			gap = " " if strings.has_suffix(s.colon, " ") else ""
		}
		key := prefab_scan_key(s)
		if key == "name" {
			at.name = {s.token.pos.offset, s.token.pos.offset + len(s.token.text)}
		}
		field, is_pose := slice.linear_search(PREFAB_POSE_KEYS[:], key)
		start, end := s.token.pos.offset, 0
		switch {
		case key == "children":
			prefab_scan_nodes(s, node)
		case is_pose:
			end = prefab_scan_value(s, &at.numbers[field])
		case:
			end = prefab_scan_value(s)
		}
		if is_pose || slice.contains(PREFAB_HEAD_KEYS[:], key) {
			at.after, at.gap = end, gap
		}
		if key == "group" {
			at.group_end, at.group_gap = end, gap
		}
		if key == "properties" {
			at.properties = {start, end}
		} else if slice.contains(PREFAB_KIND_KEYS[:], key) {
			at.kind = {start, end}
		}
		if s.first_value == "" && end - start > 2 && (s.text[start] == '{' || s.text[start] == '[') && strings.trim_space(s.text[start + 1:end - 1]) != "" {
			s.first_value = s.text[start:end]
		}
		if s.token.kind == .Comma {
			previous_end = s.token.pos.offset + 1
			prefab_scan_next(s)
		}
	}
	at.end = s.token.pos.offset + 1
	append(&parent.text.items, [2]int{at.start, at.end})
	prefab_scan_next(s)
}

@(private = "file")
prefab_scan_key :: proc(s: ^Node_Scan) -> string {
	key := prefab_scan_text(s.token)
	prefab_scan_next(s)
	prefab_scan_next(s)
	return key
}

// The members of the object, or the items of the list, in text[span[0]:span[1]].
@(private = "file")
prefab_scan_members :: proc(text: string, span: [2]int) -> []Json_Member {
	inside := text[span[0]:span[1]]
	s := Node_Scan{text = inside, tokens = json.make_tokenizer(inside, .JSON)}
	prefab_scan_next(&s)
	is_object := s.token.kind == .Open_Brace
	previous_end := 1
	prefab_scan_next(&s)
	members := make([dynamic]Json_Member)
	for s.token.kind != .Close_Brace && s.token.kind != .Close_Bracket {
		member := Json_Member{gap = inside[previous_end:s.token.pos.offset]}
		if is_object { member.key = prefab_scan_key(&s) }
		start := s.token.pos.offset
		end := prefab_scan_value(&s)
		member.value = {span[0] + start, span[0] + end}
		append(&members, member)
		if s.token.kind == .Comma {
			previous_end = s.token.pos.offset + 1
			prefab_scan_next(&s)
		}
	}
	return members[:]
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

// A key can hold escapes, as any JSON string can.
@(private = "file")
prefab_scan_text :: proc(token: json.Token) -> string {
	text, _ := json.unquote_string(token, .JSON)
	return text
}
