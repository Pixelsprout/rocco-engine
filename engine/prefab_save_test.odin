#+test
package engine

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"

PREFAB_SAVE_HOUSE :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "House {\"id\"}", "properties": [{"name": "group", "i64": 10}], "group": {}, "children": [
    {"id": "0000000000000002", "name": "Window", "pos": [0.10000000000000001, 2, 3], "draw": {"mesh": "mesh/x"}}
  ]},
	{ "name": "Shed",
	  "group": {},
	  "id": "00000000000000AB",
	  "pos": [
	    1.50,
	    -2.0,
	    3e0
	  ], "rot": [0, 0, 0, 1] }
]}
`

// The street places the yard, and the yard's Group holds a cube at x = 1.
PREFAB_SAVE_YARD :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "House", "group": {}, "children": [
    {"id": "0000000000000002", "name": "Cube", "pos": [1, 0, 0], "draw": {"mesh": "mesh/x"}}
  ]}
]}`
PREFAB_SAVE_YARD_SAVED :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "House", "pos": [5, 0, 0], "scale": [2, 2, 2], "group": {}, "children": [
    {"id": "0000000000000002", "name": "Cube", "pos": [1, 0, 0], "draw": {"mesh": "mesh/x"}}
  ]}
]}`
PREFAB_SAVE_STREET :: `{"rocco_prefab": 1, "nodes": [{"id": "0000000000000003", "name": "Yard", "prefab": "prefab/yard"}]}`
PREFAB_SAVE_WORLD :: `{"rocco_prefab": 1, "chunks": {"size": 8}, "nodes": [{"id": "0000000000000001", "name": "House", "group": {}}]}`

prefab_save_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string]string, context.temp_allocator)
	files["prefabs/yard.json"] = PREFAB_SAVE_YARD
	files["prefabs/street.json"] = PREFAB_SAVE_STREET
	files["prefabs/world.json"] = PREFAB_SAVE_WORLD
	return prefab_test_dir(t, files)
}

prefab_save_file :: proc(dir, name: string) -> string {
	bytes, _ := os.read_entire_file(fmt.tprintf("%v/prefabs/%v", dir, name), context.temp_allocator)
	return string(bytes)
}

// Moves the node to x = 5 at twice its size and keeps its rot.
fake_save :: proc(prefab: string, node: u64 = 1, x: f32 = 5) -> Command {
	return fake_save_fields(prefab, {{id = node, pos = {tag = .Set, payload = {set = {x = x}}}, scale = {tag = .Set, payload = {set = {2, 2, 2}}}}})
}

fake_save_fields :: proc(prefab: string, fields: []Save_Prefab_Fields) -> Command {
	edits := make([]Save_Prefab_Edit, len(fields), context.temp_allocator)
	for f, i in fields {
		edits[i] = {tag = .SetFields, payload = {set_fields = f}}
	}
	return fake_save_edits(prefab, edits)
}

fake_save_edits :: proc(prefab: string, edits: []Save_Prefab_Edit) -> Command {
	command := Command{tag = .SavePrefab}
	command.payload.save_prefab = {prefab = roc_str_from_slice(prefab), edits = roc_list_from_slice(edits)}
	return command
}

// Sets every field.
fake_placement :: proc(id: u64, pos: [3]f32 = 0, rot: [4]f32 = {0, 0, 0, 1}, scale: [3]f32 = 1) -> Prefab_Placement {
	return {id = id, pos = pos, rot = rot, scale = scale}
}

fake_placements :: proc(placements: []Prefab_Placement) -> []Prefab_Edit {
	edits := make([]Prefab_Edit, len(placements), context.temp_allocator)
	for p, i in placements {
		edits[i] = p
	}
	return edits
}

expect_prefab_save_text :: proc(t: ^testing.T, placements: []Prefab_Placement, want: string, loc := #caller_location) {
	got, err := prefab_save_text(PREFAB_SAVE_HOUSE, fake_placements(placements))
	testing.expect_value(t, err, nil, loc)
	testing.expect_value(t, got, want, loc)
}

@(test)
test_prefab_save_changes_only_the_numbers_that_differ :: proc(t: ^testing.T) {
	expect_prefab_save_text(
		t,
		{fake_placement(0xab, pos = {1.5, -2, 0.25})},
		`{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "House {\"id\"}", "properties": [{"name": "group", "i64": 10}], "group": {}, "children": [
    {"id": "0000000000000002", "name": "Window", "pos": [0.10000000000000001, 2, 3], "draw": {"mesh": "mesh/x"}}
  ]},
	{ "name": "Shed",
	  "group": {},
	  "id": "00000000000000AB",
	  "pos": [
	    1.50,
	    -2.0,
	    0.25
	  ], "rot": [0, 0, 0, 1] }
]}
`,
	)
}

@(test)
test_prefab_save_adds_the_fields_a_group_does_not_have :: proc(t: ^testing.T) {
	expect_prefab_save_text(
		t,
		{
			fake_placement(1, {-0.5, 0, 1}, {0, 0.6, 0, 0.8}, 1.125),
			fake_placement(0xab, pos = {1.5, -2, 3}, scale = {2, 1, 1}),
		},
		`{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "House {\"id\"}", "properties": [{"name": "group", "i64": 10}], "pos": [-0.5, 0, 1], "rot": [0, 0.6, 0, 0.8], "scale": [1.125, 1.125, 1.125], "group": {}, "children": [
    {"id": "0000000000000002", "name": "Window", "pos": [0.10000000000000001, 2, 3], "draw": {"mesh": "mesh/x"}}
  ]},
	{ "name": "Shed",
	  "group": {},
	  "id": "00000000000000AB",
	  "pos": [
	    1.50,
	    -2.0,
	    3e0
	  ], "rot": [0, 0, 0, 1], "scale": [2, 1, 1] }
]}
`,
	)
}

@(test)
test_a_save_sets_the_fields_of_a_node_of_each_kind :: proc(t: ^testing.T) {
	text :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "a", "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000002", "name": "a", "prefab": "prefab/x"},
  {"id": "0000000000000003", "name": "a", "group": {}, "children": [
    {"id": "0000000000000004", "name": "a", "light": {"point": {"color": [1, 1, 1], "range": 2}}}
  ]},
  {"id": "0000000000000005", "name": "a", "collider": {"box": [1, 2, 3]}},
  {"id": "0000000000000006", "name": "a", "speaker": {"sound": "sound/x", "gain": 1, "pitch": 1, "range": 2, "repeat": "loop"}},
  {"id": "0000000000000007", "name": "a", "scatter": {"scatter": "scatter/x"}},
  {"id": "0000000000000008", "name": "a", "marker": {}}
]}`
	placement :: `"name": "b", "pos": [1, 2, 3], "rot": [0, 1, 0, 0]`
	placements: [8]Prefab_Placement
	for &p, i in placements {
		p = fake_placement(u64(i) + 1, {1, 2, 3}, {0, 1, 0, 0}, 2)
		p.name = "b"
	}
	want, _ := strings.replace_all(text, `"name": "a"`, placement, context.temp_allocator)
	// No other kind can have a scale in the file.
	for kind in ([]string{"draw", "prefab", "group"}) {
		from := fmt.tprintf(`%s, "%s": `, placement, kind)
		to := fmt.tprintf(`%s, "scale": [2, 2, 2], "%s": `, placement, kind)
		want, _ = strings.replace(want, from, to, 1, context.temp_allocator)
	}

	got, err := prefab_save_text(text, fake_placements(placements[:]))
	testing.expect_value(t, err, nil)
	testing.expect_value(t, got, want)
	asset, reason := prefab_file_parse(got)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, reason, "")
}

