app [init, launch, loaded, step, view] {
	editor: "../main.roc",
	linalg: "../../packages/linalg/main.roc",
	mesh: "../../packages/mesh/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "0.1.0",
	ui: "../../packages/ui/main.roc",
}

import EditorOutline
import Groups
import Placement
import Panes
import Preview
import Saves
import ScenePane
import Start
import editor.Editor
import editor.Shell
import linalg.Vec3
import mesh.Mesh
import ui.Card
import ui.Shortcut
import ui.Ui
import ui.Widget
import pf.Config
import pf.Debug
import pf.Draw
import pf.Image
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.Post
import pf.Prefab
import pf.QueryResults
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest]

Model : {
	system : Widget.System,
	project : Panes.Project,
	shell : Shell,
	placement : Placement,
	saves : Saves,
	preview : [Loading, Missing, Ready(U32), Refused(Str)],
	manifest : Manifest,
	controls : Panes.Controls,
	widgets : Panes.Widgets,
	shortcut : Shortcut,
	window : ScenePane.Window,
	camera : Vocabulary.Camera,
	facts : List(Groups.Facts),
	roots : List(Groups.Leaf),
	document : Panes.Document,
	changes : List(Preview.Change),
}

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |config| {
	..Launch.default,
	window: {
		..Launch.default.window,
		width: 1440,
		height: 900,
		title: "Rocco Editor",
	},
	capacity: {
		..Launch.default.capacity,
		meshes: 128,
		draws: 32768,
	},
	assets: Start.assets(config),
}

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| match Start.read(config) {
	Open(project) => {
		model: { ..open_prefab({ system: config.system, manifest: [], theme: Editor.dark, project }, Root), preview: Loading },
		commands: [Load({ pack: "editor", assets: [project.root, icons, "shader/EditorOutline"] })],
	}
	Refused(message) => {
		model: { ..open_prefab({ system: config.system, manifest: [], theme: Editor.dark, project: { folder: "", root: "" } }, Root), preview: Refused(message) },
		commands: [],
	}
}

icons = "image/editor_icons"

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| match model.preview {
	Ready(_) => reload(model, manifest)
	_ => open_prefab({ system: model.system, manifest, project: model.project, theme: theme_of(model) }, Root)
}

# `loaded` runs again after each save. The new tree can also hold a
# placement that an agent wrote.
reload : Model, Manifest -> Model
reload = |model, manifest| {
	file = authored_prefab(manifest, model.project.root)
	merged = model.saves.reload({ file: file.groups, open: root_prefab(model).groups })
	edited = { ..file, groups: merged.groups }
	name = model.shell.view().preview.prefab.name
	{ prefab, document } = match model.document {
		Root => { prefab: edited, document: Root }
		Source(_) => {
			prefab: authored_prefab(manifest, name),
			document: Source({ node_count: Prefab.nodes(manifest, name).len(), parent: edited }),
		}
	}
	shell = model.shell.reload(prefab)
	{
		..model,
		manifest,
		shell,
		document,
		saves: merged.saves,
		changes: Preview.changes(manifest, shell.view().preview),
		facts: Groups.read(manifest, authored_prefab(manifest, name)),
		roots: Groups.roots(manifest, name),
	}
}

# The Root with its edits, also while a source is open.
root_prefab : Model -> Editor.Prefab
root_prefab = |model| match model.document {
	Root => model.shell.view().preview.prefab
	Source({ parent, .. }) => parent
}

Destination : [Root, Source(Str, Editor.Prefab), Back(Editor.Prefab)]

open_prefab : { system : Widget.System, manifest : Manifest, project : Panes.Project, theme : Editor.Theme }, Destination -> Model
open_prefab = |{ system, manifest, project, theme }, destination| {
	{ prefab, document } = match destination {
		Root => {
			prefab: authored_prefab(manifest, project.root),
			document: Root,
		}
		Source(name, parent) => {
			prefab: authored_prefab(manifest, name),
			document: Source({ node_count: Prefab.nodes(manifest, name).len(), parent }),
		}
		Back(parent) => { prefab: parent, document: Root }
	}
	shell = Shell.init({ prefab, theme })
	{
		system,
		project,
		shell,
		placement: Placement.init({}).model,
		saves: Saves.start(prefab.groups),
		preview: match Mesh.resolve(manifest, prefab.name) {
			0 => Missing
			id => Ready(id)
		},
		manifest,
		controls: Panes.start,
		widgets: Panes.new(system),
		shortcut: Shortcut.idle,
		window: { width: 1440.0, height: 900.0 },
		changes: Preview.changes(manifest, shell.view().preview),
		facts: Groups.read(manifest, authored_prefab(manifest, prefab.name)),
		roots: Groups.roots(manifest, prefab.name),
		camera: match document {
			Root => overview(manifest, prefab.name)
			Source(_) => source_view(Prefab.nodes(manifest, prefab.name))
		},
		document,
	}
}

authored_prefab : Manifest, Str -> Editor.Prefab
authored_prefab = |manifest, name| {
	groups = Prefab.nodes(manifest, name).keep_oks(
		|node| match node.kind {
			Group => Ok({
				path: node.path,
				name: node.name,
				pos: node.pos,
				rot: node.rot,
				scale: node.scale,
			})
			_ => Err(Other)
		},
	)
	{ name, groups }
}

# The Root from above. A Prefab that is smaller than the wide view gets a
# nearer camera on the middle of its Draws.
overview : Manifest, Str -> Vocabulary.Camera
overview = |manifest, name| {
	draws = Prefab.world(manifest, { name, at: Prefab.identity }).keep_oks(
		|placed| match placed.node.kind {
			Draw(_) => Ok(placed.pos)
			_ => Err(Other)
		},
	)
	wide = { target: { x: 0.0, y: 1.0, z: -5.0 }, arm: { x: 6.0, y: 23.0, z: 31.0 } }
	{ target, arm } = match draws {
		[] => wide
		[first, ..] => {
			low = draws.fold(first, |a, b| { x: F32.min(a.x, b.x), y: F32.min(a.y, b.y), z: F32.min(a.z, b.z) })
			high = draws.fold(first, |a, b| { x: F32.max(a.x, b.x), y: F32.max(a.y, b.y), z: F32.max(a.z, b.z) })
			reach = F32.max(high.x - low.x, high.z - low.z) / 2.0
			if reach > 15.0 {
				wide
			} else {
				{ target: Vec3.scale(Vec3.add(low, high), 0.5), arm: Vec3.scale(wide.arm, 0.5 + reach / 30.0) }
			}
		}
	}
	{ ..Scene.empty.camera, target, eye: Vec3.add(target, arm) }
}

# A source can keep the coordinates of the Prefab that places it, so aim at
# its authored box and not at its origin.
source_view : List(Vocabulary.PrefabNode) -> Vocabulary.Camera
source_view = |nodes| close_up(
	nodes.find_first(
		|node| match node.kind {
			Collider(Box(_)) => True
			_ => False
		},
	).map_ok(|node| node.pos) ?? Prefab.identity.pos,
)

close_up : Vec3.Vec3 -> Vocabulary.Camera
close_up = |center| {
	target = { ..center, y: center.y + 1.0 }
	{
		..Scene.empty.camera,
		target,
		eye: Vec3.add(
			target,
			{
				x: 10.0,
				y: 6.0,
				z: 13.0,
			},
		),
	}
}

pane_context : Model -> Panes.Context
pane_context = |model| {
	shell = model.shell.view()
	{
		project: model.project,
		shell,
		document: model.document,
		controls: model.controls,
		facts: model.facts,
		roots: model.roots,
		placement: model.placement.view(shell.preview),
		saves: model.saves.view(root_prefab(model).groups),
	}
}

theme_of : Model -> Editor.Theme
theme_of = |model| model.shell.view().preview.theme

