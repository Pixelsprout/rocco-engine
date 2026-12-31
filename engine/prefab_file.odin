package engine

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

PREFAB_FILE_VERSION :: 1
@(rodata)
PREFAB_FILE_KEYS := [?]string{"rocco_prefab", "chunks", "far_ground", "nodes"}
@(rodata)
PREFAB_NODE_KEYS := [?]string{"id", "name", "tags", "properties", "pos", "rot", "scale", "children", "group", "draw", "light", "collider", "speaker", "scatter", "prefab", "marker"}
@(rodata)
PREFAB_KIND_KEYS := [?]string{"group", "draw", "light", "collider", "speaker", "scatter", "prefab", "marker"}
@(rodata)
PREFAB_PROPERTY_KEYS := [?]string{"name", "bool", "i64", "f32", "str", "vec3", "rgba", "asset"}

// One Prefab file. `nodes` is in depth-first pre-order. `name` stays empty
// from the parser: the loader sets it. A World has a chunk_size above 0,
// and heightfield names the World's heightfield, or is empty.
Prefab_Asset :: struct {
	name:        string,
	nodes:       []Prefab_File_Node,
	chunk_size:  f32,
	heightfield: string,
 far_ground: Far_Ground_Options,
}

// `parent` is the index of the parent in `Prefab_Asset.nodes`, or -1 for a root.
Prefab_File_Node :: struct {
	id:         u64,
	parent:     i32,
	name:       string,
	tags:       []string,
	properties: []Prefab_Property,
	pos:        [3]f32,
	rot:        [4]f32,
	scale:      [3]f32,
	kind:       Prefab_File_Kind,
}

Prefab_Property :: struct {
	name:  string,
	value: Prefab_Property_Value,
}

// A `string` is a Str property. A `Prefab_Asset_Name` names an asset.
Prefab_Property_Value :: union {
	bool,
	i64,
	f32,
	string,
	[3]f32,
	[4]f32,
	Prefab_Asset_Name,
}

Prefab_Asset_Name :: distinct string

Prefab_File_Kind :: union {
	Prefab_File_Scatter,
	Prefab_File_Group,
	Prefab_File_Draw,
	Prefab_File_Light,
	Prefab_File_Collider,
	Prefab_File_Speaker,
	Prefab_File_Instance,
	Prefab_File_Marker,
}

Prefab_File_Scatter :: struct { scatter: string, tint,glow: [3]f32, casts_shadow: bool }

Prefab_File_Group :: struct {}

Prefab_File_Marker :: struct {}

Prefab_File_Draw :: struct {
	mesh:         string,
	tint:         [3]f32,
	glow:         [3]f32,
	casts_shadow: bool,
}

Prefab_File_Light :: union {
	Prefab_File_Ambient,
	Prefab_File_Directional,
	Prefab_File_Point,
}

Prefab_File_Ambient :: struct {
	color: [3]f32,
}

Prefab_File_Directional :: struct {
	dir:    [3]f32,
	color:  [3]f32,
	shadow: bool,
}

// A Point Light takes its position from the node's Pose.
Prefab_File_Point :: struct {
	color: [3]f32,
	range: f32,
}

Prefab_File_Collider :: union {
	Prefab_File_Box,
	Prefab_File_Sphere,
	Prefab_File_Capsule,
}

Prefab_File_Box :: struct {
	half: [3]f32,
}

Prefab_File_Sphere :: struct {
	radius: f32,
}

Prefab_File_Capsule :: struct {
	radius:      f32,
	half_height: f32,
}

Prefab_File_Speaker :: struct {
	sound:  string,
	gain:   f32,
	pitch:  f32,
	range:  f32,
	repeat: Prefab_File_Repeat,
}

Prefab_File_Repeat :: enum {
	Loop,
	Once,
}

// A nested Prefab placed at the node. `prefab` is its asset name.
Prefab_File_Instance :: struct {
	prefab: string,
}

Prefab_File_Reader :: struct {
	nodes:     [dynamic]Prefab_File_Node,
	ids:       map[u64]struct{},
	allocator: runtime.Allocator,
}

