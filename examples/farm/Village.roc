import bell.Bell
import clock.Clock
import farming.Farming
import inventory.Inventory
import pf.ManifestEntry
import pf.Sound
import pf.Vocabulary exposing [Command, Manifest, Vec3]
import weather.Weather

## The parent of the parts. Only Village knows how one part affects another.
Village := {
	clock : Clock,
	weather : Weather,
	bell : Bell,
	bell_sound : U32,
	inventory : Inventory(Crop),
	plots : List(Plot),
	notice : Notice,
	pending : { clock : List(Clock.Event), weather : List(Weather.Event) },
}.{
	Crop : [Wheat, Pumpkin]

	Plot : { farming : Farming(Crop), pos : Vec3, is_irrigated : Bool }

	## What the person can ask for in a step. A plot is its index in `plots`.
	Request : [Choose(Crop), Plant(U64), Harvest(U64)]

	Refusal : [Occupied, NoSeeds, NotRipe, Full, OutOfBounds]

	Notice : [NoNotice, Refused({ refusal : Refusal, seconds_left : F32 })]

	## The seeds that the person starts with. `id` is the Panel id in the seed bar.
	seed_kinds : List(Inventory.Slot(Crop))
	seed_kinds = [
		{ item: Wheat, name: "Wheat", id: 101, count: 3 },
		{ item: Pumpkin, name: "Pumpkin", id: 102, count: 1 },
	]

	init : Village
	init = {
		clock: Clock.init({ day_seconds: 60.0, hour: 7.0 }),
		weather: Weather.init({ showers: [{ from: 9.0, to: 12.0 }, { from: 15.0, to: 16.5 }, { from: 21.0, to: 23.0 }] }),
		inventory: Inventory.init({
			slots: seed_kinds,
			chosen: Wheat,
		}),
		plots: [0, 1, 2].join_map(|row| [0, 1, 2].map(|column| plot_at({ row, column }))),
		notice: NoNotice,
		bell: Bell.init,
		bell_sound: 0,
		pending: { clock: [], weather: [] },
	}

	loaded : Village, Manifest -> Village
	loaded = |village, manifest| { ..village, bell_sound: Sound.resolve(manifest, "sound/bell") }

	# region: step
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

	# endregion

	## The hour as text, such as `07:00`.
	day_text : Village -> Str
	day_text = |village| {
		minutes = (village.clock.hour() * 60.0).to_u64_wrap()
		"${two_digits(minutes // 60)}:${two_digits(minutes % 60)}"
	}
}

two_digits : U64 -> Str
two_digits = |number| if (number < 10) "0${number.to_str()}" else number.to_str()

answer : Village, Village.Request -> Village
answer = |village, request| {
	answered = match request {
		Choose(crop) => Ok({ ..village, inventory: village.inventory.choose(crop) })
		Plant(index) => plant(village, index)
		Harvest(index) => harvest(village, index)
	}
	match answered {
		Ok(next) => next
		Err(refusal) => { ..village, notice: Refused({ refusal, seconds_left: 2.0 }) }
	}
}

# region: plant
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

# endregion

harvest : Village, U64 -> Try(Village, Village.Refusal)
harvest = |village, index| {
	plot = village.plots.get(index)?
	{ farming, crop } = plot.farming.harvest()?
	inventory = village.inventory.add({ item: crop, count: 2 })?
	plots = village.plots.set(index, { ..plot, farming })?
	Ok({ ..village, plots, inventory })
}

# Seconds of water and daylight.
growth_time : Village.Crop -> F32
growth_time = |crop| match crop {
	Wheat => 8.0
	Pumpkin => 20.0
}

fade : Village.Notice, F32 -> Village.Notice
fade = |notice, dt| match notice {
	Refused({ refusal, seconds_left }) if seconds_left > dt => Refused({ refusal, seconds_left: seconds_left - dt })
	_ => NoNotice
}

plot_at : { row : U64, column : U64 } -> Village.Plot
plot_at = |{ row, column }| {
	farming: Farming.empty({}),
	pos: { x: column.to_f32() * 2.4 - 2.4, y: 0.0, z: row.to_f32() * 2.4 - 2.4 },
	is_irrigated: row == 0,
}

# Plot 0 is irrigated and plot 4 is not.
ask : Village, List(Village.Request) -> Village
ask = |village, requests| village.step({ requests, dt: 0.0 }).village

wait : Village, F32 -> Village
wait = |village, seconds| village.step({ requests: [], dt: seconds }).village

seeds : Village -> { wheat : U64, pumpkin : U64 }
seeds = |village| { wheat: village.inventory.count(Wheat), pumpkin: village.inventory.count(Pumpkin) }

views : Village -> List(Farming.View(Village.Crop))
views = |village| village.plots.map(|plot| plot.farming.view())

is_refused : { before : Village, request : Village.Request, refusal : Village.Refusal } -> Bool
is_refused = |{ before, request, refusal }| {
	after = ask(before, [request])
	after.plots == before.plots and after.inventory == before.inventory and after.notice == Refused({ refusal, seconds_left: 2.0 })
}

