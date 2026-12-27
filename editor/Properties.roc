import Editor
import linalg.Vec3

Properties :: {}.{
	Input : List([Position(Vec3.Vec3)])
	Output : Editor.Output(Properties)
	View : [NoSelection, Group(Editor.Group)]

	init : {} -> Output
	init = |_| { model: {}, observed: NoSelection, commands: [] }

	step : Properties, { context : Editor.Context, input : Input } -> Output
	step = |model, { context, input }| {
		commands = match context.selection {
			NoSelection => []
			Selected(path) => input.map(|Position(pos)| SetPosition(path, pos))
		}
		{ model, observed: context.selection, commands }
	}

	view : Properties, Editor.Context -> View
	view = |_model, context| Editor.selected_group(context)
}
