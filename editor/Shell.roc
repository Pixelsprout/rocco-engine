import Editor
import History
import Properties
import Tree

## The default Editor composition. Input has already been routed to each Pane.
Shell :: {
	context : Editor.Context,
	tree : Tree,
	properties : Properties,
	history : History,
}.{
	Input : { tree : Tree.Input, properties : Properties.Input }
	View : {
		tree : Tree.View,
		properties : Properties.View,
		preview : Editor.Context,
	}

	init : { prefab : Editor.Prefab, theme : Editor.Theme } -> Shell
	init = |{ prefab, theme }| {
		start = { prefab, selection: [], theme }
		compose({ context: start, history: History.none }, { tree: Tree.init({}), properties: Properties.init({}), extra: [] }).model
	}

	## The stock Mods report which selection they saw during this step.
	## The Shell has applied the Commands, and only the Model carries over. The app
	## reads `OpenPrefab` from them.
	Step : {
		model : Shell,
		observed : { tree : Editor.Selection, properties : Editor.Selection },
		commands : List(Editor.Command),
	}

	step : Shell, Input -> Step
	step = |shell, input| step_with(shell, { input, extra: [], gesture: New })

	## `Same` is a step in which the person goes on with the drag or the held
	## key of the step before. One undo takes back all the edits of a gesture.
	Gesture : [New, Same]

	## Additional Mods read the same snapshot and contribute after Properties.
	## The Shell records their Commands for undo as it does for the stock Mods.
	step_with : Shell, { input : Input, extra : List(Editor.Command), gesture : Gesture } -> Step
	step_with = |shell, { input, extra, gesture }| {
		before = shell.context
		tree = shell.tree.step({ context: before, input: input.tree })
		properties = shell.properties.step({ context: before, input: input.properties })
		result = compose({ context: before, history: if (gesture == New) shell.history.close(before.prefab) else shell.history }, { tree, properties, extra })
		{
			model: result.model,
			commands: result.commands,
			observed: { tree: tree.observed, properties: properties.observed },
		}
	}

	## Put a newer copy of the open Prefab in its place. The Mods keep their
	## Models, the UI theme stays, and each selected node stays selected while it
	## is still there. An edit of a node that is gone has no undo any more, and
	## `dropped` has the names of those nodes.
	reload : Shell, Editor.Prefab -> { model : Shell, dropped : List(Str) }
	reload = |shell, prefab| {
		selection = shell.context.selection.keep_if(|path| Editor.resolve(prefab, path).is_ok())
		reloaded = shell.history.reload(prefab)
		{
			model: { ..shell, context: { ..shell.context, prefab, selection }, history: reloaded.history },
			dropped: reloaded.gone.map(|path| Editor.resolve(shell.context.prefab, path).map_ok(|{ node, .. }| node.name) ?? crash "Shell.reload: an edit has no node"),
		}
	}

	## Take back the last edit of the Prefab, through the same Commands that
	## make one. The selection and the UI theme stay.
	undo : Shell -> Shell
	undo = |shell| write_back(shell, Undo)

	## Make the edit again that the last `undo` took back.
	redo : Shell -> Shell
	redo = |shell| write_back(shell, Redo)

	## The names of the edits that `undo` and `redo` would change now, such as
	## "Move HouseA".
	history : Shell -> { undo : [Nothing, Edit(Str)], redo : [Nothing, Edit(Str)] }
	history = |shell| {
		prefab = shell.context.prefab
		closed = shell.history.close(prefab)
		name = |way| History.name(closed.take(way).edit, prefab)
		{ undo: name(Undo), redo: name(Redo) }
	}

	## What every Mod reads. It costs nothing, and `view` makes the rows of the
	## Tree.
	context : Shell -> Editor.Context
	context = |shell| shell.context

	view : Shell -> View
	view = |shell| {
		tree: shell.tree.view(shell.context),
		properties: shell.properties.view(shell.context),
		preview: shell.context,
	}
}

Mods(t, p) : { tree : Editor.Output(Tree, t), properties : Editor.Output(Properties, p), extra : List(Editor.Command) }

compose : { context : Editor.Context, history : History }, Mods(t, p) -> Editor.Output(Shell, {})
compose = |{ context, history }, { tree, properties, extra }| {
	commands = List.join([tree.commands, properties.commands, extra])
	written = write(context, commands)
	model = {
		context: written.context,
		history: history.record(written.replaced),
		tree: tree.model,
		properties: properties.model,
	}
	{ model, commands }
}

write_back : Shell, [Undo, Redo] -> Shell
write_back = |shell, way| {
	{ edit, history } = shell.history.close(shell.context.prefab).take(way)
	{ context, replaced } = write(shell.context, History.commands(edit))
	{ ..shell, context, history: history.put({ way, edit: replaced }) }
}

# Applies the Commands in order. `replaced` has each value that they changed.
write : Editor.Context, List(Editor.Command) -> { context : Editor.Context, replaced : History.Edit }
write = |before, commands| commands.fold(
	{ context: before, replaced: [] },
	|{ context, replaced }, command| {
		old = History.replaced_by(command, context.prefab)
		{ context: apply(context, command), replaced: History.merge(replaced, old) }
	},
)

apply : Editor.Context, Editor.Command -> Editor.Context
apply = |context, command| {
	prefab = context.prefab
	edit = |path, update| match Editor.resolve(prefab, path) {
		Ok({ node, index }) => {
			nodes = prefab.nodes.set(index, update(node)) ?? crash "Shell.apply: invalid node index"
			{ ..context, prefab: { ..prefab, nodes } }
		}
		Err(NotFound) => context
	}
	match command {
		Select(selection) => if (selection.all(|path| Editor.resolve(prefab, path).is_ok())) { ..context, selection } else context
		SetName(path, name) => edit(path, |node| { ..node, name })
		SetPosition(path, pos) => edit(path, |node| { ..node, pos })
		SetRotation(path, rot) => edit(path, |node| { ..node, rot })
		SetScale(path, scale) => edit(path, |node| if (Editor.has_scale(node.kind)) { ..node, scale } else node)
		SetTheme(theme) => { ..context, theme }
		OpenPrefab(_) => context
	}
}