@(test)
test_a_save_sets_the_fields_of_each_kind_and_keeps_the_rest_of_the_text :: proc(t: ^testing.T) {
	Case :: struct { kind: string, fields: []Prefab_Field, want: string }
	cases := []Case {
		{`"draw": {"mesh": "mesh/x", "tint": [1, 0.50, 1]}`, {Prefab_Tint{1, 0.5, 0.25}}, `"draw": {"mesh": "mesh/x", "tint": [1, 0.50, 0.25]}`},
		{`"draw": {"mesh": "mesh/x"}`, {Prefab_Casts_Shadow(false), Prefab_Tint{1, 0, 0}}, `"draw": {"mesh": "mesh/x", "tint": [1, 0, 0], "casts_shadow": false}`},
		{`"draw": {"casts_shadow": false, "mesh": "mesh/x"}`, {Prefab_Casts_Shadow(true)}, `"draw": {"casts_shadow": true, "mesh": "mesh/x"}`},
		{`"scatter": {"scatter": "scatter/x", "glow": [0, 0, 1]}`, {Prefab_Tint{0, 1, 1}}, `"scatter": {"scatter": "scatter/x", "glow": [0, 0, 1], "tint": [0, 1, 1]}`},
		{`"light": {"ambient": [1.0, 2, 3]}`, {Prefab_Color{1, 5, 3}}, `"light": {"ambient": [1.0, 5, 3]}`},
		{`"light": {"directional": {"dir": [0, -1, 0], "color": [1, 1, 1], "shadow": true}}`, {Prefab_Color{2, 1, 1}}, `"light": {"directional": {"dir": [0, -1, 0], "color": [2, 1, 1], "shadow": true}}`},
		{`"light": {"point": {"range": 6.0, "color": [1, 1, 1]}}`, {Prefab_Color{1, 1, 0}, Prefab_Range(7.5)}, `"light": {"point": {"range": 7.5, "color": [1, 1, 0]}}`},
		{`"collider": {"box": [1, 2, 3]}`, {Prefab_Half_Size{1, 2.5, 3}}, `"collider": {"box": [1, 2.5, 3]}`},
		{`"collider": {"sphere": 1.0}`, {Prefab_Radius(2)}, `"collider": {"sphere": 2}`},
		{`"collider": {"capsule": {"radius": 1, "half_height": 2}}`, {Prefab_Radius(0.5), Prefab_Half_Height(3)}, `"collider": {"capsule": {"radius": 0.5, "half_height": 3}}`},
		{`"speaker": {"sound": "sound/x", "gain": 1, "pitch": 1.0, "range": 2, "repeat": "loop"}`, {Prefab_Sound("sound/y"), Prefab_Gain(0), Prefab_Range(9)}, `"speaker": {"sound": "sound/y", "gain": 0, "pitch": 1.0, "range": 9, "repeat": "loop"}`},
		// The value that the file has already, and a field that the kind does not have.
		{`"speaker": {"sound": "sound/x", "gain": 1.0, "pitch": 1, "range": 2, "repeat": "loop"}`, {Prefab_Gain(1), Prefab_Tint{0, 0, 0}}, `"speaker": {"sound": "sound/x", "gain": 1.0, "pitch": 1, "range": 2, "repeat": "loop"}`},
		{`"marker": {}`, {Prefab_Radius(1)}, `"marker": {}`},
		// A new field gets a line of its own in a file that has one for each.
		{"\"draw\": {\n    \"mesh\": \"mesh/x\"\n  }", {Prefab_Tint{1, 0, 0}}, "\"draw\": {\n    \"mesh\": \"mesh/x\",\n    \"tint\": [1, 0, 0]\n  }"},
		// The last value of a field wins.
		{`"collider": {"sphere": 1}`, {Prefab_Radius(2), Prefab_Radius(3)}, `"collider": {"sphere": 3}`},
	}
	for c in cases {
		text :: proc(kind: string) -> string {
			return fmt.tprintf("{{\"rocco_prefab\": 1, \"nodes\": [\n  {{\"id\": \"0000000000000001\", %s, \"name\": \"a\"}}\n]}}", kind)
		}
		got, err := prefab_save_text(text(c.kind), {Prefab_Placement{id = 1, fields = c.fields}})
		testing.expect_value(t, err, nil)
		testing.expect_value(t, got, text(c.want))
	}
}

