import Branch
import Editor
import Edits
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
	## is still there. An edit that the copy has no place for has no undo any
	## more, and `dropped` has the names of its nodes.
	reload : Shell, Editor.Prefab -> { model : Shell, dropped : List(Str) }
	reload = |shell, prefab| {
		selection = shell.context.selection.keep_if(|path| Editor.resolve(prefab, path).is_ok())
		reloaded = shell.history.reload({ before: shell.context.prefab, after: prefab })
		{
			model: { ..shell, context: { ..shell.context, prefab, selection }, history: reloaded.history },
			dropped: reloaded.dropped,
		}
	}

	## Take a node out of a parent that the file lost. It becomes the last node of
	## the top level, with all that is in it. `out` gives a node of that parent the
	## same place there. This is no edit of the person, so it has no undo, but the
	## older undos of the node still work.
	to_top : Shell, { path : Editor.Path, out : Editor.Node -> Editor.Node } -> Shell
	to_top = |shell, { path, out }| {
		{ prefab, selection, .. } = shell.context
		way = { from: path, to: path.take_last(1) }
		{ node, .. } = Editor.resolve(prefab, path) ?? return shell
		{ pos, rot, scale, .. } = out(node)
		match Branch.move(prefab, { path, to: [], place: Last, pose: { pos, rot, scale } }) {
			Ok(moved) => {
				..shell,
				context: { ..shell.context, prefab: moved, selection: selection.map(|each| Branch.renamed(each, way)) },
				history: shell.history.to_top({ from: node, out }),
			}
			Err(NoPlace) => shell
		}
	}

	## Take back the last edit of the Prefab, through the same Commands that
	## make one. The UI theme stays, and so does the selection. But the nodes that
	## an undo or a redo gives back are the selection after it.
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
		name = |way| History.name(closed.take(way).edit, { prefab, way })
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
	written = write(shell.context, History.commands(edit))
	replaced = written.replaced
	context = match History.added(replaced) {
		[] => written.context
		paths => apply(written.context, Select(paths))
	}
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
apply = |context, command| match command {
	Select(selection) => if (selection.all(|path| Editor.resolve(context.prefab, path).is_ok())) { ..context, selection } else context
	SetTheme(theme) => { ..context, theme }
	DeleteNode(path) => { ..context, prefab: Edits.apply(context.prefab, command), selection: context.selection.drop_if(|each| each.starts_with(path)) }
	MoveNode(move) => match Branch.move(context.prefab, move) {
		Ok(prefab) => {
			way = { from: move.path, to: Branch.moved_path(move) }
			{ ..context, prefab, selection: context.selection.map(|each| Branch.renamed(each, way)) }
		}
		Err(NoPlace) => context
	}
	_ => { ..context, prefab: Edits.apply(context.prefab, command) }
}
