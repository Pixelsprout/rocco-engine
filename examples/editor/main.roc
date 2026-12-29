app [init, launch, loaded, step, view] {
	editor: "../../editor/main.roc",
	linalg: "../../packages/linalg/main.roc",
	mesh: "../../packages/mesh/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "0.1.0",
	ui: "../../packages/ui/main.roc",
}

import Placement
import Panes
import Preview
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
	placement : Placement,
	preview : [Loading, Missing, Ready(U32)],
	manifest : Manifest,
	buttons : Button,
	camera : Vocabulary.Camera,
	sources : List({ path : Editor.Path, name : Str }),
	document : Panes.Document,
	changes : List(Preview.Change),
}

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| {
	..Launch.default,
	window: {
		..Launch.default.window,
		width: 1280,
		height: 720,
		title: "Rocco Editor",
	},
	capacity: {
		..Launch.default.capacity,
		meshes: 128,
		draws: 32768,
	},
}

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	model: {
		..open_prefab([], Village),
		preview: Loading,
	},
	commands: [Load({ pack: "editor", assets: [village] })],
}

loaded : Model, Str, Manifest -> Model
loaded = |_model, _pack, manifest| open_prefab(manifest, Village)

Destination : [Village, Source(Str, Editor.Prefab), Back(Editor.Prefab)]

