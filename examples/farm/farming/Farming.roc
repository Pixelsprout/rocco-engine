## One plot of soil and the crop in it. The parent names the crops.
Farming(crop) :: [Bare, Planted({ crop : crop, age : F32, growth_time : F32 })].{

	## What a plot needs to know about the world for one Fixed step.
	Context : { is_watered : Bool, is_daylight : Bool }

	## `growth` goes from 0 to 1. A crop at 1 is ripe.
	View(crop) : [Soil, Growing({ crop : crop, growth : F32 }), Ripe(crop)]

	empty : {} -> Farming(crop)
	empty = |{}| Bare

	view : Farming(crop) -> View(crop)
	view = |plot| match plot {
		Bare => Soil
		Planted({ crop, age, growth_time }) => if (age >= growth_time) Ripe(crop) else Growing({ crop, growth: age / growth_time })
	}

	## `growth_time` is the seconds of water and daylight that the crop needs.
	plant : Farming(crop), { crop : crop, growth_time : F32 } -> Try(Farming(crop), [Occupied])
	plant = |plot, { crop, growth_time }| match plot {
		Bare => Ok(Planted({ crop, age: 0.0, growth_time }))
		Planted(_) => Err(Occupied)
	}

	harvest : Farming(crop) -> Try({ farming : Farming(crop), crop : crop }, [NotRipe])
	harvest = |plot| match plot.view() {
		Ripe(crop) => Ok({ farming: Bare, crop })
		Soil | Growing(_) => Err(NotRipe)
	}

	step : Farming(crop), { context : Context, dt : F32 } -> Farming(crop)
	step = |plot, { context: { is_watered, is_daylight }, dt }| match plot {
		Planted(planted) if is_watered and is_daylight => Planted({ ..planted, age: planted.age + dt })
		_ => plot
	}

	is_eq : _
}

TestPlot : Farming([Leek, Bean])

bare : TestPlot
bare = Farming.empty({})

leek : TestPlot
leek = bare.plant({ crop: Leek, growth_time: 4.0 }) ?? bare

good : Farming.Context
good = { is_watered: True, is_daylight: True }

## A new plot is bare soil. Planting shows the crop at the start of its growth.
expect bare.view() == Soil
expect leek.view() == Growing({ crop: Leek, growth: 0.0 })

## A plot that holds a crop refuses a second one.
expect match leek.plant({ crop: Bean, growth_time: 1.0 }) {
	Err(Occupied) => True
	Ok(_) => False
}

## A crop grows only with both water and daylight.
expect leek.step({ context: good, dt: 1.0 }).view() == Growing({ crop: Leek, growth: 0.25 })
expect leek.step({ context: { ..good, is_watered: False }, dt: 1.0 }).view() == leek.view()
expect leek.step({ context: { ..good, is_daylight: False }, dt: 1.0 }).view() == leek.view()
expect bare.step({ context: good, dt: 1.0 }).view() == Soil

## A crop is ripe after its growth time, and stays ripe.
expect leek.step({ context: good, dt: 4.0 }).view() == Ripe(Leek)
expect leek.step({ context: good, dt: 4.0 }).step({ context: good, dt: 9.0 }).view() == Ripe(Leek)

## A harvest gives the crop and clears the plot.
expect match leek.step({ context: good, dt: 4.0 }).harvest() {
	Ok({ farming, crop }) => farming.view() == Soil and crop == Leek
	Err(NotRipe) => False
}

## A crop that still grows and a bare plot both refuse a harvest.
expect [bare, leek.step({ context: good, dt: 3.5 })].all(|plot| plot.harvest().is_err())
