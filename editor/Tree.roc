import Editor

Tree :: {}.{
	Input : List([Click(Editor.Path)])
	Step : Editor.Output(Tree, { observed : Editor.Selection })
	View : { rows : List({ path : Editor.Path, name : Str }), selection : Editor.Selection }

	init : {} -> Editor.Output(Tree, {})
	init = |_| { model: {}, commands: [] }

	step : Tree, { context : Editor.Context, input : Input } -> Step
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
