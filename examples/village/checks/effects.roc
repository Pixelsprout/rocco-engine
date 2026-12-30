app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Stdout
import lib.Driver
import lib.JsonValue
import village.Village

usage =
	\\usage: roc examples/village/checks/effects.roc <out> [--retina-1080]
	\\       [--steps <count>] [--cases <case>...]
	\\
	\\Captures the effects cases, each in a new game process with fixed Bridge
	\\inputs, seeds and steps. Equal seeds must repeat the pixels, each switch
	\\and seed must change them, and colour must leave the UI pixels alone.
	\\The report is <out>/effects.json. Run it from the repository root after
	\\`roc scripts/build.roc game village`.
	\\
	\\  --retina-1080  Ask for 960 by 540 logical pixels on a 2x display.
	\\  --steps        Steps after the view is set, 1800 by default.
	\\  --cases        Run only these cases. Every case runs by default.

Options : { out : Str, window : [Default, Retina1080], steps : U64, cases : List(Str) }

Case : { name : Str, switches : List(Str), seed : U64, view : Str, selection : [Unselected, SelectHouse] }

# The occluded view looks at the selected house from behind a tree.
cases : List(Case)
cases = [
	{ name: "hero-all", switches: [], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-repeat", switches: [], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-seed7", switches: [], seed: 7, view: "hero", selection: Unselected },
	{ name: "hero-none", switches: ["none"], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-ui", switches: [], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-ui-no-colour", switches: ["colour"], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-no-smoke", switches: ["smoke"], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-no-dust", switches: ["dust"], seed: 0, view: "hero", selection: Unselected },
	{ name: "hero-no-colour", switches: ["colour"], seed: 0, view: "hero", selection: Unselected },
	{ name: "square-all", switches: [], seed: 0, view: "square", selection: Unselected },
	{ name: "outline-visible", switches: ["pulse", "visible"], seed: 0, view: "square", selection: SelectHouse },
	{ name: "outline-through", switches: ["pulse", "through"], seed: 0, view: "square", selection: SelectHouse },
	{ name: "outline-off", switches: ["pulse", "outline"], seed: 0, view: "square", selection: SelectHouse },
	{ name: "occluded-visible", switches: ["pulse", "visible"], seed: 0, view: "occluded", selection: SelectHouse },
	{ name: "occluded-through", switches: ["pulse", "through"], seed: 0, view: "occluded", selection: SelectHouse },
]

# Each pair must differ in at least one pixel.
comparisons : List({ first : Str, second : Str })
comparisons = [
	{ first: "hero-all", second: "hero-seed7" },
	{ first: "hero-all", second: "hero-no-smoke" },
	{ first: "hero-all", second: "hero-no-dust" },
	{ first: "hero-all", second: "hero-no-colour" },
	{ first: "outline-visible", second: "outline-through" },
	{ first: "outline-visible", second: "outline-off" },
	{ first: "occluded-visible", second: "occluded-through" },
]

# The controls panel, in physical pixels.
ui_region : Region
ui_region = { left: 34, top: 34, right: 670, bottom: 230 }

Region : { left : U64, top : U64, right : U64, bottom : U64 }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	options = parse(args)?
	out = Village.out_dir!(options.out)?
	binary_sha256 = JsonValue.String(Crypto.SHA256.hash(Path.read_bytes!(Village.binary!()?)?).to_hex())
	head = [
		{ key: "seed", value: JsonValue.Int(0) },
		{ key: "retina_1080", value: JsonValue.Bool(options.window == Retina1080) },
		{ key: "binary_sha256", value: binary_sha256 },
	]
	report_path = out.join("effects.json")
	var $rows = []
	for case in selected(options.cases) {
		row = capture!({ out, case, options, binary_sha256 })?
		$rows = $rows.append(row.json)
		Village.write_json!(report_path, JsonValue.Object(head.append({ key: "captures", value: JsonValue.Array($rows) })))?
		Stdout.line!("${case.name} ${row.sha256}")?
	}
	names = selected(options.cases).map(|case| case.name)
	has_all = |wanted| wanted.all(|name| names.contains(name))
	var $findings = []
	if has_all(["hero-all", "hero-repeat"]) {
		Village.require(pixels!(out, "hero-all")?.pixels == pixels!(out, "hero-repeat")?.pixels, "Equal seeds and steps changed pixels")?
		$findings = $findings.append({ key: "deterministic_pixels", value: JsonValue.Bool(Bool.True) })
	}
	var $changed = []
	for pair in comparisons {
		if has_all([pair.first, pair.second]) {
			count = Driver.png_changed_pixels(read!(out, pair.first)?, read!(out, pair.second)?)?
			Village.require(count > 0, "${pair.first}/${pair.second} did not change pixels")?
			$changed = $changed.append({ key: "${pair.first}/${pair.second}", value: JsonValue.Int(count.to_i64_wrap()) })
		}
	}
	if !$changed.is_empty() {
		$findings = $findings.append({ key: "changed_pixels", value: JsonValue.Object($changed) })
	}
	if has_all(["hero-ui", "hero-ui-no-colour"]) {
		Village.require(is_same_region(pixels!(out, "hero-ui")?, { other: pixels!(out, "hero-ui-no-colour")?, region: ui_region }), "Colour changed UI pixels")?
		$findings = $findings.append({ key: "ui_pixel_parity", value: JsonValue.Bool(Bool.True) })
	}
	Village.write_json!(report_path, JsonValue.Object(List.join([head, [{ key: "captures", value: JsonValue.Array($rows) }], $findings])))
}

