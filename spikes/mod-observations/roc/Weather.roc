## Two consecutive wet samples start rain. A dry sample ends it.
Weather :: { wet_streak : U8 }.{
	Sample : [Wet, Dry]
	Event : [RainStarted, RainStopped]

	init : Weather
	init = { wet_streak: 0 }

	is_raining : Weather -> Bool
	is_raining = |model| model.wet_streak == 2

	step : Weather, Sample -> { model : Weather, published : List(Event) }
	step = |model, sample| {
		next : Weather
		next = match sample {
			Wet if model.is_raining() => model
			Wet => { wet_streak: model.wet_streak + 1 }
			Dry => init
		}
		published = match (model.is_raining(), next.is_raining()) {
			(False, True) => [RainStarted]
			(True, False) => [RainStopped]
			_ => []
		}
		{ model: next, published }
	}
}
