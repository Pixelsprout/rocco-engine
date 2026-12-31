package engine

import "core:math/linalg"
import "core:mem"
import "system"

// Mixed into each Position key, so that it differs from every hash of
// prefab_node_id, which can start from the same id.
POSITION_KEY_SALT :: 0x5CE4E1D5A7B3C96F
POSE_IDENTITY :: Pose {
	rot = 1,
}
WALK_ROOT :: Walk_Parent {
	world       = POSE_IDENTITY,
	scene_world = POSE_IDENTITY,
}

// A position and a rotation. pose_compose uses the rule of Pose.compose in
// packages/linalg, so a Roc test and the host agree on a world Pose.
Pose :: struct {
	pos: [3]f32,
	rot: quaternion128,
}

// The Group or Attach that a Node sits in. A root Node has grouped false.
// An Attach has the draw id and its joint hash, and a Group has joint 0. The
// id of a Group with id 0 is its Position key.
Parent_Id :: struct {
	id:         u64,
	grouped:    bool,
	joint_hash: u64,
}

// The parent Group of the Nodes that a walk visits. world is its world Pose
// for this Frame, after interpolation. scene_world is its world Pose in the
// walked Scene, before interpolation. unpaired is set by the pairing build
// for a duplicate Group id or a Group past the capacity. no_world marks the
// Nodes under an Attach in a walk with no joint proc, whose world Pose is
// not known. anchor is the nearest enclosing Group with a non-zero id, or
// the Attach, and is zero at the root. zero_draws and zero_groups count the
// children with id 0 so far, for their Position keys.
Walk_Parent :: struct {
	id:          Parent_Id,
	anchor:      Parent_Id,
	unpaired:    bool,
	no_world:    bool,
	selected:    bool,
	zero_draws:  u64,
	zero_groups: u64,
	world:       Pose,
	scene_world: Pose,
}

// A Node of the previous Scene to interpolate from: its parent Group id, its
// local Pose and its world Pose in that Scene. Under an Attach the world Pose
// is not known, so no_world is set.
Prev_Pose :: struct {
	parent:   Parent_Id,
	local:    Pose,
	world:    Pose,
	no_world: bool,
}

// Runs for every Node in depth-first pre-order, before a Group's children.
Tree_Visit :: #type proc(walk: ^Tree_Walk, node: ^Node, parent: ^Walk_Parent)
// The world Pose of an Attach's Joint. Not ok omits its children.
Attach_Joint :: #type proc(walk: ^Tree_Walk, config: ^Attach_Config) -> (world: Pose, ok: bool)

// With a pairing, the walk interpolates each Group from its partner in the
// previous Scene. Without one, world and scene_world are the same Pose.
// group_key is the pairing key of the Group that a visit gets. A Group's
// visit sets group_unpaired, and tree_walk moves it to that Group's
// Walk_Parent. An Attach waits in attaches until the caller runs
// tree_walk_attached after the root Nodes.
Tree_Walk :: struct {
	visit:          Tree_Visit,
	pairing:        ^Pairing,
	alpha:          f32,
	data:           rawptr,
	group_key:      u64,
	group_unpaired: bool,
	joint_pose:      Attach_Joint,
	joint_pose_data: rawptr,
	attaches:       [dynamic]Attach_Pending,
}

// Maps the key of each Draw of the previous Scene to its index in prev_draws,
// and the key of each Group to that Group's Pose. A key is the id, or the
// Position key for id 0. Rebuilt every Frame with clear, so the
// maps keep the capacity init reserved. The Group map takes no more than
// group_capacity Groups, so it never grows. The draw map holds an index, not
// the Draw, so its small value keeps the robin hood moves of an insert short.
Pairing :: struct {
	draws:                  map[u64]i32,
	prev_draws:             [dynamic]Prev_Draw,
	groups:                 map[u64]Prev_Pose,
	logged:                 map[u64]struct {},
	capacity:               int,
	group_capacity:         int,
	draws_seen:             int,
	over_capacity_logged:   bool,
	groups_full_logged:     bool,
	group_duplicate_logged: bool,
}

