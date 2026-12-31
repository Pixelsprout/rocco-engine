import PanelId
import editor.Editor
import pf.Input
import pf.Key
import pf.QueryResults
import pf.Vocabulary
import ui.Button
import ui.Card
import ui.Focus
import ui.Ui
import ui.Widget

## The way from the open Prefab to the launcher, to another Prefab or out of the
## Editor. It asks before it drops unsaved edits, and it goes only after the host
## answered each write. A write that fails stops it, so the person sees the
## reason.
Leaving :: [Staying, Asking({ buttons : Button, focus : Focus, to : Leaving.To }), Waiting({ edits : [Keep, Drop], to : Leaving.To }), Restarting].{

	## `Desktop` ends the Editor.
	To : [Launcher, Prefab(Str), Desktop]

	staying : Leaving
	staying = Staying

	## The person wants to go. With no unsaved edits, there is no question.
	ask : [Unsaved, NothingUnsaved], To -> Leaving
	ask = |edits, to| if (edits == Unsaved) Asking({ buttons: Button.idle, focus: Focus.on(ids.save), to }) else Waiting({ edits: Keep, to })

	## True while the rest of the Editor takes no input.
	is_busy : Leaving -> Bool
	is_busy = |leaving| leaving != Staying

	## Reads the answer to the question. `Save` asks the app to save the Prefab
	## in this step.
	update : Leaving, { input : Vocabulary.Input, results : Vocabulary.QueryResults } -> { leaving : Leaving, choice : [NoChoice, Save] }
	update = |leaving, { input, results }| match leaving {
		Asking({ buttons, focus, to }) => {
			pointer = buttons.update({ input, results })
			keys = focus.update({ input, order: [ids.save, ids.drop, ids.stay] })
			picked = |id| pointer.events.concat(keys.events).contains(Clicked(id))
			if picked(ids.stay) or input.pressed.contains(Key.code(Escape)) {
				{ leaving: Staying, choice: NoChoice }
			} else if picked(ids.save) {
				{ leaving: Waiting({ edits: Keep, to }), choice: Save }
			} else if picked(ids.drop) {
				{ leaving: Waiting({ edits: Drop, to }), choice: NoChoice }
			} else {
				{ leaving: Asking({ buttons: pointer.buttons, focus: keys.focus, to }), choice: NoChoice }
			}
		}
		_ => { leaving, choice: NoChoice }
	}

	## The end of the step. `is_writing` is true while a write has no result, also
	## for one that this step sends. `has_failed` is true if this step got the
	## failure of a write or of the restart. `GoesTo` comes once, for the app to
	## open the launcher or the Prefab, or to quit.
	finish : Leaving, { is_writing : Bool, has_failed : Bool, is_unsaved : Bool } -> { leaving : Leaving, way : [Stays, GoesTo(To)] }
	finish = |leaving, { is_writing, has_failed, is_unsaved }| match leaving {
		Waiting(_) | Restarting if has_failed => { leaving: Staying, way: Stays }
		Waiting(_) if is_writing => { leaving, way: Stays }
		# A save can leave out a Group that the file lost. The bar then names it.
		Waiting({ edits: Keep, .. }) if is_unsaved => { leaving: Staying, way: Stays }
		Waiting({ to, .. }) => { leaving: if (to == Launcher) Restarting else Staying, way: GoesTo(to) }
		_ => { leaving, way: Stays }
	}

	## The question over the whole window. `prefab` is the name of the Prefab.
	view : Leaving, { theme : Editor.Theme, prefab : Str } -> List(Ui.Node)
	view = |leaving, { theme, prefab }| match leaving {
		Asking({ buttons, focus, to }) => {
			{ reason, save } = match to {
				Launcher => { reason: "The launcher closes this project.", save: "Save and leave" }
				Desktop => { reason: "The window closes.", save: "Save and close" }
				Prefab(name) => { reason: "${name.drop_prefix("prefab/")} opens in its place.", save: "Save and open" }
			}
			ui = theme.ui
			# The accent marks the one that Enter picks.
			button = |id, label| buttons.tool({ id, label, look: if (focus.is_on(id)) Active else Raised, theme: ui, focus })
			title = Ui.text_in(ui.fonts.text, { str: "Save ${prefab}?", size: Title, color: ui.text })
			body = Ui.text_in(ui.fonts.text, { str: "It has edits that are not in the file. ${reason}", size: Body, color: ui.detail_text })
			card = Panel(
				{ ..Card.panel(ui), background: ui.surface, width: Fixed(width) },
				[
					Text(Ui.fit_text(title, width - ui.pad.card.left - ui.pad.card.right)),
					Text({ ..body, wrap: Words }),
					Panel(
						{ ..Ui.default_panel, gap: 8.0 },
						[
							button(ids.save, save),
							button(ids.drop, "Drop the edits"),
							button(ids.stay, "Stay"),
						],
					),
				],
			)
			[
				Panel(
					{
						..Ui.float_at(LeftTop, { x: 0.0, y: 0.0 }),
						width: Ui.grow,
						height: Ui.grow,
						background: { ..ui.window, a: 0.7 },
						child_align: { x: Center, y: Center },
					},
					[card],
				),
			]
		}
		_ => []
	}

	is_eq : _
}

