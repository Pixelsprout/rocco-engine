# Research: how can one Mod observe another's private state?

Date: 2026-12-31.

Status: answered on 1 January 2027. The pattern is documented in
[the guide](../../guide/parts.md), and ADR 0065 has a note. Tested in a standalone Roc package, a
[prototype](#what-the-prototype-showed) and a
[game with five Mods](#what-the-five-mod-game-showed). ADRs 0065 and 0066 remain in force.
This note says Mod for what the guide calls a part of a game.

## Finding

A farm planted halfway through a shower needs water immediately. A bell
that rings when rain starts should stay silent. Broadcasting `RainStarted` again
to bring the farm up to date would ring the bell twice.

Weather can answer `is_raining()` from its private Model. The parent can
combine that answer with irrigation and give Farming the one fact it
needs, `is_watered`. The bell can listen for `RainStarted`. Neither
consumer needs a copy of Weather's state.

The [experiment below](#reproduce-the-experiment) ran with one root Model,
ordinary Roc functions and no host. It suggests keeping the existing
composition model and trying small, consumer-defined records where a Mod
needs to work in several apps.

## What the parent connects

Weather owns a count of consecutive wet samples. Its opaque type exposes
a getter and publishes transitions. Farming knows how water affects growth.
Only Village, their parent, knows how the two relate.

```roc
water : Weather, Bool -> Farming.Context
water = |weather, irrigated| { is_watered: weather.is_raining() or irrigated }
```

Village can supply two plots with different irrigation from the same
Weather. An indoor garden can supply water without importing Weather at
all. Changing how many wet samples start rain affects only Weather.

| Part | Who defines it? | Example |
| --- | --- | --- |
| Model | Each Mod owns its private state. | Weather counts wet samples. |
| Observation | The owner chooses what a caller can read. | `is_raining : Weather -> Bool` |
| Context | The parent supplies facts. A reusable consumer can describe the subset it needs. | `Farming.Context` has one field, `is_watered`. |
| Input | A Mod declares what the parent can direct to it. | Weather accepts `Wet` or `Dry`. |
| Event | The owner reports a transition that occurred. | Weather publishes `RainStarted` once per shower. |
| Command | The parent defines the requests it will interpret. | The Editor's Tree asks the Shell to `Select` a Path. |

An observation can be a single getter like `is_raining` or a record of related
facts. A subscription can be a function that matches a producer's Event
and returns inputs for a consumer. Here Village just checks whether any
pending event should ring the bell. The experiment needs neither a
registration service nor a common Event type for all Mods.

A Command can fail. If a puzzle requests that a locked door open, the
puzzle can report `PuzzleSolved`. The owner of the door can report
`DoorOpened` once it opens. If the caller needs to distinguish refusal
from a later change, the owner should also return an explicit outcome.
Reading the door's final position alone cannot answer that question.

## One shower, four Fixed steps

Village computes each plot's Context from the start of the Fixed step.
It reads the previous step's events, steps Weather and Farming, and keeps
the newly published events for the next step. The view reads the new
Models. With irrigation off, two wet samples start rain and one dry
sample stops it.

| Step | Sample | Rain seen by Farming | Bell rings | Rain in view | Growth in view |
| --- | --- | --- | --- | --- | --- |
| 1 | Wet | No | No | No | 0 |
| 2 | Wet | No | No | Yes | 0 |
| 3 | Dry | Yes | Yes | No | 1 |
| 4 | Dry | No | No | No | 1 |

Step 3 explains why timing matters. The bell reports the start of the
shower on step 2. Farming gets one step of water. By the time Village
draws, the sky is clear. A sound that should play only while rain falls
would read the current observation instead.

A feedback loop also has a well-defined order under this rule. If
Weather reads vegetation and Farming reads rain, each can use the
other's value at the start of the step. Neither needs to call the
other's `step`. A change takes one step to reach a sibling.

If crops must grow on step 2, use a sequence of
[Stages](../adr/0065-apps-and-mods-share-a-programming-model.md#consequences)
that steps Weather first and passes the result to Farming. The experiment
checks both schedules for rain and growth. The vegetation feedback loop
is a design example.

## Fit with Rocco today

[ADR 0065](../adr/0065-apps-and-mods-share-a-programming-model.md)
gives the parent ownership of the shared Context and Command types.
The [Shell](../../editor/Shell.roc) passes the same Context to Tree and
Properties, gathers their Commands, applies them in order and draws with
the result. The [HouseA test](../../editor/main.roc#L109-L129) demonstrates why
an edit still targets HouseA when Tree selects HouseB in the same step.

The Editor already translates a private observation in ordered app code.
The app [updates the Handle](../../editor/app/main.roc#L599-L614), then
[passes](../../editor/app/main.roc#L668-L674)
`is_free: is_in_scene and !handle.is_dragging()` to
[Pick](../../editor/app/Pick.roc#L24-L35). Pick needs to know whether it
can use the pointer. Only [Handle](../../editor/app/Handle.roc#L92-L93)
needs to know how it records a drag. Reading the new Handle in the same
step keeps a press on the Handle from also picking a node.

The proposed variation preserves one observation time but lets consumers
receive different records. An adapter can take the parent's shared Context
and build `Farming.Context` for the reusable rules inside a Mod. Making
child-defined Contexts the standard Mod interface would revise ADR 0065.
The standalone package leaves out the Shell's Command handling and models
only the observations, transitions and timing under study.

[ADR 0066](../adr/0066-mods-preserve-unique-ownership-of-shared-application-state.md)
also matters for a read-only getter. A retained list can force a copy on
the next write. Derive small values or IDs before stepping the owner,
release shared references and resolve IDs again when needed. Check queued
events for retained lists too. This example passes a Boolean and tags
without payloads. It measures no allocation or rendering costs.

## What changes for separately compiled Mods?

The proposals *Separately compiled mods for Rocco* and *A shared World
for Rocco mods* (31 December 2026) put a game-owned snapshot beside
events from the previous step. The game applies requests and steps
before publishing that snapshot. Village instead observes sibling Models
before stepping them. An adapter must specify which point in time each
value represents. Rocco already uses [World](../../GLOSSARY.md#assets) for a
Prefab loaded by Chunk, so this note uses Context for the shared facts.

The game may own the hour while an optional Weather Mod owns rain.
Copying rain into the game Model would give the game a second value
to keep in sync. How else could Farming get that fact?

| Composition | Where the relationship lives | Cost or open question |
| --- | --- | --- |
| Compile siblings with their parent | Village calls typed getters and constructs the consumer's Context. | Changing the wiring requires a build. |
| Generate one Roc composition from installed sources | Generated code imports the chosen providers and supplies the typed records. | The generator needs a rule for missing or competing providers. |
| Load separate libraries | A versioned game API specifies the observable facts that cross the boundary. | Who supplies optional facts and verifies compatibility before loading? |

Only the first row was tested. For a missing provider, the parent could
supply irrigation alone, expose an explicit unavailable case, or require
Weather. Silently treating missing data as dry weather would make an
installation choice into a game rule.

The next useful comparison would run the same farm with and without
Weather in a generated composition. Check that a required dependency
fails before play, an optional one uses the chosen fallback, and a farm
added mid-shower grows without replaying an event.

The parent recomputes the observation each step. A reactive signal could
track which derived values need refreshing, but this example provides
no evidence that caching them would save work.

## What the prototype showed

A prototype on 31 December 2026 let a person step the village, change how
its Mods connect and read the Roc for each wiring. It is in
`spikes/mod-observations/` on the branch `prototype/mod-observations`, and
is not meant for main. All 16 wirings compiled with Roc 0.1.0, and rain,
bell and growth matched the page at every step of one test sequence.

The owner agreed with these conclusions:

- **Let a reusable consumer name the facts it needs.** The same
  `Farming.roc` ran with Weather and without it. A version that listened to
  `RainStarted` had to import Weather and keep its own copy of the rain. A
  plot planted mid-shower then stayed dry.
- **Use a fact for what is true now and an event for what just happened.** A
  bell that asked `is_raining()` rang on each step of rain. The compiler
  accepts either choice, so this needs a written rule and tests of the parent.
- **Keep the start of the step as the default view.** Step a Mod first only
  where the delay of one step matters.
- **Ship a Mod as an ordinary Roc package that depends on no other Mod
  package.** Weather, Farming and Village also compiled as three local
  packages and passed their test. Two versions of one Mod package were not
  tested.

The parent holds every connection and the order in which they run. That reads
well with two Mods. The prototype does not show that it does with more. It
also leaves out Commands that can be refused, Mods that draw and allocation
costs.

The next step is a small playable game with five Mods: Clock, Weather,
Farming, Inventory and Bell. Planting is its main case. Inventory spends a
seed only if Farming accepts the plot, and Farming plants only if there is a
seed. The result decides whether ADR 0065 should allow Contexts that the
consumer defines. Generated wiring waits for that decision.

## What the five-Mod game showed

The game is in `examples/farm/`. Village connects Clock, Weather, Farming,
Inventory and Bell. It was tested on 1 January 2027 with Roc 0.1.0 on an M-series
Mac. The owner accepted it, as a design pattern and not as something that the
engine provides.

| Pass criterion | Result |
| --- | --- |
| No Mod package depends on another Mod package | Met. Only Inventory has a dependency, on `packages/ui`. |
| The commit that adds Bell changes no other Mod | Met. Clock already published `Dawn` and Weather `RainStarted`. |
| The owner can read `step` and explain its order | Accepted by the owner. |
| Removing Weather changes only Village, in a few clear edits | Met if Village means the whole parent app. No Mod changed. `Village.roc` needed 12 small edits, and the drawing and the app header one each. |
| A Fixed step where nothing is planted copies no list | Met with `--opt=speed`. With `--opt=dev`, `List.map` copies the plots once. |

**Bell found its events ready because the producers published them early.**
Until Bell arrived, nothing used `Dawn` or `RainStarted`. If a producer
publishes only what someone already needs, a new listener has to change the
producer too.

**Removing Weather was mechanical.** The other four Mods did not change. In
`Village.roc`, 12 places lost a line or a name: the import, two fields of the
Model, two starting values, three reads, the call to `step`, `is_watered`, the
pending events and the returned record. The rain in `Scenery.roc` and the
package name in the header of `main.roc` went too, along with the tests of rain.
Played with irrigation alone, the irrigated wheat was ripe for the same harvest,
the crop in the dry plot did not grow, and the bell struck only at dawn.

<details>
<summary>The edit to Village.roc without its tests</summary>

```diff
-import weather.Weather
-	weather : Weather,
-	pending : { clock : List(Clock.Event), weather : List(Weather.Event) },
+	pending : { clock : List(Clock.Event) },
-		weather: Weather.init({ showers: [{ from: 9.0, to: 12.0 }, { from: 15.0, to: 16.5 }, { from: 21.0, to: 23.0 }] }),
-		pending: { clock: [], weather: [] },
+		pending: { clock: [] },
-		hour = village.clock.hour()
-		is_raining = village.weather.is_raining()
-			village.pending.weather.map(|RainStarted| Strike(1)),
-		{ weather, published: weather_events } = asked.weather.step({ hour: hour })
-		plots = asked.plots.map(|plot| { ..plot, farming: plot.farming.step({ context: { is_watered: plot.is_irrigated or is_raining, is_daylight }, dt }) })
+		plots = asked.plots.map(|plot| { ..plot, farming: plot.farming.step({ context: { is_watered: plot.is_irrigated, is_daylight }, dt }) })
-		pending = { clock: clock_events, weather: weather_events }
+		pending = { clock: clock_events }
-			village: { ..asked, clock, weather, bell, plots, notice: fade(asked.notice, dt), pending },
+			village: { ..asked, clock, bell, plots, notice: fade(asked.notice, dt), pending },
```

</details>

**A `Try` settles a request that two Mods can refuse.** `plant` asks Farming,
then Inventory, and builds the new Village last. A `?` that leaves early keeps
both old Models, so there is nothing to refund.

In play, a click on a growing crop asks for a harvest and gets `NotRipe`. Only
two plantings of one plot in the same step reach `Occupied`.

**A step of zero seconds still changes Weather.** Weather reads the hour
from the start of the step, so it can start to rain in a step that only answers
a refused request. A test of a refusal has to compare the plots and the
Inventory, not the whole Village.

**A Context with one field needs its name written out.** Roc reads `{ hour }`
as a block that returns `hour`, so Village writes `{ hour: hour }`. The compiler
reports the mistake.

### Allocations

Each count is per Fixed step, from 230 steps of a Headless run with no input. For
every row but the first, a temporary copy of the game had an empty `view`.

| Build | `--opt=dev` | `--opt=speed` |
| --- | ---: | ---: |
| The whole game, with its `view` | 58 | 45 |
| `step` alone | 4 | 3 |
| `step` without the `List.map` over the plots | 3 | 3 |
| `step` without the `List.join` of the bell's strikes | 3 | 2 |
| No step of Village | 2 | 2 |

The `List.join` makes a new short list of two empty lists. It copies nothing. A
game that did nothing but one `List.map` over the plots made the same extra
allocation with `--opt=dev`, so Village holds no second reference to the list.

## Reproduce the experiment

The [project pin](../../scripts/linux/Dockerfile) was
[Roc 0.1.0](https://github.com/roc-lang/roc/releases/tag/0.1.0).
On Linux x86-64, all seven tests passed with both the dev and speed
backends. Save the four listings below in one empty directory and run

```sh
roc check main.roc
roc test --no-cache main.roc
roc test --no-cache --opt=speed main.roc
```

Try each change separately, restoring the original before the next check.

| Change | Observed result |
| --- | --- |
| Add `expect Weather.init.wet_streak == 0` to `main.roc`. | The compiler rejects access to the opaque Model's field. |
| Replace `{ is_watered: True }` in `main.roc` with `{}` or `{ is_watered: "wet" }`. | The compiler reports a missing field or the wrong type. |
| Add `SnowStarted` to `Weather.Event`. | The bell's exhaustive match fails to compile. A wildcard would hide this change. |
| Negate `weather.is_raining()` in `Village.water`. | The Boolean still type checks. Six of seven tests fail. |

The compiler checks what a consumer receives and which cases a match
covers. The tests check whether the parent supplied the right fact at
the right time.

<details>
<summary>Standalone Roc package and seven tests</summary>

### Weather.roc

```roc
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
```

### Farming.roc

```roc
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
```

### Village.roc

```roc
import Weather
import Farming

Village :: {
	weather : Weather,
	farm : Farming,
	pending : List(Weather.Event),
}.{
	init : Village
	init = { weather: Weather.init, farm: Farming.init, pending: [] }

	# Only the parent knows how rain and irrigation affect this plot.
	water : Weather, Bool -> Farming.Context
	water = |weather, irrigated| { is_watered: weather.is_raining() or irrigated }

	# Both Mods observe the start of the step. The bell consumes transitions.
	step : Village, { sample : Weather.Sample, irrigated : Bool } -> { model : Village, ring : Bool }
	step = |village, input| {
		before = water(village.weather, input.irrigated)
		ring = village.pending.any(
			|event| match event {
				RainStarted => True
				RainStopped => False
			},
		)
		weather = village.weather.step(input.sample)
		farm = village.farm.step(before)
		{ model: { weather: weather.model, farm, pending: weather.published }, ring }
	}

	view : Village -> { is_raining : Bool, growth : U64 }
	view = |village| { is_raining: village.weather.is_raining(), growth: village.farm.growth() }
}
```

### main.roc

```roc
package [Farming, Village, Weather] {}

import Weather
import Farming
import Village

wet = { sample: Wet, irrigated: False }

# Rain starts in step 2. The view sees it then. Siblings first act in step 3.
expect {
	first = Village.init.step(wet)
	second = first.model.step(wet)
	third = second.model.step(wet)
	fourth = third.model.step(wet)
	!first.ring and !second.ring and third.ring and !fourth.ring and
		second.model.view() == { is_raining: True, growth: 0 } and
			third.model.view().growth == 1 and fourth.model.view().growth == 2
}

# A newly planted farm needs no event history.
expect {
	weather = Weather.init.step(Wet).model.step(Wet).model.step(Wet)
	weather.published.is_empty() and Farming.init.step(Village.water(weather.model, False)).growth() == 1
}

# This plot can run with no Weather Mod at all.
expect Farming.init.step({ is_watered: True }).growth() == 1

# The same Weather can feed two plots without sharing the plots' private state.
expect {
	weather = Weather.init
	north = Farming.init.step(Village.water(weather, True))
	south = Farming.init.step(Village.water(weather, False))
	north.growth() == 1 and south.growth() == 0
}

# An explicit ordered pipeline can instead water crops in the onset step.
expect {
	first = Weather.init.step(Wet)
	second = first.model.step(Wet)
	Farming.init.step(Village.water(second.model, False)).growth() == 1
}

# The bell reports an occurrence even if the latest view already shows dry skies.
# Farming receives the rain on step 3 and stops receiving it on step 4.
expect {
	dry = { sample: Dry, irrigated: False }
	onset = Village.init.step(wet).model.step(wet)
	ended = onset.model.step(dry)
	later = ended.model.step(dry)
	ended.ring and !later.ring and
		ended.model.view() == { is_raining: False, growth: 1 } and
			later.model.view().growth == 1
}

# Compare Village's Weather-first step with a Farming-first calculation.
expect {
	weather_first = Village.init.step(wet).model.step(wet).model.view()
	before = Weather.init.step(Wet).model
	farm = Farming.init.step(Village.water(before, False))
	weather = before.step(Wet)
	weather_first == { is_raining: weather.model.is_raining(), growth: farm.growth() }
}
```

</details>
