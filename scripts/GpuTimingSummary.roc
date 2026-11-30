import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Csv
import lib.JsonValue

GpuTimingSummary := [].{
	usage =
		\\usage: roc scripts/tools.roc gpu-timing-summary <csv> --first-frame <n> --last-frame <n> [--out <json>]
		\\
		\\Summarises the valid D3D11 timestamp intervals in a GPU timing CSV for
		\\frames first through last. It prints the summary as JSON and keeps the
		\\count of every excluded and absent frame. --out also writes the JSON to
		\\a file. It needs 1 <= first <= last.
		\\
		\\Exit status: 0 with a summary, 1 when the CSV cannot give one, 2 for a
		\\usage error. See docs/guides/d3d11-gpu-timing.md.

	FrameRange : { first : I64, last : I64 }

	Options : { csv : Str, range : FrameRange, save : [PrintOnly, SaveTo(Str)] }

	Distribution : { p50 : F64, p95 : F64, p99 : F64, samples : U64, max : F64 }

	Summary : {
		range : FrameRange,
		status_counts : List({ status : Str, count : U64 }),
		excluded_frames : U64,
		frame_elapsed : [Measured(Distribution), NoSamples],
		pass_totals : List({ pass : Str, distribution : Distribution }),
	}

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		found = parse_from(args, { csv: NotGiven, first: NotGiven, last: NotGiven, save: PrintOnly })?
		match (found.csv, found.first, found.last) {
			(Given(csv), Given(first), Given(last)) if 1 <= first and first <= last => Ok({ csv, range: { first, last }, save: found.save })
			_ => Err(Usage)
		}
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match summarise_file!(options) {
		Ok({}) => Ok({})
		Err(problem) => {
			Stderr.line!("gpu-timing-summary: ${problem}") ?? {}
			Err(Exit(1))
		}
	}

	## Summarises the frames in the range. A bad row in the range gives an
	## error, not a summary. Rows outside the range need only a frame number.
	summarise : Str, FrameRange -> Try(Summary, _)
	summarise = |text, range| {
		var $frames = []
		var $seen = Dict.empty()
		var $passes = Dict.empty()
		for row in Csv.parse_records(text) {
			frame = integer(row, "frame")?
			if frame >= range.first and frame <= range.last {
				match column(row, "scope")? {
					"frame" => {
						if $seen.contains(frame) {
							return Err(DuplicateFrame(frame))
						}
						$seen = $seen.insert(frame, {})
						$frames = $frames.append({ frame, row })
					}
					"pass" => {
						$passes = $passes.insert(frame, ($passes.get(frame) ?? []).append(row))
					}
					scope => return Err(UnknownScope(scope))
				}
			}
		}
		var $counts = Dict.empty()
		var $values = []
		var $groups = Dict.empty()
		for { frame, row } in $frames {
			status = column(row, "status")?
			$counts = $counts.insert(status, ($counts.get(status) ?? 0) + 1)
			if status == "Valid" {
				frame_ms = duration(row)?
				if !(frame_ms.is_finite()) or frame_ms < 0 {
					return Err(InvalidFrameDuration(frame))
				}
				$values = $values.append(frame_ms)
				var $totals = []
				var $indices = []
				for sample in $passes.get(frame) ?? [] {
					index = integer(sample, "pass_index")?
					if column(sample, "status")? != "Valid" or $indices.contains(index) {
						return Err(InvalidPass(frame))
					}
					$indices = $indices.append(index)
					pass_ms = duration(sample)?
					if !(pass_ms.is_finite()) or pass_ms < 0 {
						return Err(InvalidPassDuration(frame))
					}
					$totals = add_to_total($totals, { pass: column(sample, "pass")?, ms: pass_ms })
				}
				for total in $totals {
					$groups = $groups.insert(total.pass, ($groups.get(total.pass) ?? []).append(total.ms))
				}
			}
		}
		pass_totals =
			$groups
				.to_list()
				.map(
					|(pass, samples)| match distribution(samples) {
						Measured(measured) => { pass, distribution: measured }
						NoSamples => crash "GpuTimingSummary.summarise: a pass group has at least one sample"
					},
				)
				.sort_with(|a, b| compare_text(a.pass, b.pass))
		expected_frames = (range.last - range.first + 1).to_u64_try() ?? crash "GpuTimingSummary.summarise: parse keeps first <= last"
		# This replaces the count of any frame row whose status is "Absent".
		$counts = $counts.insert("Absent", expected_frames - $frames.len())
		Ok({
			range,
			status_counts: $counts.to_list().map(|(status, count)| { status, count }).sort_with(|a, b| compare_text(a.status, b.status)),
			excluded_frames: expected_frames - $values.len(),
			frame_elapsed: distribution($values),
			pass_totals,
		})
	}

	## The JSON text that the summary prints, with Python's layout and key order.
	to_text : Summary -> Str
	to_text = |summary| {
		dist = |measured| JsonValue.Object([
			{ key: "p50", value: JsonValue.Float(measured.p50) },
			{ key: "p95", value: JsonValue.Float(measured.p95) },
			{ key: "p99", value: JsonValue.Float(measured.p99) },
			{ key: "samples", value: JsonValue.Int(measured.samples.to_i64_wrap()) },
			{ key: "max", value: JsonValue.Float(measured.max) },
		])
		count = |number| JsonValue.Int(number.to_i64_wrap())
		frame_elapsed = match summary.frame_elapsed {
			Measured(measured) => dist(measured)
			NoSamples => JsonValue.Null
		}
		json = JsonValue.Object([
			{ key: "first_frame", value: JsonValue.Int(summary.range.first) },
			{ key: "last_frame", value: JsonValue.Int(summary.range.last) },
			{ key: "expected_frames", value: JsonValue.Int(summary.range.last - summary.range.first + 1) },
			{ key: "status_counts", value: JsonValue.Object(summary.status_counts.map(|{ status, count: n }| { key: status, value: count(n) })) },
			{ key: "excluded_frames", value: count(summary.excluded_frames) },
			{ key: "gpu_frame_elapsed_ms", value: frame_elapsed },
			{ key: "gpu_pass_totals_per_frame_ms", value: JsonValue.Object(summary.pass_totals.map(|{ pass, distribution: measured }| { key: pass, value: dist(measured) })) },
			{ key: "percentile_method", value: JsonValue.String("nearest rank; valid frames only; absent pass kinds excluded from that pass distribution") },
			{ key: "acceptance", value: JsonValue.String("Review all exclusions before acceptance. Missing slow frames can bias percentiles. Pacing requires a separate capture.") },
		])
		"${json.to_pretty_str()}\n"
	}
}

