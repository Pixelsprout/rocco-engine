## A bell that strikes one time after another.
Bell :: { strikes_left : U64, seconds_to_next : F32, seconds_since : F32 }.{

	Input : [Strike(U64)]

	Event : [Struck]

	init : Bell
	init = { strikes_left: 0, seconds_to_next: 0.0, seconds_since: swing_seconds }

	## New strikes wait behind the ones that are left.
	step : Bell, { inputs : List(Input), dt : F32 } -> { bell : Bell, published : List(Event) }
	step = |bell, { inputs, dt }| {
		strikes_left = inputs.fold(bell.strikes_left, |total, Strike(count)| total + count)
		seconds_to_next = (bell.seconds_to_next - dt).max(0.0)
		if strikes_left > 0 and seconds_to_next == 0.0 {
			{ bell: { strikes_left: strikes_left - 1, seconds_to_next: gap, seconds_since: 0.0 }, published: [Struck] }
		} else {
			{ bell: { strikes_left, seconds_to_next, seconds_since: (bell.seconds_since + dt).min(swing_seconds) }, published: [] }
		}
	}

	## The lean of the bell, from -1 to 1. 0 hangs still.
	swing : Bell -> F32
	swing = |bell| if (bell.seconds_since >= swing_seconds) 0.0 else (bell.seconds_since * 9.0).sin() * (1.0 - bell.seconds_since / swing_seconds)

	is_eq : _
}

# The seconds between two strikes.
gap : F32
gap = 0.5

swing_seconds : F32
swing_seconds = 1.5

# The strikes in each quarter of a second, with `inputs` in the first.
heard : Bell, List(Bell.Input) -> List(U64)
heard = |bell, inputs| List.repeat({}, 8).fold(
	{ bell, inputs, counts: [] },
	|state, {}| {
		stepped = state.bell.step({ inputs: state.inputs, dt: 0.25 })
		{ bell: stepped.bell, inputs: [], counts: state.counts.append(stepped.published.len()) }
	},
).counts

## A bell that nobody strikes is silent and still.
expect heard(Bell.init, []) == [0, 0, 0, 0, 0, 0, 0, 0] and Bell.init.swing() == 0.0

## The first strike comes at once, and the others half a second apart.
expect heard(Bell.init, [Strike(1)]) == [1, 0, 0, 0, 0, 0, 0, 0]
expect heard(Bell.init, [Strike(3)]) == [1, 0, 1, 0, 1, 0, 0, 0]

## Strikes that arrive together or during others all sound.
expect heard(Bell.init, [Strike(1), Strike(2)]) == [1, 0, 1, 0, 1, 0, 0, 0]
expect heard(Bell.init.step({ inputs: [Strike(2)], dt: 0.25 }).bell, [Strike(1)]) == [0, 1, 0, 1, 0, 0, 0, 0]

## A struck bell swings, and then hangs still again.
expect {
	struck = Bell.init.step({ inputs: [Strike(1)], dt: 0.0 }).bell
	struck.step({ inputs: [], dt: 0.2 }).bell.swing() != 0.0 and struck.step({ inputs: [], dt: 2.0 }).bell.swing() == 0.0
}
