app [init, launch, loaded, step, view] {
	editor: "../../editor/main.roc",
	mesh: "../../packages/mesh/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "0.1.0",
	ui: "../../packages/ui/main.roc",
}

import Panes
import editor.Editor
import editor.Shell
import mesh.Mesh
import ui.Button
import ui.Widget
import ui.Ui
import pf.Config
import pf.Draw
import pf.Input
import pf.Launch
import pf.Light
import pf.Prefab
import pf.QueryResults
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest]

village = "prefab/village"

Model : {
	shell : Shell,
	preview : [Loading, Missing, Ready(U32)],
	manifest : Manifest,
	buttons : Button,
	camera : Vocabulary.Camera,
	sources : List({ path : Editor.Path, name : Str }),
	node_count : U64,
	highlights : List({ path : Editor.Path, draw : Vocabulary.Draw }),
}

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_| {
	..Launch.default,
	window: { ..Launch.default.window, width: 1280, height: 720, title: "Rocco Editor" },
	capacity: { ..Launch.default.capacity, meshes: 128, draws: 32768 },
}

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_| {
	model: { ..open_prefab([], village), preview: Loading },
	commands: [Load({ pack: "editor", assets: [village] })],
}

loaded : Model, Str, Manifest -> Model
loaded = |_, _, manifest| open_prefab(manifest, village)

open_prefab : Manifest, Str -> Model
open_prefab = |manifest, name| {
	nodes = Prefab.nodes(manifest, name)
	groups = nodes.keep_oks(
		|node| match node.kind {
			Group => Ok({ path: node.path, name: node.name, pos: node.pos, rot: node.rot, scale: node.scale })
			_ => Err(Other)
		},
	)
	# Replace takes the composed Pose in the open Prefab's space. Keep only
	# the Draws a Group can highlight. The host expands everything else.
	highlights = Prefab.world(manifest, { name, at: Prefab.identity }).keep_oks(
		|placed| match placed.node.kind {
			Draw(d) if groups.any(|group| placed.path.starts_with(group.path)) => Ok({
				path: placed.path,
				draw: {
					..Draw.default,
					mesh: Mesh.resolve(manifest, d.mesh),
					pos: placed.pos,
					rot: placed.rot,
					scale: placed.scale,
					tint: d.tint,
					casts_shadow: d.casts_shadow,
					glow: { r: 0.0, g: 0.55, b: 0.65 },
				},
			})
			_ => Err(Other)
		},
	)
	sources = nodes.keep_oks(
		|node| match node.kind {
			Prefab(child) if node.path.len() > 1 and Mesh.resolve(manifest, child) != 0 =>
				Ok({ path: node.path.drop_last(1), name: child })
			_ => Err(Other)
		},
	)
	{
		shell: Shell.init({ name, groups }),
		preview: match Mesh.resolve(manifest, name) {
			0 => Missing
			id => Ready(id)
		},
		manifest,
		buttons: Button.idle,
		highlights,
		sources,
		camera: camera(name, nodes),
		node_count: nodes.len(),
	}
}

# The house files keep the village coordinates. Their Group origins are
# all zero, so aim at the authored box in each source instead.
camera : Str, List(Vocabulary.PrefabNode) -> Vocabulary.Camera
camera = |name, nodes| {
	if name == village {
		return {
			..Scene.empty.camera,
			eye: { x: 6.0, y: 24.0, z: 26.0 },
			target: { x: 0.0, y: 1.0, z: -5.0 },
		}
	}
	target = nodes.find_first(
		|node| match node.kind {
			Collider(Box(_)) => True
			_ => False
		},
	).map_ok(|node| node.pos) ?? Prefab.identity.pos
	{
		..Scene.empty.camera,
		target: { ..target, y: target.y + 1.0 },
		eye: { x: target.x + 10.0, y: target.y + 7.0, z: target.z + 13.0 },
	}
}