capture! : { out : Path, case : Case, options : Options, binary_sha256 : JsonValue } => Try({ json : JsonValue, sha256 : Str }, _)
capture! = |{ out, case, options, binary_sha256 }| {
	game = Village.launch!({
		log: out.join("${case.name}.log"),
		exit_after_frames: 30_000,
		seed: case.seed,
		arguments: if (options.window == Retina1080) ["--retina-1080"] else [],
	})?
	Village.require(Village.is_loading(Village.scene!(game)?), "Startup must show loading feedback")?
	ready = Village.wait_ready!(game, 1024)?
	for switch in case.switches {
		Village.tell!(game, { port: "effects", message: switch })?
	}
	if case.name.contains("ui") {
		Village.tell!(game, { port: "effects", message: "controls" })?
	}
	if case.selection == SelectHouse {
		Village.tell!(game, { port: "view", message: "walk" })?
		Village.step!(game, { count: 2 })?
		Village.step!(game, { count: 424, held: ["W", "LeftShift"] })?
		Village.step!(game, { count: 600, held: ["D", "LeftShift"] })?
		Village.step!(game, { count: 1, mouse: Moved({ dx: 392.6991, dy: 0 }) })?
		Village.step!(game, { count: 1, tap: ["Enter"] })?
		house = Village.group(Village.scene!(game)?, Village.houses.b)?
		children = house.get("children").map_ok(|list| list.items() ?? []) ?? []
		Village.require(house.get("selected") == Ok(JsonValue.Bool(Bool.True)), "The house must be selected")?
		Village.require(children.len() > 1, "The selected house must keep its Draws")?
		# The house Prefab is a child too, and a Prefab Node has no tint.
		windows = children.keep_if(|child| child.get("Draw").is_ok())
		Village.require(!windows.is_empty() and windows.all(is_white), "Selection must not tint the house")?
	}
	if case.view == "occluded" {
		Village.tell!(game, { port: "view", message: "walk" })?
		Village.step!(game, { count: 2 })?
		Village.tell!(game, { port: "view", message: "free" })?
		Village.step!(game, { count: 2 })?
		Village.step!(game, { count: 340, held: ["D"] })?
		Village.step!(game, { count: 560, held: ["W"] })?
		Village.step!(game, { count: 26, held: ["Space"] })?
		Village.step!(game, { count: 1, mouse: Moved({ dx: -641.3, dy: 0 }) })?
	} else {
		Village.tell!(game, { port: "view", message: case.view })?
	}
	Village.step!(game, { count: options.steps })?
	scene = Village.scene!(game)?
	Village.write_json!(out.join("${case.name}-scene.json"), scene)?
	image = out.join("${case.name}.png")
	shot = Village.screenshot!(game, image)?
	Village.require(shot.physical == { width: 1920, height: 1080 }, "${case.name} has ${Str.inspect(shot.physical)} physical pixels, not 1920 by 1080")?
	Village.quit!(game)?
	sha256 = Crypto.SHA256.hash(Path.read_bytes!(image)?).to_hex()
	json = JsonValue.Object([
		{ key: "name", value: JsonValue.String(case.name) },
		{ key: "seed", value: JsonValue.Int(case.seed.to_i64_wrap()) },
		{ key: "switches", value: JsonValue.Array(case.switches.map(|switch| JsonValue.String(switch))) },
		{ key: "view", value: JsonValue.String(case.view) },
		{ key: "selected", value: JsonValue.Int(if (case.selection == SelectHouse) Village.houses.b else 0) },
		{ key: "ready_step", value: JsonValue.Int(ready.ready_step.to_i64_wrap()) },
		{ key: "steps_after_view", value: JsonValue.Int(options.steps.to_i64_wrap()) },
		{ key: "physical", value: JsonValue.Array([JsonValue.Int(shot.physical.width), JsonValue.Int(shot.physical.height)]) },
		{ key: "binary_sha256", value: binary_sha256 },
		{ key: "camera", value: scene.get("camera") ?? JsonValue.Null },
		{ key: "emitters", value: JsonValue.Array(Driver.scene_emitters(Village.nodes(scene))) },
		{ key: "png_sha256", value: JsonValue.String(sha256) },
	])
	Ok({ json, sha256 })
}