ripe : Village
ripe = wait(ask(Village.init, [Plant(0)]), 8.0)

## The field has nine bare plots, three of them irrigated.
expect views(Village.init) == List.repeat(Soil, 9) and Village.init.plots.count_if(|plot| plot.is_irrigated) == 3

## Planting puts the chosen crop in its own plot and spends one seed of its kind.
expect {
	after = ask(Village.init, [Choose(Pumpkin), Plant(4)])
	views(after) == (List.repeat(Soil, 9).set(4, Growing({ crop: Pumpkin, growth: 0.0 })) ?? []) and seeds(after) == { wheat: 3, pumpkin: 0 }
}

## A harvest clears its own plot and adds two seeds.
expect {
	before = ask(ripe, [Plant(4)])
	after = ask(before, [Harvest(0)])
	views(before).first() == Ok(Ripe(Wheat)) and views(after) == (views(before).set(0, Soil) ?? []) and seeds(after) == { wheat: 3, pumpkin: 1 }
}

## A refusal changes neither the plots nor the Inventory.
expect is_refused({ before: ask(Village.init, [Plant(4)]), request: Plant(4), refusal: Occupied })
expect is_refused({ before: ask(Village.init, [Choose(Pumpkin), Plant(4)]), request: Plant(5), refusal: NoSeeds })
expect is_refused({ before: ask(Village.init, [Plant(4)]), request: Harvest(4), refusal: NotRipe })
expect is_refused({ before: Village.init, request: Harvest(4), refusal: NotRipe })
expect is_refused({ before: Village.init, request: Plant(9), refusal: OutOfBounds })

## Eight seeds leave no room for two more, so the crop stays in the plot.
expect {
	eight = match ripe.inventory.add({ item: Wheat, count: 6 }) {
		Ok(inventory) => { ..ripe, inventory }
		Err(Full) => ripe
	}
	seeds(eight).wheat == 8 and is_refused({ before: eight, request: Harvest(0), refusal: Full })
}

## With no seeds and a full plot, the plot refuses first.
expect is_refused({ before: ask(Village.init, [Choose(Pumpkin), Plant(4)]), request: Plant(4), refusal: Occupied })

## Two requests in one step with one seed left plant one crop.
expect {
	after = ask(Village.init, [Choose(Pumpkin), Plant(4), Plant(5)])
	seeds(after).pumpkin == 0 and views(after).count_if(|plot| plot != Soil) == 1 and after.notice == Refused({ refusal: NoSeeds, seconds_left: 2.0 })
}

## The reason for a refusal shows for two seconds.
expect {
	refused = ask(Village.init, [Harvest(4)])
	wait(refused, 1.5).notice == Refused({ refusal: NotRipe, seconds_left: 0.5 }) and wait(refused, 2.0).notice == NoNotice
}

## In daylight, only an irrigated crop grows without rain.
expect {
	after = wait(ask(Village.init, [Plant(0), Plant(4)]), 4.0)
	(views(after).get(0), views(after).get(4)) == (Ok(Growing({ crop: Wheat, growth: 0.5 })), Ok(Growing({ crop: Wheat, growth: 0.0 })))
}

## Wheat grows faster than a pumpkin.
expect {
	after = wait(ask(Village.init, [Plant(0), Choose(Pumpkin), Plant(1)]), 8.0)
	views(after).take_first(2) == [Ripe(Wheat), Growing({ crop: Pumpkin, growth: 0.4 })]
}

## The text shows the hour and the minute with two digits each.
expect [Village.init, wait(Village.init, 7.6)].map(|village| village.day_text()) == ["07:00", "10:02"]

# 10 o'clock in the first shower, after the step that delivered `RainStarted`.
raining : Village
raining = wait(wait(wait(Village.init, 7.5), 0.0), 0.0)

## A crop planted during a shower grows, though no plot heard the rain start.
expect {
	after = wait(ask(raining, [Plant(4)]), 4.0)
	raining.pending.weather.is_empty() and raining.weather.is_raining() and views(after).get(4) == Ok(Growing({ crop: Wheat, growth: 0.5 }))
}

# The Plays while the clock runs from `village` for `seconds`.
plays : Village, F32 -> U64
plays = |village, seconds| List.repeat({}, (seconds * 10.0).to_u64_wrap()).fold(
	{ village, count: 0 },
	|state, {}| {
		stepped = state.village.step({ requests: [], dt: 0.1 })
		{ village: stepped.village, count: state.count + stepped.commands.len() }
	},
).count

## The bell strikes once for a shower, however long it rains.
expect plays(Village.init, 15.0) == 1

## A whole day has three showers and one dawn.
expect plays(Village.init, 60.0) == 6

## It strikes three times at dawn. 24:00 to 08:00 has no shower.
expect plays(wait(Village.init, 42.5), 20.0) == 3

## A bell sound is the one that the Manifest gave.
expect {
	village = Village.init.loaded([{ ..ManifestEntry.empty, name: "sound/bell", id: 7 }])
	struck = wait(wait(village, 7.5), 0.0).step({ requests: [], dt: 0.0 })
	struck.commands == [Sound.play(7)]
}
