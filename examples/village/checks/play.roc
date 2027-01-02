app [main!] {
	io: "../../../scripts/io/main.roc",
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stdout
import pf.Tcp
import io.BridgeIo
import lib.Driver
import lib.JsonValue
import village.Hands
import village.Village

usage =
	\\usage: roc examples/village/checks/play.roc
	\\
	\\Plays a copy of the village from the Editor, pauses it, steps it and stops it.
	\\Then it moves HouseA and plays again with no save of its own. The game must
	\\have the house at its new place.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc editor`. The copy is build/village-play, and the
	\\village stays as it is. The check takes about a minute.

# The same depth as examples/village, since main.roc names ../../platform.
project = "build/village-play"

# The id of the Play button in editor/app/PanelId.roc. A button that is off has none.
play_button = 110

# The first build of the copy takes the longest.
limit : Duration
limit = Duration.seconds(60)

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args))

check! : List(OsStr) => Try({}, _)
check! = |args| {
	Village.require(args.is_empty(), usage)?
	copy = copy_village!()?
	file = copy.join("assets").join("prefabs").join("village.json")
	tools = Env.cwd!()?.join(project).join("tools.exe")
	Cmd.new("roc").args(["build", "--opt=dev", OsStr.from_str("--output=${tools.display()}"), "scripts/tools.roc"]).call!()?

	port = (BridgeIo.checks.free_port!)()?
	log = copy.join("editor.log")
	child =
		Cmd.new(tools.to_os_str())
			.args(["runner", OsStr.from_str(project), "prefab/village"])
			.env("ROCCO_BRIDGE", OsStr.from_str(port.to_str()))
			.env("ROCCO_STORE", copy.join("store").to_os_str())
			.stdout(File(log, Truncate, {}))
			.stderr(MergeWithStdout)
			.spawn!()?
	editor : Village.Game
	editor = { child, bridge: Driver.connect!(BridgeIo.io, { port, wait_millis: 60_000 })? }
	played = play!(editor, file)
	_quit = Driver.send!(editor.bridge, Quit)
	played?
	Village.require(child.wait!()?.status == Exited(0), "The Runner must end with the Editor")?
	wait_gone!("The game must end with the Editor")?
	Stdout.line!("play: the Editor plays a copy of the village, pauses it, steps it by one and stops it. A house that moved in the Editor is at its new place in the next Play, with no save between them")?
	Ok({})
}

play! : Village.Game, Path => Try({}, _)
play! = |editor, file| {
	_hello = Driver.send!(editor.bridge, Hello({}))?
	Hands.wait_open!(editor, { prefab: "village", left: 400 })?
	wait_play_button!(editor)?

	press!(editor, [])?
	_running = wait_shown!(editor, "Running")?
	first = house_in_game!()?
	press!(editor, ["LeftShift"])?
	paused = U64.from_str(wait_shown!(editor, "Paused, step ")?.drop_prefix("Paused, step "))?
	Sleep.millis!(300)?
	press!(editor, ["LeftAlt"])?
	_stepped = wait_shown!(editor, "Paused, step ${(paused + 1).to_str()}")?
	press!(editor, [])?
	wait_play_button!(editor)?
	wait_gone!("Stop must end the game")?

	before = file.read_utf8!()?
	Hands.find_node!(editor, "HouseA")?
	Hands.press!(editor, "W")?
	Hands.click!(editor, Hands.plus_x)?
	_unsaved = wait_shown!(editor, "Unsaved")?
	Village.require(file.read_utf8!()? == before, "The edit must not be in the file before Play")?
	press!(editor, [])?
	_again = wait_shown!(editor, "Running")?
	moved = house_in_game!()?
	Village.require((moved.x - first.x - 0.5).abs() < 0.0001 and moved.z == first.z, "HouseA must move by 0.5 in the game: it was at ${Str.inspect(first)} and is at ${Str.inspect(moved)}")
}

# A new copy. The mesh, image and sky folders are links, since they take 700 MB. The
# build writes the shader folder, so the copy has its own.
copy_village! : () => Try(Path, _)
copy_village! = || {
	village = Path.absolute!(Path.utf8("examples/village"))?
	copy = Path.utf8(project)
	if copy.exists!()? {
		copy.delete_all!()?
	}
	copy.create_all!()?
	target = Path.absolute!(copy)?
	for entry in village.list!()? {
		name = entry.filename()?.display()
		if entry.is_file!()? and !name.ends_with(".bin") {
			entry.copy!(target.join(name))?
		}
	}
	village.join("shaders").copy_dir!(target.join("shaders"))?
	target.join("assets").create_all!()?
	for entry in village.join("assets").list!()? {
		name = entry.filename()?.display()
		to = target.join("assets").join(name)
		if !entry.is_dir!()? {
			entry.copy!(to)?
		} else if name == "prefabs" or name == "shaders" {
			entry.copy_dir!(to)?
		} else {
			entry.symlink!(to, Directory)?
		}
	}
	Ok(target)
}

# Where HouseA is in the game that plays. The Runner drives the game, so this only
# looks, as an Observer.
house_in_game! : () => Try(Village.Vec, _)
house_in_game! = || {
	pid = match game_pids!()? {
		[one] => one
		pids => return Err(CheckFailed("One game must run, not ${pids.len().to_str()}"))
	}
	found = Cmd.new("lsof").args(["-nP", "-a", "-p", OsStr.from_str(pid), "-iTCP", "-sTCP:LISTEN", "-Fn"]).run!()?.stdout_utf8_lossy()
	port = U16.from_str(found.split_on("\n").keep_oks(|line| line.split_last("127.0.0.1:")).first()?.after)?
	game = (BridgeIo.io.connect!)(port)?
	_hello = ask!(game, "{\"op\":\"hello\",\"role\":\"observer\"}")?
	started = Monotonic.now!()
	while started.elapsed!() < limit {
		match house_in(ask!(game, "{\"op\":\"scene\"}")?.get("scene")?) {
			Ok(pos) => {
				return Ok(pos)
			}
			Err(_) => Sleep.millis!(200)?
		}
	}
	Err(CheckFailed("The game did not show HouseA"))
}

ask! : Tcp.Connection, Str => Try(JsonValue, _)
ask! = |game, request| {
	game.write_utf8!("${request}\n")?
	# The scene of the village is longer than a line that Tcp reads.
	JsonValue.parse((BridgeIo.io.read_line!)(game)?)
}

house_in : JsonValue -> Try(Village.Vec, _)
house_in = |scene| {
	children = (Village.group(scene, Village.houses.a)?.get("children")?).items()?
	placed = children.keep_oks(|node| node.get("Prefab")).first()?
	Village.vec_at(placed.get("pose")?, "pos")
}

# The games of the copy. A zombie is gone.
game_pids! : () => Try(List(Str), _)
game_pids! = || {
	lines = Cmd.new("ps").args(["-A", "-o", "pid=,stat=,args="]).run!()?.stdout_utf8_lossy().split_on("\n")
	Ok(
		lines.map(|line| line.split_on(" ").drop_if(Str.is_empty)).keep_oks(
			|words| match words {
				[pid, stat, program, ..] if program.contains("/${project}/village-play") and !stat.starts_with("Z") => Ok(pid)
				_ => Err(OtherProgram)
			},
		),
	)
}

wait_gone! : Str => Try({}, _)
wait_gone! = |message| {
	started = Monotonic.now!()
	while !game_pids!()?.is_empty() {
		Village.require(started.elapsed!() < Duration.seconds(10), message)?
		Sleep.millis!(100)?
	}
	Ok({})
}

# Steps the Editor until one of its texts has this text, and gives that text.
wait_shown! : Village.Game, Str => Try(Str, _)
wait_shown! = |editor, wanted| {
	started = Monotonic.now!()
	while Bool.True {
		Village.step!(editor, {})?
		texts = Hands.texts!(editor)?
		match texts.find_first(|text| text.contains(wanted)) {
			Ok(text) => {
				return Ok(text)
			}
			Err(NotFound) => {}
		}
		has_failed = texts.any(|text| text == "Build failed" or text.starts_with("Crashed"))
		Village.require(!has_failed and started.elapsed!() < limit, "The Editor must show \"${wanted}\". The last texts are: ${Str.join_with(texts.take_last(20), " | ")}")?
		Sleep.millis!(50)?
	}
}

# Waits until the button plays and not stops.
wait_play_button! : Village.Game => Try({}, _)
wait_play_button! = |editor| {
	started = Monotonic.now!()
	while !has_id(Village.scene!(editor)?.get("ui")?, play_button) or !Hands.texts!(editor)?.contains("Play") {
		Village.require(started.elapsed!() < limit, "The Play button must come on")?
		Village.step!(editor, {})?
		Sleep.millis!(50)?
	}
	Ok({})
}

has_id : JsonValue, I64 -> Bool
has_id = |value, id| match value {
	Array(items) => items.any(|item| has_id(item, id))
	Object(members) => members.any(|member| (member.key == "id" and member.value == Int(id)) or has_id(member.value, id))
	_ => False
}

# Ctrl, these keys and P. The Editor takes Ctrl on macOS too.
press! : Village.Game, List(Str) => Try({}, _)
press! = |editor, keys| {
	Village.step!(editor, { held: ["LeftControl"].concat(keys), tap: ["P"] })?
	Village.step!(editor, {})
}
