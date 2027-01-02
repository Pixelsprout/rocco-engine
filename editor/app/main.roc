app [init, launch, loaded, step, view] {
	cam: "../../packages/camera/main.roc",
	editor: "../main.roc",
	linalg: "../../packages/linalg/main.roc",
	mesh: "../../packages/mesh/main.roc",
	pf: platform "../../platform/main.roc",
	project: "../project/main.roc",
	roc: "0.1.0",
	ui: "../../packages/ui/main.roc",
}

import Arrange
import Bar
import EditorOutline
import FreeCamera
import Handle
import Host
import Launcher
import LauncherPane
import Leaving
import LocalIds
import Marks
import Nodes
import Placement
import PanelId
import Packs
import Panes
import Pick
import Pictures
import Placing
import Preview
import ProjectAssets
import Recents
import Run
import Saves
import ScenePane
import Session
import Shapes
import Start
import Undoing
import Unsaved
import StoredTheme
import cam.Camera
import editor.Editor
import editor.Shell
import linalg.Vec3
import mesh.Mesh
import ui.Focus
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
import pf.ManifestEntry
import pf.MouseButton
import pf.Port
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
	preview : [Choosing(Launcher), Closed(Str), Loading, Missing, Ready(U32)],
	around : Around,
	icons : U32,
	manifest : Manifest,
	assets : List(Editor.Asset),
	controls : Panes.Controls,
	widgets : Panes.Widgets,
	save_shortcut : Shortcut,
	undo_shortcut : Shortcut,
	window : ScenePane.Window,
	camera : FreeCamera,
	pick : Pick,
	handle : Handle,
	marks : List(Marks.Mark),
	facts : Try(Nodes.Facts, [NotOne]),
	sources : List(Nodes.Source),
	document : Panes.Document,
	shown : Preview.Shown,
	placing : Placing,
	notices : List(Str),
}

# What stays when another Prefab opens. `names` are the assets of the project,
# `ids` makes the ids of new nodes, and `run` is the game that the person plays.
Around : { ids : LocalIds, session : Session, leaving : Leaving, packs : Packs, pictures : Pictures, names : List(Str), run : Run }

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
		# The old Prefab stays until the new one is loaded, and one that gets its
		# picture can be there too, so all three need a place.
		meshes: 768,
		draws: 32768,
	},
	assets: Start.assets(config),
	store: "editor",
}

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| {
	begin = |folder, preview| {
		{ session, commands } = Session.start(config, { folder, prefabs: Start.prefabs(config) })
		{ run, commands: run_commands } = Run.start(folder)
		around = { ids: LocalIds.start({ seed: config.seed, unix_seconds: config.started.unix_seconds }), session, leaving: Leaving.staying, packs: Packs.none, pictures: Pictures.none, names: ProjectAssets.names(config), run }
		{
			model: { ..open_prefab({ system: config.system, manifest: [], theme: StoredTheme.read(config.saved), project: { folder, root: NoPrefab }, around }, Root), preview },
			# The launcher has no project to play.
			commands: if (folder == "") commands else run_commands.concat(commands),
		}
	}
	choosing = |answers| {
		launcher = Launcher.init({ folder: Start.started_in(config), system: config.system, clock: config.started, saved: config.saved, window: { width: 1440.0, height: 900.0 } }).receive(answers).launcher
		{ model, commands } = begin("", Choosing(launcher))
		{ model, commands: commands.append(load_own) }
	}
	match Start.read(config) {
		Launcher => choosing([])
		Open({ folder, root }) => {
			{ model, commands } = begin(folder, Loading)
			opened = open_root(model, root)
			{ model: opened.model, commands: List.join([[load_own], opened.commands, commands]) }
		}
		Pick({ folder, message }) => {
			{ model, commands } = begin(folder, Closed(message))
			{ model: { ..model, widgets: Panes.on_assets(model.widgets) }, commands: [load_own].concat(commands) }
		}
		Refused(message) => choosing([NotOpened(message)])
	}
}

# The Editor's own assets stay for the whole run, whatever Prefab is open.
own_pack = "editor"

load_own : Command
load_own = Load({ pack: own_pack, assets: ProjectAssets.own })

icons = "image/editor_icons"