apply : Model, Panes.Action -> Model
apply = |model, action| {
	controls = model.controls
	# The next document starts with its own camera and Tree position, in Panes
	# of the same size.
	open = |destination| {
		..open_prefab({ system: model.system, manifest: model.manifest, project: model.project, theme: theme_of(model) }, destination),
		placement: model.placement,
		saves: model.saves,
		window: model.window,
		shortcut: model.shortcut,
		widgets: { ..Panes.new(model.system), split: model.widgets.split },
		controls: { ..controls, framing: Whole },
	}
	match action {
		PickMode(mode) => { ..model, controls: { ..controls, mode } }
		SetAxes(axes) => { ..model, controls: { ..controls, axes } }
		SetFraming(framing) => { ..model, controls: { ..controls, framing } }
		OpenSource(name) => open(Source(name, model.shell.view().preview.prefab))
		ReturnToRoot => match model.document {
			Source({ parent, .. }) => open(Back(parent))
			Root => model
		}
	}
}

# Resolve each click against the view that supplied the hit. Only the
# authored Path travels in a transform Command.
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	# Both keys save on each system (ADR 0072).
	{ shortcut, fired } = model.shortcut.update({ input, keys: [Key.code(S)], command: CmdOrCtrl })
	is_saving = !fired.is_empty()
	before = pane_context(model)
	{ widgets, events, tree, typed, commands: copies } = Panes.update({ context: before, widgets: model.widgets, input, results, is_saving, dt })
	# The press that ends the edit of a field can also click a step button or
	# Snap. That click must start from the typed number.
	entered = model.shell.step({ tree: [], properties: typed })
	context = if (typed.is_empty()) before else pane_context({ ..model, shell: entered.model })
	placement = model.placement.step({
		context: context.shell.preview,
		input: if (model.document == Root) events else [],
	})
	next = entered.model.step_with({
		input: {
			tree,
			properties: Panes.edits(context, events),
		},
		extra: placement.commands.concat(Panes.theme_commands(context, events)),
	})
	is_edited = next.model.view().preview.prefab.groups != before.shell.preview.prefab.groups
	# An edit clears the last result, but not one that comes in this step.
	earlier = if (is_edited) model.saves.edited() else model.saves
	received = earlier.receive({ prefab: model.project.root, results: input.saves })
	updated = {
		..model,
		saves: received.saves,
		shell: next.model,
		placement: placement.model,
		widgets,
		shortcut,
		window: input.window,
		changes: if (next.commands.is_empty() and typed.is_empty()) model.changes else Preview.changes(model.manifest, next.model.view().preview),
	}
	acted = Panes.actions(context, events).fold(updated, apply)
	if Panes.is_save_click(context, events) or is_saving {
		{ saves, commands } = acted.saves.send(root_prefab(acted))
		{ model: { ..acted, saves }, commands: List.join([received.commands, commands, copies]) }
	} else {
		{ model: acted, commands: received.commands.concat(copies) }
	}
}

notice : Ui.Theme, Str -> Vocabulary.Scene
notice = |ui, message| {
	card = {
		..Card.panel(ui),
		width: Fit({ min: 0.0, max: 1200.0 }),
		floating: Ui.float_at(CenterCenter, { x: 0.0, y: 0.0 }).floating,
	}
	{
		..Scene.empty,
		environment: { ..Scene.empty.environment, clear: ScenePane.rgb(ui.window) },
		ui: [Panel(card, [Text(Ui.text_in(ui.fonts.text, { str: message, size: Body, color: ui.text }))])],
	}
}

# The outline runs after the tone map, where colours are sRGB and not linear.
display : Ui.Rgba -> Ui.Rgba
display = |color| {
	encoded = |value| if (value <= 0.0031308) value * 12.92 else 1.055 * value.pow(1.0 / 2.4) - 0.055
	{ ..color, r: encoded(color.r), g: encoded(color.g), b: encoded(color.b) }
}

view : Model -> Vocabulary.Scene
view = |model| {
	theme = theme_of(model)
	id = match model.preview {
		Loading => return notice(theme.ui, "Loading ${model.project.root} ...")
		Missing => return notice(theme.ui, "Cannot open ${model.project.root} in ${model.project.folder}. The Editor's output says why.")
		Refused(message) => return notice(theme.ui, message)
		Ready(found) => found
	}
	context = pane_context(model)
	placement = Prefab.identity
	guide = match model.document {
		Root => { nodes: context.placement.nodes, lines: context.placement.lines }
		Source(_) => { nodes: [], lines: [] }
	}
	axis_lines = match context.shell.properties {
		NoSelection => []
		Group({ group, .. }) => ScenePane.axis_lines(Groups.world(context.shell.preview.prefab, group.path), { theme, space: model.controls.axes })
	}
	base = match model.controls.framing {
		Whole => model.camera
		OneGroup(_, center) => close_up(center)
	}
	{
		..Scene.empty,
		camera: ScenePane.frame(base, { window: model.window, left: Panes.scene_left(model.widgets, model.window.width) }),
		environment: {
			..Scene.empty.environment,
			clear: ScenePane.rgb(ScenePane.in_scene(theme.scene)),
			tone_map: Neutral,
		},
		post: if (context.shell.properties == NoSelection) [] else [Post.after_tone_map(EditorOutline.draw("editor", { outline: display(theme.outline) }))],
		debug: { ..Debug.off, lines: guide.lines.concat(axis_lines) },
		ui: Panes.view(
			context,
			{
				widgets: model.widgets,
				icons: Image.resolve(model.manifest, icons),
				width: model.window.width,
			},
		),
		nodes: List.join([
			ScenePane.ground(theme),
			[
				Light(
					Light.ambient({
						r: 0.55,
						g: 0.60,
						b: 0.72,
					}),
				),
				Light(
					Light.sun(
						{
							x: -0.45,
							y: -0.85,
							z: -0.35,
						},
						{
							r: 3.0,
							g: 2.8,
							b: 2.5,
						},
					),
				),
				Prefab({
					id: 2,
					prefab: id,
					pos: placement.pos,
					rot: placement.rot,
					scale: placement.scale,
					changes: model.changes,
				}),
			],
			guide.nodes,
		]),
	}
}

## Opening a project requests its Prefab with its icons and outline, and places it in the main Scene.
expect {
	start = init(config)
	scene = view(loaded(start.model, "editor", assets))
	actual = scene.nodes.keep_oks(
		|node| match node {
			Prefab(p) => Ok({ id: p.prefab, changes: p.changes.len() })
			_ => Err(Other)
		},
	)
	{ commands: start.commands, placed: actual } == {
		commands: [Load({ pack: "editor", assets: ["prefab/village", "image/editor_icons", "shader/EditorOutline"] })],
		placed: [{ id: 19, changes: 0 }],
	}
}

config : Vocabulary.Config
config = { ..Config.empty, args: ["examples/village", village], assets: [icons, "prefab/house_a", village] }

village = "prefab/village"

# Two houses instance the same wall. The window belongs to the Group directly.
group_a : Vocabulary.PrefabNode
group_a = {
	name: "HouseA",
	path: [11],
	tags: [],
	properties: [],
	kind: Group,
	pos: {
		x: 4.0,
		y: 2.0,
		z: 1.0,
	},
	rot: Prefab.identity.rot,
	scale: Prefab.identity.scale,
}

wall : Vocabulary.PrefabNode
wall = {
	..group_a,
	path: [33],
	name: "Wall",
	pos: {
		x: 1.0,
		y: 0.0,
		z: 0.0,
	},
	kind: Draw({
		mesh: "primitive/cube",
		tint: Draw.default.tint,
		glow: Draw.default.glow,
		casts_shadow: True,
	}),
}

