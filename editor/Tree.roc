import Editor

Tree :: {}.{
	Input : List([Click(Editor.Path)])
	Output : Editor.Output(Tree)
	View : { rows : List({ path : Editor.Path, name : Str }), selection : Editor.Selection }

	init : {} -> Output
	init = |_| { model: {}, observed: NoSelection, commands: [] }

	step : Tree, { context : Editor.Context, input : Input } -> Output
	step = |model, { context, input }| {
		model,
		observed: context.selection,
		commands: input.map(|Click(path)| Select(path)),
	}

	view : Tree, Editor.Context -> View
	view = |_model, context| {
		rows: context.prefab.groups.map(|group| { path: group.path, name: group.name }),
		selection: context.selection,
	}
}
