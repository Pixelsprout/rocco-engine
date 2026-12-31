---
title: Splitting a game into parts
summary: A design pattern for a larger game. Give each part its own private state, let one parent connect them, and see how that compares with an ECS.
order: 10
---

# Splitting a game into parts

A small game fits in one Model and one `step`. As it grows, the rain, the
crops, the inventory and the sounds all want to read and change each other,
and `step` becomes hard to follow. This page shows one way to split such a
game up.

It is a design pattern, not an engine feature. The host still makes the same
[five calls](calls.md) and knows nothing about your parts. You need only Roc
modules and functions, so use as much of the pattern as helps you.

The code comes from `examples/farm`, a small farm. Rain waters the crops,
crops grow in daylight, and a bell rings when rain starts. Its parent is
called Village.

## A part owns its state

Each part is a module with an opaque type. `::` hides the fields, so other
code can only use the functions that the part gives it:

```roc
Weather :: { showers : List(Shower), sky : [Dry, Raining] }.{
	Shower : { from : F32, to : F32 }
	Context : { hour : F32 }
	Event : [RainStarted]

	is_raining : Weather -> Bool
	step : Weather, Context -> { weather : Weather, published : List(Event) }
}
```

This listing leaves out the function bodies.

The Model holds one value of each part, and as many as you need of a part
such as a crop plot. A part does not import another part. Weather does not
know that crops exist.

## The parent connects them

Only the parent knows how the parts affect each other. Its `step` always
works in the same order:

1. Read the facts, and the events that the last step kept.
2. Answer what the player asked for.
3. Step each part with the facts from 1.
4. Keep the new events for the next step.

<!-- region: examples/farm/Village.roc#step -->
```roc
	step : Village, { requests : List(Request), dt : F32 } -> { village : Village, commands : List(Command) }
	step = |village, { requests, dt }| {
		# 1. Read the facts from the start of the step, and the events of the last one.
		hour = village.clock.hour()
		is_daylight = village.clock.is_daylight()
		is_raining = village.weather.is_raining()
		strikes = List.join([
			village.pending.clock.map(|Dawn| Strike(3)),
			village.pending.weather.map(|RainStarted| Strike(1)),
		])

		# 2. Answer the person before any part steps.
		asked = requests.fold(village, answer)

		# 3. Step each part with the facts of 1, not with the new Models of the others.
		{ clock, published: clock_events } = asked.clock.step(dt)
		{ weather, published: weather_events } = asked.weather.step({ hour: hour })
		{ bell, published: bell_events } = asked.bell.step({ inputs: strikes, dt })
		plots = asked.plots.map(|plot| { ..plot, farming: plot.farming.step({ context: { is_watered: plot.is_irrigated or is_raining, is_daylight }, dt }) })

		# 4. Keep the new events for the next step.
		pending = { clock: clock_events, weather: weather_events }

		{
			village: { ..asked, clock, weather, bell, plots, notice: fade(asked.notice, dt), pending },
			commands: bell_events.map(|Struck| Sound.play(asked.bell_sound)),
		}
	}
```
<!-- endregion -->

Because every part sees the start of the step, the order in which you step
them does not change the result. The price is that a change reaches another
part one step later. If a part needs the answer in the same step, step the
other one first and pass its new value on.

## Facts, events and requests

Parts affect each other in three ways, and it matters which one you pick:

- **A fact is true now.** A crop needs to know if it is watered. Name the
  facts in a `Context` record that belongs to the part that reads them. The
  crop asks for `is_watered`, so rain, a channel or a test can supply it.
- **An event just happened.** The bell rings when rain starts, so it needs
  `RainStarted`. If it read `is_raining`, it would ring on every step of the
  shower.
- **A request can be refused.** Planting needs an empty plot and a seed.
  Give each function that can refuse a `Try`.

A crop that listened for `RainStarted` would stay dry if you planted it
halfway through a shower. That is why it reads a fact.

With `?`, a refusal from either part leaves before anything changes, so you
never have to give a seed back:

<!-- region: examples/farm/Village.roc#plant -->
```roc
# A `?` leaves before anything changes, so a refusal by either part keeps both
# old Models.
plant : Village, U64 -> Try(Village, Village.Refusal)
plant = |village, index| {
	plot = village.plots.get(index)?
	crop = village.inventory.chosen()
	farming = plot.farming.plant({ crop, growth_time: growth_time(crop) })?
	inventory = village.inventory.take(crop)?
	plots = village.plots.set(index, { ..plot, farming })?
	Ok({ ..village, plots, inventory })
}
```
<!-- endregion -->

## If you know ECS

rocco has no entity component system. The Model is yours, and the host never
looks inside it. Most of what you use an ECS for has a plain Roc form:

| In an ECS | In rocco |
|---|---|
| Entity | A record in a list, with an `id` if the host must follow it between Scenes |
| Component | A field of that record, or a tag such as `Door({ open : Bool, lift : F32 })` |
| System | A function that takes the state it changes and returns it |
| Query | `keep_if`, `map` or `fold` over the list |
| Resource | A field of the Model |
| Schedule | The order of the lines in `step` |
| Event | A list in the Model that the next step reads |

The two split a game differently. An ECS splits data by component, and any
system can query any of it. This pattern splits a game by owner: a part
changes only its own state, and the parent's `step` shows every connection.

What you give up is mixing components freely at run time. You cannot add a
`Burning` component to anything in the game and have one system find it.
If many kinds of things share behaviour like that, keep them in one list of
records with a tag for the kind, and write functions over the whole list.
The [Scene](scene.md) page shows how `examples/entity-game` gives the
entities in such a list their ids.

You can use both. A list of entities can be one part, next to a clock and an
inventory.

## When to split

Start with one Model. Make a part when some state has rules of its own that
other code should not break, or when you want to test it or use it again
without the rest of the game. A part that only one function uses is not
worth its own module.

A part can also be its own Roc package. A package cannot import the
platform, so let it return plain records and have the parent turn them into
[Nodes](scene.md) and [Commands](calls.md#commands).

Test each part through its own functions, and test the parent for the
connections. The compiler checks that a crop gets a `Bool` for `is_watered`.
Only a test of the parent can tell you that it was the right one.
