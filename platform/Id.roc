## Makes the ids of Draws and Groups. Keep one `Ids` in your Model.
Id := [].{

	## A counter of ids. Start from `Id.empty` and keep the value in your Model.
	Ids :: { next : U64 }.{

		## The next id and the counter that follows it. Ids start at 1, never
		## repeat and never set bit 63, which a placed Prefab node uses. A game
		## that keeps its Ids in its Model gets the same ids on every run.
		fresh : Id.Ids -> (Id.Ids, U64)
		fresh = |ids| {
			if ids.next >= reserved_bit {
				crash "Id.fresh: the ids ran out before bit 63"
			}
			({ next: ids.next + 1 }, ids.next)
		}
	}

	## The counter that has made no ids. Its first `fresh` gives 1.
	empty : Id.Ids
	empty = { next: 1 }
}

reserved_bit : U64
reserved_bit = 9223372036854775808

expect {
	(after_first, first) = Id.empty.fresh()
	(_, second) = after_first.fresh()
	first == 1 and second == 2
}

expect {
	(after_first, first) = Id.empty.fresh()
	(after_second, second) = after_first.fresh()
	(_, third) = after_second.fresh()
	[first, second, third].all(|id| id < reserved_bit)
}

expect {
	run = |ids| {
		(one, a) = ids.fresh()
		(two, b) = one.fresh()
		(_, c) = two.fresh()
		[a, b, c]
	}
	run(Id.empty) == run(Id.empty)
}