assets : Manifest
assets = {
	source = {
		..group_a,
		name: "House",
		path: [11, 22],
		kind: Prefab("prefab/house_a"),
		pos: Prefab.identity.pos,
	}
	entry = {
		name: "prefab/house_a",
		id: 23,
		clips: [],
		scatters: [],
		size: { w: 0, h: 0 },
		duration: 0.0,
		content: Prefab([
			wall,
			{
				..group_a,
				path: [66],
				name: "Bounds",
				kind: Collider(Box(Prefab.identity.scale)),
			},
		]),
	}
	[
		{
			..entry,
			name: "prefab/village",
			id: 19,
			content: Prefab([
				{
					..group_a,
					name: "HouseB",
					path: [44],
				},
				{
					..source,
					path: [44, 22],
				},
				group_a,
				source,
				{
					..wall,
					path: [11, 55],
					name: "Window",
				},
			]),
		},
		entry,
	]
}

# Read labels and their enclosing button ids from the visible Clay tree.
labels : List(Vocabulary.Element), U64 -> List({ id : U64, text : Str })
labels = |elements, parent| elements.join_map(
	|el| match el {
		Text(t) => [{ id: parent, text: t.str }]
		Panel(panel, children) => labels(children, if (panel.id == 0) parent else panel.id)
	},
)

click : Model, Str -> Try(Model, [NotFound])
click = |model, text| click_nth(model, { text, index: 0 })

# The three Move pairs have the same labels, in x, y, z order.
click_nth : Model, { text : Str, index : U64 } -> Try(Model, [NotFound])
click_nth = |model, { text, index }| {
	# The Tree's list has an id for its scroll, and a click on it does nothing.
	found = labels(view(model).ui, 0).keep_if(|item| item.id != 0 and item.id != Panes.tree_id and item.text == text)
	button = found.get(index) ? |_| NotFound
	Ok(tap(model, [button.id]))
}

tap : Model, List(U64) -> Model
tap = |model, over| tap_with(model, { input: press, over }).model

tap_with : Model, { input : Vocabulary.Input, over : List(U64) } -> { model : Model, commands : List(Command) }
tap_with = |model, { input, over }| step(model, input, { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over } }, 0.01)

still : Vocabulary.Input
still = { ..Input.empty, window: { width: 1440.0, height: 900.0 } }

press : Vocabulary.Input
press = { ..still, pointer: { ..Input.empty.pointer, pressed: [0], released: [0] } }

# The rail draws Images, so a test names its buttons by id.
move_mode = 11

rotate_mode = 12

scale_mode = 13

with_house_a : U64 -> Try(Model, [NotFound])
with_house_a = |mode| Ok(tap(click(opened, "HouseA")?, [mode]))

has_text : Model, Str -> Bool
has_text = |model, text| Str.join_with(labels(view(model).ui, 0).map(|item| item.text), " ").contains(text)

opened : Model
opened = loaded(init(config).model, "editor", assets)

village_changes : Vocabulary.Scene -> List(Preview.Change)
village_changes = |scene| scene.nodes.join_map(
	|node| match node {
		Prefab(p) if p.prefab == 19 => p.changes
		_ => []
	},
)

## Selecting HouseA keeps the village open and outlines only its nested wall and sibling window.
expect {
	selected = click(opened, "HouseA")?
	scene = view(selected)
	outlined = village_changes(scene).keep_oks(
		|change| match change {
			Replace(path, Group({ selected: True, .. }, [Draw(d)])) => Ok({ path, x: d.pos.x })
			_ => Err(Other)
		},
	)
	expected_draws : List({ path : Editor.Path, x : F32 })
	expected_draws = [
		{
			path: [
				11,
				22,
				33,
			],
			x: 5.0,
		},
		{
			path: [11, 55],
			x: 5.0,
		},
	]
	actual =
		\\Heading: ${Str.inspect(has_text(selected, "HouseA Group [0x000000000000000b]"))}
		\\Position: ${Str.inspect(has_text(selected, "POSITION x 4.0 y 2.0 z 1.0"))}
		\\Rotation: ${Str.inspect(has_text(selected, "ROTATION x 0.0 y 0.0 z 0.0"))}
		\\Scale: ${Str.inspect(has_text(selected, "SCALE x 1.0 y 1.0 z 1.0"))}
		\\World Pose: ${Str.inspect(has_text(selected, "pos 4.0, 2.0, 1.0 rot 0.0, 0.0, 0.0, 1.0"))}
		\\Leaves: ${Str.inspect(has_text(selected, "HouseA Group prefab/house_a Prefab Window Draw"))}
		\\Outline: ${Str.inspect(scene.post.len())}
		\\Draws: ${Str.inspect(outlined)}
	expected =
		\\Heading: True
		\\Position: True
		\\Rotation: True
		\\Scale: True
		\\World Pose: True
		\\Leaves: True
		\\Outline: 1
		\\Draws: ${Str.inspect(expected_draws)}
	actual == expected
}

## Opening the source changes the document and camera, clears selection and offers a return.
expect {
	selected = click(opened, "HouseA")?
	source = click(selected, "Open source Prefab")?
	scene = view(source)
	back = click(source, "Back to village")?
	placed = scene.nodes.keep_oks(
		|node| match node {
			Prefab(p) if p.changes.is_empty() => Ok(p.prefab)
			_ => Err(Other)
		},
	)
	direction = Vec3.normalize(Vec3.sub(scene.camera.eye, scene.camera.target))
	expected_direction = Vec3.normalize({ x: 10.0, y: 6.0, z: 13.0 })
	actual =
		\\Source: ${Str.inspect(has_text(source, "house_a Source Prefab 2 nodes"))}
		\\Old selection: ${Str.inspect(has_text(source, "HouseA"))}
		\\Unmodified Prefabs: ${Str.inspect(placed)}
		\\Camera: ${Str.inspect(Vec3.length(Vec3.sub(direction, expected_direction)) < 0.001)}
		\\Back to village: ${Str.inspect(view(back) == view(opened))}
	expected =
		\\Source: True
		\\Old selection: False
		\\Unmodified Prefabs: [23]
		\\Camera: True
		\\Back to village: True
	actual == expected
}

## A Prefab that does not load leaves a message instead of a blank window.
expect {
	missing = loaded(init(config).model, "editor", [])
	has_text(missing, "Cannot open prefab/village in examples/village")
}

## A refused start shows its reason, loads nothing and ignores the save keys.
expect {
	start = init({ ..config, args: ["examples/village", "prefab/inn"] })
	next = send(start.model, save_keys)
	{ loads: start.commands, sends: next.commands, shown: has_text(next.model, "no Prefab named prefab/inn") } == { loads: [], sends: [], shown: True }
}

## Another project opens with its own names in the menus and in the save.
expect {
	yard_config = { ..config, args: ["/games/orchard", "prefab/yard"], assets: [icons, "prefab/house_a", "prefab/yard"] }
	yard = assets.map(|entry| if (entry.name == village) { ..entry, name: "prefab/yard" } else entry)
	open = loaded(init(yard_config).model, "editor", yard)
	moved = click(tap(click(open, "HouseA")?, [move_mode]), "+0.5")?
	menu = click(moved, "Prefab")?
	saves = send(moved, save_keys).commands.keep_oks(
		|command| match command {
			SavePrefab({ prefab, .. }) => Ok(prefab)
			_ => Err(Other)
		},
	)
	actual =
		\\Assets: ${launch(yard_config).assets}
		\\Project: ${Str.inspect(has_text(open, "games/orchard"))}
		\\Menu: ${Str.inspect(has_text(menu, "Save yard Open prefab/house_a"))}
		\\Village: ${Str.inspect(has_text(menu, "village"))}
		\\Saves: ${Str.inspect(saves)}
	actual ==
		\\Assets: /games/orchard/assets
		\\Project: True
		\\Menu: True
		\\Village: False
		\\Saves: ["prefab/yard"]
}