// Every string in the asset is a copy in `allocator`; free it with
// `prefab_asset_destroy`. On an error the asset is empty and `err` lives in
// the temp allocator.
prefab_file_parse :: proc(text: string, allocator := context.allocator) -> (asset: Prefab_Asset, err: string) {
	value, json_err := json.parse_string(text, spec = .JSON, parse_integers = true, allocator = allocator)
	defer json.destroy_value(value, allocator)
	if json_err != nil { return {}, fmt.tprintf("the file is not JSON: %v", json_err) }
	root, is_object := value.(json.Object)
	if !is_object { return {}, "the file is not a JSON object" }
	if err = prefab_file_unknown_key(root, PREFAB_FILE_KEYS[:], "the file"); err != "" { return }
	version, has_version := root["rocco_prefab"].(json.Integer)
	if !has_version || version != PREFAB_FILE_VERSION { return {}, fmt.tprintf("rocco_prefab must be %d", PREFAB_FILE_VERSION) }
	nodes, has_nodes := root["nodes"].(json.Array)
	if !has_nodes { return {}, "nodes must be a list" }
	chunk_size: f32
	heightfield: string
	if chunks, has_chunks := root["chunks"]; has_chunks {
		o, chunks_object := chunks.(json.Object)
		if !chunks_object { return {}, "chunks must be an object" }
		if err = prefab_file_unknown_key(o, {"size", "heightfield"}, "chunks"); err != "" { return }
		size, size_ok := prefab_file_number(o["size"])
		if !size_ok || size <= 0 { return {}, "chunks.size must be a number above 0" }
		chunk_size = size
		if field, has_field := o["heightfield"]; has_field {
			name, is_string := field.(json.String)
			if !is_string || !strings.has_prefix(name, HEIGHTFIELD_PREFIX) || len(name) == len(HEIGHTFIELD_PREFIX) {
				return {}, "chunks.heightfield must be a heightfield/ name"
			}
			heightfield = name
		}
	}

	ground, ground_err := far_ground_parse(root["far_ground"], allocator)
	if ground_err != "" { return {}, ground_err }
	r := Prefab_File_Reader {
		nodes     = make([dynamic]Prefab_File_Node, allocator),
		ids       = make(map[u64]struct{}, allocator),
		allocator = allocator,
	}
	defer delete(r.ids)
	for node in nodes {
		if err = prefab_file_read_node(&r, node, -1); err != "" {
			prefab_asset_destroy({nodes = r.nodes[:], far_ground = ground}, allocator)
			return {}, err
		}
	}
	return {nodes = r.nodes[:], chunk_size = chunk_size, heightfield = strings.clone(heightfield, allocator), far_ground = ground}, ""
}

// Frees every string and list in the asset, `name` included, so `name` must
// come from the same allocator or be empty.
prefab_asset_destroy :: proc(asset: Prefab_Asset, allocator := context.allocator) {
	for node in asset.nodes {
		delete(node.name, allocator)
		for tag in node.tags { delete(tag, allocator) }
		delete(node.tags, allocator)
		for property in node.properties {
			delete(property.name, allocator)
			#partial switch v in property.value {
			case string: delete(v, allocator)
			case Prefab_Asset_Name: delete(string(v), allocator)
			}
		}
		delete(node.properties, allocator)
		#partial switch kind in node.kind {
		case Prefab_File_Scatter: delete(kind.scatter,allocator)
		case Prefab_File_Draw: delete(kind.mesh, allocator)
		case Prefab_File_Speaker: delete(kind.sound, allocator)
		case Prefab_File_Instance: delete(kind.prefab, allocator)
		}
	}
	delete(asset.nodes, allocator)
	delete(asset.name, allocator)
	delete(asset.heightfield, allocator)
 delete(asset.far_ground.image, allocator)
}