@(test)
test_a_save_sets_the_value_of_a_property_and_keeps_the_rest_of_the_text :: proc(t: ^testing.T) {
	TEXT :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "a", "properties": [
    {"name": "open", "bool": true}, {"i64": 10, "name": "group"}, {"name": "speed", "f32": 1.50},
    {"name": "title", "str": "x"}, {"name": "way", "vec3": [1.0, 2, 3]}, {"name": "sky", "rgba": [1, 0, 0, 1.0]},
    {"name": "mesh", "asset": "mesh/x"}, {"name": "group", "i64": 77}
  ], "group": {}}
]}`
	save :: proc(t: ^testing.T, properties: []Prefab_Property) -> string {
		got, err := prefab_save_text(TEXT, {Prefab_Placement{id = 1, properties = properties}})
		testing.expect_value(t, err, nil)
		return got
	}
	changed := []struct { property: Prefab_Property, from, to: string } {
		{{"open", false}, `"bool": true`, `"bool": false`},
		// A game reads the first property with a name.
		{{"group", i64(-9007199254740993)}, `"i64": 10`, `"i64": -9007199254740993`},
		{{"speed", f32(0.25)}, `1.50`, `0.25`},
		{{"title", string("a \"b\"")}, `"str": "x"`, `"str": "a \"b\""`},
		{{"way", [3]f32{1, 2, 4}}, `[1.0, 2, 3]`, `[1.0, 2, 4]`},
		{{"sky", [4]f32{1, 0, 0.5, 1}}, `[1, 0, 0, 1.0]`, `[1, 0, 0.5, 1.0]`},
		{{"mesh", Prefab_Asset_Name("mesh/y")}, `"mesh/x"`, `"mesh/y"`},
	}
	all: [7]Prefab_Property
	want_all := string(TEXT)
	for c, i in changed {
		want, _ := strings.replace(TEXT, c.from, c.to, 1, context.temp_allocator)
		testing.expect_value(t, save(t, {c.property}), want)
		want_all, _ = strings.replace(want_all, c.from, c.to, 1, context.temp_allocator)
		all[i] = c.property
	}
	testing.expect_value(t, save(t, all[:]), want_all)
	// The value of the file, another type and a name that is not there.
	testing.expect_value(t, save(t, {{"speed", f32(1.5)}, {"open", i64(1)}, {"lost", true}}), TEXT)
}

@(test)
test_a_new_node_takes_the_fields_and_properties_of_the_edits_after_it :: proc(t: ^testing.T) {
	node := Prefab_File_Node{id = 9, name = "Lamp", rot = {0, 0, 0, 1}, scale = 1, properties = {{"on", true}}, kind = Prefab_File_Light(Prefab_File_Point{color = 1, range = 4})}
	got, err := prefab_save_text(`{"rocco_prefab": 1, "nodes": []}`, {Prefab_Add{node, {}}, Prefab_Placement{id = 9, fields = {Prefab_Range(6)}, properties = {{"on", false}}}})
	testing.expect_value(t, err, nil)
	asset, reason := prefab_file_parse(got)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, reason, "")
	testing.expect_value(t, asset.nodes[0].kind, Prefab_File_Kind(Prefab_File_Light(Prefab_File_Point{color = 1, range = 6})))
	testing.expect_value(t, asset.nodes[0].properties[0], Prefab_Property{"on", false})
	// The caller still owns its node.
	testing.expect_value(t, node.properties[0], Prefab_Property{"on", true})
}

@(test)
test_a_field_or_a_property_that_is_not_finite_changes_no_text :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	for edit in ([]Prefab_Placement{
		{id = 0xab, fields = {Prefab_Tint{0, nan, 0}}},
		{id = 0xab, fields = {Prefab_Gain(nan)}},
		{id = 0xab, properties = {{"speed", nan}}},
		{id = 0xab, properties = {{"sky", [4]f32{0, 0, 0, nan}}}},
	}) {
		_, err := prefab_save_text(PREFAB_SAVE_HOUSE, {edit})
		testing.expect_value(t, err, Prefab_Save_Error(Prefab_Save_Not_Finite(0xab)))
	}
}

@(test)
test_prefab_save_of_the_same_placement_keeps_every_byte :: proc(t: ^testing.T) {
	expect_prefab_save_text(
		t,
		{fake_placement(1), fake_placement(0xab, pos = {1.5, -2, 3})},
		PREFAB_SAVE_HOUSE,
	)
}

@(test)
test_prefab_save_leaves_a_field_that_no_placement_sets :: proc(t: ^testing.T) {
	expect_prefab_save_text(t, {{id = 0xab}, {id = 1}}, PREFAB_SAVE_HOUSE)
	want, _ := strings.replace(PREFAB_SAVE_HOUSE, `"rot": [0, 0, 0, 1] }`, `"rot": [0, 0, 0, 1], "scale": [2, 1, 1] }`, 1, context.temp_allocator)
	expect_prefab_save_text(t, {{id = 0xab, scale = [3]f32{2, 1, 1}}}, want)
}

@(test)
test_prefab_save_takes_the_last_value_of_each_field :: proc(t: ^testing.T) {
	want, _ := strings.replace(PREFAB_SAVE_HOUSE, `3e0`, `4`, 1, context.temp_allocator)
	want, _ = strings.replace(want, `"rot": [0, 0, 0, 1] }`, `"rot": [0, 0, 0, 1], "scale": [2, 1, 1] }`, 1, context.temp_allocator)
	expect_prefab_save_text(t, {{id = 0xab, pos = [3]f32{9, 9, 9}, scale = [3]f32{2, 1, 1}}, {id = 0xab, pos = [3]f32{1.5, -2, 4}}}, want)
}

@(test)
test_prefab_save_text_names_what_is_wrong :: proc(t: ^testing.T) {
	zero: f32
	good := fake_placement(1)
	unknown := fake_placement(9)
	nan := Prefab_Placement{id = 1, scale = [3]f32{1, zero / zero, 1}}
	infinite := Prefab_Placement{id = 1, pos = [3]f32{1 / zero, 0, 0}}
	cases := []struct {
		text:      string,
		placement: Prefab_Placement,
		want:      Prefab_Save_Error,
	} {
		{PREFAB_SAVE_HOUSE, unknown, Prefab_Save_Unknown_Node(9)},
		{PREFAB_SAVE_HOUSE, nan, Prefab_Save_Not_Finite(1)},
		{PREFAB_SAVE_HOUSE, infinite, Prefab_Save_Not_Finite(1)},
		{`{"rocco_prefab": 2, "nodes": []}`, good, Prefab_Save_Bad_Prefab("rocco_prefab must be 1")},
	}
	for c in cases {
		text, err := prefab_save_text(c.text, {c.placement})
		testing.expect_value(t, err, c.want)
		testing.expect_value(t, text, "")
	}
}

@(test)
test_a_saved_group_reads_back_with_its_placement :: proc(t: ^testing.T) {
	want := fake_placement(1, {-0.1, 1e-7, 1e20}, {0, 0.13052619, 0, 0.9914449}, {1.125, 2, 3})
	text, err := prefab_save_text(PREFAB_SAVE_HOUSE, {want})
	testing.expect_value(t, err, nil)
	asset, reason := prefab_file_parse(text)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, reason, "")
	if len(asset.nodes) == 0 { return }
	got := asset.nodes[0]
	testing.expect_value(t, fmt.tprint(Prefab_Placement{id = got.id, pos = got.pos, rot = got.rot, scale = got.scale}), fmt.tprint(want))
}

@(test)
test_a_rename_changes_the_name_alone :: proc(t: ^testing.T) {
	want, _ := strings.replace(PREFAB_SAVE_HOUSE, `"Shed"`, `"Inn"`, 1, context.temp_allocator)
	expect_prefab_save_text(t, {{id = 0xab, name = "Inn"}}, want)
	// The same name in other escapes is no change.
	expect_prefab_save_text(t, {{id = 1, name = `House {"id"}`}, {id = 0xab, name = "Shed"}}, PREFAB_SAVE_HOUSE)
}

@(test)
test_a_rename_and_a_move_of_one_group_both_reach_the_file :: proc(t: ^testing.T) {
	want, _ := strings.replace(PREFAB_SAVE_HOUSE, `"House {\"id\"}"`, `"Inn"`, 1, context.temp_allocator)
	want, _ = strings.replace(want, `"i64": 10}]`, `"i64": 10}], "pos": [5, 0, 0]`, 1, context.temp_allocator)
	expect_prefab_save_text(t, {{id = 1, name = "Barn"}, {id = 1, pos = [3]f32{5, 0, 0}}, {id = 1, name = "Inn"}}, want)
}

@(test)
test_a_saved_name_is_valid_json_and_reads_back_the_same :: proc(t: ^testing.T) {
	Case :: struct {
		name, json: string,
	}
	cases := []Case {
		{`The "Old" Inn`, `"The \"Old\" Inn"`},
		{`C:\new`, `"C:\\new"`},
		{`","pos":[9,9,9],"x":"`, `"\",\"pos\":[9,9,9],\"x\":\""`},
		{"Köln 宿屋 🏠", `"Köln 宿屋 🏠"`},
		{"a/b\u2028", ""},
		{"tab\tline\nbell\a", ""},
		{"", `""`},
	}
	for c in cases {
		text, err := prefab_save_text(PREFAB_SAVE_HOUSE, {{id = 0xab, name = c.name}})
		testing.expect_value(t, err, nil)
		if c.json != "" {
			want, _ := strings.replace(PREFAB_SAVE_HOUSE, `"Shed"`, c.json, 1, context.temp_allocator)
			testing.expect_value(t, text, want)
		}
		asset, reason := prefab_file_parse(text)
		defer prefab_asset_destroy(asset)
		testing.expect_value(t, reason, "")
		if len(asset.nodes) != 3 { continue }
		testing.expect_value(t, asset.nodes[2].name, c.name)
		testing.expect_value(t, asset.nodes[0].name, `House {"id"}`)
	}
}

// A file as json.dump(indent=2) writes it.
PREFAB_SAVE_TALL :: `{
  "rocco_prefab": 1,
  "nodes": [
    {
      "id": "0000000000000001",
      "name": "House",
      "pos": [
        1.0,
        0.0,
        0.0
      ],
      "group": {},
      "children": [
        {
          "id": "0000000000000002",
          "name": "Cube",
          "draw": {
            "mesh": "mesh/x"
          }
        }
      ]
    },
    {
      "id": "0000000000000003",
      "name": "Shed",
      "group": {}
    }
  ]
}
`
PREFAB_SAVE_COMPACT :: `{"rocco_prefab":1,"nodes":[{"id":"0000000000000001","name":"House","group":{}},{"id":"0000000000000003","name":"Shed","group":{}}]}`

fake_group :: proc(id: u64, name: string) -> Prefab_File_Node {
	return {id = id, name = name, rot = {0, 0, 0, 1}, scale = 1, kind = Prefab_File_Group{}}
}

fake_cube :: proc(id: u64, name := "New") -> Prefab_File_Node {
	return {id = id, name = name, pos = {1, 0.5, 0}, rot = {0, 0, 0, 1}, scale = 1, kind = Prefab_File_Draw{mesh = "mesh/z", tint = 1, casts_shadow = true}}
}

expect_prefab_edits :: proc(t: ^testing.T, text: string, edits: []Prefab_Edit, want: string, loc := #caller_location) {
	got, err := prefab_save_text(text, edits)
	testing.expect_value(t, err, nil, loc)
	testing.expect_value(t, got, want, loc)
	asset, reason := prefab_file_parse(got)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, reason, "", loc)
}

// Each pair in swaps is the text that goes and the text that comes.
expect_prefab_edits_swap :: proc(t: ^testing.T, text: string, edits: []Prefab_Edit, swaps: ..[2]string, loc := #caller_location) {
	want := text
	for swap in swaps {
		testing.expect_value(t, strings.count(want, swap[0]), 1, loc)
		want, _ = strings.replace(want, swap[0], swap[1], 1, context.temp_allocator)
	}
	expect_prefab_edits(t, text, edits, want, loc)
}

PREFAB_SAVE_ROW :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "A", "group": {}, "children": [
    {"id": "0000000000000011", "name": "A1", "marker": {}},
    {"id": "0000000000000012", "name": "A2", "marker": {}},
    {"id": "0000000000000013", "name": "A3", "marker": {}}
  ]},
  {"id": "0000000000000002", "name": "B", "group": {}},
  {"id": "0000000000000003", "name": "C", "group": {}, "children": []},
  {"id": "0000000000000004", "name": "D", "draw": {"mesh": "mesh/x"}}
]}
`

