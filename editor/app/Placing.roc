import Arrange
import LocalIds
import editor.Editor
import linalg.Vec3
import pf.Vocabulary exposing [Manifest]

## The assets that the person placed and that are not in the Prefab yet, in the
## order of the clicks. Most wait for their load. `at` is the middle of the view at
## the click.
Placing :: List({ name : Str, at : Vec3.Vec3 }).{

	none : Placing
	none = Placing.([])

	ask : Placing, { name : Str, at : Vec3.Vec3 } -> Placing
	ask = |Placing.(waiting), asset| Placing.(waiting.append(asset))

	is_waiting : Placing -> Bool
	is_waiting = |Placing.(waiting)| !waiting.is_empty()

	## Adds the first asset that is ready, while `can_place`. A step adds no more
	## than one, so each has an undo of its own.
	##
	## - `commands`: they add the node and select it. The list is empty for a step
	##   that adds none.
	## - `needs`: the assets that are not loaded.
	## - `refused`: why each asset that cannot go into the Prefab does not come.
	step : Placing, { manifest : Manifest, context : Editor.Context, open : Str, ids : LocalIds, can_place : Bool } -> { placing : Placing, commands : List(Editor.Command), ids : LocalIds, needs : List(Str), refused : List(Str) }
	step = |Placing.(waiting), { manifest, context, open, ids, can_place }| waiting.fold(
		{ placing: Placing.none, commands: [], ids, needs: [], refused: [] },
		|done, { name, at } as asset| match Arrange.check(manifest, { open, asset: name }) {
			Allowed if can_place and done.commands.is_empty() => {
				placed = Arrange.place(context, { asset: name, at, ids })
				{ ..done, commands: placed.commands, ids: placed.ids }
			}
			Allowed => { ..done, placing: done.placing.ask(asset) }
			NotLoaded => { ..done, placing: done.placing.ask(asset), needs: done.needs.append(name) }
			Refused(why) => { ..done, refused: done.refused.append("Not placed. ${why}") }
		},
	)

	## What the bar says about the assets that wait.
	note : Placing, { manifest : Manifest, open : Str } -> [NoNote, Note(Str)]
	note = |Placing.(waiting), { manifest, open }| {
		loading = waiting.keep_if(|{ name, .. }| Arrange.check(manifest, { open, asset: name }) == NotLoaded)
		match (loading, waiting) {
			([{ name, .. }], _) => Note("Loading ${name} ...")
			([{ name, .. }, .. as rest], _) => Note("Loading ${name} and ${rest.len().to_str()} more ...")
			([], [{ name, .. }, ..]) => Note("${name} is loaded and waits")
			([], []) => NoNote
		}
	}

	is_eq : _
}
