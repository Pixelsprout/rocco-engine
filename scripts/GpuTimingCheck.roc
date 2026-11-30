import pf.Cmd
import pf.Duration
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.System
import io.BridgeIo
import lib.Checks
import lib.CsvProblem
import lib.JsonValue
import parser.CSV

GpuTimingCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc gpu-timing-check [--out <dir>]
		\\
		\\Builds scripts/gpu-timing-check with the production D3D11 timestamp
		\\hooks, runs it for 120 frames and checks its gpu.csv. It writes gpu.csv,
		\\native.log and evidence.json to the out folder, build/gpu-timing-check
		\\by default. It runs only on native Windows D3D11 and makes no timing
		\\claim.
		\\
		\\Exit status: 0 when the fixture passes, 1 when a step or a check fails,
		\\2 for a usage error or on another OS. See docs/guides/d3d11-gpu-timing.md.

	Options : { out : Str }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[] => Ok({ out: "build/gpu-timing-check" })
		["--out", dir] => Ok({ out: dir })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match check_fixture!(options) {
		Ok({}) => Ok({})
		Err(NotWindows) => {
			Stderr.line!("gpu-timing-check: this fixture requires native Windows D3D11") ?? {}
			Err(Exit(2))
		}
		Err(Failed(why)) => {
			Stderr.line!("gpu-timing-check: ${why}") ?? {}
			Err(Exit(1))
		}
	}
}

check_fixture! : GpuTimingCheck.Options => Try({}, [NotWindows, Failed(Str)])
check_fixture! = |options| {
	match System.target!().os() {
		Windows(_) => {}
		_ => return Err(NotWindows)
	}
	out = Path.absolute!(path_of(options.out)) ? |problem| Failed("cannot resolve ${options.out}: ${Str.inspect(problem)}")
	Path.create_all!(out) ? |problem| Failed("cannot create ${out.display()}: ${Str.inspect(problem)}")
	flags = Checks.odin_link_flags!(BridgeIo.checks) ? |TargetFailed(why)| Failed(why)
	binary = out.join("gpu-timing-check.exe")
	Cmd.new("odin")
		.args(List.join([["build", "scripts/gpu-timing-check", "-define:ROCCO_D3D_GPU_TIMING=true", "-vet", "-strict-style", "-out:${binary.display()}"], flags]).map(OsStr.from_str))
		.call!() ? |problem| Failed("odin build scripts/gpu-timing-check: ${Str.inspect(problem)}")
	csv = out.join("gpu.csv")
	log = out.join("native.log")
	run = Cmd.new(binary.to_os_str()).args([csv.to_os_str()]).timeout(Duration.seconds(60)).run!()
	output = match run {
		Ok(finished) => finished
		Err(CmdErr(TimedOut(partial))) => {
			Path.write_bytes!(log, List.join([partial.stdout_bytes, partial.stderr_bytes])) ?? {}
			return Err(Failed("the fixture did not exit within 60 s"))
		}
		Err(problem) => return Err(Failed("cannot run ${binary.display()}: ${Str.inspect(problem)}"))
	}
	Path.write_bytes!(log, List.join([output.stdout_bytes, output.stderr_bytes])) ? |problem| Failed("cannot write ${log.display()}: ${Str.inspect(problem)}")
	Stdout.write_bytes!(output.stdout_bytes) ?? {}
	match output.status {
		Exited(0) => {}
		status => return Err(Failed("the fixture ended with ${Str.inspect(status)}"))
	}
	if !(output.stdout_utf8_lossy().contains("PASS: D3D11 timestamp queries;")) {
		return Err(Failed("native timestamp fixture did not finish"))
	}
	bytes = Path.read_bytes!(csv) ? |problem| Failed("cannot read ${csv.display()}: ${Str.inspect(problem)}")
	evidence = verify(Str.from_utf8_lossy(bytes)) ? |CheckFailed(why)| Failed(why)
	evidence_file = out.join("evidence.json")
	Path.write_bytes!(evidence_file, evidence_text(evidence).to_utf8()) ? |problem| Failed("cannot write ${evidence_file.display()}: ${Str.inspect(problem)}")
	Ok({})
}

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

Evidence : { frames : U64, status_counts : List({ status : Str, count : U64 }) }

