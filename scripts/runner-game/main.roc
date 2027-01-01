app [init, launch, loaded, step, view] { pf: platform "../../platform/main.roc", roc: "0.1.0" }

# A game for runner-check, which copies it to build/runner-game and replaces
# the plan line there. It Logs its first step and Tells each second on the port
# clock. At step 30, each plan but Play ends the run in its own way.

import pf.Vocabulary exposing [Command, Manifest]
import pf.Launch
import pf.Port
import pf.Scene

plan : [Play, End, Crash, RestartOnce]
plan = Play

Model : { steps : U64, run : [First, Second] }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Runner check" } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| { model: { steps: 0, run: if (config.args == ["again"]) Second else First }, commands: [] }

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, _manifest| model

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, _input, _results, _dt| {
	steps = model.steps + 1
	commands = match (steps, plan, model.run) {
		(1, _, _) => [Log("the game runs")]
		(30, End, _) => [Quit]
		(30, Crash, _) => crash "the plan is to crash"
		(30, RestartOnce, First) => [Restart(["again"])]
		_ => if (steps % 60 == 0) [Port.tell("clock", "tick")] else []
	}
	{ model: { ..model, steps }, commands }
}

view : Model -> Vocabulary.Scene
view = |_model| Scene.empty
