package engine

import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

// Writes Vocabulary values as JSON for the Bridge, with the Vocabulary's tag
// and field names. A tag with a payload is an object with one key, such as
// {"Unload":"pip"}. A tag with no payload is a string, such as "Quit".

json_write_string :: proc(b: ^strings.Builder, s: string) {
	_ = json.marshal_to_builder(b, s, {})
}

json_write_roc_str :: proc(b: ^strings.Builder, s: ^Roc_Str) {
	json_write_string(b, roc_str_string(s))
}

// With hidden, the text gives its size.
json_write_private :: proc(b: ^strings.Builder, text: ^Roc_Str, hidden: bool) {
	if !hidden {
		json_write_roc_str(b, text)
		return
	}
	json_key(b, "bytes", first = true)
	strings.write_int(b, len(roc_str_string(text)))
	strings.write_byte(b, '}')
}

// With hide_private, a Command with text that can be private gives a size and
// not the text. A path often holds the name of the person.
json_write_command :: proc(b: ^strings.Builder, command: ^Command, hide_private := false) {
	switch command.tag {
	case .Quit:
		strings.write_string(b, `"Quit"`)
	case .Load:
		load := &command.payload.load
		strings.write_string(b, `{"Load":{"pack":`)
		json_write_roc_str(b, &load.pack)
		strings.write_string(b, `,"assets":[`)
		for &asset, i in load.assets.elements[:load.assets.length] {
			if i > 0 {
				strings.write_byte(b, ',')
			}
			json_write_roc_str(b, &asset)
		}
		strings.write_string(b, `]}}`)
	case .Unload:
		strings.write_string(b, `{"Unload":`)
		json_write_roc_str(b, &command.payload.unload)
		strings.write_byte(b, '}')
	case .Copy:
		json_key(b, "Copy", first = true)
		json_write_private(b, &command.payload.copy, hide_private)
		strings.write_byte(b, '}')
	case .SaveValue:
		save := &command.payload.save_value
		json_key(b, "SaveValue", first = true)
		json_key(b, "key", first = true)
		json_write_roc_str(b, &save.key)
		if hide_private {
			json_key(b, "bytes")
			strings.write_int(b, len(roc_str_string(&save.value)))
		} else {
			json_key(b, "value")
			json_write_roc_str(b, &save.value)
		}
		strings.write_string(b, "}}")
	case .RemoveValue:
		json_key(b, "RemoveValue", first = true)
		json_write_roc_str(b, &command.payload.remove_value)
		strings.write_byte(b, '}')
	case .Restart:
		json_key(b, "Restart", first = true)
		if hide_private {
			json_key(b, "args", first = true)
			strings.write_int(b, int(command.payload.restart.length))
			strings.write_byte(b, '}')
		} else {
			json_write_list(b, command.payload.restart, json_write_roc_str)
		}
		strings.write_byte(b, '}')
	case .CheckFolder:
		json_key(b, "CheckFolder", first = true)
		json_write_private(b, &command.payload.check_folder, hide_private)
		strings.write_byte(b, '}')
	case .ChooseFolder:
		choose := &command.payload.choose_folder
		json_key(b, "ChooseFolder", first = true)
		json_key(b, "title", first = true)
		json_write_private(b, &choose.title, hide_private)
		json_key(b, "start")
		json_write_private(b, &choose.start, hide_private)
		strings.write_string(b, "}}")
	case .MakeProject:
		project := &command.payload.make_project
		json_key(b, "MakeProject", first = true)
		json_key(b, "folder", first = true)
		json_write_private(b, &project.folder, hide_private)
		json_key(b, "name")
		json_write_private(b, &project.name, hide_private)
		json_key(b, "engine")
		switch project.engine.tag {
		case .Released:
			json_write_string(b, "Released")
		case .Local:
			json_key(b, "Local", first = true)
			json_write_private(b, &project.engine.payload.local, hide_private)
			strings.write_byte(b, '}')
		}
		strings.write_string(b, "}}")
	case .SavePrefab:
		save := &command.payload.save_prefab
		json_key(b, "SavePrefab", first = true)
		json_key(b, "prefab", first = true)
		json_write_roc_str(b, &save.prefab)
		json_key(b, "edits")
		json_write_list(b, save.edits, json_write_save_edit)
		strings.write_string(b, "}}")
	case .Log:
		strings.write_string(b, `{"Log":`)
		json_write_roc_str(b, &command.payload.log)
		strings.write_byte(b, '}')
	case .Play:
		play := &command.payload.play
		json_key(b, "Play", first = true)
		json_key(b, "sound", first = true)
		strings.write_u64(b, u64(play.sound))
		json_key(b, "gain")
		json_write_f32(b, play.gain)
		json_key(b, "pitch")
		json_write_f32(b, play.pitch)
		json_key(b, "at")
		json_write_place(b, &play.at)
		strings.write_string(b, "}}")
	case .Burst:
		json_key(b, "Burst", first = true)
		json_key(b, "emitter", first = true)
		strings.write_u64(b, command.payload.burst.emitter)
		json_key(b, "count")
		strings.write_u64(b, u64(command.payload.burst.count))
		strings.write_string(b, "}}")
	case .TellBytes:
		tell := &command.payload.tell_bytes
		json_key(b, "TellBytes", first = true)
		json_key(b, "port", first = true)
		json_write_roc_str(b, &tell.port)
		json_key(b, "bytes")
		if hide_private {
			strings.write_int(b, int(tell.bytes.length))
		} else {
			json_write_bytes(b, tell.bytes.elements[:tell.bytes.length])
		}
		strings.write_string(b, "}}")
	case .OpenLink:
		json_key(b, "OpenLink", first = true)
		json_write_roc_str(b, &command.payload.open_link)
		strings.write_byte(b, '}')
	case .Tell:
		tell := &command.payload.tell
		json_key(b, "Tell", first = true)
		json_key(b, "port", first = true)
		json_write_roc_str(b, &tell.port)
		json_key(b, "msg")
		json_write_roc_str(b, &tell.msg)
		strings.write_string(b, "}}")
	}
}

