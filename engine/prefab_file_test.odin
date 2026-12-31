#+test
package engine

import "core:strings"
import "core:testing"

PREFAB_FILE_EACH_KIND :: `{
  "rocco_prefab": 1,
  "nodes": [
    { "id": "8c1f2a9e44d0b7a3", "name": "Well", "tags": ["well", "water"],
      "properties": [
        { "name": "open", "bool": true }, { "name": "count", "i64": -9007199254740993 },
        { "name": "depth", "f32": 2.5 }, { "name": "label", "str": "old well" },
        { "name": "offset", "vec3": [1, 2, 3] }, { "name": "paint", "rgba": [0.1, 0.2, 0.3, 0.4] },
        { "name": "ground", "asset": "heightfield/world" }
      ],
      "pos": [1, 2, 3], "rot": [0, 0.6, 0, 0.8], "scale": [2, 3, 4],
      "draw": { "mesh": "mesh/prop_well", "tint": [0.5, 0.6, 0.7], "glow": [0.1, 0, 0.2], "casts_shadow": false } },
    { "id": "000000000000000A", "name": "Yard", "pos": [5, 0, 0], "group": {} },
    { "id": "0000000000000001", "name": "Sky", "light": { "ambient": [0.2, 0.3, 0.4] } },
    { "id": "0000000000000002", "name": "Sun", "light": { "directional": { "dir": [0, -1, 0], "color": [3, 2, 1], "shadow": true } } },
    { "id": "0000000000000003", "name": "Lamp", "light": { "point": { "color": [2, 1, 0.5], "range": 6 } } },
    { "id": "0000000000000004", "name": "Wall", "collider": { "box": [1, 2, 0.25] } },
    { "id": "0000000000000005", "name": "Ball", "collider": { "sphere": 0.75 } },
    { "id": "0000000000000006", "name": "Post", "collider": { "capsule": { "radius": 0.5, "half_height": 1.5 } } },
    { "id": "0000000000000007", "name": "Hum", "speaker": { "sound": "sound/hum", "gain": 0.5, "pitch": 1.25, "range": 8, "repeat": "loop" } },
    { "id": "0000000000000008", "name": "Chime", "speaker": { "sound": "sound/chime", "gain": 1, "pitch": 1, "range": 4, "repeat": "once" } },
    { "id": "0000000000000009", "name": "Tree 3", "prefab": "prefab/tree", "scale": [1, 1.4, 1] },
    { "id": "ffffffffffffffff", "name": "Jar spot", "tags": ["jar"], "marker": {} }
  ]
}`

PREFAB_FILE_TREE :: `{
  "rocco_prefab": 1,
  "nodes": [
    { "id": "0000000000000001", "name": "Yard", "group": {}, "children": [
      { "id": "0000000000000002", "name": "Fence", "group": {}, "children": [
        { "id": "0000000000000003", "name": "Post", "draw": { "mesh": "mesh/post" } }
      ] },
      { "id": "0000000000000004", "name": "Gate", "marker": {} }
    ] },
    { "id": "0000000000000005", "name": "Well", "prefab": "prefab/well" }
  ]
}`

