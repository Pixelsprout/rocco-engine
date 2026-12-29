package engine

// Must match Prefab.node_id in platform/Prefab.roc; both pin the same test
// vectors. Bit 63 marks a Prefab node id, and Id.fresh never sets it.
prefab_node_id :: proc(placed: u64, path: []u64) -> u64 {
	hash := prefab_hash_start(placed)
	for id in path {
		hash = prefab_hash_step(hash, id)
	}
	return prefab_hash_end(hash)
}

// The fold of prefab_node_id in steps, so a walk down a Prefab hashes each
// Path from its parent's.
prefab_hash_start :: proc(placed: u64) -> u64 {
	return splitmix64(placed)
}

prefab_hash_step :: proc(hash, id: u64) -> u64 {
	return splitmix64(hash ~ id)
}

prefab_hash_end :: proc(hash: u64) -> u64 {
	return hash | RESERVED_ID_BIT
}

// Keep in step with splitmix in platform/Prefab.roc. Odin's u64 arithmetic
// wraps, so it needs no wrapping calls.
@(private = "file")
splitmix64 :: proc(seed: u64) -> u64 {
	z := seed + 0x9E3779B97F4A7C15
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}
