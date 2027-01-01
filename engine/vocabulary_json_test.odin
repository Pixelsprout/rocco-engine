#+test
package engine

import "core:encoding/json"
import "core:math"
import "core:strings"
import "core:testing"

@(test)
test_json_write_commands_uses_the_vocabulary_tags :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	commands := []Command{{tag = .Quit}, fake_load("room", "a", "b\"c"), fake_unload("room"), fake_log("ready")}
	list := roc_list_from_slice(commands)
	defer roc_list_decref(list)
	b := strings.builder_make(context.temp_allocator)

	json_write_commands(&b, list)

	got := strings.to_string(b)
	testing.expect_value(t, got, `"Quit",{"Load":{"pack":"room","assets":["a","b\"c"]}},{"Unload":"room"},{"Log":"ready"}`)
	_, err := json.parse_string(strings.concatenate({"[", got, "]"}, context.temp_allocator), allocator = context.temp_allocator)
	testing.expect_value(t, err, nil)
}

@(test)
test_json_write_commands_writes_a_play_and_its_place :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	commands := []Command{fake_play(3, 0.5, 2, {tag = .Here}), fake_play(4, 1, 1, {tag = .At, payload = {at = {pos = {1, 2, 3}, range = 10}}})}
	b := strings.builder_make(context.temp_allocator)

	json_write_commands(&b, json_test_list(commands))

	expect_json_text(
		t,
		&b,
		`{"Play":{"sound":3,"gain":0.5,"pitch":2,"at":"Here"}},` +
		`{"Play":{"sound":4,"gain":1,"pitch":1,"at":{"At":{"pos":{"x":1,"y":2,"z":3},"range":10}}}}`,
	)
}

// The second call goes on with a comma, so the steps of a request join.
@(test)
test_json_write_commands_joins_a_second_list :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	first := roc_list_from_slice([]Command{{tag = .Quit}})
	defer roc_list_decref(first)
	empty := roc_list_from_slice([]Command{})
	defer roc_list_decref(empty)

	json_write_commands(&b, first)
	json_write_commands(&b, empty)
	json_write_commands(&b, first)

	testing.expect_value(t, strings.to_string(b), `"Quit","Quit"`)
}

@(test)
test_json_writes_a_copy_command_with_its_text :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	command := fake_copy("a \"q\"\nü")
	defer roc_decref(command)
	b := strings.builder_make(context.temp_allocator)

	json_write_command(&b, &command)

	expect_json_text(t, &b, `{"Copy":"a \"q\"\nü"}`)
}

@(test)
test_json_writes_the_store_and_restart_commands :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	commands := roc_list_from_slice([]Command{fake_save_value("a \"b\"", "1\n"), fake_remove_value("a"), fake_restart(), fake_restart("p/q", ""), fake_check_folder("/a b"), fake_choose_folder("Open é", "/a b"), fake_make_project("/a b", "A", "/e"), fake_make_project("/a", "A")})
	defer roc_list_decref(commands)
	b := strings.builder_make(context.temp_allocator)

	json_write_commands(&b, commands)
	testing.expect_value(t, strings.to_string(b), `{"SaveValue":{"key":"a \"b\"","value":"1\n"}},{"RemoveValue":"a"},{"Restart":[]},{"Restart":["p/q",""]},{"CheckFolder":"/a b"},{"ChooseFolder":{"title":"Open é","start":"/a b"}},{"MakeProject":{"folder":"/a b","name":"A","engine":{"Local":"/e"}}},{"MakeProject":{"folder":"/a","name":"A","engine":"Released"}}`)

	strings.builder_reset(&b)
	json_write_commands(&b, commands, hide_private = true)
	testing.expect_value(t, strings.to_string(b), `{"SaveValue":{"key":"a \"b\"","bytes":2}},{"RemoveValue":"a"},{"Restart":{"args":0}},{"Restart":{"args":2}},{"CheckFolder":{"bytes":4}},{"ChooseFolder":{"title":{"bytes":7},"start":{"bytes":4}}},{"MakeProject":{"folder":{"bytes":4},"name":{"bytes":1},"engine":{"Local":{"bytes":2}}}},{"MakeProject":{"folder":{"bytes":2},"name":{"bytes":1},"engine":"Released"}}`)
}