# The undo history, the selection and the camera belong to one Prefab, so they
# start again. The rest of the Editor stays.
open_root : Model, Str -> { model : Model, commands : List(Command) }
open_root = |model, root| {
	{ packs, commands } = model.around.packs.open(root)
	next = reopen({ ..model, manifest: [], project: { ..model.project, root: Prefab(root) }, around: { ..model.around, packs } }, Root)
	{ model: { ..next, preview: Loading }, commands }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest| if pack == own_pack {
	{ ..model, icons: Image.resolve(manifest, icons) }
} else if Pictures.is_own(pack) {
	{ ..model, around: { ..model.around, pictures: model.around.pictures.loaded({ pack, manifest }) } }
} else {
	{ packs, what } = model.around.packs.loaded({ pack, manifest })
	next = { ..model, around: { ..model.around, packs, pictures: model.around.pictures.loaded({ pack, manifest }) } }
	match what {
		Opened => reopen({ ..next, manifest }, Root)
		Again if model.preview == Missing => reopen({ ..next, manifest }, Root)
		Again => reload(next, packs.with_extra(manifest))
		Extra => refreshed({ ..next, manifest: packs.with_extra(next.manifest) })
		Other => next
	}
}

# `loaded` runs again after each save. The new tree can also hold a
# placement that an agent wrote.
reload : Model, Manifest -> Model
reload = |before, manifest| {
	file = authored_prefab(manifest, root_prefab(before).name)
	model = to_top(before, before.saves.homeless({ file: file.nodes, open: root_prefab(before).nodes }))
	merged = model.saves.reload({ file: file.nodes, open: root_prefab(model).nodes })
	edited = { ..file, nodes: merged.nodes }
	name = model.shell.context().prefab.name
	{ shell, document, dropped } = match model.document {
		Root => {
			reloaded = model.shell.reload(edited)
			{ shell: reloaded.model, document: Root, dropped: reloaded.dropped }
		}
		Source({ parent, .. }) => {
			reloaded = parent.reload(edited)
			{
				shell: model.shell.reload(authored_prefab(manifest, name)).model,
				document: Source({ node_count: Prefab.nodes(manifest, name).len(), parent: reloaded.model }),
				dropped: reloaded.dropped,
			}
		}
	}
	refreshed({ ..model, manifest, shell, document, saves: merged.saves.without_undo(dropped) })
}

# What the app reads from the Manifest and the nodes, after one of them changed on its
# own.
refreshed : Model -> Model
refreshed = |model| {
	{ manifest, shell, document, around, .. } = model
	{ prefab, .. } = shell.context()
	shown = shown_of(model)
	{
		..model,
		around: { ..around, packs: around.packs.need(shown.missing) },
		assets: project_assets(around.names, { manifest, project: model.project, document }),
		shown,
		facts: facts_of(manifest, shell),
		sources: Nodes.sources(prefab),
		marks: Marks.of(manifest, prefab),
	}
}

# The host has the Root as the last save left it, and a source as it was loaded.
shown_of : Model -> Preview.Shown
shown_of = |{ manifest, shell, saves, document, .. }| {
	context = shell.context()
	file = match document {
		Root => saves.in_host()
		Source(_) => Prefab.nodes(manifest, context.prefab.name)
	}
	Preview.of(manifest, { file, context })
}

# Takes new and moved nodes out of a Group that the file lost. They keep their place in the
# Prefab.
to_top : Model, List(Editor.Path) -> Model
to_top = |model, paths| {
	if paths.is_empty() {
		return model
	}
	move = |shell, path| {
		parent = Nodes.world(shell.context().prefab, path.drop_last(1))
		out = |node| {
			{ pos, rot, scale } = Nodes.within(parent, { pos: node.pos, rot: node.rot, scale: node.scale })
			{ ..node, pos, rot, scale }
		}
		shell.to_top({ path, out })
	}
	names = paths.keep_oks(|path| Editor.resolve(root_prefab(model), path)).map(|{ node, .. }| node.name)
	saves = model.saves.moved_to_top(names)
	match model.document {
		Root => refreshed({ ..model, saves, shell: paths.fold(model.shell, move) })
		Source({ node_count, parent }) => { ..model, saves, document: Source({ node_count, parent: paths.fold(parent, move) }) }
	}
}

# The Root with its edits, also while a source is open.
root_prefab : Model -> Editor.Prefab
root_prefab = |model| match model.document {
	Root => model.shell.context().prefab
	Source({ parent, .. }) => parent.context().prefab
}

# While a source shows, the Assets Pane offers the way back to the Root.
project_assets : List(Str), { manifest : Manifest, project : Panes.Project, document : Panes.Document } -> List(Editor.Asset)
project_assets = |names, { manifest, project, document }| ProjectAssets.list(
	names,
	{
		manifest,
		open: match document {
			Root => project.root
			Source(_) => NoPrefab
		},
	},
)

Destination : [Root, Source(Str, Shell), Back(Shell)]

# The next document starts with its own camera and Tree position, in Panes of
# the same size and in the same Edit mode.
reopen : Model, Destination -> Model
reopen = |model, destination| {
	next = open_prefab({ system: model.system, manifest: model.manifest, project: model.project, theme: theme_of(model), around: model.around }, destination)
	{
		..next,
		icons: model.icons,
		placement: model.placement,
		window: model.window,
		save_shortcut: model.save_shortcut,
		undo_shortcut: model.undo_shortcut,
		widgets: Panes.renew(model.widgets, { system: model.system, assets: next.assets }),
		controls: { ..model.controls, framed: NoNode },
	}
}

open_prefab : { system : Widget.System, manifest : Manifest, project : Panes.Project, theme : Editor.Theme, around : Around }, Destination -> Model
open_prefab = |{ system, manifest, project, theme, around }, destination| {
	open = |name| Shell.init({ prefab: authored_prefab(manifest, name), theme })
	{ shell, document } = match destination {
		Root => {
			shell: match project.root {
				Prefab(name) => open(name)
				NoPrefab => Shell.init({ prefab: { name: "", nodes: [] }, theme })
			},
			document: Root,
		}
		Source(name, parent) => { shell: open(name), document: Source({ node_count: Prefab.nodes(manifest, name).len(), parent }) }
		Back(parent) => {
			shell: parent.step_with({ input: { tree: [], properties: [] }, extra: [Select([]), SetTheme(theme)], gesture: New }).model,
			document: Root,
		}
	}
	{ prefab, .. } = shell.context()
	{
		system,
		project,
		shell,
		placement: Placement.init({}).model,
		saves: Saves.start(prefab.nodes),
		preview: match Mesh.resolve(manifest, prefab.name) {
			0 => Missing
			id => Ready(id)
		},
		around,
		icons: 0,
		manifest,
		assets: project_assets(around.names, { manifest, project, document }),
		controls: Panes.start,
		widgets: Panes.new(system),
		save_shortcut: Shortcut.idle,
		undo_shortcut: Shortcut.idle,
		window: { width: 1440.0, height: 900.0 },
		shown: Preview.of(manifest, { file: Prefab.nodes(manifest, prefab.name), context: shell.context() }),
		facts: facts_of(manifest, shell),
		sources: Nodes.sources(prefab),
		camera: first_camera(manifest, { name: prefab.name, document }),
		pick: Pick.none,
		handle: Handle.none,
		marks: Marks.of(manifest, prefab),
		document,
		placing: Placing.none,
		notices: [],
	}
}

# It shows the whole Prefab.
first_camera : Manifest, { name : Str, document : Panes.Document } -> FreeCamera
first_camera = |manifest, { name, document }| FreeCamera.from_view(
	match document {
		Root => ScenePane.overview(manifest, name)
		Source(_) => ScenePane.source_view(Prefab.nodes(manifest, name))
	},
)

authored_prefab : Manifest, Str -> Editor.Prefab
authored_prefab = |manifest, name| { name, nodes: Prefab.nodes(manifest, name) }

facts_of : Manifest, Shell -> Try(Nodes.Facts, [NotOne])
facts_of = |manifest, shell| {
	context = shell.context()
	Editor.selected_node(context).map_ok(|node| Nodes.facts(manifest, { prefab: context.prefab, node }))
}

pane_context : Model -> Panes.Context
pane_context = |model| {
	shell = model.shell.view()
	stage = match model.preview {
		Ready(_) => Shows
		Loading => Says("Loading ${root_prefab(model).name} ...")
		Missing => Says("Cannot open ${root_prefab(model).name} in ${model.project.folder}. The Editor's output says why.")
		Closed(message) => Says(message)
		Choosing(_) => Says("")
	}
	{
		project: model.project,
		stage,
		assets: model.assets,
		pictures: {
			ready: small_scenes(model).map(|scene| scene.id),
			broken: model.around.pictures.broken(),
		},
		shell,
		document: model.document,
		controls: model.controls,
		facts: model.facts,
		sources: model.sources,
		placement: model.placement.view(shell.preview),
		saves: model.saves.view(root_prefab(model).nodes),
		history: model.shell.history(),
		placeable: Panes.placeable(model.widgets, { assets: model.assets, stage, document: model.document }),
		note: model.placing.note({ manifest: model.manifest, open: root_prefab(model).name }),
		problems: model.notices.concat(model.around.session.problems()),
		run: model.around.run.view(),
	}
}

small_scenes : Model -> List(Vocabulary.SmallScene)
small_scenes = |model| {
	{ chosen, turn, .. } = Panes.wanted(model.widgets, { assets: model.assets, window: model.window })
	model.around.pictures.scenes({ chosen, preview: PanelId.assets.preview, turn })
}

# The camera of the last view.
camera_of : Model -> Camera.View
camera_of = |model| FreeCamera.view(model.camera, Panes.scene_area(model.widgets, model.window))

# The Handle of the selected node, with the values of `context`. A source has no
# selection, so it has none.
handle_on : Model, Editor.Context -> Handle.On
handle_on = |{ preview, controls: { mode, axes, origin, .. }, facts, placement, .. }, context| {
	has_handle = |node| match mode {
		Select => False
		Move | Rotate => True
		Scale => Editor.has_scale(node.kind)
	}
	match (preview, Editor.selected_node(context), facts) {
		(Ready(_), Ok(node), Ok(found)) if found.path == node.path and has_handle(node) => On({ prefab: context.prefab, node, facts: found, mode, axes, origin, grid: placement.grid() })
		_ => Nothing
	}
}

# A source has no selection, so it has no marks to click.
seen_marks : Model -> List(Marks.Seen)
seen_marks = |model| match model.document {
	Root => Marks.seen(model.marks, { kinds: model.controls.marks, camera: camera_of(model), area: Panes.scene_area(model.widgets, model.window) })
	Source(_) => []
}

# What lies behind a Prefab in its picture.
backdrop : Editor.Theme -> Vocabulary.Rgb
backdrop = |theme| ScenePane.rgb(ScenePane.in_scene(theme.scene))

theme_of : Model -> Editor.Theme
theme_of = |model| model.shell.context().theme

apply : Model, Panes.Action -> Model
apply = |model, action| {
	controls = model.controls
	open = |destination| { ..reopen(model, destination), saves: model.saves, placing: model.placing }
	match action {
		PickMode(mode) => { ..model, controls: { ..controls, mode } }
		SetAxes(axes) => { ..model, controls: { ..controls, axes } }
		SetOrigin(origin) => { ..model, controls: { ..controls, origin } }
		SwitchMarks(kind) => {
			marks = if (controls.marks.contains(kind)) controls.marks.drop_if(|each| each == kind) else controls.marks.append(kind)
			{ ..model, controls: { ..controls, marks } }
		}
		SwitchColliders => { ..model, controls: { ..controls, colliders: if (controls.colliders == Shown) Hidden else Shown } }
		Frame(Whole) => {
			whole = first_camera(model.manifest, { name: model.shell.context().prefab.name, document: model.document })
			{ ..model, camera: model.camera.go_to(whole), controls: { ..controls, framed: NoNode } }
		}
		Frame(OneNode({ path, center, reach })) => { ..model, camera: model.camera.frame({ center, reach }), controls: { ..controls, framed: Framed(path) } }
		OpenSource(name) => open(Source(name, model.shell))
		ReturnToRoot => match model.document {
			Source({ parent, .. }) => open(Back(parent))
			Root => model
		}
	}
}

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| match model.preview {
	Choosing(launcher) => {
		answered = launcher.receive(Host.answers(input))
		asked = answered.launcher.update({ input, results, dt })
		{
			model: { ..model, preview: Choosing(asked.launcher) },
			commands: answered.requests.concat(asked.requests).map(Host.command),
		}
	}
	_ => in_project(model, { input, results, dt })
}

# A step with a project. A question or a restart keeps the input from the Panes,
# but not the results of the host. A click before the question still gets the answer
# to its ray.
in_project : Model, { input : Vocabulary.Input, results : Vocabulary.QueryResults, dt : F32 } -> { model : Model, commands : List(Command) }
in_project = |model, { input, results, dt }| {
	{ around, .. } = model
	root = match model.preview {
		Ready(_) => model.project.root
		_ => NoPrefab
	}
	{ session, commands: session_commands } = around.session.update({ input, root })
	{ leaving: question, choice } = around.leaving.update({ input, results })
	{ packs, commands: pack_commands } = around.packs.step()
	for_panes = if around.leaving.is_busy() {
		{ input: { ..Input.empty, window: input.window, saves: input.saves }, results: { ..QueryResults.empty, draw_rays: results.draw_rays } }
	} else {
		{ input, results }
	}
	edited = edit(
		{ ..model, around: { ..around, session, leaving: question, packs } },
		{ input: for_panes.input, results: for_panes.results, dt, is_asked_to_save: choice == Save },
	)
	# A failure stays in the Saves after the file got the edits in another way.
	save = if edited.model.saves.is_waiting() {
		Waiting
	} else if is_failed(edited.model.saves) and has_unsaved(edited.model) {
		Failed
	} else {
		Done
	}
	played = around.run.update({ links: input.links, lines: Port.messages(results, Run.port), asks: edited.asks, save })
	theme = theme_of(edited.model)
	writes = session_commands.concat(if (theme == theme_of(model)) [] else [SaveValue(StoredTheme.write(theme))])
	is_unsaved = has_unsaved(edited.model)
	has_failed = !Host.value_failures(input).is_empty() or !Host.restart_failures(input).is_empty() or (model.saves.is_waiting() and is_failed(edited.model.saves))
	wish = if around.leaving.is_busy() {
		NoWish
	} else if input.close_asked {
		Go(Desktop)
	} else {
		edited.wish
	}
	asked = match wish {
		NoWish => question
		Go(to) => Leaving.ask(if (is_unsaved) Unsaved else NothingUnsaved, to)
	}
	{ leaving, way } = asked.finish({
		is_writing: !writes.is_empty() or edited.model.saves.is_waiting(),
		has_failed,
		is_unsaved,
	})
	{ chosen, list, .. } = Panes.wanted(edited.model.widgets, { assets: edited.model.assets, window: input.window })
	{ pictures, commands: picture_commands } = edited.model.around.pictures.step({ chosen, list, clear: backdrop(theme), drawn: results.ui.drawn, is_busy: way != Stays or model.preview == Loading })
	stayed = {
		..edited.model,
		widgets: if (played.has_failed) Panes.show_log(edited.model.widgets) else edited.model.widgets,
		around: {
			..edited.model.around,
			run: played.run,
			session: if (wish != NoWish and !has_failed) session.calm() else session,
			leaving,
			pictures,
		},
	}
	next = match way {
		Stays => { model: stayed, commands: [] }
		GoesTo(Launcher) => { model: stayed, commands: [Restart([])] }
		GoesTo(Desktop) => { model: stayed, commands: [Quit] }
		GoesTo(Prefab(name)) => open_root(stayed, name)
	}
	{ model: next.model, commands: List.join([pack_commands, edited.commands, played.commands, writes, picture_commands, next.commands]) }
}

# True while a close or another Prefab would drop work of the person.
has_unsaved : Model -> Bool
has_unsaved = |model| model.saves.view(root_prefab(model).nodes).is_unsaved or model.placing.is_waiting()

is_failed : Saves -> Bool
is_failed = |saves| match saves.view([]).result {
	NotSaved(_) => True
	_ => False
}

Acted : { model : Model, commands : List(Command), wish : [NoWish, Go(Leaving.To)], asks : List(Run.Ask) }

# Resolve each click against the view that supplied the hit. Only the
# authored Path travels in a transform Command.
edit : Model, { input : Vocabulary.Input, results : Vocabulary.QueryResults, dt : F32, is_asked_to_save : Bool } -> Acted
edit = |model, { input, results, dt, is_asked_to_save }| {
	# Both command keys work on each system (ADR 0072). D makes a copy.
	saving = model.save_shortcut.update({ input, keys: [Key.code(S), Key.code(D), Key.code(P)], command: CmdOrCtrl })
	undoing = model.undo_shortcut.update({ input, keys: [Key.code(Z), Key.code(Y)], command: OfSystem(model.system) })
	before = pane_context(model)
	# A drag of the Handle has the camera, the undo keys and the keys of the Edit mode.
	is_handled = model.handle.is_held(input)
	# The file must not get a pose that Escape can still take back.
	is_saving = is_asked_to_save or saving.fired.contains(Key.code(S)) and (!is_handled or MouseButton.released(input, Left))
	# So does a drag of a row in the Tree.
	is_busy = is_handled or model.widgets.tree.is_dragging()
	fired = if (is_busy) [] else undoing.fired
	asked = Undoing.of_keys({ fired, is_shifted: undoing.is_shifted, system: model.system, history: before.history, widgets: model.widgets })
	{ widgets, events, tree, typed, refused: unread, drop, asked: opens, commands: copies } = Panes.update({ context: before, widgets: asked.widgets, input, results, is_handled, is_saving, dt })
	# The press that ends the edit of a field can also click a step button or
	# Snap. That click must start from the typed number.
	entered = if (typed.is_empty()) model.shell else model.shell.step({ tree: [], properties: typed }).model
	context = if (typed.is_empty()) before else pane_context({ ..model, shell: entered })
	placement = model.placement.step({
		context: context.shell.preview,
		input: match model.document {
			Root => events
			Source(_) => []
		},
	})
	is_row_click = tree.any(
		|each| match each {
			Click(_) => True
			Filter(_) => False
		},
	)
	picked = match model.pick.selects({ results, manifest: model.manifest, context: before.shell.preview }) {
		# A click on a row in this step is later than the click in the Scene.
		Selects(selection) if selection != before.shell.preview.selection and !is_row_click => [Select(selection)]
		_ => []
	}
	# The click in the Scene is older than the keys of this step, so they are for its node.
	keyed_context = if picked.is_empty() {
		context
	} else {
		chosen = entered.step_with({ input: { tree: [], properties: [] }, extra: picked, gesture: Same }).model
		pane_context({ ..model, shell: chosen, facts: facts_of(model.manifest, chosen) })
	}
	area = Panes.scene_area(widgets, input.window)
	# A key can start or end an edit, and it is for the field in both steps.
	has_keys = Panes.has_keys(model.widgets) or Panes.has_keys(widgets)
	# The press that closes a menu is not for the camera.
	is_free = results.ui.over.is_empty() and !model.widgets.menu.is_open()
	camera = model.camera.update({ input, area, is_free: is_free and !is_busy, is_typing: has_keys or is_busy, dt })
	is_in_root = match model.document {
		Root => True
		Source(_) => False
	}
	# The first of these takes a left press in the Scene: a Panel, the camera, the
	# Handle, the nodes. A source has no selection.
	is_in_scene = is_free and FreeCamera.is_in(area, input) and !camera.is_dragging() and before.stage == Shows and is_in_root
	{ handle, commands: pulled } = model.handle.update({
		input,
		lens: { camera: camera_of(model), window: model.window },
		seen: handle_on(model, before.shell.preview),
		target: handle_on(model, context.shell.preview),
		is_free: is_in_scene,
	})
	asks = Panes.run_asks(before, { events, keys: if (has_keys or is_busy) NoKeys else Keys({ fired: saving.fired, fired_with_alt: saving.fired_with_alt, is_shifted: saving.is_shifted }) })
	keyed_arranging = if (has_keys or is_busy) Nothing else Panes.arrange_key(keyed_context, { input, commanded: saving.fired })
	button_arranging = match opens.keep_oks(
		|command| match command {
			PlaceAsset(name) => Ok(name)
			_ => Err(Other)
		},
	).last() {
		Ok(name) => Arrange(Place(name))
		Err(_) => keyed_arranging
	}
	# A menu item is for the node that it names.
	{ arranging, arranged_in } = match Panes.arrange_click(context, events) {
		Nothing => { arranging: button_arranging, arranged_in: keyed_context.shell.preview }
		clicked => { arranging: clicked, arranged_in: context.shell.preview }
	}
	arranged = Arrange.run(arranged_in, { arranging, ids: model.around.ids })
	moved = Arrange.drop(context.shell.preview, drop)
	properties = Panes.edits(context, events)
	way = if (asked.way == Stay) Panes.history_click(events) else asked.way
	asked_for = match arranging {
		Arrange(Place(name)) => model.placing.ask({ name, at: Arrange.spot(camera_of(model), Panes.scene_area(model.widgets, model.window)) })
		_ => model.placing
	}
	# The new node takes the selection, so an edit of the old one ends first. It also
	# waits for a click that is on its way, and for a step with no other edit, so it
	# has an undo of its own. A source shows no node of the Root.
	is_editing = is_busy or widgets.name.is_editing() or widgets.number.is_editing() or MouseButton.held(input, Left) and !MouseButton.released(input, Left)
	has_edit = way != Stay or !properties.is_empty() or !List.join([placement.commands, arranged.commands, moved.commands]).is_empty()
	placed = asked_for.step({
		manifest: model.manifest,
		context: context.shell.preview,
		open: root_prefab(model).name,
		ids: arranged.ids,
		can_place: !is_editing and !has_edit and is_in_root,
	})
	next = entered.step_with({
		input: { tree, properties },
		extra: List.join([placement.commands, Panes.theme_commands(context, events), opens, picked, pulled, arranged.commands, moved.commands, placed.commands]),
		# The press that applies a typed value can start a drag, which is another edit.
		gesture: if (is_handled) Same else if (typed.is_empty() and placed.commands.is_empty()) Undoing.gesture(input) else New,
	})
	shell = match way {
		Undo => next.model.undo()
		Redo => next.model.redo()
		Stay => next.model
	}
	# A large Prefab takes long to compare and to draw, so a step without a
	# Command does neither.
	is_still = next.commands.is_empty() and typed.is_empty() and way == Stay
	is_edited = !is_still and shell.context().prefab.nodes != before.shell.preview.prefab.nodes
	# An edit clears the last result, but not one that comes in this step.
	earlier = if (is_edited) model.saves.edited() else model.saves
	received = earlier.receive({ prefab: root_prefab(model), results: input.saves })
	pick = model.pick.update({
		input,
		camera: camera_of(model),
		window: model.window,
		marks: seen_marks(model),
		is_free: is_in_scene and !handle.is_dragging(),
	})
	keyed = if (has_keys or is_busy) [] else Panes.key_actions(keyed_context, { input, is_in_scene: FreeCamera.is_in(area, input) })
	# A scale can change the middle of what the node draws. The Handle keeps the one
	# from the press during a drag, so the node does not slide under the pointer.
	is_new_middle = !handle.is_dragging() and (is_edited or model.handle.is_dragging())
	shown = if (is_still) model.shown else shown_of({ ..model, shell, saves: received.saves })
	is_press = !input.pressed.is_empty() or !input.pointer.pressed.is_empty()
	refused = List.join([unread, moved.refused, placed.refused])
	updated = {
		..model,
		around: { ..model.around, ids: placed.ids, packs: model.around.packs.need(shown.missing.concat(placed.needs)) },
		saves: received.saves,
		shell,
		placement: placement.model,
		widgets,
		save_shortcut: saving.shortcut,
		undo_shortcut: undoing.shortcut,
		window: input.window,
		camera,
		pick,
		handle,
		marks: if (is_edited) Marks.of(model.manifest, shell.context().prefab) else model.marks,
		sources: if (is_edited) Nodes.sources(shell.context().prefab) else model.sources,
		controls: {
			..model.controls,
			framed: if (camera == model.camera) model.controls.framed else NoNode,
			mode: if (placed.commands.is_empty()) model.controls.mode else Move,
		},
		facts: if (way == Stay and !is_new_middle and shell.context().selection == before.shell.preview.selection) model.facts else facts_of(model.manifest, shell),
		shown,
		placing: placed.placing,
		notices: if (is_press or drop != NoDrop) refused else model.notices.concat(refused),
	}
	is_new_selection = !shell.context().selection.is_empty() and shell.context().selection != before.shell.preview.selection
	is_revealed = !picked.is_empty() or is_new_selection and (way != Stay or !arranged.commands.is_empty() or !placed.commands.is_empty())
	revealed = if (!is_revealed) updated else { ..updated, widgets: Panes.reveal(widgets, pane_context(updated)) }
	acted = Panes.actions(context, events).concat(keyed).fold(revealed, apply)
	opened = next.commands.keep_oks(
		|command| match command {
			OpenPrefab(name) => Ok(name)
			_ => Err(Other)
		},
	).last()
	wanted = match opened {
		# The Root is open behind its source.
		Ok(name) if model.project.root == Prefab(name) and model.preview != Missing => Return
		Ok(name) => Go(Prefab(name))
		Err(_) => NoWish
	}
	{ wish, returned } = if Panes.is_leave_click(events) {
		{ wish: Go(Launcher), returned: acted }
	} else match wanted {
		Return => { wish: NoWish, returned: apply(acted, ReturnToRoot) }
		NoWish => { wish: NoWish, returned: acted }
		Go(to) => { wish: Go(to), returned: acted }
	}
	homed = to_top(returned, received.homeless)
	# The host does a save before the view of this step.
	in_step = |after| if (model.saves.is_waiting() or after.saves.is_waiting()) { ..after, shown: shown_of(after) } else after
	if received.homeless.is_empty() and !Panes.is_save_click(context, events) and !is_saving and !asks.contains(Play) {
		return { model: in_step(homed), commands: received.commands.concat(copies), wish, asks }
	}
	{ saves, commands } = homed.saves.send(root_prefab(homed))
	# The bar still names the nodes that this step moved.
	named = if (received.homeless.is_empty()) saves else saves.moved_to_top(homed.saves.view(root_prefab(homed).nodes).at_top)
	{ model: in_step({ ..homed, saves: named }), commands: List.join([received.commands, commands, copies]), wish, asks }
}

choose : Launcher, { icons : U32 } -> Vocabulary.Scene
choose = |launcher, shown| { ..Scene.empty, ui: LauncherPane.view(launcher.shown(), shown) }

# The outline runs after the tone map, where colours are sRGB and not linear.
display : Ui.Rgba -> Ui.Rgba
display = |color| {
	encoded = |value| if (value <= 0.0031308) value * 12.92 else 1.055 * value.pow(1.0 / 2.4) - 0.055
	{ ..color, r: encoded(color.r), g: encoded(color.g), b: encoded(color.b) }
}

view : Model -> Vocabulary.Scene
view = |model| {
	theme = theme_of(model)
	open = match model.preview {
		Choosing(launcher) => return choose(launcher, { icons: model.icons })
		Ready(id) => [Prefab({ id: Preview.placed_id, prefab: id, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: model.shown.changes })].concat(model.shown.added)
		Loading | Missing | Closed(_) => []
	}
	context = pane_context(model)
	guide = match model.document {
		Root => { nodes: context.placement.nodes, lines: context.placement.lines }
		Source(_) => { nodes: [], lines: [] }
	}
	target = handle_on(model, context.shell.preview)
	node_lines = match context.shell.properties {
		NotOne => []
		Node(_) if target != Nothing => model.handle.view({ target, lens: { camera: camera_of(model), window: model.window }, theme })
		Node({ node, .. }) => ScenePane.axis_lines(Nodes.world(context.shell.preview.prefab, node.path), { theme, space: model.controls.axes })
	}
	size_lines = match (model.document, context.shell.properties) {
		(Root, Node({ node, .. })) => Shapes.lines(node.kind, { pose: Nodes.world(context.shell.preview.prefab, node.path), color: ScenePane.in_scene(theme.nodes.collider) })
		_ => []
	}
	{
		..Scene.empty,
		holds_close: has_unsaved(model),
		small_scenes: small_scenes(model),
		camera: camera_of(model),
		environment: {
			..Scene.empty.environment,
			clear: backdrop(theme),
			tone_map: Neutral,
		},
		post: if (context.shell.preview.selection.is_empty()) [] else [Post.after_tone_map(EditorOutline.draw(own_pack, { outline: display(theme.outline) }))],
		queries: model.pick.queries().append(Run.query),
		debug: { ..Debug.off, lines: List.join([guide.lines, node_lines, size_lines]), colliders: model.controls.colliders == Shown },
		ui: Panes.view(
			context,
			{
				widgets: model.widgets,
				icons: model.icons,
				window: model.window,
				marks: Marks.view(seen_marks(model), context.shell.preview),
				over: model.around.leaving.view({ theme, prefab: root_prefab(model).name.drop_prefix("prefab/") }),
			},
		),
		nodes: List.join([
			ScenePane.ground(theme),
			ScenePane.lights,
			open,
			guide.nodes,
		]),
	}
}

## Opening a project requests the Editor's own assets and the Prefab, and places the Prefab in the main Scene.
expect {
	start = init(config)
	scene = view(loaded(start.model, "prefab 1", assets))
	actual = scene.nodes.keep_oks(
		|node| match node {
			Prefab(p) => Ok({ id: p.prefab, changes: p.changes.len() })
			_ => Err(Other)
		},
	)
	{ commands: start.commands, placed: actual } == {
		commands: [load_own, Load({ pack: "prefab 1", assets: ["prefab/village"] }), OpenLink("runner")],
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
		..ManifestEntry.empty,
		name: "prefab/house_a",
		id: 23,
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
					path: [44, 21],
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

# A row of the Tree can have the word of the menu too.
click_menu : Model -> Try(Model, [NotFound])
click_menu = |model| {
	title = labels(view(model).ui, 0).find_first(|item| item.id == PanelId.menus.prefab)?
	Ok(tap(model, [title.id]))
}

# The three Move pairs have the same labels, in x, y, z order.
click_nth : Model, { text : Str, index : U64 } -> Try(Model, [NotFound])
click_nth = |model, { text, index }| {
	# The Tree's list has an id for its scroll, and a click on it does nothing.
	found = labels(view(model).ui, 0).keep_if(|item| item.id != 0 and item.id != PanelId.tree and item.text == text)
	button = found.get(index) ? |_| NotFound
	Ok(tap(model, [button.id]))
}

tap : Model, List(U64) -> Model
tap = |model, over| tap_with(model, { input: press, over }).model

tap_with : Model, { input : Vocabulary.Input, over : List(U64) } -> { model : Model, commands : List(Command) }
tap_with = |model, { input, over }| step(model, input, { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over } }, 0.01)

# The Commands without those of the pictures in the Assets Pane.
but_pictures : List(Command) -> List(Command)
but_pictures = |commands| commands.drop_if(
	|command| match command {
		Load({ pack, .. }) => Pictures.is_own(pack)
		Unload(pack) => Pictures.is_own(pack)
		_ => False
	},
)

still : Vocabulary.Input
still = { ..Input.empty, window: { width: 1440.0, height: 900.0 } }

press : Vocabulary.Input
press = { ..still, pointer: { ..Input.empty.pointer, pressed: [0], released: [0] } }

# The rail draws Images, so a test names its buttons by id.
move_mode = PanelId.modes.move

rotate_mode = PanelId.modes.rotate

scale_mode = PanelId.modes.scale

with_house_a : U64 -> Try(Model, [NotFound])
with_house_a = |mode| Ok(tap(click(opened, "HouseA")?, [mode]))

has_text : Model, Str -> Bool
has_text = |model, text| Str.join_with(labels(view(model).ui, 0).map(|item| item.text), " ").contains(text)

opened : Model
opened = loaded(init(config).model, "prefab 1", assets)

# The Queries without the one of the Link.
rays_of : Model -> List(Vocabulary.Query)
rays_of = |model| view(model).queries.drop_if(|query| query == Run.query)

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
		\\Leaves: ${Str.inspect(has_text(selected, "HouseA Group House Prefab Window Draw"))}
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
	missing = loaded(init(config).model, "prefab 1", [])
	has_text(missing, "Cannot open prefab/village in examples/village")
}

## After a Prefab that did not open, the person can open another one of the project. The Pack of the first one goes after that.
expect {
	missing = loaded(init(config).model, "prefab 1", [])
	picked = open_asset(missing, "house_a")?
	shown = loaded(picked.model, "prefab 2", assets)
	(picked.commands, has_text(picked.model, "Loading prefab/house_a"), shown.preview, send(shown, still).commands) == ([Load({ pack: "prefab 2", assets: ["prefab/house_a"] })], True, Ready(23), [Unload("prefab 1")])
}

## A refused start opens no project. It shows its reason in the launcher, which can open one.
expect {
	refused = { ..config, args: ["examples/village", village, "more"], assets: [] }
	start = init(refused)
	actual =
		\\Assets: "${launch(refused).assets}"
		\\Loads: ${Str.inspect(start.commands == [load_own])}
		\\Says: ${Str.inspect(has_text(start.model, "takes two arguments"))}
		\\Offers: ${Str.inspect(click(start.model, "Open project").is_ok())}
		\\Saves: ${Str.inspect(send(start.model, save_keys).commands)}
	actual ==
		\\Assets: ""
		\\Loads: True
		\\Says: True
		\\Offers: True
		\\Saves: []
}

## A folder alone, or with a Prefab that it does not have, shows the Assets Pane with the focus, an empty Tree and a hint. Enter opens the chosen Prefab.
expect {
	folder = init({ ..config, args: ["examples/village"] })
	unknown = init({ ..config, args: ["examples/village", "prefab/inn"] })
	next = send(folder.model, { ..still, pressed: [Key.code(Right)] }).model
	picked = send(next, { ..still, pressed: [Key.code(Enter)] })
	late = loaded(picked.model, "editor", [])
	open = loaded(late, "prefab 1", assets)
	actual =
		\\Loads: ${Str.inspect(folder.commands == [load_own, OpenLink("runner")])}
		\\Hints: ${Str.inspect(["Open a Prefab from the Assets Pane", "No Prefab is open", "PREFABS house_a village"].map(|words| has_text(folder.model, words)))}
		\\Own assets: ${Str.inspect(has_text(folder.model, "editor_icons"))}
		\\Unknown: ${Str.inspect(has_text(unknown.model, "no Prefab named prefab/inn"))}
		\\Saves: ${Str.inspect(but_pictures(send(folder.model, save_keys).commands))}
		\\Opens: ${Str.inspect(picked.commands)}
		\\Loading: ${Str.inspect(has_text(late, "Loading prefab/village"))}
		\\Same Tree and Scene: ${Str.inspect((open.shell.view() == opened.shell.view(), open.camera == opened.camera, open.preview))}
	actual ==
		\\Loads: True
		\\Hints: [True, True, True]
		\\Own assets: False
		\\Unknown: True
		\\Saves: []
		\\Opens: [Load({ assets: ["prefab/village"], pack: "prefab 1" })]
		\\Loading: True
		\\Same Tree and Scene: (True, True, Ready(19))
}

## With no arguments, the Editor loads only its own assets and shows the launcher. A click and a chosen folder reach it.
expect {
	start = init({ ..config, args: [] })
	shown = loaded(start.model, "editor", [])
	open_form = click(shown, "Open project")?
	asked = send(open_form, { ..still, pressed: [Key.code(Enter)] })
	entered = send(asked.model, { ..still, choices: [Chosen("/games/orchard")] })
	refused = send(entered.model, { ..still, folders: [{ path: "/games/orchard", result: Found({ real: "/games/orchard", holds: Nothing }) }] })
	opens = send(entered.model, { ..still, folders: [{ path: "/games/orchard", result: Found({ real: "/games/orchard", holds: Assets }) }] })
	light = click(click(shown, "View")?, "Light theme")?
	actual =
		\\Loads: ${Str.inspect(start.commands)}
		\\First run: ${Str.inspect(has_text(shown, "Choose a folder that you have."))}
		\\Dialog: ${Str.inspect(asked.commands)}
		\\Asks: ${Str.inspect(entered.commands)}
		\\Refuses: ${Str.inspect((refused.commands, has_text(refused.model, "has no assets folder")))}
		\\Opens: ${Str.inspect(opens.commands)}
		\\Light: ${Str.inspect(view(light) != view(shown))}
	actual ==
		\\Loads: [Load({ assets: ["image/editor_icons", "shader/EditorOutline"], pack: "editor" })]
		\\First run: True
		\\Dialog: [ChooseFolder({ start: "", title: "Choose a project" })]
		\\Asks: [CheckFolder("/games/orchard")]
		\\Refuses: ([], True)
		\\Opens: [Restart(["/games/orchard"])]
		\\Light: True
}

## Another project opens with its own names in the menus and in the save.
expect {
	yard_config = { ..config, args: ["/games/orchard", "prefab/yard"], assets: [icons, "prefab/house_a", "prefab/yard"] }
	yard = assets.map(|entry| if (entry.name == village) { ..entry, name: "prefab/yard" } else entry)
	open = loaded(init(yard_config).model, "prefab 1", yard)
	moved = click(tap(click(open, "HouseA")?, [move_mode]), "+0.5")?
	menu = click_menu(moved)?
	saves = send(moved, save_keys).commands.keep_oks(
		|command| match command {
			SavePrefab({ prefab, .. }) => Ok(prefab)
			_ => Err(Other)
		},
	)
	actual =
		\\Assets: ${launch(yard_config).assets}
		\\Project: ${Str.inspect(has_text(open, "games/orchard"))}
		\\Menu: ${Str.inspect(has_text(menu, "Save yard Undo Move HouseA New Group Duplicate HouseA Delete HouseA Open prefab/house_a"))}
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
	seen = |xs| ScenePane.overview(assets.map(|entry| if (entry.name == village) { ..entry, content: Prefab(xs.map(at)) } else entry), village)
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
		PanelId.modes.select,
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
	menu = click_menu(opened)?
	source = click(menu, "Open prefab/house_a")?
	back = click(click_menu(source)?, "Back to village")?
	is_open = |model, item| click(model, item).is_ok()
	actual =
		\\Opens: ${Str.inspect(is_open(menu, "Open prefab/house_a"))}
		\\Source: ${Str.inspect(has_text(source, "house_a Source Prefab"))}
		\\No grids in a source: ${Str.inspect(is_open(click(source, "View")?, "Light theme") and !is_open(click(source, "View")?, "Grid 2"))}
		\\Back: ${Str.inspect(view(back) == view(opened))}
		\\Same title closes: ${Str.inspect(is_open(click_menu(menu)?, "Open prefab/house_a"))}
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
	last = |menu| labels(floats(view(menu).ui).take_last(1), 0).map(|item| item.text)
	{ prefab: last(click_menu(selected)?).last() == Ok("Open prefab/house_a"), view: last(click(selected, "View")?) } == {
		prefab: True,
		view: ["Grid 0.5", "Grid 1", "Grid 2", "Light marks", "Speaker marks", "Marker marks", "Colliders", "Light theme"],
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
				NoImage | SmallScene(_) => []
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
	models = [light, source, click(source, "Back to village")?, loaded(light, "prefab 1", assets), loaded(source, "prefab 1", assets)]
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

# The pointer in the Scene pane.
in_scene : Vocabulary.Input
in_scene = { ..still, pointer: { ..still.pointer, x: 700.0, y: 400.0, inside: True } }

key_in_scene : Model, Key -> Model
key_in_scene = |model, key| send(model, { ..in_scene, held: [Key.code(key)], pressed: [Key.code(key)] }).model

# The right button goes down and the pointer moves with `keys` held.
fly : Model, List(Key) -> { pressed : Model, held : Model, after : Model }
fly = |model, keys| {
	right = MouseButton.code(Right)
	pressed = send(model, { ..in_scene, pointer: { ..in_scene.pointer, held: [right], pressed: [right] } }).model
	codes = keys.map(Key.code)
	held = send(pressed, { ..in_scene, text: "w", held: codes, pressed: codes, pointer: { ..in_scene.pointer, x: 760.0, held: [right] } }).model
	{ pressed, held, after: send(held, { ..in_scene, pointer: { ..in_scene.pointer, x: 760.0, released: [right] } }).model }
}

## F frames the selection, or the whole Prefab with nothing selected, from the same direction. It needs the pointer in the Scene pane and no edit of a field.
expect {
	flown = fly(click(opened, "HouseA")?, [W]).after
	close = key_in_scene(flown, F)
	whole = key_in_scene(fly(opened, [W]).after, F)
	direction = |model| {
		{ eye, target, .. } = view(model).camera
		Vec3.normalize(Vec3.sub(target, eye))
	}
	is_same = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.001
	length = |model| {
		{ eye, target, .. } = view(model).camera
		Vec3.length(Vec3.sub(target, eye))
	}
	typing = type_in(flown, { axis: "x", row: 0, text: "7" })?
	actual =
		\\Framed: ${Str.inspect(length(close) < length(flown) and is_same(direction(close), direction(flown)))}
		\\Whole: ${Str.inspect((length(whole) - length(opened)).abs() < 0.001 and !is_same(direction(whole), direction(opened)))}
		\\Pointer elsewhere: ${Str.inspect(view(press_key(flown, F)).camera == view(flown).camera)}
		\\Typing: ${Str.inspect(key_in_scene(typing, F).camera == typing.camera)}
	actual ==
		\\Framed: True
		\\Whole: True
		\\Pointer elsewhere: True
		\\Typing: True
}

## The camera stays where it is after a selection, a move, an undo, a save and the new tree. The button frames the Group again after the camera moved.
expect {
	framed = click(click(opened, "HouseA")?, "Frame Group")?
	flown = fly(framed, [W, E]).after
	moved = click(tap(click(flown, "HouseB")?, [move_mode]), "+0.5")?
	undone = send(moved, undo_keys).model
	saved = loaded(send(send(moved, save_keys).model, answered(still, Saved)).model, "prefab 1", file_after(send(moved, save_keys).commands))
	actual =
		\\Moved: ${Str.inspect(view(flown).camera != view(framed).camera)}
		\\Stays: ${Str.inspect([moved, undone, saved].map(|model| view(model).camera == view(flown).camera))}
		\\Button: ${Str.inspect([framed, flown].map(|model| has_text(model, "Whole village")))}
	actual ==
		\\Moved: True
		\\Stays: [True, True, True]
		\\Button: [True, False]
}

## Q, W, E and R pick the Edit mode while the right button is up, in no text field and with no command key.
expect {
	selected = click(opened, "HouseA")?
	picked = [W, E, R, Q].map(|key| press_key(selected, key).controls.mode)
	moving = press_key(selected, W)
	typing = type_filter(moving, "house")
	kept = [
		fly(moving, [E]).held,
		fly(moving, [Q]).after,
		send(typing, { ..still, text: "e", pressed: [Key.code(E)] }).model,
		send(moving, { ..still, held: [Key.code(LeftSuper), Key.code(R)], pressed: [Key.code(R)] }).model,
		press_key(click(moving, "View")?, R),
	]
	(picked, kept.map(|model| model.controls.mode)) == ([Move, Rotate, Scale, Select], [Move, Move, Move, Move, Move])
}

## A press of the right button in the Scene applies a typed number and ends the filter, so the keys of a flight are no text. With an open menu it closes only the menu.
expect {
	typed = type_in(click(opened, "HouseA")?, { axis: "x", row: 0, text: "7" })?
	flown = fly(typed, [W])
	filtered = fly(type_filter(opened, "house"), [W])
	open = click(opened, "View")?
	closed = fly(open, [W])
	actual =
		\\Number: ${position_a(flown.after)}
		\\Query: ${filtered.after.shell.view().tree.query}
		\\Flies: ${Str.inspect([flown.held.camera != typed.camera, filtered.held.camera != opened.camera])}
		\\Menu: ${Str.inspect((has_text(open, "Grid 2"), has_text(closed.pressed, "Grid 2"), closed.after.camera == open.camera))}
	actual ==
		\\Number: 7, 2, 1
		\\Query: house
		\\Flies: [True, True]
		\\Menu: (True, False, True)
}

## The wheel over a card is for the card, and over the Scene for the camera.
expect {
	wheel = { ..in_scene, pointer: { ..in_scene.pointer, wheel: { dx: 0.0, dy: 2.0 } } }
	selected = click(opened, "HouseA")?
	[[PanelId.side_card], []].map(|over| tap_with(selected, { input: wheel, over }).model.camera == selected.camera) == [True, False]
}

# A step with the left button held at `x`, on the handle of the Split.
hold_handle : F32, List(U8) -> Vocabulary.Input
hold_handle = |x, pressed| { ..still, pointer: { ..Input.empty.pointer, x, y: 500.0, held: [0], pressed } }

scene_left : Model -> F32
scene_left = |model| Panes.scene_area(model.widgets, model.window).left

# The handle is at 291 to 297 in the first window. A drag moves it to `x`, over
# the row of HouseB, and lets go there.
drag_handle : Model, F32 -> Try({ held : Model, after : Model }, [NotFound])
drag_handle = |model, x| {
	row = labels(view(model).ui, 0).find_first(|item| item.text == "HouseB")?
	start = tap_with(model, { input: hold_handle(294.0, [0]), over: [PanelId.split] }).model
	held = tap_with(start, { input: hold_handle(x, []), over: [row.id, PanelId.tree] }).model
	let_go = { ..still, pointer: { ..Input.empty.pointer, x, y: 500.0, released: [0] } }
	Ok({ held, after: tap_with(held, { input: let_go, over: [row.id, PanelId.tree] }).model })
}

## A drag of the handle resizes the Tree and moves the framing to the new Scene pane, in the same step and after it. It keeps the selection and the camera's target.
expect {
	selected = click(opened, "HouseA")?
	framed = |model, left| view(model).camera == FreeCamera.view(selected.camera, { window: { width: 1440.0, height: 900.0 }, left, top: 64.0, right: 1420.0, bottom: 624.0 })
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
	models.map(|model| scene_left(model)) == [504.0, 504.0, 504.0]
}

## A window too small for a wide Tree shrinks it, and gives it back when the window grows.
expect {
	wide = drag_handle(opened, 794.0)?.after
	resize = |model, width| send(model, { ..still, window: { width, height: 900.0 } }).model
	small = resize(wide, 960.0)
	models = [wide, small, resize(small, 1440.0)]
	models.map(|model| scene_left(model)) == [804.0, 427.0, 804.0]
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
	menu = click_menu(moved)?
	item = labels(view(menu).ui, 0).find_first(|label| label.text == "Save village") ? |_| NotFound
	saved = tap_with(menu, { input: press, over: [item.id] })
	sent = [SavePrefab({ prefab: village, edits: [SetFields({ id: 11, name: Keep, pos: Set(moved_a), rot: Keep, scale: Keep, fields: [], properties: [] })] })]
	actual =
		\\Before an edit: ${Str.inspect(has_text(click_menu(selected)?, "Save village"))}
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
		\\Next save: ${Str.inspect(again == [SavePrefab({ prefab: village, edits: [SetFields({ id: 11, name: Keep, pos: Set({ ..moved_a, x: 5.0 }), rot: Keep, scale: Keep, fields: [], properties: [] })] })])}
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
	before = send(loaded(pending, "prefab 1", file), answered(still, Saved)).model
	after = loaded(send(pending, answered(still, Saved)).model, "prefab 1", file)
	actual =
		\\Same view: ${Str.inspect(view(before) == view(after))}
		\\Camera: ${Str.inspect(view(before).camera == view(open).camera)}
		\\Menu and mode: ${Str.inspect(has_text(before, "Grid 2") and has_text(before, "+0.5"))}
		\\Placement: ${Str.inspect(has_text(before, "POSITION x 4.5 y 2.0 z 1.0"))}
		\\Saved: ${Str.inspect(has_text(before, "Saved") and !has_text(before, "Unsaved"))}
		\\Reopened: ${Str.inspect(has_text(click(loaded(init(config).model, "prefab 1", file), "HouseA")?, "POSITION x 4.5 y 2.0 z 1.0"))}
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
	back = click(loaded(source, "prefab 1", file), "Back to village")?
	seen = [loaded(moved, "prefab 1", file), back].map(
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
			SavePrefab({ edits, .. }) => fields_of(edits).map(|{ id, .. }| id)
			_ => []
		},
	)
	{ seen, source: has_text(loaded(source, "prefab 1", file), "house_a Source Prefab"), only_a } == { seen: [True, True], source: True, only_a: [11] }
}

saves_of : List({ id : U64, pos : Vec3.Vec3 }) -> List(Command)
saves_of = |moves| [SavePrefab({ prefab: village, edits: moves.map(|{ id, pos }| SetFields({ id, name: Keep, pos: Set(pos), rot: Keep, scale: Keep, fields: [], properties: [] })) })]

fields_of : List(Vocabulary.PrefabEdit) -> List(Unsaved.Edit)
fields_of = |edits| edits.keep_oks(
	|each| match each {
		SetFields(fields) => Ok(fields)
		_ => Err(Other)
	},
)

# The file after someone removed HouseA from it.
without_a : Manifest -> Manifest
without_a = |manifest| manifest.map(
	|entry| match entry.content {
		Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.drop_if(|node| node.path.starts_with([11]))) }
		_ => entry
	},
)

