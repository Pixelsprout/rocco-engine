import pf.Path
import lib.Driver
import lib.JsonValue
import Village

## A person at the Editor: the pointer, the keys and the texts that show.
Hands := [].{

	At : { x : F64, y : F64 }

	## One step: the pointer with its buttons, and the keys that are down.
	Hand : { at : At, held : List(Str), tap : List(Str), wheel : F64, keys : List(Str) }

	## The Scene pane of a 1440 by 900 window goes from (304, 64) to (1420, 624).
	middle : At
	middle = { x: 862, y: 344 }

	## A program to start, with its arguments.
	App : { program : [Editor, Game], arguments : List(Str), env : List({ name : Str, value : Str }) }

	## The Editor with one Prefab of a project folder.
	editor : Path, Str -> App
	editor = |project, prefab| { program: Editor, arguments: [project.display(), "prefab/${prefab}"], env: [] }

	## Runs one program for one part of the check.
	run! : { log : Path, launch : App, drive! : Village.Game => Try(a, _) } => Try(a, _)
	run! = |{ log, launch: { program, arguments, env }, drive!: part! }| {
		launch : Village.Launch
		launch = {
			program,
			arguments,
			log,
			exit_after_frames: 20_000,
			env: env.append({ name: "ROCCO_STORE", value: "${log.display()}.store" }),
			run_prefix: Village.env_words!("RUN_PREFIX"),
		}
		game = Village.launch!(launch)?
		answer = match part!(game) {
			Ok(value) => {
				Village.quit!(game)?
				value
			}
			Err(problem) => {
				game.child.kill!() ?? {}
				return Err(problem)
			}
		}
		problems = Village.log_problems(log.read_utf8!()?)
		Village.require(problems.is_empty(), "${log.display()} has problems: ${Str.join_with(problems.take_first(5), "; ")}")?
		Ok(answer)
	}

	## One of the two is the shortcut of this system, and the other does nothing.
	undo! : Village.Game => Try({}, _)
	undo! = |game| {
		Village.step!(game, { held: ["LeftControl"], tap: ["Z"] })?
		Village.step!(game, { held: ["LeftSuper"], tap: ["Z"] })?
		Village.step!(game, {})
	}

	## Fails if the Editor sent the host a Change for a node that the file does not have.
	## After a save that failed, one such line is right.
	knows_each_path! : Path => Try({}, _)
	knows_each_path! = |log| {
		wrong = log.read_utf8!()?.split_on("\n").keep_if(|line| line.contains("a Change names a Path"))
		Village.require(wrong.is_empty(), "${log.display()} must have no such line: ${Str.join_with(wrong.take_first(3), "; ")}")
	}

	## Waits until the menu bar says "Saved".
	wait_saved! : Village.Game, U64 => Try({}, _)
	wait_saved! = |game, left| {
		texts = texts!(game)?
		if texts.contains("Saved") {
			Ok({})
		} else if left == 0 {
			Err(CheckFailed("The Editor did not save: ${Str.join_with(texts, " | ")}"))
		} else {
			Village.step!(game, {})?
			wait_saved!(game, left - 1)
		}
	}

	## The ids in the Properties card, which has one for the selected node.
	selected : List(Str) -> List(Str)
	selected = |texts| texts.keep_if(|text| text.starts_with("[0x"))

	## The pointer in the middle of the Scene pane, with nothing down.
	rest : Hand
	rest = { at: middle, held: [], tap: [], wheel: 0, keys: [] }

	## Sends one step.
	move! : Village.Game, Hand => Try({}, _)
	move! = |game, { at, held, tap, wheel, keys }| {
		names = |list| JsonValue.Array(list.map(|name| JsonValue.String(name)))
		pointer = JsonValue.Object([
			{ key: "x", value: JsonValue.Float(at.x) },
			{ key: "y", value: JsonValue.Float(at.y) },
			{ key: "held", value: names(held) },
			{ key: "tap", value: names(tap) },
			{ key: "wheel", value: JsonValue.Array([JsonValue.Float(0), JsonValue.Float(wheel)]) },
		])
		Village.step!(game, { held: keys, pointer: Pointer(pointer) })
	}

	## A game sees the Panels under the pointer one step after it moves there.
	click! : Village.Game, At => Try({}, _)
	click! = |game, at| {
		move!(game, { ..rest, at })?
		move!(game, { ..rest, at, tap: ["Left"] })?
		move!(game, { ..rest, at })
	}

	## Taps a key.
	press! : Village.Game, Str => Try({}, _)
	press! = |game, key| {
		move!(game, rest)?
		move!(game, { ..rest, keys: [key] })?
		move!(game, rest)
	}

	## Waits until the Tree has the Prefab.
	wait_open! : Village.Game, { prefab : Str, left : U64 } => Try({}, _)
	wait_open! = |game, { prefab, left }| {
		texts = texts!(game)?
		if texts.contains("PREFAB/${prefab.with_ascii_uppercased()}") {
			Village.step!(game, { count: 2 })
		} else if left == 0 {
			Err(CheckFailed("The Editor did not open ${prefab}: ${Str.join_with(texts.take_first(20), " | ")}"))
		} else {
			Village.step!(game, { count: 2 })?
			wait_open!(game, { prefab, left: left - 1 })
		}
	}

	## Each text on the screen, in order.
	texts! : Village.Game => Try(List(Str), _)
	texts! = |game| Ok(strings(Village.scene!(game)?.get("ui")?))

	tree_filter : At
	tree_filter = { x: 100, y: 155 }

	## A row of the Tree, from the top.
	row : F64 -> At
	row = |index| { x: 100, y: 188 + index * 36 }

	## The first +0.5 of the Properties card with the Move mode.
	plus_x : At
	plus_x = { x: 1183, y: 228 }

	## Selects the first node with this name in the Tree.
	find_node! : Village.Game, Str => Try({}, _)
	find_node! = |game, name| {
		type_in!(game, { field: tree_filter, text: name })?
		click!(game, row(0))?
		move!(game, rest)
	}

	## Puts a text in a field in place of the old one.
	type_in! : Village.Game, { field : At, text : Str } => Try({}, _)
	type_in! = |game, { field, text: typed }| {
		click!(game, field)?
		with_command!(game, "A")?
		Village.step!(game, { text: typed })?
		Village.step!(game, {})
	}

	## Saves and waits for the file.
	save! : Village.Game => Try({}, _)
	save! = |game| {
		Village.step!(game, { held: ["LeftSuper"], tap: ["S"] })?
		wait_saved!(game, 200)
	}

	## Fails if this text does not show now.
	shows! : Village.Game, Str => Try({}, _)
	shows! = |game, text| Village.require(texts!(game)?.contains(text), "The Editor must show \"${text}\"")

	## Fails if an edit is left.
	is_as_in_file! : Village.Game, Str => Try({}, _)
	is_as_in_file! = |game, what| Village.require(!texts!(game)?.contains("Unsaved"), "The Editor must have no edit after ${what}")

	## Waits until this text shows.
	wait_text! : Village.Game, { text : Str, left : U64 } => Try({}, _)
	wait_text! = |game, { text, left }| if texts!(game)?.contains(text) {
		Ok({})
	} else if left == 0 {
		shows!(game, text)
	} else {
		Village.step!(game, {})?
		wait_text!(game, { text, left: left - 1 })
	}

	## The ids of the top level of a Prefab file.
	ids_of : Str -> Try(List(JsonValue), _)
	ids_of = |text| Ok((JsonValue.parse(text)?.get("nodes")?).items()?.keep_oks(|node| node.get("id")))

	## The lines between the first and the last lines that two files share.
	changed : { before : Str, after : Str } -> { gone : List(Str), new : List(Str) }
	changed = |{ before, after }| {
		(old, new) = (before.split_on("\n"), after.split_on("\n"))
		same = |a, b| a.map2(b, |x, y| x == y).find_first_index(|is_same| !is_same) ?? a.len().min(b.len())
		head = same(old, new)
		(old_rest, new_rest) = (old.drop_first(head), new.drop_first(head))
		tail = same(old_rest.rev(), new_rest.rev())
		{ gone: old_rest.drop_last(tail), new: new_rest.drop_last(tail) }
	}
}

# One of the two is the shortcut of this system.
with_command! : Village.Game, Str => Try({}, _)
with_command! = |game, key| {
	Village.step!(game, { held: ["LeftControl"], tap: [key] })?
	Village.step!(game, { held: ["LeftSuper"], tap: [key] })
}

strings : JsonValue -> List(Str)
strings = |value| match value {
	JsonValue.String(text) => [text]
	JsonValue.Array(items) => items.join_map(strings)
	JsonValue.Object(members) => members.join_map(|member| strings(member.value))
	_ => []
}

## The changed lines are the ones between the equal lines at the start and at the end.
expect Hands.changed({ before: "a\nb\nc", after: "a\nx\ny\nc" }) == { gone: ["b"], new: ["x", "y"] }

## A line that was only added has no old one.
expect Hands.changed({ before: "a\nc", after: "a\nb\nc" }) == { gone: [], new: ["b"] }
