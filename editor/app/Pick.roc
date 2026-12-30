import Marks
import Nodes
import Placement
import cam.Camera
import editor.Editor
import pf.Input
import pf.MouseButton
import pf.Prefab
import pf.Query
import pf.QueryResults
import pf.Vocabulary exposing [Manifest]

## A click in the Scene pane that selects a node. The host answers a ray one step
## after the click, so what the click was on waits here for that step.
##
## A click is a press and a release of the left button at one place. The camera has
## its drags, and a longer left drag is free for a Handle.
Pick :: { press : [Up, Down(At)], spot : [NoSpot, Spot({ at : At, camera : Camera.View })], asked : [Nothing, Asked({ of : Of, is_again : Bool })] }.{

	## No click.
	none : Pick
	none = { press: Up, spot: NoSpot, asked: Nothing }

	## Reads the left button of one step. `camera` is the one that drew the Scene
	## under the pointer, in a window of the size `window`. `is_free` is false
	## while the pointer is for something else than the nodes. A mark is over every
	## Draw, so it takes the click first.
	update : Pick, { input : Vocabulary.Input, camera : Camera.View, window : { width : F32, height : F32 }, marks : List(Marks.Seen), is_free : Bool } -> Pick
	update = |pick, { input, camera, window, marks, is_free }| {
		{ x, y, held, .. } = input.pointer
		at = { x, y }
		rest = { ..pick, press: Up, asked: Nothing }
		if !is_free {
			return rest
		}
		press = if (MouseButton.pressed(input, Left)) Down(at) else pick.press
		match press {
			Down(from) if MouseButton.released(input, Left) and is_near(from, at) => {
				is_again = match pick.spot {
					Spot(last) => is_near(last.at, at) and last.camera == camera
					NoSpot => False
				}
				of = match Marks.at(marks, at) {
					Ok(path) => Mark(path)
					Err(NotFound) => match Camera.unproject(camera, window, at) {
						Ok(ray) => Ray(ray)
						Err(SeesNothing) => return rest
					}
				}
				{ press: Up, spot: if (is_again) pick.spot else Spot({ at, camera }), asked: Asked({ of, is_again }) }
			}
			Down(_) if held.contains(MouseButton.code(Left)) => { ..rest, press }
			_ => rest
		}
	}

	## The ray of the click, for `Scene.queries`.
	queries : Pick -> List(Vocabulary.Query)
	queries = |{ asked, .. }| match asked {
		Asked({ of: Ray({ origin, dir }), .. }) => [DrawRay({ owner, slot: 0, origin, dir, max_distance: 10000.0, exclude: [Placement.ball] })]
		Asked({ of: Mark(_), .. }) | Nothing => []
	}

	## What the click of the step before selects in the open Prefab, which is
	## in the Scene with the id `placed`. It is the outermost node. Another
	## click at the same spot takes the node one level deeper. What is inside a
	## nested Prefab is not a node of the open one, so the last level is that Prefab.
	selects : Pick, { results : Vocabulary.QueryResults, manifest : Manifest, placed : U64, context : Editor.Context } -> [NoClick, Selects(Editor.Selection)]
	selects = |{ asked, .. }, { results, manifest, placed, context: { prefab, selection, .. } }| match asked {
		Nothing => NoClick
		Asked({ of, is_again }) => {
			path = match of {
				Mark(marked) => marked
				Ray(_) => match QueryResults.draw_ray(results, owner) {
					Ok({ id, .. }) => path_of(id, { manifest, placed, prefab })
					Err(Miss) => []
				}
			}
			levels = levels_of(prefab, path)
			deeper = match levels.find_first_index(|level| selection == [level]) {
				Ok(index) if is_again => levels.get(index + 1)
				_ => levels.first()
			}
			Selects(
				match deeper {
					Ok(level) => [level]
					Err(_) => levels.take_last(1)
				},
			)
		}
	}
}

At : { x : F32, y : F32 }

Of : [Mark(Editor.Path), Ray({ origin : Vocabulary.Vec3, dir : Vocabulary.Vec3 })]

# The host skips the Draw with the id of the owner, so no Draw has this one.
owner : U64
owner = 4

is_near : At, At -> Bool
is_near = |a, b| (a.x - b.x).abs() <= 4.0 and (a.y - b.y).abs() <= 4.0

# The Path of a Draw through the nested Prefabs. The floor and the guides of the
# Editor have none.
path_of : U64, { manifest : Manifest, placed : U64, prefab : Editor.Prefab } -> Editor.Path
path_of = |id, { manifest, placed, prefab }| Nodes.placed(manifest, prefab).find_first(|{ path, .. }| Prefab.node_id(placed, path) == id).map_ok(|{ path, .. }| path) ?? []

# The nodes of the open Prefab from the outermost one down to `path`. A parent comes
# before its children in the list.
levels_of : Editor.Prefab, Editor.Path -> Editor.Selection
levels_of = |prefab, path| prefab.nodes.keep_if(|node| path.starts_with(node.path)).map(|node| node.path)