@(test)
test_json_writes_a_tell_command :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	command := Command {
		tag = .Tell,
		payload = {tell = {port = roc_str_from_slice("town"), msg = roc_str_from_slice("a \"q\"\n")}},
	}
	defer roc_decref(command)
	b := strings.builder_make(context.temp_allocator)

	json_write_command(&b, &command)

	expect_json_text(t, &b, `{"Tell":{"port":"town","msg":"a \"q\"\n"}}`)
}

@(test)
test_json_writes_a_save_prefab_command :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	fields := []Save_Prefab_Field {
		{tag = .Tint, payload = {tint = {r = 1, g = 0.5}}},
		{tag = .CastsShadow, payload = {casts_shadow = false}},
		{tag = .Color, payload = {color = {r = 1, g = 2, b = 3}}},
		{tag = .Range, payload = {range = 4}},
		{tag = .HalfSize, payload = {half_size = {1, 2, 3}}},
		{tag = .Radius, payload = {radius = 5}},
		{tag = .HalfHeight, payload = {half_height = 6}},
		{tag = .Sound, payload = {sound = roc_str_from_slice("sound/x")}},
		{tag = .Gain, payload = {gain = 0}},
	}
	properties := []Prefab_Property_Entry{{name = roc_str_from_slice("group"), value = {tag = .I64, payload = {i64 = 10}}}}
	edits := []Save_Prefab_Edit {
		{tag = .SetFields, payload = {set_fields = {id = 7, pos = {tag = .Set, payload = {set = {1, 2.5, 3}}}, rot = {tag = .Set, payload = {set = {w = 1}}}}}},
		{tag = .SetFields, payload = {set_fields = {id = 8, name = {tag = .Set, payload = {set = roc_str_from_slice("The \"Inn\"")}}, fields = roc_list_from_slice(fields), properties = roc_list_from_slice(properties)}}},
	}
	command := Command {
		tag = .SavePrefab,
		payload = {save_prefab = {prefab = roc_str_from_slice("prefab/yard"), edits = roc_list_from_slice(edits)}},
	}
	defer roc_decref(command)
	b := strings.builder_make(context.temp_allocator)

	json_write_command(&b, &command)

	expect_json_text(t, &b, `{"SavePrefab":{"prefab":"prefab/yard","edits":[{"SetFields":{"id":7,"name":"Keep","pos":{"Set":{"x":1,"y":2.5,"z":3}},"rot":{"Set":{"x":0,"y":0,"z":0,"w":1}},"scale":"Keep","fields":[],"properties":[]}},{"SetFields":{"id":8,"name":{"Set":"The \"Inn\""},"pos":"Keep","rot":"Keep","scale":"Keep","fields":[{"Tint":{"r":1,"g":0.5,"b":0}},{"CastsShadow":false},{"Color":{"r":1,"g":2,"b":3}},{"Range":4},{"HalfSize":{"x":1,"y":2,"z":3}},{"Radius":5},{"HalfHeight":6},{"Sound":"sound/x"},{"Gain":0}],"properties":[{"name":"group","value":{"I64":10}}]}}]}}`)
}

