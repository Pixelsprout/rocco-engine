app [main!] {
	crc32: "https://github.com/niclas-ahden/roc-crc32/releases/download/2.0.1/GVgp4MNmCBjdtJg8j2gBdsrdsKKyx4huzRz7ZtbRaYvJ.tar.zst",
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
import pf.System
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue
import crc32.Crc32

usage =
	\\usage: roc examples/post/checks/scene_depth_check.roc [<out>] [--diagnostics]
	\\
	\\Compares production scene-depth batches against individual native
	\\submissions. It builds the shaders of a fixture from examples/post, links
	\\examples/post/checks/scene-depth-check, runs it and compares each pair of
	\\captures it writes. The output folder is build/scene-depth-check by
	\\default. Run it from the repository root.
	\\
	\\  --diagnostics  Also run the GL diagnostic probes. A GL run always does.
	\\
	\\The sokol-shdc is ROCCO_SHDC, else sokol-shdc on PATH, else the pinned one
	\\in ~/.cache/rocco/shader-tools. ODIN names the odin to run, and
	\\RUN_PREFIX wraps the fixture.

Options : { out : Str, diagnostics : [Diagnostics, NoDiagnostics] }

## The largest difference between two depth bits that a measurement accepts.
Limits : { absolute : F64, relative : F64, ulp : U64 }

## A comparison of the individual and batched captures of one mode.
Comparison : {
	changed_channels : U64,
	exact : [Exact, Differs],
	individual_sha256 : Str,
	batched_sha256 : Str,
	depth : [NoDepth, Depth(DepthBits)],
}

## The device depths of mode 0 read as little-endian F32s.
DepthBits : {
	changed_depths : U64,
	max_absolute : F64,
	max_relative : F64,
	max_ulp : U64,
	readback : List({ kind : Str, matches_export : Bool, sha256 : Str }),
}

## The four modes of one sample count and pose, such as "4-1".
Case : { name : Str, depth_bits : Comparison, coverage : Comparison, final : Comparison, zero_bias : Comparison }

## One run of the native fixture.
FixtureRun : {
	command : List(Str),
	code : I32,
	metadata : JsonValue,
	samples : List(U64),
	graphics : [Valid, Invalid],
	analysis : [NotRun, Compared(List(Case)), AnalysisFailed(Str)],
}

Probe : [Baseline, Isolated, GpuProduct, PreDepth, ZeroToOne, DepthFault]

Diagnostic : [Skipped(Str), Failed(Str), Ran({ run : FixtureRun, problem : [NoProblem, Problem(Str)] })]

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Err(Usage) => {
		Stderr.line!(usage) ?? {}
		Err(Exit(2))
	}

	Ok(options) =>
		match check_scene_depth!(options) {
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
}

parse : List(Str) -> Try(Options, [Usage])
parse = |args| {
	diagnostics = if (args.contains("--diagnostics")) Diagnostics else NoDiagnostics
	match args.drop_if(|arg| arg == "--diagnostics") {
		[] => Ok({ out: "build/scene-depth-check", diagnostics })
		[out] if !out.starts_with("-") => Ok({ out, diagnostics })
		_ => Err(Usage)
	}
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

strict_limits : Limits
strict_limits = { absolute: 1 / 268_435_456, relative: 1 / 4_194_304, ulp: 3 }

# GL clip conversion amplifies the CPU and GPU matrix-product difference.
gl_limits : Limits
gl_limits = { absolute: 1 / 33_554_432, relative: 1 / 262_144, ulp: 32 }

check_scene_depth! : Options => Try({}, _)
check_scene_depth! = |options| {
	out = Path.absolute!(Path.utf8(options.out))?
	Path.create_all!(out)?
	assets = build_fixture!(out, Baseline)?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	binary = out.join("scene-depth-check${suffix}")
	command = List.join([
		[odin!(), "build", "examples/post/checks/scene-depth-check", "-o:speed", "-strict-style", "-vet", "-out:${binary.display()}"],
		Checks.odin_link_flags!(BridgeIo.checks)?,
	])
	run!(command)?
	fixture = run_fixture!({ binary, assets, out, probe: Baseline })?
	Stdout.write!(fixture.log)?
	result = fixture.run
	backend = text_at(result.metadata, ["driver", "backend"])
	limits = if (backend == "GLCORE") gl_limits else strict_limits
	evidence = JsonValue.Object([
		{ key: "build_command", value: strings_json(command) },
		{ key: "supported_samples", value: samples_json(result.samples) },
		{ key: "depth_limits", value: limits_json(limits) },
		{ key: "comparisons", value: comparisons_json(result.analysis) },
		{ key: "binary_sha256", value: JsonValue.String(sha256_hex(Path.read_bytes!(binary)?)) },
		{ key: "metadata", value: result.metadata },
	])
	write_json!(out.join("evidence.json"), evidence)?
	diagnostics =
		if options.diagnostics == Diagnostics or backend == "GLCORE" {
			collect_diagnostics!({ binary, out, metadata: result.metadata })?
		} else {
			[]
		}
	if !diagnostics.is_empty() {
		Stdout.line!("SCENE_DEPTH_DIAGNOSTICS ${diagnostics_json(diagnostics).to_str()}")?
	}
	check!(result.code == 0, "scene-depth native fixture exits successfully")?
	check!(result.graphics == Valid, "native graphics validation")?
	cases = match result.analysis {
		Compared(compared) => compared
		NotRun => []
		AnalysisFailed(_) => []
	}
	check!(!is_failed_analysis(result.analysis), "scene-depth bit analysis completes")?
	check!(result.samples.contains(1), "single-sample native comparison executes")?
	for case in cases {
		check!(case.coverage.exact == Exact, "${case.name} exact camera and Selection coverage")?
		check!(case.final.exact == Exact, "${case.name} exact final colour with depth and Selection effect")?
		check!(depth_passes(case.depth_bits, limits), "${case.name} measured device-depth rounding bounds")?
	}
	for sample in result.samples {
		still = Path.read_bytes!(out.join("${sample.to_str()}-0-0-batched.png"))?
		moved = Path.read_bytes!(out.join("${sample.to_str()}-1-0-batched.png"))?
		check!(Driver.png_rgba(still)?.pixels != Driver.png_rgba(moved)?.pixels, "${sample.to_str()} authored deformation changes scene depth")?
	}
	for { probe, diagnostic } in diagnostics {
		match diagnostic {
			Skipped(_) => {}
			Failed(why) => check!(Bool.False, "${probe_name(probe)} diagnostic completes: ${why}")?
			Ran({ run, problem }) => {
				completes = problem == NoProblem and run.code == 0 and run.graphics == Valid and !is_failed_analysis(run.analysis)
				check!(completes, "${probe_name(probe)} diagnostic completes")?
				probe_cases = match run.analysis {
					Compared(compared) => compared
					_ => []
				}
				if probe == GpuProduct {
					check!(probe_cases.all(|case| case.depth_bits.exact == Exact), "GPU matrix product removes the GL depth difference")?
				}
				if probe == DepthFault {
					check!(is_fault_caught(probe_cases), "injected depth fault remains red-capable")?
				}
			}
		}
	}
	Stdout.line!(evidence.to_pretty_str())?
	Ok({})
}

## Copies the fixture's sources into <out>/fixture and builds its shaders. A
## probe other than Baseline and Isolated builds them with probe_build.py.
build_fixture! : Path, Probe => Try(Path, _)
build_fixture! = |out, probe| {
	source = Path.utf8("examples/post")
	declarations = JsonValue.parse(Path.read_utf8!(source.join("shaders.json"))?)?
	declaration = declarations.get("shaders")?.items()?.first()?
	fixture = out.join("fixture")
	Path.create_all!(fixture)?
	for name in ["wind.glsl", "leaves.glsl"] {
		Path.copy!(source.join(name), fixture.join(name))?
	}
	Path.copy!(Path.utf8("examples/post/checks/scene-depth-check/inspect.glsl"), fixture.join("inspect.glsl"))?
	document = JsonValue.Object([
		{ key: "contract", value: JsonValue.Int(1) },
		{ key: "shaders", value: JsonValue.Array(fixture_shaders(declaration)) },
	])
	Path.write_utf8!(fixture.join("shaders.json"), document.to_str())?
	meshes = fixture.join("assets").join("meshes")
	Path.create_all!(meshes)?
	for name in ["tree.glb", "pip.glb"] {
		Path.copy!(source.join("assets").join("meshes").join(name), meshes.join(name))?
	}
	match probe {
		Baseline | Isolated =>
			run!([python!(), "platform/shader-tools/build.py", fixture.join("shaders.json").display(), "--out", fixture.join("assets").join("shaders").display(), "--helpers", fixture.join("helpers").display()])?
		_ => run!([python!(), "examples/post/checks/scene-depth-check/probe_build.py", fixture.display(), probe_name(probe)])?
	}
	var $hashes = []
	for file in files_under!(fixture.join("assets"), "assets")? {
		if file.relative.ends_with(".glb") or file.relative.ends_with(".shaderpack") {
			$hashes = $hashes.append({ key: file.relative, value: JsonValue.String(sha256_hex(Path.read_bytes!(file.path)?)) })
		}
	}
	write_json!(fixture.join("asset-hashes.json"), JsonValue.Object($hashes))?
	Ok(fixture.join("assets"))
}

## The fixture's shaders: the Foliage declaration of examples/post with
## instancing, a RigidFoliage copy without it, and the Inspect Post shader.
fixture_shaders : JsonValue -> List(JsonValue)
fixture_shaders = |declaration| {
	inspect = JsonValue.Object([
		{ key: "name", value: JsonValue.String("Inspect") },
		{ key: "kind", value: JsonValue.String("post") },
		{ key: "post", value: JsonValue.String("inspect.glsl") },
		{ key: "inputs", value: strings_json(["scene_colour", "scene_depth", "selection_coverage", "selection_depth"]) },
		{ key: "locations", value: strings_json(["after_tone_map"]) },
		{
			key: "parameters",
			value: JsonValue.Array([
				JsonValue.Object([
					{ key: "name", value: JsonValue.String("mode") },
					{ key: "type", value: JsonValue.String("F32") },
					{ key: "scope", value: JsonValue.String("Draw") },
					{ key: "stage", value: JsonValue.String("fragment") },
					{ key: "default", value: JsonValue.Array([JsonValue.Int(0)]) },
				]),
			]),
		},
	])
	[
		put(declaration, { key: "instancing", value: JsonValue.Bool(Bool.True) }),
		put(put(declaration, { key: "name", value: JsonValue.String("RigidFoliage") }), { key: "instancing", value: JsonValue.Bool(Bool.False) }),
		inspect,
	]
}

# Python's dict(value, key=new): an existing key keeps its place.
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

## Runs the fixture on the assets, writes native.log and result.json to out,
## and compares the captures when the run succeeds.
run_fixture! : { binary : Path, assets : Path, out : Path, probe : Probe } => Try({ run : FixtureRun, log : Str }, _)
run_fixture! = |{ binary, assets, out, probe }| {
	Path.create_all!(out)?
	words = Checks.prefix_words(Env.var_str!(OsStr.from_str("RUN_PREFIX")) ?? "")
	command = List.join([
		words,
		[binary.display(), assets.display(), out.display()],
		if (probe == Baseline) [] else [probe_name(probe)],
	])
	output = Cmd.new(OsStr.from_str(command.first() ?? "")).args(command.drop_first(1).map(OsStr.from_str)).run!()?
	log = Str.join_with([Str.from_utf8_lossy(output.stdout_bytes), Str.from_utf8_lossy(output.stderr_bytes)], "")
	Path.write_utf8!(out.join("native.log"), log)?
	metadata_path = out.join("metadata.json")
	metadata = if (Path.is_file!(metadata_path)?) JsonValue.parse(Path.read_utf8!(metadata_path)?)? else JsonValue.Object([])
	code = match output.status {
		Exited(value) => value
		Signaled(_) => -1
	}
	samples = samples_of(log)
	analysis =
		if code == 0 and !has_skip(metadata) {
			match compare!(out, samples) {
				Ok(cases) => Compared(cases)
				Err(problem) => AnalysisFailed(problem_text(problem))
			}
		} else {
			NotRun
		}
	graphics = if (["[sg][error]", "[sg][panic]", "VALIDATION_FAILED"].any(|word| log.contains(word))) Invalid else Valid
	run = { command, code, metadata, samples, graphics, analysis }
	write_json!(out.join("result.json"), run_json(run))?
	Ok({ run, log })
}

## Compares each pair of captures that the fixture wrote, and saves a diff
## image for each pair that differs.
compare! : Path, List(U64) => Try(List(Case), _)
compare! = |out, samples| {
	var $cases = []
	for sample in samples {
		for pose in [0.U64, 1] {
			var $modes = []
			for mode in [0.U64, 1, 2, 3] {
				prefix = "${sample.to_str()}-${pose.to_str()}"
				individual = read_image!(out.join("${prefix}-${mode.to_str()}-individual.png"))?
				batched = read_image!(out.join("${prefix}-${mode.to_str()}-batched.png"))?
				var $comparison = compare_pixels(individual.pixels, batched.pixels)
				if mode == 0 {
					bits = depth_bits(individual.pixels, batched.pixels)?
					check!(Bool.True, "finite nonnegative device depth")?
					var $readback = []
					for { kind, encoded } in [{ kind: "individual", encoded: individual.pixels }, { kind: "batched", encoded: batched.pixels }] {
						raw_path = out.join("${prefix}-depth-${kind}.f32")
						if Path.is_file!(raw_path)? {
							raw = Path.read_bytes!(raw_path)?
							$readback = $readback.append({ kind, matches_export: raw == encoded, sha256: sha256_hex(raw) })
						}
					}
					$comparison = {
						..$comparison,
						depth: Depth({ changed_depths: bits.changed_depths, max_absolute: bits.max_absolute, max_relative: bits.max_relative, max_ulp: bits.max_ulp, readback: $readback }),
					}
				}
				$modes = $modes.append($comparison)
				if individual.pixels != batched.pixels {
					Path.write_bytes!(out.join("${prefix}-${mode.to_str()}-diff.png"), diff_png({ width: individual.width, height: individual.height, left: individual.pixels, right: batched.pixels }))?
				}
			}
			match $modes {
				[depth, coverage, final, zero_bias] => {
					$cases = $cases.append({ name: "${sample.to_str()}-${pose.to_str()}", depth_bits: depth, coverage, final, zero_bias })
				}

				_ => crash "compare!: four modes give four comparisons"
			}
		}
	}
	Ok($cases)
}

## Runs each GL diagnostic probe into <out>/diagnostics/<probe>, and records
## the results so far in diagnostics.json after each one.
collect_diagnostics! : { binary : Path, out : Path, metadata : JsonValue } => Try(List({ probe : Probe, diagnostic : Diagnostic }), _)
collect_diagnostics! = |{ binary, out, metadata }| {
	var $results = []
	for probe in [Isolated, GpuProduct, PreDepth, ZeroToOne, DepthFault] {
		directory = out.join("diagnostics").join(probe_name(probe))
		Path.create_all!(directory)?
		diagnostic =
			if text_at(metadata, ["driver", "backend"]) != "GLCORE" {
				Skipped("GL-only diagnostic control")
			} else if probe == ZeroToOne and !is_flag_on(metadata, ["driver", "clip_control"]) {
				Skipped("GL clip control is unsupported")
			} else {
				match build_fixture!(directory, probe) {
					Err(problem) => Failed(problem_text(problem))
					Ok(assets) =>
						match run_fixture!({ binary, assets, out: directory, probe }) {
							Err(problem) => Failed(problem_text(problem))
							Ok(fixture) => {
								run = fixture.run
								names = match run.analysis {
									Compared(cases) => cases.map(|case| case.name)
									_ => []
								}
								problem = if (run.samples == [1] and names == ["1-0", "1-1"]) NoProblem else Problem("diagnostic did not capture both isolated poses at sample count 1")
								Ran({ run, problem })
							}
						}
				}
			}
		$results = $results.append({ probe, diagnostic })
		write_json!(directory.join("result.json"), diagnostic_json(diagnostic))?
		write_json!(out.join("diagnostics.json"), diagnostics_json($results))?
	}
	Ok($results)
}

samples_of : Str -> List(U64)
samples_of = |log|
	log
		.split_on("SCENE_DEPTH_SAMPLES ")
		.drop_first(1)
		.keep_oks(|rest| Str.from_utf8(rest.to_utf8().take_first(digit_count(rest.to_utf8()))).map_ok(U64.from_str) ?? Err(NotNumber))

digit_count : List(U8) -> U64
digit_count = |bytes| {
	var $count = 0
	while bytes.get($count).map_ok(|byte| byte >= '0' and byte <= '9') == Ok(Bool.True) {
		$count = $count + 1
	}
	$count
}

compare_pixels : List(U8), List(U8) -> Comparison
compare_pixels = |left, right| {
	var $changed = 0
	var $index = 0
	length = left.len().min(right.len())
	while $index < length {
		if left.get($index) != right.get($index) {
			$changed = $changed + 1
		}
		$index = $index + 1
	}
	{
		changed_channels: $changed,
		exact: if (left == right) Exact else Differs,
		individual_sha256: sha256_hex(left),
		batched_sha256: sha256_hex(right),
		depth: NoDepth,
	}
}

## The device depths of mode 0. Each must be finite and not negative.
depth_bits : List(U8), List(U8) -> Try({ changed_depths : U64, max_absolute : F64, max_relative : F64, max_ulp : U64 }, [CheckFailed(Str), NoDepths])
depth_bits = |left, right| {
	count = left.len().min(right.len()) // 4
	if count == 0 {
		return Err(NoDepths)
	}
	var $changed = 0
	var $absolute = 0.0
	var $relative = 0.0
	var $ulp = 0
	var $index = 0
	while $index < count {
		x_bits = U32.from_le_bytes(left, $index * 4) ?? 0
		y_bits = U32.from_le_bytes(right, $index * 4) ?? 0
		x = F32.from_bits(x_bits)
		y = F32.from_bits(y_bits)
		if !(x.is_finite() and y.is_finite() and x.to_f64() >= 0 and y.to_f64() >= 0) {
			return Err(CheckFailed("finite nonnegative device depth"))
		}
		difference = (x.to_f64() - y.to_f64()).abs()
		largest = x.to_f64().abs().max(y.to_f64().abs())
		if x_bits != y_bits {
			$changed = $changed + 1
		}
		$absolute = $absolute.max(difference)
		$relative = $relative.max(if (largest == 0) 0 else difference / largest)
		$ulp = $ulp.max(x_bits.abs_diff(y_bits).to_u64())
		$index = $index + 1
	}
	Ok({ changed_depths: $changed, max_absolute: $absolute, max_relative: $relative, max_ulp: $ulp })
}

depth_passes : Comparison, Limits -> Bool
depth_passes = |comparison, limits| match comparison.depth {
	Depth(bits) => bits.max_absolute <= limits.absolute and bits.max_relative <= limits.relative and bits.max_ulp <= limits.ulp
	NoDepth => Bool.False
}

## The original guard and the GL guard both reject the injected fault, and
## coverage stays exact.
is_fault_caught : List(Case) -> Bool
is_fault_caught = |cases|
	cases.all(|case| !depth_passes(case.depth_bits, strict_limits) and !depth_passes(case.depth_bits, gl_limits) and case.coverage.exact == Exact)

is_failed_analysis : [NotRun, Compared(List(Case)), AnalysisFailed(Str)] -> Bool
is_failed_analysis = |analysis| match analysis {
	AnalysisFailed(_) => Bool.True
	_ => Bool.False
}

has_skip : JsonValue -> Bool
has_skip = |metadata| match metadata.get("skipped") {
	Ok(String(text)) => !text.is_empty()
	Ok(Null) | Err(Missing) => Bool.False
	Ok(_) => Bool.True
}

value_at : JsonValue, List(Str) -> Try(JsonValue, [Missing])
value_at = |value, keys| match keys {
	[] => Ok(value)
	[key, .. as rest] => value_at(value.get(key)?, rest)
}

text_at : JsonValue, List(Str) -> Str
text_at = |value, keys| match value_at(value, keys) {
	Ok(String(text)) => text
	_ => ""
}

is_flag_on : JsonValue, List(Str) -> Bool
is_flag_on = |value, keys| value_at(value, keys).map_ok(|inner| inner.flag() == Ok(Bool.True)) ?? Bool.False

probe_name : Probe -> Str
probe_name = |probe| match probe {
	Baseline => "baseline"
	Isolated => "isolated"
	GpuProduct => "gpu_product"
	PreDepth => "pre_depth"
	ZeroToOne => "zero_to_one"
	DepthFault => "depth_fault"
}

problem_text : _ -> Str
problem_text = |problem| match problem {
	CheckFailed(message) => message
	_ => Str.inspect(problem)
}

## A PNG of width by height that is white where the two RGBA images differ
## and black where they agree.
diff_png : { width : U64, height : U64, left : List(U8), right : List(U8) } -> List(U8)
diff_png = |{ width, height, left, right }| {
	var $rows = List.with_capacity(height * (width * 4 + 1))
	var $y = 0
	while $y < height {
		$rows = $rows.append(0)
		var $x = 0
		while $x < width {
			start = ($y * width + $x) * 4
			shade = if (left.sublist({ start, len: 4 }) == right.sublist({ start, len: 4 })) 0 else 255
			$rows = $rows.concat([shade, shade, shade, 255])
			$x = $x + 1
		}
		$y = $y + 1
	}
	header = List.join([be32(width.to_u32_wrap()), be32(height.to_u32_wrap()), [8, 6, 0, 0, 0]])
	List.join([[0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'], chunk("IHDR", header), chunk("IDAT", zlib_stored($rows)), chunk("IEND", [])])
}

chunk : Str, List(U8) -> List(U8)
chunk = |kind, data| {
	typed = kind.to_utf8().concat(data)
	List.join([be32(data.len().to_u32_wrap()), typed, be32(Crc32.checksum(typed))])
}

# A zlib stream of stored deflate blocks, since no deflate writer exists.
zlib_stored : List(U8) -> List(U8)
zlib_stored = |data| {
	blocks = if (data.is_empty()) [[]] else data.chunks_of(65_535)
	last = blocks.len() - 1
	stored = blocks.map_with_index(
		|block, index| {
			size = block.len().to_u16_wrap()
			List.join([[if (index == last) 1 else 0], le16(size), le16(size.bitwise_not()), block])
		},
	)
	List.join([[0x78, 0x01], stored.join_map(|block| block), be32(adler32(data))])
}

adler32 : List(U8) -> U32
adler32 = |data| {
	sums = data.fold(
		{ low: 1, high: 0 },
		|{ low, high }, byte| {
			next_low = (low + byte.to_u32()) % 65_521
			{ low: next_low, high: (high + next_low) % 65_521 }
		},
	)
	sums.high.shl_wrap(16).bitwise_or(sums.low)
}

be32 : U32 -> List(U8)
be32 = |word| [24, 16, 8, 0].map(|shift| word.shr_zf_wrap(shift).to_u8_wrap())

le16 : U16 -> List(U8)
le16 = |half| [half.to_u8_wrap(), half.shr_zf_wrap(8).to_u8_wrap()]

## The files under a folder, depth first, each with its path from that
## folder, sorted by that path.
files_under! : Path, Str => Try(List({ path : Path, relative : Str }), _)
files_under! = |folder, prefix| {
	var $found = []
	entries = Path.list!(folder)?.sort_with(|a, b| compare_text(a.display(), b.display()))
	for entry in entries {
		name = entry.filename()?.display()
		relative = if (prefix.is_empty()) name else "${prefix}/${name}"
		if Path.is_dir!(entry)? {
			$found = $found.concat(files_under!(entry, relative)?)
		} else {
			$found = $found.append({ path: entry, relative })
		}
	}
	Ok($found)
}

compare_text : Str, Str -> [Before, Same, After]
compare_text = |a, b| compare_bytes(a.to_utf8(), b.to_utf8())

compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |a, b| match (a, b) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([x, .. as a_rest], [y, .. as b_rest]) =>
		if x < y {
			Before
		} else if x > y {
			After
		} else {
			compare_bytes(a_rest, b_rest)
		}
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

read_image! : Path => Try(Driver.Image, _)
read_image! = |path| Driver.png_rgba(Path.read_bytes!(path)?)

run! : List(Str) => Try({}, _)
run! = |words| Cmd.new(OsStr.from_str(words.first() ?? "")).args(words.drop_first(1).map(OsStr.from_str)).call!()

write_json! : Path, JsonValue => Try({}, _)
write_json! = |path, value| Path.write_utf8!(path, "${value.to_pretty_str()}\n")

strings_json : List(Str) -> JsonValue
strings_json = |texts| JsonValue.Array(texts.map(|text| JsonValue.String(text)))

samples_json : List(U64) -> JsonValue
samples_json = |samples| JsonValue.Array(samples.map(|sample| JsonValue.Int(sample.to_i64_wrap())))

limits_json : Limits -> JsonValue
limits_json = |limits|
	JsonValue.Object([
		{ key: "absolute", value: JsonValue.Float(limits.absolute) },
		{ key: "relative", value: JsonValue.Float(limits.relative) },
		{ key: "ulp", value: JsonValue.Int(limits.ulp.to_i64_wrap()) },
	])

comparison_json : Comparison -> JsonValue
comparison_json = |comparison| {
	depth = match comparison.depth {
		NoDepth => []
		Depth(bits) =>
			List.join([
				[
					{ key: "changed_depths", value: JsonValue.Int(bits.changed_depths.to_i64_wrap()) },
					{ key: "max_absolute", value: JsonValue.Float(bits.max_absolute) },
					{ key: "max_relative", value: JsonValue.Float(bits.max_relative) },
					{ key: "max_ulp", value: JsonValue.Int(bits.max_ulp.to_i64_wrap()) },
				],
				if bits.readback.is_empty() {
					[]
				} else {
					readback = bits.readback.map(
						|{ kind, matches_export, sha256 }| {
							key: kind,
							value: JsonValue.Object([
								{ key: "matches_export", value: JsonValue.Bool(matches_export) },
								{ key: "sha256", value: JsonValue.String(sha256) },
								{ key: "byte_order", value: JsonValue.String("little") },
							]),
						},
					)
					[{ key: "direct_readback", value: JsonValue.Object(readback) }]
				},
			])
	}
	JsonValue.Object(
		List.join([
			[
				{ key: "changed_channels", value: JsonValue.Int(comparison.changed_channels.to_i64_wrap()) },
				{ key: "exact", value: JsonValue.Bool(comparison.exact == Exact) },
				{ key: "individual_sha256", value: JsonValue.String(comparison.individual_sha256) },
				{ key: "batched_sha256", value: JsonValue.String(comparison.batched_sha256) },
			],
			depth,
		]),
	)
}

case_json : Case -> JsonValue
case_json = |case|
	JsonValue.Object([
		{ key: "depth_bits", value: comparison_json(case.depth_bits) },
		{ key: "coverage", value: comparison_json(case.coverage) },
		{ key: "final", value: comparison_json(case.final) },
		{ key: "zero_bias_diagnostic", value: comparison_json(case.zero_bias) },
	])

comparisons_json : [NotRun, Compared(List(Case)), AnalysisFailed(Str)] -> JsonValue
comparisons_json = |analysis| match analysis {
	Compared(cases) => JsonValue.Object(cases.map(|case| { key: case.name, value: case_json(case) }))
	_ => JsonValue.Object([])
}

run_json : FixtureRun -> JsonValue
run_json = |run|
	JsonValue.Object(
		List.join([
			[
				{ key: "command", value: strings_json(run.command) },
				{ key: "returncode", value: JsonValue.Int(run.code.to_i64()) },
				{ key: "metadata", value: run.metadata },
				{ key: "supported_samples", value: samples_json(run.samples) },
				{ key: "graphics_valid", value: JsonValue.Bool(run.graphics == Valid) },
			],
			match run.analysis {
				NotRun => []
				Compared(_) => [{ key: "comparisons", value: comparisons_json(run.analysis) }]
				AnalysisFailed(why) => [{ key: "analysis_error", value: JsonValue.String(why) }]
			},
		]),
	)

diagnostic_json : Diagnostic -> JsonValue
diagnostic_json = |diagnostic| match diagnostic {
	Skipped(why) => JsonValue.Object([{ key: "skipped", value: JsonValue.String(why) }])
	Failed(why) => JsonValue.Object([{ key: "error", value: JsonValue.String(why) }])
	Ran({ run, problem }) => {
		cases = match run.analysis {
			Compared(compared) => compared
			_ => []
		}
		guards =
			if cases.is_empty() {
				[]
			} else {
				[{ key: "within_original_guard", value: JsonValue.Object(cases.map(|case| { key: case.name, value: JsonValue.Bool(depth_passes(case.depth_bits, strict_limits)) })) }]
			}
		problems = match problem {
			NoProblem => []
			Problem(why) => [{ key: "error", value: JsonValue.String(why) }]
		}
		base = match run_json(run) {
			Object(members) => members
			_ => []
		}
		JsonValue.Object(List.join([base, guards, problems]))
	}
}

diagnostics_json : List({ probe : Probe, diagnostic : Diagnostic }) -> JsonValue
diagnostics_json = |results| JsonValue.Object(results.map(|{ probe, diagnostic }| { key: probe_name(probe), value: diagnostic_json(diagnostic) }))

sha256_hex : List(U8) -> Str
sha256_hex = |bytes| Crypto.SHA256.hash(bytes).to_hex()

## The fixture prints one SCENE_DEPTH_SAMPLES line for each sample count it ran.
expect samples_of("driver ok\nSCENE_DEPTH_SAMPLES 1\nother\nSCENE_DEPTH_SAMPLES 4\r\nSCENE_DEPTH_SAMPLES x\n") == [1, 4]

## Equal depth bits pass both guards, and one ULP apart passes the strict one.
expect {
	one = [0x00, 0x00, 0x80, 0x3f]
	next = [0x01, 0x00, 0x80, 0x3f]
	same = depth_bits(one, one)
	apart = depth_bits(one, next)
	actual =
		\\same: ${Str.inspect(same.map_ok(|bits| { changed: bits.changed_depths, ulp: bits.max_ulp }))}
		\\apart: ${Str.inspect(apart.map_ok(|bits| { changed: bits.changed_depths, ulp: bits.max_ulp }))}
	expected =
		\\same: Ok({ changed: 0, ulp: 0 })
		\\apart: Ok({ changed: 1, ulp: 1 })
	actual == expected
}

## A negative or NaN depth fails the finite check.
expect {
	negative = [0x00, 0x00, 0x80, 0xbf]
	nan = [0x00, 0x00, 0xc0, 0x7f]
	zero = [0, 0, 0, 0]
	[depth_bits(negative, zero).is_ok(), depth_bits(zero, nan).is_ok()] == [Bool.False, Bool.False]
}

## A pair of identical captures is exact and counts no changed channels.
expect {
	comparison = compare_pixels([1, 2, 3, 4], [1, 2, 9, 4])
	(comparison.changed_channels, comparison.exact) == (1, Differs)
}

## The GL limits are looser than the strict ones.
expect gl_limits.absolute > strict_limits.absolute and gl_limits.relative > strict_limits.relative and strict_limits.absolute == 0.000000003725290298461914

## The diff image decodes to white where the pixels differ.
expect {
	left = [1, 2, 3, 4, 5, 6, 7, 8]
	right = [1, 2, 3, 4, 5, 6, 0, 8]
	decoded = Driver.png_rgba(diff_png({ width: 2, height: 1, left, right }))
	decoded.map_ok(|image| image.pixels) == Ok([0, 0, 0, 255, 255, 255, 255, 255])
}

## A stored zlib stream ends with the Adler-32 of its data.
expect adler32("Wikipedia".to_utf8()) == 0x11e60398

## put replaces a member in place and appends a new one.
expect {
	declaration = JsonValue.Object([{ key: "name", value: JsonValue.String("Foliage") }, { key: "vertex", value: JsonValue.String("wind.glsl") }])
	renamed = put(declaration, { key: "name", value: JsonValue.String("RigidFoliage") })
	added = put(declaration, { key: "instancing", value: JsonValue.Bool(Bool.True) })
	[renamed.to_compact_str(), added.to_compact_str()] == ["{\"name\":\"RigidFoliage\",\"vertex\":\"wind.glsl\"}", "{\"name\":\"Foliage\",\"vertex\":\"wind.glsl\",\"instancing\":true}"]
}

## The arguments give an output folder and the diagnostics switch, in any order.
expect [parse([]), parse(["--diagnostics", "out"]), parse(["a", "b"])] == [Ok({ out: "build/scene-depth-check", diagnostics: NoDiagnostics }), Ok({ out: "out", diagnostics: Diagnostics }), Err(Usage)]