no_node : Vocabulary.Input
no_node = answered(still, Failed(UnknownNode(11)))

lost_a = "The edit of HouseA had no place in the file"

## A save goes on without a Group that the file lost. The bar names it, and the Tree shows the file.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	both = click(click(moved, "HouseB")?, "+0.5")?
	b_pos = { x: 4.5, y: 2.0, z: 1.0 }
	file = without_a(saved_file([{ id: 44, pos: b_pos }]))
	sent = send(both, save_keys)
	again = send(sent.model, no_node)
	before = send(loaded(again.model, "prefab 1", file), answered(still, Saved)).model
	after = loaded(send(again.model, answered(still, Saved)).model, "prefab 1", file)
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

# The village as a project with a whole path, after the host knew the folder.
at_home : Model
at_home = {
	start = init({ ..config, args: ["/home/pip/village", village], system: MacOS, started: { unix_seconds: 900, utc_offset_minutes: 0 } })
	send(loaded(start.model, "prefab 1", assets), { ..still, folders: [{ path: "/home/pip/village", result: Found({ real: "/home/pip/village", holds: Assets }) }] }).model
}

# What the Editor saves when that project opens, and for its last Prefab.
home_value : Recents.Last -> Command
home_value = |last| SaveValue(Recents.new_value({ path: "/home/pip/village", last, opened: 900 }))

home_last : Str -> Command
home_last = |name| match Recents.none.open({ path: "/home/pip/village", opened: 900 }).recents.keep_last({ path: "/home/pip/village", last: Prefab(name) }) {
	Ok({ saved, .. }) => SaveValue(saved)
	Err(NoProject) => crash "home_last: the project is open"
}

## A Prefab that loads or did not open does not take the place of the last good one.
expect {
	last = Recents.new_value({ path: "/home/pip/village", last: Prefab("prefab/house_a"), opened: 5 })
	start = init({ ..config, args: ["/home/pip/village", village], system: MacOS, saved: [last], started: { unix_seconds: 900, utc_offset_minutes: 0 } })
	known = send(start.model, { ..still, folders: [{ path: "/home/pip/village", result: Found({ real: "/home/pip/village", holds: Assets }) }] })
	missing = send(loaded(known.model, "prefab 1", []), still)
	good = send(loaded(known.model, "prefab 1", assets), still)
	[known, missing, good].map(|{ commands, .. }| but_pictures(commands)) == [[home_value(Prefab("prefab/house_a"))], [], [home_last(village)]]
}

leave : Model -> Try({ model : Model, commands : List(Command) }, [NotFound])
leave = |model| Ok(tap_with(click(model, "Project")?, { input: press, over: [PanelId.leave.item] }))

## The Editor remembers a project from the start arguments with its Prefab, and starts with the saved UI theme. A new UI theme is saved.
expect {
	start = init({ ..config, args: ["/home/pip/village", village], system: MacOS, saved: [{ key: "theme", value: "light" }], started: { unix_seconds: 900, utc_offset_minutes: 0 } })
	known = send(loaded(start.model, "prefab 1", assets), { ..still, folders: [{ path: "/home/pip/village", result: Found({ real: "/home/pip/village", holds: Assets }) }] })
	dark = tap_with(click(known.model, "View")?, { input: press, over: [PanelId.theme] })

	(start.commands.last(), theme_of(known.model) == Editor.light, but_pictures(known.commands), but_pictures(dark.commands)) == (Ok(CheckFolder("/home/pip/village")), True, [home_value(NoPrefab), home_last(village)], [SaveValue({ key: "theme", value: "dark" })])
}

## With nothing unsaved, the menu item goes back to the launcher at once. A write in the same step delays that until its result.
expect {
	left = leave(at_home)?
	theme = tap(click(at_home, "View")?, [PanelId.theme])
	new = loaded(init({ ..config, args: ["/home/pip/village", village], system: MacOS }).model, "prefab 1", assets)
	menu = click(new, "Project")?
	writes = step(menu, { ..press, folders: [{ path: "/home/pip/village", result: Found({ real: "/home/pip/village", holds: Assets }) }] }, { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: [PanelId.leave.item] } }, 0.01)
	is_restart = |commands| commands.contains(Restart([]))
	failed = send(writes.model, { ..still, values: [{ key: "k", result: Failed(WriteFailed("Disk full.")) }] })
	(left.commands, is_restart(leave(theme)?.commands), is_restart(writes.commands), send(writes.model, still).commands, failed.commands, has_text(failed.model, "Not remembered. Disk full.")) == ([Restart([])], True, False, [Restart([])], [], True)
}

## Unsaved edits ask first, and the Panes take no input until the answer. Save waits for the result of the write.
expect {
	edited = click(tap(click(at_home, "HouseA")?, [move_mode]), "+0.5")?
	asked = leave(edited)?
	behind = tap(asked.model, [PanelId.save])
	dropped = tap_with(asked.model, { input: press, over: [PanelId.leave.drop] })
	stayed = tap(asked.model, [PanelId.leave.stay])
	saving = tap_with(asked.model, { input: press, over: [PanelId.leave.save] })
	waiting = send(saving.model, still)
	saved = send(waiting.model, answered(still, Saved))
	failed = send(waiting.model, answered(still, Failed(WriteFailed("disk full"))))
	actual =
		\\Asks: ${Str.inspect((asked.commands, has_text(asked.model, "Save village?"), has_text(behind, "Save village?")))}
		\\Drops: ${Str.inspect(dropped.commands)}
		\\Stays: ${Str.inspect((has_text(stayed, "Save village?"), has_text(stayed, "Unsaved")))}
		\\Saves: ${Str.inspect(saving.commands == saves_of([{ id: 11, pos: moved_a }]))}
		\\Waits: ${Str.inspect(waiting.commands)}
		\\Leaves: ${Str.inspect(saved.commands)}
		\\Fails: ${Str.inspect((failed.commands, has_text(failed.model, "Not saved. disk full"), has_text(failed.model, "Unsaved")))}
	actual ==
		\\Asks: ([], True, True)
		\\Drops: [Restart([])]
		\\Stays: (False, True)
		\\Saves: True
		\\Waits: []
		\\Leaves: [Restart([])]
		\\Fails: ([], True, True)
}

# The person tries to close the window while the Scene holds it.
close : Model -> { model : Model, commands : List(Command) }
close = |model| send(model, { ..still, close_asked: True })

## Only an unsaved edit holds the window. A close then asks, and a second one changes nothing. Save closes after the write, and a failed save stays and says why.
expect {
	edited = click(tap(click(at_home, "HouseA")?, [move_mode]), "+0.5")?
	asked = close(edited)
	answer = |id| tap_with(asked.model, { input: press, over: [id] })
	saving = answer(PanelId.leave.save)
	saved = send(saving.model, answered(still, Saved))
	failed = send(saving.model, answered(still, Failed(WriteFailed("disk full"))))
	stayed = answer(PanelId.leave.stay)
	holds = |model| view(model).holds_close
	actual =
		\\Holds: ${Str.inspect([init({ ..config, args: [] }).model, at_home, edited, click(edited, "Open source Prefab")?, asked.model, saving.model, failed.model, saved.model].map(holds))}
		\\Asks: ${Str.inspect((asked.commands, has_text(asked.model, "Save village?"), has_text(asked.model, "The window closes."), has_text(asked.model, "Save and close")))}
		\\Twice: ${Str.inspect((close(asked.model).commands, view(close(asked.model).model) == view(asked.model)))}
		\\Drops: ${Str.inspect(answer(PanelId.leave.drop).commands)}
		\\Saves: ${Str.inspect((saving.commands == saves_of([{ id: 11, pos: moved_a }]), saved.commands))}
		\\Fails: ${Str.inspect((failed.commands, has_text(failed.model, "Not saved. disk full"), has_text(failed.model, "Unsaved")))}
		\\Stays: ${Str.inspect((stayed.commands, has_text(stayed.model, "Save village?"), has_text(stayed.model, "Unsaved")))}
		\\Nothing unsaved: ${Str.inspect(close(at_home).commands)}
	actual ==
		\\Holds: [False, False, True, True, True, True, True, False]
		\\Asks: ([], True, True, True)
		\\Twice: ([], True)
		\\Drops: [Quit]
		\\Saves: (True, [Quit])
		\\Fails: ([], True, True)
		\\Stays: ([], False, True)
		\\Nothing unsaved: [Quit]
}

# Two clicks on a cell of the Assets Pane.
open_asset : Model, Str -> Try({ model : Model, commands : List(Command) }, [NotFound])
open_asset = |model, name| {
	cell = labels(view(model).ui, 0).find_first(|item| item.id >= PanelId.assets.first and item.text == name)?
	Ok(tap_with(tap(model, [cell.id]), { input: press, over: [cell.id] }))
}

## Another Prefab opens from the Assets Pane. The undo history, the selection and the camera start again, and the Edit mode and the sizes of the Panes stay.
expect {
	turned = drag_handle(tap(click(at_home, "HouseA")?, [rotate_mode]), 494.0)?.after
	edited = click(turned, "+15 deg yaw")?
	saved = loaded(send(send(edited, save_keys).model, answered(still, Saved)).model, "prefab 1", file_after(send(edited, save_keys).commands))
	asked = open_asset(saved, "house_a")?
	house = loaded(asked.model, "prefab 2", assets)
	next = send(house, still)
	menu = click_menu(house)?

	actual =
		\\Asks: ${Str.inspect(has_text(asked.model, "Save village?"))}
		\\Loads: ${Str.inspect(asked.commands)}
		\\Undo before: ${Str.inspect(saved.shell.history().undo)}
		\\Undo after: ${Str.inspect((house.shell.history().undo, has_text(menu, "Undo")))}
		\\Selection: ${Str.inspect(house.shell.view().preview.selection)}
		\\Camera: ${Str.inspect(house.camera == FreeCamera.from_view(ScenePane.overview(assets, "prefab/house_a")))}
		\\Kept: ${Str.inspect((house.controls.mode, scene_left(house), house.widgets.focus == Focus.on(PanelId.assets.grid)))}
		\\Open: ${Str.inspect(house.assets.keep_if(|asset| asset.state == Open).map(|asset| asset.name))}
		\\Then: ${Str.inspect(next.commands == [Unload("prefab 1"), home_last("prefab/house_a")])}
	actual ==
		\\Asks: False
		\\Loads: [Load({ assets: ["prefab/house_a"], pack: "prefab 2" })]
		\\Undo before: Edit("Rotate HouseA")
		\\Undo after: (Nothing, False)
		\\Selection: []
		\\Camera: True
		\\Kept: (Rotate, 504, True)
		\\Open: ["prefab/house_a"]
		\\Then: True
}

## Unsaved edits ask before another Prefab opens. Save opens it after the write, and Stay keeps the edit.
expect {
	edited = click(tap(click(at_home, "HouseA")?, [move_mode]), "+0.5")?
	asked = open_asset(edited, "house_a")?
	answer = |id| tap_with(asked.model, { input: press, over: [id] })
	saving = answer(PanelId.leave.save)
	saved = send(saving.model, answered(still, Saved))
	failed = send(saving.model, answered(still, Failed(WriteFailed("disk full"))))
	stayed = answer(PanelId.leave.stay)
	loads = [Load({ pack: "prefab 2", assets: ["prefab/house_a"] })]
	actual =
		\\Asks: ${Str.inspect((asked.commands, has_text(asked.model, "house_a opens in its place."), has_text(asked.model, "Save and open")))}
		\\Drops: ${Str.inspect(answer(PanelId.leave.drop).commands == loads)}
		\\Saves: ${Str.inspect((saving.commands == saves_of([{ id: 11, pos: moved_a }]), saved.commands == loads))}
		\\Fails: ${Str.inspect((failed.commands, has_text(failed.model, "Not saved. disk full"), has_text(failed.model, "Unsaved")))}
		\\Stays: ${Str.inspect((stayed.commands, has_text(stayed.model, "Unsaved"), has_text(stayed.model, "HouseA Group")))}
	actual ==
		\\Asks: ([], True, True)
		\\Drops: True
		\\Saves: (True, True)
		\\Fails: ([], True, True)
		\\Stays: ([], True, True)
}

## The Tree shows each node of the open Prefab and of a source. A source is only to look at, so its rows take no click.
expect {
	house = loaded(open_asset(opened, "house_a")?.model, "prefab 2", assets)
	source = click(click(opened, "HouseA")?, "Open source Prefab")?
	rows = |model| has_text(model, "Wall Draw Bounds Collider")
	([house, source].map(rows), click(house, "Wall").is_ok(), click(source, "Wall").is_ok()) == ([True, True], True, False)
}

## While a source shows, the Assets Pane opens that Prefab for edits, and the Root goes back to its edits with no question.
expect {
	edited = click(tap(click(at_home, "HouseA")?, [move_mode]), "+0.5")?
	source = click(edited, "Open source Prefab")?
	back = open_asset(source, "village")?
	opens = open_asset(source, "house_a")?
	(back.commands, has_text(back.model, "Save village?"), back.model.shell.view().preview.prefab == edited.shell.view().preview.prefab, has_text(opens.model, "Save village?")) == ([], False, True, True)
}