@(test)
test_an_added_node_stands_at_its_place_in_the_style_of_the_file :: proc(t: ^testing.T) {
	NEW :: `{"id": "00000000000000ff", "name": "New", "pos": [1, 0.5, 0], "draw": {"mesh": "mesh/z"}}`
	A1 :: `    {"id": "0000000000000011", "name": "A1", "marker": {}},` + "\n"
	A2 :: `    {"id": "0000000000000012", "name": "A2", "marker": {}},` + "\n"
	A3 :: `    {"id": "0000000000000013", "name": "A3", "marker": {}}`
	LINE :: "    " + NEW
	D :: `  {"id": "0000000000000004", "name": "D", "draw": {"mesh": "mesh/x"}}`
	add :: proc(to: Prefab_Spot) -> []Prefab_Edit {
		edits := make([]Prefab_Edit, 1, context.temp_allocator)
		edits[0] = Prefab_Add{fake_cube(0xff), to}
		return edits
	}
	row := PREFAB_SAVE_ROW
	expect_prefab_edits_swap(t, row, add({parent = 1, place = Prefab_First{}}), {A1, LINE + ",\n" + A1})
	expect_prefab_edits_swap(t, row, add({parent = 1, place = Prefab_After(0x11)}), {A2, LINE + ",\n" + A2})
	expect_prefab_edits_swap(t, row, add({parent = 1, place = Prefab_After(0x13)}), {A3, A3 + ",\n" + LINE})
	expect_prefab_edits_swap(t, row, add({parent = 1}), {A3, A3 + ",\n" + LINE})
	// The node to follow is gone, or has another parent.
	expect_prefab_edits_swap(t, row, add({parent = 1, place = Prefab_After(0x99)}), {A3, A3 + ",\n" + LINE})
	expect_prefab_edits_swap(t, row, add({parent = 1, place = Prefab_After(2)}), {A3, A3 + ",\n" + LINE})
	// Two Groups with no child: one has no list, and one has an empty list.
	expect_prefab_edits_swap(t, row, add({parent = 2}), {`"B", "group": {}}`, `"B", "group": {}, "children": [` + "\n" + LINE + "\n  ]}"})
	expect_prefab_edits_swap(t, row, add({parent = 3}), {`"C", "group": {}, "children": []}`, `"C", "group": {}, "children": [` + "\n" + LINE + "\n  ]}"})
	expect_prefab_edits_swap(t, row, add({}), {D, D + ",\n  " + NEW})
	expect_prefab_edits_swap(t, row, add({place = Prefab_First{}}), {`  {"id": "0000000000000001"`, "  " + NEW + `,` + "\n" + `  {"id": "0000000000000001"`})
	expect_prefab_edits(t, `{"rocco_prefab": 1, "nodes": []}`, add({}), `{"rocco_prefab": 1, "nodes": [` + "\n  " + NEW + "\n]}")
}

@(test)
test_an_added_group_takes_its_children_from_the_edits_after_it :: proc(t: ^testing.T) {
	D :: `  {"id": "0000000000000004", "name": "D", "draw": {"mesh": "mesh/x"}}`
	expect_prefab_edits_swap(
		t,
		PREFAB_SAVE_ROW,
		{
			Prefab_Add{fake_group(0xa0, "House 2"), {}},
			Prefab_Add{fake_group(0xa1, "Roof"), {parent = 0xa0}},
			Prefab_Add{fake_cube(0xa2), {parent = 0xa1}},
			Prefab_Placement{id = 0xa0, name = "Inn", pos = [3]f32{0, 0, 9}},
			Prefab_Move{0x11, {parent = 0xa0}},
		},
		{`    {"id": "0000000000000011", "name": "A1", "marker": {}},` + "\n", ""},
		{D, D + `,
  {"id": "00000000000000a0", "name": "Inn", "pos": [0, 0, 9], "group": {}, "children": [
    {"id": "00000000000000a1", "name": "Roof", "group": {}, "children": [
      {"id": "00000000000000a2", "name": "New", "pos": [1, 0.5, 0], "draw": {"mesh": "mesh/z"}}
    ]},
    {"id": "0000000000000011", "name": "A1", "marker": {}}
  ]}`},
	)
}

@(test)
test_a_node_of_each_kind_reads_back_as_it_was_added :: proc(t: ^testing.T) {
	kinds := []Prefab_File_Kind {
		Prefab_File_Group{},
		Prefab_File_Marker{},
		Prefab_File_Instance{prefab = "prefab/yard"},
		Prefab_File_Scatter{scatter = "scatter/x", tint = {1, 0.5, 1}, glow = {0, 0, 2}, casts_shadow = false},
		Prefab_File_Scatter{scatter = "scatter/x", tint = 1, casts_shadow = true},
		Prefab_File_Draw{mesh = "mesh/x", tint = {0.1, 0.2, 0.3}, glow = {1, 2, 3}, casts_shadow = false},
		Prefab_File_Draw{mesh = "mesh/x", tint = 1, casts_shadow = true},
		Prefab_File_Light(Prefab_File_Ambient{color = {1, 2, 3}}),
		Prefab_File_Light(Prefab_File_Directional{dir = {0, -1, 0}, color = {1, 2, 3}, shadow = true}),
		Prefab_File_Light(Prefab_File_Point{color = {1, 2, 3}, range = 4}),
		Prefab_File_Collider(Prefab_File_Box{half = {1, 2, 3}}),
		Prefab_File_Collider(Prefab_File_Sphere{radius = 0.25}),
		Prefab_File_Collider(Prefab_File_Capsule{radius = 0.25, half_height = 2}),
		Prefab_File_Speaker{sound = "sound/x", gain = 0.5, pitch = 2, range = 9, repeat = .Once},
		Prefab_File_Speaker{sound = "sound/x", gain = 0.5, pitch = 2, range = 9, repeat = .Loop},
	}
	node := Prefab_File_Node {
		id = 0xfedcba9876543210,
		parent = -1,
		name = "The \"Inn\"\n",
		tags = {"a", "b \\"},
		properties = {
			{"bool", true},
			{"i64", i64(min(i64))},
			{"f32", f32(1e-7)},
			{"str", string("x\"y")},
			{"vec3", [3]f32{1, -2, 0.1}},
			{"rgba", [4]f32{1, 0, 0, 0.5}},
			{"asset", Prefab_Asset_Name("mesh/z")},
		},
		pos = {1, 2, 3},
		rot = {0, 1, 0, 0},
		scale = 1,
	}
	for text in ([]string{PREFAB_SAVE_ROW, PREFAB_SAVE_TALL, PREFAB_SAVE_COMPACT, PREFAB_SAVE_HOUSE}) {
		for kind in kinds {
			node.kind = kind
			node.scale = 2 if prefab_kind_has_scale(kind) else 1
			out, err := prefab_save_text(text, {Prefab_Add{node, {}}})
			testing.expect_value(t, err, nil)
			asset, reason := prefab_file_parse(out)
			defer prefab_asset_destroy(asset)
			testing.expect_value(t, reason, "")
			if len(asset.nodes) == 0 { continue }
			testing.expect_value(t, fmt.tprint(asset.nodes[len(asset.nodes) - 1]), fmt.tprint(node))
		}
	}
}

