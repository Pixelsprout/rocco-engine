package engine

import "base:intrinsics"

// One hash of everything the game sent that decides the picture of a Small
// Scene. It reads each field by name, because the padding of a Roc value can
// hold anything. A field of a Node that changes the picture must be here, or
// a change to it leaves the old picture. size is in physical pixels.
small_scene_hash :: proc(scene: ^Small_Scene, size: [2]i32, packs: ^Packs) -> u64 {
	hash := prefab_hash_start(u64(size.x) << 32 | u64(size.y))
	if packs != nil {
		hash_word(&hash, packs.prefab_revision)
		hash_word(&hash, packs.world_revision)
		for part in transmute([4]u64)packs.shader_revision {
			hash_word(&hash, part)
		}
	}
	hash_floats(&hash, scene.camera)
	env := &scene.environment
	hash_word(&hash, u64(env.sky))
	hash_word(&hash, u64(env.tone_map))
	hash_floats(&hash, env.exposure)
	hash_floats(&hash, env.clear)
	hash_floats(&hash, env.fog)
	hash_nodes(&hash, scene.nodes)
	return hash
}

// Small enough to run for each picture in each Frame, so a value goes in as
// one word.
@(private = "file")
hash_word :: #force_inline proc(hash: ^u64, value: u64) {
	hash^ = prefab_hash_step(hash^, value)
}

@(private = "file")
hash_floats :: proc(hash: ^u64, value: $T) where size_of(T) % size_of(u32) == 0, align_of(T) == size_of(u32) {
	for word in transmute([size_of(T) / size_of(u32)]u32)value {
		hash_word(hash, u64(word))
	}
}

@(private = "file")
hash_text :: proc(hash: ^u64, text: ^Roc_Str) {
	s := roc_str_string(text)
	hash_word(hash, u64(len(s)))
	for b in transmute([]u8)s {
		hash_word(hash, u64(b))
	}
}

// The length goes first, so [a] and [b] differ from [a, b].
@(private = "file")
hash_list :: proc(hash: ^u64, list: Roc_List($T), each: proc(hash: ^u64, value: ^T)) {
	hash_word(hash, u64(list.length))
	for &value in list.elements[:list.length] {
		each(hash, &value)
	}
}

@(private = "file")
hash_nodes :: proc(hash: ^u64, nodes: Roc_List(Node)) {
	hash_list(hash, nodes, hash_node)
}

// The Nodes that a Small Scene does not draw add nothing, so a Collider that
// moves costs no picture.
@(private = "file")
hash_node :: proc(hash: ^u64, node: ^Node) {
	hash_word(hash, u64(node.tag))
	switch node.tag {
	case .Draw:
		hash_draw(hash, &node.payload.draw)
	case .Group:
		g := &node.payload.group._0
		hash_word(hash, g.id)
		hash_floats(hash, g.pos)
		hash_floats(hash, g.rot)
		hash_nodes(hash, node.payload.group._1)
	case .Attach:
		hash_word(hash, node.payload.attach._0.draw)
		hash_text(hash, &node.payload.attach._0.joint)
		hash_nodes(hash, node.payload.attach._1)
	case .Light:
		hash_light(hash, &node.payload.light)
	case .Prefab:
		p := &node.payload.prefab
		hash_word(hash, p.id)
		hash_word(hash, u64(p.prefab))
		hash_floats(hash, p.pos)
		hash_floats(hash, p.rot)
		hash_floats(hash, p.scale)
		hash_list(hash, p.changes, hash_change)
	case .Collider, .Speaker, .Emitter, .Scatter:
	}
}

@(private = "file")
hash_change :: proc(hash: ^u64, change: ^Prefab_Change) {
	hash_word(hash, u64(change.tag))
	switch change.tag {
	case .Hide:
		hash_list(hash, change.payload.hide, hash_id)
	case .Replace:
		hash_list(hash, change.payload.replace._0, hash_id)
		hash_node(hash, &change.payload.replace._1)
	}
}

