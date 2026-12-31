app [init, launch, loaded, step, view] { bell: "bell/main.roc", cam: "../../packages/camera/main.roc", clock: "clock/main.roc", farming: "farming/main.roc", inventory: "inventory/main.roc", linalg: "../../packages/linalg/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc", weather: "weather/main.roc" }

# guide/parts.md copies the regions in Village.roc. Run roc scripts/build.roc docs after a change.

# A farm with nine plots. Pick a seed in the bar, then click a plot to plant it.
# A click on a ripe crop harvests it.

import cam.Camera as Cam
import pf.Config
import pf.Input
import pf.Launch
import pf.MouseButton
import pf.QueryResults
import pf.Vocabulary exposing [Command, Element, Manifest]
import ui.Button
import ui.Ui
import ui.Widget
import Scenery
import Village

Model : { village : Village, buttons : Button }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Farm" } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| { model: { village: Village.init, buttons: Button.idle }, commands: [Load({ pack: "village", assets: ["sound/bell"] })] }

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| { ..model, village: model.village.loaded(manifest) }

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	{ buttons, events } = model.buttons.update({ input, results })
	requests = List.join([events.join_map(choice), field_click(model.village, { input, results })])
	{ village, commands } = model.village.step({ requests, dt })
	{ model: { village, buttons }, commands }
}

choice : Widget.Event -> List(Village.Request)
choice = |event| match event {
	Clicked(id) => Village.seed_kinds.keep_if(|kind| kind.id == id).map(|kind| Choose(kind.item))
	Pressed(_) => []
}

# A press on bare soil plants, and a press on a crop harvests.
field_click : Village, { input : Vocabulary.Input, results : Vocabulary.QueryResults } -> List(Village.Request)
field_click = |village, { input, results }| if input.pointer.inside and MouseButton.pressed(input, Left) and results.ui.over.is_empty() {
	match plot_under(village, input) {
		Ok(index) => match village.plots.get(index).map_ok(|plot| plot.farming.view()) {
			Ok(Soil) => [Plant(index)]
			Ok(Growing(_)) | Ok(Ripe(_)) => [Harvest(index)]
			Err(OutOfBounds) => []
		}
		Err(_) => []
	}
} else []

plot_under : Village, Vocabulary.Input -> Try(U64, [NotFound, SeesNothing])
plot_under = |village, { window, pointer, .. }| {
	{ origin, dir } = Cam.unproject(Scenery.camera, window, { x: pointer.x, y: pointer.y })?
	distance = (0.0 - origin.y) / dir.y
	x = origin.x + dir.x * distance
	z = origin.z + dir.z * distance
	is_on = |at, center| (at - center).abs() <= Scenery.plot_half
	index = village.plots.find_first_index(|{ pos, .. }| is_on(x, pos.x) and is_on(z, pos.z))?
	Ok(index)
}

view : Model -> Vocabulary.Scene
view = |{ village, buttons }| {
	bar = Panel({ ..Ui.float_at(CenterBottom, { x: 0.0, y: -16.0 }), id: bar_id }, [village.inventory.view({ buttons, theme })])
	{ ..Scenery.scene(village), ui: [bar, sign({ corner: LeftTop, x: 16.0 }, village.day_text()), notice(village.notice)].map(element) }
}

# The bar has an id so that a click between two seeds does not reach the field.
bar_id : U64
bar_id = 100

theme : Ui.Theme
theme = Ui.dark

sign : { corner : Ui.AttachPoint, x : F32 }, Str -> Ui.Node
sign = |{ corner, x }, str| Panel(
	{
		..Ui.float_at(corner, { x, y: 16.0 }),
		pad: { left: 16.0, right: 16.0, top: 6.0, bottom: 6.0 },
		background: theme.surface,
		radius: 6.0,
	},
	[Widget.label(theme, str)],
)

notice : Village.Notice -> Ui.Node
notice = |shown| match shown {
	NoNotice => Panel(Ui.default_panel, [])
	Refused({ refusal, .. }) => sign({ corner: CenterTop, x: 0.0 }, refusal_text(refusal))
}

refusal_text : Village.Refusal -> Str
refusal_text = |refusal| match refusal {
	Occupied => "Something already grows here."
	NoSeeds => "You have no seeds of this kind."
	NotRipe => "This crop is not ripe yet."
	Full => "You cannot carry more of these seeds."
	OutOfBounds => "There is no plot here."
}

element : Ui.Node -> Element
element = |node| node.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })

start : Model
start = init(Config.empty).model

# The pointer over the middle of a plot, with the left button just down.
press_on : Vocabulary.Vec3 -> Vocabulary.Input
press_on = |pos| match Cam.project(Scenery.camera, Input.empty.window, pos) {
	Ok({ x, y }) => { ..Input.empty, pointer: { ..Input.empty.pointer, x, y, inside: True, pressed: [MouseButton.code(Left)] } }
	Err(Behind) => Input.empty
}

## A press on each bare plot plants in that plot.
expect {
	asked = start.village.plots.map(|plot| field_click(start.village, { input: press_on(plot.pos), results: QueryResults.empty }))
	asked == start.village.plots.map_with_index(|_plot, index| [Plant(index)])
}

## A press on a crop asks for a harvest, also before it is ripe.
expect {
	{ village, .. } = start.village.step({ requests: [Plant(4)], dt: 0.0 })
	field_click(village, { input: press_on({ x: 0.0, y: 0.0, z: 0.0 }), results: QueryResults.empty }) == [Harvest(4)]
}

## A press beside the plots or over the seed bar asks for nothing.
expect field_click(start.village, { input: press_on({ x: 5.0, y: 0.0, z: 0.0 }), results: QueryResults.empty }) == []
expect {
	over = { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: [bar_id] } }
	field_click(start.village, { input: press_on({ x: 0.0, y: 0.0, z: 0.0 }), results: over }) == []
}

## A click on a seed chooses its kind.
expect [101, 102, 7].map(|id| choice(Clicked(id))) == [[Choose(Wheat)], [Choose(Pumpkin)], []]
