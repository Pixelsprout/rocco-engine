#+test
package engine

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:testing"

DRAW_RAY_OWNER :: 900

// prefab/outer places prefab/inner at twice its size, with a quarter turn that
// takes +z to +x, inside a Group.
DRAW_RAY_OUTER :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "G", "pos": [0, 1, 0], "group": {}, "children": [
    {"id": "0000000000000002", "name": "Inner", "pos": [1, 0, 0], "rot": [0, 0.70710677, 0, 0.70710677], "scale": [2, 2, 2], "prefab": "prefab/inner"}
  ]}
]}`
DRAW_RAY_INNER :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000007", "name": "triangle", "pos": [0, 0, 1], "draw": {"mesh": "mesh/triangle"}}
]}`
// The mesh shows up to 10 m away.
DRAW_RAY_LOD :: `{"tiers": [{"mesh": "mesh/triangle", "until": 10}]}`
DRAW_RAY_LEAF_MATERIALS :: `"materials":[{"alphaMode":"MASK","doubleSided":true}],`

test_draw_ray :: proc(origin, dir: [3]f32, max_distance: f32 = 100, slot: u32 = 0, exclude: []u64 = nil) -> Query {
	query := test_ray(DRAW_RAY_OWNER, slot, origin, dir, max_distance, exclude)
	query.tag = .DrawRay
	return query
}

// The mesh triangle has its corners at (0, 0, 0), (1, 0, 0) and (0, 1, 0), and
// faces +z.
draw_ray_assets_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/triangle.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/leaf.glb"] = triangle_glb(MATERIAL_PRIMITIVES, extra = DRAW_RAY_LEAF_MATERIALS)
	files["meshes/strip.glb"] = SKINNED_GLB
	files["lods/triangle.json"] = transmute([]byte)string(DRAW_RAY_LOD)
	files["prefabs/outer.json"] = transmute([]byte)string(DRAW_RAY_OUTER)
	files["prefabs/inner.json"] = transmute([]byte)string(DRAW_RAY_INNER)
	return temp_assets_dir(t, files)
}

draw_ray_node :: proc(id: u64, mesh: u32, pos: Vec3, rot := IDENTITY, scale := Vec3{1, 1, 1}) -> Node {
	return node_draw({id = id, mesh = mesh, pos = pos, rot = rot, scale = scale, scale_rot = IDENTITY})
}

draw_ray_cube :: proc(id: u64, pos: Vec3) -> Node {
	return draw_ray_node(id, u32(Primitive.Cube), pos)
}

draw_ray_ids :: proc(hits: []Ray_Hit) -> []u64 {
	ids := make([]u64, len(hits), context.temp_allocator)
	for hit, i in hits {
		ids[i] = hit.id
	}
	return ids
}

// The answers to the queries, against a Scene of nodes, as step gets them.
draw_ray_hits :: proc(s: ^Seam, nodes: []Node, queries: ..Query) -> []Ray_Hit {
	// With no draws, view adds a Draw at the origin.
	// A later step of the test draws them again, so they must outlive this call.
	g_fake.draws = slice.clone([]Draw{{pos = {0, -1000, 0}}}, context.temp_allocator)
	g_fake.nodes = slice.clone(nodes, context.temp_allocator)
	g_fake.queries = queries
	seam_step(s, {}, 1.0 / 60)
	g_fake.queries = nil
	seam_step(s, {}, 1.0 / 60)
	return g_fake.draw_rays[:g_fake.draw_rays_len]
}

expect_draw_hit :: proc(t: ^testing.T, hits: []Ray_Hit, id: u64, point, normal: [3]f32, distance: f32, loc := #caller_location) {
	if !testing.expect_value(t, len(hits), 1, loc = loc) {
		return
	}
	hit := hits[0]
	testing.expect_value(t, hit.owner, DRAW_RAY_OWNER, loc = loc)
	testing.expect_value(t, hit.id, id, loc = loc)
	expect_v3_near(t, vec3_array(hit.point), point, loc = loc)
	expect_v3_near(t, vec3_array(hit.normal), normal, loc = loc)
	testing.expectf(t, abs(hit.distance - distance) < EPS, "distance %v, want %v", hit.distance, distance, loc = loc)
}