// Every mesh, sound, Prefab and asset property the asset names, once each, in
// node order. The strings belong to the asset; the caller deletes the slice.
prefab_asset_names :: proc(a: Prefab_Asset, allocator := context.allocator) -> []string {
	names := make([dynamic]string, allocator)
	add :: proc(names: ^[dynamic]string, name: string) {
		for n in names { if n == name { return } }
		append(names, name)
	}
	for node in a.nodes {
		#partial switch kind in node.kind {
		case Prefab_File_Scatter: add(&names,kind.scatter)
		case Prefab_File_Draw: add(&names, kind.mesh)
		case Prefab_File_Speaker: add(&names, kind.sound)
		case Prefab_File_Instance: add(&names, kind.prefab)
		}
		for property in node.properties {
			if asset_name, ok := property.value.(Prefab_Asset_Name); ok { add(&names, string(asset_name)) }
		}
	}
	return names[:]
}

// The node goes into `r.nodes` before its fields are read, so a failed parse
// frees whatever it holds so far.
prefab_file_read_node :: proc(r: ^Prefab_File_Reader, value: json.Value, parent: i32) -> string {
	o, is_object := value.(json.Object)
	if !is_object { return "a node is not a JSON object" }
	text, has_name := o["name"].(json.String)
	if !has_name { return "a node has no name" }
	index := i32(len(r.nodes))
	append(&r.nodes, Prefab_File_Node{parent = parent, name = strings.clone(text, r.allocator), rot = {0, 0, 0, 1}, scale = {1, 1, 1}})
	node := &r.nodes[index]
	at := fmt.tprintf("node %q", text)
	if err := prefab_file_unknown_key(o, PREFAB_NODE_KEYS[:], at); err != "" { return err }

	ok: bool
	id_text, _ := o["id"].(json.String)
	if node.id, ok = prefab_file_id(id_text); !ok { return fmt.tprintf("%s: id must be 16 hex digits", at) }
	if node.id in r.ids { return fmt.tprintf("%s: id %s is used twice", at, id_text) }
	r.ids[node.id] = {}

	kind_key := ""
	for key in PREFAB_KIND_KEYS {
		if key not_in o { continue }
		if kind_key != "" { return fmt.tprintf("%s: has both %s and %s", at, kind_key, key) }
		kind_key = key
	}
	if kind_key == "" { return fmt.tprintf("%s: has no kind", at) }
	if "children" in o && kind_key != "group" { return fmt.tprintf("%s: children are only for a group", at) }

	if tags, has_tags := o["tags"]; has_tags {
		list, is_list := tags.(json.Array)
		if !is_list { return fmt.tprintf("%s: tags must be a list of strings", at) }
		node.tags = make([]string, len(list), r.allocator)
		for tag, i in list {
			s, is_string := tag.(json.String)
			if !is_string { return fmt.tprintf("%s: tags must be a list of strings", at) }
			node.tags[i] = strings.clone(s, r.allocator)
		}
	}
	if properties, has_properties := o["properties"]; has_properties {
		list, is_list := properties.(json.Array)
		if !is_list { return fmt.tprintf("%s: properties must be a list", at) }
		node.properties = make([]Prefab_Property, len(list), r.allocator)
		for property, i in list {
			if err := prefab_file_property(r, &node.properties[i], property, at); err != "" { return err }
		}
	}
	if pos, has_pos := o["pos"]; has_pos { if !prefab_file_numbers(pos, node.pos[:]) { return fmt.tprintf("%s: pos must be 3 numbers", at) } }
	if rot, has_rot := o["rot"]; has_rot { if !prefab_file_numbers(rot, node.rot[:]) { return fmt.tprintf("%s: rot must be 4 numbers", at) } }
	if scale, has_scale := o["scale"]; has_scale { if !prefab_file_numbers(scale, node.scale[:]) { return fmt.tprintf("%s: scale must be 3 numbers", at) } }
	if err := prefab_file_kind(r, node, kind_key, o[kind_key], at); err != "" { return err }
	if "scale" in o && !prefab_kind_has_scale(node.kind) { return fmt.tprintf("%s: scale is only for a draw, a group or a prefab", at) }

	if children, has_children := o["children"]; has_children {
		list, is_list := children.(json.Array)
		if !is_list { return fmt.tprintf("%s: children must be a list", at) }
		for child in list {
			if err := prefab_file_read_node(r, child, index); err != "" { return err }
		}
	}
	return ""
}

