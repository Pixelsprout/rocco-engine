package engine

// Every string in the edits belongs to the Command, which lives until the step ends.
seam_save_prefab :: proc(s: ^Seam, save: ^Save_Prefab_Command) -> Prefab_Save {
	list := save.edits.elements[:save.edits.length]
	edits := make([]Prefab_Edit, len(list), context.temp_allocator)
	for &edit, i in list {
		switch edit.tag {
		case .SetFields:
			edits[i] = save_placement(&edit.payload.set_fields)
		case .AddNode:
			add := &edit.payload.add_node
			edits[i] = Prefab_Add{node = save_node(&add.node), to = save_spot(add.parent, add.place)}
		case .DeleteNode:
			edits[i] = Prefab_Delete(edit.payload.delete_node)
		case .MoveNode:
			move := edit.payload.move_node
			edits[i] = Prefab_Move{id = move.id, to = save_spot(move.parent, move.place)}
		}
	}
	name := roc_str_string(&save.prefab)
	out := Prefab_Save{prefab = roc_str_from_slice(name), result = {tag = .Failed}}
	failed := &out.result.payload.failed
	switch err in prefab_save(s.packs, name, edits) {
	case nil:
		out.result.tag = .Saved
	case Prefab_Save_Not_Loaded:
		failed.tag = .NotLoaded
	case Prefab_Save_Unknown_Node:
		failed^ = {tag = .UnknownNode, payload = {unknown_node = u64(err)}}
	case Prefab_Save_Not_Finite:
		failed^ = {tag = .NotFinite, payload = {not_finite = u64(err)}}
	case Prefab_Save_Duplicate_Id:
		failed^ = {tag = .DuplicateId, payload = {duplicate_id = u64(err)}}
	case Prefab_Save_Unknown_Parent:
		failed^ = {tag = .UnknownParent, payload = {unknown_parent = {id = err.id, parent = err.parent}}}
	case Prefab_Save_Not_Group:
		failed^ = {tag = .NotGroup, payload = {not_group = {id = err.id, parent = err.parent}}}
	case Prefab_Save_Into_Itself:
		failed^ = {tag = .IntoItself, payload = {into_itself = {id = err.id, parent = err.parent}}}
	case Prefab_Save_Contains_Itself:
		failed^ = {tag = .ContainsItself, payload = {contains_itself = {id = err.id, prefab = roc_str_from_slice(err.prefab)}}}
	case Prefab_Save_Bad_Prefab:
		failed^ = {tag = .BadPrefab, payload = {bad_prefab = roc_str_from_slice(string(err))}}
	case Prefab_Save_Not_Supported:
		failed^ = {tag = .NotSupported, payload = {not_supported = roc_str_from_slice(string(err))}}
	case Prefab_Save_Write_Failed:
		failed^ = {tag = .WriteFailed, payload = {write_failed = roc_str_from_slice(string(err))}}
	}
	return out
}

@(private = "file")
save_placement :: proc(fields: ^Save_Prefab_Fields) -> Prefab_Placement {
	p := Prefab_Placement{id = fields.id, pos = save_vec3(fields.pos), scale = save_vec3(fields.scale)}
	if fields.name.tag == .Set {
		p.name = roc_str_string(&fields.name.payload.set)
	}
	if fields.rot.tag == .Set {
		p.rot = save_quat(fields.rot.payload.set)
	}
	p.fields = make([]Prefab_Field, fields.fields.length, context.temp_allocator)
	for &field, i in fields.fields.elements[:fields.fields.length] {
		p.fields[i] = save_field(&field)
	}
	p.properties = save_properties(fields.properties)
	return p
}

@(private = "file")
save_field :: proc(field: ^Save_Prefab_Field) -> Prefab_Field {
	switch field.tag {
	case .CastsShadow:
		return Prefab_Casts_Shadow(field.payload.casts_shadow)
	case .Color:
		return Prefab_Color(save_rgb(field.payload.color))
	case .Gain:
		return Prefab_Gain(field.payload.gain)
	case .HalfHeight:
		return Prefab_Half_Height(field.payload.half_height)
	case .HalfSize:
		return Prefab_Half_Size(vec3_array(field.payload.half_size))
	case .Radius:
		return Prefab_Radius(field.payload.radius)
	case .Range:
		return Prefab_Range(field.payload.range)
	case .Sound:
		return Prefab_Sound(roc_str_string(&field.payload.sound))
	case .Tint:
		return Prefab_Tint(save_rgb(field.payload.tint))
	}
	unreachable()
}