@(test)
test_json_writes_the_edits_of_a_save_that_add_delete_and_move :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	properties := []Prefab_Property_Entry {
		{name = roc_str_from_slice("open"), value = {tag = .Bool, payload = {bool = true}}},
		{name = roc_str_from_slice("mesh"), value = {tag = .Asset, payload = {asset = roc_str_from_slice("mesh/z")}}},
	}
	draw := Save_Prefab_Node {
		id = 7,
		name = roc_str_from_slice("Barrel"),
		tags = roc_list_from_slice([]Roc_Str{roc_str_from_slice("wood")}),
		properties = roc_list_from_slice(properties),
		pos = {x = 1},
		rot = {w = 1},
		scale = {1, 1, 1},
		kind = {tag = .Draw, payload = {draw = {mesh = roc_str_from_slice("mesh/z"), tint = {1, 1, 1}, casts_shadow = true}}},
	}
	sphere := Save_Prefab_Node{id = 8, kind = {tag = .Collider, payload = {collider = {tag = .Sphere, payload = {sphere = 2}}}}}
	edits := []Save_Prefab_Edit {
		{tag = .AddNode, payload = {add_node = {node = draw, parent = {tag = .Under, payload = {under = 5}}, place = {tag = .After, payload = {after = 6}}}}},
		{tag = .AddNode, payload = {add_node = {node = sphere, parent = {tag = .TopLevel}, place = {tag = .First}}}},
		{tag = .DeleteNode, payload = {delete_node = 9}},
		{tag = .MoveNode, payload = {move_node = {id = 7, parent = {tag = .TopLevel}, place = {tag = .Last}}}},
	}
	command := Command {
		tag = .SavePrefab,
		payload = {save_prefab = {prefab = roc_str_from_slice("prefab/yard"), edits = roc_list_from_slice(edits)}},
	}
	defer roc_decref(command)
	b := strings.builder_make(context.temp_allocator)

	json_write_command(&b, &command)

	expect_json_text(t, &b, `{"SavePrefab":{"prefab":"prefab/yard","edits":[{"AddNode":{"node":{"id":7,"name":"Barrel","tags":["wood"],"properties":[{"name":"open","value":{"Bool":true}},{"name":"mesh","value":{"Asset":"mesh/z"}}],"pos":{"x":1,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0,"w":1},"scale":{"x":1,"y":1,"z":1},"kind":{"Draw":{"mesh":"mesh/z","tint":{"r":1,"g":1,"b":1},"glow":{"r":0,"g":0,"b":0},"casts_shadow":true}}},"parent":{"Under":5},"place":{"After":6}}},{"AddNode":{"node":{"id":8,"name":"","tags":[],"properties":[],"pos":{"x":0,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0,"w":0},"scale":{"x":0,"y":0,"z":0},"kind":{"Collider":{"Sphere":2}}},"parent":"TopLevel","place":"First"}},{"DeleteNode":9},{"MoveNode":{"id":7,"parent":"TopLevel","place":"Last"}}]}}`)
}

@(test)
test_json_write_f32_writes_the_shortest_round_trip_and_null_for_nan_and_inf :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	values := []f32{0, -2.5, 0.1, 1e-7, 1.0 / 3.0, 1e20, math.nan_f32(), math.inf_f32(1), math.inf_f32(-1)}
	for v, i in values {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		json_write_f32(&b, v)
	}
	expect_json_text(t, &b, `0,-2.5,0.1,1e-07,0.33333334,1e+20,null,null,null`)
}

@(test)
test_json_write_light_uses_the_vocabulary_tags :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	lights := []Light{light_ambient({r = 1, g = 0.5, b = 0.25}), light_sun({0, -1, 0}, {1, 1, 1}), light_point({1, 2, 3}, {r = 1}, 4)}
	b := strings.builder_make(context.temp_allocator)

	json_write_list(&b, json_test_list(lights), json_write_light)

	expect_json_text(
		t,
		&b,
		`[{"Ambient":{"r":1,"g":0.5,"b":0.25}},` +
		`{"Directional":{"dir":{"x":0,"y":-1,"z":0},"color":{"r":1,"g":1,"b":1},"shadow":true}},` +
		`{"Point":{"pos":{"x":1,"y":2,"z":3},"color":{"r":1,"g":0,"b":0},"range":4}}]`,
	)
}

@(test)
test_json_write_collider_uses_the_vocabulary_tags :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	half_turn := Quat{x = 1, w = 0}
	colliders := []Collider{test_box(1, {0, 0, 0}, half_turn, {1, 2, 3}), test_sphere(2, {1, 0, 0}, 0.5), test_capsule(3, {0, 1, 0})}
	b := strings.builder_make(context.temp_allocator)

	json_write_list(&b, json_test_list(colliders), json_write_collider)

	expect_json_text(
		t,
		&b,
		`[{"id":1,"pos":{"x":0,"y":0,"z":0},"rot":{"x":1,"y":0,"z":0,"w":0},"shape":{"Box":{"x":1,"y":2,"z":3}}},` +
		`{"id":2,"pos":{"x":1,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0,"w":1},"shape":{"Sphere":0.5}},` +
		`{"id":3,"pos":{"x":0,"y":1,"z":0},"rot":{"x":0,"y":0,"z":0,"w":1},"shape":{"Capsule":{"radius":1,"half_height":1}}}]`,
	)
}

