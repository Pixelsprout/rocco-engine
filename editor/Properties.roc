import Editor
import linalg.Vec3

Properties :: {}.{
	Input : List([Position(Vec3.Vec3)])
	Step : Editor.Output(Properties, { observed : Editor.Selection })
	View : [NoSelection, Group(Editor.Group)]

	init : {} -> Editor.Output(Properties, {})
	init = |_| { model: {}, commands: [] }

	step : Properties, { context : Editor.Context, input : Input } -> Step
	step = |model, { context, input }| {
		commands = match context.selection {
			NoSelection => []
			Selected(path) => input.map(|Position(pos)| SetPosition(path, pos))
		}
		{
			model,
			observed: context.selection,
			commands,
		}
	}

	view : Properties, Editor.Context -> View
	view = |_model, context| Editor.selected_group(context)
}
