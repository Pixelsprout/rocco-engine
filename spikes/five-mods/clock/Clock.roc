## The hour of the day.
Clock :: { day_seconds : F32, hour : F32 }.{

	Event : [Dawn]

	## `day_seconds` is how long 24 hours last in play.
	init : { day_seconds : F32, hour : F32 } -> Clock
	init = |start| Clock.{ day_seconds: start.day_seconds, hour: start.hour }

	## From 0 up to 24.
	hour : Clock -> F32
	hour = |clock| clock.hour

	is_daylight : Clock -> Bool
	is_daylight = |clock| clock.hour >= 6.0 and clock.hour < 18.0

	step : Clock, F32 -> { clock : Clock, published : List(Event) }
	step = |clock, dt| {
		later = clock.hour + dt * 24.0 / clock.day_seconds
		next : Clock
		next = { ..clock, hour: if (later >= 24.0) later - 24.0 else later }
		is_dawn = !clock.is_daylight() and next.is_daylight()
		{ clock: next, published: if (is_dawn) [Dawn] else [] }
	}

	is_eq : _
}

at : F32 -> Clock
at = |hour| Clock.init({ day_seconds: 24.0, hour })

## Daylight starts at 6 and ends at 18.
expect [5.5, 6.0, 17.5, 18.0].map(|hour| at(hour).is_daylight()) == [False, True, True, False]

## The hour follows the length of the day and starts again at midnight.
expect at(7.0).step(2.0).clock.hour() == 9.0
expect Clock.init({ day_seconds: 48.0, hour: 7.0 }).step(2.0).clock.hour() == 8.0
expect at(23.0).step(2.0).clock.hour() == 1.0

## Dawn comes on the one step that reaches 6.
expect at(5.5).step(0.25).published == []
expect at(5.5).step(0.5).published == [Dawn]
expect at(6.0).step(0.5).published == []
expect at(17.5).step(1.0).published == []