json_write_save_edit :: proc(b: ^strings.Builder, edit: ^Save_Prefab_Edit) {
	switch edit.tag {
	case .SetFields:
		json_key(b, "SetFields", first = true)
		json_write_save_fields(b, &edit.payload.set_fields)
	case .AddNode:
		add := &edit.payload.add_node
		json_key(b, "AddNode", first = true)
		json_key(b, "node", first = true)
		json_write_save_node(b, &add.node)
		json_write_save_spot(b, add.parent, add.place)
	case .DeleteNode:
		json_key(b, "DeleteNode", first = true)
		strings.write_u64(b, edit.payload.delete_node)
	case .MoveNode:
		move := edit.payload.move_node
		json_key(b, "MoveNode", first = true)
		json_key(b, "id", first = true)
		strings.write_u64(b, move.id)
		json_write_save_spot(b, move.parent, move.place)
	}
	strings.write_byte(b, '}')
}

// Ends the object that holds the node or its id.
json_write_save_spot :: proc(b: ^strings.Builder, parent: Save_Prefab_Parent, place: Save_Prefab_Place) {
	json_key(b, "parent")
	switch parent.tag {
	case .TopLevel:
		json_write_tag(b, parent.tag)
	case .Under:
		json_key(b, "Under", first = true)
		strings.write_u64(b, parent.payload.under)
		strings.write_byte(b, '}')
	}
	json_key(b, "place")
	switch place.tag {
	case .First, .Last:
		json_write_tag(b, place.tag)
	case .After:
		json_key(b, "After", first = true)
		strings.write_u64(b, place.payload.after)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_save_node :: proc(b: ^strings.Builder, node: ^Save_Prefab_Node) {
	json_key(b, "id", first = true)
	strings.write_u64(b, node.id)
	json_key(b, "name")
	json_write_roc_str(b, &node.name)
	json_key(b, "tags")
	json_write_list(b, node.tags, json_write_roc_str)
	json_key(b, "properties")
	json_write_list(b, node.properties, json_write_prefab_property)
	json_key(b, "pos")
	json_write_vec3(b, node.pos)
	json_key(b, "rot")
	json_write_quat(b, node.rot)
	json_key(b, "scale")
	json_write_vec3(b, node.scale)
	json_key(b, "kind")
	json_write_prefab_kind(b, &node.kind)
	strings.write_byte(b, '}')
}

json_write_prefab_property :: proc(b: ^strings.Builder, property: ^Prefab_Property_Entry) {
	json_key(b, "name", first = true)
	json_write_roc_str(b, &property.name)
	json_key(b, "value")
	value := &property.value
	switch value.tag {
	case .Bool:
		json_key(b, "Bool", first = true)
		strings.write_string(b, "true" if value.payload.bool else "false")
	case .I64:
		json_key(b, "I64", first = true)
		strings.write_i64(b, value.payload.i64)
	case .F32:
		json_key(b, "F32", first = true)
		json_write_f32(b, value.payload.f32)
	case .Str:
		json_key(b, "Str", first = true)
		json_write_roc_str(b, &value.payload.str)
	case .Vec3:
		json_key(b, "Vec3", first = true)
		json_write_vec3(b, value.payload.vec3)
	case .Rgba:
		json_key(b, "Rgba", first = true)
		json_write_rgba(b, value.payload.rgba)
	case .Asset:
		json_key(b, "Asset", first = true)
		json_write_roc_str(b, &value.payload.asset)
	}
	strings.write_string(b, "}}")
}

json_write_prefab_kind :: proc(b: ^strings.Builder, kind: ^Prefab_Kind) {
	look :: proc(b: ^strings.Builder, tint, glow: Rgb, casts_shadow: bool) {
		json_key(b, "tint")
		json_write_rgb(b, tint)
		json_key(b, "glow")
		json_write_rgb(b, glow)
		json_key(b, "casts_shadow")
		strings.write_string(b, "true}" if casts_shadow else "false}")
	}
	switch kind.tag {
	case .Group, .Marker:
		json_write_tag(b, kind.tag)
		return
	case .Prefab:
		json_key(b, "Prefab", first = true)
		json_write_roc_str(b, &kind.payload.prefab)
	case .Scatter:
		k := &kind.payload.scatter
		json_key(b, "Scatter", first = true)
		json_key(b, "scatter", first = true)
		json_write_roc_str(b, &k.scatter)
		look(b, k.tint, k.glow, k.casts_shadow)
	case .Draw:
		k := &kind.payload.draw
		json_key(b, "Draw", first = true)
		json_key(b, "mesh", first = true)
		json_write_roc_str(b, &k.mesh)
		look(b, k.tint, k.glow, k.casts_shadow)
	case .Light:
		json_key(b, "Light", first = true)
		json_write_light(b, &kind.payload.light)
	case .Collider:
		shape := &kind.payload.collider
		json_key(b, "Collider", first = true)
		switch shape.tag {
		case .Box:
			json_key(b, "Box", first = true)
			json_write_vec3(b, shape.payload.box)
		case .Sphere:
			json_key(b, "Sphere", first = true)
			json_write_f32(b, shape.payload.sphere)
		case .Capsule:
			json_key(b, "Capsule", first = true)
			json_key(b, "radius", first = true)
			json_write_f32(b, shape.payload.capsule.radius)
			json_key(b, "half_height")
			json_write_f32(b, shape.payload.capsule.half_height)
			strings.write_byte(b, '}')
		}
		strings.write_byte(b, '}')
	case .Speaker:
		k := &kind.payload.speaker
		json_key(b, "Speaker", first = true)
		json_key(b, "sound", first = true)
		json_write_roc_str(b, &k.sound)
		json_key(b, "gain")
		json_write_f32(b, k.gain)
		json_key(b, "pitch")
		json_write_f32(b, k.pitch)
		json_key(b, "range")
		json_write_f32(b, k.range)
		json_key(b, "repeat")
		json_write_tag(b, k.repeat)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_save_fields :: proc(b: ^strings.Builder, fields: ^Save_Prefab_Fields) {
	json_key(b, "id", first = true)
	strings.write_u64(b, fields.id)
	json_key(b, "name")
	switch fields.name.tag {
	case .Keep:
		json_write_tag(b, fields.name.tag)
	case .Set:
		json_key(b, "Set", first = true)
		json_write_roc_str(b, &fields.name.payload.set)
		strings.write_byte(b, '}')
	}
	json_key(b, "pos")
	json_write_save_vec3(b, fields.pos)
	json_key(b, "rot")
	switch fields.rot.tag {
	case .Keep:
		json_write_tag(b, fields.rot.tag)
	case .Set:
		json_key(b, "Set", first = true)
		json_write_quat(b, fields.rot.payload.set)
		strings.write_byte(b, '}')
	}
	json_key(b, "scale")
	json_write_save_vec3(b, fields.scale)
	json_key(b, "fields")
	json_write_list(b, fields.fields, json_write_save_field)
	json_key(b, "properties")
	json_write_list(b, fields.properties, json_write_prefab_property)
	strings.write_byte(b, '}')
}

json_write_save_field :: proc(b: ^strings.Builder, field: ^Save_Prefab_Field) {
	json_key(b, fmt.tprint(field.tag), first = true)
	switch field.tag {
	case .CastsShadow:
		strings.write_string(b, "true" if field.payload.casts_shadow else "false")
	case .Color:
		json_write_rgb(b, field.payload.color)
	case .Gain:
		json_write_f32(b, field.payload.gain)
	case .HalfHeight:
		json_write_f32(b, field.payload.half_height)
	case .HalfSize:
		json_write_vec3(b, field.payload.half_size)
	case .Radius:
		json_write_f32(b, field.payload.radius)
	case .Range:
		json_write_f32(b, field.payload.range)
	case .Sound:
		json_write_roc_str(b, &field.payload.sound)
	case .Tint:
		json_write_rgb(b, field.payload.tint)
	}
	strings.write_byte(b, '}')
}

json_write_save_vec3 :: proc(b: ^strings.Builder, field: Save_Prefab_Vec3) {
	switch field.tag {
	case .Keep:
		json_write_tag(b, field.tag)
	case .Set:
		json_key(b, "Set", first = true)
		json_write_vec3(b, field.payload.set)
		strings.write_byte(b, '}')
	}
}

// b holds the elements of a JSON array with no brackets, so the Commands of
// many steps join into one array. starts gets the offset of each Command in b.
json_write_commands :: proc(b: ^strings.Builder, commands: Roc_List(Command), hide_private := false, starts: ^[dynamic]int = nil) {
	for &command in commands.elements[:commands.length] {
		if strings.builder_len(b^) > 0 {
			strings.write_byte(b, ',')
		}
		if starts != nil {
			append(starts, strings.builder_len(b^))
		}
		json_write_command(b, &command, hide_private)
	}
}

json_write_scene :: proc(b: ^strings.Builder, scene: ^Scene) {
	json_key(b, "camera", first = true)
	json_write_camera(b, &scene.camera)
	json_key(b, "nodes")
	json_write_list(b, scene.nodes, json_write_node)
	json_key(b, "cursor")
	json_write_tag(b, scene.cursor)
	json_key(b, "holds_close")
	strings.write_string(b, "true" if scene.holds_close else "false")
	json_key(b, "environment")
	json_write_environment(b, &scene.environment)
	json_key(b, "shadow")
	json_write_shadow(b, &scene.shadow)
	json_key(b, "ui")
	json_write_list(b, scene.ui, json_write_element)
	json_key(b, "queries")
	json_write_list(b, scene.queries, json_write_query)
	json_key(b, "debug")
	json_write_debug(b, &scene.debug)
	json_key(b, "small_scenes")
	json_write_list(b, scene.small_scenes, json_write_small_scene)
	strings.write_byte(b, '}')
}

json_write_small_scene :: proc(b: ^strings.Builder, small: ^Small_Scene) {
	json_key(b, "id", first = true)
	strings.write_u64(b, small.id)
	json_key(b, "camera")
	json_write_camera(b, &small.camera)
	json_key(b, "nodes")
	json_write_list(b, small.nodes, json_write_node)
	json_key(b, "environment")
	json_write_environment(b, &small.environment)
	json_key(b, "update")
	json_write_tag(b, small.update)
	strings.write_byte(b, '}')
}

json_write_debug :: proc(b: ^strings.Builder, debug: ^Debug) {
	json_key(b, "lines", first = true)
	json_write_list(b, debug.lines, json_write_debug_line)
	json_key(b, "texts")
	json_write_list(b, debug.texts, json_write_debug_text)
	json_key(b, "colliders")
	strings.write_string(b, "true" if debug.colliders else "false")
	strings.write_byte(b, '}')
}

json_write_debug_line :: proc(b: ^strings.Builder, line: ^Debug_Line) {
	json_key(b, "from", first = true)
	json_write_vec3(b, line.from)
	json_key(b, "to")
	json_write_vec3(b, line.to)
	json_key(b, "color")
	json_write_rgba(b, line.color)
	json_key(b, "depth")
	json_write_tag(b, line.depth)
	strings.write_byte(b, '}')
}

json_write_debug_text :: proc(b: ^strings.Builder, text: ^Debug_Text) {
	json_key(b, "str", first = true)
	json_write_roc_str(b, &text.str)
	json_key(b, "pos")
	json_write_vec3(b, text.pos)
	json_key(b, "size")
	json_write_f32(b, text.size)
	json_key(b, "color")
	json_write_rgba(b, text.color)
	strings.write_byte(b, '}')
}

json_write_environment :: proc(b: ^strings.Builder, env: ^Environment) {
	json_key(b, "sky", first = true)
	strings.write_u64(b, u64(env.sky))
	json_key(b, "sky_blend")
	json_key(b, "to", first = true)
	strings.write_u64(b, u64(env.sky_blend.to))
	json_key(b, "amount")
	json_write_f32(b, env.sky_blend.amount)
	strings.write_byte(b, '}')
	json_key(b, "clear")
	json_write_rgb(b, env.clear)
	json_key(b, "tone_map")
	json_write_tag(b, env.tone_map)
	json_key(b, "exposure")
	json_write_f32(b, env.exposure)
	json_key(b, "fog")
	json_write_fog(b, &env.fog)
	json_key(b, "bloom")
	json_write_bloom(b, &env.bloom)
	strings.write_byte(b, '}')
}

json_write_fog :: proc(b: ^strings.Builder, fog: ^Fog) {
	json_key(b, "color", first = true)
	json_write_rgb(b, fog.color)
	json_key(b, "start")
	json_write_f32(b, fog.start)
	json_key(b, "end")
	json_write_f32(b, fog.end)
	json_key(b, "amount")
	json_write_f32(b, fog.amount)
	json_key(b, "sky")
	json_write_f32(b, fog.sky)
	strings.write_byte(b, '}')
}

json_write_bloom :: proc(b: ^strings.Builder, bloom: ^Bloom) {
	json_key(b, "strength", first = true)
	json_write_f32(b, bloom.strength)
	json_key(b, "threshold")
	json_write_f32(b, bloom.threshold)
	json_key(b, "knee")
	json_write_f32(b, bloom.knee)
	strings.write_byte(b, '}')
}

json_write_query_results :: proc(b: ^strings.Builder, results: ^Query_Results) {
	json_key(b, "contacts", first = true)
	json_write_list(b, results.contacts, json_write_contact)
	json_key(b, "rays")
	json_write_list(b, results.rays, json_write_ray_hit)
	json_key(b, "overlaps")
	json_write_list(b, results.overlaps, json_write_overlap_hit)
	json_key(b, "draw_rays")
	json_write_list(b, results.draw_rays, json_write_ray_hit)
	json_key(b, "ports")
	json_write_list(b, results.ports, json_write_port_message)
	json_key(b, "port_bytes")
	json_write_list(b, results.port_bytes, json_write_port_bytes)
	json_key(b, "ui")
	json_write_ui_results(b, &results.ui)
	strings.write_byte(b, '}')
}

json_write_ui_results :: proc(b: ^strings.Builder, ui: ^Ui_Results) {
	json_key(b, "over", first = true)
	json_write_ids(b, ui.over)
	json_key(b, "corner")
	json_key(b, "x", first = true)
	json_write_f32(b, ui.corner.x)
	json_key(b, "y")
	json_write_f32(b, ui.corner.y)
	strings.write_byte(b, '}')
	json_key(b, "scroll")
	json_write_list(b, ui.scroll, json_write_scroll_size)
	json_key(b, "drawn")
	json_write_ids(b, ui.drawn)
	strings.write_byte(b, '}')
}

json_write_scroll_size :: proc(b: ^strings.Builder, s: ^Scroll_Size) {
	json_key(b, "id", first = true)
	strings.write_u64(b, s.id)
	json_key(b, "view")
	json_key(b, "width", first = true)
	json_write_f32(b, s.view.width)
	json_key(b, "height")
	json_write_f32(b, s.view.height)
	strings.write_byte(b, '}')
	json_key(b, "content")
	json_key(b, "width", first = true)
	json_write_f32(b, s.content.width)
	json_key(b, "height")
	json_write_f32(b, s.content.height)
	strings.write_string(b, "}}")
}

json_write_camera :: proc(b: ^strings.Builder, camera: ^Scene_Camera) {
	json_key(b, "eye", first = true)
	json_write_vec3(b, camera.eye)
	json_key(b, "target")
	json_write_vec3(b, camera.target)
	json_key(b, "up")
	json_write_vec3(b, camera.up)
	json_key(b, "fov_y")
	json_write_f32(b, camera.fov_y)
	strings.write_byte(b, '}')
}

// Each Pose is local to its Group, as the game wrote it.
json_write_node :: proc(b: ^strings.Builder, node: ^Node) {
	switch node.tag {
	case .Group:
		pose, children := &node.payload.group._0, node.payload.group._1
		json_key(b, "Group", first = true)
		json_key(b, "id", first = true)
		strings.write_u64(b, pose.id)
		json_key(b, "selected")
		strings.write_string(b, "true" if pose.selected else "false")
		json_key(b, "pose")
		json_key(b, "pos", first = true)
		json_write_vec3(b, pose.pos)
		json_key(b, "rot")
		json_write_quat(b, pose.rot)
		strings.write_byte(b, '}')
		json_key(b, "children")
		json_write_list(b, children, json_write_node)
		strings.write_byte(b, '}')
	case .Attach:
		config, children := &node.payload.attach._0, node.payload.attach._1
		json_key(b, "Attach", first = true)
		json_key(b, "draw", first = true)
		strings.write_u64(b, config.draw)
		json_key(b, "joint")
		json_write_roc_str(b, &config.joint)
		json_key(b, "children")
		json_write_list(b, children, json_write_node)
		strings.write_byte(b, '}')
	case .Scatter:
  json_key(b,"Scatter",first=true)
  scatter:=&node.payload.scatter
  json_key(b,"id",first=true); strings.write_u64(b,scatter.id)
  json_key(b,"scatter"); strings.write_u64(b,u64(scatter.scatter))
  json_key(b,"pos"); json_write_vec3(b,scatter.pos)
  json_key(b,"rot"); json_write_quat(b,scatter.rot)
  json_key(b,"tint"); json_write_rgb(b,scatter.tint)
  json_key(b,"glow"); json_write_rgb(b,scatter.glow)
  json_key(b,"casts_shadow"); strings.write_string(b,"true" if scatter.casts_shadow else "false")
  strings.write_byte(b,'}')
	case .Draw:
		json_key(b, "Draw", first = true)
		json_write_draw(b, &node.payload.draw)
	case .Light:
		json_key(b, "Light", first = true)
		json_write_light(b, &node.payload.light)
	case .Collider:
		json_key(b, "Collider", first = true)
		json_write_collider(b, &node.payload.collider)
	case .Speaker:
		json_key(b, "Speaker", first = true)
		json_write_speaker(b, &node.payload.speaker)
	case .Emitter:
		json_key(b, "Emitter", first = true)
		json_write_emitter(b, &node.payload.emitter)
	case .Prefab:
		json_key(b, "Prefab", first = true)
		json_write_prefab(b, &node.payload.prefab)
	}
	strings.write_byte(b, '}')
}

// The placed Prefab as the game sent it, before the Seam expands it.
json_write_prefab :: proc(b: ^strings.Builder, prefab: ^Prefab_Node) {
	json_key(b, "id", first = true)
	strings.write_u64(b, prefab.id)
	json_key(b, "prefab")
	strings.write_u64(b, u64(prefab.prefab))
	json_key(b, "pose")
	json_key(b, "pos", first = true)
	json_write_vec3(b, prefab.pos)
	json_key(b, "rot")
	json_write_quat(b, prefab.rot)
	strings.write_byte(b, '}')
	json_key(b, "scale")
	json_write_vec3(b, prefab.scale)
	json_key(b, "changes")
	json_write_list(b, prefab.changes, json_write_prefab_change)
	strings.write_byte(b, '}')
}

json_write_prefab_change :: proc(b: ^strings.Builder, change: ^Prefab_Change) {
	switch change.tag {
	case .Hide:
		json_key(b, "Hide", first = true)
		json_write_ids(b, change.payload.hide)
	case .Replace:
		json_key(b, "Replace", first = true)
		json_key(b, "path", first = true)
		json_write_ids(b, change.payload.replace._0)
		json_key(b, "node")
		json_write_node(b, &change.payload.replace._1)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_draw :: proc(b: ^strings.Builder, draw: ^Draw) {
	json_key(b, "id", first = true)
	strings.write_u64(b, draw.id)
	json_key(b, "mesh")
	strings.write_u64(b, u64(draw.mesh))
	json_key(b, "pos")
	json_write_vec3(b, draw.pos)
	json_key(b, "scale")
	json_write_vec3(b, draw.scale)
	json_key(b, "rot")
	json_write_quat(b, draw.rot)
	json_key(b, "scale_rot")
	json_write_quat(b, draw.scale_rot)
	json_key(b, "tint")
	json_write_rgb(b, draw.tint)
	json_key(b, "glow")
	json_write_rgb(b, draw.glow)
	json_key(b, "casts_shadow")
	strings.write_string(b, "true" if draw.casts_shadow else "false")
	json_key(b, "pose")
	json_key(b, "clip", first = true)
	strings.write_u64(b, u64(draw.pose.clip))
	json_key(b, "time")
	json_write_f32(b, draw.pose.time)
	json_key(b, "fade_clip")
	strings.write_u64(b, u64(draw.pose.fade_clip))
	json_key(b, "fade_time")
	json_write_f32(b, draw.pose.fade_time)
	json_key(b, "fade")
	json_write_f32(b, draw.pose.fade)
	strings.write_byte(b, '}')
	json_key(b, "ground")
	json_key(b, "feet", first = true)
	json_write_list(b, draw.ground.feet, json_write_roc_str)
	strings.write_byte(b, '}')
	strings.write_byte(b, '}')
}

json_write_collider :: proc(b: ^strings.Builder, collider: ^Collider) {
	json_key(b, "id", first = true)
	strings.write_u64(b, collider.id)
	json_key(b, "pos")
	json_write_vec3(b, collider.pos)
	json_key(b, "rot")
	json_write_quat(b, collider.rot)
	json_key(b, "shape")
	shape := &collider.shape
	switch shape.tag {
	case .Box:
		json_key(b, "Box", first = true)
		json_write_vec3(b, shape.payload.box)
	case .Sphere:
		json_key(b, "Sphere", first = true)
		json_write_f32(b, shape.payload.sphere)
	case .Capsule:
		json_key(b, "Capsule", first = true)
		json_key(b, "radius", first = true)
		json_write_f32(b, shape.payload.capsule.radius)
		json_key(b, "half_height")
		json_write_f32(b, shape.payload.capsule.half_height)
		strings.write_byte(b, '}')
	}
	strings.write_string(b, "}}")
}

json_write_contact :: proc(b: ^strings.Builder, contact: ^Contact) {
	json_key(b, "a", first = true)
	strings.write_u64(b, contact.a)
	json_key(b, "b")
	strings.write_u64(b, contact.b)
	json_key(b, "normal")
	json_write_vec3(b, contact.normal)
	json_key(b, "depth")
	json_write_f32(b, contact.depth)
	strings.write_byte(b, '}')
}

json_write_ray_hit :: proc(b: ^strings.Builder, hit: ^Ray_Hit) {
	json_key(b, "owner", first = true)
	strings.write_u64(b, hit.owner)
	json_key(b, "slot")
	strings.write_u64(b, u64(hit.slot))
	json_key(b, "id")
	strings.write_u64(b, hit.id)
	json_key(b, "point")
	json_write_vec3(b, hit.point)
	json_key(b, "normal")
	json_write_vec3(b, hit.normal)
	json_key(b, "distance")
	json_write_f32(b, hit.distance)
	strings.write_byte(b, '}')
}

json_write_overlap_hit :: proc(b: ^strings.Builder, hit: ^Overlap_Hit) {
	json_key(b, "owner", first = true)
	strings.write_u64(b, hit.owner)
	json_key(b, "slot")
	strings.write_u64(b, u64(hit.slot))
	json_key(b, "id")
	strings.write_u64(b, hit.id)
	strings.write_byte(b, '}')
}

json_write_port_message :: proc(b: ^strings.Builder, m: ^Port_Message) {
	json_write_text_row(b, roc_str_string(&m.port), roc_str_string(&m.msg))
}

json_write_port_bytes :: proc(b: ^strings.Builder, m: ^Port_Bytes) {
	json_write_bytes_row(b, roc_str_string(&m.port), m.bytes.elements[:m.bytes.length])
}

json_write_text_row :: proc(b: ^strings.Builder, port, msg: string) {
	json_key(b, "port", first = true)
	json_write_string(b, port)
	json_key(b, "msg")
	json_write_string(b, msg)
	strings.write_byte(b, '}')
}

json_write_bytes_row :: proc(b: ^strings.Builder, port: string, bytes: []u8) {
	json_key(b, "port", first = true)
	json_write_string(b, port)
	json_key(b, "bytes")
	json_write_bytes(b, bytes)
	strings.write_byte(b, '}')
}

// A list of numbers would be about three times as long.
json_write_bytes :: proc(b: ^strings.Builder, bytes: []u8) {
	strings.write_byte(b, '"')
	base64.encode_into(strings.to_writer(b), bytes)
	strings.write_byte(b, '"')
}

json_write_query :: proc(b: ^strings.Builder, query: ^Query) {
	switch query.tag {
	case .ContactsOf:
		json_key(b, "ContactsOf", first = true)
		strings.write_u64(b, query.payload.contacts_of)
	case .Listen:
		json_key(b, "Listen", first = true)
		json_write_roc_str(b, &query.payload.listen)
	case .Raycast:
		json_key(b, "Raycast", first = true)
		json_write_ray(b, &query.payload.raycast)
	case .DrawRay:
		json_key(b, "DrawRay", first = true)
		json_write_ray(b, &query.payload.draw_ray)
	case .Overlap:
		overlap := &query.payload.overlap
		json_key(b, "Overlap", first = true)
		json_key(b, "owner", first = true)
		strings.write_u64(b, overlap.owner)
		json_key(b, "slot")
		strings.write_u64(b, u64(overlap.slot))
		json_key(b, "shape")
		switch overlap.shape.tag {
		case .Box:
			json_key(b, "Box", first = true)
			json_write_vec3(b, overlap.shape.payload.box)
		case .Sphere:
			json_key(b, "Sphere", first = true)
			json_write_f32(b, overlap.shape.payload.sphere)
		}
		strings.write_byte(b, '}')
		json_key(b, "pos")
		json_write_vec3(b, overlap.pos)
		json_key(b, "exclude")
		json_write_ids(b, overlap.exclude)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_ray :: proc(b: ^strings.Builder, ray: ^Query_Raycast) {
	json_key(b, "owner", first = true)
	strings.write_u64(b, ray.owner)
	json_key(b, "slot")
	strings.write_u64(b, u64(ray.slot))
	json_key(b, "origin")
	json_write_vec3(b, ray.origin)
	json_key(b, "dir")
	json_write_vec3(b, ray.dir)
	json_key(b, "max_distance")
	json_write_f32(b, ray.max_distance)
	json_key(b, "exclude")
	json_write_ids(b, ray.exclude)
	strings.write_byte(b, '}')
}

json_write_light :: proc(b: ^strings.Builder, light: ^Light) {
	switch light.tag {
	case .Ambient:
		json_key(b, "Ambient", first = true)
		json_write_rgb(b, light.payload.ambient)
	case .Directional:
		directional := &light.payload.directional
		json_key(b, "Directional", first = true)
		json_key(b, "dir", first = true)
		json_write_vec3(b, directional.dir)
		json_key(b, "color")
		json_write_rgb(b, directional.color)
		json_key(b, "shadow")
		strings.write_string(b, "true" if directional.shadow else "false")
		strings.write_byte(b, '}')
	case .Point:
		point := &light.payload.point
		json_key(b, "Point", first = true)
		json_key(b, "pos", first = true)
		json_write_vec3(b, point.pos)
		json_key(b, "color")
		json_write_rgb(b, point.color)
		json_key(b, "range")
		json_write_f32(b, point.range)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_speaker :: proc(b: ^strings.Builder, speaker: ^Speaker) {
	json_key(b, "id", first = true)
	strings.write_u64(b, speaker.id)
	json_key(b, "sound")
	strings.write_u64(b, u64(speaker.sound))
	json_key(b, "gain")
	json_write_f32(b, speaker.gain)
	json_key(b, "pitch")
	json_write_f32(b, speaker.pitch)
	json_key(b, "at")
	json_write_place(b, &speaker.at)
	json_key(b, "repeat")
	json_write_tag(b, speaker.repeat)
	strings.write_byte(b, '}')
}

json_write_place :: proc(b: ^strings.Builder, place: ^Place) {
	switch place.tag {
	case .Here:
		json_write_tag(b, place.tag)
	case .At:
		json_key(b, "At", first = true)
		json_key(b, "pos", first = true)
		json_write_vec3(b, place.payload.at.pos)
		json_key(b, "range")
		json_write_f32(b, place.payload.at.range)
		strings.write_string(b, "}}")
	}
}

json_write_element :: proc(b: ^strings.Builder, element: ^Element) {
	switch element.tag {
	case .Panel:
		config, children := &element.payload.panel._0, element.payload.panel._1
		json_key(b, "Panel", first = true)
		json_key(b, "config", first = true)
		json_write_panel_config(b, config)
		json_key(b, "children")
		json_write_list(b, children, json_write_element)
		strings.write_byte(b, '}')
	case .Text:
		text := &element.payload.text
		json_key(b, "Text", first = true)
		json_key(b, "str", first = true)
		json_write_roc_str(b, &text.str)
		json_key(b, "size")
		json_write_f32(b, text.size)
		json_key(b, "color")
		json_write_rgba(b, text.color)
		json_key(b, "wrap")
		json_write_tag(b, text.wrap)
		json_key(b, "font")
		json_write_tag(b, text.font)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_panel_config :: proc(b: ^strings.Builder, config: ^Panel_Config) {
	json_key(b, "id", first = true)
	strings.write_u64(b, config.id)
	json_key(b, "width")
	json_write_sizing(b, config.width)
	json_key(b, "height")
	json_write_sizing(b, config.height)
	json_key(b, "pad")
	json_key(b, "left", first = true)
	json_write_f32(b, config.pad.left)
	json_key(b, "right")
	json_write_f32(b, config.pad.right)
	json_key(b, "top")
	json_write_f32(b, config.pad.top)
	json_key(b, "bottom")
	json_write_f32(b, config.pad.bottom)
	strings.write_byte(b, '}')
	json_key(b, "gap")
	json_write_f32(b, config.gap)
	json_key(b, "direction")
	json_write_tag(b, config.direction)
	json_key(b, "child_align")
	json_key(b, "x", first = true)
	json_write_tag(b, config.child_align.x)
	json_key(b, "y")
	json_write_tag(b, config.child_align.y)
	strings.write_byte(b, '}')
	json_key(b, "background")
	json_write_rgba(b, config.background)
	json_key(b, "radius")
	json_write_f32(b, config.radius)
	json_key(b, "border")
	json_key(b, "width", first = true)
	json_write_f32(b, config.border.width)
	json_key(b, "color")
	json_write_rgba(b, config.border.color)
	strings.write_byte(b, '}')
	json_key(b, "overflow")
	switch config.overflow.tag {
	case .Visible, .Clip:
		json_write_tag(b, config.overflow.tag)
	case .Scroll:
		json_key(b, "Scroll", first = true)
		json_key(b, "x", first = true)
		json_write_f32(b, config.overflow.payload.scroll.x)
		json_key(b, "y")
		json_write_f32(b, config.overflow.payload.scroll.y)
		strings.write_string(b, "}}")
	}
	json_key(b, "floating")
	switch config.floating.tag {
	case .NoFloat:
		json_write_tag(b, config.floating.tag)
	case .Float:
		float := &config.floating.payload.float
		json_key(b, "Float", first = true)
		json_key(b, "to", first = true)
		json_write_tag(b, float.to)
		json_key(b, "attach")
		json_write_tag(b, float.attach)
		json_key(b, "on")
		json_write_tag(b, float.on)
		json_key(b, "offset")
		json_key(b, "x", first = true)
		json_write_f32(b, float.offset.x)
		json_key(b, "y")
		json_write_f32(b, float.offset.y)
		strings.write_string(b, "}}}")
	}
	json_key(b, "image")
	switch config.image.tag {
	case .NoImage:
		json_write_tag(b, config.image.tag)
	case .Show:
		show := &config.image.payload.show
		json_key(b, "Show", first = true)
		json_key(b, "image", first = true)
		json_write_image(b, &show._0)
		json_key(b, "fit")
		json_write_tag(b, show._1)
		strings.write_string(b, "}}")
	case .SmallScene:
		json_key(b, "SmallScene", first = true)
		strings.write_u64(b, config.image.payload.small_scene)
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, '}')
}

json_write_image :: proc(b: ^strings.Builder, image: ^Image_Ref) {
	json_key(b, "id", first = true)
	strings.write_uint(b, uint(image.id))
	json_key(b, "region")
	switch image.region.tag {
	case .Whole:
		json_write_tag(b, image.region.tag)
	case .Px:
		px := image.region.payload.px
		json_key(b, "Px", first = true)
		json_key(b, "x", first = true)
		strings.write_uint(b, uint(px.x))
		json_key(b, "y")
		strings.write_uint(b, uint(px.y))
		json_key(b, "w")
		strings.write_uint(b, uint(px.w))
		json_key(b, "h")
		strings.write_uint(b, uint(px.h))
		strings.write_string(b, "}}")
	}
	json_key(b, "tint")
	json_write_rgba(b, image.tint)
	json_key(b, "filter")
	json_write_tag(b, image.filter)
	strings.write_byte(b, '}')
}

json_write_sizing :: proc(b: ^strings.Builder, sizing: Sizing) {
	switch sizing.tag {
	case .Fit:
		json_key(b, "Fit", first = true)
		json_write_sizing_range(b, sizing.payload.fit)
	case .Grow:
		json_key(b, "Grow", first = true)
		json_write_sizing_range(b, sizing.payload.grow)
	case .Fixed:
		json_key(b, "Fixed", first = true)
		json_write_f32(b, sizing.payload.fixed)
	case .Percent:
		json_key(b, "Percent", first = true)
		json_write_f32(b, sizing.payload.percent)
	}
	strings.write_byte(b, '}')
}

json_write_sizing_range :: proc(b: ^strings.Builder, r: Sizing_Range) {
	json_key(b, "min", first = true)
	json_write_f32(b, r.min)
	json_key(b, "max")
	json_write_f32(b, r.max)
	strings.write_byte(b, '}')
}

json_write_vec3 :: proc(b: ^strings.Builder, v: Vec3) {
	json_key(b, "x", first = true)
	json_write_f32(b, v.x)
	json_key(b, "y")
	json_write_f32(b, v.y)
	json_key(b, "z")
	json_write_f32(b, v.z)
	strings.write_byte(b, '}')
}

json_write_quat :: proc(b: ^strings.Builder, q: Quat) {
	json_key(b, "x", first = true)
	json_write_f32(b, q.x)
	json_key(b, "y")
	json_write_f32(b, q.y)
	json_key(b, "z")
	json_write_f32(b, q.z)
	json_key(b, "w")
	json_write_f32(b, q.w)
	strings.write_byte(b, '}')
}

json_write_rgb :: proc(b: ^strings.Builder, c: Rgb) {
	json_key(b, "r", first = true)
	json_write_f32(b, c.r)
	json_key(b, "g")
	json_write_f32(b, c.g)
	json_key(b, "b")
	json_write_f32(b, c.b)
	strings.write_byte(b, '}')
}

json_write_rgba :: proc(b: ^strings.Builder, c: Rgba) {
	json_key(b, "r", first = true)
	json_write_f32(b, c.r)
	json_key(b, "g")
	json_write_f32(b, c.g)
	json_key(b, "b")
	json_write_f32(b, c.b)
	json_key(b, "a")
	json_write_f32(b, c.a)
	strings.write_byte(b, '}')
}

// The shortest text that reads back as the same f32. NaN and Inf are not
// JSON numbers, so they are null.
json_write_f32 :: proc(b: ^strings.Builder, v: f32) {
	if math.is_nan(v) || math.is_inf(v) {
		strings.write_string(b, "null")
		return
	}
	buf: [32]u8
	text := string(strconv.write_float(buf[:], f64(v), 'g', -1, 32))
	strings.write_string(b, strings.trim_prefix(text, "+"))
}

json_write_ids :: proc(b: ^strings.Builder, ids: Roc_List(u64)) {
	strings.write_byte(b, '[')
	for id, i in ids.elements[:ids.length] {
		if i > 0 {
			strings.write_byte(b, ',')
		}
		strings.write_u64(b, id)
	}
	strings.write_byte(b, ']')
}

json_write_list :: proc(b: ^strings.Builder, list: Roc_List($T), write: proc(b: ^strings.Builder, value: ^T)) {
	strings.write_byte(b, '[')
	for &value, i in list.elements[:list.length] {
		if i > 0 {
			strings.write_byte(b, ',')
		}
		write(b, &value)
	}
	strings.write_byte(b, ']')
}

// A payload-free tag. The glue enum names are the Vocabulary's tag names.
json_write_tag :: proc(b: ^strings.Builder, tag: $E) {
	strings.write_byte(b, '"')
	fmt.sbprint(b, tag)
	strings.write_byte(b, '"')
}

// The first key opens the object. A tag with a payload is an object with one
// key, so it starts with this too.
json_key :: proc(b: ^strings.Builder, key: string, first := false) {
	strings.write_byte(b, '{' if first else ',')
	strings.write_byte(b, '"')
	strings.write_string(b, key)
	strings.write_string(b, `":`)
}

json_write_shadow :: proc(b: ^strings.Builder, shadow: ^Shadow) {
	json_key(b, "distance", first = true)
	json_write_f32(b, shadow.distance)
	json_key(b, "normal_bias")
	json_write_f32(b, shadow.normal_bias)
	json_key(b, "depth_bias")
	json_write_f32(b, shadow.depth_bias)
	json_key(b, "distribution")
	json_write_f32(b, shadow.distribution)
	json_key(b, "blend")
	json_write_f32(b, shadow.blend)
	json_key(b, "filter")
	json_write_tag(b, shadow.filter)
	strings.write_byte(b, '}')
}

json_write_emitter :: proc(b: ^strings.Builder, e: ^Emitter) {
	json_key(b, "id", first = true)
	strings.write_u64(b, e.id)
	json_key(b, "seed")
	strings.write_u64(b, e.seed)
	json_key(b, "pos")
	json_write_vec3(b, e.pos)
	json_key(b, "velocity")
	json_write_vec3(b, e.velocity)
	json_key(b, "velocity_spread")
	json_write_vec3(b, e.velocity_spread)
	json_key(b, "rate")
	json_write_f32(b, e.rate)
	json_key(b, "lifetime")
	json_write_f32(b, e.lifetime)
	json_key(b, "start_size")
	json_write_f32(b, e.start_size)
	json_key(b, "end_size")
	json_write_f32(b, e.end_size)
	json_key(b, "drag")
	json_write_f32(b, e.drag)
	json_key(b, "acceleration")
	json_write_vec3(b, e.acceleration)
	json_key(b, "spawn_radius")
	json_write_f32(b, e.spawn_radius)
	json_key(b, "swirl")
	json_write_f32(b, e.swirl)
	json_key(b, "outward")
	json_write_f32(b, e.outward)
	json_key(b, "time_scale")
	json_write_f32(b, e.time_scale)
	json_key(b, "start_colour")
	json_write_rgba(b, e.start_colour)
	json_key(b, "end_colour")
	json_write_rgba(b, e.end_colour)
	json_key(b, "image")
	strings.write_u64(b, u64(e.image))
	json_key(b, "blend")
	json_write_tag(b, e.blend)
	strings.write_byte(b, '}')
}
