app [main!] {
	io: "../../../scripts/io/main.roc",
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
}

import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue

usage =
	\\usage: roc examples/post/checks/post_check.roc [<out>]
	\\
	\\Checks ordered runtime Post packages and production scene depth through
	\\the Bridge. It links and runs examples/post/checks/post-target-check, runs
	\\examples/post once for each case at each supported sample count, and then
	\\runs scene_depth_check.roc with --diagnostics into <out>/scene-depth. The
	\\output folder is build/post-check by default. It writes the evidence to
	\\<out>/post-evidence.json. Run it from the repository root after
	\\`roc scripts/build.roc game post`.
	\\
	\\ODIN names the odin to run, and RUN_PREFIX wraps each program.

## Where each run writes, and the suffix of the linked game.
Context : { out : Path, suffix : Str }

## What a run does after its first screenshot, before it quits. Wind and
## Animate take more screenshots beside the first.
Drive : [Still, Wind, Animate]

## The first screenshot of a run and the sizes its reply gave.
Shot : { image : Driver.Image, physical : JsonValue, logical : JsonValue }

Pixel : { r : U8, g : U8, b : U8 }

## The evidence of one sample count, such as "x4".
SampleEvidence : { sample : Str, depth : Shot, depth_values : U64, chain_sha256 : Str, selection : List({ key : Str, value : JsonValue }) }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match args.map(OsStr.display) {
	[] => finish!(check_post!("build/post-check"))
	[out] if !out.starts_with("-") => finish!(check_post!(out))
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

check_post! : Str => Try({}, _)
check_post! = |out_name| {
	out = Path.absolute!(Path.utf8(out_name))?
	Path.create_all!(out)?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	context = { out, suffix }
	supported = check_targets!(context)?
	var $samples = []
	for count in supported {
		$samples = $samples.append(check_sample!(context, count)?)
	}
	solid = run_post!(context, { label: "depth-solid", args: ["--depth", "--solid"], drive: Still })?
	masked = read_image!(out.join("off-depth.png"))?
	check!(count_pairs({ first: masked, second: solid.image }, |a, b| a.r != b.r) > 100, "Surface Mask holes preserve the depth behind foliage")?
	wind_a = run_wind!(context, "depth-wind-a")?
	wind_b = run_wind!(context, "depth-wind-b")?
	check!(wind_a == wind_b, "fixed Bridge steps reproduce deformed production depth")?
	small = run_post!(context, { label: "small-low-dpi", args: ["--small", "--low-dpi", "--depth"], drive: Still })?
	check!(small.physical.same_as(JsonValue.Array([JsonValue.Int(480), JsonValue.Int(360)])), "physical inputs follow launch dimensions and DPI")?
	var $selected = []
	for sample in $samples {
		$selected = $selected.append({ ..sample, selection: check_selection!(context, sample.sample)? })
	}
	animation = check_selection_parity!(context)?
	scene_depth = out.join("scene-depth").display()
	Cmd.new("roc").args(["examples/post/checks/scene_depth_check.roc", scene_depth, "--diagnostics"].map(OsStr.from_str)).call!()?
	binary = Path.read_bytes!(Path.utf8("examples/post/post${suffix}"))?
	evidence = JsonValue.Object(
		List.join([
			[
				{ key: "supported_samples", value: counts_json(supported) },
				{ key: "unsupported_samples", value: counts_json([1, 2, 4, 8].drop_if(|count| supported.contains(count))) },
			],
			$selected.map(|sample| { key: sample.sample, value: sample_json(sample) }),
			[
				{ key: "depth_wind_hashes", value: strings_json(wind_a) },
				{ key: "selection_animation_hashes", value: strings_json(animation) },
				{ key: "result", value: JsonValue.String("passed") },
				{ key: "binary_sha256", value: JsonValue.String(sha256_hex(binary)) },
			],
		]),
	)
	Path.write_utf8!(out.join("post-evidence.json"), "${evidence.to_pretty_str()}\n")
}

## Links and runs the native target check, and gives the sample counts that
## the device supports.
check_targets! : Context => Try(List(U64), _)
check_targets! = |{ out, suffix }| {
	probe = Path.absolute!(Path.utf8("build/post-target-check${suffix}"))?
	odin = match Env.var_str!(OsStr.from_str("ODIN")) {
		Ok(path) if !path.is_empty() => path
		_ => "odin"
	}
	flags = Checks.odin_link_flags!(BridgeIo.checks)?
	Cmd.new(OsStr.from_str(odin)).args(["build", "examples/post/checks/post-target-check", "-strict-style", "-vet", "-out:${probe.display()}"].concat(flags).map(OsStr.from_str)).call!()?
	command = Checks.prefix_words(Env.var_str!(OsStr.from_str("RUN_PREFIX")) ?? "").append(probe.display())
	output = Cmd.new(OsStr.from_str(command.first() ?? "")).args(command.drop_first(1).map(OsStr.from_str)).run!()?
	stdout = Str.from_utf8_lossy(output.stdout_bytes)
	Path.write_utf8!(out.join("targets.log"), Str.join_with([stdout, Str.from_utf8_lossy(output.stderr_bytes)], ""))?
	check!(output.status == Exited(0), "post-target-check exits successfully")?
	samples = post_samples(stdout)
	check!(samples.is_ok() and stdout.contains("PASS: Post resize"), "native resize, DPI, allocation, and target checks")?
	samples
}

## The world-effect, depth and HDR runs at one sample count.
check_sample! : Context, U64 => Try(SampleEvidence, _)
check_sample! = |context, count| {
	sample = sample_name(count)
	run! = |name, extra| run_post!(context, { label: "${sample}-${name}", args: sample_args(count).concat(extra), drive: Still })
	empty = run!("empty", ["--empty"])?
	disabled = run!("disabled", ["--disabled"])?
	failed_only = run!("failed-only", ["--failed-only"])?
	check!(empty.image == disabled.image and empty.image == failed_only.image, "${sample} empty, disabled, and invalid-only parity")?
	chain = run!("chain", [])?
	failed = run!("failed", ["--failed"])?
	reverse = run!("reverse", ["--reverse"])?
	check!(chain.image == failed.image, "${sample} one failed effect preserves the surrounding chain")?
	check!(is_ordered_pair(rgb(chain.image, { x: 0.9, y: 0.1 }), rgb(reverse.image, { x: 0.9, y: 0.1 })), "${sample} duplicate effects preserve order and instance values")?
	ui = { x: 0.05, y: 0.04 }
	check!(rgb(empty.image, ui) == rgb(chain.image, ui) and rgb(chain.image, ui) == { r: 255, g: 0, b: 0 }, "${sample} UI remains outside world effects")?
	depth = run!("depth", ["--depth"])?
	depth_without_blend = run!("depth-no-blend", ["--depth", "--no-blend"])?
	check!(is_same_in({ first: depth.image, second: depth_without_blend.image }, [0, 1]), "${sample} Blend geometry never writes scene depth")?
	behind = rgb(depth.image, { x: 0.9, y: 0.1 })
	check!(behind.r == 0 and behind.g == 0, "${sample} scene depth clears to zero behind the scene")?
	depth_values = distinct_depths(depth.image)
	check!(depth_values > 40, "${sample} real geometry produces varying reversed depth")?
	selection = run!("selection", ["--selection"])?
	check!(count_where(selection.image, |p| p.r == 255 and p.g > 0) > 0, "${sample} selected Groups populate independent coverage and depth")?
	hdr = run!("hdr", ["--hdr"])?
	check!(rgb(hdr.image, { x: 0.9, y: 0.1 }) != rgb(chain.image, { x: 0.9, y: 0.1 }), "${sample} HDR effects run before bloom and tone mapping")?
	Ok({ sample, depth, depth_values, chain_sha256: sha256_hex(chain.image.pixels), selection: [] })
}

## The Selection runs at one sample count. It gives the selection evidence.
check_selection! : Context, Str => Try(List({ key : Str, value : JsonValue }), _)
check_selection! = |context, sample| {
	extra = if (sample == "off") [] else ["--${sample}"]
	run! = |name, words| run_post!(context, { label: "${sample}-${name}", args: extra.concat(words), drive: Still })
	selected = run!("selected", ["--selection", "--wind"])?
	unoccluded = run!("selected-unoccluded", ["--selection", "--wind", "--no-occluder"])?
	check!(is_same_in({ first: selected.image, second: unoccluded.image }, [0, 1]), "${sample} front wall never removes selected coverage or nearest depth")?
	hidden = count_where(selected.image, |p| p.r == 255 and p.g > 0 and p.g.to_i64() < p.b.to_i64() - 1)
	check!(hidden > 1000, "${sample} selected geometry remains behind the front wall and floor")?
	no_glass = run!("selected-no-glass", ["--selection", "--wind", "--no-blend"])?
	glass = count_pairs({ first: selected.image, second: no_glass.image }, |a, b| a.r == 255 and b.r == 0)
	check!(glass > 1000 and is_same_in({ first: selected.image, second: no_glass.image }, [2]), "${sample} alpha-zero double-sided glass covers its full shape and contributes no scene depth")?
	deselected = run!("deselected", ["--selection", "--no-selection"])?
	check!(!has_green_below(deselected.image, { row: 60, width: selected.image.width, height: selected.image.height }), "${sample} no selected Group clears selected depth")?
	boxes = run!("union", ["--selection", "--boxes"])?
	left = run!("union-left", ["--selection", "--left-only"])?
	right = run!("union-right", ["--selection", "--right-only"])?
	for channel in [0, 1] {
		check!(is_union(boxes.image.pixels, { left: left.image.pixels, right: right.image.pixels, channel }), "${sample} multi-Draw union retains combined coverage and nearest selected depth channel ${channel.to_str()}")?
	}
	baseline = run!("outline-baseline", ["--empty", "--fixture", "--boxes", "--no-bloom"])?
	through = run!("outline-through", ["--outline", "--boxes", "--through-wall", "--no-bloom"])?
	visible = run!("outline-visible", ["--outline", "--boxes", "--no-bloom"])?
	check!(changed_bytes(through.image.pixels, visible.image.pixels) > 100, "${sample} game-authored visible-only and through-wall policies differ")?
	check!(is_outline_whole({ union: boxes.image, wall: through.image.pixels, base: baseline.image.pixels }), "${sample} one union outline has no internal multi-Draw edge")?
	bloom = run!("outline-bloom", ["--outline", "--boxes", "--through-wall"])?
	check!(bloom.image != through.image, "${sample} HDR outline contributes to bloom")?
	Ok([
		{ key: "hidden_pixels", value: JsonValue.Int(hidden.to_i64_wrap()) },
		{ key: "glass_pixels", value: JsonValue.Int(glass.to_i64_wrap()) },
		{ key: "coverage_sha256", value: JsonValue.String(sha256_hex(channel_bytes(selected.image.pixels, 0))) },
	])
}

## The alpha-zero overrides, Mask holes and animated Selection. It gives the
## red-channel hashes of the animation run.
check_selection_parity! : Context => Try(List(Str), _)
check_selection_parity! = |context| {
	run! = |label, args| run_post!(context, { label, args, drive: Still })
	invisible = run!("selection-glass-override-colour", ["--empty", "--fixture", "--override-glass"])?
	absent = run!("selection-glass-absent-colour", ["--empty", "--fixture", "--no-blend"])?
	check!(invisible.image == absent.image, "unlit Blend alpha-zero override preserves colour transparency")?
	skin_zero = run!("selection-skin-mask-zero", ["--selection", "--mask-zero"])?
	no_skin = run!("selection-skin-absent", ["--selection", "--no-skin"])?
	check!(skin_zero.image == no_skin.image, "skinned Mask alpha-zero override agrees across selection and scene depth")?
	skin_colour = run!("selection-skin-mask-zero-colour", ["--empty", "--fixture", "--mask-zero"])?
	no_skin_colour = run!("selection-skin-absent-colour", ["--empty", "--fixture", "--no-skin"])?
	check!(skin_colour.image == no_skin_colour.image, "skinned Mask alpha-zero override agrees with colour")?
	solid = run!("selection-solid", ["--selection", "--solid", "--wind"])?
	masked = read_image!(context.out.join("off-selected.png"))?
	check!(count_pairs({ first: masked, second: solid.image }, |a, b| a.r != b.r) > 100, "selected Surface Mask holes preserve coverage holes")?
	first = run_animation!(context, "selection-animation-a")?
	second = run_animation!(context, "selection-animation-b")?
	check!(first == second, "fixed Bridge steps reproduce selected foliage and skin poses")?
	Ok(first)
}

## A run with authored wind. It gives the red-channel hashes of its first
## frame and of the frame 59 steps later.
run_wind! : Context, Str => Try(List(Str), _)
run_wind! = |context, label| {
	_ = run_post!(context, { label, args: ["--depth", "--wind"], drive: Wind })?
	first = read_image!(context.out.join("${label}-1.png"))?
	later = read_image!(context.out.join("${label}-60.png"))?
	hashes = [first, later].map(|image| sha256_hex(channel_bytes(image.pixels, 0)))
	check!(hashes.first() != hashes.last(), "authored Surface deformation changes production scene depth")?
	Ok(hashes)
}

## A run of the animated Selection that deselects and then unloads the Pack.
run_animation! : Context, Str => Try(List(Str), _)
run_animation! = |context, label| {
	_ = run_post!(context, { label, args: ["--selection", "--wind"], drive: Animate })?
	first = read_image!(context.out.join("${label}-1.png"))?
	later = read_image!(context.out.join("${label}-60.png"))?
	for { low, high, name } in [{ low: 0.55, high: 0.72, name: "foliage" }, { low: 0.72, high: 0.85, name: "skinned" }] {
		changed = changed_red_in_columns({ first, second: later.pixels }, { low, high })
		check!(changed > 20, "selected ${name} shares deterministic deformation")?
	}
	deselected = read_image!(context.out.join("${label}-deselected.png"))?
	check!(count_where(deselected, |p| p.g != 0) == 0, "live deselection clears the previous selected depth")?
	Ok([first, later].map(|image| sha256_hex(channel_bytes(image.pixels, 0))))
}

## Runs examples/post with the arguments: one step, a screenshot to
## <out>/<label>.png, then the drive, then quit. The game's log is
## <out>/<label>.log, and must show valid graphics and loaded meshes. Only
## the animation run may draw the fallback mesh, after it unloads the Pack.
run_post! : Context, { label : Str, args : List(Str), drive : Drive } => Try(Shot, _)
run_post! = |{ out, suffix }, { label, args, drive }| {
	log = out.join("${label}.log")
	reply = Checks.run!(
		BridgeIo.checks,
		{
			label,
			binary: "examples/post/post${suffix}",
			dir: "examples/post",
			args,
			log: log.display(),
			drive!: |bridge| drive_post!(bridge, { out, label, drive }),
		},
	)?
	text = Path.read_utf8!(log)?
	check!(!["[sg][error]", "[sg][panic]", "VALIDATION_FAILED"].any(|word| text.contains(word)), "${label} native graphics validation")?
	check!(!text.contains("failed GPU") and !text.contains("pipeline creation"), "${label} programs and pipelines load")?
	check!(!text.contains("which did not load") and (drive == Animate or !text.contains("drawing the fallback")), "${label} fixture meshes load")?
	image = read_image!(out.join("${label}.png"))?
	Ok({ image, physical: reply.get("physical") ?? JsonValue.Null, logical: reply.get("logical") ?? JsonValue.Null })
}

drive_post! : Driver.Bridge(conn), { out : Path, label : Str, drive : Drive } => Try(JsonValue, _)
drive_post! = |bridge, { out, label, drive }| {
	screenshot! = |name| Driver.send!(bridge, Screenshot(out.join("${label}${name}.png").display()))
	_ = Driver.send!(bridge, Hello({}))?
	_ = Driver.send!(bridge, Step({}))?
	reply = screenshot!("")?
	match drive {
		Still => {}
		Wind => {
			_ = screenshot!("-1")?
			_ = Driver.send!(bridge, Step({ count: 59 }))?
			_ = screenshot!("-60")?
		}

		Animate => {
			scene = Driver.send!(bridge, Scene)?
			check!(is_pip_animated(scene.value), "selected skinned fixture has a loaded animation clip")?
			_ = screenshot!("-1")?
			_ = Driver.send!(bridge, Step({ count: 59 }))?
			_ = screenshot!("-60")?
			_ = Driver.send!(bridge, Step({ tap: ["S"] }))?
			_ = screenshot!("-deselected")?
			_ = Driver.send!(bridge, Step({ tap: ["U"] }))?
			_ = screenshot!("-unloaded")?
		}
	}
	_ = Driver.send!(bridge, Quit)?
	Ok(reply.value)
}

read_image! : Path => Try(Driver.Image, _)
read_image! = |path| Driver.png_rgba(Path.read_bytes!(path)?)

## The first Group of the scene is selected, and its Draw 24, the skinned
## Pip, plays a clip.
is_pip_animated : JsonValue -> Bool
is_pip_animated = |reply| {
	nodes = reply.get("scene").map_ok(|scene| scene.get("nodes")).map_ok(|found| found.map_ok(|list| list.items() ?? []) ?? []) ?? []
	match nodes.keep_oks(|node| node.get("Group")).first() {
		Ok(group) => {
			children = group.get("children").map_ok(|list| list.items() ?? []) ?? []
			pip = children.keep_oks(|node| node.get("Draw")).find_first(|draw| draw.get("id") == Ok(JsonValue.Int(24)))
			clip = pip.map_ok(|draw| draw.get("pose").map_ok(|pose| pose.get("clip").map_ok(JsonValue.number) ?? Err(NotNumber)) ?? Err(NotNumber)) ?? Err(NotNumber)
			group.get("selected").map_ok(|selected| selected.flag() == Ok(Bool.True)) == Ok(Bool.True) and clip != Ok(0) and clip.is_ok()
		}

		Err(_) => Bool.False
	}
}

## The sample counts of the target check's POST_SAMPLES line.
post_samples : Str -> Try(List(U64), [NoSamples])
post_samples = |stdout| {
	after = stdout.split_first("POST_SAMPLES [") ? |_| NoSamples
	inside = after.after.split_first("]") ? |_| NoSamples
	counts = inside.before.split_on(",").map(U64.from_str)
	if (counts.all(|count| count.is_ok()) and !inside.before.is_empty()) Ok(counts.keep_oks(|count| count)) else Err(NoSamples)
}

sample_name : U64 -> Str
sample_name = |count| if (count == 1) "off" else "x${count.to_str()}"

sample_args : U64 -> List(Str)
sample_args = |count| if (count == 1) [] else ["--${sample_name(count)}"]

## The pixel at a fraction of the width and height, as Python's int() rounds it.
rgb : Driver.Image, { x : F64, y : F64 } -> Pixel
rgb = |image, { x, y }| {
	row = (y * image.height.to_f64()).to_u64_wrap()
	column = (x * image.width.to_f64()).to_u64_wrap()
	pixel_at(image.pixels, (row * image.width + column) * 4)
}

pixel_at : List(U8), U64 -> Pixel
pixel_at = |pixels, start| { r: pixels.get(start) ?? 0, g: pixels.get(start + 1) ?? 0, b: pixels.get(start + 2) ?? 0 }

## Each channel of the first pixel is 17 to 21 above the second's.
is_ordered_pair : Pixel, Pixel -> Bool
is_ordered_pair = |first, second| {
	ahead = |a, b| {
		gap = a.to_i64() - b.to_i64()
		gap >= 17 and gap <= 21
	}
	ahead(first.r, second.r) and ahead(first.g, second.g) and ahead(first.b, second.b)
}

count_where : Driver.Image, (Pixel -> Bool) -> U64
count_where = |image, keep| {
	var $count = 0
	var $start = 0
	while $start + 3 < image.pixels.len() {
		if keep(pixel_at(image.pixels, $start)) {
			$count = $count + 1
		}
		$start = $start + 4
	}
	$count
}

count_pairs : { first : Driver.Image, second : Driver.Image }, (Pixel, Pixel -> Bool) -> U64
count_pairs = |{ first, second }, keep| {
	length = first.pixels.len().min(second.pixels.len())
	var $count = 0
	var $start = 0
	while $start + 3 < length {
		if keep(pixel_at(first.pixels, $start), pixel_at(second.pixels, $start)) {
			$count = $count + 1
		}
		$start = $start + 4
	}
	$count
}

## The two images have the same size and agree in each named channel.
is_same_in : { first : Driver.Image, second : Driver.Image }, List(U64) -> Bool
is_same_in = |{ first, second }, channels| {
	if first.pixels.len() != second.pixels.len() {
		return Bool.False
	}
	var $start = 0
	while $start < first.pixels.len() {
		for channel in channels {
			if first.pixels.get($start + channel) != second.pixels.get($start + channel) {
				return Bool.False
			}
		}
		$start = $start + 4
	}
	Bool.True
}

## The number of red values in a depth image between 1 and 254 whose green
## is 126 to 129.
distinct_depths : Driver.Image -> U64
distinct_depths = |image| {
	var $seen = List.repeat(Bool.False, 256)
	var $start = 0
	while $start + 1 < image.pixels.len() {
		red = image.pixels.get($start) ?? 0
		green = image.pixels.get($start + 1) ?? 0
		if green >= 126 and green <= 129 and red > 0 and red < 255 {
			$seen = $seen.set(red.to_u64(), Bool.True) ?? $seen
		}
		$start = $start + 4
	}
	$seen.count_if(|on| on)
}

## Some pixel from the row down has a green value.
has_green_below : Driver.Image, { row : U64, width : U64, height : U64 } -> Bool
has_green_below = |image, { row, width, height }| {
	var $y = row
	while $y < height {
		var $x = 0
		while $x < width {
			if (image.pixels.get(($y * width + $x) * 4 + 1) ?? 0) != 0 {
				return Bool.True
			}
			$x = $x + 1
		}
		$y = $y + 1
	}
	Bool.False
}

## Each value of the channel in the union is the larger of the two halves.
is_union : List(U8), { left : List(U8), right : List(U8), channel : U64 } -> Bool
is_union = |union, { left, right, channel }| {
	length = union.len().min(left.len()).min(right.len())
	var $index = channel
	while $index < length {
		if (union.get($index) ?? 0) != (left.get($index) ?? 0).max(right.get($index) ?? 0) {
			return Bool.False
		}
		$index = $index + 4
	}
	Bool.True
}

changed_bytes : List(U8), List(U8) -> U64
changed_bytes = |first, second| {
	length = first.len().min(second.len())
	var $count = 0
	var $index = 0
	while $index < length {
		if first.get($index) != second.get($index) {
			$count = $count + 1
		}
		$index = $index + 1
	}
	$count
}

## From row 60 down, the through-wall outline keeps the baseline colour
## wherever the union coverage is full.
is_outline_whole : { union : Driver.Image, wall : List(U8), base : List(U8) } -> Bool
is_outline_whole = |{ union, wall, base }| {
	var $start = 60 * union.width * 4
	while $start < union.pixels.len() {
		if union.pixels.get($start) == Ok(255) and wall.sublist({ start: $start, len: 3 }) != base.sublist({ start: $start, len: 3 }) {
			return Bool.False
		}
		$start = $start + 4
	}
	Bool.True
}

## The pixels whose red value changed, in the columns from low to high of
## the width, over every row.
changed_red_in_columns : { first : Driver.Image, second : List(U8) }, { low : F64, high : F64 } -> U64
changed_red_in_columns = |{ first, second }, { low, high }| {
	start_column = (first.width.to_f64() * low).to_u64_wrap()
	end_column = (first.width.to_f64() * high).to_u64_wrap()
	var $count = 0
	var $y = 0
	while $y < first.height {
		var $x = start_column
		while $x < end_column {
			index = ($y * first.width + $x) * 4
			if first.pixels.get(index) != second.get(index) {
				$count = $count + 1
			}
			$x = $x + 1
		}
		$y = $y + 1
	}
	$count
}

channel_bytes : List(U8), U64 -> List(U8)
channel_bytes = |pixels, channel| {
	var $bytes = List.with_capacity(pixels.len() // 4)
	var $index = channel
	while $index < pixels.len() {
		$bytes = $bytes.append(pixels.get($index) ?? 0)
		$index = $index + 4
	}
	$bytes
}

counts_json : List(U64) -> JsonValue
counts_json = |counts| JsonValue.Array(counts.map(|count| JsonValue.Int(count.to_i64_wrap())))

strings_json : List(Str) -> JsonValue
strings_json = |texts| JsonValue.Array(texts.map(|text| JsonValue.String(text)))

sample_json : SampleEvidence -> JsonValue
sample_json = |sample|
	JsonValue.Object([
		{ key: "physical", value: sample.depth.physical },
		{ key: "logical", value: sample.depth.logical },
		{ key: "depth_values", value: JsonValue.Int(sample.depth_values.to_i64_wrap()) },
		{ key: "chain_sha256", value: JsonValue.String(sample.chain_sha256) },
		{ key: "selection", value: JsonValue.Object(sample.selection) },
	])

sha256_hex : List(U8) -> Str
sha256_hex = |bytes| Crypto.SHA256.hash(bytes).to_hex()

## The target check prints the counts between brackets, with no spaces.
expect [post_samples("x\nPOST_SAMPLES [1,4]\nPASS"), post_samples("POST_SAMPLES []"), post_samples("none")] == [Ok([1, 4]), Err(NoSamples), Err(NoSamples)]

## One sample count runs without an MSAA switch, and the others name theirs.
expect [1, 4].map(sample_args) == [[], ["--x4"]]

## rgb truncates the fraction of the width and height to a whole pixel.
expect {
	image = { width: 2, height: 2, pixels: [0, 0, 0, 255, 1, 1, 1, 255, 2, 2, 2, 255, 3, 4, 5, 255] }
	[rgb(image, { x: 0.9, y: 0.9 }), rgb(image, { x: 0.1, y: 0.6 })] == [{ r: 3, g: 4, b: 5 }, { r: 2, g: 2, b: 2 }]
}

## Duplicate effects add 17 to 21 to each channel, in order.
expect [is_ordered_pair({ r: 40, g: 38, b: 37 }, { r: 20, g: 20, b: 20 }), is_ordered_pair({ r: 20, g: 20, b: 20 }, { r: 40, g: 38, b: 37 })] == [Bool.True, Bool.False]

## A union keeps the larger of the two halves in a channel.
expect [is_union([5, 9, 0, 0], { left: [5, 1, 0, 0], right: [2, 9, 0, 0], channel: 0 }), is_union([4, 9, 0, 0], { left: [5, 1, 0, 0], right: [2, 9, 0, 0], channel: 0 })] == [Bool.True, Bool.False]

## distinct_depths counts each red value once, inside the green band.
expect distinct_depths({ width: 4, height: 1, pixels: [10, 127, 0, 255, 10, 128, 0, 255, 11, 126, 0, 255, 12, 130, 0, 255] }) == 2

## Pip's Draw 24 in the first selected Group must play a clip.
expect {
	text = "{\"scene\":{\"nodes\":[{\"Draw\":{\"id\":1}},{\"Group\":{\"selected\":true,\"children\":[{\"Draw\":{\"id\":24,\"pose\":{\"clip\":2}}}]}}]}}"
	still = text.replace_first("\"clip\":2", "\"clip\":0")
	[JsonValue.parse(text).map_ok(is_pip_animated), JsonValue.parse(still).map_ok(is_pip_animated)] == [Ok(Bool.True), Ok(Bool.False)]
}