@(test)
test_a_delete_takes_the_node_its_children_and_one_comma :: proc(t: ^testing.T) {
	A1 :: `    {"id": "0000000000000011", "name": "A1", "marker": {}},` + "\n"
	A2 :: `    {"id": "0000000000000012", "name": "A2", "marker": {}},` + "\n"
	A3 :: `    {"id": "0000000000000013", "name": "A3", "marker": {}}`
	row := PREFAB_SAVE_ROW
	expect_prefab_edits_swap(t, row, {Prefab_Delete(0x11)}, {A1, ""})
	expect_prefab_edits_swap(t, row, {Prefab_Delete(0x12)}, {A2, ""})
	expect_prefab_edits_swap(t, row, {Prefab_Delete(0x13)}, {",\n" + A3, ""})
	expect_prefab_edits_swap(t, row, {Prefab_Delete(0x13), Prefab_Delete(0x11), Prefab_Delete(0x12)}, {"\n" + A1 + A2 + A3 + "\n  ", ""})
	expect_prefab_edits_swap(t, row, {Prefab_Delete(4)}, {`,` + "\n" + `  {"id": "0000000000000004", "name": "D", "draw": {"mesh": "mesh/x"}}`, ""})
	expect_prefab_edits_swap(t, row, {Prefab_Delete(1)}, {`  {"id": "0000000000000001", "name": "A", "group": {}, "children": [` + "\n" + A1 + A2 + A3 + "\n  ]},\n", ""})
	expect_prefab_edits(t, row, {Prefab_Delete(0x99), Prefab_Delete(0x99)}, row)
	expect_prefab_edits(t, PREFAB_SAVE_STREET, {Prefab_Delete(3)}, `{"rocco_prefab": 1, "nodes": []}`)
}

@(test)
test_a_move_keeps_the_text_of_the_node :: proc(t: ^testing.T) {
	A1 :: `    {"id": "0000000000000011", "name": "A1", "marker": {}},` + "\n"
	A2 :: `    {"id": "0000000000000012", "name": "A2", "marker": {}},` + "\n"
	A3 :: `    {"id": "0000000000000013", "name": "A3", "marker": {}}`
	D :: `  {"id": "0000000000000004", "name": "D", "draw": {"mesh": "mesh/x"}}`
	row := PREFAB_SAVE_ROW
	expect_prefab_edits_swap(t, row, {Prefab_Move{4, {parent = 1}}}, {",\n" + D, ""}, {A3, A3 + ",\n  " + D})
	expect_prefab_edits_swap(t, row, {Prefab_Move{0x13, {}}}, {",\n" + A3, ""}, {D, D + `,
  {"id": "0000000000000013", "name": "A3", "marker": {}}`})
	expect_prefab_edits_swap(t, row, {Prefab_Move{0x11, {parent = 1, place = Prefab_After(0x12)}}}, {A1 + A2, A2 + A1})
	// The lines of a Group's children move with it.
	expect_prefab_edits_swap(
		t,
		row,
		{Prefab_Move{1, {parent = 2}}, Prefab_Placement{id = 1, name = "Inn"}},
		{`  {"id": "0000000000000001", "name": "A", "group": {}, "children": [` + "\n" + A1 + A2 + A3 + "\n  ]},\n", ""},
		{`"B", "group": {}}`, `"B", "group": {}, "children": [
    {"id": "0000000000000001", "name": "Inn", "group": {}, "children": [
      {"id": "0000000000000011", "name": "A1", "marker": {}},
      {"id": "0000000000000012", "name": "A2", "marker": {}},
      {"id": "0000000000000013", "name": "A3", "marker": {}}
    ]}
  ]}`},
	)
	// There and back is no change.
	expect_prefab_edits(t, row, {Prefab_Move{0x12, {}}, Prefab_Move{0x12, {parent = 1, place = Prefab_After(0x11)}}}, row)
	expect_prefab_edits(t, row, {Prefab_Move{1, {parent = 3}}, Prefab_Move{1, {place = Prefab_First{}}}}, row)
}

@(test)
test_the_edits_keep_the_layout_of_a_file_with_a_line_for_each_value :: proc(t: ^testing.T) {
	expect_prefab_edits_swap(
		t,
		PREFAB_SAVE_TALL,
		{Prefab_Move{2, {parent = 3}}, Prefab_Add{fake_cube(0xff), {parent = 1}}},
		{`          "id": "0000000000000002",
          "name": "Cube",
          "draw": {
            "mesh": "mesh/x"
          }
`, `          "id": "00000000000000ff",
          "name": "New",
          "pos": [
            1,
            0.5,
            0
          ],
          "draw": {
            "mesh": "mesh/z"
          }
`},
		{`"name": "Shed",
      "group": {}
`, `"name": "Shed",
      "group": {},
      "children": [
        {
          "id": "0000000000000002",
          "name": "Cube",
          "draw": {
            "mesh": "mesh/x"
          }
        }
      ]
`},
	)
	crlf, _ := strings.replace_all(PREFAB_SAVE_ROW, "\n", "\r\n", context.temp_allocator)
	out, err := prefab_save_text(crlf, {Prefab_Add{fake_cube(0xff), {parent = 2}}, Prefab_Move{1, {parent = 3}}})
	testing.expect_value(t, err, nil)
	testing.expect_value(t, strings.count(out, "\n"), strings.count(out, "\r\n"))
}

@(test)
test_the_edits_keep_a_compact_file_on_one_line :: proc(t: ^testing.T) {
	expect_prefab_edits(
		t,
		PREFAB_SAVE_COMPACT,
		{Prefab_Add{fake_cube(0xff), {parent = 1}}, Prefab_Add{fake_cube(0xfe), {place = Prefab_After(1)}}, Prefab_Placement{id = 3, pos = [3]f32{1, 2, 3}}},
		`{"rocco_prefab":1,"nodes":[{"id":"0000000000000001","name":"House","group":{},"children":[{"id":"00000000000000ff","name":"New","pos":[1,0.5,0],"draw":{"mesh":"mesh/z"}}]},{"id":"00000000000000fe","name":"New","pos":[1,0.5,0],"draw":{"mesh":"mesh/z"}},{"id":"0000000000000003","name":"Shed","pos":[1,2,3],"group":{}}]}`,
	)
}