Row : Dict(Str, Str)

summarise_file! : GpuTimingSummary.Options => Try({}, Str)
summarise_file! = |options| {
	bytes = Path.read_bytes!(path_of(options.csv)) ? |_| "cannot read ${options.csv}"
	text = Str.from_utf8(bytes) ? |_| "${options.csv} is not UTF-8"
	summary = GpuTimingSummary.summarise(text, options.range) ? problem_text
	output = GpuTimingSummary.to_text(summary)
	match options.save {
		SaveTo(out) => Path.write_bytes!(path_of(out), output.to_utf8()) ? |_| "cannot write ${out}"
		PrintOnly => {}
	}
	Stdout.write!(output).map_err(|_| "cannot write to stdout")
}

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

problem_text : _ -> Str
problem_text = |problem| match problem {
	MissingColumn(name) => "a row has no ${name} column"
	NotAnInteger({ name, text }) => "${name} is not an integer: ${text}"
	NotANumber(text) => "gpu_ms is not a number: ${text}"
	DuplicateFrame(frame) => "duplicate frame row: ${frame.to_str()}"
	UnknownScope(scope) => "unknown row scope: ${scope}"
	InvalidFrameDuration(frame) => "invalid frame duration: ${frame.to_str()}"
	InvalidPass(frame) => "invalid pass status or index: ${frame.to_str()}"
	InvalidPassDuration(frame) => "invalid pass duration: ${frame.to_str()}"
}

column : Row, Str -> Try(Str, [MissingColumn(Str)])
column = |row, name| row.get(name).map_err(|_| MissingColumn(name))

integer : Row, Str -> Try(I64, [MissingColumn(Str), NotAnInteger({ name : Str, text : Str })])
integer = |row, name| {
	text = column(row, name)?
	I64.from_str(text).map_err(|_| NotAnInteger({ name, text }))
}

duration : Row -> Try(F64, [MissingColumn(Str), NotANumber(Str)])
duration = |row| {
	text = column(row, "gpu_ms")?
	F64.from_str(text).map_err(|_| NotANumber(text))
}

# Sums each pass kind within one frame, in row order, as Python's float sum did.
add_to_total : List({ pass : Str, ms : F64 }), { pass : Str, ms : F64 } -> List({ pass : Str, ms : F64 })
add_to_total = |totals, sample|
	if (totals.any(|total| total.pass == sample.pass))
		totals.map(|total| if (total.pass == sample.pass) { ..total, ms: total.ms + sample.ms } else total)
	else
		totals.append({ pass: sample.pass, ms: 0.0 + sample.ms })