// A Draw of the previous Scene. pairing_draw makes its Pose when it pairs.
Prev_Draw :: struct {
	draw:            ^Draw,
	parent:          Parent_Id,
	parent_unpaired: bool,
}

// The parent is a pointer, because the walk passes it to every visit. Each
// caller loops over the root Nodes itself: a root Draw, Collider or Speaker is
// at its world Pose already, so only the other root Nodes need the walk.
tree_walk :: proc(walk: ^Tree_Walk, nodes: []Node, parent: ^Walk_Parent) {
	for &node in nodes {
		if node.tag == .Group {
			walk.group_key = group_key(&node.payload.group, parent)
		}
		key := walk.group_key
		walk.visit(walk, &node, parent)
		if node.tag == .Attach {
			// Id 0 names no Draw, so the children have no place.
			if node.payload.attach._0.draw == 0 {
				continue
			}
			if walk.attaches == nil {
				walk.attaches = make([dynamic]Attach_Pending, 0, 4, context.temp_allocator)
			}
			append(&walk.attaches, Attach_Pending{attach = &node.payload.attach, selected = parent.selected})
			continue
		}
		if node.tag != .Group {
			continue
		}
		group := &node.payload.group
		g := &group._0
		local := pose_of(g.pos, g.rot)
		child := Walk_Parent {
			id          = {id = key, grouped = true},
			anchor      = parent.anchor,
			unpaired    = walk.group_unpaired,
			no_world    = parent.no_world,
			selected    = parent.selected || g.selected,
			scene_world = pose_under(parent.id.grouped, parent.scene_world, local),
		}
		walk.group_unpaired = false
		if g.id != 0 {
			child.anchor = child.id
		}
		if walk.pairing == nil {
			child.world = child.scene_world
		} else {
			child.world = node_world(pairing_group(walk.pairing, key), parent, local, walk.alpha)
		}
		tree_walk(walk, group_children(group), &child)
	}
}

group_children :: #force_inline proc(group: ^Group) -> []Node {
	return group._1.elements[:group._1.length]
}

// The key that pairs a Draw. It counts a Draw with id 0, so each walk calls it
// once for every Draw, in tree order.
draw_key :: #force_inline proc(d: ^Draw, parent: ^Walk_Parent) -> u64 {
	if d.id != 0 {
		return d.id
	}
	parent.zero_draws += 1
	return position_key(parent.id, parent.zero_draws)
}

@(private = "file")
group_key :: #force_inline proc(g: ^Group, parent: ^Walk_Parent) -> u64 {
	if g._0.id != 0 {
		return g._0.id
	}
	parent.zero_groups += 1
	return position_key(parent.id, parent.zero_groups)
}

// The Position key of ADR 0045 as one hash. A Group with id 0 passes its own
// key down as the parent id, so the key holds each place from the nearest
// Group with an id. Bit 63 keeps it apart from every typed id.
position_key :: proc(parent: Parent_Id, place: u64) -> u64 {
	hash := prefab_hash_start(parent.id ~ POSITION_KEY_SALT)
	hash = prefab_hash_step(hash, parent.joint_hash)
	return prefab_hash_end(prefab_hash_step(hash, place))
}

// The Node's Pose for this Frame. If prev has the same parent Group id, the
// local Pose interpolates and then composes, so a child of a turning Group
// follows an arc. If the parent changed, the two world Poses interpolate.
// With no prev, the Node takes its local Pose under the interpolated parent.
node_world :: #force_inline proc(prev: ^Prev_Pose, parent: ^Walk_Parent, local: Pose, alpha: f32) -> Pose {
	grouped := parent.id.grouped
	switch {
	case prev == nil:
		return pose_under(grouped, parent.world, local)
	case prev.parent == parent.id:
		return pose_under(grouped, parent.world, pose_lerp(prev.local, local, alpha))
	case prev.no_world:
		return pose_under(grouped, parent.world, local)
	case:
		return pose_lerp(prev.world, pose_under(grouped, parent.scene_world, local), alpha)
	}
}