@(test)
test_the_edits_run_in_list_order :: proc(t: ^testing.T) {
	row := PREFAB_SAVE_ROW
	A1 :: `    {"id": "0000000000000011", "name": "A1", "marker": {}},` + "\n"
	// An id is free again after its delete, as an undo of a delete needs.
	expect_prefab_edits_swap(
		t,
		row,
		{Prefab_Delete(0x11), Prefab_Add{fake_cube(0x11), {parent = 1, place = Prefab_First{}}}},
		{A1, `    {"id": "0000000000000011", "name": "New", "pos": [1, 0.5, 0], "draw": {"mesh": "mesh/z"}},` + "\n"},
	)
	// A node that left the Group stays, and one that came goes with it.
	expect_prefab_edits(t, PREFAB_SAVE_COMPACT, {Prefab_Move{3, {parent = 1}}, Prefab_Delete(1)}, `{"rocco_prefab":1,"nodes":[]}`)
	cases := []struct {
		edits: []Prefab_Edit,
		want:  Prefab_Save_Error,
	} {
		{{Prefab_Delete(1), Prefab_Placement{id = 0x11}}, Prefab_Save_Unknown_Node(0x11)},
		{{Prefab_Add{fake_cube(0xff), {parent = 0xa0}}, Prefab_Add{fake_group(0xa0, "G"), {}}}, Prefab_Save_Unknown_Parent{0xff, 0xa0}},
		{{Prefab_Add{fake_cube(0xff), {}}, Prefab_Add{fake_cube(0xff), {}}}, Prefab_Save_Duplicate_Id(0xff)},
	}
	for c in cases {
		text, err := prefab_save_text(row, c.edits)
		testing.expect_value(t, err, c.want)
		testing.expect_value(t, text, "")
	}
}

@(test)
test_an_edit_that_cannot_be_done_names_its_node :: proc(t: ^testing.T) {
	infinite := fake_cube(0xff)
	infinite.properties = {{"heat", f32(1e38) * 10}}
	bad := fake_cube(0xff)
	bad.kind = Prefab_File_Draw{mesh = "sound/x", tint = 1}
	cases := []struct {
		edit: Prefab_Edit,
		want: Prefab_Save_Error,
	} {
		{Prefab_Add{fake_cube(0xff), {parent = 9}}, Prefab_Save_Unknown_Parent{0xff, 9}},
		{Prefab_Move{4, {parent = 9}}, Prefab_Save_Unknown_Parent{4, 9}},
		{Prefab_Add{fake_cube(0x11), {}}, Prefab_Save_Duplicate_Id(0x11)},
		{Prefab_Add{fake_cube(0xff), {parent = 4}}, Prefab_Save_Not_Group{0xff, 4}},
		{Prefab_Move{1, {parent = 0x11}}, Prefab_Save_Not_Group{1, 0x11}},
		{Prefab_Move{1, {parent = 1}}, Prefab_Save_Into_Itself{1, 1}},
		{Prefab_Move{9, {}}, Prefab_Save_Unknown_Node(9)},
		{Prefab_Add{infinite, {}}, Prefab_Save_Not_Finite(0xff)},
	}
	for c in cases {
		text, err := prefab_save_text(PREFAB_SAVE_ROW, {c.edit})
		testing.expect_value(t, err, c.want)
		testing.expect_value(t, text, "")
	}
	// A Group that is two levels down.
	text, err := prefab_save_text(PREFAB_SAVE_ROW, {Prefab_Move{2, {parent = 1}}, Prefab_Move{3, {parent = 2}}, Prefab_Move{1, {parent = 3}}})
	testing.expect_value(t, err, Prefab_Save_Into_Itself{1, 3})
	testing.expect_value(t, text, "")
}

@(test)
test_a_rename_reaches_the_file_and_the_next_loaded :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)

	name := "A \"long\" name that does not fit in a small Roc string"
	fake_step_with(&s, fake_save_fields("prefab/yard", {{id = 1, name = {tag = .Set, payload = {set = roc_str_from_slice(name)}}}}))
	want, _ := strings.replace(PREFAB_SAVE_YARD, `"House"`, `"A \"long\" name that does not fit in a small Roc string"`, 1, context.temp_allocator)
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), want)
	testing.expect_value(t, g_fake.loaded_prefabs[0][0].name, name)
}

@(test)
test_the_fields_of_each_kind_and_a_property_reach_the_file :: proc(t: ^testing.T) {
	TEXT :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "Cube", "draw": {"mesh": "primitive/cube", "tint": [1, 1, 1], "casts_shadow": true}},
  {"id": "0000000000000002", "name": "Lamp", "light": {"point": {"color": [1, 1, 1], "range": 2}}},
  {"id": "0000000000000003", "name": "Wall", "collider": {"box": [1, 1, 1]}},
  {"id": "0000000000000004", "name": "Post", "collider": {"capsule": {"radius": 1, "half_height": 1}}},
  {"id": "0000000000000005", "name": "Creak", "speaker": {"sound": "sound/a", "gain": 1, "pitch": 1, "range": 2, "repeat": "loop"}},
  {"id": "0000000000000006", "name": "House", "properties": [{"name": "group", "i64": 10}], "group": {}}
]}`
	WANT :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "Cube", "draw": {"mesh": "primitive/cube", "tint": [0.25, 0.5, 0.75], "casts_shadow": false}},
  {"id": "0000000000000002", "name": "Lamp", "light": {"point": {"color": [4, 5, 6], "range": 7}}},
  {"id": "0000000000000003", "name": "Wall", "collider": {"box": [2, 3, 4]}},
  {"id": "0000000000000004", "name": "Post", "collider": {"capsule": {"radius": 0.5, "half_height": 3}}},
  {"id": "0000000000000005", "name": "Creak", "speaker": {"sound": "sound/b", "gain": 0.5, "pitch": 1, "range": 2, "repeat": "loop"}},
  {"id": "0000000000000006", "name": "House", "properties": [{"name": "group", "i64": 20}], "group": {}}
]}`
	files := make(map[string]string, context.temp_allocator)
	files["prefabs/yard.json"] = TEXT
	dir := prefab_test_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)

	list :: proc(fields: ..Save_Prefab_Field) -> Roc_List(Save_Prefab_Field) {
		return roc_list_from_slice(fields)
	}
	fake_step_with(
		&s,
		fake_save_fields(
			"prefab/yard",
			{
				{id = 1, fields = list({tag = .Tint, payload = {tint = {r = 0.25, g = 0.5, b = 0.75}}}, {tag = .CastsShadow})},
				{id = 2, fields = list({tag = .Color, payload = {color = {r = 4, g = 5, b = 6}}}, {tag = .Range, payload = {range = 7}})},
				{id = 3, fields = list({tag = .HalfSize, payload = {half_size = {x = 2, y = 3, z = 4}}})},
				{id = 4, fields = list({tag = .Radius, payload = {radius = 0.5}}, {tag = .HalfHeight, payload = {half_height = 3}})},
				{id = 5, fields = list({tag = .Sound, payload = {sound = roc_str_from_slice("sound/b")}}, {tag = .Gain, payload = {gain = 0.5}})},
				{id = 6, properties = roc_list_from_slice([]Prefab_Property_Entry{{name = roc_str_from_slice("group"), value = {tag = .I64, payload = {i64 = 20}}}})},
			},
		),
	)
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), WANT)
}

