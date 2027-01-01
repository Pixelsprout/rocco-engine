import Editor

## The values of a node that only its kind has, and its game properties.
Fields := [].{

	## The fields of a kind that a person can change, with their values.
	of : Editor.Kind -> List(Editor.Field)
	of = |kind| match kind {
		Draw({ tint, casts_shadow, .. }) => [Tint(tint), CastsShadow(casts_shadow)]
		Scatter({ tint, casts_shadow, .. }) => [Tint(tint), CastsShadow(casts_shadow)]
		Light(Ambient(color)) => [Color(color)]
		Light(Directional({ color, .. })) => [Color(color)]
		Light(Point({ color, range, .. })) => [Color(color), Range(range)]
		Collider(Box(half)) => [HalfSize(half)]
		Collider(Sphere(radius)) => [Radius(radius)]
		Collider(Capsule({ radius, half_height })) => [Radius(radius), HalfHeight(half_height)]
		Speaker({ sound, gain, range, .. }) => [Sound(sound), Gain(gain), Range(range)]
		Group | Prefab(_) | Marker => []
	}

	## The same kind for a field that it does not have.
	set : Editor.Kind, Editor.Field -> Editor.Kind
	set = |kind, field| match (kind, field) {
		(Draw(draw), Tint(tint)) => Draw({ ..draw, tint })
		(Draw(draw), CastsShadow(casts_shadow)) => Draw({ ..draw, casts_shadow })
		(Scatter(scatter), Tint(tint)) => Scatter({ ..scatter, tint })
		(Scatter(scatter), CastsShadow(casts_shadow)) => Scatter({ ..scatter, casts_shadow })
		(Light(Ambient(_)), Color(color)) => Light(Ambient(color))
		(Light(Directional(sun)), Color(color)) => Light(Directional({ ..sun, color }))
		(Light(Point(lamp)), Color(color)) => Light(Point({ ..lamp, color }))
		(Light(Point(lamp)), Range(range)) => Light(Point({ ..lamp, range }))
		(Collider(Box(_)), HalfSize(half)) => Collider(Box(half))
		(Collider(Sphere(_)), Radius(radius)) => Collider(Sphere(radius))
		(Collider(Capsule(capsule)), Radius(radius)) => Collider(Capsule({ ..capsule, radius }))
		(Collider(Capsule(capsule)), HalfHeight(half_height)) => Collider(Capsule({ ..capsule, half_height }))
		(Speaker(speaker), Sound(sound)) => Speaker({ ..speaker, sound })
		(Speaker(speaker), Gain(gain)) => Speaker({ ..speaker, gain })
		(Speaker(speaker), Range(range)) => Speaker({ ..speaker, range })
		_ => kind
	}

	## The value that the kind has now for the same field.
	current : Editor.Kind, Editor.Field -> Try(Editor.Field, [NotFound])
	current = |kind, field| Fields.of(kind).find_first(|each| is_same(each, field))

	## True for two values of one field.
	is_same : Editor.Field, Editor.Field -> Bool
	is_same = |a, b| match (a, b) {
		(CastsShadow(_), CastsShadow(_)) | (Color(_), Color(_)) | (Gain(_), Gain(_)) | (HalfHeight(_), HalfHeight(_)) | (HalfSize(_), HalfSize(_)) | (Radius(_), Radius(_)) | (Range(_), Range(_)) | (Sound(_), Sound(_)) | (Tint(_), Tint(_)) => True
		_ => False
	}

	## The first property with each name. A game does not read the others.
	in_use : List(Editor.NamedProperty) -> List(Editor.NamedProperty)
	in_use = |properties| properties.fold([], |found, each| if (found.any(|{ name, .. }| name == each.name)) found else found.append(each))

	## The first property with the name of this one, which is the one that a game
	## reads. It is `NotFound` if that one has another type.
	property : List(Editor.NamedProperty), Editor.NamedProperty -> Try(Editor.NamedProperty, [NotFound])
	property = |properties, { name, value }| match properties.find_first(|each| each.name == name) {
		Ok(found) if is_same_type(found.value, value) => Ok(found)
		_ => Err(NotFound)
	}

	## The same properties if `property` finds none.
	set_property : List(Editor.NamedProperty), Editor.NamedProperty -> List(Editor.NamedProperty)
	set_property = |properties, new| match Fields.property(properties, new) {
		Ok(_) => {
			index = properties.find_first_index(|each| each.name == new.name) ?? crash "Fields.set_property: the property is there"
			properties.set(index, new) ?? crash "Fields.set_property: invalid index"
		}
		Err(NotFound) => properties
	}
}

is_same_type : Editor.Property, Editor.Property -> Bool
is_same_type = |a, b| match (a, b) {
	(Bool(_), Bool(_)) | (I64(_), I64(_)) | (F32(_), F32(_)) | (Str(_), Str(_)) | (Vec3(_), Vec3(_)) | (Rgba(_), Rgba(_)) | (Asset(_), Asset(_)) => True
	_ => False
}