## A small Prefab gets a nearer camera on its middle than one that fills the wide view.
expect {
	at = |x| { ..wall, path: [x.to_u64_wrap()], pos: { x, y: 0.0, z: 2.0 } }
	seen = |xs| overview(assets.map(|entry| if (entry.name == village) { ..entry, content: Prefab(xs.map(at)) } else entry), village)
	small = seen([4.0, 10.0])
	large = seen([0.0, 90.0])
	distance = |camera| Vec3.length(Vec3.sub(camera.eye, camera.target))
	{ target: small.target, nearer: distance(small) < distance(large) } == { target: { x: 7.0, y: 0.0, z: 2.0 }, nearer: True }
}

## Moving HouseA changes its local value, wall, window and box in the very next Scene.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	scene = view(moved)
	xs = village_changes(scene).keep_oks(
		|change| match change {
			Replace(path, Group(_, [Draw(d)])) => Ok({ path, x: d.pos.x })
			Replace(path, Collider(c)) => Ok({ path, x: c.pos.x })
			_ => Err(Other)
		},
	)
	{ position: has_text(moved, "POSITION x 4.5 y 2.0 z 1.0"), xs } == {
		position: True,
		xs: [
			{
				path: [
					11,
					22,
					33,
				],
				x: 5.5,
			},
			{
				path: [
					11,
					22,
					66,
				],
				x: 8.5,
			},
			{ path: [11, 55], x: 5.5 },
		],
	}
}

## Six yaw steps turn local +X toward -Z. The wall, window and box turn together.
expect {
	var $current = with_house_a(rotate_mode)?
	for _ in (0.U64).until(6) {
		$current = click($current, "+15 deg yaw")?
	}
	scene = view($current)
	# Read the transformed coordinates to a thousandth of a unit.
	thousandths = |value| (value * 1000.0 + 0.5).div_floor_by(1.0).to_i32_wrap()
	pose = |node| {
		x: thousandths(node.pos.x),
		z: thousandths(node.pos.z),
		yaw_component: thousandths(node.rot.y),
	}
	turned = village_changes(scene).keep_oks(
		|change| match change {
			Replace(_, Group(_, [Draw(d)])) => Ok(Leaf(pose(d)))
			Replace(_, Collider(c)) => Ok(Bounds(pose(c)))
			_ => Err(Other)
		},
	)
	draw = Leaf({
		x: 4000,
		z: 0,
		yaw_component: 707,
	})
	{ displayed: has_text($current, "rot 0.0, 0.707, 0.0, 0.707"), turned } == {
		displayed: True,
		turned: [
			draw,
			Bounds({
				x: 5000,
				z: -3000,
				yaw_component: 707,
			}),
			draw,
		],
	}
}

## Scaling survives a selection change. HouseA loses its outline but keeps its placement.
expect {
	scaled = click(with_house_a(scale_mode)?, "+0.125")?
	switched = click(scaled, "HouseB")?
	sizes = village_changes(view(switched)).keep_oks(
		|change| match change {
			Replace([11, ..], Draw(d)) => Ok(d.scale.x)
			Replace([11, ..], Collider({ shape: Box(half), .. })) => Ok(half.x)
			_ => Err(Other)
		},
	)
	{ displayed: has_text(scaled, "SCALE x 1.125 y 1.125 z 1.125"), sizes } == {
		displayed: True,
		sizes: [
			1.125,
			1.125,
			1.125,
		],
	}
}

## Inspecting the shared house shows the original and keeps unsaved village edits on return.
expect {
	selected = with_house_a(move_mode)?
	moved = click_nth(selected, { text: "-0.5", index: 2 })?
	source = click(moved, "Open source Prefab")?
	original = click(selected, "Open source Prefab")?
	back = click(source, "Back to village")?
	reselected = click(back, "HouseA")?
	{ source: view(source).nodes, village: view(reselected).nodes } == {
		source: view(original).nodes,
		village: view(moved).nodes,
	}
}

## Opposite position steps restore the original placement on every axis.
expect {
	selected = with_house_a(move_mode)?
	walk = |from, { x, y, z }| click_nth(click_nth(click_nth(from, { text: x, index: 0 })?, { text: y, index: 1 })?, { text: z, index: 2 })
	offset = walk(selected, { x: "-0.5", y: "+0.5", z: "-0.5" })?
	restored = walk(offset, { x: "+0.5", y: "-0.5", z: "+0.5" })?
	{ offset: has_text(offset, "POSITION x 3.5 y 2.5 z 0.5"), restored: view(restored).nodes == view(selected).nodes } == { offset: True, restored: True }
}

## Local steps follow the turned axis lines. World steps follow the village.
expect {
	var $turned = with_house_a(rotate_mode)?
	for _ in (0.U64).until(6) {
		$turned = click($turned, "+15 deg yaw")?
	}
	local = tap($turned, [move_mode])
	world = click(local, "Local")?
	x_line = |model| view(model).debug.lines.find_first(|line| line.depth == OnTop).map_ok(|line| Vec3.normalize(Vec3.sub(line.to, line.from))) ?? Vec3.zero
	near = |found, wanted| Vec3.length(Vec3.sub(found, wanted)) < 0.001
	actual =
		\\Local step: ${Str.inspect(has_text(click(local, "+0.5")?, "POSITION x 4.0 y 2.0 z 0.5"))}
		\\Local line: ${Str.inspect(near(x_line(local), { x: 0.0, y: 0.0, z: -1.0 }))}
		\\World step: ${Str.inspect(has_text(click(world, "+0.5")?, "POSITION x 4.5 y 2.0 z 1.0"))}
		\\World line: ${Str.inspect(near(x_line(world), { x: 1.0, y: 0.0, z: 0.0 }))}
	actual ==
		\\Local step: True
		\\Local line: True
		\\World step: True
		\\World line: True
}

## Each Edit mode offers only its own steps. Select offers none.
expect {
	selected = click(opened, "HouseA")?
	steps = [
		10,
		move_mode,
		rotate_mode,
		scale_mode,
	].map(
		|mode| labels(view(tap(selected, [mode])).ui, 0).map(|item| item.text).keep_if(|text| text.starts_with("+")),
	)
	steps == [
		[],
		["+0.5", "+0.5", "+0.5"],
		["+15 deg yaw"],
		["+0.125"],
	]
}

## A menu opens from its title. Its items work, and any other press closes it.
expect {
	menu = click(opened, "Prefab")?
	source = click(menu, "Open prefab/house_a")?
	back = click(click(source, "Prefab")?, "Back to village")?
	is_open = |model, item| click(model, item).is_ok()
	actual =
		\\Opens: ${Str.inspect(is_open(menu, "Open prefab/house_a"))}
		\\Source: ${Str.inspect(has_text(source, "house_a Source Prefab"))}
		\\No grids in a source: ${Str.inspect(is_open(click(source, "View")?, "Light theme") and !is_open(click(source, "View")?, "Grid 2"))}
		\\Back: ${Str.inspect(view(back) == view(opened))}
		\\Same title closes: ${Str.inspect(is_open(click(menu, "Prefab")?, "Open prefab/house_a"))}
		\\Another title switches: ${Str.inspect(is_open(click(menu, "View")?, "Grid 2"))}
		\\Press outside closes: ${Str.inspect(is_open(tap(menu, []), "Open prefab/house_a"))}
	actual ==
		\\Opens: True
		\\Source: True
		\\No grids in a source: True
		\\Back: True
		\\Same title closes: False
		\\Another title switches: True
		\\Press outside closes: False
}

## Escape closes an open menu.
expect {
	menu = click(opened, "View")?
	closed = send(menu, { ..still, pressed: [Key.code(Escape)] }).model
	view(closed) == view(opened)
}

# Every floating Panel, in the order that the host draws them.
floats : List(Vocabulary.Element) -> List(Vocabulary.Element)
floats = |elements| elements.join_map(
	|el| match el {
		Text(_) => []
		Panel({ floating: NoFloat, .. }, children) => floats(children)
		Panel(_, children) => [el].concat(floats(children))
	},
)

