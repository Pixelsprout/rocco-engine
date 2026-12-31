package engine

import "core:math/linalg"
import "core:mem"
import "core:slice"

// How far past the edge of a triangle a ray still hits it, as a share of the
// edge, so that a ray cannot slip between two triangles that share one.
DRAW_RAY_EDGE :: f32(1e-5)
// A Draw with a scale of 0 on one axis is flat, and this keeps its matrix
// invertible.
DRAW_RAY_FLAT :: f32(1e-6)
// Keeps a ray that rounding puts just outside the sphere of a Draw.
DRAW_RAY_SPHERE_SLACK :: f32(1.01)

// dir is a unit vector, so each distance is in world units. local_origin and
// local_dir are the ray in the space of the Group that the walk is in.
@(private = "file")
Draw_Ray :: struct {
	owner:        u64,
	slot:         u32,
	origin, dir:  [3]f32,
	local_origin: [3]f32,
	local_dir:    [3]f32,
	nearest:      f32,
	exclude:      []u64,
	reached:      [dynamic]Draw_Reached,
	hit:          Ray_Hit,
	ok:           bool,
}

// A Draw whose box the ray enters, at enter.
@(private = "file")
Draw_Reached :: struct {
	draw:           ^Draw,
	mesh:           ^Mesh,
	model, inverse: Mat4,
	enter:          f32,
	side:           [3]f32,
}

// near holds the mesh that each LOD id shows closest to the Camera, or nil.
@(private = "file")
Draw_Ray_Walk :: struct {
	meshes: ^Mesh_Table,
	nodes:  []Node,
	camera: Scene_Camera,
	rays:   []Draw_Ray,
	near:   map[u32]^Mesh,
}

// One RayHit for each DrawRay that hits, in Query order. It tests the box of
// each Draw, then the triangles of the Draws that a ray reaches, nearest
// first. nodes are the expanded nodes of the Scene, with no interpolation.
// Everything it allocates, the result included, comes from the temp allocator,
// but the triangles stay with their meshes.
draw_rays_find :: proc(search: ^Query_Search, packs: ^Packs, nodes: []Node, camera: Scene_Camera, queries: []Query) -> []Ray_Hit {
	allocator := context.temp_allocator
	rays := draw_rays_make(search, queries, allocator)
	if len(rays) == 0 || packs == nil {
		return nil
	}
	// A Load after this keeps the triangles, so its files are not read twice.
	packs.meshes.keep_triangles = true
	walk := Draw_Ray_Walk{meshes = packs.meshes, nodes = nodes, camera = camera, rays = rays, near = make(map[u32]^Mesh, allocator)}
	draw_ray_walk(&walk, nodes, POSE_IDENTITY)

	hits := make([dynamic]Ray_Hit, 0, len(rays), allocator)
	for &ray in rays {
		slice.sort_by(ray.reached[:], proc(a, b: Draw_Reached) -> bool {return a.enter < b.enter})
		for &reached in ray.reached {
			if reached.enter > ray.nearest {
				break
			}
			draw_ray_test(packs, &ray, &reached)
		}
		if ray.ok {
			append(&hits, ray.hit)
		}
	}
	return hits[:]
}

// Leaves out a ray with no direction, one with a NaN or an infinity, and one
// whose owner and slot are taken.
@(private = "file")
draw_rays_make :: proc(search: ^Query_Search, queries: []Query, allocator: mem.Allocator) -> []Draw_Ray {
	rays := make([dynamic]Draw_Ray, allocator)
	asked := make(map[Owner_Slot]struct {}, allocator)
	for query in queries {
		if query.tag != .DrawRay {
			continue
		}
		q := query.payload.draw_ray
		if !query_slot_claim(search, &asked, {.DrawRay, q.owner, q.slot}) {
			continue
		}
		origin, dir := vec3_array(q.origin), vec3_array(q.dir)
		length := v3_length(dir)
		// x - x is 0 only for a finite x.
		if length == 0 || length - length != 0 || origin - origin != 0 {
			continue
		}
		append(
			&rays,
			Draw_Ray {
				owner = q.owner,
				slot = q.slot,
				origin = origin,
				dir = dir / length,
				nearest = q.max_distance,
				exclude = q.exclude.elements[:q.exclude.length],
				reached = make([dynamic]Draw_Reached, allocator),
			},
		)
	}
	return rays[:]
}