@(test)
test_json_write_query_uses_the_vocabulary_tags :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	queries := []Query {
		test_contacts_of(7),
		test_ray(1, 2, {0, 0, 0}, {1, 0, 0}, 10, exclude = []u64{3, 4}),
		test_overlap_box(1, 3, {0, 0, 0}, {1, 1, 1}),
		test_overlap_sphere(1, 4, {0, 1, 0}, 2, exclude = []u64{5}),
		{tag = .DrawRay, payload = {draw_ray = {owner = 1, slot = 5, dir = {y = 1}, max_distance = 9}}},
	}
	b := strings.builder_make(context.temp_allocator)

	json_write_list(&b, json_test_list(queries), json_write_query)

	expect_json_text(
		t,
		&b,
		`[{"ContactsOf":7},` +
		`{"Raycast":{"owner":1,"slot":2,"origin":{"x":0,"y":0,"z":0},"dir":{"x":1,"y":0,"z":0},"max_distance":10,"exclude":[3,4]}},` +
		`{"Overlap":{"owner":1,"slot":3,"shape":{"Box":{"x":1,"y":1,"z":1}},"pos":{"x":0,"y":0,"z":0},"exclude":[]}},` +
		`{"Overlap":{"owner":1,"slot":4,"shape":{"Sphere":2},"pos":{"x":0,"y":1,"z":0},"exclude":[5]}},` +
		`{"DrawRay":{"owner":1,"slot":5,"origin":{"x":0,"y":0,"z":0},"dir":{"x":0,"y":1,"z":0},"max_distance":9,"exclude":[]}}]`,
	)
}

@(test)
test_json_writes_a_listen_query :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	query := Query{tag = .Listen, payload = {listen = roc_str_from_slice("town")}}
	defer roc_decref(query)
	b := strings.builder_make(context.temp_allocator)

	json_write_query(&b, &query)

	expect_json_text(t, &b, `{"Listen":"town"}`)
}