## An open menu is the last floating Panel, so nothing draws over it.
expect {
	selected = with_house_a(move_mode)?
	last = |title| Ok(labels(floats(view(click(selected, title)?).ui).take_last(1), 0).map(|item| item.text))
	{ prefab: last("Prefab")?.first() == Ok("Open prefab/house_a"), view: last("View")? } == {
		prefab: True,
		view: ["Grid 0.5", "Grid 1", "Grid 2", "Light theme"],
	}
}

# Every colour in the UI that shows, once for each place that has it.
ui_colors : List(Vocabulary.Element) -> List(Ui.Rgba)
ui_colors = |elements| elements.join_map(
	|el| match el {
		Text(text) => [text.color]
		Panel({ background, border, image, .. }, children) => List.join([
			[background],
			if (border.width > 0.0) [border.color] else [],
			match image {
				Show({ tint, .. }, _) => [tint]
				NoImage => []
			},
			ui_colors(children),
		])
	},
)

## One click changes every Pane, the Placement Mod, the outline and the axis lines in the same step. A second one changes them back.
expect {
	selected = with_house_a(move_mode)?
	light = click(click(selected, "View")?, "Light theme")?
	dark = click(click(light, "View")?, "Light theme")?
	seen = |model| {
		scene = view(model)
		{
			ui: ui_colors(scene.ui),
			clear: scene.environment.clear,
			post: scene.post,
			lines: scene.debug.lines.map(|line| line.color),
			glows: scene.nodes.keep_oks(
				|node| match node {
					Draw(d) => Ok(d.glow)
					_ => Err(Other)
				},
			),
		}
	}
	(a, b) = (seen(selected), seen(light))
	differ = |before, after| before.map2(after, |x, y| x != y or x == Ui.default_panel.background).all(|changed| changed) and before.len() == after.len()
	actual =
		\\UI: ${Str.inspect(differ(a.ui, b.ui))}
		\\Background: ${Str.inspect(a.clear != b.clear)}
		\\Outline: ${Str.inspect(a.post != b.post)}
		\\Lines: ${Str.inspect(differ(a.lines, b.lines))}
		\\Draws: ${Str.inspect(a.glows.map2(b.glows, |x, y| x != y).all(|changed| changed))}
		\\Back: ${Str.inspect(view(dark) == view(selected))}
	actual ==
		\\UI: True
		\\Background: True
		\\Outline: True
		\\Lines: True
		\\Draws: True
		\\Back: True
}

## The UI theme stays when a source opens, on the way back and when the Prefab loads again.
expect {
	light = click(click(opened, "View")?, "Light theme")?
	source = click(click(light, "HouseA")?, "Open source Prefab")?
	models = [light, source, click(source, "Back to village")?, loaded(light, "editor", assets), loaded(source, "editor", assets)]
	models.map(theme_of) == models.map(|_| Editor.light)
}

## Framing aims at the edited house and the same button returns to the village.
expect {
	selected = click(opened, "HouseA")?
	close = click(selected, "Frame Group")?
	back = click(close, "Whole village")?
	distance = |model| {
		camera_now = view(model).camera
		Vec3.length(Vec3.sub(camera_now.eye, camera_now.target))
	}
	distance(close) < distance(selected) and view(back).camera == view(selected).camera
}

# A step with the left button held at `x`, on the handle of the Split.
hold_handle : F32, List(U8) -> Vocabulary.Input
hold_handle = |x, pressed| { ..still, pointer: { ..Input.empty.pointer, x, y: 500.0, held: [0], pressed } }

# The handle is at 291 to 297 in the first window. A drag moves it to `x`, over
# the row of HouseB, and lets go there.
drag_handle : Model, F32 -> Try({ held : Model, after : Model }, [NotFound])
drag_handle = |model, x| {
	row = labels(view(model).ui, 0).find_first(|item| item.text == "HouseB")?
	start = tap_with(model, { input: hold_handle(294.0, [0]), over: [Panes.split_id] }).model
	held = tap_with(start, { input: hold_handle(x, []), over: [row.id, Panes.tree_id] }).model
	let_go = { ..still, pointer: { ..Input.empty.pointer, x, y: 500.0, released: [0] } }
	Ok({ held, after: tap_with(held, { input: let_go, over: [row.id, Panes.tree_id] }).model })
}

## A drag of the handle resizes the Tree and moves the framing to the new Scene pane, in the same step and after it. It keeps the selection and the camera's target.
expect {
	selected = click(opened, "HouseA")?
	framed = |model, left| view(model).camera == ScenePane.frame(selected.camera, { window: { width: 1440.0, height: 900.0 }, left })
	wide = drag_handle(selected, 494.0)?
	narrow = drag_handle(selected, 0.0)?
	actual =
		\\At first: ${Str.inspect(framed(selected, 304.0))}
		\\Wide: ${Str.inspect([wide.held, wide.after].map(|model| framed(model, 504.0)))}
		\\Narrow: ${Str.inspect([narrow.held, narrow.after].map(|model| framed(model, 220.0)))}
		\\Same documents: ${Str.inspect([wide.after, narrow.after].map(|model| model.shell.view() == selected.shell.view() and model.camera == selected.camera))}
	actual ==
		\\At first: True
		\\Wide: [True, True]
		\\Narrow: [True, True]
		\\Same documents: [True, True]
}

## The Tree keeps its width when a source opens and on the way back.
expect {
	wide = drag_handle(click(opened, "HouseA")?, 494.0)?.after
	source = click(wide, "Open source Prefab")?
	models = [wide, source, click(source, "Back to village")?]
	models.map(|model| Panes.scene_left(model.widgets, 1440.0)) == [504.0, 504.0, 504.0]
}

## A window too small for a wide Tree shrinks it, and gives it back when the window grows.
expect {
	wide = drag_handle(opened, 794.0)?.after
	resize = |model, width| send(model, { ..still, window: { width, height: 900.0 } }).model
	small = resize(wide, 960.0)
	models = [wide, small, resize(small, 1440.0)]
	models.map(|model| Panes.scene_left(model.widgets, model.window.width)) == [804.0, 427.0, 804.0]
}

## Shrinking a Group stops before a box could collapse.
expect {
	var $current = with_house_a(scale_mode)?
	for _ in (0.U64).until(8) {
		$current = click($current, "-0.125")?
	}
	has_text($current, "SCALE x 0.125 y 0.125 z 0.125")
}

## HouseA starts at (4, 2, 1). At spacing 2 the halfway Z rounds up.
expect {
	selected = with_house_a(move_mode)?
	grid = click(click(selected, "View")?, "Grid 2")?
	snapped = click(grid, "Snap 2")?
	again = click(snapped, "Snap 2")?
	expected = click_nth(click_nth(selected, { text: "+0.5", index: 2 })?, { text: "+0.5", index: 2 })?
	markers = view(grid).nodes.keep_oks(
		|node| match node {
			Draw(d) if d.id == 3 => Ok(d.pos)
			_ => Err(Other)
		},
	)
	changes = village_changes(view(snapped))
	window = changes.keep_oks(
		|change| match change {
			Replace([11, 55], Group(_, [Draw(d)])) => Ok(d.pos.z)
			_ => Err(Other)
		},
	)
	expected_pos = {
		x: 4.0.F32,
		y: 2.0.F32,
		z: 2.0.F32,
	}
	displayed = has_text(snapped, "POSITION x 4.0 y 2.0 z 2.0")
	actual =
		\\Marker: ${Str.inspect(markers == [expected_pos])}
		\\Properties: ${Str.inspect(displayed)}
		\\Window: ${Str.inspect(window == [2.0])}
		\\Matches property edits: ${Str.inspect(changes == village_changes(view(expected)))}
		\\Repeat: ${Str.inspect(view(again) == view(snapped))}
	actual ==
		\\Marker: True
		\\Properties: True
		\\Window: True
		\\Matches property edits: True
		\\Repeat: True
}

