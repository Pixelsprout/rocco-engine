#+test
package engine

import "core:mem"
import "core:os"
import "core:slice"
import "core:testing"

@(test)
test_host_build_with_a_bad_launch_names_the_field_and_keeps_nothing :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	launch := launch_default()
	launch.step_hz = 0
	g_fake = {launch_in = launch, environment = ENVIRONMENT_DEFAULT}
	s: State
	err := memory_init(&s.mem)
	testing.expect_value(t, err, nil)
	defer memory_shutdown(&s.mem)
	// The test runner only logs a leak, so count what the build keeps here.
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	field, rule, ok := host_build_tracked(&s, &track)

	testing.expect(t, !ok)
	testing.expect_value(t, field, "step_hz")
	testing.expect_value(t, rule, LAUNCH_RULE_ZERO)
	testing.expect_value(t, g_fake.inits, 0)
	testing.expect_value(t, len(track.allocation_map), 0)
}

host_build_tracked :: proc(s: ^State, track: ^mem.Tracking_Allocator) -> (field, rule: string, ok: bool) {
	context.allocator = mem.tracking_allocator(track)
	return host_build(s, {assets_dir = NO_ASSETS_DIR}, FAKE_GAME, fake_run_command)
}

// The game's own folder holds an Image coin of 3 by 2. The second folder
// holds another coin, one asset of its own for each kind that a game reads by
// name, and the Prefab that a save changes.
@(test)
test_a_second_assets_folder_adds_its_names_and_takes_the_saves :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	pixels := make([]byte, 3 * 2 * 4, context.temp_allocator)
	own_files := make(map[string][]byte, context.temp_allocator)
	own_files["images/coin.png"] = png_make(3, 2, PNG_RGBA, pixels)
	own := temp_assets_dir(t, own_files)
	defer os.remove_all(own)
	files := make(map[string][]byte, context.temp_allocator)
	files["images/coin.png"] = png_make(1, 1, PNG_RGBA, pixels[:4])
	files["images/gem.png"] = png_make(1, 2, PNG_RGBA, pixels[:8])
	files["meshes/x.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["sound/y.wav"] = wav_make(1, {0, 8192, 16384})
	files["prefabs/yard.json"] = transmute([]byte)string(PREFAB_SAVE_YARD)
	project := temp_assets_dir(t, files)
	defer os.remove_all(project)
	launch := launch_default()
	launch.assets = roc_str_from_slice(project)
	s: State
	fake_host_init(&s, mode = .Lockstep, launch = launch, assets_dir = own, init_commands = {fake_load("all", "image/coin", "image/gem", "sound/y", "prefab/yard")})
	defer fake_host_destroy(&s)
	platform := fake_platform(s.clock.fixed_dt)

	testing.expectf(t, slice.equal(g_fake.launch_assets, []string{"image/coin"}), "launch got %v", g_fake.launch_assets)
	testing.expectf(t, slice.equal(g_fake.assets, []string{"image/coin", "mesh/x", "sound/y", "image/gem", "prefab/yard"}), "init got %v", g_fake.assets)

	frame_run(&s, platform)
	testing.expect_value(t, len(g_fake.loaded_manifest), 5)
	for line in g_fake.loaded_manifest {
		testing.expectf(t, line.id != 0, "%v did not load", line.name)
	}
	coin, _ := image_table_find(s.packs.images, "image/coin")
	image, _ := image_lookup(s.packs.images, coin)
	testing.expect_value(t, [2]int{int(image.width), int(image.height)}, [2]int{3, 2})

	g_fake.next_commands = {fake_save("prefab/yard")}
	frame_run(&s, platform)
	testing.expect_value(t, prefab_save_file(project, "yard.json"), PREFAB_SAVE_YARD_SAVED)
}
