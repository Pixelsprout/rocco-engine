import FreeCamera
import Nodes
import cam.Camera
import editor.Editor
import linalg.Vec3
import pf.Vocabulary exposing [Manifest]
import ui.Ui

## The marks of the nodes that draw nothing: Lights, Speakers and Markers. Each is
## a small disc over the Scene at the place of its node, so the person can see it
## through a wall and click it. A mark has no Panel id, so a camera drag can start on it.
Marks := [].{
	Kind : [Light, Speaker, Marker]

	Mark : { path : Editor.Path, kind : Kind, pos : Vec3.Vec3 }

	## A Mark at its place in the window.
	Seen : { mark : Mark, x : F32, y : F32 }

	## The marks of the open Prefab with its edits, also inside its nested Prefabs.
	of : Manifest, Editor.Prefab -> List(Mark)
	of = |manifest, prefab| Nodes.placed(manifest, prefab).keep_oks(
		|{ path, node, pos, .. }| match node.kind {
			Light(_) => Ok({ path, kind: Light, pos })
			Speaker(_) => Ok({ path, kind: Speaker, pos })
			Marker => Ok({ path, kind: Marker, pos })
			_ => Err(Draws)
		},
	)

	## The marks of these kinds that are whole in the Pane.
	seen : List(Mark), { kinds : List(Kind), camera : Camera.View, area : FreeCamera.Area } -> List(Seen)
	seen = |marks, { kinds, camera, area: { window, left, top, right, bottom } }| match Camera.projector_for(camera, window) {
		Ok(projector) => marks.keep_oks(
			|mark| match Camera.project_with(projector, mark.pos) {
				Ok({ x, y }) if kinds.contains(mark.kind) and x - radius >= left and x + radius <= right and y - radius >= top and y + radius <= bottom => Ok({ mark, x, y })
				_ => Err(Hidden)
			},
		)
		Err(SeesNothing) => []
	}

	## The node of the mark under a window position. Of two marks there, it is the
	## one with the nearer middle.
	at : List(Seen), { x : F32, y : F32 } -> Try(Editor.Path, [NotFound])
	at = |marks, { x, y }| {
		far = |mark| ((mark.x - x) * (mark.x - x) + (mark.y - y) * (mark.y - y)).sqrt()
		nearest : Try(Seen, [NotFound])
		nearest = marks.fold(
			Err(NotFound),
			|found, mark| match found {
				Ok(other) if far(other) <= far(mark) => found
				_ => if (far(mark) <= radius) Ok(mark) else found
			},
		)
		nearest.map_ok(|{ mark, .. }| mark.path)
	}

	## The discs, for the first children of the root Panel, so each card covers them.
	view : List(Seen), Editor.Context -> List(Ui.Node)
	view = |marks, { theme: { ui, .. }, selection, .. }| marks.map(
		|{ mark: { path, kind, .. }, x, y }| {
			is_selected = selection.any(|each| path.starts_with(each))
			letter = match kind {
				Light => "L"
				Speaker => "S"
				Marker => "M"
			}
			Panel(
				{
					..Ui.default_panel,
					width: Fixed(radius * 2.0),
					height: Fixed(radius * 2.0),
					radius,
					child_align: { x: Center, y: Center },
					background: if (is_selected) ui.accent else ui.surface,
					border: { width: 1.0, color: if (is_selected) ui.on_accent else ui.detail_text },
					floating: Float({ to: Window, attach: CenterCenter, on: LeftTop, offset: { x, y } }),
				},
				[Text(Ui.text_in(ui.fonts.code, { str: letter, size: Small, color: if (is_selected) ui.on_accent else ui.text }))],
			)
		},
	)
}

radius : F32
radius = 11.0

pane : FreeCamera.Area
pane = { window: { width: 1000.0, height: 500.0 }, left: 100.0, top: 50.0, right: 900.0, bottom: 450.0 }

place : { path : Editor.Path, x : F32 } -> Marks.Seen
place = |{ path, x }| { mark: { path, kind: Light, pos: Vec3.zero }, x, y: 100.0 }

## A click takes the mark with the nearer middle, and none past the edge of a disc.
expect {
	marks = [place({ path: [1], x: 200.0 }), place({ path: [2], x: 212.0 })]
	[204.0, 208.0, 222.0, 224.0].map(|x| Marks.at(marks, { x, y: 100.0 })) == [Ok([1]), Ok([2]), Ok([2]), Err(NotFound)]
}

## A mark shows only if all of it is in the Pane. With a lens of 90 degrees, a point at a depth of 250 is as many pixels from the middle as it has units.
expect {
	camera = { ..Camera.look_at({ x: 0.0, y: 0.0, z: 250.0 }, Vec3.zero), fov_y: 1.5707964 }
	marks = [388.0, 390.0, -388.0, -390.0].map(|x| { path: [], kind: Light, pos: { x, y: 0.0, z: 0.0 } }).concat([187.0, 190.0, -187.0, -190.0].map(|y| { path: [], kind: Light, pos: { x: 0.0, y, z: 0.0 } }))
	behind = { path: [], kind: Light, pos: { x: 0.0, y: 0.0, z: 300.0 } }
	Marks.seen(marks.append(behind), { kinds: [Light], camera, area: pane }).map(|{ mark: { pos, .. }, .. }| (pos.x, pos.y)) == [(388.0, 0.0), (-388.0, 0.0), (0.0, 187.0), (0.0, -187.0)]
}