source_for : Model, Editor.Selection -> [NoSource, Source(Str)]
source_for = |model, selection| match selection {
	NoSelection => NoSource
	Selected(path) => match model.sources.find_first(|source| source.path == path) {
		Ok(source) => Source(source.name)
		Err(NotFound) => NoSource
	}
}

# Resolve the click against the view that supplied the hit. Only the
# authored Path (or a document name) survives into the write.
route : Model, List(Widget.Event) -> [Tree(List([Click(Editor.Path)])), Open(Str)]
route = |model, events| {
	if events.is_empty() {
		return Tree([])
	}
	panes = model.shell.view()
	if panes.preview.prefab.name != village and events.contains(Clicked(Panes.back_id)) {
		return Open(village)
	}
	match (panes.preview.selection, source_for(model, panes.preview.selection)) {
		(Selected(path), Source(name)) if events.contains(Clicked(Panes.open_id(path))) => Open(name)
		_ => Tree(
			panes.tree.rows.keep_oks(
				|row| if (events.contains(Clicked(Panes.row_id(row.path)))) Ok(Click(row.path)) else Err(Idle),
			),
		)
	}
}

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, _dt| {
	pointer = model.buttons.update({ input, results })
	action = route(model, pointer.events)
	tree = match action {
		Tree(clicks) => clicks
		Open(_) => []
	}
	next = model.shell.step({ tree, properties: [] })
	updated = match action {
		Open(name) => open_prefab(model.manifest, name)
		Tree(_) => { ..model, shell: next.model, buttons: pointer.buttons }
	}
	{ model: updated, commands: [] }
}

notice : Str -> Vocabulary.Scene
notice = |message| {
	panel = Ui.panel(CenterCenter, { x: 0.0, y: 0.0 })
	{ ..Scene.empty, ui: [Panel(panel, [Text(Ui.label(message))])] }
}

view : Model -> Vocabulary.Scene
view = |model| {
	id = match model.preview {
		Loading => return notice("Loading prefab/village ...")
		Missing => return notice("Cannot open prefab/village. Set ROCCO_ASSETS to examples/village/assets.")
		Ready(found) => found
	}
	panes = model.shell.view()
	changes = match panes.preview.selection {
		NoSelection => []
		Selected(path) => model.highlights.keep_oks(
			|item| {
				if (item.path.starts_with(path)) Ok(Replace(item.path, Draw(item.draw))) else Err(Other)
			},
		)
	}
	placement = Prefab.identity
	{
		..Scene.empty,
		camera: model.camera,
		environment: { ..Scene.empty.environment, clear: { r: 0.16, g: 0.23, b: 0.32 } },
		ui: Panes.view(
			panes,
			{
				buttons: model.buttons,
				source: source_for(model, panes.preview.selection),
				document: if (panes.preview.prefab.name == village) Village else House(model.node_count),
			},
		),
		nodes: [
			Light(Light.ambient({ r: 0.55, g: 0.60, b: 0.72 })),
			Light(Light.sun({ x: -0.45, y: -0.85, z: -0.35 }, { r: 3.0, g: 2.8, b: 2.5 })),
			Draw({
				..Draw.default,
				id: 1,
				mesh: Mesh.primitive(Plane),
				pos: { x: 0.0, y: -0.02, z: 0.0 },
				scale: { x: 100.0, y: 1.0, z: 100.0 },
				tint: { r: 0.18, g: 0.26, b: 0.17 },
			}),
			Prefab({ id: 2, prefab: id, pos: placement.pos, rot: placement.rot, scale: placement.scale, changes }),
		],
	}
}

## Opening the Editor requests the village alone and places it in the main Scene.
expect {
	start = init(Config.empty)
	scene = view(loaded(start.model, "editor", assets))
	actual = scene.nodes.keep_oks(
		|node| match node {
			Prefab(p) => Ok({ id: p.prefab, changes: p.changes.len() })
			_ => Err(Other)
		},
	)
	{ commands: start.commands, placed: actual } == {
		commands: [Load({ pack: "editor", assets: ["prefab/village"] })],
		placed: [{ id: 19, changes: 0 }],
	}
}

