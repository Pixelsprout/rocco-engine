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
}

strings : JsonValue -> List(Str)
strings = |value| match value {
	JsonValue.String(text) => [text]
	JsonValue.Array(items) => items.join_map(strings)
	JsonValue.Object(members) => members.join_map(|member| strings(member.value))
	_ => []
}