open_prefab : Manifest, Destination -> Model
open_prefab = |manifest, destination| {
	{ prefab, document } = match destination {
		Village => {
			prefab: authored_prefab(manifest, village),
			document: Village,
		}
		Source(name, parent) => {
			prefab: authored_prefab(manifest, name),
			document: House({ node_count: Prefab.nodes(manifest, name).len(), parent }),
		}
		Back(parent) => { prefab: parent, document: Village }
	}
	shell = Shell.init(prefab)
	nodes = Prefab.nodes(manifest, prefab.name)
	sources = nodes.keep_oks(
		|node| match node.kind {
			Prefab(child) if node.path.len() > 1 and Mesh.resolve(manifest, child) != 0 =>
				Ok({ path: node.path.drop_last(1), name: child })
			_ => Err(Other)
		},
	)
	{
		shell,
		placement: Placement.init({}).model,
		preview: match Mesh.resolve(manifest, prefab.name) {
			0 => Missing
			id => Ready(id)
		},
		manifest,
		buttons: Button.idle,
		changes: Preview.changes(manifest, shell.view().preview),
		sources,
		camera: camera(document, nodes),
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

# The house files keep the village coordinates. Their Group origins are
# all zero, so aim at the authored box in each source instead.
camera : Panes.Document, List(Vocabulary.PrefabNode) -> Vocabulary.Camera
camera = |document, nodes| {
	if document == Village {
		return {
			..Scene.empty.camera,
			eye: {
				x: 6.0,
				y: 24.0,
				z: 26.0,
			},
			target: {
				x: 0.0,
				y: 1.0,
				z: -5.0,
			},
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
		eye: {
			x: target.x + 10.0,
			y: target.y + 7.0,
			z: target.z + 13.0,
		},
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
# authored Path travels in a transform Command.
route : Model, List(Widget.Event) -> [Edit(Shell.Input), Open(Destination)]
route = |model, events| {
	if events.is_empty() {
		return Edit({ tree: [], properties: [] })
	}
	panes = model.shell.view()
	match model.document {
		House({ parent, .. }) if events.contains(Clicked(Panes.back_id)) => return Open(Back(parent))
		_ => {}
	}
	match (panes.preview.selection, source_for(model, panes.preview.selection)) {
		(Selected(path), Source(name)) if events.contains(Clicked(Panes.open_id(path))) =>
			Open(Source(name, panes.preview.prefab))
		_ => Edit({
			properties: Panes.edits(panes.properties, events),
			tree: panes.tree.rows.keep_oks(
				|row| if (events.contains(Clicked(Panes.row_id(row.path)))) Ok(Click(row.path)) else Err(Idle),
			),
		})
	}
}

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, _dt| {
	pointer = model.buttons.update({ input, results })
	action = route(model, pointer.events)
	routed = match action {
		Open(_) => { tree: [], properties: [] }
		Edit(edits) => edits
	}
	placement = model.placement.step({
		context: model.shell.view().preview,
		input: if (model.document == Village) pointer.events else [],
	})
	next = model.shell.step_with({ input: routed, extra: placement.commands })
	updated = match action {
		Open(destination) => { ..open_prefab(model.manifest, destination), placement: model.placement }
		Edit(_) => {
			changes = if next.commands.is_empty() {
				model.changes
			} else {
				Preview.changes(model.manifest, next.model.view().preview)
			}
			{
				..model,
				shell: next.model,
				placement: placement.model,
				buttons: pointer.buttons,
				changes,
			}
		}
	}
	{ model: updated, commands: [] }
}

notice : Str -> Vocabulary.Scene
notice = |message| {
	panel = Ui.panel(CenterCenter, { x: 0.0, y: 0.0 })
	{
		..Scene.empty,
		ui: [Panel(panel, [Text(Ui.label(message))])],
	}
}

view : Model -> Vocabulary.Scene
view = |model| {
	id = match model.preview {
		Loading => return notice("Loading ${village} ...")
		Missing => return notice("Cannot open ${village}. Set ROCCO_ASSETS to examples/village/assets.")
		Ready(found) => found
	}
	panes = model.shell.view()
	placement = Prefab.identity
	guide = match model.document {
		Village => model.placement.view(panes.preview)
		House(_) => { controls: [], nodes: [] }
	}
	{
		..Scene.empty,
		camera: model.camera,
		environment: {
			..Scene.empty.environment,
			clear: {
				r: 0.16,
				g: 0.23,
				b: 0.32,
			},
		},
		ui: Panes.view(
			panes,
			{
				buttons: model.buttons,
				source: source_for(model, panes.preview.selection),
				document: model.document,
				controls: guide.controls,
			},
		),
		nodes: List.join([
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
				Draw({
					..Draw.default,
					id: 1,
					mesh: Mesh.primitive(Plane),
					pos: {
						x: 0.0,
						y: -0.02,
						z: 0.0,
					},
					scale: {
						x: 100.0,
						y: 1.0,
						z: 100.0,
					},
					tint: {
						r: 0.18,
						g: 0.26,
						b: 0.17,
					},
				}),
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
click = |model, text| {
	button = labels(view(model).ui, 0).find_first(|item| item.id != 0 and item.text == text)?
	input = {
		..Input.empty,
		pointer: {
			..Input.empty.pointer,
			pressed: [0],
			released: [0],
		},
	}
	results = { ..QueryResults.empty, ui: { over: [button.id], scroll: [] } }
	Ok(step(model, input, results, 0.01).model)
}

opened : Model
opened = loaded(init(Config.empty).model, "editor", assets)

village_changes : Vocabulary.Scene -> List(Preview.Change)
village_changes = |scene| scene.nodes.join_map(
	|node| match node {
		Prefab(p) if p.prefab == 19 => p.changes
		_ => []
	},
)

## Selecting HouseA keeps the village open and highlights only its nested wall and sibling window.
expect {
	selected = click(opened, "HouseA")?
	scene = view(selected)
	lines = labels(scene.ui, 0).map(|item| item.text)
	highlighted = village_changes(scene).keep_oks(
		|change| match change {
			Replace(path, Draw(d)) if d.glow != Draw.default.glow => Ok({ path, x: d.pos.x })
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
		\\Row: ${Str.inspect(lines.contains("> HouseA"))}
		\\Group: ${Str.inspect(lines.contains("Group / HouseA"))}
		\\Position: ${Str.inspect(lines.contains("4   2   1"))}
		\\Rotation: ${Str.inspect(lines.contains("0   0   0   1"))}
		\\Scale: ${Str.inspect(lines.contains("1   1   1"))}
		\\Draws: ${Str.inspect(highlighted)}
	expected =
		\\Row: True
		\\Group: True
		\\Position: True
		\\Rotation: True
		\\Scale: True
		\\Draws: ${Str.inspect(expected_draws)}
	actual == expected
}

## Opening the source changes the document and camera, clears selection and offers a return.
expect {
	selected = click(opened, "HouseA")?
	source = click(selected, "Open source Prefab")?
	scene = view(source)
	lines = labels(scene.ui, 0).map(|item| item.text)
	back = click(source, "Back to village")?
	placed = scene.nodes.keep_oks(
		|node| match node {
			Prefab(p) if p.changes.is_empty() => Ok(p.prefab)
			_ => Err(Other)
		},
	)
	actual =
		\\Source: ${Str.inspect(lines.contains("prefab/house_a"))}
		\\Old selection: ${Str.inspect(lines.contains("Group / HouseA"))}
		\\Unmodified Prefabs: ${Str.inspect(placed)}
		\\Camera: ${Str.inspect(scene.camera)}
		\\Back to village: ${Str.inspect(view(back) == view(opened))}
	framed : Vocabulary.Camera
	framed = {
		..Scene.empty.camera,
		target: {
			x: 4.0,
			y: 3.0,
			z: 1.0,
		},
		eye: {
			x: 14.0,
			y: 9.0,
			z: 14.0,
		},
	}
	expected =
		\\Source: True
		\\Old selection: False
		\\Unmodified Prefabs: [23]
		\\Camera: ${Str.inspect(framed)}
		\\Back to village: True
	actual == expected
}

## A missing village shows where to find its assets instead of leaving a blank window.
expect {
	missing = loaded(init(Config.empty).model, "editor", [])
	labels(view(missing).ui, 0).any(|line| line.text.contains("examples/village/assets"))
}

## Moving HouseA changes its local value, wall, window and box in the very next Scene.
expect {
	selected = click(opened, "HouseA")?
	moved = click(selected, "X +")?
	scene = view(moved)
	xs = village_changes(scene).keep_oks(
		|change| match change {
			Replace(path, Draw(d)) => Ok({ path, x: d.pos.x })
			Replace(path, Collider(c)) => Ok({ path, x: c.pos.x })
			_ => Err(Other)
		},
	)
	{ position: labels(scene.ui, 0).any(|line| line.text == "4.5   2   1"), xs } == {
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
	selected = click(opened, "HouseA")?
	var $current = selected
	for _ in (0.U64).until(6) {
		$current = click($current, "Yaw +")?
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
			Replace(_, Draw(d)) => Ok(Leaf(pose(d)))
			Replace(_, Collider(c)) => Ok(Bounds(pose(c)))
			_ => Err(Other)
		},
	)
	draw = Leaf({
		x: 4000,
		z: 0,
		yaw_component: 707,
	})
	{ displayed: labels(scene.ui, 0).any(|line| line.text == "0   0.707   0   0.707"), turned } == {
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

## Scaling survives a selection change. HouseA loses its glow but keeps its placement.
expect {
	selected = click(opened, "HouseA")?
	scaled = click(selected, "Scale +")?
	switched = click(scaled, "HouseB")?
	sizes = village_changes(view(switched)).keep_oks(
		|change| match change {
			Replace([11, ..], Draw(d)) if d.glow == Draw.default.glow => Ok(d.scale.x)
			Replace([11, ..], Collider({ shape: Box(half), .. })) => Ok(half.x)
			_ => Err(Other)
		},
	)
	{ displayed: labels(view(scaled).ui, 0).any(|line| line.text == "1.125   1.125   1.125"), sizes } == {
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
	selected = click(opened, "HouseA")?
	moved = click(selected, "Z -")?
	source = click(moved, "Open source Prefab")?
	original = click(selected, "Open source Prefab")?
	back = click(source, "Back to village")?
	reselected = click(back, "HouseA")?
	{ source: view(source), village: view(reselected).nodes } == {
		source: view(original),
		village: view(moved).nodes,
	}
}

## Opposite position steps restore the original placement on every axis.
expect {
	selected = click(opened, "HouseA")?
	var $current = selected
	for title in [
		"X -",
		"Y +",
		"Z -",
	] {
		$current = click($current, title)?
	}
	offset = labels(view($current).ui, 0).any(|line| line.text == "3.5   2.5   0.5")
	for title in [
		"X +",
		"Y -",
		"Z +",
	] {
		$current = click($current, title)?
	}
	{ offset, restored: view($current).nodes == view(selected).nodes } == { offset: True, restored: True }
}

## Shrinking a Group stops before a box could collapse.
expect {
	var $current = click(opened, "HouseA")?
	for _ in (0.U64).until(8) {
		$current = click($current, "Scale -")?
	}
	labels(view($current).ui, 0).any(|line| line.text == "0.125   0.125   0.125")
}

## HouseA starts at (4, 2, 1). At spacing 2 the halfway Z rounds up.
expect {
	selected = click(opened, "HouseA")?
	grid = click(selected, "Grid 2")?
	snapped = click(grid, "Snap")?
	again = click(snapped, "Snap")?
	expected = click(click(selected, "Z +")?, "Z +")?
	markers = view(grid).nodes.keep_oks(
		|node| match node {
			Draw(d) if d.id == 3 => Ok(d.pos)
			_ => Err(Other)
		},
	)
	changes = village_changes(view(snapped))
	window = changes.keep_oks(
		|change| match change {
			Replace([11, 55], Draw(d)) => Ok(d.pos.z)
			_ => Err(Other)
		},
	)
	expected_pos = {
		x: 4.0.F32,
		y: 2.0.F32,
		z: 2.0.F32,
	}
	displayed = labels(view(snapped).ui, 0).any(|line| line.text == "4   2   2")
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
	selected = click(opened, "HouseA")?
	var $current = selected
	for _ in (0.U64).until(4) {
		$current = click($current, "Y -")?
	}
	offset = click($current, "X -")?
	snapped = click(offset, "Snap")?
	guide = view(offset).nodes.keep_oks(
		|node| match node {
			Draw(d) if d.id >= 3 => Ok(d.pos.y)
			_ => Err(Other)
		},
	)
	actual =
		\\Above ground: ${Str.inspect(guide.keep_if(|y| y > 0.0).len())}
		\\Local XYZ: ${Str.inspect(labels(view(snapped).ui, 0).any(|line| line.text == "4   0   1"))}
	actual ==
		\\Above ground: 11
		\\Local XYZ: True
}