## The undo keys change no Prefab while the person types in the filter.
expect {
	edited = click(tap(click(opened, "HouseA")?, [move_mode]), "+0.5")?
	filtered = send(tap(edited, [PanelId.assets.filter]), { ..still, text: "house" }).model
	undone = send(filtered, undo_keys).model
	(has_text(undone, "POSITION x 4.5"), undone.widgets.assets.is_editing(), has_text(send(edited, undo_keys).model, "POSITION x 4.0")) == (True, True, True)
}

## A restart that fails gives the project back with its edits and the reason.
expect {
	edited = click(tap(click(at_home, "HouseA")?, [move_mode]), "+0.5")?
	dropped = tap(leave(edited)?.model, [PanelId.leave.drop])
	failed = send(dropped, { ..still, restarts: [StartFailed("The file is gone.")] })
	(failed.commands, has_text(failed.model, "The launcher did not open. The file is gone."), send(failed.model, save_keys).commands) == ([], True, saves_of([{ id: 11, pos: moved_a }]))
}

## If the lost Group had the only edit, the Editor reads the file again and does not say Saved.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	again = send(send(moved, save_keys).model, no_node)
	seen = loaded(send(again.model, answered(still, Saved)).model, "prefab 1", without_a(assets))
	{ commands: again.commands, lost: has_text(seen, lost_a), saved: has_text(seen, "Saved") } == { commands: saves_of([]), lost: True, saved: False }
}

## A lost Group keeps its edit while the second save fails.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	again = send(send(moved, save_keys).model, no_node).model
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
	edits = commands.join_map(
		|command| match command {
			SavePrefab(saved) => fields_of(saved.edits)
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
						|node| match edits.find_first(|each| node.path.last() == Ok(each.id)) {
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
			start = loaded(init(config).model, "prefab 1", file_after(send(turned, save_keys).commands))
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
	selected = click(loaded(init(config).model, "prefab 1", file), "HouseA")?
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
set_name = |name| [SavePrefab({ prefab: village, edits: [SetFields({ id: 11, name: Set(name), pos: Keep, rot: Keep, scale: Keep, fields: [], properties: [] })] })]

## A typed name shows in the Tree when Enter applies it. The save sends the name alone, and the next start shows it.
expect {
	typing = rename(click(opened, "HouseA")?, { from: "HouseA", to: "The \"Old\" Inn " })?
	done = press_key(typing, Enter)
	saved = send(done, save_keys).commands
	again = loaded(init(config).model, "prefab 1", file_after(saved))
	name = "The \"Old\" Inn"
	actual =
		\\Tree: ${Str.inspect(has_text(typing, "HouseA Group House") and has_text(done, "${name} Group House"))}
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
	on_mac = loaded(init({ ..config, system: MacOS }).model, "prefab 1", assets)
	keys = |key| { ..still, held: [Key.code(LeftSuper)], pressed: [Key.code(key)] }
	typing = click_name(click_name(click(on_mac, "HouseA")?, "HouseA")?, "HouseA")?
	cut = send(typing, keys(X))
	answers = [Copied, Refused].map(|copy| has_text(send(cut.model, { ..still, copies: [copy] }).model, "HouseA Group [0x"))
	(send(typing, keys(C)).commands, cut.commands, answers) == ([Copy("HouseA")], [Copy("HouseA")], [False, True])
}

# Presses a letter with the keys that are held with it.
chord : List(Key), Key -> Vocabulary.Input
chord = |held, key| { ..still, held: held.append(key).map(Key.code), pressed: [Key.code(key)] }

undo_keys = chord([LeftControl], Z)

redo_keys = chord([LeftControl], Y)

item_named : Model, Str -> Try(U64, [NotFound])
item_named = |model, text| labels(view(click_menu(model)?).ui, 0).find_first(|item| item.text == text).map_ok(|item| item.id)

position_a : Model -> Str
position_a = |model| match Editor.resolve(root_prefab(model), [11]) {
	Ok({ node, .. }) => "${node.pos.x.to_str()}, ${node.pos.y.to_str()}, ${node.pos.z.to_str()}"
	Err(NotFound) => "gone"
}

## The Prefab menu names the edit that Undo takes back and Redo makes again. The Scene, the numbers and the mark follow.
expect {
	selected = with_house_a(move_mode)?
	moved = click(selected, "+0.5")?
	undone = click(click_menu(moved)?, "Undo Move HouseA")?
	redone = click(click_menu(undone)?, "Redo Move HouseA")?
	offers = [selected, moved, undone, redone].map(|model| (item_named(model, "Undo Move HouseA").is_ok(), item_named(model, "Redo Move HouseA").is_ok()))
	actual =
		\\Offers: ${Str.inspect(offers)}
		\\Undone: ${Str.inspect(view(undone) == view(selected))}
		\\Redone: ${Str.inspect(view(redone) == view(moved))}
		\\Saves nothing: ${Str.inspect(send(undone, save_keys).commands.len())}
	actual ==
		\\Offers: [(False, False), (True, False), (False, True), (True, False)]
		\\Undone: True
		\\Redone: True
		\\Saves nothing: 0
}

## Each system has its own keys: Cmd+Z and Shift+Cmd+Z on macOS, and Ctrl+Z with Ctrl+Y or Ctrl+Shift+Z on the others. AltGr does nothing.
expect {
	cases = [MacOS, Windows, Other].map(
		|system| {
			edited = click(tap(click(loaded(init({ ..config, system }).model, "prefab 1", assets), "HouseA")?, [move_mode]), "+0.5")?
			undone = click(click_menu(edited)?, "Undo Move HouseA")?
			undoes = [chord([LeftSuper], Z), chord([LeftControl], Z), chord([RightControl, RightAlt], Z), chord([LeftSuper], Y), chord([LeftControl], Y)].map(|keys| position_a(send(edited, keys).model) == "4, 2, 1")
			redoes = [chord([LeftSuper, LeftShift], Z), chord([LeftControl, RightShift], Z), chord([LeftControl], Y), chord([LeftSuper], Y)].map(|keys| position_a(send(undone, keys).model) == "4.5, 2, 1")
			Ok((undoes, redoes))
		},
	)
	mac = ([True, False, False, False, False], [True, False, False, False])
	other = ([False, True, False, False, False], [False, True, True, False])
	cases == [Ok(mac), Ok(other), Ok(other)]
}

## After a save, an undo is an edit like any other: the mark says Unsaved and the next save writes the old value. A redo has nothing to save again.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	sent = send(moved, save_keys)
	saved = loaded(send(sent.model, answered(still, Saved)).model, "prefab 1", file_after(sent.commands))
	undone = send(saved, undo_keys).model
	redone = send(undone, redo_keys).model
	next = send(undone, save_keys).commands
	actual =
		\\Marks: ${Str.inspect([saved, undone, redone].map(|model| has_text(model, "Unsaved")))}
		\\Position: ${position_a(undone)}
		\\Next save: ${Str.inspect(next == saves_of([{ id: 11, pos: { x: 4.0, y: 2.0, z: 1.0 } }]))}
		\\After the redo: ${Str.inspect(send(redone, save_keys).commands.len())}
	actual ==
		\\Marks: [False, True, False]
		\\Position: 4, 2, 1
		\\Next save: True
		\\After the redo: 0
}

## During an edit, the undo keys first drop the typed text alone. The next press takes back the last edit of the Prefab.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	number = type_in(moved, { axis: "y", row: 0, text: "7" })?
	name = rename(moved, { from: "HouseA", to: "Inn" })?
	results = [number, name].map(
		|typing| {
			dropped = send(typing, undo_keys).model
			undone = send(dropped, undo_keys).model
			{ dropped: (dropped.widgets.number.is_editing(), dropped.widgets.name.is_editing(), position_a(dropped), has_text(dropped, "HouseA Group [0x")), undone: position_a(undone) }
		},
	)
	results == List.repeat({ dropped: (False, False, "4.5, 2, 1", True), undone: "4, 2, 1" }, 2)
}

## A field with the edit and no typed text does not stop an undo, such as the next field after a Tab. The field then shows the old number. A redo waits for typed text and keeps it.
expect {
	next = press_key(type_in(click(opened, "HouseA")?, { axis: "x", row: 0, text: "9" })?, Tab)
	undone = send(next, undo_keys).model
	open = click_nth(undone, { text: "x", index: 0 })?
	redone = send(open, redo_keys).model
	typing = type_in(undone, { axis: "y", row: 0, text: "7" })?
	waiting = send(typing, redo_keys).model
	idle = click_nth(click(opened, "HouseA")?, { text: "x", index: 0 })?
	actual =
		\\Undone: ${position_a(next)} to ${position_a(undone)}
		\\Shown: ${Str.inspect(has_text(undone, "POSITION x 4.0 y 2.0"))}
		\\Redone: ${position_a(redone)}
		\\Still typing: ${Str.inspect(view(waiting) == view(typing))}
		\\Nothing to undo: ${Str.inspect(view(send(idle, undo_keys).model) == view(idle))}
	actual ==
		\\Undone: 9, 2, 1 to 4, 2, 1
		\\Shown: True
		\\Redone: 9, 2, 1
		\\Still typing: True
		\\Nothing to undo: True
}

## Each typed value, each click and each Snap has its own undo, also when the press of a click applied the typed value.
expect {
	typing = type_in(with_house_a(move_mode)?, { axis: "x", row: 0, text: "7.25" })?
	stepped = click(typing, "+0.5")?
	snapped = click(click(stepped, "+0.5")?, "Snap 1")?
	walk = [0, 1, 2, 3, 4].map(|count| position_a(List.repeat({}, count).fold(snapped, |model, _| send(model, undo_keys).model)))
	walk == ["8, 2, 1", "8.25, 2, 1", "7.75, 2, 1", "7.25, 2, 1", "4, 2, 1"]
}

## The undo of the village waits while a source is open, and goes on after the way back.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	source = send(click(moved, "Open source Prefab")?, undo_keys).model
	back = click(source, "Back to village")?
	{ source: item_named(source, "Undo Move HouseA").is_ok(), kept: position_a(back), offered: item_named(back, "Undo Move HouseA").is_ok(), undone: position_a(send(back, undo_keys).model) } == { source: False, kept: "4.5, 2, 1", offered: True, undone: "4, 2, 1" }
}

## After a reload without HouseA, the bar names the Group that Undo lost. The undo of HouseB still works, also when a source was open.
expect {
	moved = click(with_house_a(move_mode)?, "+0.5")?
	both = click(click(moved, "HouseB")?, "+0.5")?
	sent = send(both, save_keys)
	saved = loaded(send(sent.model, answered(still, Saved)).model, "prefab 1", file_after(sent.commands))
	file = without_a(file_after(sent.commands))
	from_source = click(loaded(click(click(saved, "HouseA")?, "Open source Prefab")?, "prefab 1", file), "Back to village")?
	warning = "Undo can no longer change HouseA."
	seen = [loaded(saved, "prefab 1", file), from_source].map(
		|model| {
			undone = send(model, undo_keys).model
			(has_text(model, warning), item_named(model, "Undo Move HouseB").is_ok(), send(undone, save_keys).commands == saves_of([{ id: 44, pos: { x: 4.0, y: 2.0, z: 1.0 } }]), item_named(undone, "Undo Move HouseA").is_ok(), has_text(send(undone, save_keys).model, warning))
		},
	)
	seen == List.repeat((True, True, True, False, False), 2)
}

## A long Group name does not make the menu wider than the window.
expect {
	long = "House".repeat(40)
	named = press_key(rename(click(opened, "HouseA")?, { from: "HouseA", to: long })?, Enter)
	item = labels(view(click_menu(named)?).ui, 0).find_first(|label| label.id == PanelId.undo)?
	item.text.starts_with("Undo Rename HouseHouse") and item.text.ends_with("...") and Ui.measure(item.text, Ui.dark.fonts.text.body).width < 330.0
}

## The Assets Pane loads the chosen Prefab for its picture after the open one is there. The Scene then has the picture and the preview, and a save makes both again.
expect {
	start = init(config).model
	early = send(start, still)
	asked = send(opened, still)
	drawn = |ids| { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, drawn: ids } }
	shows = |model| view(model).small_scenes.map(|{ id, update, .. }| { id, update })
	there = step(send(loaded(asked.model, "picture 1", assets), still).model, still, drawn([1001, 72]), 0.01)
	again = loaded(loaded(there.model, "prefab 1", without_a(assets)), "picture 1", without_a(assets))
	(early.commands, asked.commands, there.commands, shows(there.model), shows(again)) == (
		[],
		[Load({ pack: "picture 1", assets: ["prefab/village"] })],
		[Load({ pack: "picture 2", assets: ["prefab/house_a"] })],
		[{ id: 72, update: OnChange }, { id: 1001, update: Keep }],
		[{ id: 72, update: OnChange }, { id: 1001, update: OnChange }],
	)
}

# HouseA with one more node of each kind in it.
of_each_kind : Manifest
of_each_kind = {
	white = { r: 1.0, g: 1.0, b: 1.0 }
	node = |id, name, kind| { ..wall, path: [11, id], name, kind }
	inside = [
		node(71, "Barrel", Draw({ mesh: "primitive/cube", tint: white, glow: white, casts_shadow: True })),
		node(72, "Lamp", Light(Point({ pos: Vec3.zero, color: white, range: 6.0 }))),
		node(73, "Sun", Light(Directional({ dir: { x: 1.0, y: 0.0, z: 0.0 }, color: white, shadow: True }))),
		node(74, "Fence", Collider(Box(Vec3.one))),
		node(75, "Ball", Collider(Sphere(0.5))),
		node(76, "Post", Collider(Capsule({ radius: 0.5, half_height: 1.0 }))),
		node(77, "Creak", Speaker({ sound: "sound/creak", gain: 1.0, pitch: 1.0, range: 8.0, repeat: Loop })),
		node(78, "Grass", Scatter({ scatter: "scatter/grass", tint: white, glow: white, casts_shadow: True })),
		node(79, "Spawn", Marker),
	]
	assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.concat(inside)) }
			_ => entry
		},
	)
}

each_kind_open : Model
each_kind_open = loaded(init(config).model, "prefab 1", of_each_kind)

## A node of each kind moves from the card, shows at its new place, and saves its position alone. The edit holds the window, and an undo takes it back. HouseA is at x 4 and each node at x 1 in it.
expect {
	place = |change| match change {
		Replace(_, Group(_, [Draw({ pos, .. })])) => pos.x
		Replace(_, Light(Point({ pos, .. }))) => pos.x
		Replace(_, Collider({ pos, .. })) => pos.x
		Replace(_, Speaker({ at: At({ pos, .. }), .. })) => pos.x
		Replace(_, Scatter({ pos, .. })) => pos.x
		_ => 0.0
	}
	rows = [("Barrel", "Draw"), ("Lamp", "Light"), ("Fence", "Collider"), ("Ball", "Collider"), ("Post", "Collider"), ("Creak", "Speaker"), ("Grass", "Scatter"), ("Spawn", "Marker")].map(
		|(name, kind)| {
			selected = tap(click(each_kind_open, name)?, [move_mode])
			moved = click(selected, "+0.5")?
			sent = send(moved, save_keys).commands
			id = selected.shell.context().selection.join().last() ?? 0
			Ok({
				name,
				card: has_text(selected, "${name} ${kind} [0x") and has_text(selected, "Frame ${kind}"),
				has_scale: has_text(selected, "SCALE"),
				places: village_changes(view(moved)).map(place),
				is_saved: sent == saves_of([{ id, pos: { x: 1.5, y: 0.0, z: 0.0 } }]),
				is_undone: view(send(moved, undo_keys).model) == view(selected),
				holds_close: view(moved).holds_close,
			})
		},
	)
	row = |name, { has_scale, places }| Ok({ name, card: True, has_scale, places, is_saved: True, is_undone: True, holds_close: True })
	rows == [
		row("Barrel", { has_scale: True, places: [5.5] }),
		row("Lamp", { has_scale: False, places: [5.5] }),
		row("Fence", { has_scale: False, places: [5.5] }),
		row("Ball", { has_scale: False, places: [5.5] }),
		row("Post", { has_scale: False, places: [5.5] }),
		row("Creak", { has_scale: False, places: [5.5] }),
		row("Grass", { has_scale: False, places: [5.5] }),
		row("Spawn", { has_scale: False, places: [] }),
	]
}

## A turn of a Directional Light turns the way that its light goes. Six yaw steps take +X to -Z.
expect {
	start = tap(click(each_kind_open, "Sun")?, [rotate_mode])
	turned = List.repeat({}, 6).fold_try(start, |model, _| click(model, "+15 deg yaw"))?
	match village_changes(view(turned)) {
		[Replace([11, 73], Light(Directional({ dir, shadow: True, .. })))] => Vec3.length(Vec3.sub(dir, { x: 0.0, y: 0.0, z: -1.0 })) < 0.001
		_ => False
	}
}

## The Scale mode has no steps for a node without a scale.
expect {
	lamp = tap(click(each_kind_open, "Lamp")?, [scale_mode])
	barrel = tap(click(each_kind_open, "Barrel")?, [scale_mode])
	[lamp, barrel].map(|model| has_text(model, "+0.125")) == [False, True]
}

## The Snap of a node in a Group goes by the numbers of the card. The guide shows the place where the node lands in the Scene.
expect {
	moved = click(tap(click(each_kind_open, "Barrel")?, [move_mode]), "+0.5")?
	snapped = click(moved, "Snap 1")?
	guides = [moved, snapped].map(
		|model| view(model).nodes.keep_oks(
			|node| match node {
				Draw(d) if d.id == 3 => Ok(d.pos)
				_ => Err(Other)
			},
		),
	)
	(has_text(snapped, "POSITION x 2.0 y 0.0 z 0.0"), guides) == (True, [[{ x: 6.0, y: 2.0, z: 1.0 }], [{ x: 6.0, y: 2.0, z: 1.0 }]])
}

# The project has two sounds, and the Lamp has a property of each type.
with_values : Model
with_values = {
	lamp_properties = [
		{ name: "group", value: I64(10) },
		{ name: "lit", value: Bool(True) },
		{ name: "speed", value: F32(1.5) },
		{ name: "title", value: Str("Old") },
		{ name: "way", value: Vec3(Vec3.one) },
		{ name: "sky", value: Rgba({ r: 1.0, g: 1.0, b: 1.0, a: 1.0 }) },
		{ name: "chime", value: Asset("sound/creak") },
	]
	manifest = of_each_kind.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.map(|node| if (node.name == "Lamp") { ..node, properties: lamp_properties } else node)) }
			_ => entry
		},
	)
	loaded(init({ ..config, assets: config.assets.concat(["sound/creak", "sound/wind"]) }).model, "prefab 1", manifest)
}

# Clicks a field of the card, types another text and applies it.
type_value : Model, { part : PanelId.Part, text : Str } -> { model : Model, commands : List(Command) }
type_value = |model, { part, text }| {
	path = model.shell.context().selection.first() ?? crash "type_value: nothing is selected"
	open = press_key(tap(model, [PanelId.of(path, part)]), End)
	empty = List.repeat({}, 20).fold(open, |each, _| press_key(each, Backspace))
	send(send(empty, { ..still, text }).model, { ..still, pressed: [Key.code(Enter)] })
}

# An undo leaves the focus on the field, so only the Scene and the words compare.
is_undone : Model, Model -> Bool
is_undone = |changed, before| {
	undone = send(changed, undo_keys).model
	words = |model| labels(view(model).ui, 0).map(|{ text, .. }| text)
	saved_values(undone) == [] and village_changes(view(undone)) == village_changes(view(before)) and words(undone) == words(before)
}

# The edits that a save of the Model sends, without those that keep everything.
saved_values : Model -> List({ id : U64, fields : List(Editor.Field), properties : List(Editor.NamedProperty) })
saved_values = |model| send(model, save_keys).commands.join_map(
	|command| match command {
		SavePrefab({ edits, .. }) => fields_of(edits).map(|{ id, fields, properties, .. }| { id, fields, properties })
		_ => []
	},
)

## Each field of each kind changes in the card, shows in the Scene in the same step, and saves alone. An undo takes it back.
expect {
	white = { r: 1.0, g: 1.0, b: 1.0 }
	leaf = |model| village_changes(view(model)).keep_oks(
		|change| match change {
			Replace(_, Group(_, [Draw({ tint, casts_shadow, .. })])) => Ok(Str.inspect((tint, casts_shadow)))
			Replace(_, Scatter({ tint, casts_shadow, .. })) => Ok(Str.inspect((tint, casts_shadow)))
			Replace(_, Light(Ambient(color))) => Ok(Str.inspect(color))
			Replace(_, Light(Directional({ color, .. }))) => Ok(Str.inspect(color))
			Replace(_, Light(Point({ color, range, .. }))) => Ok(Str.inspect((color, range)))
			Replace(_, Collider({ shape, .. })) => Ok(Str.inspect(shape))
			Replace(_, Speaker({ gain, at: At({ range, .. }), .. })) => Ok(Str.inspect((gain, range)))
			_ => Err(Other)
		},
	)
	cases = [
		("Barrel", Value(Tint, 0), "0.25", [Tint({ ..white, r: 0.25 })], Str.inspect(({ ..white, r: 0.25.F32 }, True))),
		("Grass", Value(Tint, 2), "0", [Tint({ ..white, b: 0.0 })], Str.inspect(({ ..white, b: 0.0.F32 }, True))),
		("Lamp", Value(Color, 1), "4.5", [Color({ ..white, g: 4.5 })], Str.inspect(({ ..white, g: 4.5.F32 }, 6.0.F32))),
		("Lamp", Value(Range, 0), "2.5", [Range(2.5)], Str.inspect((white, 2.5.F32))),
		("Sun", Value(Color, 0), "3", [Color({ ..white, r: 3.0 })], Str.inspect({ ..white, r: 3.0.F32 })),
		# The card has the whole size and the file the half.
		("Fence", Value(HalfSize, 1), "5", [HalfSize({ ..Vec3.one, y: 2.5 })], "Box({ x: 1, y: 2.5, z: 1 })"),
		("Ball", Value(Radius, 0), "0.75", [Radius(0.75)], "Sphere(0.75)"),
		("Post", Value(Radius, 0), "0.25", [Radius(0.25)], "Capsule({ half_height: 1, radius: 0.25 })"),
		("Post", Value(HalfHeight, 0), "3", [HalfHeight(3.0)], "Capsule({ half_height: 3, radius: 0.5 })"),
		("Creak", Value(Gain, 0), "0", [Gain(0.0)], Str.inspect((0.0.F32, 8.0.F32))),
		("Creak", Value(Range, 0), "12", [Range(12.0)], Str.inspect((1.0.F32, 12.0.F32))),
		("Creak", Value(Sound, 0), "sound/wind", [Sound("sound/wind")], Str.inspect((1.0.F32, 8.0.F32))),
	]
	broken = cases.keep_oks(
		|(name, part, text, fields, shown)| {
			selected = click(with_values, name) ?? crash "no row ${name}"
			changed = type_value(selected, { part, text }).model
			id = selected.shell.context().selection.join().last() ?? 0
			seen = { saved: saved_values(changed), shown: leaf(changed), is_undone: is_undone(changed, selected) }
			if (seen == { saved: [{ id, fields, properties: [] }], shown: [shown], is_undone: True }) Err(Right) else Ok((name, seen))
		},
	)
	broken == []
}