@(test)
test_a_save_writes_the_file_and_calls_loaded_again_with_the_same_id :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/street"), fake_load("b", "mesh/z")})
	defer fake_seam_shutdown(&s)
	before := g_fake.loaded_order_len
	street, _ := prefab_table_find(&g_fake.packs.prefabs, "prefab/street")
	yard, _ := prefab_table_find(&g_fake.packs.prefabs, "prefab/yard")
	mesh, _ := mesh_table_find(&g_fake.meshes, "mesh/x")

	lines := fake_step_with(&s, fake_save("prefab/yard"))
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), PREFAB_SAVE_YARD_SAVED)
	testing.expect(t, !os.exists(fmt.tprintf("%v/prefabs/yard.json.1.tmp", dir)))
	testing.expect_value(t, g_fake.loaded_order_len, before + 1)
	testing.expect_value(t, g_fake.loaded_pack, "a")
	testing.expect_value(t, len(lines), 3)
	if len(lines) != 3 { return }
	testing.expect_value(t, lines[0], Manifest_Line{"prefab/street", street})
	testing.expect_value(t, lines[1], Manifest_Line{"prefab/yard", yard})
	testing.expect_value(t, lines[2], Manifest_Line{"mesh/x", mesh})
	house := g_fake.loaded_prefabs[1][0]
	testing.expect_value(t, house.pos, Vec3{x = 5})
	testing.expect_value(t, house.scale, Vec3{2, 2, 2})

	// Unloading the Pack leaves nothing behind.
	fake_step_with(&s)
	testing.expect_value(t, len(g_fake.saves), 1)
	testing.expect_value(t, g_fake.saves[0], Fake_Save{prefab = "prefab/yard"})
	fake_step_with(&s, fake_unload("a"))
	testing.expect_value(t, len(g_fake.saves), 0)
	testing.expect(t, !prefab_test_live(yard) && !prefab_test_live(street))
	_, live := mesh_lookup(&g_fake.meshes, mesh)
	testing.expect(t, !live)
}

@(test)
test_a_save_moves_the_nodes_of_every_placement_in_the_same_step :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/street")})
	defer fake_seam_shutdown(&s)
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	buffers: Prefab_Buffers
	prefab_buffers_init(&buffers, context.allocator)
	defer prefab_buffers_destroy(&buffers)
	street, _ := prefab_table_find(&g_fake.packs.prefabs, "prefab/street")
	cube :: proc(street: u32, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> Draw {
		nodes := [1]Node{{tag = .Prefab, payload = {prefab = {id = 7, prefab = street, rot = {w = 1}, scale = {1, 1, 1}}}}}
		out := prefab_expand({elements = raw_data(nodes[:]), length = 1}, &g_fake.packs, cache, buffers)
		return out.elements[0].payload.group._1.elements[0].payload.draw
	}
	testing.expect_value(t, cube(street, &cache, &buffers).pos, Vec3{x = 1})

	g_fake.next_commands = {fake_save("prefab/yard")}
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, cube(street, &cache, &buffers).pos, Vec3{x = 7})
	testing.expect_value(t, cube(street, &cache, &buffers).scale, Vec3{2, 2, 2})
}

@(test)
test_a_save_loads_an_asset_that_another_author_added_to_the_file :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)

	edited, _ := strings.replace_all(PREFAB_SAVE_YARD, "mesh/x", "mesh/z", context.temp_allocator)
	testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/prefabs/yard.json", dir), edited), nil)
	lines := fake_step_with(&s, fake_save("prefab/yard"))
	testing.expect_value(t, len(lines), 2)
	if len(lines) != 2 { return }
	testing.expect_value(t, lines[1].name, "mesh/z")
	testing.expect(t, !fake_draws_fallback(lines[1].id))
	_, old := mesh_table_find(&g_fake.meshes, "mesh/x")
	testing.expect(t, !old)
}

// An app that lost a node asks for the tree on disk this way.
@(test)
test_a_save_with_no_edits_reads_the_file_again :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)

	edited, _ := strings.replace_all(PREFAB_SAVE_YARD, "0000000000000001", "0000000000000009", context.temp_allocator)
	testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/prefabs/yard.json", dir), edited), nil)
	fake_step_with(&s, fake_save_fields("prefab/yard", {}))
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), edited)
	testing.expect_value(t, g_fake.loaded_prefabs[0][0].path[0], 9)
	fake_step_with(&s)
	testing.expect_value(t, len(g_fake.saves), 1)
	testing.expect_value(t, g_fake.saves[0], Fake_Save{prefab = "prefab/yard"})
}

@(test)
test_an_unload_after_a_save_cancels_the_second_loaded :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)
	yard := g_fake.loaded_manifest[0].id
	loadeds := g_fake.loadeds

	fake_step_with(&s, fake_save("prefab/yard"), fake_save("prefab/yard", x = 6), fake_unload("a"))
	testing.expect_value(t, g_fake.loadeds, loadeds)
	testing.expect(t, !prefab_test_live(yard))
	fake_step_with(&s)
	testing.expect_value(t, len(g_fake.saves), 2)
}

@(test)
test_a_save_that_fails_reports_why_and_leaves_the_file_and_the_pack :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard", "prefab/world")})
	defer fake_seam_shutdown(&s)
	loadeds := g_fake.loadeds
	zero: f32
	path := fmt.tprintf("%v/prefabs/yard.json", dir)

	fake_step_with(
		&s,
		fake_save("prefab/yard", node = 9),
		fake_save("prefab/yard", x = zero / zero),
		fake_save("prefab/street"),
		fake_save("prefab/../prefabs/yard"),
		fake_save("prefab/world"),
	)
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), PREFAB_SAVE_YARD)
	testing.expect_value(t, prefab_save_file(dir, "street.json"), PREFAB_SAVE_STREET)
	testing.expect_value(t, prefab_save_file(dir, "world.json"), PREFAB_SAVE_WORLD)

	replace_test_block(t, path)
	fake_step_with(&s, fake_save("prefab/yard"))
	want := []Fake_Save {
		{prefab = "prefab/yard", failed = .UnknownNode, node = 9},
		{prefab = "prefab/yard", failed = .NotFinite, node = 1},
		{prefab = "prefab/street", failed = .NotLoaded},
		{prefab = "prefab/../prefabs/yard", failed = .NotLoaded},
		{prefab = "prefab/world", failed = .NotSupported, reason = "prefab/world is a World"},
	}
	testing.expect_value(t, len(g_fake.saves), len(want))
	for save, i in g_fake.saves {
		testing.expect_value(t, save, want[i])
	}
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), PREFAB_SAVE_YARD)

	testing.expect_value(t, os.write_entire_file(path, "{"), nil)
	fake_step_with(&s, fake_save("prefab/yard"))
	testing.expect_value(t, len(g_fake.saves), 1)
	testing.expect_value(t, g_fake.saves[0].failed, Prefab_Save_Failure_Tag.WriteFailed)
	testing.expect(t, strings.contains(g_fake.saves[0].reason, "yard.json"))
	fake_step_with(&s)
	testing.expect_value(t, g_fake.saves[0].failed, Prefab_Save_Failure_Tag.BadPrefab)
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), "{")
	testing.expect_value(t, g_fake.loadeds, loadeds)
}

fake_add :: proc(node: Save_Prefab_Node, under: u64 = 0) -> Save_Prefab_Edit {
	parent := Save_Prefab_Parent{tag = .TopLevel}
	if under != 0 { parent = {tag = .Under, payload = {under = under}} }
	node := node
	node.rot.w = 1
	node.scale = {1, 1, 1}
	return {tag = .AddNode, payload = {add_node = {node = node, parent = parent, place = {tag = .Last}}}}
}