@(private = "file")
hash_id :: proc(hash: ^u64, id: ^u64) {
	hash_word(hash, id^)
}

@(private = "file")
hash_light :: proc(hash: ^u64, light: ^Light) {
	hash_word(hash, u64(light.tag))
	switch light.tag {
	case .Ambient:
		hash_floats(hash, light.payload.ambient)
	case .Directional:
		hash_floats(hash, light.payload.directional.dir)
		hash_floats(hash, light.payload.directional.color)
	case .Point:
		hash_floats(hash, light.payload.point.pos)
		hash_floats(hash, light.payload.point.color)
		hash_floats(hash, light.payload.point.range)
	}
}

@(private = "file")
hash_draw :: proc(hash: ^u64, d: ^Draw) {
	hash_word(hash, d.id)
	hash_word(hash, u64(d.mesh))
	hash_floats(hash, d.pos)
	hash_floats(hash, d.scale)
	hash_floats(hash, d.rot)
	hash_floats(hash, d.scale_rot)
	hash_floats(hash, d.tint)
	hash_floats(hash, d.glow)
	hash_floats(hash, d.pose)
	hash_list(hash, d.ground.feet, hash_text)
	hash_material(hash, &d.material)
	hash_list(hash, d.shader_values, hash_values)
	hash_list(hash, d.materials, proc(hash: ^u64, m: ^Roc_VocabularyNode_Draw_Materials) {
		hash_slot(hash, &m.slot)
		hash_values(hash, &m.values)
	})
	hash_list(hash, d.slot_materials, proc(hash: ^u64, m: ^Roc_VocabularyNode_Draw_SlotMaterials) {
		hash_slot(hash, &m.slot)
		hash_material(hash, &m.material)
	})
}

@(private = "file")
hash_material :: proc(hash: ^u64, m: ^Material_Override) {
	hash_word(hash, u64(m.surface.tag))
	if m.surface.tag == .Surface {
		hash_values(hash, &m.surface.payload.surface)
	}
	hash_list(hash, m.properties, proc(hash: ^u64, property: ^Roc_VocabularyNode_Draw_Material_Properties) {
		hash_floats(hash, surface_reuse_property(property^))
	})
	hash_list(hash, m.textures, proc(hash: ^u64, texture: ^Roc_VocabularyNode_Draw_Material_Textures) {
		hash_word(hash, u64(texture.semantic))
		hash_asset(hash, &texture.image)
	})
}

@(private = "file")
hash_values :: proc(hash: ^u64, values: ^Shader_Values) {
	hash_asset(hash, &values.shader)
	hash_word(hash, u64(values.scope))
	hash_list(hash, values.parameters, proc(hash: ^u64, parameter: ^Roc_VocabularyNode_Draw_Material_Surface_Surface_Parameters) {
		hash_text(hash, &parameter.name)
		hash_word(hash, u64(parameter.value.tag))
		encoded, _ := surface_reuse_value(parameter.value)
		hash_floats(hash, encoded)
	})
	hash_list(hash, values.textures, proc(hash: ^u64, texture: ^Roc_VocabularyNode_Draw_Material_Surface_Surface_Textures) {
		hash_text(hash, &texture.name)
		hash_word(hash, u64(texture.texture.tag))
		switch texture.texture.tag {
		case .Cubemap:
			hash_asset(hash, &texture.texture.payload.cubemap)
		case .Image2D:
			hash_asset(hash, &texture.texture.payload.image2d)
		}
	})
}

@(private = "file")
hash_slot :: proc(hash: ^u64, slot: ^Roc_VocabularyNode_Draw_Materials_Slot) {
	hash_asset(hash, &slot.mesh)
	hash_word(hash, u64(slot.source_material))
}

@(private = "file")
hash_asset :: proc(hash: ^u64, asset: ^$T) where intrinsics.type_has_field(T, "pack") {
	hash_text(hash, &asset.pack)
	hash_text(hash, &asset.asset)
}