// The turn takes +z to +x and +x to -z, so the corners are at (10, 0, 0),
// (10, 0, -4) and (10, 2, 0).
@(test)
test_draw_ray_hits_a_scaled_and_turned_mesh :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	mesh := fake_step_with(&s, fake_load("room", "mesh/triangle"))[0].id
	draw := draw_ray_node(7, mesh, {10, 0, 0}, quat_yaw(math.PI / 2), {4, 2, 1})

	hits := draw_ray_hits(&s, {draw}, test_draw_ray({15, 0.5, -2}, {-3, 0, 0}))

	expect_draw_hit(t, hits, 7, {10, 0.5, -2}, {1, 0, 0}, 5)
}

// The corners are at (3, 1, 10), (3, 1, 8) and (3, 3, 10) in the world.
@(test)
test_draw_ray_gives_the_node_id_of_a_mesh_in_a_nested_prefab :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	outer := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/outer")), "prefab/outer")

	hits := draw_ray_hits(&s, {expand_placed(40, outer, pos = {0, 0, 10})}, test_draw_ray({8, 1.5, 9.5}, {-1, 0, 0}))

	expect_draw_hit(t, hits, prefab_node_id(40, {1, 2, 7}), {3, 1.5, 9.5}, {1, 0, 0}, 5)
}

// The cubes are 1 m wide, so 1 m is free between them.
@(test)
test_draw_ray_goes_through_the_gap_between_two_meshes :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	pair := []Node{draw_ray_cube(1, {-1, 0, 0}), draw_ray_cube(2, {1, 0, 0})}
	down := [3]f32{0, 0, -1}

	testing.expect_value(t, len(draw_ray_hits(&s, pair, test_draw_ray({0, 0, 5}, down))), 0)
	behind := []Node{pair[0], pair[1], draw_ray_cube(3, {0, 0, -4})}
	expect_draw_hit(t, draw_ray_hits(&s, behind, test_draw_ray({0, 0, 5}, down)), 3, {0, 0, -3.5}, {0, 0, 1}, 8.5)
	expect_draw_hit(t, draw_ray_hits(&s, behind, test_draw_ray({1, 0, 5}, down)), 2, {1, 0, 0.5}, {0, 0, 1}, 4.5)
}

@(test)
test_draw_ray_misses_a_mesh_whose_box_it_crosses :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	mesh := fake_step_with(&s, fake_load("room", "mesh/triangle"))[0].id
	hits := draw_ray_hits(&s, {draw_ray_node(7, mesh, {})}, test_draw_ray({0.9, 0.9, 5}, {0, 0, -1}))
	testing.expect_value(t, len(hits), 0)
}

@(test)
test_draw_ray_gives_the_nearest_draw_in_any_order :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	near, far := draw_ray_cube(1, {0, 0, 0}), draw_ray_cube(2, {0, 0, -3})
	ray := test_draw_ray({0, 0, 5}, {0, 0, -1})
	testing.expect(t, slice.equal(draw_ray_ids(draw_ray_hits(&s, {near, far}, ray)), []u64{1}))
	testing.expect(t, slice.equal(draw_ray_ids(draw_ray_hits(&s, {far, near}, ray)), []u64{1}))
}

@(test)
test_draw_ray_stops_at_its_max_distance :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	cube := []Node{draw_ray_cube(1, {0, 0, 0})}
	testing.expect_value(t, len(draw_ray_hits(&s, cube, test_draw_ray({0, 0, 5}, {0, 0, -1}, 4.4))), 0)
	testing.expect_value(t, len(draw_ray_hits(&s, cube, test_draw_ray({0, 0, 5}, {0, 0, -1}, 4.6))), 1)
}

@(test)
test_draw_ray_skips_its_owner_and_the_excluded_draws :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	row := []Node{draw_ray_cube(DRAW_RAY_OWNER, {0, 0, 2}), draw_ray_cube(1, {0, 0, 0}), draw_ray_cube(2, {0, 0, -2})}
	hits := draw_ray_hits(&s, row, test_draw_ray({0, 0, 5}, {0, 0, -1}), test_draw_ray({0, 0, 5}, {0, 0, -1}, slot = 1, exclude = {1}))
	testing.expect(t, slice.equal(draw_ray_ids(hits), []u64{1, 2}))
	testing.expect_value(t, hits[1].slot, 1)
}

