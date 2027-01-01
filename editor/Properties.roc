import Editor
import linalg.Degrees
import linalg.Quat
import linalg.Vec3

## `turned` holds the degrees that the person last typed. Many degrees give one
## quaternion, so without them an edit of one axis could change the other two.
Properties :: { turned : [NotTurned, Turned({ path : Editor.Path, rot : Quat.Quat, degrees : Vec3.Vec3 })] }.{

	## `Degrees` is a rotation as the person types it: degrees about y, then
	## about the turned x, then about the turned z. A `Name` loses the spaces at
	## its ends, and a blank one changes nothing.
	Edit : [Name(Str), Position(Vec3.Vec3), Rotation(Quat.Quat), Degrees(Vec3.Vec3), Scale(Vec3.Vec3), Field(Editor.Field), Property(Editor.NamedProperty)]
	Input : List(Edit)
	Step : Editor.Output(Properties, { observed : Editor.Selection })

	## `NotOne` is no selection or more than one node. `degrees` is the rotation of
	## the node. x is from -90 to 90 and y and z
	## are from -180 to 180, unless the person typed others in this session.
	View : [NotOne, Node({ node : Editor.Node, degrees : Vec3.Vec3 })]

	init : {} -> Editor.Output(Properties, {})
	init = |_| { model: { turned: NotTurned }, commands: [] }

	step : Properties, { context : Editor.Context, input : Input } -> Step
	step = |model, { context, input }| {
		commands = match context.selection {
			[path] => input.join_map(
				|edit| match edit {
					Name(text) => if (text.trim() == "") [] else [SetName(path, text.trim())]
					Position(pos) => [SetPosition(path, pos)]
					Rotation(rot) => [SetRotation(path, rot)]
					Degrees(degrees) => [SetRotation(path, Degrees.to_quat(degrees))]
					Scale(scale) => [SetScale(path, scale)]
					Field(field) => [SetField(path, field)]
					Property(property) => [SetProperty(path, property)]
				},
			)
			_ => []
		}
		turned = input.fold(
			model.turned,
			|latest, edit| match (edit, context.selection) {
				(Degrees(degrees), [path]) => Turned({ path, rot: Degrees.to_quat(degrees), degrees })
				_ => latest
			},
		)
		{
			model: { turned },
			observed: context.selection,
			commands,
		}
	}

	view : Properties, Editor.Context -> View
	view = |model, context| match Editor.selected_node(context) {
		Err(NotOne) => NotOne
		Ok(node) => {
			degrees = match model.turned {
				Turned(turned) if turned.path == node.path and turned.rot == node.rot => turned.degrees
				_ => Degrees.from_quat(node.rot)
			}
			Node({ node, degrees })
		}
	}
}