## The switch of a Draw and of a Scatter turns its shadow off. So does Space after a Tab onto it.
expect {
	off = |name| {
		selected = click(with_values, name)?
		path = selected.shell.context().selection.first()?
		clicked = tap(selected, [PanelId.of(path, Value(CastsShadow, 0))])
		# Shift-Tab from the shadow goes to the blue of the tint.
		focused = press_key(tap(selected, [PanelId.of(path, Value(Tint, 2))]), Tab)
		keyed = press_key(focused, Space)
		Ok([clicked, keyed].map(saved_values).map(|saved| saved.map(|{ fields, .. }| fields)))
	}
	[off("Barrel"), off("Grass")] == List.repeat(Ok([[[CastsShadow(False)]], [[CastsShadow(False)]]]), 2)
}

## Each property of a node changes in the card with a field for its type, and saves alone. An undo takes it back.
expect {
	cases = [
		("group", 0, "-20", I64(-20)),
		("speed", 0, "0.25", F32(0.25)),
		("title", 0, "The \"Inn\"", Str("The \"Inn\"")),
		("way", 2, "-4", Vec3({ ..Vec3.one, z: -4.0 })),
		("sky", 3, "0.5", Rgba({ r: 1.0, g: 1.0, b: 1.0, a: 0.5 })),
		("chime", 0, "sound/wind", Asset("sound/wind")),
	]
	selected = click(with_values, "Lamp")?
	typed = cases.map(|(name, index, text, value)| (name, value, type_value(selected, { part: PropertyValue(name, index), text }).model))
	all = typed.append(("lit", Bool(False), tap(selected, [PanelId.of([11, 72], PropertyValue("lit", 0))])))
	broken = all.drop_if(
		|(name, value, changed)| saved_values(changed) == [{ id: 72, fields: [], properties: [{ name, value }] }] and is_undone(changed, selected),
	).map(|(name, _, changed)| (name, saved_values(changed)))
	(broken, has_text(selected, "PROPERTIES group 10")) == ([], True)
}

## A size of zero, a tint outside 0 to 1, a sound that the project does not have and a number that is not whole do not apply. The bar says what is wrong with a text, until the next press.
expect {
	typed = |name, change| type_value(click(with_values, name) ?? crash "no row ${name}", change).model
	kept = |model| saved_values(model) == []
	numbers = [
		typed("Fence", { part: Value(HalfSize, 0), text: "0" }),
		typed("Lamp", { part: Value(Range, 0), text: "0" }),
		typed("Lamp", { part: Value(Color, 0), text: "-1" }),
		typed("Barrel", { part: Value(Tint, 0), text: "-1" }),
		typed("Barrel", { part: Value(Tint, 0), text: "1.5" }),
	]
	sound = typed("Creak", { part: Value(Sound, 0), text: "sound/bang" })
	other = typed("Creak", { part: Value(Sound, 0), text: "prefab/house_a" })
	whole = typed("Lamp", { part: PropertyValue("group", 0), text: "1.5" })
	actual =
		\\Numbers: ${Str.inspect(numbers.map(kept))}
		\\Texts: ${Str.inspect([sound, other, whole].map(kept))}
		\\No sound: ${Str.inspect(has_text(sound, "The project has no sound sound/bang."))}
		\\Other asset: ${Str.inspect(has_text(other, "The project has no sound prefab/house_a."))}
		\\Not whole: ${Str.inspect(has_text(whole, "1.5 is no whole number."))}
		\\After a press: ${Str.inspect(has_text(tap(whole, []), "whole number"))}
	actual ==
		\\Numbers: [True, True, True, True, True]
		\\Texts: [True, True, True]
		\\No sound: True
		\\Other asset: True
		\\Not whole: True
		\\After a press: False
}

## A sound that the open Prefab did not have loads, so the Scene can play it before a save.
expect {
	changed = type_value(click(with_values, "Creak")?, { part: Value(Sound, 0), text: "sound/wind" }).model
	send(changed, still).commands.contains(Load({ pack: "extra 1", assets: ["sound/wind"] }))
}

## The Scene shows the size of the selected Collider and the range of the selected Point Light or Speaker. An edit shows in the same step.
expect {
	middle = { x: 5.0, y: 2.0, z: 1.0 }
	# The axis lines start at the middle, and the snap guide lies on the floor.
	reach = |model| {
		points = view(model).debug.lines.drop_if(|line| line.from == middle or line.depth == Tested).map(|line| Vec3.length(Vec3.sub(line.from, middle)))
		{ count: points.len(), far: points.fold(0.0.F32, |most, each| most.max(each)) }
	}
	on = |name| click(with_values, name) ?? crash "no row ${name}"
	smaller = type_value(on("Ball"), { part: Value(Radius, 0), text: "0.25" }).model
	nearer = type_value(on("Creak"), { part: Value(Range, 0), text: "3" }).model
	[
		(on("Barrel"), 0, 0.0),
		(on("Fence"), 12, 1.7320508),
		(on("Ball"), 72, 0.5),
		(smaller, 72, 0.25),
		(on("Post"), 100, 1.5),
		(on("Lamp"), 72, 6.0),
		(on("Creak"), 72, 8.0),
		(nearer, 72, 3.0),
		(on("Sun"), 0, 0.0),
		(with_values, 0, 0.0),
	].all(
		|(model, count, far)| {
			seen = reach(model)
			seen.count == count and (seen.far - far).abs() < 0.001
		},
	)
}

## The View menu draws every Collider, also in a source. The switch starts off and stays when another Prefab opens.
expect {
	switch = |model| click(click(model, "View")?, "Colliders")
	shows = |model| view(model).debug.colliders
	on = switch(each_kind_open)?
	source = click(click(on, "HouseB")?, "Open source Prefab")?
	reopened = loaded(open_root(on, village).model, "prefab 2", of_each_kind)
	[each_kind_open, on, source, reopened, switch(source)?].map(shows) == [False, True, True, True, False]
}

# The labels of the rows of the Tree, without the word of each kind.
tree_labels : Model -> List(Str)
tree_labels = |model| model.shell.view().tree.rows.map(|row| row.name)

type_filter : Model, Str -> Model
type_filter = |model, text| send(tap(model, [PanelId.tree_filter.field]), { ..still, text }).model

## The filter shortens the Tree at each letter and keeps the Groups that hold a match. The edit, the selection and an undo do not need the row.
expect {
	moved = click(tap(click(each_kind_open, "Lamp")?, [move_mode]), "+0.5")?
	filtered = type_filter(moved, "barrel")
	typing = send(filtered, undo_keys).model
	cleared = tap(filtered, [PanelId.tree_filter.clear])
	actual =
		\\Rows: ${Str.inspect(tree_labels(filtered))}
		\\By kind: ${Str.inspect(tree_labels(type_filter(each_kind_open, "light")))}
		\\None: ${Str.inspect(has_text(type_filter(each_kind_open, "no such"), "No node matches"))}
		\\Card: ${Str.inspect(has_text(filtered, "Lamp Light [0x") and has_text(filtered, "POSITION x 1.5"))}
		\\Undo in the field: ${Str.inspect(has_text(typing, "POSITION x 1.5"))}
		\\Cleared: ${Str.inspect((tree_labels(cleared) == tree_labels(moved), cleared.widgets.focus == Focus.on(PanelId.tree_filter.field)))}
	actual ==
		\\Rows: ["HouseA", "Barrel"]
		\\By kind: ["HouseA", "Lamp", "Sun"]
		\\None: True
		\\Card: True
		\\Undo in the field: True
		\\Cleared: (True, True)
}

## A slash goes from the Tree to its filter and is not in the text. Enter goes back, Down goes back and picks a row, and Escape clears the text before it goes back.
expect {
	at_field = press_key(click(each_kind_open, "HouseA")?, Slash)
	slash = send(click(each_kind_open, "HouseA")?, { ..still, pressed: [Key.code(Slash)], text: "/" }).model
	typed = send(at_field, { ..still, text: "house" }).model
	escaped = press_key(typed, Escape)
	in_tree = |model| model.widgets.focus == Focus.on(PanelId.tree)
	actual =
		\\Slash: ${Str.inspect((slash.widgets.focus == Focus.on(PanelId.tree_filter.field), slash.shell.view().tree.query))}
		\\Typed: ${Str.inspect(tree_labels(typed))}
		\\Enter: ${Str.inspect((in_tree(press_key(typed, Enter)), tree_labels(press_key(typed, Enter))))}
		\\Down: ${Str.inspect((in_tree(press_key(typed, Down)), press_key(typed, Down).shell.context().selection))}
		\\Escape: ${Str.inspect((in_tree(escaped), escaped.shell.view().tree.query, in_tree(press_key(escaped, Escape))))}
	actual ==
		\\Slash: (True, "")
		\\Typed: ["HouseB", "House", "HouseA", "House"]
		\\Enter: (True, ["HouseB", "House", "HouseA", "House"])
		\\Down: (True, [[11, 22]])
		\\Escape: (False, "", True)
}

wall_path : Editor.Path
wall_path = [11, 22, 33]

# The id that the host gives to a hit on the Draw at `path`. It fills in an id of
# 0 only for the root of a Replace.
id_in_scene : Model, Editor.Path -> U64
id_in_scene = |model, path| {
	changed = village_changes(view(model)).keep_oks(
		|change| match change {
			Replace(at, Group(_, [Draw(d)])) if at == path => Ok(d.id)
			_ => Err(Other)
		},
	)
	changed.first() ?? Prefab.node_id(2, path)
}

# What the host answers to the DrawRays of the last view.
answer : Model, List(U64) -> Vocabulary.QueryResults
answer = |model, ids| {
	hits = view(model).queries.join_map(
		|query| match query {
			DrawRay({ owner, slot, .. }) => ids.map(|id| { owner, slot, id, point: Vec3.zero, normal: Vec3.zero, distance: 1.0 })
			_ => []
		},
	)
	{ ..QueryResults.empty, draw_rays: hits }
}

tap_at : F32, F32 -> Vocabulary.Input
tap_at = |x, y| { ..in_scene, pointer: { ..in_scene.pointer, x, y, pressed: [0], released: [0] } }

# A click in the Scene at `x`, and the step with the answer.
click_scene : Model, { x : F32, hits : Editor.Selection } -> Model
click_scene = |model, { x, hits }| {
	asked = send(model, tap_at(x, 400.0)).model
	step(asked, in_scene, answer(asked, hits.map(|path| id_in_scene(asked, path))), 0.01).model
}

selection_of : Model -> Editor.Selection
selection_of = |model| model.shell.context().selection

## A click on a wall selects its house. Each click at that spot goes one level deeper and stops at the placed Prefab. Another spot starts again at the outermost node, and a click on nothing selects nothing.
expect {
	at_wall = { x: 700.0, hits: [wall_path] }
	first = click_scene(opened, at_wall)
	second = click_scene(first, at_wall)
	third = click_scene(second, at_wall)
	beside = click_scene(third, { ..at_wall, x: 720.0 })
	window = click_scene(click_scene(beside, { x: 740.0, hits: [[11, 55]] }), { x: 740.0, hits: [[11, 55]] })
	nothing = click_scene(window, { x: 760.0, hits: [] })
	[first, second, third, beside, window, nothing].map(selection_of) == [[[11]], [[11, 22]], [[11, 22]], [[11]], [[11, 55]], []]
}

## The answer comes one step after the click. It selects the node that was under the pointer also when the camera moves, the file loads again or the Editor asks about a close in between. A click on a row in that step wins, and another Prefab drops the answer.
expect {
	at = tap_at(700.0, 400.0)
	asked = send(opened, at).model
	wheel = { ..in_scene, pointer: { ..in_scene.pointer, wheel: { dx: 0.0, dy: 3.0 } } }
	both = send(opened, { ..at, pointer: { ..at.pointer, wheel: wheel.pointer.wheel } }).model
	rays = |model| view(model).queries.keep_oks(
		|query| match query {
			DrawRay({ origin, dir, .. }) => Ok({ origin, dir })
			_ => Err(Other)
		},
	)
	results = answer(asked, [Prefab.node_id(2, wall_path)])
	after = |model, input| selection_of(step(model, input, results, 0.01).model)
	row = labels(view(asked).ui, 0).find_first(|item| item.text == "HouseB")?
	on_row = { ..results, ui: { ..results.ui, over: [row.id] } }
	edited = click(tap(click(opened, "HouseB")?, [move_mode]), "+0.5")?
	closing = send(edited, { ..at, close_asked: True }).model
	in_house = answer(asked, [Prefab.node_id(2, [33])])
	actual =
		\\Ray: ${Str.inspect((rays(both) == rays(asked), rays(asked).map(|ray| ray.origin) == [view(opened).camera.eye]))}
		\\One step: ${Str.inspect(rays_of(send(asked, still).model))}
		\\Camera moves: ${Str.inspect(after(asked, wheel))}
		\\Loads again: ${Str.inspect(after(loaded(asked, "prefab 1", assets), in_scene))}
		\\Close: ${Str.inspect((has_text(closing, "Save village?"), after(closing, in_scene)))}
		\\Row: ${Str.inspect(selection_of(step(asked, press, on_row, 0.01).model))}
		\\Other Prefab: ${Str.inspect(selection_of(step(loaded(open_root(asked, "prefab/house_a").model, "prefab 2", assets), in_scene, in_house, 0.01).model))}
	actual ==
		\\Ray: (True, True)
		\\One step: []
		\\Camera moves: [[11]]
		\\Loads again: [[11]]
		\\Close: (True, [[11]])
		\\Row: [[44]]
		\\Other Prefab: []
}

## A key in the step with the answer is for the node of the click, not for the one that was selected before it.
expect {
	asked = send(click(opened, "HouseA")?, tap_at(700.0, 400.0)).model
	results = answer(asked, [Prefab.node_id(2, [44, 21, 33])])
	keyed = |input| step(asked, { ..in_scene, held: input.held, pressed: input.pressed }, results, 0.01).model
	deleted = keyed({ ..still, pressed: [Key.code(Delete)] })
	copied = keyed(duplicate_keys)
	(tree_labels(deleted), selection_of(deleted), tree_labels(copied), keyed({ ..still, pressed: [Key.code(F)] }).controls.framed) == (
		["HouseA", "House", "Window"],
		[],
		["HouseB", "House", "HouseB 2", "House", "HouseA", "House", "Window"],
		Framed([44]),
	)
}

## Only a left click selects: a camera drag, a long left drag, and a press on a card, in a menu, outside the Pane or in a source ask nothing.
expect {
	left = |x, { held, pressed, released }| { ..in_scene, pointer: { ..in_scene.pointer, x, held, pressed, released } }
	down = |x| left(x, { held: [0], pressed: [0], released: [] })
	up = |x| left(x, { held: [], pressed: [], released: [0] })
	asks = |model, inputs| inputs.map_with_index(|_, index| rays_of(inputs.take_first(index + 1).fold(model, |before, input| send(before, input).model)).len())
	alt = |input| { ..input, held: [Key.code(LeftAlt)] }
	right = |input| { ..input, pointer: { ..input.pointer, held: [1], pressed: [1] } }
	over = |id| rays_of(tap_with(opened, { input: tap_at(700.0, 400.0), over: [id] }).model).len()
	source = click(click(opened, "HouseA")?, "Open source Prefab")?
	actual =
		\\Click: ${Str.inspect(asks(opened, [down(700.0), left(702.0, { held: [0], pressed: [], released: [] }), up(702.0), in_scene]))}
		\\Long drag: ${Str.inspect(asks(opened, [down(700.0), left(760.0, { held: [0], pressed: [], released: [] }), up(760.0)]))}
		\\Lost release: ${Str.inspect(asks(opened, [down(700.0), in_scene, up(700.0)]))}
		\\Orbit: ${Str.inspect(asks(opened, [alt(down(700.0)), up(700.0), in_scene]))}
		\\Look during a press: ${Str.inspect(asks(opened, [down(700.0), right(down(700.0)), up(700.0)]))}
		\\Card: ${over(PanelId.over_scene.modes).to_str()}
		\\Outside the Pane: ${Str.inspect(asks(opened, [tap_at(100.0, 400.0)]))}
		\\Menu: ${Str.inspect(asks(click(opened, "View")?, [down(700.0), up(700.0)]))}
		\\Source: ${Str.inspect(asks(source, [tap_at(700.0, 400.0)]))}
		\\No Prefab: ${Str.inspect(asks(init({ ..config, args: ["examples/village"] }).model, [tap_at(700.0, 400.0)]))}
	actual ==
		\\Click: [0, 0, 1, 0]
		\\Long drag: [0, 0, 0]
		\\Lost release: [0, 0, 0]
		\\Orbit: [0, 0, 0]
		\\Look during a press: [0, 0, 0]
		\\Card: 0
		\\Outside the Pane: [0]
		\\Menu: [0, 0]
		\\Source: [0]
		\\No Prefab: [0]
}

# How far the Tree is scrolled.
tree_offset : List(Vocabulary.Element) -> List(F32)
tree_offset = |elements| elements.join_map(
	|el| match el {
		Panel({ id, overflow: Scroll({ y, .. }), .. }, _) if id == PanelId.tree => [-y]
		Panel(_, children) => tree_offset(children)
		Text(_) => []
	},
)

## The Tree scrolls to the row of a click in the Scene, and only then. HouseA has the third of five rows, and two rows show.
expect {
	sizes = { scroll: [{ id: PanelId.tree, view: { width: 248.0, height: 70.0 }, content: { width: 248.0, height: 178.0 } }] }
	sized = |results| { ..results, ui: { ..results.ui, scroll: sizes.scroll } }
	asked = step(opened, tap_at(700.0, 400.0), sized(QueryResults.empty), 0.01).model
	picked = step(asked, in_scene, sized(answer(asked, [Prefab.node_id(2, wall_path)])), 0.01).model
	wheel = { ..still, pointer: { ..still.pointer, wheel: { dx: 0.0, dy: 5.0 } } }
	over_tree = sized({ ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: [PanelId.tree] } })
	away = step(picked, wheel, over_tree, 0.01).model
	[asked, picked, away, step(away, still, sized(QueryResults.empty), 0.01).model].map(|model| tree_offset(view(model).ui)) == [[0.0], [36.0], [0.0], [0.0]]
}

# A Light and a Speaker in the village, a Light in HouseB and in its nested house,
# and a Marker.
with_marks : Manifest
with_marks = {
	white = { r: 1.0, g: 1.0, b: 1.0 }
	node = |path, name, pos, kind| { ..wall, path, name, pos, kind }
	light = Light(Point({ pos: Vec3.zero, color: white, range: 6.0 }))
	assets.map(
		|entry| match entry.content {
			Prefab([house_b, house, ..]) if entry.name == village => {
				..entry,
				content: Prefab([
					house_b,
					house,
					node([44, 94], "Porch", { x: -10.0, y: 0.0, z: -6.0 }, light),
					node([91], "Lamp", { x: 0.0, y: 1.0, z: 0.0 }, light),
					node([92], "Creak", { x: 2.0, y: 1.0, z: -8.0 }, Speaker({ sound: "sound/creak", gain: 1.0, pitch: 1.0, range: 8.0, repeat: Loop })),
					node([93], "Spawn", { x: -2.0, y: 1.0, z: 4.0 }, Marker),
					node([95], "Far", { x: 900.0, y: 1.0, z: 0.0 }, light),
				]),
			}
			Prefab(nodes) => { ..entry, content: Prefab(nodes.append(node([97], "Hearth", { x: 4.0, y: 0.0, z: 0.0 }, light))) }
			_ => entry
		},
	)
}

with_marks_open : Model
with_marks_open = loaded(init(config).model, "prefab 1", with_marks)

# The marks over the Scene from left to right, each with its letter and place.
marks_in : Model -> List({ letter : Str, x : F32, y : F32 })
marks_in = |model| floats(view(model).ui).keep_oks(
	|el| match el {
		Panel({ id: 0, floating: Float({ to: Window, attach: CenterCenter, on: LeftTop, offset: { x, y } }), .. }, [Text({ str, .. })]) => Ok({ letter: str, x, y })
		_ => Err(Other)
	},
).sort_with(|a, b| if (a.x < b.x) Before else After)

# A click on a mark by its place in `marks_in`, with `hits` behind it.
click_mark : Model, { index : U64, hits : Editor.Selection } -> Try(Model, [NotFound])
click_mark = |model, { index, hits }| {
	{ x, y, .. } = marks_in(model).get(index) ? |_| NotFound
	asked = send(model, tap_at(x + 5.0, y - 5.0)).model
	Ok(step(asked, in_scene, answer(asked, hits.map(|path| id_in_scene(asked, path))), 0.01).model)
}