@(test)
test_json_write_element_uses_the_vocabulary_tags :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	column := Panel_Config {
		id          = 3,
		width       = {tag = .Fit, payload = {fit = {min = 1, max = 2}}},
		height      = {tag = .Grow},
		pad         = {left = 1, right = 2, top = 3, bottom = 4},
		gap         = 5,
		direction   = .Col,
		child_align = {.Center, .End},
		background  = {r = 1, a = 0.5},
		radius      = 6,
		border      = {width = 2, color = {g = 1, a = 0.5}},
		overflow    = {tag = .Scroll, payload = {scroll = {x = 0, y = -20}}},
		floating    = {tag = .NoFloat},
		image       = {tag = .Show, payload = {show = {_0 = {id = 7, region = {tag = .Whole}, tint = {r = 1, g = 1, b = 1, a = 1}}, _1 = .Stretch}}},
	}
	corner := ui_default_panel()
	corner.width = ui_fixed(100)
	corner.height = {tag = .Percent, payload = {percent = 0.5}}
	corner.floating = {tag = .Float, payload = {float = {to = .Window, attach = .RightBottom, on = .RightTop, offset = {2, -3}}}}
	corner.image = {tag = .Show, payload = {show = {_0 = {id = 65537, region = {tag = .Px, payload = {px = {x = 1, y = 2, w = 3, h = 4}}}, tint = {g = 1, a = 0.5}, filter = .Nearest}, _1 = .Fit}}}
	// A short string is stored inline, so it needs no Roc heap.
	text := Element {
		tag = .Text,
		payload = {text = {str = roc_str_from_slice(`say "hi"`), size = 16, color = {r = 1, g = 1, b = 1, a = 1}, wrap = .Words, font = .JetBrainsMono}},
	}
	picture := ui_default_panel()
	picture.image = {tag = .SmallScene, payload = {small_scene = 8}}
	elements := []Element{ui_panel_of(column, ui_panel_of(corner, text)), ui_panel_of(picture)}
	b := strings.builder_make(context.temp_allocator)

	json_write_list(&b, json_test_list(elements), json_write_element)

	expect_json_text(
		t,
		&b,
		`[{"Panel":{"config":{"id":3,"width":{"Fit":{"min":1,"max":2}},"height":{"Grow":{"min":0,"max":0}},` +
		`"pad":{"left":1,"right":2,"top":3,"bottom":4},"gap":5,"direction":"Col","child_align":{"x":"Center","y":"End"},` +
		`"background":{"r":1,"g":0,"b":0,"a":0.5},"radius":6,"border":{"width":2,"color":{"r":0,"g":1,"b":0,"a":0.5}},"overflow":{"Scroll":{"x":0,"y":-20}},"floating":"NoFloat",` +
		`"image":{"Show":{"image":{"id":7,"region":"Whole","tint":{"r":1,"g":1,"b":1,"a":1},"filter":"Linear"},"fit":"Stretch"}}},"children":[` +
		`{"Panel":{"config":{"id":0,"width":{"Fixed":100},"height":{"Percent":0.5},` +
		`"pad":{"left":0,"right":0,"top":0,"bottom":0},"gap":0,"direction":"Row","child_align":{"x":"Start","y":"Start"},` +
		`"background":{"r":0,"g":0,"b":0,"a":0},"radius":0,"border":{"width":0,"color":{"r":0,"g":0,"b":0,"a":0}},"overflow":"Visible",` +
		`"floating":{"Float":{"to":"Window","attach":"RightBottom","on":"RightTop","offset":{"x":2,"y":-3}}},` +
		`"image":{"Show":{"image":{"id":65537,"region":{"Px":{"x":1,"y":2,"w":3,"h":4}},"tint":{"r":0,"g":1,"b":0,"a":0.5},"filter":"Nearest"},"fit":"Fit"}}},"children":[` +
		`{"Text":{"str":"say \"hi\"","size":16,"color":{"r":1,"g":1,"b":1,"a":1},"wrap":"Words","font":"JetBrainsMono"}}]}}]}},` +
		`{"Panel":{"config":{"id":0,"width":{"Fit":{"min":0,"max":0}},"height":{"Fit":{"min":0,"max":0}},` +
		`"pad":{"left":0,"right":0,"top":0,"bottom":0},"gap":0,"direction":"Row","child_align":{"x":"Start","y":"Start"},` +
		`"background":{"r":0,"g":0,"b":0,"a":0},"radius":0,"border":{"width":0,"color":{"r":0,"g":0,"b":0,"a":0}},"overflow":"Visible","floating":"NoFloat","image":{"SmallScene":8}},"children":[]}}]`,
	)
}