## At ground level the guide clears the paving and Snap keeps the Group at Y zero.
expect {
	var $current = with_house_a(move_mode)?
	for _ in (0.U64).until(4) {
		$current = click_nth($current, { text: "-0.5", index: 1 })?
	}
	offset = click($current, "-0.5")?
	snapped = click(offset, "Snap 1")?
	scene = view(offset)
	markers = scene.nodes.keep_oks(
		|node| match node {
			Draw(d) if d.id == 3 => Ok(d.pos.y)
			_ => Err(Other)
		},
	)
	grid = scene.debug.lines.keep_if(|line| line.depth == Tested and line.from.y > 0.0)
	actual =
		\\Marker: ${Str.inspect(markers)}
		\\Grid lines: ${Str.inspect(grid.len())}
		\\Position: ${Str.inspect(has_text(snapped, "POSITION x 4.0 y 0.0 z 1.0"))}
	actual ==
		\\Marker: [0.25]
		\\Grid lines: 10
		\\Position: True
}

saved_file : List({ id : U64, pos : Vec3.Vec3 }) -> Manifest
saved_file = |moves| assets.map(
	|entry| match entry.content {
		Prefab(nodes) if entry.name == village => {
			..entry,
			content: Prefab(
				nodes.map(
					|node| match moves.find_first(|move| node.path == [move.id]) {
						Ok({ pos, .. }) => { ..node, pos }
						Err(_) => node
					},
				),
			),
		}
		_ => entry
	},
)

# The app's Commands never come from `click`, so a save goes through the keys.
save_keys : Vocabulary.Input
save_keys = { ..still, held: [Key.code(LeftSuper), Key.code(S)], pressed: [Key.code(S)] }

send : Model, Vocabulary.Input -> { model : Model, commands : List(Command) }
send = |model, input| step(model, input, QueryResults.empty, 0.01)

answered : Vocabulary.Input, [Saved, Failed(Vocabulary.SaveError)] -> Vocabulary.Input
answered = |input, result| { ..input, saves: [{ prefab: village, result }] }

moved_a : Vec3.Vec3
moved_a = { x: 4.5, y: 2.0, z: 1.0 }

moved_b : Vec3.Vec3
moved_b = { x: 9.0, y: 0.0, z: 9.0 }

## Save is in the menu only while an edit is unsaved. It sends the changed field of the changed Group alone.
expect {
	selected = with_house_a(move_mode)?
	moved = click(selected, "+0.5")?
	menu = click(moved, "Prefab")?
	item = labels(view(menu).ui, 0).find_first(|label| label.text == "Save village") ? |_| NotFound
	saved = tap_with(menu, { input: press, over: [item.id] })
	sent = [SavePrefab({ prefab: village, groups: [{ id: 11, name: Keep, pos: Set(moved_a), rot: Keep, scale: Keep }] })]
	actual =
		\\Before an edit: ${Str.inspect(has_text(click(selected, "Prefab")?, "Save village"))}
		\\Mark: ${Str.inspect([selected, moved].map(|model| has_text(model, "Unsaved")))}
		\\Menu: ${Str.inspect(saved.commands == sent)}
		\\Command S: ${Str.inspect(send(moved, save_keys).commands == sent)}
		\\Control S: ${Str.inspect(send(moved, { ..save_keys, held: [Key.code(LeftControl), Key.code(S)] }).commands == sent)}
		\\S alone: ${Str.inspect(send(moved, { ..save_keys, held: [Key.code(S)] }).commands.len())}
		\\Nothing to save: ${Str.inspect(send(selected, save_keys).commands.len())}
	actual ==
		\\Before an edit: False
		\\Mark: [False, True]
		\\Menu: True
		\\Command S: True
		\\Control S: True
		\\S alone: 0
		\\Nothing to save: 0
}

## After a save the mark says Saved. An edit in the step that gets the result stays unsaved.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	pending = send(moved, save_keys).model
	saved = send(pending, answered(still, Saved)).model
	plus = labels(view(pending).ui, 0).find_first(|label| label.text == "+0.5") ? |_| NotFound
	edited = tap_with(pending, { input: answered(press, Saved), over: [plus.id] }).model
	again = send(edited, save_keys).commands
	actual =
		\\Saved: ${Str.inspect(has_text(saved, "Saved") and !has_text(saved, "Unsaved"))}
		\\Edited: ${Str.inspect(has_text(edited, "Unsaved") and !has_text(edited, "Saved"))}
		\\Next save: ${Str.inspect(again == [SavePrefab({ prefab: village, groups: [{ id: 11, name: Keep, pos: Set({ ..moved_a, x: 5.0 }), rot: Keep, scale: Keep }] })])}
	actual ==
		\\Saved: True
		\\Edited: True
		\\Next save: True
}

## A failed save names its reason and keeps the edit. The next edit clears the reason, and a selection does not.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	failed = send(send(moved, save_keys).model, answered(still, Failed(WriteFailed("/work/assets/prefabs/village.json: Permission denied")))).model
	reason = "Not saved. village.json: Permission denied"
	actual =
		\\Reason: ${Str.inspect(has_text(failed, reason) and has_text(failed, "Unsaved"))}
		\\Edit: ${Str.inspect(has_text(failed, "POSITION x 4.5 y 2.0 z 1.0"))}
		\\After a selection: ${Str.inspect(has_text(click(failed, "HouseB")?, reason))}
		\\After an edit: ${Str.inspect(has_text(click(failed, "+0.5")?, reason))}
		\\After the next save: ${Str.inspect(has_text(send(failed, save_keys).model, reason))}
		\\Same Command: ${Str.inspect(send(failed, save_keys).commands == send(moved, save_keys).commands)}
	actual ==
		\\Reason: True
		\\Edit: True
		\\After a selection: True
		\\After an edit: False
		\\After the next save: False
		\\Same Command: True
}

## The new tree can come before or after the result. Both keep the selection, Edit mode, framing and open menu.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	open = click(click(moved, "Frame Group")?, "View")?
	pending = send(open, save_keys).model
	file = saved_file([{ id: 11, pos: moved_a }])
	before = send(loaded(pending, "editor", file), answered(still, Saved)).model
	after = loaded(send(pending, answered(still, Saved)).model, "editor", file)
	actual =
		\\Same view: ${Str.inspect(view(before) == view(after))}
		\\Camera: ${Str.inspect(view(before).camera == view(open).camera)}
		\\Menu and mode: ${Str.inspect(has_text(before, "Grid 2") and has_text(before, "+0.5"))}
		\\Placement: ${Str.inspect(has_text(before, "POSITION x 4.5 y 2.0 z 1.0"))}
		\\Saved: ${Str.inspect(has_text(before, "Saved") and !has_text(before, "Unsaved"))}
		\\Reopened: ${Str.inspect(has_text(click(loaded(init(config).model, "editor", file), "HouseA")?, "POSITION x 4.5 y 2.0 z 1.0"))}
	actual ==
		\\Same view: True
		\\Camera: True
		\\Menu and mode: True
		\\Placement: True
		\\Saved: True
		\\Reopened: True
}

## A new tree brings an agent's placement of HouseB and keeps the unsaved edit of HouseA, also while a source is open.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	source = click(moved, "Open source Prefab")?
	file = saved_file([{ id: 44, pos: moved_b }])
	back = click(loaded(source, "editor", file), "Back to village")?
	seen = [loaded(moved, "editor", file), back].map(
		|model| {
			house_b = click(model, "HouseB")
			house_a = click(model, "HouseA")
			lists = |found, text| found.map_ok(|each| has_text(each, text)) ?? False
			lists(house_b, "POSITION x 9.0 y 0.0 z 9.0") and lists(house_a, "POSITION x 4.5 y 2.0 z 1.0")
		},
	)
	sent = send(back, save_keys).commands
	only_a = sent.join_map(
		|command| match command {
			SavePrefab({ groups, .. }) => groups.map(|group| group.id)
			_ => []
		},
	)
	{ seen, source: has_text(loaded(source, "editor", file), "house_a Source Prefab"), only_a } == { seen: [True, True], source: True, only_a: [11] }
}