ids = PanelId.leave

width : F32
width = 400.0

calm : { is_writing : Bool, has_failed : Bool, is_unsaved : Bool }
calm = { is_writing: False, has_failed: False, is_unsaved: False }

press : List(Key) -> Vocabulary.Input
press = |keys| { ..Input.empty, pressed: keys.map(Key.code) }

answer : List(Key) -> { leaving : Leaving, choice : [NoChoice, Save] }
answer = |keys| keys.fold(
	{ leaving: Leaving.ask(Unsaved, Launcher), choice: NoChoice },
	|{ leaving, .. }, key| leaving.update({ input: press([key]), results: QueryResults.empty }),
)

## With nothing unsaved, the Editor goes to the launcher at once, and only once.
expect {
	left = Leaving.ask(NothingUnsaved, Launcher).finish(calm)
	(left.way, left.leaving.finish(calm).way, left.leaving.is_busy()) == (GoesTo(Launcher), Stays, True)
}

## Unsaved edits ask first. Escape and Stay go back to the project.
expect {
	asked = Leaving.ask(Unsaved, Launcher)
	stays = [[Escape], [Tab, Tab, Enter]].map(|keys| answer(keys) == { leaving: Leaving.staying, choice: NoChoice })
	(asked.finish({ ..calm, is_unsaved: True }), stays) == ({ leaving: asked, way: Stays }, [True, True])
}

## Save waits for the write. A failure, or an edit that the save left out, keeps the project open.
expect {
	{ leaving, choice } = answer([Enter])
	waits = leaving.finish({ ..calm, is_writing: True, is_unsaved: True })
	(choice, waits.way, waits.leaving.finish(calm).way, waits.leaving.finish({ ..calm, has_failed: True }), waits.leaving.finish({ ..calm, is_unsaved: True })) == (Save, Stays, GoesTo(Launcher), { leaving: Leaving.staying, way: Stays }, { leaving: Leaving.staying, way: Stays })
}

## Drop leaves with the edits unsaved, and a restart that fails gives the project back.
expect {
	{ leaving, choice } = answer([Tab, Enter])
	left = leaving.finish({ ..calm, is_unsaved: True })
	(choice, left.way, left.leaving.finish({ ..calm, has_failed: True, is_unsaved: True }).leaving) == (NoChoice, GoesTo(Launcher), Leaving.staying)
}

## The way to another Prefab asks the same question with its own words. The Editor then takes input again.
expect {
	inn = Prefab("prefab/inn")
	asked = Leaving.ask(Unsaved, inn)
	words = asked.view({ theme: Editor.dark, prefab: "yard" }).join_map(|node| node.build({ panel: |_, children| children.join(), text: |text| [text.str] }))
	saved = asked.update({ input: press([Enter]), results: QueryResults.empty })
	waits = saved.leaving.finish({ ..calm, is_writing: True, is_unsaved: True })
	(words, saved.choice, waits.way, waits.leaving.finish(calm), Leaving.ask(NothingUnsaved, inn).finish(calm)) == (
		["Save yard?", "It has edits that are not in the file. inn opens in its place.", "Save and open", "Drop the edits", "Stay"],
		Save,
		Stays,
		{ leaving: Leaving.staying, way: GoesTo(inn) },
		{ leaving: Leaving.staying, way: GoesTo(inn) },
	)
}