# Nearest rank: the value at index ceil(fraction * samples) - 1 of the sorted list.
distribution : List(F64) -> [Measured(GpuTimingSummary.Distribution), NoSamples]
distribution = |values| {
	ordered = values.sort_with(|a, b| if (a < b) Before else if (a > b) After else Same)
	count = ordered.len()
	rank = |fraction| {
		position : F64
		position = fraction * count.to_f64()
		index = (position.ceiling_to_u64_try() ?? crash "GpuTimingSummary.distribution: a rank is a small positive number").minus_saturated(1)
		ordered.get(index) ?? crash "GpuTimingSummary.distribution: a rank is within the samples"
	}
	match ordered.last() {
		Ok(max) => Measured({ p50: rank(0.50), p95: rank(0.95), p99: rank(0.99), samples: count, max })
		Err(ListWasEmpty) => NoSamples
	}
}

# Python sorts str by code point, which is UTF-8 byte order.
compare_text : Str, Str -> [Before, Same, After]
compare_text = |a, b| compare_bytes(a.to_utf8(), b.to_utf8())

compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |a, b| match (a, b) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([x, .. as rest_a], [y, .. as rest_b]) =>
		if x < y {
			Before
		} else if x > y {
			After
		} else {
			compare_bytes(rest_a, rest_b)
		}
}

Found : { csv : [NotGiven, Given(Str)], first : [NotGiven, Given(I64)], last : [NotGiven, Given(I64)], save : [PrintOnly, SaveTo(Str)] }

parse_from : List(Str), Found -> Try(Found, [Usage])
parse_from = |args, found| match args {
	[] => Ok(found)
	["--first-frame", value, .. as rest] => parse_from(rest, { ..found, first: Given(I64.from_str(value) ? |_| Usage) })
	["--last-frame", value, .. as rest] => parse_from(rest, { ..found, last: Given(I64.from_str(value) ? |_| Usage) })
	["--out", value, .. as rest] => parse_from(rest, { ..found, save: SaveTo(value) })
	[word, .. as rest] if found.csv == NotGiven and !word.starts_with("-") => parse_from(rest, { ..found, csv: Given(word) })
	_ => Err(Usage)
}

## Missing, disjoint and absent frames stay visible in the counts.
expect {
	csv =
		\\frame,scope,pass_index,pass,status,gpu_ms
		\\1,frame,-1,,Valid,10
		\\1,pass,0,Shadow,Valid,2
		\\1,pass,1,Shadow,Valid,3
		\\2,frame,-1,,Disjoint,
		\\3,frame,-1,,Missing_Busy,
		\\4,frame,-1,,Valid,20
	summary = GpuTimingSummary.summarise(csv, { first: 1, last: 5 })?
	shadow = summary.pass_totals.find_first(|total| total.pass == "Shadow")?.distribution
	frame_p95 = match summary.frame_elapsed {
		Measured(measured) => measured.p95
		NoSamples => 0
	}
	actual =
		\\excluded: ${summary.excluded_frames.to_str()}
		\\counts: ${Str.inspect(summary.status_counts)}
		\\frame p95: ${frame_p95.to_str()}
		\\shadow samples and p95: ${shadow.samples.to_str()} ${shadow.p95.to_str()}
	expected =
		\\excluded: 3
		\\counts: [{ count: 1, status: "Absent" }, { count: 1, status: "Disjoint" }, { count: 1, status: "Missing_Busy" }, { count: 2, status: "Valid" }]
		\\frame p95: 20
		\\shadow samples and p95: 1 5
	actual == expected
}

## A bad frame duration or a duplicate frame row gives no summary.
expect {
	header = "frame,scope,pass_index,pass,status,gpu_ms\n"
	actual =
		\\nan: ${Str.inspect(GpuTimingSummary.summarise("${header}1,frame,-1,,Valid,nan\n", { first: 1, last: 1 }))}
		\\duplicate: ${Str.inspect(GpuTimingSummary.summarise("${header}1,frame,-1,,Valid,1\n1,frame,-1,,Valid,1\n", { first: 1, last: 1 }))}
	expected =
		\\nan: Err(InvalidFrameDuration(1))
		\\duplicate: Err(DuplicateFrame(1))
	actual == expected
}

