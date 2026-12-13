## Reads the Prefabs that a Pack loads.
Prefab := [].{

	## The id of the node at `path` in the Prefab placed with id `placed`.
	## The host gives each expanded Draw, Collider and Speaker this id, so a
	## game can name one in a Change or a Query. SplitMix64 folds the placed
	## id and each Path id in order, then sets bit 63, which `Id.fresh`
	## never sets.
	node_id : U64, List(U64) -> U64
	node_id = |placed, path|
		path
			.fold(splitmix(placed), |hash, id| splitmix(hash.bitwise_xor(id)))
			.bitwise_or(reserved_bit)
}

# Keep in step with splitmix64 in engine/prefab_id.odin.
splitmix : U64 -> U64
splitmix = |seed| {
	z = seed.plus_wrap(0x9E3779B97F4A7C15)
	mixed = z.bitwise_xor(z.shr_zf_wrap(30)).times_wrap(0xBF58476D1CE4E5B9)
	mixed_again = mixed.bitwise_xor(mixed.shr_zf_wrap(27)).times_wrap(0x94D049BB133111EB)
	mixed_again.bitwise_xor(mixed_again.shr_zf_wrap(31))
}

reserved_bit : U64
reserved_bit = 9223372036854775808

## The Prefab's own Group, with an empty Path.
expect Prefab.node_id(1, []) == 10451216379200822465

## One Path id.
expect Prefab.node_id(1, [2]) == 13608149317741381227

## Two Path ids.
expect Prefab.node_id(1, [2, 3]) == 15020427595393229491

## The largest placed id and a zero Path id.
expect Prefab.node_id(18446744073709551615, [0]) == 15979346143236747575

## Every node id sets bit 63.
expect {
	ids = [
		Prefab.node_id(0, []),
		Prefab.node_id(1, []),
		Prefab.node_id(1, [2]),
		Prefab.node_id(1, [2, 3]),
		Prefab.node_id(18446744073709551615, [0]),
	]
	ids.all(|id| id.bitwise_and(reserved_bit) == reserved_bit)
}

## The order of the Path ids changes the id.
expect Prefab.node_id(1, [2, 3]) != Prefab.node_id(1, [3, 2])