evidence_text : Evidence -> Str
evidence_text = |evidence| {
	json = JsonValue.Object([
		{ key: "host", value: JsonValue.String("win32") },
		{ key: "result", value: JsonValue.String("passed") },
		{ key: "frames", value: JsonValue.Int(evidence.frames.to_i64_wrap()) },
		{ key: "status_counts", value: JsonValue.Object(evidence.status_counts.map(|{ status, count }| { key: status, value: JsonValue.Int(count.to_i64_wrap()) })) },
		{ key: "ownership", value: JsonValue.String("eight retained slots; no current-frame reads; DONOTFLUSH polling") },
		{ key: "cleanup", value: JsonValue.String("all 1048 query objects released; repeat close verified") },
		{ key: "performance_claim", value: JsonValue.Bool(Bool.False) },
	])
	"${json.to_pretty_str()}\n"
}

Row : {
	frame : I64,
	scope : Str,
	status : Str,
	frequency_hz : Try(I64, [Null]),
	start_tick : Try(I64, [Null]),
	end_tick : Try(I64, [Null]),
	gpu_ms : Try(F64, [Null]),
}

# Checks the fixture's gpu.csv: every frame row once in order, the pass
# overflow in frame 1, ready pairs with sane ticks, and no numbers on a query
# that is not Valid.
verify : Str -> Try(Evidence, [CheckFailed(Str)])
verify = |text| {
	decoded : Try(List(Row), [InvalidCsv(CSV.Error)])
	decoded = CSV.decode_str(text, {})
	rows = decoded ? |InvalidCsv(error)| CheckFailed("gpu.csv: ${CsvProblem.to_text(error)}")
	frames = rows.keep_if(|row| row.scope == "frame")
	if frames.map(|row| row.frame) != one_to(120) {
		return Err(CheckFailed("native fixture did not preserve every frame"))
	}
	if frames.first().map_ok(|row| row.status) != Ok("Overflow") {
		return Err(CheckFailed("native pass overflow was not recorded"))
	}
	var $counts = []
	for row in frames {
		$counts = add_count($counts, row.status)
	}
	if count_of($counts, "Valid") == 0 {
		return Err(CheckFailed("native fixture returned no ready valid timestamp pairs"))
	}
	if ["Invalid", "Query_Error", "Pending"].any(|status| count_of($counts, status) > 0) {
		return Err(CheckFailed("native fixture returned invalid queries"))
	}
	var $pass_ready = Bool.False
	for row in rows {
		if row.status == "Valid" {
			if !(ready_pair(row)) {
				return Err(CheckFailed("invalid native timestamp conversion"))
			}
			if row.scope == "pass" {
				$pass_ready = Bool.True
			}
		} else if row.frequency_hz.is_ok() or row.start_tick.is_ok() or row.end_tick.is_ok() or row.gpu_ms.is_ok() {
			return Err(CheckFailed("unusable query must not have a numeric duration"))
		}
	}
	if !$pass_ready {
		return Err(CheckFailed("native pass timestamps never became ready"))
	}
	Ok({ frames: frames.len(), status_counts: $counts })
}

ready_pair : Row -> Bool
ready_pair = |row| match (row.frequency_hz, row.start_tick, row.end_tick, row.gpu_ms) {
	(Ok(frequency), Ok(start), Ok(end), Ok(ms)) => frequency > 0 and end >= start and !(ms < 0)
	_ => Bool.False
}

# The counts keep the order in which each status first appears.
add_count : List({ status : Str, count : U64 }), Str -> List({ status : Str, count : U64 })
add_count = |counts, status|
	if (counts.any(|entry| entry.status == status))
		counts.map(|entry| if (entry.status == status) { ..entry, count: entry.count + 1 } else entry)
	else
		counts.append({ status, count: 1 })

count_of : List({ status : Str, count : U64 }), Str -> U64
count_of = |counts, status| counts.find_first(|entry| entry.status == status).map_ok(|entry| entry.count) ?? 0

one_to : I64 -> List(I64)
one_to = |last| {
	var $numbers = []
	var $n = 1
	while $n <= last {
		$numbers = $numbers.append($n)
		$n = $n + 1
	}
	$numbers
}