// A root Node's Pose is already in the world, so it skips the arithmetic.
pose_under :: #force_inline proc(grouped: bool, parent, local: Pose) -> Pose {
	if !grouped {
		return local
	}
	return pose_compose(parent, local)
}

pose_compose :: proc(parent, local: Pose) -> Pose {
	return {pos = parent.pos + linalg.quaternion128_mul_vector3(parent.rot, local.pos), rot = parent.rot * local.rot}
}

pose_lerp :: #force_inline proc(a, b: Pose, t: f32) -> Pose {
	return {pos = linalg.lerp(a.pos, b.pos, t), rot = quat_slerp(a.rot, b.rot, t)}
}

pose_of :: #force_inline proc(pos: Vec3, rot: Quat) -> Pose {
	return {pos = vec3_array(pos), rot = quat_of(rot)}
}

// A Group moves and turns a Point and turns a Directional's dir. It does not
// change an Ambient.
light_under :: proc(light: Light, parent: ^Walk_Parent) -> Light {
	if !parent.id.grouped {
		return light
	}
	out := light
	switch light.tag {
	case .Ambient:
	case .Directional:
		dir := linalg.quaternion128_mul_vector3(parent.world.rot, vec3_array(light.payload.directional.dir))
		out.payload.directional.dir = to_vec3(dir)
	case .Point:
		pos := pose_compose(parent.world, {pos = vec3_array(light.payload.point.pos), rot = 1}).pos
		out.payload.point.pos = to_vec3(pos)
	}
	return out
}

// Each Collider of the Scene at its world Pose, in tree order. The Queries
// test these.
scene_colliders :: proc(nodes: []Node, meshes: ^Mesh_Table, allocator: mem.Allocator) -> []Collider {
	// A flat Scene has at most this many Colliders, so it does not grow.
	colliders := make([dynamic]Collider, 0, len(nodes), allocator)
	joints := Scene_Joints{meshes, nodes}
	walk := Tree_Walk {
		visit      = collider_visit,
		data       = &colliders,
		joint_pose      = scene_attach_joint,
		joint_pose_data = &joints,
	}
	root := WALK_ROOT
	// A root Collider is at its world Pose already. It goes straight into the
	// spare capacity, because append costs twice as much here.
	spare := ([^]Collider)(raw_data(colliders))
	count := 0
	for &node, i in nodes {
		#partial switch node.tag {
		case .Collider:
			if count == cap(colliders) {
				non_zero_resize(&colliders, count)
				reserve(&colliders, 2 * count)
				spare = raw_data(colliders)
			}
			spare[count] = node.payload.collider
			count += 1
		case .Group, .Attach:
			non_zero_resize(&colliders, count)
			tree_walk(&walk, nodes[i:i + 1], &root)
			spare, count = raw_data(colliders), len(colliders)
		}
	}
	non_zero_resize(&colliders, count)
	tree_walk_attached(&walk)
	return colliders[:]
}

@(private = "file")
collider_visit :: proc(walk: ^Tree_Walk, node: ^Node, parent: ^Walk_Parent) {
	if node.tag != .Collider {
		return
	}
	c := node.payload.collider
	world := pose_under(parent.id.grouped, parent.scene_world, pose_of(c.pos, c.rot))
	c.pos = to_vec3(world.pos)
	c.rot = to_quat(world.rot)
	append((^[dynamic]Collider)(walk.data), c)
}

pairing_init :: proc(p: ^Pairing, capacity, group_capacity: int, allocator: mem.Allocator) {
	p.capacity = capacity
	p.group_capacity = group_capacity
	p.draws = make(map[u64]i32, allocator)
	map_reserve_unfilled(&p.draws, capacity)
	p.prev_draws = make([dynamic]Prev_Draw, 0, capacity, allocator)
	p.groups = make(map[u64]Prev_Pose, allocator)
	map_reserve_unfilled(&p.groups, group_capacity)
	p.logged = make(map[u64]struct {}, allocator)
}

pairing_destroy :: proc(p: ^Pairing) {
	delete(p.draws)
	delete(p.prev_draws)
	delete(p.groups)
	delete(p.logged)
}