@(test)
test_json_write_scene_writes_every_field_with_the_vocabulary_names :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	draw := Draw{id = 7, mesh = 3, pos = {1, 2, 3}, scale = {1, 1, 1}, rot = {w = 1}, scale_rot = {w = 1}, tint = {r = 1, g = 0.5, b = 0.25}, glow = {r = 3, g = 1.5, b = 0}, pose = {clip = 2, time = 0.5, fade_clip = 1, fade_time = 0.25, fade = 0.75}, casts_shadow = false}
	feet := []Roc_Str{roc_str_from_slice("foot.L"), roc_str_from_slice("foot.R")}
	draw.ground.feet = json_test_list(feet)
	hum := Speaker{id = 10, sound = 3, gain = 1, pitch = 2, at = {tag = .At, payload = {at = {pos = {0, 1, 0}, range = 4}}}, repeat = .Loop}
	smoke := Emitter{id = 5, seed = 1, pos = {0, 2, 0}, velocity = {y = 1}, rate = 8, lifetime = 2, start_size = 0.5, end_size = 1, time_scale = 1, start_colour = {r = 1, g = 1, b = 1, a = 0.5}, blend = .Add}
	children := []Node{node_draw(draw), node_light(light_ambient({r = 1})), node_speaker(hum), node_emitter(smoke)}
	music := Speaker{id = 9, sound = 2, gain = 0.5, pitch = 1, at = {tag = .Here}, repeat = .Once}
	nodes := []Node{node_group(4, {0, 1, 0}, {w = 1}, children), node_collider(test_sphere(2, {1, 0, 0}, 0.5)), node_speaker(music)}
	scene := Scene {
		camera = {eye = {0, 2, 5}, up = {0, 1, 0}, fov_y = 1},
		nodes  = json_test_list(nodes),
		cursor = .Locked,
		holds_close = true,
		debug = {
			lines = json_test_list([]Debug_Line{{from = {1, 2, 3}, to = {4, 5, 6}, color = {r = 2, g = 0.5, a = 1}, depth = .Tested}, {to = {0, 1, 0}, depth = .OnTop}}),
			texts = json_test_list([]Debug_Text{{str = roc_str_from_slice(`door "A"`), pos = {0, 2, 0}, size = 14, color = {r = 1, a = 0.5}}}),
			colliders = true,
		},
		small_scenes = json_test_list([]Small_Scene{{id = 8, camera = {eye = {0, 0, 3}, up = {0, 1, 0}, fov_y = 0.5}, nodes = json_test_list([]Node{node_light(light_ambient({g = 1}))}), environment = {tone_map = .Aces, exposure = 1}, update = .Keep}}),
		environment = {sky = 2, sky_blend = {to = 3, amount = 0.5}, clear = {r = 0.25, g = 0.5, b = 1}, tone_map = .Neutral, exposure = 2, fog = {color = {r = 0.5}, start = 1, end = 8, amount = 0.75, sky = 0.25}, bloom = {strength = 0.5, threshold = 1, knee = 0.25}},
	}
	b := strings.builder_make(context.temp_allocator)

	json_write_scene(&b, &scene)

	expect_json_text(
		t,
		&b,
		`{"camera":{"eye":{"x":0,"y":2,"z":5},"target":{"x":0,"y":0,"z":0},"up":{"x":0,"y":1,"z":0},"fov_y":1},` +
		`"nodes":[{"Group":{"id":4,"selected":false,"pose":{"pos":{"x":0,"y":1,"z":0},"rot":{"x":0,"y":0,"z":0,"w":1}},"children":[` +
		`{"Draw":{"id":7,"mesh":3,"pos":{"x":1,"y":2,"z":3},"scale":{"x":1,"y":1,"z":1},` +
		`"rot":{"x":0,"y":0,"z":0,"w":1},"scale_rot":{"x":0,"y":0,"z":0,"w":1},"tint":{"r":1,"g":0.5,"b":0.25},"glow":{"r":3,"g":1.5,"b":0},"casts_shadow":false,` +
		`"pose":{"clip":2,"time":0.5,"fade_clip":1,"fade_time":0.25,"fade":0.75},"ground":{"feet":["foot.L","foot.R"]}}},` +
		`{"Light":{"Ambient":{"r":1,"g":0,"b":0}}},` +
		`{"Speaker":{"id":10,"sound":3,"gain":1,"pitch":2,"at":{"At":{"pos":{"x":0,"y":1,"z":0},"range":4}},"repeat":"Loop"}},` +
		`{"Emitter":{"id":5,"seed":1,"pos":{"x":0,"y":2,"z":0},"velocity":{"x":0,"y":1,"z":0},"velocity_spread":{"x":0,"y":0,"z":0},"rate":8,"lifetime":2,` +
		`"start_size":0.5,"end_size":1,"drag":0,"acceleration":{"x":0,"y":0,"z":0},"spawn_radius":0,"swirl":0,"outward":0,"time_scale":1,` +
		`"start_colour":{"r":1,"g":1,"b":1,"a":0.5},"end_colour":{"r":0,"g":0,"b":0,"a":0},"image":0,"blend":"Add"}}]}},` +
		`{"Collider":{"id":2,"pos":{"x":1,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0,"w":1},"shape":{"Sphere":0.5}}},` +
		`{"Speaker":{"id":9,"sound":2,"gain":0.5,"pitch":1,"at":"Here","repeat":"Once"}}],` +
		`"cursor":"Locked","holds_close":true,"environment":{"sky":2,"sky_blend":{"to":3,"amount":0.5},"clear":{"r":0.25,"g":0.5,"b":1},"tone_map":"Neutral","exposure":2,` +
		`"fog":{"color":{"r":0.5,"g":0,"b":0},"start":1,"end":8,"amount":0.75,"sky":0.25},"bloom":{"strength":0.5,"threshold":1,"knee":0.25}},` +
		`"shadow":{"distance":0,"normal_bias":0,"depth_bias":0,"distribution":0,"blend":0,"filter":"Hard"},"ui":[],"queries":[],` +
		`"debug":{"lines":[{"from":{"x":1,"y":2,"z":3},"to":{"x":4,"y":5,"z":6},"color":{"r":2,"g":0.5,"b":0,"a":1},"depth":"Tested"},` +
		`{"from":{"x":0,"y":0,"z":0},"to":{"x":0,"y":1,"z":0},"color":{"r":0,"g":0,"b":0,"a":0},"depth":"OnTop"}],` +
		`"texts":[{"str":"door \"A\"","pos":{"x":0,"y":2,"z":0},"size":14,"color":{"r":1,"g":0,"b":0,"a":0.5}}],"colliders":true},` +
		`"small_scenes":[{"id":8,"camera":{"eye":{"x":0,"y":0,"z":3},"target":{"x":0,"y":0,"z":0},"up":{"x":0,"y":1,"z":0},"fov_y":0.5},` +
		`"nodes":[{"Light":{"Ambient":{"r":0,"g":1,"b":0}}}],"environment":{"sky":0,"sky_blend":{"to":0,"amount":0},"clear":{"r":0,"g":0,"b":0},"tone_map":"Aces","exposure":1,` +
		`"fog":{"color":{"r":0,"g":0,"b":0},"start":0,"end":0,"amount":0,"sky":0},"bloom":{"strength":0,"threshold":0,"knee":0}},"update":"Keep"}]}`,
	)
}