@(test)
test_prefab_file_reads_each_kind :: proc(t: ^testing.T) {
	asset, err := prefab_file_parse(PREFAB_FILE_EACH_KIND)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, err, "")
	if !testing.expect_value(t, len(asset.nodes), 12) { return }

	well := asset.nodes[0]
	testing.expect_value(t, well.id, 0x8c1f2a9e44d0b7a3)
	testing.expect_value(t, well.parent, -1)
	testing.expect_value(t, well.name, "Well")
	if testing.expect_value(t, len(well.tags), 2) {
		testing.expect_value(t, well.tags[0], "well")
		testing.expect_value(t, well.tags[1], "water")
	}
	testing.expect_value(t, well.pos, [3]f32{1, 2, 3})
	testing.expect_value(t, well.rot, [4]f32{0, 0.6, 0, 0.8})
	testing.expect_value(t, well.scale, [3]f32{2, 3, 4})
	want_properties := []Prefab_Property {
		{"open", true},
		{"count", i64(-9007199254740993)},
		{"depth", f32(2.5)},
		{"label", string("old well")},
		{"offset", [3]f32{1, 2, 3}},
		{"paint", [4]f32{0.1, 0.2, 0.3, 0.4}},
		{"ground", Prefab_Asset_Name("heightfield/world")},
	}
	if testing.expect_value(t, len(well.properties), len(want_properties)) {
		for want, i in want_properties {
			testing.expect_value(t, well.properties[i].name, want.name)
			testing.expect_value(t, well.properties[i].value, want.value)
		}
	}
	testing.expect_value(t, well.kind, Prefab_File_Kind(Prefab_File_Draw{mesh = "mesh/prop_well", tint = {0.5, 0.6, 0.7}, glow = {0.1, 0, 0.2}, casts_shadow = false}))

	yard := asset.nodes[1]
	testing.expect_value(t, yard.id, 0xa)
	testing.expect_value(t, yard.pos, [3]f32{5, 0, 0})
	testing.expect_value(t, yard.kind, Prefab_File_Kind(Prefab_File_Group{}))

	want_kinds := []Prefab_File_Kind {
		Prefab_File_Light(Prefab_File_Ambient{color = {0.2, 0.3, 0.4}}),
		Prefab_File_Light(Prefab_File_Directional{dir = {0, -1, 0}, color = {3, 2, 1}, shadow = true}),
		Prefab_File_Light(Prefab_File_Point{color = {2, 1, 0.5}, range = 6}),
		Prefab_File_Collider(Prefab_File_Box{half = {1, 2, 0.25}}),
		Prefab_File_Collider(Prefab_File_Sphere{radius = 0.75}),
		Prefab_File_Collider(Prefab_File_Capsule{radius = 0.5, half_height = 1.5}),
		Prefab_File_Speaker{sound = "sound/hum", gain = 0.5, pitch = 1.25, range = 8, repeat = .Loop},
		Prefab_File_Speaker{sound = "sound/chime", gain = 1, pitch = 1, range = 4, repeat = .Once},
		Prefab_File_Instance{prefab = "prefab/tree"},
		Prefab_File_Marker{},
	}
	for want, i in want_kinds {
		node := asset.nodes[i + 2]
		testing.expect_value(t, node.id, u64(i + 1) if i < 9 else max(u64))
		testing.expect_value(t, node.parent, -1)
		testing.expect_value(t, node.kind, want)
	}
	testing.expect_value(t, asset.nodes[10].name, "Tree 3")
	testing.expect_value(t, asset.nodes[10].scale, [3]f32{1, 1.4, 1})
	testing.expect_value(t, asset.nodes[11].name, "Jar spot")
	if testing.expect_value(t, len(asset.nodes[11].tags), 1) {
		testing.expect_value(t, asset.nodes[11].tags[0], "jar")
	}
}

@(test)
test_prefab_file_defaults :: proc(t: ^testing.T) {
	asset, err := prefab_file_parse(`{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "Rock", "draw": { "mesh": "mesh/rock" } },
		{ "id": "0000000000000002", "name": "Spot", "marker": {} } ] }`)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, err, "")
	if !testing.expect_value(t, len(asset.nodes), 2) { return }
	for node in asset.nodes {
		testing.expect_value(t, len(node.tags), 0)
		testing.expect_value(t, len(node.properties), 0)
		testing.expect_value(t, node.pos, [3]f32{0, 0, 0})
		testing.expect_value(t, node.rot, [4]f32{0, 0, 0, 1})
		testing.expect_value(t, node.scale, [3]f32{1, 1, 1})
	}
	testing.expect_value(t, asset.nodes[0].kind, Prefab_File_Kind(Prefab_File_Draw{mesh = "mesh/rock", tint = {1, 1, 1}, glow = {0, 0, 0}, casts_shadow = true}))
}

@(test)
test_prefab_file_keeps_preorder_and_parents :: proc(t: ^testing.T) {
	asset, err := prefab_file_parse(PREFAB_FILE_TREE)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, err, "")
	want := []struct {
		name:   string,
		id:     u64,
		parent: i32,
	}{{"Yard", 1, -1}, {"Fence", 2, 0}, {"Post", 3, 1}, {"Gate", 4, 0}, {"Well", 5, -1}}
	if !testing.expect_value(t, len(asset.nodes), len(want)) { return }
	for w, i in want {
		testing.expect_value(t, asset.nodes[i].name, w.name)
		testing.expect_value(t, asset.nodes[i].id, w.id)
		testing.expect_value(t, asset.nodes[i].parent, w.parent)
	}
}

@(test)
test_prefab_file_rejects_two_kinds :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "Odd", "draw": { "mesh": "mesh/rock" }, "marker": {} } ] }`, "Odd")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "None" } ] }`, "None")
}

@(test)
test_prefab_file_rejects_a_duplicate_id :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "Yard", "group": {}, "children": [
			{ "id": "0000000000000001", "name": "Twin", "marker": {} } ] } ] }`, "0000000000000001")
}

@(test)
test_prefab_file_rejects_scale_on_a_light :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "Lamp", "scale": [2, 2, 2], "light": { "point": { "color": [1, 1, 1], "range": 4 } } } ] }`, "scale")
}