@(private = "file")
save_properties :: proc(list: Roc_List(Prefab_Property_Entry)) -> []Prefab_Property {
	properties := make([]Prefab_Property, list.length, context.temp_allocator)
	for &property, i in list.elements[:list.length] {
		properties[i] = {name = roc_str_string(&property.name), value = save_property(&property.value)}
	}
	return properties
}

@(private = "file")
save_vec3 :: proc(field: Save_Prefab_Vec3) -> Maybe([3]f32) {
	return vec3_array(field.payload.set) if field.tag == .Set else nil
}

@(private = "file")
save_quat :: proc(q: Quat) -> [4]f32 {
	return {q.x, q.y, q.z, q.w}
}

@(private = "file")
save_rgb :: proc(c: Rgb) -> [3]f32 {
	return {c.r, c.g, c.b}
}

@(private = "file")
save_spot :: proc(parent: Save_Prefab_Parent, place: Save_Prefab_Place) -> (spot: Prefab_Spot) {
	if parent.tag == .Under {
		spot.parent = parent.payload.under
	}
	switch place.tag {
	case .First:
		spot.place = Prefab_First{}
	case .Last:
	case .After:
		spot.place = Prefab_After(place.payload.after)
	}
	return
}

@(private = "file")
save_node :: proc(node: ^Save_Prefab_Node) -> Prefab_File_Node {
	tags := make([]string, node.tags.length, context.temp_allocator)
	for &tag, i in node.tags.elements[:node.tags.length] {
		tags[i] = roc_str_string(&tag)
	}
	return {
		id         = node.id,
		name       = roc_str_string(&node.name),
		tags       = tags,
		properties = save_properties(node.properties),
		pos        = vec3_array(node.pos),
		rot        = save_quat(node.rot),
		scale      = vec3_array(node.scale),
		kind       = save_kind(&node.kind),
	}
}

@(private = "file")
save_property :: proc(value: ^Prefab_Property_Entry_Value) -> Prefab_Property_Value {
	switch value.tag {
	case .Bool:
		return value.payload.bool
	case .I64:
		return value.payload.i64
	case .F32:
		return value.payload.f32
	case .Str:
		return roc_str_string(&value.payload.str)
	case .Vec3:
		return vec3_array(value.payload.vec3)
	case .Rgba:
		c := value.payload.rgba
		return [4]f32{c.r, c.g, c.b, c.a}
	case .Asset:
		return Prefab_Asset_Name(roc_str_string(&value.payload.asset))
	}
	unreachable()
}

// The inverse of seam_prefab_kind.
@(private = "file")
save_kind :: proc(kind: ^Prefab_Kind) -> Prefab_File_Kind {
	switch kind.tag {
	case .Group:
		return Prefab_File_Group{}
	case .Marker:
		return Prefab_File_Marker{}
	case .Prefab:
		return Prefab_File_Instance{prefab = roc_str_string(&kind.payload.prefab)}
	case .Scatter:
		k := &kind.payload.scatter
		return Prefab_File_Scatter{scatter = roc_str_string(&k.scatter), tint = save_rgb(k.tint), glow = save_rgb(k.glow), casts_shadow = k.casts_shadow}
	case .Draw:
		k := &kind.payload.draw
		return Prefab_File_Draw{mesh = roc_str_string(&k.mesh), tint = save_rgb(k.tint), glow = save_rgb(k.glow), casts_shadow = k.casts_shadow}
	case .Light:
		light := &kind.payload.light
		switch light.tag {
		case .Ambient:
			return Prefab_File_Light(Prefab_File_Ambient{color = save_rgb(light.payload.ambient)})
		case .Directional:
			l := light.payload.directional
			return Prefab_File_Light(Prefab_File_Directional{dir = vec3_array(l.dir), color = save_rgb(l.color), shadow = l.shadow})
		case .Point:
			l := light.payload.point
			return Prefab_File_Light(Prefab_File_Point{color = save_rgb(l.color), range = l.range})
		}
	case .Collider:
		shape := &kind.payload.collider
		switch shape.tag {
		case .Box:
			return Prefab_File_Collider(Prefab_File_Box{half = vec3_array(shape.payload.box)})
		case .Sphere:
			return Prefab_File_Collider(Prefab_File_Sphere{radius = shape.payload.sphere})
		case .Capsule:
			c := shape.payload.capsule
			return Prefab_File_Collider(Prefab_File_Capsule{radius = c.radius, half_height = c.half_height})
		}
	case .Speaker:
		k := &kind.payload.speaker
		return Prefab_File_Speaker{sound = roc_str_string(&k.sound), gain = k.gain, pitch = k.pitch, range = k.range, repeat = .Loop if k.repeat == .Loop else .Once}
	}
	unreachable()
}
