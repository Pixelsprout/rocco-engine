import PanelId
import SideCard
import editor.Editor
import editor.Fields
import editor.Properties
import linalg.Vec3
import pf.Vocabulary exposing [Property, Rgb]
import ui.Button
import ui.Checkbox
import ui.Focus
import ui.NumberField
import ui.TextField
import ui.Ui
import ui.Widget

## The rows of the Properties card for the fields of a kind and for the game
## properties of a node.
ValueRows := [].{

	Number : { field : NumberField.Field, edit : F32 -> Properties.Edit }

	## A text can be one that does not fit the value. `Refused` says why.
	Words : { field : TextField.Field, read : Str -> Try(Properties.Edit, [Refused(Str)]) }

	## One value. The title is the caption above it, or the label of a switch.
	Row : { title : Str, control : [Numbers(List(Number)), Words(Words), Switch({ id : U64, is_on : Bool, edit : Properties.Edit })] }

	Around : { theme : Editor.Theme, assets : List(Editor.Asset) }

	of_kind : Editor.Node, Around -> List(Row)
	of_kind = |{ path, kind, .. }, { theme, assets }| {
		one = |{ part, title, value, limit }, edit| {
			field = { id: PanelId.of(path, Value(part, 0)), value, limit, label: { str: "", color: theme.ui.text }, width: width_of(theme.ui, 3) }
			{ title, control: Numbers([{ field, edit: |typed| Field(edit(typed)) }]) }
		}
		color_row = |{ part, title, color, limit }, edit| {
			title,
			control: Numbers(rgb({ id: |index| PanelId.of(path, Value(part, index)), color, limit, theme, width: width_of(theme.ui, 3) }, |typed| Field(edit(typed)))),
		}
		Fields.of(kind).map(
			|field| match field {
				Tint(color) => color_row({ part: Tint, title: "Tint", color, limit: ZeroToOne }, |typed| Tint(typed))
				Color(color) => color_row({ part: Color, title: "Colour", color, limit: NotNegative }, |typed| Color(typed))
				CastsShadow(casts_shadow) => { title: "Casts a shadow", control: Switch({ id: PanelId.of(path, Value(CastsShadow, 0)), is_on: casts_shadow, edit: Field(CastsShadow(!casts_shadow)) }) }
				Gain(value) => one({ part: Gain, title: "Gain", value, limit: NotNegative }, |typed| Gain(typed))
				Range(value) => one({ part: Range, title: "Range", value, limit: AboveZero }, |typed| Range(typed))
				Radius(value) => one({ part: Radius, title: "Radius", value, limit: AboveZero }, |typed| Radius(typed))
				HalfHeight(value) => one({ part: HalfHeight, title: "Half height", value, limit: AboveZero }, |typed| HalfHeight(typed))
				# The person reads the whole size, as on the line of the world size.
				HalfSize(half) => {
					title: "Size",
					control: Numbers(
						xyz(
							{ id: |index| PanelId.of(path, Value(HalfSize, index)), vec: Vec3.scale(half, 2.0), limit: AboveZero, theme },
							|axis, typed| Field(
								HalfSize(
									match axis {
										X => { ..half, x: typed / 2.0 }
										Y => { ..half, y: typed / 2.0 }
										Z => { ..half, z: typed / 2.0 }
									},
								),
							),
						),
					),
				}
				Sound(sound) => {
					title: "Sound",
					control: Words({
						field: words_field(PanelId.of(path, Value(Sound, 0)), { text: sound, ui: theme.ui }),
						read: |typed| if (typed.starts_with("sound/") and is_in_project(assets, typed)) Ok(Field(Sound(typed))) else Err(Refused("The project has no sound ${typed}.")),
					}),
				}
			},
		)
	}

	of_properties : Editor.Node, Around -> List(Row)
	of_properties = |{ path, properties, .. }, { theme, assets }| {
		Fields.in_use(properties).map(
			|{ name, value }| {
				id = |index| PanelId.of(path, PropertyValue(name, index))
				set = |new| Property({ name, value: new })
				typed_words = |text, read| Words({ field: words_field(id(0), { text, ui: theme.ui }), read })
				control = match value {
					Bool(is_on) => Switch({ id: id(0), is_on, edit: set(Bool(!is_on)) })
					I64(number) => typed_words(number.to_str(), |typed| I64.from_str(typed.trim()).map_ok(|new| set(I64(new))).map_err(|_| Refused("${typed} is no whole number.")))
					F32(number) => Numbers([{ field: { id: id(0), value: number, limit: NoLimit, label: { str: "", color: theme.ui.text }, width: width_of(theme.ui, 3) }, edit: |typed| set(F32(typed)) }])
					Str(text) => typed_words(text, |typed| Ok(set(Str(typed))))
					Asset(asset) => typed_words(asset, |typed| if (is_in_project(assets, typed)) Ok(set(Asset(typed))) else Err(Refused("The project has no asset ${typed}.")))
					Vec3(vec) => Numbers(
						xyz(
							{ id, vec, limit: NoLimit, theme },
							|axis, typed| set(
								Vec3(
									match axis {
										X => { ..vec, x: typed }
										Y => { ..vec, y: typed }
										Z => { ..vec, z: typed }
									},
								),
							),
						),
					)
					Rgba({ r, g, b, a }) => {
						width = width_of(theme.ui, 4)
						alpha = { field: { id: id(3), value: a, limit: NotNegative, label: { str: "a", color: theme.ui.detail_text }, width }, edit: |typed| set(Rgba({ r, g, b, a: typed })) }
						Numbers(rgb({ id, color: { r, g, b }, limit: NotNegative, theme, width }, |new| set(Rgba({ r: new.r, g: new.g, b: new.b, a }))).append(alpha))
					}
				}
				{ title: name, control }
			},
		)
	}

	numbers : List(Row) -> List(Number)
	numbers = |rows| rows.join_map(
		|{ control, .. }| match control {
			Numbers(found) => found
			_ => []
		},
	)

	words : List(Row) -> List(Words)
	words = |rows| rows.keep_oks(
		|{ control, .. }| match control {
			Words(found) => Ok(found)
			_ => Err(Other)
		},
	)

	## The edits of the switches that got a click, or a Space with the focus.
	clicked : List(Row), List(Widget.Event) -> Properties.Input
	clicked = |rows, events| rows.keep_oks(
		|{ control, .. }| match control {
			Switch({ id, edit, .. }) if events.contains(Clicked(id)) => Ok(edit)
			_ => Err(Idle)
		},
	)

	## The ids of the fields and the switch of a row, in Tab order.
	ids : Row -> List(U64)
	ids = |{ control, .. }| match control {
		Numbers(found) => found.map(|{ field, .. }| field.id)
		Words({ field, .. }) => [field.id]
		Switch({ id, .. }) => [id]
	}

	height : Row, Ui.Theme -> F32
	height = |{ control, .. }, ui| match control {
		Switch(_) => Checkbox.height(ui)
		_ => ui.fonts.text.small + ui.gap.parts + SideCard.field_height(ui)
	}

	## `caption` draws the title of a row with no switch.
	view : Row, { ui : Ui.Theme, caption : Str -> Ui.Node, widgets : { name : TextField, number : NumberField, buttons : Button, focus : Focus, ..widgets } } -> Ui.Node
	view = |{ title, control }, { ui, caption, widgets: { name, number, buttons, focus, .. } }| {
		titled = |node| Widget.column(ui.gap.parts, [caption(title), node])
		match control {
			Numbers(found) => titled(Widget.row(ui.gap.parts, found.map(|{ field, .. }| number.view({ field, buttons, focus, theme: ui }))))
			Words({ field, .. }) => titled(name.view({ field, buttons, focus, theme: ui }))
			Switch({ id, is_on, .. }) => Checkbox.new({ id, mark: if (is_on) Checked else Unchecked }).view({ label: title, buttons, focus, theme: ui })
		}
	}
}