// Adds each Draw to each ray that enters its box. world is the Pose of the
// Group or Joint that holds nodes. A Scene can have tens of thousands of Draws
// and a ray reaches few of them, so this takes each ray into the space of the
// Group once, and not each Draw into the world as tree_walk does.
@(private = "file")
draw_ray_walk :: proc(w: ^Draw_Ray_Walk, nodes: []Node, world: Pose) {
	draw_ray_enter(w, world)
	for &node in nodes {
		inner: Pose
		children: []Node
		#partial switch node.tag {
		case .Draw:
			draw_ray_reach(w, &node.payload.draw, world)
			continue
		case .Group:
			group := &node.payload.group
			inner = pose_compose(world, pose_of(group._0.pos, group._0.rot))
			children = group_children(group)
		case .Attach:
			placed: bool
			inner, placed = scene_joint_pose(w.meshes, w.nodes, &node.payload.attach._0)
			if !placed {
				continue
			}
			children = attach_children(&node.payload.attach)
		case:
			continue
		}
		draw_ray_walk(w, children, inner)
		draw_ray_enter(w, world)
	}
}

@(private = "file")
draw_ray_enter :: proc(w: ^Draw_Ray_Walk, world: Pose) {
	back := conj(world.rot)
	for &ray in w.rays {
		ray.local_origin = linalg.quaternion128_mul_vector3(back, ray.origin - world.pos)
		ray.local_dir = linalg.quaternion128_mul_vector3(back, ray.dir)
	}
}

// The sphere test comes first, because it needs no matrix and most Draws fail
// it.
@(private = "file")
draw_ray_reach :: #force_inline proc(w: ^Draw_Ray_Walk, d: ^Draw, world: Pose) {
	mesh, tiers := draw_ray_mesh(w, d)
	if mesh == nil {
		return
	}
	radius := box_reach(mesh.box) * max(abs(d.scale.x), abs(d.scale.y), abs(d.scale.z))
	model, inverse: Mat4
	placed := false
	for &ray in w.rays {
		away := vec3_array(d.pos) - ray.local_origin
		along := linalg.dot(away, ray.local_dir)
		beside := away - ray.local_dir * along
		if along < -radius || along > ray.nearest + radius || linalg.dot(beside, beside) > radius * radius * DRAW_RAY_SPHERE_SLACK {
			continue
		}
		// Id 0 is no id, so it matches no owner.
		if d.id != 0 && (d.id == ray.owner || slice.contains(ray.exclude, d.id)) {
			continue
		}
		if !placed {
			x := draw_transform(d, d, pose_compose(world, pose_of(d.pos, d.rot)), 1)
			if !draw_ray_shown(w, mesh, tiers, x) {
				return
			}
			for &s in x.scale {
				s = s if s != 0 else DRAW_RAY_FLAT
			}
			model = draw_model_matrix(x)
			inverse = linalg.inverse(model)
			placed = true
		}
		enter, side, reaches := ray_box(mesh.box, draw_ray_point(inverse, ray.origin), draw_ray_turn(inverse, ray.dir), ray.nearest)
		if reaches {
			append(&ray.reached, Draw_Reached{draw = d, mesh = mesh, model = model, inverse = inverse, enter = enter, side = side})
		}
	}
}