# Two houses instance the same wall. The window belongs to the Group directly.
group_a : Vocabulary.PrefabNode
group_a = {
	name: "HouseA",
	path: [11],
	tags: [],
	properties: [],
	kind: Group,
	pos: { x: 4.0, y: 2.0, z: 1.0 },
	rot: Prefab.identity.rot,
	scale: Prefab.identity.scale,
}

wall : Vocabulary.PrefabNode
wall = {
	..group_a,
	path: [33],
	name: "Wall",
	pos: { x: 1.0, y: 0.0, z: 0.0 },
	kind: Draw({ mesh: "primitive/cube", tint: Draw.default.tint, glow: Draw.default.glow, casts_shadow: True }),
}

assets : Manifest
assets = {
	source = { ..group_a, name: "House", path: [11, 22], kind: Prefab("prefab/house_a"), pos: Prefab.identity.pos }
	entry = {
		name: "prefab/house_a",
		id: 23,
		clips: [],
		scatters: [],
		size: { w: 0, h: 0 },
		duration: 0.0,
		content: Prefab([wall]),
	}
	[
		{
			..entry,
			name: "prefab/village",
			id: 19,
			content: Prefab([
				{ ..group_a, name: "HouseB", path: [44] },
				{ ..source, path: [44, 22] },
				group_a,
				source,
				{ ..wall, path: [11, 55], name: "Window" },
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
click = |model, text| {
	button = labels(view(model).ui, 0).find_first(|item| item.id != 0 and item.text == text)?
	input = { ..Input.empty, pointer: { ..Input.empty.pointer, pressed: [0], released: [0] } }
	results = { ..QueryResults.empty, ui: { over: [button.id], scroll: [] } }
	Ok(step(model, input, results, 0.01).model)
}

## Selecting HouseA keeps the village open and highlights only its nested wall and sibling window.
expect {
	opened = loaded(init(Config.empty).model, "editor", assets)
	selected = click(opened, "HouseA")?
	scene = view(selected)
	lines = labels(scene.ui, 0).map(|item| item.text)
	highlighted = scene.nodes.join_map(
		|node| match node {
			Prefab(p) if p.prefab == 19 => p.changes.keep_oks(
				|change| match change {
					Replace(path, Draw(d)) if d.glow != Draw.default.glow => Ok({ path, x: d.pos.x })
					_ => Err(Other)
				},
			)
			_ => []
		},
	)
	{ row: lines.contains("> HouseA"), group: lines.contains("Group / HouseA"), highlighted } == {
		row: True,
		group: True,
		highlighted: [{ path: [11, 22, 33], x: 5.0 }, { path: [11, 55], x: 5.0 }],
	}
}

## Opening the source changes the document and camera, clears selection and offers a return.
expect {
	opened = loaded(init(Config.empty).model, "editor", assets)
	selected = click(opened, "HouseA")?
	source = click(selected, "Open source Prefab")?
	scene = view(source)
	lines = labels(scene.ui, 0).map(|item| item.text)
	back = click(source, "Back to village")?
	{
		title: lines.contains("prefab/house_a"),
		stale: lines.contains("Group / HouseA"),
		source: scene.nodes.any(
			|node| match node {
				Prefab(p) => p.prefab == 23 and p.changes.is_empty()
				_ => False
			},
		),
		reframed: scene.camera != view(opened).camera,
		returned: view(back) == view(opened),
	} == {
		title: True,
		stale: False,
		source: True,
		reframed: True,
		returned: True,
	}
}

## A missing village shows where to find its assets instead of leaving a blank window.
expect {
	missing = loaded(init(Config.empty).model, "editor", [])
	labels(view(missing).ui, 0).any(|line| line.text.contains("examples/village/assets"))
}
