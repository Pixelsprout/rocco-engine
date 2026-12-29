import PanelId
import editor.Editor
import pf.Input
import pf.Key
import pf.QueryResults
import pf.Vocabulary exposing [Command]
import ui.Button
import ui.Card
import ui.Focus
import ui.Ui
import ui.Widget

## The way back to the launcher. It asks before it drops unsaved edits, and it
## starts the Editor again only after the host answered each write. A write that
## fails stops it, so the person sees the reason.
Leaving :: [Staying, Asking({ buttons : Button, focus : Focus }), Waiting({ edits : [Keep, Drop] }), Restarting].{

	staying : Leaving
	staying = Staying

	## The person picked the menu item. With no unsaved edits, there is no question.
	ask : [Unsaved, NothingUnsaved] -> Leaving
	ask = |edits| if (edits == Unsaved) Asking({ buttons: Button.idle, focus: Focus.on(ids.save) }) else Waiting({ edits: Keep })

	## True while the rest of the Editor takes no input.
	is_busy : Leaving -> Bool
	is_busy = |leaving| leaving != Staying

	## Reads the answer to the question. `Save` asks the app to save the Prefab
	## in this step.
	update : Leaving, { input : Vocabulary.Input, results : Vocabulary.QueryResults } -> { leaving : Leaving, choice : [NoChoice, Save] }
	update = |leaving, { input, results }| match leaving {
		Asking({ buttons, focus }) => {
			pointer = buttons.update({ input, results })
			keys = focus.update({ input, order: [ids.save, ids.drop, ids.stay] })
			picked = |id| pointer.events.concat(keys.events).contains(Clicked(id))
			if picked(ids.stay) or input.pressed.contains(Key.code(Escape)) {
				{ leaving: Staying, choice: NoChoice }
			} else if picked(ids.save) {
				{ leaving: Waiting({ edits: Keep }), choice: Save }
			} else if picked(ids.drop) {
				{ leaving: Waiting({ edits: Drop }), choice: NoChoice }
			} else {
				{ leaving: Asking({ buttons: pointer.buttons, focus: keys.focus }), choice: NoChoice }
			}
		}
		_ => { leaving, choice: NoChoice }
	}

	## The end of the step. `is_writing` is true while a write has no result, also
	## for one that this step sends. `has_failed` is true if this step got the
	## failure of a write or of the restart.
	finish : Leaving, { is_writing : Bool, has_failed : Bool, is_unsaved : Bool } -> { leaving : Leaving, commands : List(Command) }
	finish = |leaving, { is_writing, has_failed, is_unsaved }| match leaving {
		Waiting(_) | Restarting if has_failed => { leaving: Staying, commands: [] }
		Waiting(_) if is_writing => { leaving, commands: [] }
		# A save can leave out a Group that the file lost. The bar then names it.
		Waiting({ edits: Keep }) if is_unsaved => { leaving: Staying, commands: [] }
		Waiting(_) => { leaving: Restarting, commands: [Restart([])] }
		_ => { leaving, commands: [] }
	}

	## The question over the whole window. `prefab` is the name of the Prefab.
	view : Leaving, { theme : Editor.Theme, prefab : Str } -> List(Ui.Node)
	view = |leaving, { theme, prefab }| match leaving {
		Asking({ buttons, focus }) => {
			ui = theme.ui
			# The accent marks the one that Enter picks.
			button = |id, label| buttons.tool({ id, label, look: if (focus.is_on(id)) Active else Raised, theme: ui, focus })
			title = Ui.text_in(ui.fonts.text, { str: "Save ${prefab}?", size: Title, color: ui.text })
			body = Ui.text_in(ui.fonts.text, { str: "It has edits that are not in the file. The launcher closes this project.", size: Body, color: ui.detail_text })
			card = Panel(
				{ ..Card.panel(ui), background: ui.surface, width: Fixed(width) },
				[
					Text(Ui.fit_text(title, width - ui.pad.card.left - ui.pad.card.right)),
					Text({ ..body, wrap: Words }),
					Panel(
						{ ..Ui.default_panel, gap: 8.0 },
						[
							button(ids.save, "Save and leave"),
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
	{ leaving: Leaving.ask(Unsaved), choice: NoChoice },
	|{ leaving, .. }, key| leaving.update({ input: press([key]), results: QueryResults.empty }),
)

## With nothing unsaved, the Editor restarts at once with no Args, and only once.
expect {
	left = Leaving.ask(NothingUnsaved).finish(calm)
	(left.commands, left.leaving.finish(calm).commands, left.leaving.is_busy()) == ([Restart([])], [], True)
}

## Unsaved edits ask first. Escape and Stay go back to the project.
expect {
	asked = Leaving.ask(Unsaved)
	stays = [[Escape], [Tab, Tab, Enter]].map(|keys| answer(keys) == { leaving: Leaving.staying, choice: NoChoice })
	(asked.finish({ ..calm, is_unsaved: True }), stays) == ({ leaving: asked, commands: [] }, [True, True])
}

## Save waits for the write. A failure, or an edit that the save left out, keeps the project open.
expect {
	{ leaving, choice } = answer([Enter])
	waits = leaving.finish({ ..calm, is_writing: True, is_unsaved: True })
	(choice, waits.commands, waits.leaving.finish(calm).commands, waits.leaving.finish({ ..calm, has_failed: True }), waits.leaving.finish({ ..calm, is_unsaved: True })) == (Save, [], [Restart([])], { leaving: Leaving.staying, commands: [] }, { leaving: Leaving.staying, commands: [] })
}

## Drop leaves with the edits unsaved, and a restart that fails gives the project back.
expect {
	{ leaving, choice } = answer([Tab, Enter])
	left = leaving.finish({ ..calm, is_unsaved: True })
	(choice, left.commands, left.leaving.finish({ ..calm, has_failed: True, is_unsaved: True }).leaving) == (NoChoice, [Restart([])], Leaving.staying)
}