saves_of : List({ id : U64, pos : Vec3.Vec3 }) -> List(Command)
saves_of = |moves| [SavePrefab({ prefab: village, groups: moves.map(|{ id, pos }| { id, name: Keep, pos: Set(pos), rot: Keep, scale: Keep }) })]

# The file after someone removed HouseA from it.
without_a : Manifest -> Manifest
without_a = |manifest| manifest.map(
	|entry| match entry.content {
		Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.drop_if(|node| node.path.starts_with([11]))) }
		_ => entry
	},
)

no_group : Vocabulary.Input
no_group = answered(still, Failed(UnknownGroup(11)))

lost_a = "The edit of HouseA had no Group to go to"

## A save goes on without a Group that the file lost. The bar names it, and the Tree shows the file.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	both = click(click(moved, "HouseB")?, "+0.5")?
	b_pos = { x: 4.5, y: 2.0, z: 1.0 }
	file = without_a(saved_file([{ id: 44, pos: b_pos }]))
	sent = send(both, save_keys)
	again = send(sent.model, no_group)
	before = send(loaded(again.model, "editor", file), answered(still, Saved)).model
	after = loaded(send(again.model, answered(still, Saved)).model, "editor", file)
	edited = click(before, "+0.5")?
	actual =
		\\First: ${Str.inspect(sent.commands == saves_of([{ id: 44, pos: b_pos }, { id: 11, pos: moved_a }]))}
		\\Second: ${Str.inspect(again.commands == saves_of([{ id: 44, pos: b_pos }]))}
		\\Same view: ${Str.inspect(view(before) == view(after))}
		\\Lost: ${Str.inspect(has_text(before, lost_a))}
		\\Saved: ${Str.inspect(has_text(before, "Saved") and !has_text(before, "Unsaved"))}
		\\HouseA in the Tree: ${Str.inspect(click(before, "HouseA").is_ok())}
		\\HouseB: ${Str.inspect(has_text(before, "POSITION x 4.5 y 2.0 z 1.0"))}
		\\Lost after an edit: ${Str.inspect(has_text(edited, lost_a))}
		\\Lost after the next save: ${Str.inspect(has_text(send(edited, save_keys).model, lost_a))}
	actual ==
		\\First: True
		\\Second: True
		\\Same view: True
		\\Lost: True
		\\Saved: True
		\\HouseA in the Tree: False
		\\HouseB: True
		\\Lost after an edit: True
		\\Lost after the next save: False
}

## If the lost Group had the only edit, the Editor reads the file again and does not say Saved.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	again = send(send(moved, save_keys).model, no_group)
	seen = loaded(send(again.model, answered(still, Saved)).model, "editor", without_a(assets))
	{ commands: again.commands, lost: has_text(seen, lost_a), saved: has_text(seen, "Saved") } == { commands: saves_of([]), lost: True, saved: False }
}

## A lost Group keeps its edit while the second save fails.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	again = send(send(moved, save_keys).model, no_group).model
	failed = send(again, answered(still, Failed(WriteFailed("disk full")))).model
	{ reason: has_text(failed, "Not saved. disk full"), edit: has_text(failed, "POSITION x 4.5 y 2.0 z 1.0"), next: send(failed, save_keys).commands } == { reason: True, edit: True, next: saves_of([{ id: 11, pos: moved_a }]) }
}

# Clicks a field of the Properties card, removes its text and types another.
# `row` is 0 for Position, 1 for Rotation and 2 for Scale.
type_in : Model, { axis : Str, row : U64, text : Str } -> Try(Model, [NotFound])
type_in = |model, { axis, row, text }| {
	open = click_nth(model, { text: axis, index: row })?
	empty = List.repeat({}, 12).fold(open, |each, _| press_key(each, Backspace))
	Ok(send(empty, { ..still, text }).model)
}

press_key : Model, Key -> Model
press_key = |model, key| send(model, { ..still, pressed: [Key.code(key)] }).model

# The file after the host wrote the placements of a save.
file_after : List(Command) -> Manifest
file_after = |commands| {
	groups = commands.join_map(
		|command| match command {
			SavePrefab(saved) => saved.groups
			_ => []
		},
	)
	set = |field, kept| match field {
		Set(value) => value
		Keep => kept
	}
	assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => {
				..entry,
				content: Prefab(
					nodes.map(
						|node| match groups.find_first(|group| node.path == [group.id]) {
							Ok({ name, pos, rot, scale, .. }) => { ..node, name: set(name, node.name), pos: set(pos, node.pos), rot: set(rot, node.rot), scale: set(scale, node.scale) }
							Err(_) => node
						},
					),
				),
			}
			_ => entry
		},
	)
}

## A typed position moves the Group when Enter applies it, and Tab goes on to the next field. A save sends the position alone.
expect {
	typing = type_in(click(opened, "HouseA")?, { axis: "x", row: 0, text: "-8.25" })?
	x = press_key(typing, Enter)
	y = press_key(type_in(typing, { axis: "y", row: 0, text: "3" })?, Tab)
	z = press_key(send(y, { ..still, text: "5" }).model, Enter)
	actual =
		\\While typing: ${Str.inspect(village_changes(view(typing)) == village_changes(view(click(opened, "HouseA")?)))}
		\\Enter: ${Str.inspect(has_text(x, "POSITION x -8.25 y 2.0 z 1.0"))}
		\\Tab: ${Str.inspect(has_text(z, "POSITION x -8.25 y 3.0 z 5.0"))}
		\\Save: ${Str.inspect(send(x, save_keys).commands == saves_of([{ id: 11, pos: { x: -8.25, y: 2.0, z: 1.0 } }]))}
	actual ==
		\\While typing: True
		\\Enter: True
		\\Tab: True
		\\Save: True
}

## Typed degrees show the same after a save and a new start, also near 90 and 180. The other two axes keep their values.
expect {
	cases = [("x", "90"), ("x", "-89.999"), ("y", "90"), ("y", "89.99"), ("y", "180"), ("y", "-179.999"), ("z", "180")]
	rows = cases.map(
		|(axis, text)| {
			turned = type_in(click(opened, "HouseA")?, { axis, row: 1, text }).map_ok(|model| press_key(model, Enter))?
			start = loaded(init(config).model, "editor", file_after(send(turned, save_keys).commands))
			again = click(start, "HouseA")?
			number = if (text.contains(".")) text else "${text}.0"
			shown = |name| if (name == axis) number else "0.0"
			wanted = "ROTATION x ${shown("x")} y ${shown("y")} z ${shown("z")}"
			Ok({ typed: has_text(turned, wanted), again: has_text(again, wanted), saves: send(again, save_keys).commands.len() })
		},
	)
	rows == cases.map(|_| Ok({ typed: True, again: True, saves: 0 }))
}

## A second axis keeps the first one, also when the first is at 90.
expect {
	first = press_key(type_in(click(opened, "HouseA")?, { axis: "x", row: 1, text: "90" })?, Enter)
	second = press_key(type_in(first, { axis: "y", row: 1, text: "30" })?, Enter)
	third = press_key(type_in(second, { axis: "z", row: 1, text: "20" })?, Enter)
	has_text(third, "ROTATION x 90.0 y 30.0 z 20.0")
}

## An untouched field and an edit that Escape ends leave nothing to save, also in a rotation that no round degrees give.
expect {
	odd = { x: 0.1, y: 0.7, z: -0.1, w: 0.7 }
	file = assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.map(|node| if (node.path == [11]) { ..node, rot: odd } else node)) }
			_ => entry
		},
	)
	selected = click(loaded(init(config).model, "editor", file), "HouseA")?
	walked = List.repeat({}, 9).fold(click_nth(selected, { text: "x", index: 0 })?, |model, _| press_key(model, Tab))
	cancelled = press_key(type_in(selected, { axis: "y", row: 1, text: "45" })?, Escape)
	[walked, cancelled].map(|model| (has_text(model, "Unsaved"), send(model, save_keys).commands.len(), village_changes(view(model)) == village_changes(view(selected)))) == [(False, 0, True), (False, 0, True)]
}

