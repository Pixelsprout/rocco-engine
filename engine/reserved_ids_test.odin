#+test
package engine

import "core:testing"

RESERVED :: u64(1) << 63

@(test)
test_a_typed_id_with_bit_63_is_found_in_each_kind :: proc(t: ^testing.T) {
	leaves := []Node {
		node_draw({id = RESERVED | 1}),
		node_collider({id = RESERVED | 2}),
		node_speaker({id = RESERVED | 3}),
		{tag = .Emitter, payload = {emitter = {id = RESERVED | 4}}},
	}
	nodes := []Node{node_attach(1, "tip", {node_group(RESERVED | 5, {}, IDENTITY, leaves)})}
	config := ui_default_panel()
	inner := config
	inner.id = RESERVED | 6
	child := []Element{{tag = .Panel, payload = {panel = {_0 = inner}}}}
	ui := []Element{{tag = .Panel, payload = {panel = {_0 = config, _1 = roc_list_view(child)}}}}

	logged: Id_Kinds
	reserved_ids_check(&logged, nodes, ui)
	testing.expect_value(t, logged, ~Id_Kinds{})
}

@(test)
test_id_0_and_an_id_below_bit_63_are_not_reserved :: proc(t: ^testing.T) {
	nodes := []Node{node_draw({id = 0}), node_group(RESERVED - 1, {}, IDENTITY, {node_collider({id = 0})})}
	logged: Id_Kinds
	reserved_ids_check(&logged, nodes, nil)
	testing.expect_value(t, logged, Id_Kinds{})
}

@(test)
test_a_reserved_id_in_a_prefab_replacement_is_found :: proc(t: ^testing.T) {
	changes := []Prefab_Change{{tag = .Replace, payload = {replace = {_0 = roc_list_view([]u64{5}), _1 = node_draw({id = RESERVED})}}}}
	nodes := []Node{node_prefab({id = 7, changes = roc_list_view(changes)})}
	logged: Id_Kinds
	reserved_ids_check(&logged, nodes, nil)
	testing.expect_value(t, logged, Id_Kinds{.Draw})
}

@(test)
test_the_seam_checks_typed_ids_in_a_debug_build_only :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, colliders = {{id = RESERVED | 2, rot = IDENTITY}})
	defer fake_seam_shutdown(&s)
	testing.expect_value(t, s.reserved_logged, Id_Kinds{.Collider} if ODIN_DEBUG else Id_Kinds{})
}
