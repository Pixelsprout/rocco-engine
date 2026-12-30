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
		context = { prefab, selection: NoSelection, theme }
		compose({ context, history: History.none }, { tree: Tree.init({}), properties: Properties.init({}), extra: [] }).model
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
		context = shell.context
		tree = shell.tree.step({ context, input: input.tree })
		properties = shell.properties.step({ context, input: input.properties })
		result = compose({ context, history: if (gesture == New) shell.history.close(context.prefab) else shell.history }, { tree, properties, extra })
		{
			model: result.model,
			commands: result.commands,
			observed: { tree: tree.observed, properties: properties.observed },
		}
	}

	## Select nothing. No Command does this, because no Mod needs it.
	deselect : Shell -> Shell
	deselect = |shell| { ..shell, context: { ..shell.context, selection: NoSelection } }

	## Put a newer copy of the open Prefab in its place. The Mods keep their
	## Models, the UI theme stays, and the selection stays while its Group is
	## still there. An edit of a Group that is gone has no undo any more, and
	## `dropped` has the names of those Groups.
	reload : Shell, Editor.Prefab -> { model : Shell, dropped : List(Str) }
	reload = |shell, prefab| {
		selection = match shell.context.selection {
			Selected(path) if Editor.resolve(prefab, path).is_ok() => Selected(path)
			_ => NoSelection
		}
		reloaded = shell.history.reload(prefab)
		{
			model: { ..shell, context: { ..shell.context, prefab, selection }, history: reloaded.history },
			dropped: reloaded.gone.map(|path| Editor.resolve(shell.context.prefab, path).map_ok(|{ group, .. }| group.name) ?? crash "Shell.reload: an edit has no Group"),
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
		Ok({ group, index }) => {
			groups = prefab.groups.set(index, update(group)) ?? crash "Shell.apply: invalid Group index"
			{ ..context, prefab: { ..prefab, groups } }
		}
		Err(NotFound) => context
	}
	match command {
		Select(path) => match Editor.resolve(prefab, path) {
			Ok(_) => { ..context, selection: Selected(path) }
			Err(NotFound) => context
		}
		SetName(path, name) => edit(path, |group| { ..group, name })
		SetPosition(path, pos) => edit(path, |group| { ..group, pos })
		SetRotation(path, rot) => edit(path, |group| { ..group, rot })
		SetScale(path, scale) => edit(path, |group| { ..group, scale })
		SetTheme(theme) => { ..context, theme }
		OpenPrefab(_) => context
	}
}
