## Rain at set hours of the day.
Weather :: { showers : List(Shower), sky : [Dry, Raining] }.{

	## It rains from the hour `from` up to the hour `to`.
	Shower : { from : F32, to : F32 }

	## What the sky needs to know about the world for one Fixed step.
	Context : { hour : F32 }

	Event : [RainStarted]

	## The sky starts dry.
	init : { showers : List(Shower) } -> Weather
	init = |start| { showers: start.showers, sky: Dry }

	is_raining : Weather -> Bool
	is_raining = |weather| weather.sky == Raining

	step : Weather, Context -> { weather : Weather, published : List(Event) }
	step = |weather, { hour }| {
		sky = if (weather.showers.any(|{ from, to }| hour >= from and hour < to)) Raining else Dry
		is_start = !weather.is_raining() and sky == Raining
		{ weather: { ..weather, sky }, published: if (is_start) [RainStarted] else [] }
	}

	is_eq : _
}

at : Weather, F32 -> { weather : Weather, published : List(Weather.Event) }
at = |weather, hour| weather.step({ hour: hour })

dry : Weather
dry = Weather.init({ showers: [{ from: 9.0, to: 12.0 }, { from: 21.0, to: 23.0 }] })

## It rains in each shower and at no other hour.
expect [8.9, 9.0, 11.9, 12.0, 20.0, 22.0, 23.5].map(|hour| at(dry, hour).weather.is_raining()) == [False, True, True, False, False, True, False]

## Each shower starts once.
expect {
	first = at(dry, 9.0)
	second = at(first.weather, 10.0)
	stopped = at(second.weather, 12.0)
	evening = at(stopped.weather, 21.0)
	[first, second, stopped, evening].map(|stepped| stepped.published) == [[RainStarted], [], [], [RainStarted]]
}
