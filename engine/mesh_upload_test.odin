#+test
package engine

import sg "../sokol-odin/sokol/gfx"
import "arenas"
import "core:fmt"
import "core:testing"

BIG_MESH_VERTICES :: 65536
// Together the meshes copy more vertex bytes than the frame arena holds.
BIG_MESH_COUNT :: FRAME_ARENA_RESERVE / (BIG_MESH_VERTICES * size_of(Vertex)) + 4

Mesh_Fake_Buffers :: struct {
	next:  u32,
	empty: int,
}

mesh_fake_create_buffer :: proc(ctx: rawptr, desc: sg.Buffer_Desc) -> sg.Buffer {
	f := (^Mesh_Fake_Buffers)(ctx)
	if desc.data.ptr == nil || desc.data.size == 0 { f.empty += 1 }
	f.next += 1
	return {id = f.next}
}

mesh_fake_destroy_buffer :: proc(_: rawptr, _: sg.Buffer) {}

@(test)
test_a_first_frame_upload_bigger_than_the_frame_arena_leaves_it_untouched :: proc(t: ^testing.T) {
	frame: arenas.Arena
	testing.expect_value(t, arenas.init_static(&frame, FRAME_ARENA_RESERVE), nil)
	defer arenas.destroy(&frame)
	context.temp_allocator = arenas.allocator(&frame)
	table: Mesh_Table
	mesh_table_init(&table, len(Primitive) + BIG_MESH_COUNT, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	f: Mesh_Fake_Buffers
	table.gpu = {&f, mesh_fake_create_buffer, mesh_fake_destroy_buffer}
	for i in 0 ..< BIG_MESH_COUNT {
		data := Mesh_Data{vertices = make([]Vertex, BIG_MESH_VERTICES), indices = make([]u16, 3)}
		if i % 2 == 1 { data.influences = make([]Influence, BIG_MESH_VERTICES) }
		_, ok := mesh_table_add(&table, fmt.aprintf("mesh/big-%v", i), data)
		testing.expect(t, ok)
	}
	before := frame.total_used
	mesh_table_upload(&table)
	testing.expect_value(t, frame.total_used, before)
	testing.expect_value(t, f.empty, 0)
	testing.expect_value(t, int(f.next), 3 * (len(Primitive) + BIG_MESH_COUNT))
}

@(test)
test_a_cutout_texture_upload_leaves_the_frame_arena_untouched :: proc(t: ^testing.T) {
	frame: arenas.Arena
	testing.expect_value(t, arenas.init_static(&frame, FRAME_ARENA_RESERVE), nil)
	defer arenas.destroy(&frame)
	context.temp_allocator = arenas.allocator(&frame)
	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	f: Texture_Fake_GPU
	texture_fake_init(&table.texture_cache, &f)
	defer texture_fake_destroy(&f)
	data := Mesh_Data{textures = make([]Texture, 1)}
	data.textures[0] = texture_test_data(0.5)
	slot, _ := mesh_table_add(&table, fmt.aprintf("mesh/cutout"), data)
	before := frame.total_used
	testing.expect(t, mesh_textures_upload(&table, &table.meshes[slot]))
	testing.expect_value(t, frame.total_used, before)
	mesh_table_remove(&table, slot)
}
