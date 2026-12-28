import Editor
import linalg.Quat
import linalg.Vec3

Properties :: {}.{
	Edit : [Position(Vec3.Vec3), Rotation(Quat.Quat), Scale(Vec3.Vec3)]
	Input : List(Edit)
	Step : Editor.Output(Properties, { observed : Editor.Selection })
	View : [NoSelection, Group(Editor.Group)]

	init : {} -> Editor.Output(Properties, {})
	init = |_| { model: {}, commands: [] }

	step : Properties, { context : Editor.Context, input : Input } -> Step
	step = |model, { context, input }| {
		commands = match context.selection {
			NoSelection => []
			Selected(path) => input.map(
				|edit| match edit {
					Position(pos) => SetPosition(path, pos)
					Rotation(rot) => SetRotation(path, rot)
					Scale(scale) => SetScale(path, scale)
				},
			)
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
