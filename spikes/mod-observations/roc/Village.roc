import Weather
import Farming

Village :: {
	weather : Weather,
	plots : List({ farm : Farming, irrigated : Bool }),
	pending : List(Weather.Event),
}.{
	init : Village
	init = { weather: Weather.init, plots: [new_plot], pending: [] }

	plant : Village -> Village
	plant = |village| { ..village, plots: village.plots.append(new_plot) }

	turn_tap : Village, U64 -> Village
	turn_tap = |village, index| {
		plots = village.plots.map_with_index(|plot, at| if (at == index) { ..plot, irrigated: !plot.irrigated } else plot)
		{ ..village, plots }
	}

	# Only the parent knows how rain and irrigation affect a plot.
	water : Weather, Bool -> Farming.Context
	water = |weather, irrigated| { is_watered: weather.is_raining() or irrigated }

	step : Village, Weather.Sample -> { model : Village, ring : Bool }
	step = |village, sample| {
		ring = village.pending.any(
			|event| match event {
				RainStarted => True
				RainStopped => False
			},
		)
		plots = village.plots.map(|plot| { ..plot, farm: plot.farm.step(water(village.weather, plot.irrigated)) })
		weather = village.weather.step(sample)
		{ model: { weather: weather.model, plots, pending: weather.published }, ring }
	}

	view : Village -> { is_raining : Bool, growth : List(U64) }
	view = |village| { is_raining: village.weather.is_raining(), growth: village.plots.map(|plot| plot.farm.growth()) }
}

new_plot : { farm : Farming, irrigated : Bool }
new_plot = { farm: Farming.init, irrigated: False }
