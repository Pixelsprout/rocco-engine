## Each watered step contributes one unit to a crop.
Farming :: { growth : U64 }.{
	Context : { is_watered : Bool }

	init : Farming
	init = { growth: 0 }

	growth : Farming -> U64
	growth = |model| model.growth

	step : Farming, Context -> Farming
	step = |model, context| if context.is_watered {
		{ growth: model.growth + 1 }
	} else model
}