words_field : U64, { text : Str, ui : Ui.Theme } -> TextField.Field
words_field = |id, { text, ui }| { id, text, placeholder: "", width: SideCard.inner_width(ui) }

is_in_project : List(Editor.Asset), Str -> Bool
is_in_project = |assets, wanted| assets.any(|{ name, state, .. }| name == wanted and state != Missing)

width_of : Ui.Theme, U64 -> F32
width_of = |ui, count| (SideCard.inner_width(ui) - ui.gap.parts * (count.to_f32() - 1.0)) / count.to_f32()

rgb : { id : U64 -> U64, color : Rgb, limit : [ZeroToOne, NotNegative], theme : Editor.Theme, width : F32 }, (Rgb -> Properties.Edit) -> List(ValueRows.Number)
rgb = |{ id, color, limit: wanted, theme: { axes, .. }, width }, edit| {
	limit : NumberField.Limit
	limit = if (wanted == ZeroToOne) ZeroToOne else NotNegative
	field = |{ index, value, str, mark }| { id: id(index), value, limit, label: { str, color: mark }, width }
	[
		{ field: field({ index: 0, value: color.r, str: "r", mark: axes.x }), edit: |r| edit({ ..color, r }) },
		{ field: field({ index: 1, value: color.g, str: "g", mark: axes.y }), edit: |g| edit({ ..color, g }) },
		{ field: field({ index: 2, value: color.b, str: "b", mark: axes.z }), edit: |b| edit({ ..color, b }) },
	]
}

xyz : { id : U64 -> U64, vec : Vec3.Vec3, limit : NumberField.Limit, theme : Editor.Theme }, ([X, Y, Z], F32 -> Properties.Edit) -> List(ValueRows.Number)
xyz = |{ id, vec, limit, theme }, edit| [(X, vec.x, "x", theme.axes.x), (Y, vec.y, "y", theme.axes.y), (Z, vec.z, "z", theme.axes.z)].map_with_index(
	|(axis, value, str, color), index| { field: { id: id(index), value, limit, label: { str, color }, width: width_of(theme.ui, 3) }, edit: |typed| edit(axis, typed) },
)
