#+test
package engine

import "core:fmt"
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
		edits[i] = {set_fields = f}
	}
	command := Command{tag = .SavePrefab}
	command.payload.save_prefab = {prefab = roc_str_from_slice(prefab), edits = roc_list_from_slice(edits)}
	return command
}

// Sets every field.
fake_placement :: proc(id: u64, pos: [3]f32 = 0, rot: [4]f32 = {0, 0, 0, 1}, scale: [3]f32 = 1) -> Prefab_Placement {
	return {id = id, pos = pos, rot = rot, scale = scale}
}

expect_prefab_save_text :: proc(t: ^testing.T, placements: []Prefab_Placement, want: string, loc := #caller_location) {
	got, err := prefab_save_text(PREFAB_SAVE_HOUSE, placements)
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

	got, err := prefab_save_text(text, placements[:])
	testing.expect_value(t, err, nil)
	testing.expect_value(t, got, want)
	asset, reason := prefab_file_parse(got)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, reason, "")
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
	testing.expect_value(t, Prefab_Placement{id = got.id, pos = got.pos, rot = got.rot, scale = got.scale}, want)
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
