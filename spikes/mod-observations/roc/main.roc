package [Farming, Village, Weather] {}

# PROTOTYPE. Edit a Mod or the Village, then run `roc test --no-cache main.roc`.
# Try: give Farming a second fact, add a Mod, or make Weather publish SnowStarted.

import Village

# A plot planted mid-shower grows at once, and the bell rings only once.
expect {
	raining = Village.init.step(Wet).model.step(Wet).model.step(Wet)
	planted = raining.model.plant().step(Wet)
	raining.ring and !planted.ring and planted.model.view() == { is_raining: True, growth: [2, 1] }
}