prefab_kind_has_scale :: proc(kind: Prefab_File_Kind) -> bool {
	#partial switch _ in kind {
	case Prefab_File_Draw, Prefab_File_Group, Prefab_File_Instance: return true
	}
	return false
}

prefab_file_kind :: proc(r: ^Prefab_File_Reader, node: ^Prefab_File_Node, key: string, value: json.Value, at: string) -> string {
	switch key {
	case "group", "marker":
		o, is_object := value.(json.Object)
		if !is_object || len(o) != 0 { return fmt.tprintf("%s: %s must be {}", at, key) }
		if key == "group" { node.kind = Prefab_File_Group{} } else { node.kind = Prefab_File_Marker{} }
	case "prefab":
		name, is_string := value.(json.String)
		if !is_string { return fmt.tprintf("%s: prefab must be an asset name", at) }
		if err := prefab_file_asset_kind(at, "prefab", name, {.Prefab, .Unknown}, "a Prefab"); err != "" { return err }
		node.kind = Prefab_File_Instance{prefab = strings.clone(name, r.allocator)}
 case "scatter":
  o,object:=value.(json.Object)
  if !object { return "scatter must be an object" }
  if err:=prefab_file_unknown_key(o,{"scatter","tint","glow","casts_shadow"},at); err!="" { return err }
  name,ok:=o["scatter"].(json.String)
  if !ok || !strings.has_prefix(name,SCATTER_PREFIX) { return "scatter.scatter needs a scatter/ name" }
  data:=Prefab_File_Scatter{scatter=strings.clone(name,r.allocator),tint={1,1,1},casts_shadow=true}
  node.kind=data
  if v,has:=o["tint"]; has && !prefab_file_numbers(v,data.tint[:]) { return "scatter.tint needs three numbers" }
  if v,has:=o["glow"]; has && !prefab_file_numbers(v,data.glow[:]) { return "scatter.glow needs three numbers" }
  if v,has:=o["casts_shadow"]; has { b,valid:=v.(json.Boolean); if !valid { return "scatter.casts_shadow needs a boolean" }; data.casts_shadow=b }
  node.kind=data
	case "draw":
		o, is_object := value.(json.Object)
		if !is_object { return fmt.tprintf("%s: draw must be an object", at) }
		if err := prefab_file_unknown_key(o, {"mesh", "tint", "glow", "casts_shadow"}, at); err != "" { return err }
		mesh, has_mesh := o["mesh"].(json.String)
		if !has_mesh { return fmt.tprintf("%s: draw.mesh must be an asset name", at) }
		if err := prefab_file_asset_kind(at, "draw.mesh", mesh, {.Mesh, .Lod, .Unknown}, "a mesh"); err != "" { return err }
		draw := Prefab_File_Draw{tint = {1, 1, 1}, casts_shadow = true}
		if tint, has := o["tint"]; has && !prefab_file_numbers(tint, draw.tint[:]) { return fmt.tprintf("%s: draw.tint must be 3 numbers", at) }
		if glow, has := o["glow"]; has && !prefab_file_numbers(glow, draw.glow[:]) { return fmt.tprintf("%s: draw.glow must be 3 numbers", at) }
		if shadow, has := o["casts_shadow"]; has {
			b, is_bool := shadow.(json.Boolean)
			if !is_bool { return fmt.tprintf("%s: draw.casts_shadow must be true or false", at) }
			draw.casts_shadow = b
		}
		draw.mesh = strings.clone(mesh, r.allocator)
		node.kind = draw
	case "light":
		light, err := prefab_file_light(value, at)
		if err != "" { return err }
		node.kind = light
	case "collider":
		collider, err := prefab_file_collider(value, at)
		if err != "" { return err }
		node.kind = collider
	case "speaker":
		o, is_object := value.(json.Object)
		if !is_object { return fmt.tprintf("%s: speaker must be an object", at) }
		if err := prefab_file_unknown_key(o, {"sound", "gain", "pitch", "range", "repeat"}, at); err != "" { return err }
		sound, has_sound := o["sound"].(json.String)
		if !has_sound { return fmt.tprintf("%s: speaker.sound must be an asset name", at) }
		if err := prefab_file_asset_kind(at, "speaker.sound", sound, {.Sound, .Unknown}, "a Sound"); err != "" { return err }
		speaker: Prefab_File_Speaker
		gain_ok, pitch_ok, range_ok: bool
		speaker.gain, gain_ok = prefab_file_number(o["gain"])
		speaker.pitch, pitch_ok = prefab_file_number(o["pitch"])
		speaker.range, range_ok = prefab_file_number(o["range"])
		if !gain_ok || !pitch_ok || !range_ok { return fmt.tprintf("%s: speaker needs gain, pitch and range numbers", at) }
		switch repeat, _ := o["repeat"].(json.String); repeat {
		case "loop": speaker.repeat = .Loop
		case "once": speaker.repeat = .Once
		case: return fmt.tprintf("%s: speaker.repeat must be \"loop\" or \"once\"", at)
		}
		speaker.sound = strings.clone(sound, r.allocator)
		node.kind = speaker
	}
	return ""
}