// The mesh that the Draw shows, and the tiers of a LOD set, which gives its
// nearest mesh tier. nil for a LOD set with no such tier.
@(private = "file")
draw_ray_mesh :: proc(w: ^Draw_Ray_Walk, d: ^Draw) -> (mesh: ^Mesh, tiers: []Lod_Tier) {
	found: bool
	mesh, found = mesh_lookup(w.meshes, d.mesh)
	if !found {
		return &w.meshes.meshes[Primitive.Fallback], nil
	}
	tiers = mesh.lod.tiers
	if len(tiers) == 0 {
		return mesh, nil
	}
	near, known := w.near[d.mesh]
	if !known {
		near, _ = lod_pick(w.meshes, tiers, 0)
		w.near[d.mesh] = near
	}
	return near, tiers
}

// A LOD set draws nothing past its last tier, as the Camera sees it.
@(private = "file")
draw_ray_shown :: proc(w: ^Draw_Ray_Walk, near: ^Mesh, tiers: []Lod_Tier, x: Draw_Transform) -> bool {
	if len(tiers) == 0 {
		return true
	}
	centre := draw_ray_point(draw_model_matrix(x), (near.box.min + near.box.max) * 0.5)
	return lod_distance(v3_length(centre - vec3_array(w.camera.eye)), x.scale, w.camera.fov_y) < tiers[len(tiers) - 1].until
}

// The distance from the origin of the mesh to the far corner of its box.
@(private = "file")
box_reach :: #force_inline proc(box: Box) -> f32 {
	return v3_length(linalg.max(linalg.abs(box.min), linalg.abs(box.max)))
}

// Where the ray enters the box, up to limit. side is the outward normal of
// the face, or zero for a ray that starts inside.
@(private = "file")
ray_box :: proc(box: Box, origin, dir: [3]f32, limit: f32) -> (enter: f32, side: [3]f32, ok: bool) {
	exit := limit
	for axis in 0 ..< 3 {
		if dir[axis] == 0 {
			if origin[axis] < box.min[axis] || origin[axis] > box.max[axis] {
				return
			}
			continue
		}
		near := (box.min[axis] - origin[axis]) / dir[axis]
		far := (box.max[axis] - origin[axis]) / dir[axis]
		if near > far {
			near, far = far, near
		}
		if near > enter {
			enter = near
			side = {}
			side[axis] = -1 if dir[axis] > 0 else 1
		}
		exit = min(exit, far)
	}
	return enter, side, enter <= exit
}

// Tests the triangles in the mesh's own space. The distance along the ray is
// the same there, because the inverse of the model keeps it. A hit at an equal
// distance goes to the lower id.
@(private = "file")
draw_ray_test :: proc(packs: ^Packs, ray: ^Draw_Ray, reached: ^Draw_Reached) {
	d, m := reached.draw, reached.mesh
	triangles, whole := mesh_triangles_of(packs, m)
	if !whole {
		normal := draw_ray_turn(linalg.transpose(reached.inverse), reached.side) if reached.side != {} else -ray.dir
		draw_ray_take(ray, d.id, reached.enter, normal)
		return
	}
	positions := triangles.positions
	if mesh_skinned(m) {
		positions = draw_ray_posed(packs.meshes, d, m, triangles)
	}
	dir := draw_ray_turn(reached.inverse, ray.dir)
	// From the box, not from the eye, because a far origin loses precision.
	origin := draw_ray_point(reached.inverse, ray.origin) + dir * reached.enter
	mirrored := linalg.determinant(linalg.matrix3_from_matrix4_f32(reached.model)) < 0
	for part in draw_ray_parts(d, m) {
		both_sides := part.material.double_sided && part.material.alpha_mode != .Opaque
		for i := part.first; i + 2 < part.first + part.count; i += 3 {
			a := positions[triangles.indices[i]]
			ab, ac := positions[triangles.indices[i + 1]] - a, positions[triangles.indices[i + 2]] - a
			p := linalg.cross(dir, ac)
			// Above 0 where the ray meets the front of the triangle.
			det := linalg.dot(ab, p)
			if det == 0 || !both_sides && (det < 0) != mirrored {
				continue
			}
			from := origin - a
			u := linalg.dot(from, p) / det
			if u < -DRAW_RAY_EDGE || u > 1 + DRAW_RAY_EDGE {
				continue
			}
			q := linalg.cross(from, ab)
			v := linalg.dot(dir, q) / det
			if v < -DRAW_RAY_EDGE || u + v > 1 + DRAW_RAY_EDGE {
				continue
			}
			distance := reached.enter + linalg.dot(ac, q) / det
			if distance < 0 || distance > ray.nearest {
				continue
			}
			normal := linalg.cross(draw_ray_turn(reached.model, ab), draw_ray_turn(reached.model, ac))
			draw_ray_take(ray, d.id, distance, -normal if linalg.dot(normal, ray.dir) > 0 else normal)
		}
	}
}