## A Light and a Speaker have a mark at their place in the Scene, over what is in front of them. A click on it selects as a click on a Draw does, so a Light in a Group comes after its Group. The mark goes along with an edit.
expect {
	seen = |model, point| Camera.project(view(model).camera, { width: 1440.0, height: 900.0 }, point) ?? { x: 0.0, y: 0.0 }
	is_at = |mark, { x, y }| (mark.x - x).abs() < 0.5 and (mark.y - y).abs() < 0.5
	marks = marks_in(with_marks_open)
	porch = marks.first()?
	lamp = click_mark(with_marks_open, { index: 1, hits: [[44]] })?
	moved = click(tap(lamp, [move_mode]), "+0.5")?
	in_group = |index| {
		first = click_mark(with_marks_open, { index, hits: [] })?
		second = click_mark(first, { index, hits: [] })?
		Ok([first, second, click_mark(second, { index, hits: [] })?].map(selection_of))
	}
	actual =
		\\Letters: ${Str.inspect(marks.map(|mark| mark.letter))}
		\\Lamp: ${Str.inspect(marks.any(|mark| is_at(mark, seen(with_marks_open, { x: 0.0, y: 1.0, z: 0.0 }))))}
		\\In HouseB: ${Str.inspect(is_at(porch, seen(with_marks_open, { x: -6.0, y: 2.0, z: -5.0 })))}
		\\Click: ${Str.inspect([selection_of(lamp), selection_of(click_mark(lamp, { index: 2, hits: [[91]] })?)])}
		\\Group first: ${Str.inspect([in_group(0)?, in_group(3)?])}
		\\Moved: ${Str.inspect(marks_in(moved).any(|mark| is_at(mark, seen(moved, { x: 0.5, y: 1.0, z: 0.0 }))))}
	actual ==
		\\Letters: ["L", "L", "S", "L"]
		\\Lamp: True
		\\In HouseB: True
		\\Click: [[[91]], [[92]]]
		\\Group first: [[[[44]], [[44, 94]], [[44, 94]]], [[[44]], [[44, 21]], [[44, 21]]]]
		\\Moved: True
}

## The View menu has a switch for the marks of each kind. The marks of Markers start off. A mark that does not show takes no click, and the switches stay when another Prefab opens. A source has no marks.
expect {
	switch = |model, label| click(click(model, "View")?, label)
	letters = |model| marks_in(model).map(|mark| mark.letter)
	markers = switch(with_marks_open, "Marker marks")?
	no_lights = switch(markers, "Light marks")?
	none = switch(switch(no_lights, "Marker marks")?, "Speaker marks")?
	lamp = marks_in(with_marks_open).get(1)?
	hidden = send(send(no_lights, tap_at(lamp.x, lamp.y)).model, in_scene).model
	source = click(click(with_marks_open, "HouseB")?, "Open source Prefab")?
	reopened = loaded(open_root(no_lights, village).model, "prefab 2", with_marks)
	menu = click(source, "View")?
	actual =
		\\Switches: ${Str.inspect([with_marks_open, markers, no_lights, none].map(letters))}
		\\Hidden: ${Str.inspect(selection_of(hidden))}
		\\Next Prefab: ${Str.inspect(letters(reopened))}
		\\Source: ${Str.inspect((letters(source), has_text(menu, "Light marks"), has_text(menu, "Light theme")))}
	actual ==
		\\Switches: [["L", "L", "S", "L"], ["L", "M", "L", "S", "L"], ["M", "S"], []]
		\\Hidden: []
		\\Next Prefab: ["M", "S"]
		\\Source: ([], False, True)
}

## The ball of the snap guide appears on the node that the first click selected. A ray goes through it, but not through the floor.
expect {
	selected = click_scene(opened, { x: 700.0, hits: [wall_path] })
	scene = view(send(selected, tap_at(700.0, 400.0)).model)
	ids = scene.nodes.keep_oks(
		|node| match node {
			Draw({ id, .. }) => Ok(id)
			_ => Err(Other)
		},
	)
	excluded = scene.queries.join_map(
		|query| match query {
			DrawRay({ exclude, .. }) => exclude
			_ => []
		},
	)
	floor = view(opened).nodes.keep_oks(
		|node| match node {
			Draw({ id, .. }) => Ok(id)
			_ => Err(Other)
		},
	)
	excluded == ids.drop_if(|id| floor.contains(id)) and !excluded.is_empty()
}

# The middle of what HouseA draws: its wall and its window, two cubes at one place.
house_a_middle : Vec3.Vec3
house_a_middle = { x: 5.0, y: 2.0, z: 1.0 }

# Where a point of the Scene is in the window, this many pixels along `way` from `at`.
on_handle : Model, { at : Vec3.Vec3, way : Vec3.Vec3, pixels : F32 } -> { x : F32, y : F32 }
on_handle = |model, { at, way, pixels }| {
	{ camera, .. } = view(model)
	seen_in(model, Vec3.add(at, Vec3.scale(way, pixels * FreeCamera.pixel_at(camera, { window: { width: 1440.0, height: 900.0 }, point: at }))))
}

seen_in : Model, Vec3.Vec3 -> { x : F32, y : F32 }
seen_in = |model, point| Camera.project(view(model).camera, { width: 1440.0, height: 900.0 }, point) ?? crash "seen_in: the point is behind the camera"

left_at : { x : F32, y : F32 }, { held : List(U8), pressed : List(U8), released : List(U8) } -> Vocabulary.Input
left_at = |{ x, y }, { held, pressed, released }| { ..in_scene, pointer: { ..in_scene.pointer, x, y, held, pressed, released } }

press_at = |at| left_at(at, { held: [0], pressed: [0], released: [] })

hold_at = |at| left_at(at, { held: [0], pressed: [], released: [] })

release_at = |at| left_at(at, { held: [], pressed: [], released: [0] })

with_keys : Vocabulary.Input, List(Key) -> Vocabulary.Input
with_keys = |input, keys| { ..input, held: keys.map(Key.code), pressed: keys.map(Key.code) }

# Drags the x arrow of the Handle on HouseA, `by` units along it. `models` has the
# state after each step.
drag_x : Model, { by : F32, keys : List(Key) } -> List(Model)
drag_x = |model, { by, keys }| {
	way = { x: 1.0, y: 0.0, z: 0.0 }
	pixel = FreeCamera.pixel_at(view(model).camera, { window: { width: 1440.0, height: 900.0 }, point: house_a_middle })
	grip = Vec3.add(house_a_middle, Vec3.scale(way, 60.0 * pixel))
	(from, to) = (seen_in(model, grip), seen_in(model, Vec3.add(grip, Vec3.scale(way, by))))
	half = { x: (from.x + to.x) / 2.0, y: (from.y + to.y) / 2.0 }
	held = |input| { ..input, held: keys.map(Key.code) }
	inputs = [press_at(from), held(hold_at(half)), held(hold_at(to)), held(release_at(to)), in_scene]
	inputs.map_with_index(|_, index| inputs.take_first(index + 1).fold(model, |now, input| send(now, input).model))
}

undo_name : Model -> [Nothing, Edit(Str)]
undo_name = |model| model.shell.history().undo

## A drag of an arrow moves the node with the pointer. All its steps are one undo, and neither the press nor the release selects what is behind the arrow. A snapped drag goes in steps of the grid.
expect {
	selected = with_house_a(move_mode)?
	dragged = drag_x(selected, { by: 2.2, keys: [LeftControl] })
	after = dragged.last()?
	twice = drag_x(after, { by: 0.0, keys: [] }).last()?
	free = drag_x(selected, { by: 2.2, keys: [] }).last()?
	{ x, .. } = Editor.resolve(root_prefab(free), [11])?.node.pos
	actual =
		\\Positions: ${Str.inspect(dragged.map(position_a))}
		\\Free: ${Str.inspect((x - 6.2).abs() < 0.01)}
		\\Undo: ${Str.inspect((undo_name(after), position_a(send(after, undo_keys).model), undo_name(send(after, undo_keys).model)))}
		\\Rays: ${Str.inspect(dragged.map(|model| rays_of(model).len()))}
		\\Camera: ${Str.inspect(after.camera == selected.camera and selection_of(twice) == [[11]])}
		\\Saves: ${Str.inspect(send(after, save_keys).commands == saves_of([{ id: 11, pos: { x: 6.0, y: 2.0, z: 1.0 } }]))}
	actual ==
		\\Positions: ["4, 2, 1", "5, 2, 1", "6, 2, 1", "6, 2, 1", "6, 2, 1"]
		\\Free: True
		\\Undo: (Edit("Move HouseA"), "4, 2, 1", Nothing)
		\\Rays: [0, 0, 0, 0, 0]
		\\Camera: True
		\\Saves: True
}

## Escape cancels a drag and leaves no undo. The rest of that drag selects nothing. Without a drag, Escape changes nothing.
expect {
	selected = with_house_a(move_mode)?
	held = drag_x(selected, { by: 2.0, keys: [] }).get(2)?
	at = on_handle(held, { at: house_a_middle, way: { x: 1.0, y: 0.0, z: 0.0 }, pixels: 60.0 })
	cancelled = send(held, with_keys(hold_at(at), [Escape])).model
	after = [hold_at({ x: 700.0, y: 500.0 }), release_at({ x: 700.0, y: 500.0 }), in_scene].fold(cancelled, |model, input| send(model, input).model)
	actual =
		\\Moved: ${Str.inspect(position_a(held) != position_a(selected))}
		\\Back: ${Str.inspect([cancelled, after].map(|model| (position_a(model), undo_name(model), has_text(model, "Unsaved"))))}
		\\Same Scene: ${Str.inspect((view(after).nodes == view(selected).nodes, rays_of(after).len(), selection_of(after)))}
	actual ==
		\\Moved: True
		\\Back: [("4, 2, 1", Nothing, False), ("4, 2, 1", Nothing, False)]
		\\Same Scene: (True, 0, [[11]])
}

## A cancelled drag keeps the redo of the last undo.
expect {
	undone = send(click(with_house_a(move_mode)?, "+0.5")?, undo_keys).model
	held = drag_x(undone, { by: 2.0, keys: [] }).get(2)?
	cancelled = send(send(held, with_keys(hold_at({ x: 700.0, y: 500.0 }), [Escape])).model, in_scene).model
	[undone, held, cancelled].map(|model| model.shell.history().redo) == [Edit("Move HouseA"), Nothing, Edit("Move HouseA")]
}

# Drags the y ring of the Handle a quarter of the way around `at`, with a snap.
turn_y : Model, Vec3.Vec3 -> Model
turn_y = |model, at| {
	on_ring : F32 -> { x : F32, y : F32 }
	on_ring = |degrees| {
		angle = degrees * 3.1415927 / 180.0
		on_handle(model, { at, way: { x: angle.sin(), y: 0.0, z: angle.cos() }, pixels: 80.0 })
	}
	keys = [Key.code(LeftSuper)]
	[press_at(on_ring(20.0)), { ..hold_at(on_ring(65.0)), held: keys }, { ..release_at(on_ring(108.0)), held: keys }, in_scene].fold(model, |now, input| send(now, input).model)
}

## The switch in the capsule says where the Handle sits. With Center a turn is on the spot, so it changes the position and the rotation in one undo. With Pivot the position stays. The fields show the stored values with both.
expect {
	selected = with_house_a(rotate_mode)?
	center = turn_y(selected, house_a_middle)
	switched = click(selected, "Center")?
	pivot = turn_y(switched, { x: 4.0, y: 2.0, z: 1.0 })
	saved = send(center, save_keys).commands.join_map(
		|command| match command {
			SavePrefab({ edits, .. }) => fields_of(edits).map(|{ id, pos, rot, scale, .. }| (id, pos != Keep, rot != Keep, scale != Keep))
			_ => []
		},
	)
	actual =
		\\Center: ${Str.inspect((has_text(center, "POSITION x 5.0 y 2.0 z 2.0"), has_text(center, "ROTATION x 0.0 y 90.0 z 0.0")))}
		\\One undo: ${Str.inspect((undo_name(center), view(send(center, undo_keys).model).nodes == view(selected).nodes, undo_name(send(center, undo_keys).model)))}
		\\Saves: ${Str.inspect(saved)}
		\\Pivot: ${Str.inspect((has_text(pivot, "POSITION x 4.0 y 2.0 z 1.0"), has_text(pivot, "ROTATION x 0.0 y 90.0 z 0.0")))}
		\\Switch: ${Str.inspect((has_text(switched, "Pivot"), has_text(click(switched, "Pivot")?, "Center"), has_text(selected, "POSITION x 4.0 y 2.0 z 1.0")))}
	actual ==
		\\Center: (True, True)
		\\One undo: (Edit("Rotate HouseA"), True, Nothing)
		\\Saves: [(11, True, True, False)]
		\\Pivot: (True, True)
		\\Switch: (True, True, True)
}

## A number that the person typed applies at the press on the Handle, with its own undo. The drag goes on from it.
expect {
	typed = type_in(with_house_a(move_mode)?, { axis: "y", row: 0, text: "3" })?
	dragged = drag_x(typed, { by: 2.0, keys: [LeftControl] }).last()?
	undone = send(dragged, undo_keys).model
	(position_a(dragged), position_a(undone), undo_name(undone)) == ("6, 3, 1", "4, 3, 1", Edit("Move HouseA"))
}

## During a drag the other buttons, the wheel, the undo keys and the keys of the Edit mode do nothing. The next step after it takes a new press.
expect {
	selected = with_house_a(move_mode)?
	steps = drag_x(selected, { by: 2.0, keys: [LeftControl] })
	(held, released) = (steps.get(2)?, steps.get(3)?)
	at = on_handle(selected, { at: Vec3.add(house_a_middle, { x: 2.0, y: 0.0, z: 0.0 }), way: { x: 1.0, y: 0.0, z: 0.0 }, pixels: 60.0 })
	hold = with_keys(hold_at(at), [LeftControl])
	busy = [
		{ ..hold, pointer: { ..hold.pointer, held: [0, 1], pressed: [1] } },
		{ ..hold, pointer: { ..hold.pointer, wheel: { dx: 0.0, dy: 3.0 } } },
		with_keys(hold_at(at), [LeftControl, Z]),
	].map(|input| send(held, input).model)
	turned = send(held, with_keys(hold_at(at), [E])).model
	looking = fly(released, []).pressed
	actual =
		\\Same: ${Str.inspect(busy.map(|model| (position_a(model), model.camera == held.camera, model.controls.mode, undo_name(send(model, release_at(at)).model))))}
		\\Mode: ${Str.inspect(turned.controls.mode)}
		\\Next press: ${Str.inspect(looking.camera.is_dragging())}
	actual ==
		\\Same: [("6, 2, 1", True, Move, Edit("Move HouseA")), ("6, 2, 1", True, Move, Edit("Move HouseA")), ("6, 2, 1", True, Move, Edit("Move HouseA"))]
		\\Mode: Move
		\\Next press: True
}

## The keys of the Tree wait during a drag too, so the arrows select no other node and Escape still puts the node back.
expect {
	selected = click(tap(opened, [move_mode]), "HouseA")?
	held = drag_x(selected, { by: 2.0, keys: [] }).get(2)?
	at = seen_in(held, Vec3.add(house_a_middle, { x: 0.5, y: 0.0, z: 0.0 }))
	pressed = send(held, with_keys(hold_at(at), [Down])).model
	cancelled = send(pressed, with_keys(hold_at(at), [Escape])).model
	(selected.widgets.focus.is_on(PanelId.tree), selection_of(pressed), position_a(cancelled), has_text(cancelled, "Unsaved")) == (True, [[11]], "4, 2, 1", False)
}

## A save does nothing during the drag, so the file never gets a pose on the way. The step that lets go saves the last one.
expect {
	selected = with_house_a(move_mode)?
	held = drag_x(selected, { by: 2.0, keys: [LeftControl] }).get(2)?
	at = seen_in(held, Vec3.add(house_a_middle, { x: 0.5, y: 0.0, z: 0.0 }))
	during = send(held, with_keys(hold_at(at), [LeftControl, S]))
	cancelled = send(during.model, with_keys(hold_at(at), [Escape])).model
	end = seen_in(selected, Vec3.add(house_a_middle, { x: 2.0 + 60.0 * FreeCamera.pixel_at(view(selected).camera, { window: { width: 1440.0, height: 900.0 }, point: house_a_middle }), y: 0.0, z: 0.0 }))
	released = send(held, with_keys(release_at(end), [LeftControl, S]))
	(during.commands, has_text(cancelled, "Unsaved"), released.commands) == ([], False, saves_of([{ id: 11, pos: { x: 6.0, y: 2.0, z: 1.0 } }]))
}

## Only Move, Rotate and Scale have a Handle, on a node of the open Prefab that they can change. Select, a node without a scale and a source keep a drag for nothing.
expect {
	grabs = |model, at| send(model, press_at(on_handle(model, { at, way: { x: 1.0, y: 0.0, z: 0.0 }, pixels: 60.0 }))).model.handle.is_dragging()
	lamp = |mode| Ok(tap(click(with_marks_open, "Lamp")?, [mode]))
	lamp_at = { x: 0.0, y: 1.0, z: 0.0 }
	source = click(click(with_house_a(move_mode)?, "HouseA")?, "Open source Prefab")?
	actual =
		\\HouseA: ${Str.inspect([PanelId.modes.select, move_mode, scale_mode].map(|mode| with_house_a(mode).map_ok(|model| grabs(model, house_a_middle)) ?? False))}
		\\Lamp: ${Str.inspect([grabs(lamp(move_mode)?, lamp_at), grabs(lamp(scale_mode)?, lamp_at)])}
		\\Source: ${Str.inspect(grabs(source, house_a_middle))}
	actual ==
		\\HouseA: [False, True, True]
		\\Lamp: [True, False]
		\\Source: False
}

# What the host makes of the village's file with the edits of a save. It puts a new
# node where the edit says, and the file has no test of the text here.
host_file : Manifest, List(Command) -> Manifest
host_file = |manifest, commands| {
	edits = commands.join_map(
		|command| match command {
			SavePrefab(saved) => saved.edits
			_ => []
		},
	)
	path_of = |nodes, id| nodes.find_first(|node| node.path.last() == Ok(id)).map_ok(|node| node.path) ?? []
	end_of = |nodes, path| nodes.find_last_index(|node| node.path.starts_with(path)).map_ok(|index| index + 1) ?? 0
	write = |nodes, change| match change {
		DeleteNode(id) => {
			gone = path_of(nodes, id)
			nodes.drop_if(|node| gone != [] and node.path.starts_with(gone))
		}
		AddNode({ node, parent, place }) => {
			above = match parent {
				TopLevel => []
				Under(id) => path_of(nodes, id)
			}
			index = match place {
				First => nodes.find_first_index(|each| each.path == above).map_ok(|at| at + 1) ?? 0
				After(id) => end_of(nodes, path_of(nodes, id))
				Last => if (above == []) nodes.len() else end_of(nodes, above)
			}
			new = { path: above.append(node.id), name: node.name, tags: node.tags, properties: node.properties, pos: node.pos, rot: node.rot, scale: node.scale, kind: node.kind }
			List.join([nodes.take_first(index), [new], nodes.drop_first(index)])
		}
		MoveNode({ id, parent, place }) => {
			old = path_of(nodes, id)
			branch = nodes.keep_if(|node| node.path.starts_with(old))
			rest = nodes.drop_if(|node| node.path.starts_with(old))
			above = match parent {
				TopLevel => []
				Under(group) => path_of(rest, group)
			}
			index = match place {
				First => rest.find_first_index(|each| each.path == above).map_ok(|at| at + 1) ?? 0
				After(before) => end_of(rest, path_of(rest, before))
				Last => if (above == []) rest.len() else end_of(rest, above)
			}
			moved = branch.map(|node| { ..node, path: above.append(id).concat(node.path.drop_first(old.len())) })
			List.join([rest.take_first(index), moved, rest.drop_first(index)])
		}
		SetFields({ id, name, pos, rot, scale, .. }) => {
			set = |new, old| match new {
				Set(value) => value
				Keep => old
			}
			nodes.map(|node| if (node.path.last() == Ok(id)) { ..node, name: set(name, node.name), pos: set(pos, node.pos), rot: set(rot, node.rot), scale: set(scale, node.scale) } else node)
		}
	}
	manifest.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(edits.fold(nodes, write)) }
			_ => entry
		},
	)
}

# A save that worked, with the file that the host read after it.
save_all : Model -> { model : Model, edits : List(Vocabulary.PrefabEdit) }
save_all = |model| {
	sent = send(model, save_keys)
	answer_model = send(sent.model, answered(still, Saved)).model
	edits = sent.commands.join_map(
		|command| match command {
			SavePrefab(saved) => saved.edits
			_ => []
		},
	)
	{ model: loaded(answer_model, "prefab 1", host_file(model.manifest, sent.commands)), edits }
}

hidden : Model -> List(Editor.Path)
hidden = |model| village_changes(view(model)).keep_oks(
	|change| match change {
		Hide(path) => Ok(path)
		_ => Err(Other)
	},
)

## Delete, Backspace and the menu item take the selected Group out of the Tree and the Scene with all that is in it, and ask nothing. One undo gives it back with the same ids, before a save and after it.
expect {
	selected = click(opened, "HouseA")?
	ways = [press_key(selected, Delete), press_key(selected, Backspace), click(click_menu(selected)?, "Delete HouseA")?]
	gone = ways.first()?
	saved = save_all(gone)
	undone = send(saved.model, undo_keys).model
	back = save_all(undone)
	actual =
		\\Same: ${Str.inspect(ways.map(|model| view(model) == view(gone)))}
		\\Tree: ${Str.inspect(tree_labels(gone))}
		\\Scene: ${Str.inspect((hidden(gone), village_changes(view(gone)).len()))}
		\\Selection: ${Str.inspect(selection_of(gone))}
		\\Holds: ${Str.inspect((view(gone).holds_close, has_text(gone, "Unsaved"), close(gone).commands))}
		\\Undo: ${Str.inspect((root_prefab(send(gone, undo_keys).model) == root_prefab(opened), undo_name(gone)))}
		\\Edits: ${Str.inspect(saved.edits)}
		\\Saved: ${Str.inspect((has_text(saved.model, "Saved"), tree_labels(saved.model), hidden(saved.model)))}
		\\Undo after: ${Str.inspect((root_prefab(undone) == root_prefab(opened), selection_of(undone), has_text(undone, "Unsaved")))}
		\\File after: ${Str.inspect((back.model.manifest == assets, back.edits.len(), has_text(back.model, "Unsaved")))}
	actual ==
		\\Same: [True, True, True]
		\\Tree: ["HouseB", "House"]
		\\Scene: ([[11]], 1)
		\\Selection: []
		\\Holds: (True, True, [])
		\\Undo: (True, Edit("Delete HouseA"))
		\\Edits: [DeleteNode(11)]
		\\Saved: (True, ["HouseB", "House"], [])
		\\Undo after: (True, [[11]], True)
		\\File after: (True, 3, False)
}