## A pass row that is not Valid, or repeats a pass index, in a valid frame gives
## no summary. Rows outside the range need only a frame number.
expect {
	header = "frame,scope,pass_index,pass,status,gpu_ms\n"
	frame = "1,frame,-1,,Valid,1\n"
	actual =
		\\pass status: ${Str.inspect(GpuTimingSummary.summarise("${header}${frame}1,pass,0,Main,Disjoint,\n", { first: 1, last: 1 }))}
		\\pass index: ${Str.inspect(GpuTimingSummary.summarise("${header}${frame}1,pass,0,Main,Valid,1\n1,pass,0,Post,Valid,1\n", { first: 1, last: 1 }))}
		\\pass duration: ${Str.inspect(GpuTimingSummary.summarise("${header}${frame}1,pass,0,Main,Valid,-1\n", { first: 1, last: 1 }))}
		\\scope: ${Str.inspect(GpuTimingSummary.summarise("${header}1,draw,-1,,Valid,1\n", { first: 1, last: 1 }))}
		\\outside: ${Str.inspect(GpuTimingSummary.summarise("${header}${frame}2,draw\n", { first: 1, last: 1 }).is_ok())}
	expected =
		\\pass status: Err(InvalidPass(1))
		\\pass index: Err(InvalidPass(1))
		\\pass duration: Err(InvalidPassDuration(1))
		\\scope: Err(UnknownScope("draw"))
		\\outside: True
	actual == expected
}

sample_csv =
	\\frame,scope,pass_index,pass,status,gpu_ms
	\\1,frame,-1,,Valid,10
	\\1,pass,0,Shadow,Valid,2.5
	\\1,pass,1,Main,Valid,0.1
	\\1,pass,2,Shadow,Valid,0.2
	\\2,frame,-1,,Disjoint,
	\\2,pass,0,Shadow,Disjoint,
	\\3,frame,-1,,Valid,0.00001
	\\9,frame,-1,,Valid,99

## The text matches what gpu_timing_summary.py printed for the same CSV.
expect {
	expected =
		\\{
		\\  "first_frame": 1,
		\\  "last_frame": 4,
		\\  "expected_frames": 4,
		\\  "status_counts": {
		\\    "Absent": 1,
		\\    "Disjoint": 1,
		\\    "Valid": 2
		\\  },
		\\  "excluded_frames": 2,
		\\  "gpu_frame_elapsed_ms": {
		\\    "p50": 1e-05,
		\\    "p95": 10.0,
		\\    "p99": 10.0,
		\\    "samples": 2,
		\\    "max": 10.0
		\\  },
		\\  "gpu_pass_totals_per_frame_ms": {
		\\    "Main": {
		\\      "p50": 0.1,
		\\      "p95": 0.1,
		\\      "p99": 0.1,
		\\      "samples": 1,
		\\      "max": 0.1
		\\    },
		\\    "Shadow": {
		\\      "p50": 2.7,
		\\      "p95": 2.7,
		\\      "p99": 2.7,
		\\      "samples": 1,
		\\      "max": 2.7
		\\    }
		\\  },
		\\  "percentile_method": "nearest rank; valid frames only; absent pass kinds excluded from that pass distribution",
		\\  "acceptance": "Review all exclusions before acceptance. Missing slow frames can bias percentiles. Pacing requires a separate capture."
		\\}
		\\
	GpuTimingSummary.to_text(GpuTimingSummary.summarise(sample_csv, { first: 1, last: 4 })?) == expected
}

## A range with no valid frame has a null frame distribution and no pass totals.
expect {
	text = GpuTimingSummary.to_text(GpuTimingSummary.summarise(sample_csv, { first: 2, last: 2 })?)
	text.contains("\"gpu_frame_elapsed_ms\": null,\n  \"gpu_pass_totals_per_frame_ms\": {},") and text.contains("\"Absent\": 0,")
}

## The CSV path and both frames parse in any order, with an optional --out.
expect {
	actual =
		\\minimal: ${Str.inspect(GpuTimingSummary.parse(["gpu.csv", "--first-frame", "6001", "--last-frame", "9600"]))}
		\\any order: ${Str.inspect(GpuTimingSummary.parse(["--out", "s.json", "--last-frame", "2", "gpu.csv", "--first-frame", "2"]))}
	expected =
		\\minimal: Ok({ csv: "gpu.csv", range: { first: 6001, last: 9600 }, save: PrintOnly })
		\\any order: Ok({ csv: "gpu.csv", range: { first: 2, last: 2 }, save: SaveTo("s.json") })
	actual == expected
}

## A missing argument, a bad range or an unknown option is a usage error.
expect {
	bad = [
		["--first-frame", "1", "--last-frame", "2"],
		["gpu.csv", "--last-frame", "2"],
		["gpu.csv", "--first-frame", "0", "--last-frame", "2"],
		["gpu.csv", "--first-frame", "3", "--last-frame", "2"],
		["gpu.csv", "--first-frame", "one", "--last-frame", "2"],
		["gpu.csv", "other.csv", "--first-frame", "1", "--last-frame", "2"],
		["gpu.csv", "--first-frame", "1", "--last-frame", "2", "--verbose"],
	]
	bad.all(|args| GpuTimingSummary.parse(args) == Err(Usage))
}