@(test)
test_draw_ray_hits_a_back_face_only_where_it_draws :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	lines := fake_step_with(&s, fake_load("room", "mesh/triangle", "mesh/leaf"))
	from_behind := test_draw_ray({0.2, 0.2, -5}, {0, 0, 1})

	testing.expect_value(t, len(draw_ray_hits(&s, {draw_ray_node(7, lines[0].id, {})}, from_behind)), 0)
	expect_draw_hit(t, draw_ray_hits(&s, {draw_ray_node(7, lines[1].id, {})}, from_behind), 7, {0.2, 0.2, 0}, {0, 0, -1}, 5)
	// The renderer does not turn the triangles of a mirrored Draw around.
	mirrored := draw_ray_node(7, lines[0].id, {}, scale = {-1, 1, 1})
	expect_draw_hit(t, draw_ray_hits(&s, {mirrored}, test_draw_ray({-0.2, 0.2, -5}, {0, 0, 1})), 7, {-0.2, 0.2, 0}, {0, 0, -1}, 5)
}

// The strip stands on x from -0.5 to 0.5. At half a second it bends to x -1.5.
@(test)
test_draw_ray_hits_a_skinned_mesh_in_its_pose :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	mesh := fake_step_with(&s, fake_load("room", "mesh/strip"))[0].id
	bent := draw_ray_node(7, mesh, {})
	bent.payload.draw.pose = {clip = g_fake.loaded_clips[0].id, time = 0.5}
	ray := test_draw_ray({-1, 0.9, 5}, {0, 0, -1})

	testing.expect_value(t, len(draw_ray_hits(&s, {draw_ray_node(7, mesh, {})}, ray)), 0)
	expect_draw_hit(t, draw_ray_hits(&s, {bent}, ray), 7, {-1, 0.9, 0}, {0, 0, 1}, 5)
}

@(test)
test_draw_ray_hits_a_lod_set_only_where_the_camera_sees_it :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	lines := fake_step_with(&s, fake_load("room", "lod/triangle", "mesh/triangle"))
	set := []Node{draw_ray_node(7, expand_test_id(t, lines, "lod/triangle"), {})}
	ray := test_draw_ray({0.2, 0.2, 5}, {0, 0, -1})

	g_fake.camera = {eye = {0, 0, 9}, fov_y = math.PI / 3}
	testing.expect_value(t, len(draw_ray_hits(&s, set, ray)), 1)
	g_fake.camera.eye.z = 11
	testing.expect_value(t, len(draw_ray_hits(&s, set, ray)), 0)
}

@(test)
test_draw_ray_reads_the_triangles_once_and_a_later_load_keeps_them :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	mesh := fake_step_with(&s, fake_load("room", "mesh/triangle"))[0].id
	ray := test_draw_ray({0.2, 0.2, 5}, {0, 0, -1})
	past_corner := test_draw_ray({0.9, 0.9, 5}, {0, 0, -1})
	loaded, _ := mesh_lookup(&g_fake.meshes, mesh)
	seam_step(&s, {}, 1.0 / 60)
	testing.expect(t, loaded.triangles.positions == nil, "a game with no DrawRay keeps no triangles")

	testing.expect_value(t, len(draw_ray_hits(&s, {draw_ray_node(7, mesh, {})}, ray)), 1)
	leaf := fake_step_with(&s, fake_load("yard", "mesh/leaf"))[0].id
	os.remove_all(fmt.tprintf("%v/meshes", dir))
	testing.expect_value(t, len(draw_ray_hits(&s, {draw_ray_node(7, mesh, {})}, past_corner)), 0)
	testing.expect_value(t, len(draw_ray_hits(&s, {draw_ray_node(7, leaf, {})}, past_corner)), 0)
	testing.expect_value(t, len(draw_ray_hits(&s, {draw_ray_node(7, leaf, {})}, ray)), 1)
}

// The point is in the box of the triangle, but not in the triangle.
@(test)
test_draw_ray_hits_the_box_of_a_mesh_whose_file_is_gone :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	mesh := fake_step_with(&s, fake_load("room", "mesh/triangle"))[0].id
	os.remove_all(fmt.tprintf("%v/meshes", dir))
	hits := draw_ray_hits(&s, {draw_ray_node(7, mesh, {})}, test_draw_ray({0.9, 0.9, 5}, {0, 0, -1}))
	expect_draw_hit(t, hits, 7, {0.9, 0.9, 0}, {0, 0, 1}, 5)
}