## Cmd+S and Ctrl+S apply the edit and then save it.
expect {
	typing = type_in(click(opened, "HouseA")?, { axis: "x", row: 0, text: "4.5" })?
	control = { ..save_keys, held: [Key.code(LeftControl), Key.code(S)] }
	[save_keys, control].map(|keys| send(typing, keys).commands) == [saves_of([{ id: 11, pos: moved_a }]), saves_of([{ id: 11, pos: moved_a }])]
}

## Cmd+S and Ctrl+S save also when the modifier goes up or down in the step of the S. AltGr still saves nothing.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	codes = |keys| keys.map(Key.code)
	late = |held| send(send(moved, { ..still, held: codes(held) }).model, { ..still, pressed: codes([S]) }).commands.len()
	quick = |pressed| send(moved, { ..still, pressed: codes(pressed) }).commands.len()
	{
		up: [[LeftSuper], [RightControl], [LeftControl, RightAlt], []].map(late),
		both: [[LeftSuper, S], [LeftControl, S], [LeftControl, RightAlt, S]].map(quick),
	} == { up: [1, 1, 0, 0], both: [1, 1, 0] }
}

## A click on another Group applies the edit to the Group that has it. The new Group keeps its values.
expect {
	typing = type_in(click(opened, "HouseA")?, { axis: "x", row: 0, text: "-8.25" })?
	other = click(typing, "HouseB")?
	back = click(other, "HouseA")?
	{ b: has_text(other, "HouseB Group [0x000000000000002c] POSITION x 4.0"), a: has_text(back, "POSITION x -8.25"), next: has_text(press_key(send(other, { ..still, text: "9" }).model, Enter), "POSITION x 4.0") } == { b: True, a: True, next: True }
}

## A step button and Snap start from the number that their press applies.
expect {
	typing = type_in(with_house_a(move_mode)?, { axis: "x", row: 0, text: "7.25" })?
	{ step: has_text(click(typing, "+0.5")?, "POSITION x 7.75 y 2.0 z 1.0"), snap: has_text(click(typing, "Snap 1")?, "POSITION x 7.0 y 2.0 z 1.0") } == { step: True, snap: True }
}

## A bad number and a scale of zero do not apply. A save keeps the edit open and sends the rest.
expect {
	selected = click(opened, "HouseA")?
	bad = type_in(selected, { axis: "x", row: 0, text: "1.2.3" })?
	flat = type_in(selected, { axis: "y", row: 2, text: "0" })?
	is_kept = |model| [press_key(model, Enter), send(model, save_keys).model].all(|after| view(after) == view(model))
	{ kept: [bad, flat].map(is_kept), left: [bad, flat].map(|model| village_changes(view(tap(model, []))) == village_changes(view(selected))) } == { kept: [True, True], left: [True, True] }
}

## The arrow keys, Enter and Space of an edit move no selection and open no menu.
expect {
	typing = press_key(click_nth(click(opened, "HouseA")?, { text: "x", index: 0 })?, End)
	after = [Up, Down, Space, Left, Right].fold(typing, press_key)
	view(after) == view(typing)
}

# Clicks the name in the Properties card. HouseA is also a row of the Tree,
# which comes first.
click_name : Model, Str -> Try(Model, [NotFound])
click_name = |model, name| click_nth(model, { text: name, index: 1 })

# Clicks the name twice, which selects its one word, and types another.
rename : Model, { from : Str, to : Str } -> Try(Model, [NotFound])
rename = |model, { from, to }| Ok(send(click_name(click_name(model, from)?, from)?, { ..still, text: to }).model)

set_name : Str -> List(Command)
set_name = |name| [SavePrefab({ prefab: village, groups: [{ id: 11, name: Set(name), pos: Keep, rot: Keep, scale: Keep }] })]

## A typed name shows in the Tree when Enter applies it. The save sends the name alone, and the next start shows it.
expect {
	typing = rename(click(opened, "HouseA")?, { from: "HouseA", to: "The \"Old\" Inn " })?
	done = press_key(typing, Enter)
	saved = send(done, save_keys).commands
	again = loaded(init(config).model, "editor", file_after(saved))
	name = "The \"Old\" Inn"
	actual =
		\\Tree: ${Str.inspect(has_text(typing, "HouseA Group prefab/house_a") and has_text(done, "${name} Group prefab/house_a"))}
		\\Mark: ${Str.inspect([typing, done].map(|model| has_text(model, "Unsaved")))}
		\\Save: ${Str.inspect(saved == set_name(name))}
		\\Next start: ${Str.inspect(click(again, name).map_ok(|model| has_text(model, "${name} Group [0x000000000000000b]")))}
	actual ==
		\\Tree: True
		\\Mark: [False, True]
		\\Save: True
		\\Next start: Ok(True)
}

## Cmd+S and Ctrl+S apply the name and save it in the same step. Ctrl+Alt+S is AltGr and saves nothing.
expect {
	typing = rename(click(opened, "HouseA")?, { from: "HouseA", to: "Inn" })?
	keys = |held| { ..save_keys, held: held.map(Key.code) }
	[[LeftSuper, S], [LeftControl, S], [LeftControl, RightAlt, S]].map(|held| send(typing, keys(held)).commands) == [set_name("Inn"), set_name("Inn"), []]
}

## A blank name and Escape keep the old name. A name typed back has nothing to save.
expect {
	selected = click(opened, "HouseA")?
	named = |text, key| rename(selected, { from: "HouseA", to: text }).map_ok(|model| press_key(model, key))
	inn = named("Inn", Enter)?
	back = press_key(rename(inn, { from: "Inn", to: "HouseA" })?, Enter)
	[named("  ", Enter)?, named("Inn", Escape)?, back].map(|model| (has_text(model, "HouseA Group [0x"), has_text(model, "Unsaved"))) == [(True, False), (True, False), (True, False)]
}

## Keys of the Tree, the menus and Space do nothing else while the name has the edit.
expect {
	typing = click_name(click(opened, "HouseA")?, "HouseA")?
	after = [Up, Down, Space, Home, End].fold(typing, press_key)
	seen = |model| (model.shell.view(), model.controls, has_text(model, "Open prefab/house_a"))
	seen(after) == seen(typing)
}

## Tab goes from the name to Position x and applies the name. Shift-Tab goes back.
expect {
	typing = rename(click(opened, "HouseA")?, { from: "HouseA", to: "Inn" })?
	x = send(press_key(typing, Tab), { ..still, text: "7" }).model
	back = send(x, { ..still, held: [Key.code(LeftShift)], pressed: [Key.code(Tab)] }).model
	done = press_key(send(back, { ..still, text: "Mill" }).model, Enter)
	has_text(done, "Mill Group [0x000000000000000b] POSITION x 7.0")
}

## A copy of the name goes to the clipboard, and a cut removes it only after the clipboard has it.
expect {
	on_mac = loaded(init({ ..config, system: MacOS }).model, "editor", assets)
	keys = |key| { ..still, held: [Key.code(LeftSuper)], pressed: [Key.code(key)] }
	typing = click_name(click_name(click(on_mac, "HouseA")?, "HouseA")?, "HouseA")?
	cut = send(typing, keys(X))
	answers = [Copied, Refused].map(|copy| has_text(send(cut.model, { ..still, copies: [copy] }).model, "HouseA Group [0x"))
	(send(typing, keys(C)).commands, cut.commands, answers) == ([Copy("HouseA")], [Copy("HouseA")], [False, True])
}