## Delete and Backspace are for the text while a field has the edit. They change nothing with no selection, in a source, with a command key and while a Handle is held.
expect {
	selected = with_house_a(move_mode)?
	typing = type_in(selected, { axis: "x", row: 0, text: "12" })?
	source = click(selected, "Open source Prefab")?
	dragged = drag_x(selected, { by: 2.0, keys: [] }).get(2)?
	kept = [typing, type_filter(selected, "h"), source, dragged, opened].join_map(|model| [Delete, Backspace].map(|key| send(model, { ..still, pressed: [Key.code(key)], pointer: { ..still.pointer, held: if (model.handle.is_dragging()) [0] else [] } }).model))
	commanded = send(selected, chord([LeftSuper], Backspace)).model
	kept.append(commanded).map(|model| root_prefab(model).nodes.len()) == List.repeat(root_prefab(opened).nodes.len(), 11)
}

duplicate_keys = chord([LeftControl], D)

# The Draws of the new nodes, as the Scene has them, with the mark of the outline.
new_draws : Model -> List({ mesh : U32, x : F32, look : [Outlined, Plain] })
new_draws = |model| {
	own = (
		view(model).nodes.find_first_index(
			|node| match node {
				Prefab(_) => True
				_ => False
			},
		) ?? 0
	) + 1
	view(model).nodes.drop_first(own).keep_oks(
		|node| match node {
			Group({ selected: True, .. }, [Draw(d)]) => Ok({ mesh: d.mesh, x: d.pos.x, look: Outlined })
			Draw(d) if d.id != Placement.ball => Ok({ mesh: d.mesh, x: d.pos.x, look: Plain })
			_ => Err(Other)
		},
	)
}

## Ctrl+D, Cmd+D and the menu item put a copy of the Group right after it, at the same place and selected. The copy has a new name and its children keep theirs. One undo takes it away, before a save and after it, and a redo gives the same ids back.
expect {
	selected = click(opened, "HouseA")?
	ways = [send(selected, duplicate_keys).model, send(selected, chord([LeftSuper], D)).model, click(click_menu(selected)?, "Duplicate HouseA")?]
	copy = ways.first()?
	nodes = root_prefab(copy).nodes
	inside = nodes.sublist({ start: 5, len: 3 })
	ids = inside.map(|node| node.path.last() ?? 0)
	moved = click(tap(copy, [move_mode]), "+0.5")?
	saved = save_all(moved)
	undone = times(saved.model, 2, |model| send(model, undo_keys).model)
	redone = times(undone, 2, |model| send(model, redo_keys).model)
	parents = saved.edits.keep_oks(
		|change| match change {
			AddNode({ node, parent, place }) => Ok((node.name, parent, place))
			_ => Err(Other)
		},
	)
	actual =
		\\Same: ${Str.inspect(ways.map(|model| view(model) == view(copy)))}
		\\Tree: ${Str.inspect(tree_labels(copy))}
		\\Same place: ${Str.inspect(inside.map2(nodes.sublist({ start: 2, len: 3 }), |new, old| (new.pos, new.rot, new.scale, new.kind) == (old.pos, old.rot, old.scale, old.kind)))}
		\\Paths: ${Str.inspect(inside.map(|node| node.path) == [[ids.get(0)?], [ids.get(0)?, ids.get(1)?], [ids.get(0)?, ids.get(2)?]])}
		\\Selection: ${Str.inspect(selection_of(copy) == [[ids.get(0)?]])}
		\\Scene: ${Str.inspect((new_draws(copy), new_draws(moved), village_changes(view(copy))))}
		\\Undo: ${Str.inspect((undo_name(copy), root_prefab(send(copy, undo_keys).model) == root_prefab(opened)))}
		\\Edits: ${Str.inspect(parents == [("HouseA 2", TopLevel, After(11)), ("House", Under(ids.get(0)?), Last), ("Window", Under(ids.get(0)?), Last)])}
		\\Saved: ${Str.inspect((saved.edits.len(), has_text(saved.model, "Saved"), root_prefab(saved.model) == root_prefab(moved), new_draws(saved.model)))}
		\\Undo after: ${Str.inspect((root_prefab(undone) == root_prefab(opened), save_all(undone).edits == [DeleteNode(ids.get(0)?)]))}
		\\Redo: ${Str.inspect((root_prefab(redone) == root_prefab(moved), has_text(redone, "Unsaved")))}
	actual ==
		\\Same: [True, True, True]
		\\Tree: ["HouseB", "House", "HouseA", "House", "Window", "HouseA 2", "House", "Window"]
		\\Same place: [True, True, True]
		\\Paths: True
		\\Selection: True
		\\Scene: ([{ look: Outlined, mesh: 0, x: 5 }, { look: Outlined, mesh: 0, x: 5 }], [{ look: Outlined, mesh: 0, x: 5.5 }, { look: Outlined, mesh: 0, x: 5.5 }], [])
		\\Undo: (Edit("Add HouseA 2"), True)
		\\Edits: True
		\\Saved: (3, True, True, [])
		\\Undo after: (True, True)
		\\Redo: (True, False)
}

## Each copy takes the lowest free number among the nodes beside it, also a copy of a copy. A copy in a Group stays in that Group.
expect {
	again = |model| send(model, duplicate_keys).model
	three = again(again(again(click(opened, "HouseA")?)))
	freed = again(click(press_key(click(three, "HouseA 2")?, Delete), "HouseA 3")?)
	window = again(click(opened, "Window")?)
	top = |model| root_prefab(model).nodes.keep_if(|node| node.path.len() == 1).map(|node| node.name)
	(top(three), top(freed), tree_labels(window)) == (
		["HouseB", "HouseA", "HouseA 2", "HouseA 3", "HouseA 4"],
		["HouseB", "HouseA", "HouseA 3", "HouseA 2", "HouseA 4"],
		["HouseB", "House", "HouseA", "House", "Window", "Window 2"],
	)
}

## A click on the copy in the Scene selects it, and its Handle and marks work before a save.
expect {
	copy = send(click(with_marks_open, "Lamp")?, duplicate_keys).model
	path = selection_of(copy).first()?
	copied = send(click(opened, "HouseA")?, duplicate_keys).model
	wall_of_copy = Nodes.placed(copied.manifest, root_prefab(copied)).find_first(|{ path: each, node, .. }| each.starts_with(selection_of(copied).first() ?? [0]) and node.name == "Wall")?
	nothing = click_scene(copied, { x: 760.0, hits: [] })
	hit = click_scene(nothing, { x: 700.0, hits: [wall_of_copy.path] })
	(copy.marks.any(|mark| mark.path == path), selection_of(nothing), selection_of(hit) == selection_of(copied)) == (True, [], True)
}

times : Model, U64, (Model -> Model) -> Model
times = |model, count, act| List.repeat({}, count).fold(model, |each, _| act(each))

## New Group adds an empty Group as the last node of the top level and selects it, also with a node in a Group selected. A second one gets a number. One undo takes one away.
expect {
	new_group = |model| click(click_menu(model)?, "New Group")
	one = new_group(click(opened, "Window")?)?
	two = new_group(one)?
	group = last_node(one)
	saved = save_all(two)
	(tree_labels(two).take_last(3), (group.kind, group.pos, group.scale, selection_of(one) == [group.path], one.controls.mode), root_prefab(send(two, undo_keys).model) == root_prefab(one), saved.edits.len(), root_prefab(saved.model) == root_prefab(two)) == (
		["Window", "Group", "Group 2"],
		(Group, Vec3.zero, Vec3.one, True, Select),
		True,
		2,
		True,
	)
}

# The left button in the Tree at `y`. A drag starts 5 pixels from the press.
in_tree : { y : F32, left : [Press, Hold, Release], keys : List(Key) } -> Vocabulary.Input
in_tree = |{ y, left, keys }| {
	..still,
	held: keys.map(Key.code),
	pressed: keys.map(Key.code),
	pointer: { ..still.pointer, x: 100.0, y, held: if (left == Release) [] else [0], pressed: if (left == Press) [0] else [], released: if (left == Release) [0] else [] },
}

over_row : Editor.Path -> List(U64)
over_row = |path| [PanelId.of(path, Row), PanelId.tree]

over_below : List(U64)
over_below = [PanelId.tree_below, PanelId.tree]

# Takes the row of `path` and holds it over `over`.
hold_row : Model, { path : Editor.Path, over : List(U64) } -> Model
hold_row = |model, { path, over }| {
	pressed = tap_with(model, { input: in_tree({ y: 200.0, left: Press, keys: [] }), over: over_row(path) }).model
	tap_with(pressed, { input: in_tree({ y: 240.0, left: Hold, keys: [] }), over }).model
}

drag_row : Model, { path : Editor.Path, over : List(U64) } -> Model
drag_row = |model, { path, over }| tap_with(hold_row(model, { path, over }), { input: in_tree({ y: 240.0, left: Release, keys: [] }), over }).model

in_scene_of : Model -> List({ id : U64, pos : Vec3.Vec3 })
in_scene_of = |model| Nodes.placed(model.manifest, root_prefab(model)).map(|{ path, pos, .. }| { id: path.last() ?? 0, pos })

is_same_scene : Model, Model -> Bool
is_same_scene = |a, b| {
	others = in_scene_of(b)
	in_scene_of(a).all(|{ id, pos }| others.any(|other| other.id == id and Vec3.length(Vec3.sub(other.pos, pos)) < 0.0005))
}

## A row that the person drags onto a Group becomes its last child, and one below the rows becomes the last node of the top level. Each node stays where it is in the Scene, and the moved one is selected. The order of the others stays.
expect {
	into = drag_row(opened, { path: [11, 55], over: over_row([44]) })
	out = drag_row(into, { path: [44, 21], over: over_below })
	paths = |model| root_prefab(model).nodes.map(|node| node.path)
	actual =
		\\Into: ${Str.inspect((paths(into), selection_of(into), undo_name(into), is_same_scene(into, opened)))}
		\\Out: ${Str.inspect((paths(out), selection_of(out), undo_name(out), is_same_scene(out, opened)))}
		\\Scene: ${Str.inspect((hidden(into), new_draws(into).map(|{ look, .. }| look)))}
	actual ==
		\\Into: ([[44], [44, 21], [44, 55], [11], [11, 22]], [[44, 55]], Edit("Reparent Window"), True)
		\\Out: ([[44], [44, 55], [11], [11, 22], [21]], [[21]], Edit("Reparent House"), True)
		\\Scene: ([[11, 55]], [Outlined])
}

## An undo gives the old parent, the old place and the exact old numbers back, and a redo moves the node again. The selection follows it each time, before a save and after it. The file gets the same nodes back.
expect {
	into = drag_row(opened, { path: [11, 22], over: over_row([44]) })
	moved = click(tap(into, [move_mode]), "+0.5")?
	saved = save_all(moved)
	undone = |model| times(model, 2, |each| send(each, undo_keys).model)
	redone = |model| times(model, 2, |each| send(each, redo_keys).model)
	before = undone(moved)
	after = undone(saved.model)
	back = save_all(after)
	actual =
		\\Moved: ${Str.inspect((selection_of(moved), undo_name(moved), has_text(saved.model, "Saved"), root_prefab(saved.model) == root_prefab(moved)))}
		\\Before: ${Str.inspect((root_prefab(before) == root_prefab(opened), selection_of(before), hidden(before), has_text(before, "Unsaved")))}
		\\Redo: ${Str.inspect((root_prefab(redone(before)) == root_prefab(moved), selection_of(redone(before))))}
		\\After: ${Str.inspect((root_prefab(after) == root_prefab(opened), selection_of(after), has_text(after, "Unsaved")))}
		\\File: ${Str.inspect((back.model.manifest == assets, has_text(back.model, "Unsaved")))}
		\\Redo after: ${Str.inspect((root_prefab(redone(after)) == root_prefab(moved), has_text(redone(after), "Unsaved")))}
	actual ==
		\\Moved: ([[44, 22]], Edit("Move House"), True, True)
		\\Before: (True, [[11, 22]], [], False)
		\\Redo: (True, [[44, 22]])
		\\After: (True, [[11, 22]], True)
		\\File: (True, False)
		\\Redo after: (True, False)
}

## The bar says why a node cannot go there, until the next press. Nothing changes. A Group does not go into its own child.
expect {
	nested = drag_row(opened, { path: [44], over: over_row([11]) })
	tilted = click(tap(click(opened, "HouseB")?, [rotate_mode]), "+15 deg yaw")?
	wide = type_in(tap(click(tilted, "HouseA")?, [scale_mode]), { axis: "x", row: 2, text: "3" })?
	stretched = press_key(wide, Enter)
	ways = [
		(nested, { path: [11], over: over_row([11, 44]) }, "Not moved. HouseA cannot go into HouseB, which is in it."),
		(opened, { path: [44], over: over_row([11, 55]) }, "Not moved. Window is not a Group."),
		(stretched, { path: [44], over: over_row([11]) }, "Not moved. HouseB is turned and HouseA is stretched, so HouseB would slant."),
	]
	ways.map(
		|(model, way, text)| {
			refused = drag_row(model, way)
			(root_prefab(refused) == root_prefab(model), undo_name(refused) == undo_name(model), has_text(refused, text), has_text(send(refused, still).model, text), has_text(tap(refused, []), text))
		},
	) == List.repeat((True, True, True, True, False), 3)
}

## A drag onto the row itself, onto the parent that it has, over the Scene or out of the window changes nothing and says nothing. Neither does one that ends with Escape. The rest of that press is no click.
expect {
	selected = click(opened, "HouseB")?
	ends = [over_row([11, 22]), over_row([11]), [], [PanelId.save], [PanelId.tree_filter.field], [PanelId.tree]].map(|over| drag_row(selected, { path: [11, 22], over }))
	held = hold_row(selected, { path: [11, 22], over: over_row([44]) })
	escaped = tap_with(held, { input: in_tree({ y: 240.0, left: Hold, keys: [Escape] }), over: over_row([44]) }).model
	released = tap_with(escaped, { input: in_tree({ y: 240.0, left: Release, keys: [] }), over: over_row([44]) }).model
	lost = send(send(held, still).model, still).model
	is_same = |model| root_prefab(model) == root_prefab(selected) and selection_of(model) == [[44]] and !has_text(model, "Not moved") and undo_name(model) == Nothing and !model.widgets.tree.is_dragging()
	ends.append(released).append(lost).map(is_same) == List.repeat(True, 8)
}

## During a drag of a row no key and no other button changes the Prefab, the Edit mode, the camera or the filter. The next step after it takes keys again.
expect {
	edited = type_filter(click(tap(click(opened, "HouseA")?, [move_mode]), "+0.5")?, "house")
	held = hold_row(edited, { path: [11, 22], over: over_row([44]) })
	keys = [[Delete], [Backspace], [E], [F], [LeftControl, Z], [LeftControl, D], [Tab], [Down], [Enter], [W]]
	busy = keys.map(|pressed| tap_with(held, { input: in_tree({ y: 240.0, left: Hold, keys: pressed }), over: over_row([44]) }).model)
	is_same = |model| root_prefab(model) == root_prefab(edited) and model.controls.mode == Move and view(model).camera == view(edited).camera and tree_labels(model) == tree_labels(edited) and model.widgets.focus == held.widgets.focus and model.widgets.tree.is_dragging()
	escaped = tap_with(held, { input: in_tree({ y: 240.0, left: Hold, keys: [Escape] }), over: over_row([44]) }).model
	dropped = drag_row(edited, { path: [11, 22], over: over_row([44]) })
	(busy.map(is_same), tree_labels(escaped) == tree_labels(edited), press_key(dropped, E).controls.mode) == (List.repeat(True, keys.len()), True, Rotate)
}

## The press on the row applies a typed number first. That edit and the move each have an undo.
expect {
	typed = type_in(with_house_a(move_mode)?, { axis: "x", row: 0, text: "7" })?
	moved = drag_row(typed, { path: [11], over: over_row([44]) })
	undone = send(moved, undo_keys).model
	(undo_name(moved), undo_name(undone), position_a(undone)) == (Edit("Reparent HouseA"), Edit("Move HouseA"), "7, 2, 1")
}

## A drag works while a filter hides rows, and the filter stays. The node goes after the hidden ones.
expect {
	filtered = type_filter(opened, "window")
	below = drag_row(filtered, { path: [11, 55], over: over_below })
	houses = type_filter(opened, "house")
	into = drag_row(houses, { path: [44, 21], over: over_row([11]) })
	paths = |model| root_prefab(model).nodes.map(|node| node.path)
	(tree_labels(filtered), tree_labels(below), paths(below), tree_labels(into), paths(into)) == (
		["HouseA", "Window"],
		["Window"],
		[[44], [44, 21], [11], [11, 22], [55]],
		["HouseB", "HouseA", "House", "House"],
		[[44], [11], [11, 22], [11, 55], [11, 21]],
	)
}

## A drag at the lower edge scrolls the Tree to rows that do not show. The drop goes onto the row that is there then.
expect {
	sizes = [{ id: PanelId.tree, view: { width: 248.0, height: 70.0 }, content: { width: 248.0, height: 214.0 } }]
	at = |model, { left, over }| step(model, in_tree({ y: if (left == Press) 200.0 else 240.0, left, keys: [] }), { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over, scroll: sizes } }, 0.1).model
	pressed = at(opened, { left: Press, over: over_row([44, 21]) })
	held = List.repeat({}, 12).fold(at(pressed, { left: Hold, over: over_row([44, 21]) }), |model, _| at(model, { left: Hold, over: over_row([44, 21]) }))
	dropped = at(held, { left: Release, over: over_row([11]) })
	(tree_offset(view(pressed).ui), tree_offset(view(held).ui).all(|offset| offset >= 36.0), selection_of(dropped)) == ([0.0], True, [[11, 21]])
}

## A drag shows its target: the Group under the pointer or the top level, and nothing for a place that does not take the node.
expect {
	held = |over| hold_row(opened, { path: [11, 55], over })
	seen = [over_row([44]), over_below, over_row([11, 22]), over_row([11]), []].map(|over| held(over).widgets.tree.dragged())
	(seen, has_text(held([]), "Top level"), has_text(opened, "Top level")) == (
		[On(Row(PanelId.of([44], Row))), On(Below), NoTarget, NoTarget, NoTarget].map(|onto| Drag({ row: PanelId.of([11, 55], Row), onto })),
		True,
		False,
	)
}

## A source has no rows to drag. A question ends a drag.
expect {
	source = open_source(opened)?
	dragged = hold_row(source, { path: [33], over: over_below })
	edited = click(tap(click(at_home, "HouseA")?, [move_mode]), "+0.5")?
	asked = send(hold_row(edited, { path: [11, 22], over: over_row([44]) }), { ..in_tree({ y: 240.0, left: Hold, keys: [] }), close_asked: True }).model
	after = tap_with(asked, { input: in_tree({ y: 240.0, left: Hold, keys: [] }), over: over_row([44]) }).model
	(dragged.widgets.tree.is_dragging(), after.widgets.tree.is_dragging(), root_prefab(after) == root_prefab(edited)) == (False, False, True)
}

## An agent that takes the Group of a drag away, or the row, ends it with no change.
expect {
	held = hold_row(opened, { path: [11, 55], over: over_row([44]) })
	without = |top| assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.drop_if(|node| node.path.first() == Ok(top))) }
			_ => entry
		},
	)
	[44, 11].map(
		|top| {
			there = loaded(held, "prefab 1", without(top))
			after = tap_with(there, { input: in_tree({ y: 240.0, left: Release, keys: [] }), over: over_row([44]) }).model
			root_prefab(after) == root_prefab(there) and undo_name(after) == Nothing
		},
	) == [True, True]
}

## The host has the new nodes in the view of the step that saves, before the result and the new file are there. That view already hides no deleted node and shows no copy twice. A failed save shows both again.
expect {
	copied = send(click(opened, "HouseA")?, duplicate_keys).model
	gone = press_key(click(copied, "HouseB")?, Delete)
	sent = send(gone, save_keys).model
	saved = send(sent, answered(still, Saved)).model
	failed = send(sent, answered(still, Failed(WriteFailed("disk full")))).model
	[gone, sent, saved, failed].map(|model| (hidden(model), new_draws(model).len())) == [([[44]], 2), ([], 0), ([], 0), ([[44]], 2)]
}

# The village in a project with more assets than it uses.
with_more : Model
with_more = loaded(init({ ..config, assets: [icons, "mesh/Barrel", "mesh/Crate", "mesh/broken", "prefab/house_a", "prefab/street", village] }).model, "prefab 1", assets)

# A click on a cell of the Assets Pane and then on Place.
place_asset : Model, Str -> Try(Model, [NotFound])
place_asset = |model, name| {
	cell = labels(view(model).ui, 0).find_first(|item| item.id >= PanelId.assets.first and item.text == name)?
	Ok(tap(tap(model, [cell.id]), [PanelId.assets.place]))
}

mesh_entry : Str, U32 -> _
mesh_entry = |name, id| { ..ManifestEntry.empty, name, id, bounds: { min: Vec3.zero, max: Vec3.one } }

last_node : Model -> Editor.Node
last_node = |model| root_prefab(model).nodes.last() ?? crash "last_node: the Prefab is empty"

## Place adds the chosen Prefab as the last node of the top level, also with a Group selected. It is on the ground in the middle of the view and selected, with the Move mode. One undo takes it away.
expect {
	selected = click(with_more, "HouseA")?
	placed = place_asset(selected, "house_a")?
	by_menu = {
		chosen = tap(selected, [(labels(view(selected).ui, 0).find_first(|item| item.id >= PanelId.assets.first and item.text == "house_a")?).id])
		click(click_menu(chosen)?, "Place house_a")?
	}
	new = last_node(placed)
	saved = save_all(placed)
	expected = Arrange.spot(camera_of(selected), Panes.scene_area(selected.widgets, selected.window))
	actual =
		\\Node: ${Str.inspect((new.name, new.kind, new.path.len(), new.scale))}
		\\Spot: ${Str.inspect((new.pos == expected, new.pos.y))}
		\\Selected: ${Str.inspect((selection_of(placed) == [new.path], placed.controls.mode, has_text(placed, "house_a Prefab [0x")))}
		\\Scene: ${Str.inspect(new_draws(placed) == [{ mesh: 0, x: new.pos.x + 1.0, look: Outlined }])}
		\\Same by the menu: ${Str.inspect(last_node(by_menu) == new)}
		\\Undo: ${Str.inspect((undo_name(placed), root_prefab(send(placed, undo_keys).model) == root_prefab(with_more)))}
		\\Edits: ${
			Str.inspect(
				saved.edits.map(
					|change| match change {
						AddNode({ parent, place, .. }) => (parent, place)
						_ => (Under(0), First)
					},
				),
			)
		}
		\\Undo after: ${Str.inspect(root_prefab(send(saved.model, undo_keys).model) == root_prefab(with_more))}
	actual ==
		\\Node: ("house_a", Prefab("prefab/house_a"), 1, { x: 1, y: 1, z: 1 })
		\\Spot: (True, 0)
		\\Selected: (True, Move, True)
		\\Scene: True
		\\Same by the menu: True
		\\Undo: (Edit("Add house_a"), True)
		\\Edits: [(TopLevel, After(11))]
		\\Undo after: True
}

