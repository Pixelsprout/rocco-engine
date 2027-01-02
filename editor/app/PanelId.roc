import editor.Assets
import editor.Editor
import editor.Filter
import pf.Prefab

## The ids of the tagged Panels. The Editor and its Mods share one set, so each
## id is here and nowhere else. Add a new one to the test below too.
PanelId := [].{
	source_back : U64
	source_back = 1

	grids : { half : U64, one : U64, two : U64 }
	grids = { half: 2, one: 3, two: 4 }

	snap : U64
	snap = 5

	menu_back : U64
	menu_back = 6

	save : U64
	save = 7

	undo : U64
	undo = 8

	redo : U64
	redo = 9

	## The items of the Prefab menu that change which nodes there are.
	arrange : { place : U64, duplicate : U64, delete : U64, new_group : U64 }
	arrange = { place: 23, duplicate: 24, delete: 25, new_group: 26 }

	## The item that goes back to the launcher, and the answers to its question.
	leave : { item : U64, save : U64, drop : U64, stay : U64 }
	leave = { item: 14, save: 15, drop: 16, stay: 17 }

	modes : { select : U64, move : U64, rotate : U64, scale : U64 }
	modes = { select: 10, move: 11, rotate: 12, scale: 13 }

	menus : { prefab : U64, view : U64, project : U64 }
	menus = { prefab: 20, view: 21, project: 22 }

	axes : U64
	axes = 30

	frame : U64
	frame = 31

	origin : U64
	origin = 78

	theme : U64
	theme = 32

	## The switches of the View menu for the marks of each kind.
	marks : { light : U64, speaker : U64, marker : U64 }
	marks = { light: 33, speaker: 34, marker: 35 }

	colliders : U64
	colliders = 36

	tree : U64
	tree = 60

	tree_thumb : U64
	tree_thumb = 61

	## The space below the rows, where a drag puts a node at the top level.
	tree_below : U64
	tree_below = 27

	tree_tab : U64
	tree_tab = 62

	tree_filter : Filter.Ids
	tree_filter = { field: 73, clear: 74 }

	split : U64
	split = 63

	## The handle between the Scene pane and the Assets Pane.
	scene_split : U64
	scene_split = 64

	## The ids of the Assets Mod. No screen shows its assets beside a `card`.
	assets : Assets.Ids
	assets = { filter: 65, clear: 66, open: 67, place: 79, grid: 68, thumb: 69, preview: 72, first: 1000 }

	## The controls of the run in the middle of the menu bar.
	run : { play : U64, pause : U64, stop : U64, step : U64 }
	run = { play: 110, pause: 111, stop: 119, step: 112 }

	## The tabs of the lower Pane.
	lower : { assets : U64, log : U64 }
	lower = { assets: 113, log: 114 }

	log : { list : U64, thumb : U64, ports : U64, commands : U64 }
	log = { list: 115, thumb: 116, ports: 117, commands: 118 }

	## The card at the right edge of the Scene pane.
	side_card : U64
	side_card = 70

	side_card_thumb : U64
	side_card_thumb = 71

	## The cards over the Scene, so the Scene gets no pointer through their edges.
	over_scene : { modes : U64, capsule : U64, side : U64 }
	over_scene = { modes: 75, capsule: 76, side: 77 }

	## The launcher shows no project, so its cards need no Path.
	launcher : { search : U64, clear : U64, open_form : U64, cards : U64, previous : U64, next : U64, open : U64, remove : U64, path : U64, submit : U64, back : U64, holder : U64, open_query : U64, clear_query : U64, new_form : U64, name : U64, parent : U64, copy : U64, released : U64, local : U64, choose : U64, choose_parent : U64, choose_copy : U64 }
	launcher = { search: 80, clear: 81, open_form: 82, cards: 83, previous: 84, next: 85, open: 86, remove: 87, path: 88, submit: 89, back: 90, holder: 91, open_query: 92, clear_query: 93, new_form: 94, name: 95, parent: 96, copy: 97, released: 98, local: 99, choose: 100, choose_parent: 101, choose_copy: 102 }

	## The id for the card of one project, by its place in the list.
	card : U64 -> U64
	card = |place| 1000 + place

	Axis : [X, Y, Z]

	## What a Panel does for one node. A `Step` button changes a value by a
	## fixed amount. A `Value` is one number, text or switch of a field of the kind,
	## and a `PropertyValue` one of the game property with that name.
	Part : [Row, OpenSource, MenuOpenSource, Step([Move(Axis), Turn, Size], [Less, More]), Name, Field([Position, Rotation, Scale], Axis), Value(KindField, U64), PropertyValue(Str, U64)]

	KindField : [CastsShadow, Color, Gain, HalfHeight, HalfSize, Radius, Range, Sound, Tint]

	## The id for one node. It follows the Path, so a reordered row keeps its
	## hit target.
	of : Editor.Path, Part -> U64
	of = |path, part| {
		key = match part {
			Row => 1
			OpenSource => 2
			MenuOpenSource => 3
			Step(kind, way) => {
				first = match kind {
					Move(axis) => 4 + index(axis) * 2
					Turn => 10
					Size => 12
				}
				if (way == Less) first else first + 1
			}
			Name => 19
			Field(Position, axis) => 20 + index(axis)
			Field(Rotation, axis) => 23 + index(axis)
			Field(Scale, axis) => 26 + index(axis)
			Value(field, place) => {
				first = match field {
					CastsShadow => 30
					Color => 34
					Gain => 38
					HalfHeight => 42
					HalfSize => 46
					Radius => 50
					Range => 54
					Sound => 58
					Tint => 62
				}
				first + place
			}
			PropertyValue(_, place) => 66 + place
		}
		named = match part {
			PropertyValue(name, _) => path.concat(name.to_utf8().map(|byte| byte.to_u64()))
			_ => path
		}
		# Bit 63 is only for placed Prefab nodes, so a Panel id leaves it clear.
		Prefab.node_id(key, named).bitwise_and(0x7FFFFFFFFFFFFFFF)
	}
}