@(private = "file")
draw_ray_take :: proc(ray: ^Draw_Ray, id: u64, distance: f32, normal: [3]f32) {
	if ray.ok && (distance > ray.nearest || distance == ray.nearest && id >= ray.hit.id) {
		return
	}
	ray.ok = true
	ray.nearest = distance
	ray.hit = {
		owner    = ray.owner,
		slot     = ray.slot,
		id       = id,
		point    = to_vec3(ray.origin + ray.dir * distance),
		normal   = to_vec3(v3_normalize_or_zero(normal)),
		distance = distance,
	}
}

// The corners at the Pose of the Draw, as the skinned shaders place them.
@(private = "file")
draw_ray_posed :: proc(meshes: ^Mesh_Table, d: ^Draw, m: ^Mesh, triangles: ^Mesh_Triangles) -> [][3]f32 {
	joints: [MAX_JOINTS]Mat4
	skin_matrices(meshes, m, d.pose, &joints, draw_ground(d))
	posed := make([][3]f32, len(triangles.positions), context.temp_allocator)
	for position, i in triangles.positions {
		influence := triangles.influences[i]
		for joint, j in influence.joints {
			if influence.weights[j] > 0 {
				posed[i] += draw_ray_point(joints[joint], position) * (f32(influence.weights[j]) / 255)
			}
		}
	}
	return posed
}

// The parts with the alpha mode and the sides that the Draw gives them, which
// decide if a back face draws.
@(private = "file")
draw_ray_parts :: proc(d: ^Draw, m: ^Mesh) -> []Mesh_Part {
	if !surface_has_overrides(d) {
		return m.parts
	}
	parts := slice.clone(m.surface_parts, context.temp_allocator)
	for &part in parts {
		draw_ray_material(&part.material, &d.material)
		slot := part.slot.? or_continue
		for &named in d.slot_materials.elements[:d.slot_materials.length] {
			if u32(slot) == named.slot.source_material {
				draw_ray_material(&part.material, &named.material)
			}
		}
	}
	return parts
}

@(private = "file")
draw_ray_material :: proc(material: ^Material, override: ^Material_Override) {
	for property in override.properties.elements[:override.properties.length] {
		#partial switch property.tag {
		case .DoubleSided:
			material.double_sided = property.payload.double_sided
		case .Alpha:
			switch property.payload.alpha.tag {
			case .Opaque:
				material.alpha_mode = .Opaque
			case .Mask:
				material.alpha_mode = .Mask
			case .Blend:
				material.alpha_mode = .Blend
			}
		}
	}
}

@(private = "file")
draw_ray_point :: #force_inline proc(m: Mat4, point: [3]f32) -> [3]f32 {
	return (m * [4]f32{point.x, point.y, point.z, 1}).xyz
}

@(private = "file")
draw_ray_turn :: #force_inline proc(m: Mat4, v: [3]f32) -> [3]f32 {
	return (m * [4]f32{v.x, v.y, v.z, 0}).xyz
}