## A mesh that the open Prefab does not have loads first. The bar says so, and the node comes with its mesh at the place of the click, also when the camera moved. The next one of that mesh comes at once.
expect {
	asked = place_asset(with_more, "Barrel")?
	loads = send(asked, still)
	flown = fly(loads.model, [W]).after
	there = loaded(flown, "extra 1", [mesh_entry("mesh/Barrel", 31)])
	placed = send(there, still).model
	second = place_asset(placed, "Barrel")?
	names = |model| tree_labels(model).take_last(2)
	actual =
		\\Waits: ${Str.inspect((but_pictures(loads.commands), has_text(loads.model, "Loading mesh/Barrel"), root_prefab(flown) == root_prefab(with_more)))}
		\\Comes: ${Str.inspect((names(placed), new_draws(placed).map(|{ mesh, look, .. }| (mesh, look)), has_text(placed, "Loading")))}
		\\Place: ${Str.inspect(last_node(placed).pos == Arrange.spot(camera_of(with_more), Panes.scene_area(with_more.widgets, with_more.window)))}
		\\Mode: ${Str.inspect((placed.controls.mode, selection_of(placed) == [last_node(placed).path]))}
		\\Second: ${Str.inspect((names(second), but_pictures(send(second, still).commands)))}
	actual ==
		\\Waits: ([Load({ assets: ["mesh/Barrel"], pack: "extra 1" })], True, True)
		\\Comes: (["Window", "Barrel"], [(31, Outlined)], False)
		\\Place: True
		\\Mode: (Move, True)
		\\Second: (["Barrel", "Barrel 2"], [])
}

## The Editor does not place a Prefab with the open one in it, or an asset that does not load. The bar says why until the next press.
expect {
	street = { ..mesh_entry("prefab/street", 41), content: Prefab([{ ..wall, path: [1], kind: Prefab(village) }]) }
	refuse = |name, manifest| {
		asked = send(place_asset(with_more, name)?, still).model
		Ok(send(loaded(asked, "extra 1", manifest), still).model)
	}
	models = [refuse("street", [street])?, refuse("broken", [mesh_entry("mesh/broken", 0)])?]
	texts = ["Not placed. street has village in it.", "Not placed. mesh/broken did not load."]
	(models.map2(texts, has_text), models.map(|model| root_prefab(model) == root_prefab(with_more)), models.map2(texts, |model, text| has_text(send(model, still).model, text)), models.map2(texts, |model, text| has_text(tap(model, []), text))) == ([True, True], [True, True], [True, True], [False, False])
}

## A node that an undo gives back after a save loads its mesh again, because the file did not need it any more. It shows when the mesh is there.
expect {
	barrel = { ..wall, path: [70], name: "Barrel", kind: Draw({ mesh: "mesh/Barrel", tint: Draw.default.tint, glow: Draw.default.glow, casts_shadow: True }) }
	with_barrel = assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.append(barrel)) }
			_ => entry
		},
	)
	start = loaded(init(config).model, "prefab 1", with_barrel.append(mesh_entry("mesh/Barrel", 31)))
	gone = press_key(click(start, "Barrel")?, Delete)
	sent = send(gone, save_keys)
	saved = loaded(send(sent.model, answered(still, Saved)).model, "prefab 1", assets)
	undone = send(saved, undo_keys).model
	asked = send(undone, still)
	back = loaded(asked.model, "extra 1", [mesh_entry("mesh/Barrel", 31)])
	(new_draws(undone), but_pictures(asked.commands), new_draws(back), root_prefab(back) == root_prefab(start), but_pictures(send(back, still).commands)) == ([], [Load({ pack: "extra 1", assets: ["mesh/Barrel"] })], [{ mesh: 31, x: 1.0, look: Outlined }], True, [])
}

## A second Place does not take the place of one that still loads. Each node comes when its mesh is there, with an undo of its own.
expect {
	asked = send(place_asset(send(place_asset(with_more, "Barrel")?, still).model, "Crate")?, still).model
	crate = send(loaded(asked, "extra 2", [mesh_entry("mesh/Crate", 32)]), still).model
	both = send(loaded(crate, "extra 1", [mesh_entry("mesh/Barrel", 31)]), still).model
	# The two can also come in one Pack step.
	at_once = send(send(loaded(loaded(asked, "extra 1", [mesh_entry("mesh/Barrel", 31)]), "extra 2", [mesh_entry("mesh/Crate", 32)]), still).model, still).model
	names = |model| tree_labels(model).drop_first(tree_labels(opened).len())
	(has_text(asked, "Loading mesh/Barrel and 1 more ..."), names(crate), has_text(crate, "Loading mesh/Barrel ..."), names(both), names(at_once)) == (True, ["Crate"], True, ["Crate", "Barrel"], ["Barrel", "Crate"])
		and [both, at_once].map(|model| names(send(model, undo_keys).model)) == [["Crate"], ["Barrel"]]
}

## The bar names each asset that it does not place, also when two fail in the same step.
expect {
	asked = send(place_asset(place_asset(with_more, "broken")?, "street")?, still).model
	street = { ..mesh_entry("prefab/street", 41), content: Prefab([{ ..wall, path: [1], kind: Prefab(village) }]) }
	refused = send(loaded(loaded(asked, "extra 1", [mesh_entry("mesh/broken", 0)]), "extra 2", [street]), still).model
	later = send(loaded(send(loaded(asked, "extra 1", [mesh_entry("mesh/broken", 0)]), still).model, "extra 2", [street]), still).model
	text = "Not placed. mesh/broken did not load. Not placed. street has village in it."
	(has_text(refused, text), has_text(later, text), root_prefab(refused) == root_prefab(with_more)) == (True, True, True)
}

## A look at a source keeps an asset that still loads. The node comes after the way back, at the place of the click.
expect {
	asked = send(place_asset(with_more, "Barrel")?, still).model
	source = open_source(asked)?
	there = send(loaded(source, "extra 1", [mesh_entry("mesh/Barrel", 31)]), still).model
	back = send(click(there, "Back to village")?, still).model
	late = send(loaded(click(source, "Back to village")?, "extra 1", [mesh_entry("mesh/Barrel", 31)]), still).model
	(root_prefab(there) == root_prefab(with_more), has_text(there, "mesh/Barrel is loaded and waits"), last_node(back).name, last_node(late).name, last_node(back).pos == Arrange.spot(camera_of(with_more), Panes.scene_area(with_more.widgets, with_more.window))) == (True, True, "Barrel", "Barrel", True)
}

## An asset that still loads holds the window and the way to another Prefab. The question can drop it.
expect {
	asked = send(place_asset(with_more, "Barrel")?, still).model
	closing = close(asked)
	other = open_asset(asked, "house_a")?
	pick = |model, id| tap_with(model, { input: press, over: [id] })
	stayed = send(loaded(pick(closing.model, PanelId.leave.save).model, "extra 1", [mesh_entry("mesh/Barrel", 31)]), still).model
	(view(asked).holds_close, [closing, other].map(|each| (but_pictures(each.commands), has_text(each.model, "Save village?"))), pick(closing.model, PanelId.leave.drop).commands, last_node(stayed).name) == (True, [([], True), ([], True)], [Quit], "Barrel")
}

## A node that was loading waits for the end of a drag in the Tree and for the button to go up, so each has an undo of its own and a click is for the node that the person sees.
expect {
	asked = send(place_asset(with_more, "Barrel")?, still).model
	there = |model| loaded(model, "extra 1", [mesh_entry("mesh/Barrel", 31)])
	held = hold_row(asked, { path: [11, 55], over: over_row([44]) })
	dropped = tap_with(there(held), { input: in_tree({ y: 240.0, left: Release, keys: [] }), over: over_row([44]) }).model
	placed = send(dropped, still).model
	selected = click(tap(asked, [move_mode]), "HouseA")?
	plus = labels(view(selected).ui, 0).find_first(|label| label.text == "+0.5") ? |_| NotFound
	button = |model, left| tap_with(model, { input: in_tree({ y: 240.0, left, keys: [] }), over: [plus.id] }).model
	stepped = button(button(there(button(selected, Press)), Hold), Release)
	after = send(stepped, still).model
	(undo_name(placed), undo_name(send(placed, undo_keys).model), position_a(stepped), undo_name(after), undo_name(send(after, undo_keys).model)) == (
		Edit("Add Barrel"),
		Edit("Reparent Window"),
		"4.5, 2, 1",
		Edit("Add Barrel"),
		Edit("Move HouseA"),
	)
}

## An agent deleted the Group of a new node. The save fails, so the node goes to the top level at the same place in the Scene and the save goes again. The bar says so, and one undo still takes the node away.
expect {
	copied = send(click(opened, "Window")?, duplicate_keys).model
	path = selection_of(copied).first()?
	id = path.last()?
	place_of = |model, at| Nodes.world(root_prefab(model), at).pos
	asked = send(copied, save_keys)
	failed = send(asked.model, answered(still, Failed(UnknownParent({ id, parent: path.get(path.len() - 2)? }))))
	again = failed.commands.keep_oks(
		|command| match command {
			SavePrefab({ edits, .. }) => Ok(edits)
			_ => Err(Other)
		},
	)
	moved = failed.model
	saved = send(moved, answered(still, Saved)).model
	text = "Window 2 is at the top level, because the file lost its Group."
	actual =
		\\Path: ${Str.inspect((selection_of(moved) == [[id]], last_node(moved).path == [id]))}
		\\Same place: ${Str.inspect(place_of(moved, [id]) == place_of(copied, path))}
		\\Again: ${
			Str.inspect(
				again.map(
					|edits| edits.map(
						|change| match change {
							AddNode({ node, parent, .. }) => (node.id == id, parent)
							_ => (False, TopLevel)
						},
					),
				),
			)
		}
		\\Says: ${Str.inspect((has_text(moved, text), has_text(saved, text), has_text(saved, "Unsaved")))}
		\\Undo: ${Str.inspect(root_prefab(send(saved, undo_keys).model) == root_prefab(opened))}
	actual ==
		\\Path: (True, True)
		\\Same place: True
		\\Again: [[(True, TopLevel)]]
		\\Says: (True, True, False)
		\\Undo: True
}

## The new file can come first. A new node then leaves a Group that is not in the file any more, also behind a source.
expect {
	copied = send(click(opened, "Window")?, duplicate_keys).model
	id = selection_of(copied).first()?.last()?
	without_house = assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.drop_if(|node| node.path.first() == Ok(11))) }
			_ => entry
		},
	)
	here = loaded(copied, "prefab 1", without_house)
	behind = loaded(open_source(copied)?, "prefab 1", without_house)
	back = click(behind, "Back to village")?
	names = |model| root_prefab(model).nodes.map(|node| node.name)
	(names(here), last_node(here).path == [id], names(back) == names(here), has_text(here, "Window 2 is at the top level"), has_text(back, "Window 2 is at the top level")) == (["HouseB", "House", "Window 2"], True, True, True, True)
}

open_source : Model -> Try(Model, [NotFound])
open_source = |model| click(click(model, "HouseA")?, "Open source Prefab")

# The lines of the Runner that come in one step.
hear : Model, List(Str) -> { model : Model, commands : List(Command) }
hear = |model, lines| step(model, still, { ..QueryResults.empty, ports: lines.map(|msg| { port: "runner", msg }) }, 0.01)

# The Editor with a Runner that has the project.
linked : Model
linked = hear(send(opened, { ..still, links: [Opened] }).model, ["{\"ok\":true,\"protocol\":1,\"project\":null}", "{\"event\":\"state\",\"state\":\"idle\"}", "{\"ok\":true,\"project\":\"/games/village\"}"]).model

run_state : Str -> Str
run_state = |name| "{\"event\":\"state\",\"state\":\"${name}\",\"steps\":7}"

game_line : Str -> Str
game_line = |text| "{\"event\":\"log\",\"from\":\"game\",\"text\":\"${text}\"}"

# The game of `linked` runs.
with_game : Model -> Model
with_game = |model| ["building", "built", "starting", "playing"].fold(send(model, play_keys).model, |so_far, name| hear(so_far, [run_state(name)]).model)

play_keys : Vocabulary.Input
play_keys = { ..still, held: [Key.code(LeftSuper), Key.code(P)], pressed: [Key.code(P)] }

pause_keys : Vocabulary.Input
pause_keys = { ..play_keys, held: play_keys.held.append(Key.code(LeftShift)) }

step_keys : Vocabulary.Input
step_keys = { ..play_keys, held: play_keys.held.append(Key.code(LeftAlt)) }

# The op of each request that a step sends to the Runner.
requests : { model : Model, commands : List(Command) } -> List(Str)
requests = |{ commands, .. }| commands.keep_oks(
	|command| match command {
		Tell({ port: "runner", msg }) => Ok(msg.drop_prefix("{\"op\":\"").drop_suffix("\"}"))
		_ => Err(Other)
	},
)

# A step with a click on a button of the run. One that is off has no id.
press_button : Model, U64 -> Try({ model : Model, commands : List(Command) }, [NotFound])
press_button = |model, id| if (panel_ids(view(model).ui).contains(id)) Ok(tap_with(model, { input: press, over: [id] })) else Err(NotFound)

panel_ids : List(Vocabulary.Element) -> List(U64)
panel_ids = |elements| elements.join_map(
	|el| match el {
		Text(_) => []
		Panel(panel, children) => [panel.id].concat(panel_ids(children))
	},
)

## An open project opens the Link and listens on it. The launcher does not.
expect {
	opens = |args| {
		start = init({ ..config, args })
		(start.commands.contains(OpenLink("runner")), view(start.model).queries.contains(Listen("runner")))
	}
	[["examples/village", village], ["examples/village"], []].map(opens) == [(True, True), (True, True), (False, False)]
}

## Play saves first, and the build starts after the save worked. The key and the button do the same.
expect {
	edited = click(tap(click(linked, "HouseA")?, [move_mode]), "+0.5")?
	plays = [send(edited, play_keys), press_button(edited, PanelId.run.play)?]
	actual =
		\\Saves: ${Str.inspect(plays.map(|asked| (but_pictures(asked.commands) == saves_of([{ id: 11, pos: moved_a }]), has_text(asked.model, "Saving"))))}
		\\Builds: ${Str.inspect(plays.map(|asked| requests(send(asked.model, answered(still, Saved)))))}
		\\Nothing unsaved: ${Str.inspect(requests(send(linked, play_keys)))}
	actual ==
		\\Saves: [(True, True), (True, True)]
		\\Builds: [["build"], ["build"]]
		\\Nothing unsaved: ["build"]
}

## A save that fails starts nothing, and the menu bar says why. Play then tries again.
expect {
	edited = click(tap(click(linked, "HouseA")?, [move_mode]), "+0.5")?
	failed = send(send(edited, play_keys).model, answered(still, Failed(WriteFailed("disk full"))))
	later = send(failed.model, still)
	(requests(failed), requests(later), has_text(later.model, "Not saved. disk full"), but_pictures(send(later.model, play_keys).commands)) == ([], [], True, saves_of([{ id: 11, pos: moved_a }]))
}

## After a failed save, the file can get the edit in another way. An old failure then does not stop Play.
expect {
	edited = click(tap(click(linked, "HouseA")?, [move_mode]), "+0.5")?
	failed = send(send(edited, save_keys).model, answered(still, Failed(WriteFailed("disk full")))).model
	with_edit = assets.map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village => { ..entry, content: Prefab(nodes.map(|node| if (node.path == [11]) { ..node, pos: moved_a } else node)) }
			_ => entry
		},
	)
	same = loaded(failed, "prefab 1", with_edit)
	(has_text(same, "Unsaved"), requests(send(same, play_keys))) == (False, ["build"])
}

## An edit during the save does not hold the build, and it stays unsaved.
expect {
	edited = click(tap(click(linked, "HouseA")?, [move_mode]), "+0.5")?
	more = click(send(edited, play_keys).model, "+0.5")?
	saved = send(more, answered(still, Saved))
	(requests(saved), has_text(saved.model, "Unsaved")) == (["build"], True)
}

## During a run, Play is Stop. Pause, Step and Stop have a key and a button, and the Editor still moves a house.
expect {
	running = with_game(linked)
	paused = hear(send(running, pause_keys).model, [run_state("paused")]).model
	moved = click(tap(click(running, "HouseA")?, [move_mode]), "+0.5")?
	actual =
		\\Runs: ${Str.inspect((has_text(running, "Running"), press_button(running, PanelId.run.play).is_err(), press_button(running, PanelId.run.step).is_err()))}
		\\Pause: ${Str.inspect([send(running, pause_keys), press_button(running, PanelId.run.pause)?].map(requests))}
		\\Paused: ${Str.inspect(has_text(paused, "Paused, step 7"))}
		\\Step: ${Str.inspect([send(paused, step_keys), press_button(paused, PanelId.run.step)?].map(requests))}
		\\Resume: ${Str.inspect([send(paused, pause_keys), press_button(paused, PanelId.run.pause)?].map(requests))}
		\\Stop: ${Str.inspect([send(running, play_keys), press_button(paused, PanelId.run.stop)?].map(requests))}
		\\Edits: ${Str.inspect(has_text(moved, "POSITION x 4.5"))}
	actual ==
		\\Runs: (True, True, True)
		\\Pause: [["pause"], ["pause"]]
		\\Paused: True
		\\Step: [["step"], ["step"]]
		\\Resume: [["play"], ["play"]]
		\\Stop: [["stop"], ["stop"]]
		\\Edits: True
}

## No key of the run acts while the person types in a field or a menu is open.
expect {
	paused = hear(with_game(linked), [run_state("paused")]).model
	held = send(paused, pause_keys).model
	typing = [type_filter(held, "house"), click(held, "View")?]
	typing.map(|model| [play_keys, pause_keys, step_keys].map(|keys| requests(send(model, keys)))) == [[[], [], []], [[], [], []]]
}

## With no Runner, Play is off. The menu bar says so, and the Log tab says what to do.
expect {
	alone = send(opened, { ..still, links: [Failed(NoRunner)] }).model
	log = click(alone, "Log")?
	(requests(send(alone, play_keys)), press_button(alone, PanelId.run.play).is_err(), has_text(alone, "No Runner"), has_text(log, "Start both with: roc scripts/tools.roc runner")) == ([], True, True, True)
}

## A crash and a failed build open the Log tab at its end. An end and a stop leave the Assets Pane.
expect {
	running = with_game(linked)
	lines = (0.U64).until(100).map(|number| game_line("line ${number.to_str()}.")).collect()
	ends = |names| names.map(
		|name| {
			ended = hear(hear(running, lines).model, [run_state(name)]).model
			(has_text(ended, "line 99."), has_text(ended, "line 0."), has_text(ended, "PREFABS"))
		},
	)
	ends(["crashed", "build_failed", "ended", "stopped"]) == [(True, False, False), (True, False, False), (False, False, True), (False, False, True)]
}

## The Log tab leaves out the Port messages and the Commands until the person turns them on.
expect {
	command = |json| "{\"event\":\"log\",\"from\":\"command\",\"steps\":1,\"command\":${json}}"
	log = click(hear(with_game(linked), [game_line("walks"), command("{\"Tell\":{\"port\":\"clock\",\"msg\":\"tick\"}}"), command("\"Quit\"")]).model, "Log")?
	shows = |model| ["walks", "tick", "Quit"].map(|text| has_text(model, text))
	ports = click(log, "Port messages")?
	[log, ports, click(ports, "Commands")?, click(ports, "Port messages")?].map(shows) == [[True, False, False], [True, True, False], [True, True, True], [True, False, False]]
}

## A line that is longer than the Pane goes on in the next row, and no part of it is lost.
expect {
	words = (100.U64).until(200).map(|number| number.to_str()).collect()
	log = click(hear(with_game(linked), [game_line(Str.join_with(words, "-"))]).model, "Log")?
	rows = labels(view(log).ui, 0).map(|item| item.text).keep_if(|text| text.contains("-1"))
	(rows.len() > 1, Str.join_with(rows, "") == Str.join_with(words, "-")) == (True, True)
}

## The filter key of the Assets Pane brings its tab back. The Log tab stays when another Prefab opens.
expect {
	log = click(linked, "Log")?
	find = send(log, { ..save_keys, held: [Key.code(LeftSuper), Key.code(F)], pressed: [Key.code(F)] }).model
	source = click(click(log, "HouseA")?, "Open source Prefab")?
	(has_text(log, "PREFABS"), has_text(find, "PREFABS"), find.widgets.assets.is_editing(), has_text(source, "PREFABS")) == (False, True, True, False)
}

## After an hour of play, the step number still shows whole, also with an unsaved edit.
expect {
	edited = click(tap(click(with_game(linked), "HouseA")?, [move_mode]), "+0.5")?
	paused = hear(edited, [run_state("paused").replace_first("7", "432000")]).model
	(has_text(paused, "Paused, step 432000"), has_text(paused, "Unsaved")) == (True, True)
}

## A save problem that needs the room takes the place of the status of the run. A short one shows beside it.
expect {
	alone = send(opened, { ..still, links: [Failed(NoRunner)] }).model
	moved = click(tap(click(alone, "HouseA")?, [move_mode]), "+0.5")?
	fails = |reason| {
		failed = send(send(moved, save_keys).model, answered(still, Failed(WriteFailed(reason)))).model
		(has_text(failed, "Not saved. ${reason}"), has_text(failed, "No Runner"))
	}
	long = "the whole disk that has this project is full, so the file stays as it was before this last save"
	(fails("disk full"), fails(long)) == ((True, True), (True, False))
}
