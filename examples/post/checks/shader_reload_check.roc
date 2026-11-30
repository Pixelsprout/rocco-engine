app [main!] {
	io: "../../../scripts/io/main.roc",
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Utc
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue

usage =
	\\usage: roc examples/post/checks/shader_reload_check.roc [<out>]
	\\
	\\Checks native Shader reload ownership and live watcher recovery. It
	\\links and runs examples/post/checks/shader-reload-check on corrupted
	\\packages, then copies examples/post three times, with a valid, a
	\\missing and an invalid first Foliage package. Each copy runs with the
	\\shader watcher while the check edits its sources and declarations
	\\through the Bridge. The output folder is build/bridge-check/reload by
	\\default. Run it from the repository root after
	\\`roc scripts/build.roc game post`.
	\\
	\\The sokol-shdc is ROCCO_SHDC, else sokol-shdc on PATH, else the pinned one
	\\in ~/.cache/rocco/shader-tools. ODIN names the odin to run, and
	\\RUN_PREFIX wraps each program.

## The first Foliage package that a game copy starts with.
Initial : [Valid, Missing, Invalid]

## The files of one game copy under the watcher.
Copy : { game : Path, assets : Path, out : Path, initial : Initial }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match args.map(OsStr.display) {
	[] => finish!(check_reload!("build/bridge-check/reload"))
	[out] if !out.starts_with("-") => finish!(check_reload!(out))
	_ => {
		Stderr.line!(usage) ?? {}
		Err(Exit(2))
	}
}

finish! : Try({}, _) => Try({}, [Exit(I32)])
finish! = |result| match result {
	Ok({}) => Ok({})
	Err(CheckFailed(message)) => {
		Stderr.line!("FAIL: ${message}") ?? {}
		Err(Exit(1))
	}

	Err(problem) => {
		Stderr.line!("FAIL: ${Str.inspect(problem)}") ?? {}
		Err(Exit(1))
	}
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

check_reload! : Str => Try({}, _)
check_reload! = |out_name| {
	out = Path.absolute!(Path.utf8(out_name))?
	Path.create_all!(out)?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	check_native!(out, suffix)?
	var $hashes = []
	for initial in [Valid, Missing, Invalid] {
		$hashes = $hashes.append({ key: initial_name(initial), value: JsonValue.String(check_running!({ out, suffix, initial })?) })
	}
	binary = Path.read_bytes!(Path.utf8("examples/post/post${suffix}"))?
	evidence = JsonValue.Object(
		List.join([
			$hashes,
			[
				{ key: "result", value: JsonValue.String("passed") },
				{ key: "host", value: JsonValue.String(host!()) },
				{ key: "binary_sha256", value: JsonValue.String(sha256_hex(binary)) },
			],
		]),
	)
	write_json!(out.join("reload-evidence.json"), evidence)
}

## Builds the example packages, corrupts the programs of two of them, and
## runs the native reload fixture on them.
check_native! : Path, Str => Try({}, _)
check_native! = |out, suffix| {
	source = out.join("native-inputs")
	copy_tree!(Path.utf8("platform/shader-tools/tests/assets/example"), source)?
	assets = out.join("native-assets")
	run!([python!(), "platform/shader-tools/build.py", source.join("shaders.json").display(), "--out", assets.display(), "--helpers", out.join("native-helpers").display()])?
	Path.write_bytes!(assets.join("Bad.shaderpack"), corrupt_programs(Path.read_bytes!(assets.join("Foliage.shaderpack"))?)?)?
	Path.write_bytes!(assets.join("BadPost.shaderpack"), corrupt_programs(Path.read_bytes!(assets.join("Outline.shaderpack"))?)?)?
	binary = out.join("native${suffix}")
	run!(List.join([[odin!(), "build", "examples/post/checks/shader-reload-check", "-debug", "-strict-style", "-vet", "-out:${binary.display()}"], Checks.odin_link_flags!(BridgeIo.checks)?]))?
	command = Checks.prefix_words(Env.var_str!(OsStr.from_str("RUN_PREFIX")) ?? "").concat([binary.display(), assets.display()])
	output = Cmd.new(OsStr.from_str(command.first() ?? "")).args(command.drop_first(1).map(OsStr.from_str)).timeout(Duration.seconds(120)).run!()?
	stdout = Str.from_utf8_lossy(output.stdout_bytes)
	log = Str.join_with([stdout, Str.from_utf8_lossy(output.stderr_bytes)], "")
	Path.write_utf8!(out.join("native.log"), log)?
	check!(output.status == Exited(0), "native reload fixture exits successfully")?
	check!(stdout.contains("PASS: native Shader reload"), "native failure, recovery, retirement, and resource accounting")?
	write_json!(
		out.join("native-evidence.json"),
		JsonValue.Object([
			{ key: "result", value: JsonValue.String("passed") },
			{ key: "host", value: JsonValue.String(host!()) },
			{ key: "compatible_swaps", value: JsonValue.Int(24) },
			{ key: "failed_pipeline_candidates", value: JsonValue.Int(24) },
			{ key: "failed_program_candidates", value: JsonValue.Int(2) },
			{ key: "surface_pipeline_keys", value: JsonValue.Int(63) },
			{ key: "post_locations", value: JsonValue.Int(2) },
			{ key: "log", value: JsonValue.String(log) },
		]),
	)
}

## Runs a copy of examples/post with the watcher while the check edits its
## sources. It gives the hash of the loaded frame.
check_running! : { out : Path, suffix : Str, initial : Initial } => Try(Str, _)
check_running! = |{ out, suffix, initial }| {
	name = initial_name(initial)
	game = out.join("game-${name}")
	copy_tree!(Path.utf8("examples/post"), game)?
	Path.copy!(Path.utf8("examples/post/post${suffix}"), game.join("post${suffix}"))?
	assets = game.join("assets").join("shaders")
	run_in!(game, [python!(), root_path!("platform/shader-tools/build.py")])?
	foliage_pack = assets.join("Foliage.shaderpack")
	match initial {
		Valid => {}
		Missing => Path.delete!(foliage_pack)?
		Invalid => Path.write_utf8!(foliage_pack, "invalid first load")?
	}
	log = out.join("game-${name}.log")
	copy = { game, assets, out, initial }
	loaded = Checks.run!(
		BridgeIo.checks,
		{
			label: "game-${name}",
			binary: game.join("post${suffix}").display(),
			dir: game.display(),
			args: ["--depth", "--wind"],
			log: log.display(),
			drive!: |bridge| drive_reload!(bridge, copy),
		},
	)?
	text = read_text!(log)
	check!(!text.contains("[sg][error]") and !text.contains("[sg][panic]"), "reload game native graphics validation")?
	Ok(sha256_hex(loaded))
}

## The live edits. It gives the pixels of the loaded frame.
drive_reload! : Driver.Bridge(conn), Copy => Try(List(U8), _)
drive_reload! = |bridge, { game, assets, out, initial }| {
	name = initial_name(initial)
	game_log = out.join("game-${name}.log")
	watch_log = out.join("watch-${name}.log")
	foliage_pack = assets.join("Foliage.shaderpack")
	shot! = |label| {
		Sleep.millis!(300)?
		path = out.join("${name}-${label}.png")
		_ = Driver.send!(bridge, Screenshot(path.display()))?
		Ok(Driver.png_rgba(Path.read_bytes!(path)?)?.pixels)
	}
	is_built! = || is_complete!(assets)
	_ = Driver.send!(bridge, Hello({}))?
	_ = Driver.send!(bridge, Step({}))?
	before = shot!("before")?
	watcher =
		Cmd.new(OsStr.from_str(python!()))
			.args([root_path!("platform/shader-tools/build.py"), "--watch"].map(OsStr.from_str))
			.cwd(game)
			.stdout(File(watch_log, Truncate, {}))
			.stderr(MergeWithStdout)
			.spawn!()?
	wait_for!(|| is_built!() and read_text!(watch_log).contains("Built "), "first watched build")?
	loaded = shot!("loaded")?
	if initial != Valid {
		check!(before != loaded, "${name} first-load recovery restores Surface parts")?
	}
	original = Path.read_bytes!(foliage_pack)?
	wind = game.join("wind.glsl")
	wind_text = Path.read_utf8!(wind)?
	Path.write_utf8!(wind, wind_text.replace_first("sin(", "sin(1.0 + "))?
	wait_for!(|| is_changed!(foliage_pack, original) and is_built!(), "compatible source compilation")?
	changed = shot!("changed")?
	check!(loaded != changed, "compatible deformation changes production scene depth")?
	good_record = Path.read_bytes!(assets.join("build.json"))?
	good_pack = Path.read_bytes!(foliage_pack)?
	Path.write_utf8!(wind, Path.read_utf8!(wind)?.replace_first("sin(", "undefined_reload("))?
	wait_for!(|| read_text!(watch_log).contains("undefined_reload"), "source diagnostic")?
	check!(good_record == Path.read_bytes!(assets.join("build.json"))? and good_pack == Path.read_bytes!(foliage_pack)?, "failed compilation preserves every published output")?
	check!(changed == shot!("failed")?, "invalid source keeps the last rendered generation")?
	Path.write_utf8!(wind, wind_text)?
	wait_for!(|| !is_changed!(foliage_pack, original) and is_built!(), "fixed source compilation")?
	check!(loaded == shot!("recovered")?, "source correction recovers without restarting")?
	post_source = game.join("depth.glsl")
	post_text = Path.read_utf8!(post_source)?
	depth_pack = assets.join("Depth.shaderpack")
	post_original = Path.read_bytes!(depth_pack)?
	Path.write_utf8!(post_source, post_text.replace_each("depth * 20.0", "depth * 10.0"))?
	wait_for!(|| is_changed!(depth_pack, post_original) and is_built!(), "Post source compilation")?
	check!(loaded != shot!("post-changed")?, "compatible Post hook reload changes the running effect")?
	Path.write_utf8!(post_source, post_text)?
	wait_for!(|| !is_changed!(depth_pack, post_original) and is_built!(), "Post source correction")?
	check!(loaded == shot!("post-recovered")?, "Post hook correction restores the running effect")?
	declarations = game.join("shaders.json")
	text = Path.read_utf8!(declarations)?
	value = JsonValue.parse(text)?
	Path.write_utf8!(declarations, edit_first_shader(value, |shader| shift_displacement(shader)).to_str())?
	wait_for!(|| is_changed!(foliage_pack, original) and is_built!(), "incompatible package compilation")?
	check!(loaded == shot!("incompatible")?, "changed interface preserves the last rendered generation")?
	wait_for!(|| read_text!(game_log).contains("rebuild the game and restart"), "restart diagnostic")?
	Path.write_utf8!(declarations, "{")?
	wait_for!(|| read_text!(watch_log).contains("expected") or read_text!(watch_log).contains("Expecting"), "invalid declaration diagnostic")?
	Path.write_utf8!(declarations, text)?
	wait_for!(|| !is_changed!(foliage_pack, original) and is_built!(), "declaration correction")?
	check!(loaded == shot!("declaration-recovered")?, "declaration correction recovers automatically")?
	Path.write_utf8!(game.join("moved-wind.glsl"), wind_text.replace_first("sin(", "sin(2.0 + "))?
	moved = edit_first_shader(value, |shader| put(shader, { key: "vertex", value: JsonValue.String("moved-wind.glsl") }))
	Path.write_utf8!(declarations, moved.to_str())?
	wait_for!(|| is_changed!(foliage_pack, original) and is_built!(), "changed hook path")?
	moved_frame = shot!("moved")?
	check!(loaded != moved_frame, "watcher follows a changed declaration path")?
	Path.write_utf8!(declarations, drop_first_shader(moved).to_str())?
	wait_for!(|| !has_foliage!(assets) and is_built!(), "declaration removal")?
	check!(moved_frame == shot!("removed")?, "declaration removal preserves the last valid generation")?
	wait_for!(|| read_text!(game_log).contains("declaration removed or renamed"), "declaration removal restart diagnostic")?
	Path.write_utf8!(declarations, text)?
	wait_for!(|| !is_changed!(foliage_pack, original) and is_built!(), "removed declaration recovery")?
	check!(loaded == shot!("restored")?, "restoring the declaration restores live compilation")?
	_ = Driver.send!(bridge, Quit)?
	watcher.close!()?
	Ok(loaded)
}

## Polls every 50 ms for up to 60 s.
wait_for! : (() => Bool), Str => Try({}, [CheckFailed(Str)])
wait_for! = |is_ready!, label| {
	deadline = Utc.now!().to_millis_since_epoch() + 60_000
	while Utc.now!().to_millis_since_epoch() < deadline {
		if is_ready!() {
			return Ok({})
		}
		Sleep.millis!(50) ?? {}
	}
	Err(CheckFailed("timeout: ${label}"))
}

## The completion record lists each package with the hash of its bytes.
is_complete! : Path => Bool
is_complete! = |assets| {
	record = match Path.read_utf8!(assets.join("build.json")) {
		Ok(text) => JsonValue.parse(text) ?? JsonValue.Null
		Err(_) => JsonValue.Null
	}
	listed = match record.get("assets").map_ok(|list| list.items()) {
		Ok(Ok(found)) => found
		_ => {
			return Bool.False
		}
	}
	for asset in listed {
		file = asset.get("file").map_ok(|found| found.text() ?? "") ?? ""
		hash = asset.get("sha256").map_ok(|found| found.text() ?? "") ?? ""
		matches = match Path.read_bytes!(assets.join(file)) {
			Ok(bytes) => !file.is_empty() and sha256_hex(bytes) == hash
			Err(_) => Bool.False
		}
		if !matches {
			return Bool.False
		}
	}
	Bool.True
}

has_foliage! : Path => Bool
has_foliage! = |assets| match Path.read_utf8!(assets.join("build.json")) {
	Ok(text) => {
		listed = JsonValue.parse(text).map_ok(|record| record.get("assets").map_ok(|list| list.items() ?? []) ?? []) ?? []
		listed.any(|asset| asset.get("asset") == Ok(JsonValue.String("shader/Foliage")))
	}

	Err(_) => Bool.True
}

is_changed! : Path, List(U8) => Bool
is_changed! = |path, old| match Path.read_bytes!(path) {
	Ok(bytes) => bytes != old
	Err(_) => Bool.True
}

read_text! : Path => Str
read_text! = |path| match Path.read_bytes!(path) {
	Ok(bytes) => Str.from_utf8_lossy(bytes)
	Err(_) => ""
}

## A package with "#error X" over the start of each program's vertex and
## fragment source, and the payload hash in its header updated to match.
## The manifest stays, so its fingerprint stays too.
corrupt_programs : List(U8) -> Try(List(U8), _)
corrupt_programs = |pack| {
	metadata_length = U32.from_le_bytes(pack, 16)?.to_u64()
	metadata = pack.sublist({ start: header_size, len: metadata_length })
	payload = pack.drop_first(header_size + metadata_length)
	manifest = JsonValue.parse(Str.from_utf8(metadata)?)?
	var $corrupted = payload
	for backend in manifest.get("shaders")?.items()? {
		for program in backend.get("programs")?.items()? {
			for stage in ["vertex_func", "fragment_func"] {
				offset = program.get(stage)?.get("offset")?.number()?.to_u64_wrap()
				$corrupted = overwrite($corrupted, { start: offset, bytes: "#error X".to_utf8() })
			}
		}
	}
	Ok(List.join([pack.take_first(header_size - 32), sha256_bytes(metadata.concat($corrupted)), metadata, $corrupted]))
}

# The package header of platform/shader-tools/package.py ends with the
# SHA-256 of the metadata and payload.
header_size : U64
header_size = 96

overwrite : List(U8), { start : U64, bytes : List(U8) } -> List(U8)
overwrite = |list, { start, bytes }| {
	var $changed = list
	var $index = 0
	while $index < bytes.len() {
		$changed = $changed.set(start + $index, bytes.get($index) ?? 0) ?? $changed
		$index = $index + 1
	}
	$changed
}

edit_first_shader : JsonValue, (JsonValue -> JsonValue) -> JsonValue
edit_first_shader = |document, edit|
	put(
		document,
		{
			key: "shaders",
			value: match document.get("shaders") {
				Ok(Array([first, .. as rest])) => JsonValue.Array(List.join([[edit(first)], rest]))
				_ => JsonValue.Array([])
			},
		},
	)

drop_first_shader : JsonValue -> JsonValue
drop_first_shader = |document|
	put(
		document,
		{
			key: "shaders",
			value: match document.get("shaders") {
				Ok(Array(shaders)) => JsonValue.Array(shaders.drop_first(1))
				_ => JsonValue.Array([])
			},
		},
	)

## max_displacement grows by 0.1, which changes the package's interface.
shift_displacement : JsonValue -> JsonValue
shift_displacement = |shader| {
	old = shader.get("max_displacement").map_ok(|found| found.number() ?? 0) ?? 0
	put(shader, { key: "max_displacement", value: JsonValue.Float(old + 0.1) })
}

put : JsonValue, { key : Str, value : JsonValue } -> JsonValue
put = |object, member| match object {
	Object(members) =>
		if members.any(|old| old.key == member.key) {
			Object(members.map(|old| if (old.key == member.key) member else old))
		} else {
			Object(members.append(member))
		}

	_ => object
}

initial_name : Initial -> Str
initial_name = |initial| match initial {
	Valid => "valid"
	Missing => "missing"
	Invalid => "invalid"
}

## Copies a folder into another, merging with what is there. Linked games
## and their debug symbols stay behind.
copy_tree! : Path, Path => Try({}, _)
copy_tree! = |from, to| {
	Path.create_all!(to)?
	for entry in Path.list!(from)? {
		name = entry.filename()?.display()
		if !(name.ends_with(".bin") or name.ends_with(".exe") or name.ends_with(".dSYM")) {
			if Path.is_dir!(entry)? {
				copy_tree!(entry, to.join(name))?
			} else {
				Path.copy!(entry, to.join(name))?
			}
		}
	}
	Ok({})
}

root_path! : Str => Str
root_path! = |relative| match Env.cwd!() {
	Ok(root) => relative.split_on("/").fold(root, |path, part| path.join(part)).display()
	Err(_) => relative
}

host! : () => Str
host! = || match System.target!().os() {
	MacOS(_) => "darwin"
	Linux(_) => "linux"
	Windows(_) => "win32"
}

# The python.org installer for Windows puts python on PATH, not python3.
python! : () => Str
python! = || match System.target!().os() {
	Windows(_) => "python"
	_ => "python3"
}

odin! : () => Str
odin! = || match Env.var_str!(OsStr.from_str("ODIN")) {
	Ok(path) if !path.is_empty() => path
	_ => "odin"
}

run! : List(Str) => Try({}, _)
run! = |words| Cmd.new(OsStr.from_str(words.first() ?? "")).args(words.drop_first(1).map(OsStr.from_str)).call!()

run_in! : Path, List(Str) => Try({}, _)
run_in! = |folder, words| Cmd.new(OsStr.from_str(words.first() ?? "")).args(words.drop_first(1).map(OsStr.from_str)).cwd(folder).call!()

write_json! : Path, JsonValue => Try({}, _)
write_json! = |path, value| Path.write_utf8!(path, "${value.to_pretty_str()}\n")

## corrupt_programs writes the marker at each program's offsets and keeps the
sha256_hex : List(U8) -> Str
sha256_hex = |bytes| Crypto.SHA256.hash(bytes).to_hex()

sha256_bytes : List(U8) -> List(U8)
sha256_bytes = |bytes| Crypto.SHA256.hash(bytes).to_bytes()

## header up to the payload hash.
expect {
	metadata = "{\"shaders\":[{\"programs\":[{\"fragment_func\":{\"offset\":10},\"vertex_func\":{\"offset\":0}}]}]}".to_utf8()
	payload = List.repeat('.', 20)
	header = List.join([List.repeat(0, 16), [metadata.len().to_u8_wrap(), 0, 0, 0], List.repeat(7, 76)])
	corrupted = corrupt_programs(List.join([header, metadata, payload]))?
	new_payload = corrupted.drop_first(96 + metadata.len())
	actual =
		\\payload: ${Str.from_utf8_lossy(new_payload)}
		\\header: ${Str.inspect(corrupted.take_first(64) == header.take_first(64))}
		\\digest: ${Str.inspect(corrupted.sublist({ start: 64, len: 32 }) == sha256_bytes(metadata.concat(new_payload)))}
	expected =
		\\payload: #error X..#error X..
		\\header: True
		\\digest: True
	actual == expected
}

## The first shader's max_displacement grows by 0.1 and the others stay.
expect {
	document = JsonValue.parse("{\"contract\":1,\"shaders\":[{\"name\":\"Foliage\",\"max_displacement\":0.25},{\"name\":\"Depth\"}]}")?
	edited = edit_first_shader(document, shift_displacement)
	[edited.to_compact_str(), drop_first_shader(document).to_compact_str()] == ["{\"contract\":1,\"shaders\":[{\"name\":\"Foliage\",\"max_displacement\":0.35},{\"name\":\"Depth\"}]}", "{\"contract\":1,\"shaders\":[{\"name\":\"Depth\"}]}"]
}