# A Draw Node with a white tint.
is_white : JsonValue -> Bool
is_white = |node| match node.get("Draw").map_ok(|draw| draw.get("tint")) {
	Ok(Ok(tint)) => ["r", "g", "b"].all(|channel| Village.number_at(tint, channel) == Ok(1))
	_ => Bool.False
}

selected : List(Str) -> List(Case)
selected = |names| if (names.is_empty()) cases else cases.keep_if(|case| names.contains(case.name))

read! : Path, Str => Try(List(U8), _)
read! = |out, name| Path.read_bytes!(out.join("${name}.png"))

pixels! : Path, Str => Try(Driver.Image, _)
pixels! = |out, name| Driver.png_rgba(read!(out, name)?)

# True when the two images have the same pixels inside the region.
is_same_region : Driver.Image, { other : Driver.Image, region : Region } -> Bool
is_same_region = |left, { other: right, region }| {
	row = |image, y| image.pixels.sublist({ start: (y * image.width + region.left) * 4, len: (region.right - region.left) * 4 })
	var $y = region.top
	while $y < region.bottom {
		if left.width != right.width or row(left, $y) != row(right, $y) {
			return Bool.False
		}
		$y = $y + 1
	}
	Bool.True
}

parse : List(Str) -> Try(Options, [Usage(Str)])
parse = |args| parse_from(args, { out: "", window: Default, steps: 1800, cases: [] })

parse_from : List(Str), Options -> Try(Options, [Usage(Str)])
parse_from = |args, options| match args {
	[] => if (options.out == "") Err(Usage(usage)) else Ok(options)
	["--retina-1080", .. as rest] => parse_from(rest, { ..options, window: Retina1080 })
	["--steps", count, .. as rest] =>
		match U64.from_str(count) {
			Ok(steps) => parse_from(rest, { ..options, steps: steps })
			Err(_) => Err(Usage(usage))
		}

	["--cases", .. as rest] => {
		taken = Village.take_words(rest)
		known = taken.words.all(|name| cases.any(|case| case.name == name))
		if (taken.words.is_empty() or !known) Err(Usage(usage)) else parse_from(taken.rest, { ..options, cases: taken.words })
	}

	[word, .. as rest] if options.out == "" and !word.starts_with("-") => parse_from(rest, { ..options, out: word })
	_ => Err(Usage(usage))
}

## Every case runs after 1800 steps by default.
expect parse(["/tmp/e"]) == Ok({ out: "/tmp/e", window: Default, steps: 1800, cases: [] }) and selected([]).len() == 15

## --cases runs the named cases in table order.
expect {
	parsed = parse(["/tmp/e", "--cases", "hero-ui", "hero-all", "--steps", "480", "--retina-1080"])
	parsed == Ok({ out: "/tmp/e", window: Retina1080, steps: 480, cases: ["hero-ui", "hero-all"] }) and selected(["hero-ui", "hero-all"]).map(|case| case.name) == ["hero-all", "hero-ui"]
}

## An unknown case or flag gives the usage.
expect [parse(["o", "--cases", "hero-al"]), parse(["o", "--cases"]), parse(["o", "--seed", "7"])] == [Err(Usage(usage)), Err(Usage(usage)), Err(Usage(usage))]

## Each comparison and parity case names a case.
expect List.join([comparisons.map(|pair| pair.first), comparisons.map(|pair| pair.second), ["hero-repeat", "hero-ui", "hero-ui-no-colour"]]).all(|name| cases.any(|case| case.name == name))

## A tint is white when each channel is 1, whole or not.
expect {
	nodes = ["{\"Draw\":{\"tint\":{\"r\":1,\"g\":1,\"b\":1}}}", "{\"Draw\":{\"tint\":{\"r\":1.0,\"g\":1,\"b\":1}}}", "{\"Draw\":{\"tint\":{\"r\":1,\"g\":0.5,\"b\":1}}}", "{\"Collider\":{}}"]
	nodes.map(|text| is_white(JsonValue.parse(text) ?? JsonValue.Null)) == [Bool.True, Bool.True, Bool.False, Bool.False]
}

## Only pixels inside the region must match.
expect {
	image = |corner| { width: 2, height: 2, pixels: List.join([[0, 0, 0, 0], [1, 1, 1, 1], [2, 2, 2, 2], corner]) }
	region = { left: 0, top: 0, right: 1, bottom: 2 }
	is_same_region(image([3, 3, 3, 3]), { other: image([9, 9, 9, 9]), region }) and !is_same_region(image([3, 3, 3, 3]), { other: image([9, 9, 9, 9]), region: { left: 0, top: 0, right: 2, bottom: 2 } })
}