// An id of one table is a different asset in another, so a name of another
// kind fails the file. A name with no known prefix gets id 0 at the Load.
prefab_file_asset_kind :: proc(at, field, name: string, allowed: bit_set[Asset_Kind], wanted: string) -> string {
	if pack_kind(name) in allowed { return "" }
	return fmt.tprintf("%s: %s names %q, which is not %s", at, field, name, wanted)
}

prefab_file_light :: proc(value: json.Value, at: string) -> (light: Prefab_File_Light, err: string) {
	o, is_object := value.(json.Object)
	if !is_object || len(o) != 1 { return nil, fmt.tprintf("%s: light must hold one of ambient, directional or point", at) }
	if ambient, has := o["ambient"]; has {
		a: Prefab_File_Ambient
		if !prefab_file_numbers(ambient, a.color[:]) { return nil, fmt.tprintf("%s: light.ambient must be 3 numbers", at) }
		return a, ""
	}
	if directional, has := o["directional"]; has {
		d, is_d := directional.(json.Object)
		if !is_d { return nil, fmt.tprintf("%s: light.directional must be an object", at) }
		if err = prefab_file_unknown_key(d, {"dir", "color", "shadow"}, at); err != "" { return }
		l: Prefab_File_Directional
		shadow, has_shadow := d["shadow"].(json.Boolean)
		if !prefab_file_numbers(d["dir"], l.dir[:]) || !prefab_file_numbers(d["color"], l.color[:]) || !has_shadow {
			return nil, fmt.tprintf("%s: light.directional needs dir, color and shadow", at)
		}
		l.shadow = shadow
		return l, ""
	}
	if point, has := o["point"]; has {
		p, is_p := point.(json.Object)
		if !is_p { return nil, fmt.tprintf("%s: light.point must be an object", at) }
		if err = prefab_file_unknown_key(p, {"color", "range"}, at); err != "" { return }
		l: Prefab_File_Point
		range_ok: bool
		l.range, range_ok = prefab_file_number(p["range"])
		if !prefab_file_numbers(p["color"], l.color[:]) || !range_ok { return nil, fmt.tprintf("%s: light.point needs color and range", at) }
		return l, ""
	}
	return nil, fmt.tprintf("%s: light must hold one of ambient, directional or point", at)
}