@(test)
test_prefab_file_rejects_a_bad_id :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for id in ([]string{`"8c1f2a9e44d0b7a"`, `"8c1f2a9e44d0b7a31"`, `"8c1f2a9e44d0b7ag"`, `"+c1f2a9e44d0b7a3"`, `12`, `""`}) {
		text := strings.concatenate({`{ "rocco_prefab": 1, "nodes": [ { "id": `, id, `, "name": "Bad", "marker": {} } ] }`}, context.temp_allocator)
		expect_prefab_file_error(t, text, "id")
	}
}

@(test)
test_prefab_file_rejects_an_asset_of_another_kind :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	rejects :: proc(t: ^testing.T, kind, field, name: string, loc := #caller_location) {
		text := strings.concatenate({`{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Odd", `, kind, ` } ] }`}, context.temp_allocator)
		for mention in ([]string{`node "Odd"`, field, name}) {
			expect_prefab_file_error(t, text, mention, loc)
		}
	}
	rejects(t, `"draw": { "mesh": "sound/hum" }`, "draw.mesh", "sound/hum")
	rejects(t, `"draw": { "mesh": "scatter/grass" }`, "draw.mesh", "scatter/grass")
	rejects(t, `"speaker": { "sound": "mesh/rock", "gain": 1, "pitch": 1, "range": 8, "repeat": "loop" }`, "speaker.sound", "mesh/rock")
	rejects(t, `"prefab": "mesh/tree"`, "prefab", "mesh/tree")
}

@(test)
test_prefab_file_draws_each_kind_of_mesh :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for name in ([]string{"mesh/rock", "primitive/cube", "lod/tree"}) {
		text := strings.concatenate({`{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Rock", "draw": { "mesh": "`, name, `" } } ] }`}, context.temp_allocator)
		asset, err := prefab_file_parse(text)
		defer prefab_asset_destroy(asset)
		testing.expect_value(t, err, "")
	}
}

@(test)
test_prefab_file_rejects_other_errors :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_prefab_file_error(t, `{ "rocco_prefab": 2, "nodes": [] }`, "rocco_prefab")
	expect_prefab_file_error(t, `{ "nodes": [] }`, "rocco_prefab")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Rock", "drw": {} } ] }`, "drw")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Spot", "marker": {}, "children": [] } ] }`, "children")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Rock", "pos": [1, 2], "draw": { "mesh": "mesh/rock" } } ] }`, "pos")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Rock", "properties": [ { "name": "n", "i64": 1.5 } ], "marker": {} } ] }`, "i64")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Hum", "speaker": { "sound": "sound/hum", "gain": 1, "pitch": 1, "range": 8, "repeat": "twice" } } ] }`, "repeat")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Rock", "draw": { "mesh": "mesh/rock" } }`, "JSON")
	// A late error frees the nodes read before it.
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "Yard", "tags": ["a"], "properties": [ { "name": "s", "str": "x" } ], "group": {}, "children": [
			{ "id": "0000000000000002", "name": "Rock", "draw": { "mesh": "mesh/rock" } } ] },
		{ "id": "0000000000000003", "name": "Late", "light": { "spot": {} } } ] }`, "Late")
}

@(test)
test_prefab_file_rejects_a_number_that_is_not_finite_as_f32 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Far", "pos": [1e300, 0, 0], "marker": {} } ] }`, "pos")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Big", "properties": [ { "name": "n", "f32": 1e39 } ], "marker": {} } ] }`, "f32")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "nodes": [ { "id": "0000000000000001", "name": "Ball", "collider": { "sphere": -1e300 } } ] }`, "sphere")
}

@(test)
test_prefab_asset_names_lists_each_name_once :: proc(t: ^testing.T) {
	asset, err := prefab_file_parse(`{ "rocco_prefab": 1, "nodes": [
		{ "id": "0000000000000001", "name": "A", "properties": [ { "name": "ground", "asset": "heightfield/world" }, { "name": "label", "str": "mesh/not_an_asset" } ],
		  "draw": { "mesh": "mesh/rock" } },
		{ "id": "0000000000000002", "name": "B", "draw": { "mesh": "mesh/rock" } },
		{ "id": "0000000000000003", "name": "C", "speaker": { "sound": "sound/hum", "gain": 1, "pitch": 1, "range": 8, "repeat": "loop" } },
		{ "id": "0000000000000004", "name": "D", "group": {}, "children": [
			{ "id": "0000000000000005", "name": "E", "prefab": "prefab/tree" },
			{ "id": "0000000000000006", "name": "F", "prefab": "prefab/tree", "properties": [ { "name": "again", "asset": "heightfield/world" } ] } ] },
		{ "id": "0000000000000007", "name": "G", "marker": {}, "properties": [ { "name": "next", "asset": "sound/hum" } ] } ] }`)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, err, "")

	names := prefab_asset_names(asset)
	defer delete(names)

	want := []string{"mesh/rock", "heightfield/world", "sound/hum", "prefab/tree"}
	if !testing.expect_value(t, len(names), len(want)) { return }
	for w, i in want {
		testing.expect_value(t, names[i], w)
	}
}

