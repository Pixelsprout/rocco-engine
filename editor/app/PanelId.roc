import editor.Editor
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

	modes : { select : U64, move : U64, rotate : U64, scale : U64 }
	modes = { select: 10, move: 11, rotate: 12, scale: 13 }

	menus : { prefab : U64, view : U64 }
	menus = { prefab: 20, view: 21 }

	axes : U64
	axes = 30

	frame : U64
	frame = 31

	theme : U64
	theme = 32

	tree : U64
	tree = 60

	tree_thumb : U64
	tree_thumb = 61

	tree_tab : U64
	tree_tab = 62

	split : U64
	split = 63

	Axis : [X, Y, Z]

	## What a Panel does for one Group. A `Step` button changes a value by a
	## fixed amount.
	Part : [Row, OpenSource, MenuOpenSource, Step([Move(Axis), Turn, Size], [Less, More]), Name, Field([Position, Rotation, Scale], Axis)]

	## The id for one Group. It follows the Path, so a reordered row keeps its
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
		}
		# Bit 63 is only for placed Prefab nodes, so a Panel id leaves it clear.
		Prefab.node_id(key, path).bitwise_and(0x7FFFFFFFFFFFFFFF)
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
		PanelId.modes.select,
		PanelId.modes.move,
		PanelId.modes.rotate,
		PanelId.modes.scale,
		PanelId.menus.prefab,
		PanelId.menus.view,
		PanelId.axes,
		PanelId.frame,
		PanelId.theme,
		PanelId.tree,
		PanelId.tree_thumb,
		PanelId.tree_tab,
		PanelId.split,
	]
	axes = [X, Y, Z]
	kinds = axes.map(|axis| Move(axis)).concat([Turn, Size])
	parts = List.join([
		[Row, OpenSource, MenuOpenSource, Name],
		kinds.join_map(|kind| [Step(kind, Less), Step(kind, More)]),
		[Position, Rotation, Scale].join_map(|vec| axes.map(|axis| Field(vec, axis))),
	])
	ids = fixed.concat([[11], [44], [11, 22]].join_map(|path| parts.map(|part| PanelId.of(path, part))))
	repeated = ids.keep_if(|id| id == 0 or ids.keep_if(|other| other == id).len() > 1)
	(parts.len(), repeated) == (23, [])
}