@(test)
test_json_write_query_results_writes_every_row_with_the_vocabulary_names :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	contacts := []Contact{{a = 1, b = 2, normal = {1, 0, 0}, depth = 0.5}}
	rays := []Ray_Hit{{owner = 1, slot = 2, id = 3, point = {1, 2, 3}, normal = {0, 1, 0}, distance = 4}}
	overlaps := []Overlap_Hit{{owner = 1, slot = 3, id = 2}}
	draw_rays := []Ray_Hit{{owner = 1, slot = 4, id = 9, point = {0, 0, 1}, normal = {0, 0, 1}, distance = 2}}
	results := Query_Results {
		contacts = json_test_list(contacts),
		rays     = json_test_list(rays),
		overlaps = json_test_list(overlaps),
		draw_rays = json_test_list(draw_rays),
	}
	b := strings.builder_make(context.temp_allocator)

	json_write_query_results(&b, &results)

	expect_json_text(
		t,
		&b,
		`{"contacts":[{"a":1,"b":2,"normal":{"x":1,"y":0,"z":0},"depth":0.5}],` +
		`"rays":[{"owner":1,"slot":2,"id":3,"point":{"x":1,"y":2,"z":3},"normal":{"x":0,"y":1,"z":0},"distance":4}],` +
		`"overlaps":[{"owner":1,"slot":3,"id":2}],` +
		`"draw_rays":[{"owner":1,"slot":4,"id":9,"point":{"x":0,"y":0,"z":1},"normal":{"x":0,"y":0,"z":1},"distance":2}],"ports":[],"port_bytes":[],"ui":{"over":[],"corner":{"x":0,"y":0},"scroll":[],"drawn":[]}}`,
	)
}

