package engine

// Must match Prefab.node_id in platform/Prefab.roc; both pin the same test
// vectors. Bit 63 marks a Prefab node id, and Id.fresh never sets it.
prefab_node_id :: proc(placed: u64, path: []u64) -> u64 {
	hash := splitmix64(placed)
	for id in path {
		hash = splitmix64(hash ~ id)
	}
	return hash | (1 << 63)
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