// On a duplicate draw id the first Draw in walk order wins, and each
// duplicate id is logged once per run. On a duplicate Group id the first
// Group wins, and the first duplicate of the run is logged. Past
// group_capacity, the first Groups pair.
pairing_build :: proc(p: ^Pairing, nodes: []Node) {
	clear(&p.draws)
	clear(&p.prev_draws)
	clear(&p.groups)
	p.draws_seen = 0
	walk := Tree_Walk {
		visit = pairing_visit,
		data  = p,
	}
	root := WALK_ROOT
	for &node, i in nodes {
		if node.tag == .Draw {
			pairing_add(p, &node.payload.draw, draw_key(&node.payload.draw, &root), root.id, false)
		} else {
			tree_walk(&walk, nodes[i:i + 1], &root)
		}
	}
	tree_walk_attached(&walk)
	if p.draws_seen > p.capacity && !p.over_capacity_logged {
		p.over_capacity_logged = true
		system.eprintfln("a Scene has %v draws; the pairing map allocates past %v", p.draws_seen, p.capacity)
	}
}

@(private = "file")
pairing_visit :: proc(walk: ^Tree_Walk, node: ^Node, parent: ^Walk_Parent) {
	p := (^Pairing)(walk.data)
	switch node.tag {
	case .Draw:
		pairing_add(p, &node.payload.draw, draw_key(&node.payload.draw, parent), parent.id, parent.unpaired || parent.no_world)
	case .Group:
		g := node.payload.group._0
		if walk.group_key in p.groups {
			// Two Position keys match only under a shared id, which is logged.
			if g.id != 0 && !p.group_duplicate_logged {
				p.group_duplicate_logged = true
				system.eprintfln("two groups share id %v; the first one pairs", g.id)
			}
			walk.group_unpaired = true
			return
		}
		if len(p.groups) == p.group_capacity {
			if !p.groups_full_logged {
				p.groups_full_logged = true
				system.eprintfln("a Scene has more than %v groups; the host pairs the first %v", p.group_capacity, p.group_capacity)
			}
			walk.group_unpaired = true
			return
		}
		local := pose_of(g.pos, g.rot)
		p.groups[walk.group_key] = {parent = parent.id, local = local, world = pose_under(parent.id.grouped, parent.scene_world, local), no_world = parent.no_world}
	case .Scatter, .Attach, .Light, .Collider, .Speaker, .Emitter, .Prefab:
	}
}

// An `in` test and an insert cost less here than map_entry.
pairing_add :: #force_inline proc(p: ^Pairing, d: ^Draw, key: u64, parent: Parent_Id, parent_unpaired: bool) {
	p.draws_seen += 1
	if key in p.draws {
		if d.id != 0 && d.id not_in p.logged {
			p.logged[d.id] = {}
			system.eprintfln("two draws share id %v; the first one pairs", d.id)
		}
		return
	}
	p.draws[key] = i32(len(p.prev_draws))
	append(&p.prev_draws, Prev_Draw{draw = d, parent = parent, parent_unpaired = parent_unpaired})
}

// The previous Draw with this key and its Pose, for a Draw whose parent is
// now. Not paired when the previous Scene has no such Draw, or when the
// parent changed and the previous parent Group did not pair, so its world
// Pose is unknown.
pairing_draw :: #force_inline proc(p: ^Pairing, key: u64, now: Parent_Id) -> (draw: ^Draw, prev: Prev_Pose, paired: bool) {
	index := p.draws[key] or_return
	entry := &p.prev_draws[index]
	prev = {parent = entry.parent, local = pose_of(entry.draw.pos, entry.draw.rot)}
	prev.world = prev.local
	if entry.parent != now && entry.parent.grouped {
		if entry.parent_unpaired {
			return
		}
		prev.world = pose_compose(pairing_group(p, entry.parent.id).world, prev.local)
	}
	return entry.draw, prev, true
}

// nil when the previous Scene has no paired Group with this key.
pairing_group :: proc(p: ^Pairing, key: u64) -> ^Prev_Pose {
	if found, ok := &p.groups[key]; ok {
		return found
	}
	return nil
}
