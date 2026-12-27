import Editor
import Properties
import Tree

## The default Editor composition. Input has already been routed to each Pane.
Shell :: { context : Editor.Context, tree : Tree, properties : Properties }.{
	Input : { tree : Tree.Input, properties : Properties.Input }
	View : { tree : Tree.View, properties : Properties.View, preview : Editor.Context }

	init : Editor.Prefab -> Shell
	init = |prefab| compose({ prefab, selection: NoSelection }, { tree: Tree.init({}), properties: Properties.init({}) }).model

	## The step reports the snapshot and the Commands already handled here.
	## Only the Model carries over to the next Fixed step.
	Step : { model : Shell, observed : { tree : Editor.Selection, properties : Editor.Selection }, commands : List(Editor.Command) }

	step : Shell, Input -> Step
	step = |shell, input| {
		context = shell.context
		tree = shell.tree.step({ context, input: input.tree })
		properties = shell.properties.step({ context, input: input.properties })
		compose(context, { tree, properties })
	}

	view : Shell -> View
	view = |shell| {
		tree: shell.tree.view(shell.context),
		properties: shell.properties.view(shell.context),
		preview: shell.context,
	}
}

compose : Editor.Context, { tree : Tree.Output, properties : Properties.Output } -> Shell.Step
compose = |context, { tree, properties }| {
	commands = List.join([tree.commands, properties.commands])
	{
		model: { context: commands.fold(context, apply), tree: tree.model, properties: properties.model },
		observed: { tree: tree.observed, properties: properties.observed },
		commands,
	}
}

apply : Editor.Context, Editor.Command -> Editor.Context
apply = |context, command| match command {
	Select(path) => if (context.prefab.groups.any(|group| group.path == path)) { ..context, selection: Selected(path) } else context
	SetPosition(path, pos) => {
		prefab = context.prefab
		groups = prefab.groups.map(|group| if (group.path == path) { ..group, pos } else group)
		{ ..context, prefab: { ..prefab, groups } }
	}
}