fake_draw_kind :: proc(mesh: string) -> Prefab_Kind {
	return {tag = .Draw, payload = {draw = {mesh = roc_str_from_slice(mesh), tint = {1, 1, 1}, casts_shadow = true}}}
}

fake_prefab_kind :: proc(prefab: string) -> Prefab_Kind {
	return {tag = .Prefab, payload = {prefab = roc_str_from_slice(prefab)}}
}

@(test)
test_a_save_of_new_nodes_loads_their_assets_and_drops_those_that_nothing_names :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)
	yard := g_fake.loaded_manifest[0].id

	lines := fake_step_with(
		&s,
		fake_save_edits(
			"prefab/yard",
			{
				{tag = .DeleteNode, payload = {delete_node = 2}},
				fake_add({id = 0xa0, name = roc_str_from_slice("Barrel"), pos = {x = 4}, kind = fake_draw_kind("mesh/z")}, under = 1),
			},
		),
	)
	testing.expect_value(
		t,
		prefab_save_file(dir, "yard.json"),
		`{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "House", "group": {}, "children": [
    {"id": "00000000000000a0", "name": "Barrel", "pos": [4, 0, 0], "draw": {"mesh": "mesh/z"}}
  ]}
]}`,
	)
	testing.expect_value(t, len(lines), 2)
	if len(lines) != 2 { return }
	testing.expect_value(t, lines[0], Manifest_Line{"prefab/yard", yard})
	testing.expect_value(t, lines[1].name, "mesh/z")
	testing.expect(t, !fake_draws_fallback(lines[1].id))
	_, old := mesh_table_find(&g_fake.meshes, "mesh/x")
	testing.expect(t, !old)
	barrel := g_fake.loaded_prefabs[0][1]
	testing.expect_value(t, barrel.name, "Barrel")
	testing.expect_value(t, len(barrel.path), 2)
	fake_step_with(&s)
	testing.expect_value(t, g_fake.saves[0], Fake_Save{prefab = "prefab/yard"})

	// The same nodes as an undo sends them, and then the move to the top level.
	lines = fake_step_with(
		&s,
		fake_save_edits(
			"prefab/yard",
			{
				{tag = .DeleteNode, payload = {delete_node = 0xa0}},
				fake_add({id = 2, name = roc_str_from_slice("Cube"), pos = {x = 1}, kind = fake_draw_kind("mesh/x")}, under = 1),
				{tag = .MoveNode, payload = {move_node = {id = 2, parent = {tag = .TopLevel}, place = {tag = .First}}}},
				{tag = .MoveNode, payload = {move_node = {id = 2, parent = {tag = .Under, payload = {under = 1}}, place = {tag = .After, payload = {after = 7}}}}},
			},
		),
	)
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), PREFAB_SAVE_YARD)
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, lines[1].name, "mesh/x")
	_, old = mesh_table_find(&g_fake.meshes, "mesh/z")
	testing.expect(t, !old)
}

@(test)
test_a_save_of_a_nested_prefab_loads_its_closure :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/prefabs/lot.json", dir), `{"rocco_prefab": 1, "nodes": []}`), nil)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/lot")})
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_save_edits("prefab/lot", {fake_add({id = 5, name = roc_str_from_slice("Street"), kind = fake_prefab_kind("prefab/street")})}))
	want := [?]string{"prefab/lot", "prefab/street", "prefab/yard", "mesh/x"}
	testing.expect_value(t, len(lines), len(want))
	for line, i in lines {
		testing.expect_value(t, line.name, want[i])
		testing.expect(t, line.id != 0)
	}
	lines = fake_step_with(&s, fake_save_edits("prefab/lot", {{tag = .DeleteNode, payload = {delete_node = 5}}}))
	testing.expect_value(t, len(lines), 1)
	_, street := prefab_table_find(&g_fake.packs.prefabs, "prefab/street")
	_, mesh := mesh_table_find(&g_fake.meshes, "mesh/x")
	testing.expect(t, !street && !mesh)
}

@(test)
test_a_failed_edit_names_its_node_and_changes_no_file :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard")})
	defer fake_seam_shutdown(&s)
	loadeds := g_fake.loadeds
	under :: proc(id: u64) -> Save_Prefab_Parent {
		return {tag = .Under, payload = {under = id}}
	}
	last := Save_Prefab_Place{tag = .Last}
	// Each save has a good edit first, which must not reach the file.
	save :: proc(edit: Save_Prefab_Edit) -> Command {
		return fake_save_edits("prefab/yard", {fake_add({id = 0xa0, name = roc_str_from_slice("Good"), kind = {tag = .Marker}}), edit})
	}

	fake_step_with(
		&s,
		save(fake_add({id = 0xa1, kind = {tag = .Marker}}, under = 9)),
		save({tag = .MoveNode, payload = {move_node = {id = 2, parent = under(9), place = last}}}),
		save(fake_add({id = 2, kind = {tag = .Marker}})),
		save(fake_add({id = 0xa1, kind = {tag = .Marker}}, under = 2)),
		save({tag = .MoveNode, payload = {move_node = {id = 1, parent = under(1), place = last}}}),
		save(fake_add({id = 0xa1, kind = fake_prefab_kind("prefab/yard")})),
		// Only the file of the street says that it places the yard. No Pack holds it.
		save(fake_add({id = 0xa1, kind = fake_prefab_kind("prefab/street")})),
		save(fake_add({id = 0xa1, kind = fake_draw_kind("sound/x")})),
	)
	testing.expect_value(t, prefab_save_file(dir, "yard.json"), PREFAB_SAVE_YARD)
	testing.expect_value(t, g_fake.loadeds, loadeds)
	fake_step_with(&s)
	want := []Fake_Save {
		{failed = .UnknownParent, node = 0xa1, parent = 9},
		{failed = .UnknownParent, node = 2, parent = 9},
		{failed = .DuplicateId, node = 2},
		{failed = .NotGroup, node = 0xa1, parent = 2},
		{failed = .IntoItself, node = 1, parent = 1},
		{failed = .ContainsItself, node = 0xa1, reason = "prefab/yard"},
		{failed = .ContainsItself, node = 0xa1, reason = "prefab/street"},
	}
	testing.expect_value(t, len(g_fake.saves), len(want) + 1)
	for save, i in want {
		save := save
		save.prefab = "prefab/yard"
		testing.expect_value(t, g_fake.saves[i], save)
	}
	bad := g_fake.saves[len(want)]
	testing.expect_value(t, bad.failed, Prefab_Save_Failure_Tag.BadPrefab)
	testing.expect(t, strings.contains(bad.reason, "is not a mesh"))
}

// Someone else made a cycle in another file. It must not stop a save of this one.
@(test)
test_a_save_of_a_prefab_in_a_cycle_that_it_does_not_add_works :: proc(t: ^testing.T) {
	dir := prefab_save_dir(t)
	defer os.remove_all(dir)
	loop :: `{"rocco_prefab": 1, "nodes": [{"id": "0000000000000001", "name": "Loop", "prefab": "prefab/loop"}]}`
	testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/prefabs/loop.json", dir), loop), nil)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("a", "prefab/yard", "prefab/loop")})
	defer fake_seam_shutdown(&s)
	fake_step_with(
		&s,
		fake_save_edits("prefab/yard", {fake_add({id = 5, name = roc_str_from_slice("L"), kind = fake_prefab_kind("prefab/loop")})}),
		fake_save_edits("prefab/loop", {fake_add({id = 5, name = roc_str_from_slice("M"), kind = {tag = .Marker}})}),
	)
	fake_step_with(&s)
	testing.expect_value(t, len(g_fake.saves), 2)
	for save in g_fake.saves {
		testing.expect_value(t, save.failed, nil)
	}
}