@(test)
test_json_writes_the_ports_of_query_results :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	ports := []Port_Message {
		{port = roc_str_from_slice("town"), msg = roc_str_from_slice("1")},
		{port = roc_str_from_slice("town"), msg = roc_str_from_slice("")},
	}
	defer for row in ports {
		roc_decref(row)
	}
	port_bytes := []Port_Bytes{{port = roc_str_from_slice("town"), bytes = roc_list_from_slice([]u8{0, 255})}}
	defer for row in port_bytes {
		roc_decref(row)
	}
	results := Query_Results {
		ports      = json_test_list(ports),
		port_bytes = json_test_list(port_bytes),
	}
	b := strings.builder_make(context.temp_allocator)

	json_write_query_results(&b, &results)

	got := strings.to_string(b)
	testing.expectf(t, strings.has_suffix(got, `,"ports":[{"port":"town","msg":"1"},{"port":"town","msg":""}],"port_bytes":[{"port":"town","bytes":"AP8="}],"ui":{"over":[],"corner":{"x":0,"y":0},"scroll":[],"drawn":[]}}`), "got %s", got)
	_, err := json.parse_string(strings.concatenate({"[", got, "]"}, context.temp_allocator), allocator = context.temp_allocator)
	testing.expect_value(t, err, nil)
}

@(test)
test_json_writes_the_ui_of_query_results :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	over := []u64{7, 1}
	scroll := []Scroll_Size{{id = 9, view = {width = 200, height = 100}, content = {width = 200, height = 200}}}
	results := Query_Results {
		ui = {over = json_test_list(over), scroll = json_test_list(scroll), corner = {30, 20.5}, drawn = json_test_list([]u64{8, 3})},
	}
	b := strings.builder_make(context.temp_allocator)

	json_write_query_results(&b, &results)

	got := strings.to_string(b)
	want := `,"ui":{"over":[7,1],"corner":{"x":30,"y":20.5},"scroll":[{"id":9,"view":{"width":200,"height":100},"content":{"width":200,"height":200}}],"drawn":[8,3]}}`
	testing.expectf(t, strings.has_suffix(got, want), "got %s", got)
}

// The writers only read, so the list can borrow the slice.
@(private = "file")
json_test_list :: proc(s: []$T) -> Roc_List(T) {
	return {elements = raw_data(s), length = uint(len(s))}
}

@(private = "file")
expect_json_text :: proc(t: ^testing.T, b: ^strings.Builder, want: string, loc := #caller_location) {
	got := strings.to_string(b^)
	testing.expect_value(t, got, want, loc = loc)
	_, err := json.parse_string(strings.concatenate({"[", got, "]"}, context.temp_allocator), allocator = context.temp_allocator)
	testing.expectf(t, err == nil, "%q is not JSON: %v", got, err, loc = loc)
}

@(test)
test_json_write_node_writes_an_attach_with_its_draw_joint_and_children :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	children := []Node{node_light(light_ambient({r = 1}))}
	node := node_attach(1, "head", children)
	b := strings.builder_make(context.temp_allocator)

	json_write_node(&b, &node)

	expect_json_text(t, &b, `{"Attach":{"draw":1,"joint":"head","children":[{"Light":{"Ambient":{"r":1,"g":0,"b":0}}}]}}`)
}

@(test)
test_bridge_scene_writes_the_prefab_node :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	hidden := []u64{2, 3}
	replaced := []u64{1}
	changes := []Prefab_Change{
		{tag = .Hide, payload = {hide = roc_list_view(hidden)}},
		{tag = .Replace, payload = {replace = {_0 = roc_list_view(replaced), _1 = node_light(light_ambient({r = 1}))}}},
	}
	node := node_prefab({id = 7, prefab = 3, pos = {1, 0, 2}, rot = IDENTITY, scale = {1, 2, 1}, changes = roc_list_view(changes)})
	b := strings.builder_make(context.temp_allocator)

	json_write_node(&b, &node)

	expect_json_text(t, &b, `{"Prefab":{"id":7,"prefab":3,"pose":{"pos":{"x":1,"y":0,"z":2},"rot":{"x":0,"y":0,"z":0,"w":1}},"scale":{"x":1,"y":2,"z":1},"changes":[{"Hide":[2,3]},{"Replace":{"path":[1],"node":{"Light":{"Ambient":{"r":1,"g":0,"b":0}}}}}]}}`)
}
