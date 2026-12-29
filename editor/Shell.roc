import Editor
import Properties
import Tree

## The default Editor composition. Input has already been routed to each Pane.
Shell :: {
	context : Editor.Context,
	tree : Tree,
	properties : Properties,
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
		compose(context, { tree: Tree.init({}), properties: Properties.init({}), extra: [] }).model
	}

	## The stock Mods report which selection they saw during this step.
	## Commands are already handled here. Only the Model carries over.
	Step : {
		model : Shell,
		observed : { tree : Editor.Selection, properties : Editor.Selection },
		commands : List(Editor.Command),
	}

	step : Shell, Input -> Step
	step = |shell, input| step_with(shell, { input, extra: [] })

	## Additional Mods read the same snapshot and contribute after Properties.
	step_with : Shell, { input : Input, extra : List(Editor.Command) } -> Step
	step_with = |shell, { input, extra }| {
		context = shell.context
		tree = shell.tree.step({ context, input: input.tree })
		properties = shell.properties.step({ context, input: input.properties })
		result = compose(context, { tree, properties, extra })
		{
			model: result.model,
			commands: result.commands,
			observed: { tree: tree.observed, properties: properties.observed },
		}
	}

	## Put a newer copy of the open Prefab in its place. The Mods keep their
	## Models, the UI theme stays, and the selection stays while its Group is
	## still there.
	reload : Shell, Editor.Prefab -> Shell
	reload = |shell, prefab| {
		selection = match shell.context.selection {
			Selected(path) if Editor.resolve(prefab, path).is_ok() => Selected(path)
			_ => NoSelection
		}
		{ ..shell, context: { ..shell.context, prefab, selection } }
	}

	view : Shell -> View
	view = |shell| {
		tree: shell.tree.view(shell.context),
		properties: shell.properties.view(shell.context),
		preview: shell.context,
	}
}

Mods(t, p) : { tree : Editor.Output(Tree, t), properties : Editor.Output(Properties, p), extra : List(Editor.Command) }

compose : Editor.Context, Mods(t, p) -> Editor.Output(Shell, {})
compose = |context, { tree, properties, extra }| {
	commands = List.join([tree.commands, properties.commands, extra])
	model = {
		context: commands.fold(context, apply),
		tree: tree.model,
		properties: properties.model,
	}
	{ model, commands }
}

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
	}
}