## The out folder is build/gpu-timing-check unless --out names one.
expect {
	actual = [GpuTimingCheck.parse([]), GpuTimingCheck.parse(["--out", "o"]), GpuTimingCheck.parse(["o"]), GpuTimingCheck.parse(["--out"])]
	actual == [Ok({ out: "build/gpu-timing-check" }), Ok({ out: "o" }), Err(Usage), Err(Usage)]
}

# A gpu.csv as the fixture writes it: frame 1 overflows its passes and each
# later frame has one ready pass. change replaces the lines of one frame.
fixture_csv : { frame : I64, lines : Str } -> Str
fixture_csv = |change| {
	var $lines = ["frame,scope,pass_index,pass,status,frequency_hz,start_tick,end_tick,gpu_ms"]
	var $frame = 1
	while $frame <= 120 {
		lines =
			if $frame == change.frame {
				change.lines
			} else if $frame == 1 {
				"1,frame,-1,,Overflow,,,,\n1,pass,0,Main,Overflow,,,,"
			} else {
				f = $frame.to_str()
				"${f},frame,-1,,Valid,1000000,100,350,0.250000\n${f},pass,0,Main,Valid,1000000,120,300,0.180000"
			}
		$lines = $lines.append(lines)
		$frame = $frame + 1
	}
	"${Str.join_with($lines, "\n")}\n"
}

## A run with an overflow in frame 1 and ready pairs after it passes.
expect verify(fixture_csv({ frame: 0, lines: "" })) == Ok({ frames: 120, status_counts: [{ status: "Overflow", count: 1 }, { status: "Valid", count: 119 }] })

## Each broken run fails with its own reason.
expect {
	good = fixture_csv({ frame: 0, lines: "" })
	fail = |text| match verify(text) {
		Ok(_) => "passed"
		Err(CheckFailed(why)) => why
	}
	actual = [
		fail(fixture_csv({ frame: 60, lines: "" })),
		fail(fixture_csv({ frame: 1, lines: "1,frame,-1,,Valid,1000000,100,350,0.250000\n1,pass,0,Main,Valid,1000000,120,300,0.180000" })),
		fail(good.replace_each(",Valid,", ",Missing_Busy,")),
		fail(fixture_csv({ frame: 5, lines: "5,frame,-1,,Pending,,,," })),
		fail(fixture_csv({ frame: 5, lines: "5,frame,-1,,Valid,1000000,350,100,0.250000" })),
		fail(fixture_csv({ frame: 5, lines: "5,frame,-1,,Valid,0,100,350,0.250000" })),
		fail(fixture_csv({ frame: 5, lines: "5,frame,-1,,Disjoint,1000000,,," })),
		fail(good.replace_each("pass,0,Main,Valid,1000000,120,300,0.180000", "pass,0,Main,Disjoint,,,,")),
		fail(good.replace_each("\n", "\r\n")),
		fail(fixture_csv({ frame: 5, lines: "5,frame" })),
		fail(fixture_csv({ frame: 5, lines: "5,frame,-1,,Valid,fast,100,350,0.250000" })),
	]
	actual == [
		"native fixture did not preserve every frame",
		"native pass overflow was not recorded",
		"native fixture returned no ready valid timestamp pairs",
		"native fixture returned invalid queries",
		"invalid native timestamp conversion",
		"invalid native timestamp conversion",
		"unusable query must not have a numeric duration",
		"native pass timestamps never became ready",
		"passed",
		"gpu.csv: line 10 has 2 fields, not 9",
		"gpu.csv: line 10 has \"fast\" where I64 was expected",
	]
}

## evidence.json has the layout and key order of Python json.dumps with indent 2.
expect {
	expected =
		\\{
		\\  "host": "win32",
		\\  "result": "passed",
		\\  "frames": 120,
		\\  "status_counts": {
		\\    "Overflow": 1,
		\\    "Valid": 119
		\\  },
		\\  "ownership": "eight retained slots; no current-frame reads; DONOTFLUSH polling",
		\\  "cleanup": "all 1048 query objects released; repeat close verified",
		\\  "performance_claim": false
		\\}
		\\
	evidence_text({ frames: 120, status_counts: [{ status: "Overflow", count: 1 }, { status: "Valid", count: 119 }] }) == expected
}
