#+test
package engine

import "core:testing"

// The same vectors as the expects in platform/Prefab.roc.
@(test)
test_prefab_node_id_matches_the_roc_vectors :: proc(t: ^testing.T) {
	testing.expect_value(t, prefab_node_id(1, {}), u64(10451216379200822465))
	testing.expect_value(t, prefab_node_id(1, {2}), u64(13608149317741381227))
	testing.expect_value(t, prefab_node_id(1, {2, 3}), u64(15020427595393229491))
	testing.expect_value(t, prefab_node_id(0xFFFFFFFFFFFFFFFF, {0}), u64(15979346143236747575))
}

@(test)
test_prefab_node_id_sets_bit_63 :: proc(t: ^testing.T) {
	ids := []u64 {
		prefab_node_id(0, {}),
		prefab_node_id(1, {}),
		prefab_node_id(1, {2}),
		prefab_node_id(1, {2, 3}),
		prefab_node_id(0xFFFFFFFFFFFFFFFF, {0}),
	}
	for id in ids {
		testing.expectf(t, id & (1 << 63) != 0, "id %x does not set bit 63", id)
	}
}

@(test)
test_prefab_node_id_depends_on_path_order :: proc(t: ^testing.T) {
	testing.expect(t, prefab_node_id(1, {2, 3}) != prefab_node_id(1, {3, 2}))
}
