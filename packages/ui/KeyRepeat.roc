## Repeats a key while a person holds it, for the editing keys of a field or
## the arrow keys of a slider. `Input.pressed` holds a key only on the step
## that it goes down. Keep one KeyRepeat in your Model and call `update` once
## per step.
KeyRepeat :: { delay : F32, interval : F32, key : [NoKey, Repeating({ code : U16, wait : F32 })] }.{

	## No key repeats yet. The delay is 0.4 seconds and the interval is 0.04.
	idle : KeyRepeat
	idle = KeyRepeat.new({ delay: 0.4, interval: 0.04 })

	## A KeyRepeat with your times in seconds: `delay` from the press to the
	## first repeat, and `interval` between two repeats.
	new : { delay : F32, interval : F32 } -> KeyRepeat
	new = |{ delay, interval }| { delay, interval, key: NoKey }

	## Gives the key codes that fired in this step. `keys` holds the codes that
	## may repeat, and `update` ignores each other key. A key fires when it is
	## pressed, then only the newest key repeats. It stops when it goes up, when
	## it leaves `keys` or when the window loses focus, and starts again at the
	## next press. If one step presses two keys, the first one in `keys` that is
	## still held repeats. A key fires at most once in a step, however long the
	## step is. `dt` is the seconds that `step` gets.
	update : KeyRepeat, { input : { held : List(U16), pressed : List(U16), ..input }, keys : List(U16), dt : F32 } -> { repeat : KeyRepeat, fired : List(U16) }
	update = |repeat, { input, keys, dt }| {
		pressed = input.pressed.keep_if(|code| keys.contains(code))
		if pressed.is_empty() {
			match repeat.key {
				Repeating({ code, wait }) if input.held.contains(code) and keys.contains(code) => {
					left_over = wait - dt
					if left_over > 0.0 {
						{ repeat: { ..repeat, key: Repeating({ code, wait: left_over }) }, fired: [] }
					} else {
						# The remainder keeps the rate the same at every step
						# rate. A slow step drops the repeats that it missed.
						next = left_over + repeat.interval
						{ repeat: { ..repeat, key: Repeating({ code, wait: if (next > 0.0) next else repeat.interval }) }, fired: [code] }
					}
				}
				_ => { repeat: { ..repeat, key: NoKey }, fired: [] }
			}
		} else {
			key = match keys.find_first(|code| pressed.contains(code) and input.held.contains(code)) {
				Ok(code) => Repeating({ code, wait: repeat.delay })
				Err(_) => NoKey
			}
			{ repeat: { ..repeat, key }, fired: pressed }
		}
	}

	## Two KeyRepeats are equal when their times and their states are equal.
	is_eq : _
}

left = 263

right = 262

enter = 257

Step : { held : List(U16), pressed : List(U16) }

# The keys that fired in each step. Left and Right may repeat. The times are
# exact in an F32, so each expect names exact steps.
run : List(Step) -> List(List(U16))
run = |steps| steps.fold(
	{ repeat: KeyRepeat.new({ delay: 0.5, interval: 0.25 }), log: [] },
	|{ repeat, log }, input| {
		next = repeat.update({ input, keys: [left, right], dt: 0.125 })
		{ repeat: next.repeat, log: log.append(next.fired) }
	},
).log

press : U16 -> Step
press = |key| { held: [key], pressed: [key] }

hold : U16 -> Step
hold = |key| { held: [key], pressed: [] }

none : Step
none = { held: [], pressed: [] }

## A held key fires when it is pressed, after the delay, then at each interval.
expect run([press(left), hold(left), hold(left), hold(left), hold(left), hold(left), hold(left), hold(left), hold(left)]) == [[left], [], [], [], [left], [], [left], [], [left]]

## A key that goes up stops, also when a lost focus empties `held`.
expect run([press(left), hold(left), hold(left), hold(left), hold(left), none, none, none, none]) == [[left], [], [], [], [left], [], [], [], []]

## A key that is down again after a lost focus does not fire until a new press.
expect run([press(left), none, hold(left), hold(left), hold(left), hold(left), press(left)]) == [[left], [], [], [], [], [], [left]]

## A tap between two steps fires once.
expect run([{ held: [], pressed: [left] }, none, none, none, none]) == [[left], [], [], [], []]

## The newest of two held keys repeats, after its own delay.
expect {
	both = { held: [right, left], pressed: [] }
	run([press(left), hold(left), { held: [right, left], pressed: [right] }, both, both, both, both, both, both]) == [[left], [], [right], [], [], [], [right], [], [right]]
}

## The older key does not start again when the newest key goes up.
expect {
	both = { held: [right, left], pressed: [right] }
	run([press(left), both, hold(left), hold(left), hold(left), hold(left), hold(left)]) == [[left], [right], [], [], [], [], []]
}

## Two keys pressed in one step both fire. The first held one in `keys` repeats.
expect {
	both = { held: [right, left], pressed: [] }
	run([{ ..both, pressed: [right, left] }, both, both, both, both]) == [[right, left], [], [], [], [left]]
}

## A key tapped in the same step as a held press does not take the repeat.
expect run([{ held: [right], pressed: [right, left] }, hold(right), hold(right), hold(right), hold(right)]) == [[right, left], [], [], [], [right]]

## A key that is not in `keys` never fires and does not stop a repeat.
expect {
	both = { held: [enter, left], pressed: [] }
	run([press(left), hold(left), { ..both, pressed: [enter] }, both, both]) == [[left], [], [], [], [left]]
}

## A key that leaves `keys` stops.
expect {
	timing = KeyRepeat.new({ delay: 0.125, interval: 0.125 })
	started = timing.update({ input: press(left), keys: [left], dt: 0.125 }).repeat
	stopped = started.update({ input: hold(left), keys: [], dt: 0.125 })
	(stopped.fired, stopped.repeat.update({ input: hold(left), keys: [left], dt: 0.125 }).fired) == ([], [])
}

## A step longer than many intervals fires once and leaves no burst behind it.
expect {
	started = KeyRepeat.new({ delay: 0.5, interval: 0.25 }).update({ input: press(left), keys: [left], dt: 0.125 }).repeat
	slow = started.update({ input: hold(left), keys: [left], dt: 10.0 })
	next = slow.repeat.update({ input: hold(left), keys: [left], dt: 0.125 })
	last = next.repeat.update({ input: hold(left), keys: [left], dt: 0.125 })
	(slow.fired, next.fired, last.fired) == ([left], [], [left])
}

# The times in seconds at which Left fires while it is held for two seconds,
# with the default delay and interval.
fire_times : U64 -> List(F32)
fire_times = |rate| {
	dt = 1.0 / rate.to_f32()
	List.repeat({}, rate * 2).fold_with_index(
		{ repeat: KeyRepeat.idle, times: [] },
		|{ repeat, times }, _, index| {
			next = repeat.update({ input: if (index == 0) press(left) else hold(left), keys: [left], dt })
			{ repeat: next.repeat, times: if (next.fired == [left]) times.append(index.to_f32() * dt) else times }
		},
	).times
}

## The defaults give the same repeats at 60 and 120 steps per second, within a
## step of 1/60 s: the press, one at 0.4 s, then one each 0.04 s.
expect {
	slow = fire_times(60)
	fast = fire_times(120)
	expected = |index| if (index == 0) 0.0 else 0.4 + (index - 1).to_f32() * 0.04
	is_near = |times| times.map_with_index(|time, index| (time - expected(index)).abs() < 0.0168).all(|near| near)
	slow.len() == fast.len() and slow.len() == 41 and is_near(slow) and is_near(fast)
}