expect_prefab_file_error :: proc(t: ^testing.T, text: string, mention: string, loc := #caller_location) {
	asset, err := prefab_file_parse(text)
	testing.expectf(t, strings.contains(err, mention), "error %q does not name %q", err, mention, loc = loc)
	testing.expect_value(t, len(asset.nodes), 0, loc = loc)
}

// The author edits these files with the Editor, so the test counts the nodes in
// the text and does not pin a number.
@(test)
test_prefab_file_reads_the_village :: proc(t: ^testing.T) {
	files := [?]string{
		#load("../examples/village/assets/prefabs/village.json", string),
		#load("../examples/village/assets/prefabs/village_static.json", string),
		#load("../examples/village/assets/prefabs/house_a.json", string),
		#load("../examples/village/assets/prefabs/house_b.json", string),
		#load("../examples/village/assets/prefabs/house_c.json", string),
		#load("../examples/village/assets/prefabs/house_d.json", string),
	}
	for text, index in files {
		asset, err := prefab_file_parse(text)
		defer prefab_asset_destroy(asset)
		if !testing.expect_value(t, err, "") { return }
		draws, boxes, groups, placed, markers, lights := 0, 0, 0, 0, 0, 0
		for node in asset.nodes {
			switch kind in node.kind {
			case Prefab_File_Draw: draws += 1
			case Prefab_File_Collider: boxes += 1
			case Prefab_File_Group: groups += 1
			case Prefab_File_Instance: placed += 1
			case Prefab_File_Marker: markers += 1
			case Prefab_File_Light: lights += 1
			case Prefab_File_Scatter, Prefab_File_Speaker:
			}
		}
		testing.expectf(t, draws > 0, "village file %d has no Draw", index)
		testing.expect_value(t, len(asset.nodes), strings.count(text, `"id":`))
		testing.expect_value(t, draws, strings.count(text, `"draw":`))
		testing.expect_value(t, boxes, strings.count(text, `"collider":`))
		testing.expect_value(t, groups, strings.count(text, `"group":`))
		testing.expect_value(t, placed, strings.count(text, `"prefab":`))
		testing.expect_value(t, markers, strings.count(text, `"marker":`))
		testing.expect_value(t, lights, strings.count(text, `"light":`))
	}
}

@(test)
test_prefab_file_reads_the_chunk_size_of_a_world :: proc(t: ^testing.T) {
	asset, err := prefab_file_parse(`{ "rocco_prefab": 1, "chunks": { "size": 32 }, "nodes": [] }`)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, err, "")
	testing.expect_value(t, asset.chunk_size, 32)
	plain, plain_err := prefab_file_parse(`{ "rocco_prefab": 1, "nodes": [] }`)
	defer prefab_asset_destroy(plain)
	testing.expect_value(t, plain_err, "")
	testing.expect_value(t, plain.chunk_size, 0)
}

@(test)
test_prefab_file_rejects_a_bad_chunk_size :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": { "size": 0 }, "nodes": [] }`, "chunks.size")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": { "size": -4 }, "nodes": [] }`, "chunks.size")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": { "size": 8, "depth": 2 }, "nodes": [] }`, "depth")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": 8, "nodes": [] }`, "chunks")
}

@(test)
test_prefab_file_reads_the_heightfield_of_a_world :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	asset, err := prefab_file_parse(`{ "rocco_prefab": 1, "chunks": { "size": 32, "heightfield": "heightfield/land" }, "nodes": [] }`)
	defer prefab_asset_destroy(asset)
	testing.expect_value(t, err, "")
	testing.expect_value(t, asset.heightfield, "heightfield/land")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": { "size": 8, "heightfield": "image/land" }, "nodes": [] }`, "chunks.heightfield")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": { "size": 8, "heightfield": "heightfield/" }, "nodes": [] }`, "chunks.heightfield")
	expect_prefab_file_error(t, `{ "rocco_prefab": 1, "chunks": { "size": 8, "heightfield": 3 }, "nodes": [] }`, "chunks.heightfield")
}