prefab_file_collider :: proc(value: json.Value, at: string) -> (collider: Prefab_File_Collider, err: string) {
	o, is_object := value.(json.Object)
	if !is_object || len(o) != 1 { return nil, fmt.tprintf("%s: collider must hold one of box, sphere or capsule", at) }
	if box, has := o["box"]; has {
		b: Prefab_File_Box
		if !prefab_file_numbers(box, b.half[:]) { return nil, fmt.tprintf("%s: collider.box must be 3 numbers", at) }
		return b, ""
	}
	if sphere, has := o["sphere"]; has {
		radius, ok := prefab_file_number(sphere)
		if !ok { return nil, fmt.tprintf("%s: collider.sphere must be a number", at) }
		return Prefab_File_Sphere{radius = radius}, ""
	}
	if capsule, has := o["capsule"]; has {
		c, is_c := capsule.(json.Object)
		if !is_c { return nil, fmt.tprintf("%s: collider.capsule must be an object", at) }
		if err = prefab_file_unknown_key(c, {"radius", "half_height"}, at); err != "" { return }
		radius, radius_ok := prefab_file_number(c["radius"])
		half_height, half_ok := prefab_file_number(c["half_height"])
		if !radius_ok || !half_ok { return nil, fmt.tprintf("%s: collider.capsule needs radius and half_height", at) }
		return Prefab_File_Capsule{radius = radius, half_height = half_height}, ""
	}
	return nil, fmt.tprintf("%s: collider must hold one of box, sphere or capsule", at)
}

prefab_file_property :: proc(r: ^Prefab_File_Reader, property: ^Prefab_Property, value: json.Value, node_at: string) -> string {
	o, is_object := value.(json.Object)
	if !is_object { return fmt.tprintf("%s: a property is not an object", node_at) }
	name, has_name := o["name"].(json.String)
	if !has_name { return fmt.tprintf("%s: a property has no name", node_at) }
	property.name = strings.clone(name, r.allocator)
	at := fmt.tprintf("%s: property %q", node_at, name)
	if err := prefab_file_unknown_key(o, PREFAB_PROPERTY_KEYS[:], at); err != "" { return err }
	if len(o) != 2 { return fmt.tprintf("%s: must hold one of bool, i64, f32, str, vec3, rgba or asset", at) }
	for key, v in o {
		switch key {
		case "bool":
			b, ok := v.(json.Boolean)
			if !ok { return fmt.tprintf("%s: bool must be true or false", at) }
			property.value = b
		case "i64":
			i, ok := v.(json.Integer)
			if !ok { return fmt.tprintf("%s: i64 must be a whole number", at) }
			property.value = i
		case "f32":
			f, ok := prefab_file_number(v)
			if !ok { return fmt.tprintf("%s: f32 must be a number", at) }
			property.value = f
		case "str":
			s, ok := v.(json.String)
			if !ok { return fmt.tprintf("%s: str must be a string", at) }
			property.value = strings.clone(s, r.allocator)
		case "vec3":
			vec: [3]f32
			if !prefab_file_numbers(v, vec[:]) { return fmt.tprintf("%s: vec3 must be 3 numbers", at) }
			property.value = vec
		case "rgba":
			rgba: [4]f32
			if !prefab_file_numbers(v, rgba[:]) { return fmt.tprintf("%s: rgba must be 4 numbers", at) }
			property.value = rgba
		case "asset":
			s, ok := v.(json.String)
			if !ok { return fmt.tprintf("%s: asset must be an asset name", at) }
			property.value = Prefab_Asset_Name(strings.clone(s, r.allocator))
		}
	}
	return ""
}

prefab_file_unknown_key :: proc(o: json.Object, known: []string, at: string) -> string {
	outer: for key in o {
		for k in known { if k == key { continue outer } }
		return fmt.tprintf("%s: unknown field %q", at, key)
	}
	return ""
}

prefab_file_id :: proc(text: string) -> (id: u64, ok: bool) {
	if len(text) != 16 { return 0, false }
	for c in text {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') { return 0, false }
	}
	return strconv.parse_u64_of_base(text, 16)
}

// A number too large for an f32 becomes infinite, so it is an error.
prefab_file_number :: proc(value: json.Value) -> (f32, bool) {
	n: f32
	#partial switch v in value {
	case json.Integer: n = f32(v)
	case json.Float: n = f32(v)
	case: return 0, false
	}
	return n, !math.is_inf(n) && !math.is_nan(n)
}

prefab_file_numbers :: proc(value: json.Value, out: []f32) -> bool {
	list, is_list := value.(json.Array)
	if !is_list || len(list) != len(out) { return false }
	for v, i in list { out[i] = prefab_file_number(v) or_return }
	return true
}