index : PanelId.Axis -> U64
index = |axis| match axis {
	X => 0
	Y => 1
	Z => 2
}

## No two Panels share an id, and none is 0, which means no tag.
expect {
	fixed = [
		PanelId.source_back,
		PanelId.grids.half,
		PanelId.grids.one,
		PanelId.grids.two,
		PanelId.snap,
		PanelId.menu_back,
		PanelId.save,
		PanelId.undo,
		PanelId.redo,
		PanelId.arrange.place,
		PanelId.arrange.duplicate,
		PanelId.arrange.delete,
		PanelId.arrange.new_group,
		PanelId.leave.item,
		PanelId.leave.save,
		PanelId.leave.drop,
		PanelId.leave.stay,
		PanelId.modes.select,
		PanelId.modes.move,
		PanelId.modes.rotate,
		PanelId.modes.scale,
		PanelId.menus.prefab,
		PanelId.menus.view,
		PanelId.menus.project,
		PanelId.axes,
		PanelId.frame,
		PanelId.origin,
		PanelId.over_scene.modes,
		PanelId.over_scene.capsule,
		PanelId.over_scene.side,
		PanelId.theme,
		PanelId.marks.light,
		PanelId.marks.speaker,
		PanelId.marks.marker,
		PanelId.colliders,
		PanelId.tree,
		PanelId.tree_thumb,
		PanelId.tree_below,
		PanelId.tree_tab,
		PanelId.tree_filter.field,
		PanelId.tree_filter.clear,
		PanelId.split,
		PanelId.scene_split,
		PanelId.assets.filter,
		PanelId.assets.clear,
		PanelId.assets.open,
		PanelId.assets.place,
		PanelId.assets.grid,
		PanelId.assets.thumb,
		PanelId.assets.preview,
		PanelId.run.play,
		PanelId.run.pause,
		PanelId.run.stop,
		PanelId.run.step,
		PanelId.lower.assets,
		PanelId.lower.log,
		PanelId.log.list,
		PanelId.log.thumb,
		PanelId.log.ports,
		PanelId.log.commands,
		PanelId.side_card,
		PanelId.side_card_thumb,
		PanelId.launcher.search,
		PanelId.launcher.clear,
		PanelId.launcher.open_form,
		PanelId.launcher.cards,
		PanelId.launcher.previous,
		PanelId.launcher.next,
		PanelId.launcher.open,
		PanelId.launcher.remove,
		PanelId.launcher.path,
		PanelId.launcher.submit,
		PanelId.launcher.back,
		PanelId.launcher.holder,
		PanelId.launcher.open_query,
		PanelId.launcher.clear_query,
		PanelId.launcher.new_form,
		PanelId.launcher.name,
		PanelId.launcher.parent,
		PanelId.launcher.copy,
		PanelId.launcher.released,
		PanelId.launcher.local,
		PanelId.launcher.choose,
		PanelId.launcher.choose_parent,
		PanelId.launcher.choose_copy,
		PanelId.card(0),
		PanelId.card(1),
	]
	axes = [X, Y, Z]
	kinds = axes.map(|axis| Move(axis)).concat([Turn, Size])
	parts = List.join([
		[Row, OpenSource, MenuOpenSource, Name],
		kinds.join_map(|kind| [Step(kind, Less), Step(kind, More)]),
		[Position, Rotation, Scale].join_map(|vec| axes.map(|axis| Field(vec, axis))),
		[Color, HalfSize, Tint].join_map(|field| [Value(field, 0), Value(field, 1), Value(field, 2)]),
		[CastsShadow, Gain, HalfHeight, Radius, Range, Sound].map(|field| Value(field, 0)),
		["group", "on"].join_map(|name| [0, 1, 2, 3].map(|place| PropertyValue(name, place))),
	])
	ids = fixed.concat([[11], [44], [11, 22]].join_map(|path| parts.map(|part| PanelId.of(path, part))))
	repeated = ids.keep_if(|id| id == 0 or ids.keep_if(|other| other == id).len() > 1)
	(parts.len(), repeated) == (46, [])
}
