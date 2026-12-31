app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst", roc: "0.1.0" }

import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Random
import pf.Sleep
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Utc
import DocCheck
import FontTable
import HostStamp
import Keys
import Regions
import SokolShdc

# Local is the host for daily work: the code of a release host, with debug
# symbols and the checks of a debug host. Debug is for work in a debugger.
Mode : [Local, Debug, Release]

# The web host has no Local build.
WebMode : [WebDebug, WebRelease]

# Tracked builds the host with the host tracking allocator and its leak report.
HostAlloc : [Tracked, Untracked]

# Spans builds the host with the per-Frame Span timers and the CSV sink.
HostSpans : [Spans, NoSpans]

# Each bench game runs at each N, for warmup plus measured Frames, in
# bench_processes separate processes per N. Windowed runs in windowed Lockstep,
# for the bench games that measure render submit.
Bench : { games : List(Str), ns : List(U64), mode : BenchMode }

BenchMode : [Headless, Windowed]

# Check writes no guide page. It fails if a guide page differs from its regions.
DocsMode : [Write, Check]

Step : [Inputs(Mode), Glue, Host(Mode, HostAlloc, HostSpans), Game(Str), Editor, WebHost(WebMode), Web(Str), Shaders, Font, FontTable, Keys, Target, Docs(DocsMode), BenchGame(Str), BenchTwin(Str), BenchRun(Bench)]

parse : List(Str) -> Try(List(Step), [Usage])
parse = |args| match args {
	["inputs"] => Ok([Inputs(Local)])
	["inputs", "--debug"] => Ok([Inputs(Debug)])
	["inputs", "--release"] => Ok([Inputs(Release)])
	["glue"] => Ok([Glue])
	["host"] => Ok([Host(Local, default_host_alloc(Local), NoSpans)])
	["host", "--spans"] => Ok([Host(Local, default_host_alloc(Local), Spans)])
	["host", "--debug"] => Ok([Host(Debug, default_host_alloc(Debug), NoSpans)])
	["host", "--debug", "--spans"] => Ok([Host(Debug, default_host_alloc(Debug), Spans)])
	["host", "--release"] => Ok([Host(Release, default_host_alloc(Release), NoSpans)])
	["host", "--release", "--spans"] => Ok([Host(Release, default_host_alloc(Release), Spans)])
	["host", "--release", "--track-alloc"] => Ok([Host(Release, Tracked, NoSpans)])
	["game", name] => Ok([Game(name)])
	["editor"] => Ok([Editor])
	["web-host"] => Ok([WebHost(WebDebug)])
	["web-host", "--release"] => Ok([WebHost(WebRelease)])
	["web", name] => Ok([Web(name)])
	["shaders"] => Ok([Shaders])
	["font"] => Ok([Font, FontTable])
	["font-table"] => Ok([FontTable])
	["keys"] => Ok([Keys])
	["target"] => Ok([Target])
	["docs"] => Ok([Docs(Write)])
	["docs", "--check"] => Ok([Docs(Check)])
	["all"] => Ok(all_steps(Local))
	["all", "--debug"] => Ok(all_steps(Debug))
	["all", "--release"] => Ok(all_steps(Release))
	["bench", names, .. as rest] => bench_parse(names, rest)
	_ => Err(Usage)
}

# names is a comma-separated list of bench games. rest is zero or more N, then
# an optional --windowed.
bench_parse : Str, List(Str) -> Try(List(Step), [Usage])
bench_parse = |names, rest| {
	(mode, n_words) = if (rest.last() == Ok("--windowed")) (Windowed, rest.drop_last(1)) else (Headless, rest)
	games = names.split_on(",")
	if games.any(|game| game == "") or !all_unique(games) {
		return Err(Usage)
	}
	ns = if (n_words.is_empty()) sweep_ns else n_words.map(|word| U64.from_str(word) ?? 0)
	if ns.contains(0) or !all_unique(ns) {
		return Err(Usage)
	}
	Ok(bench_steps({ games, ns, mode }))
}

all_unique : List(a) -> Bool where [a.is_eq : a, a -> Bool]
all_unique = |items| match items.first() {
	Ok(item) => {
		rest = items.drop_first(1)
		!rest.contains(item) and all_unique(rest)
	}
	Err(_) => Bool.True
}

bench_steps : Bench -> List(Step)
bench_steps = |bench| {
	builds = bench.games.map(|game| if (is_twin(game)) BenchTwin(game) else BenchGame(game))
	prepare = if (bench.games.any(|game| !is_twin(game))) [bench_host, Inputs(Release)] else []
	prepare.concat(builds).append(BenchRun(bench))
}

all_steps : Mode -> List(Step)
all_steps = |mode| [Glue, FontTable, Host(mode, default_host_alloc(mode), NoSpans), Inputs(mode)].concat(example_games.map(|name| Game(name))).append(Editor)

example_games : List(Str)
example_games = ["cards", "entity-game", "pong", "bridge-echo", "glow", "mask", "widgets", "clustered-lights", "particles", "environment-lighting", "village", "attach", "inventory", "farm", "primitives", "debug-draw", "prefabs", "streaming", "animation", "third-person", "tutorial/00-start", "tutorial/01-window", "tutorial/02-character", "tutorial/03-moving", "tutorial/04-lights", "tutorial/05-pickups", "tutorial/06-door", "tutorial/07-hud", "tutorial/08-sound", "tutorial/09-gamepad", "tutorial/10-animation"]

default_host_alloc : Mode -> HostAlloc
default_host_alloc = |mode| match mode {
	Local | Debug => Tracked
	Release => Untracked
}

mode_name : Mode -> Str
mode_name = |mode| match mode {
	Local => "local"
	Debug => "debug"
	Release => "release"
}

# The sokol and miniaudio archives have two builds. A local host takes the debug
# ones, because only they have sokol's validation layer.
archive_mode : Mode -> Str
archive_mode = |mode| match mode {
	Local | Debug => "debug"
	Release => "release"
}

web_mode_name : WebMode -> Str
web_mode_name = |mode| match mode {
	WebDebug => "debug"
	WebRelease => "release"
}

# extra_inputs names what inputs copies besides the sokol, Clay, miniaudio and bc7 archives.
# host_flags are the Odin flags that only this target's host build takes.
# odin_linker names the -linker for every Odin build, or is empty for Odin's default.
Target : {
	roc_target : Str,
	dir : Str,
	host_lib : Str,
	host_flags : List(Str),
	sokol_platform : Str,
	lib_ext : Str,
	exe : Str,
	extra_inputs : [MacSdk, WindowsImportLibs, LinuxStubs],
	python : Str,
	odin_linker : Str,
}

Machine : { arch : [X64, Arm64], os : [Linux, MacOS, Windows] }

# Machine drops System.Target's OS witnesses, which tests cannot construct.
native_machine : System.Target -> Machine
native_machine = |native| {
	os = match native.os() {
		Linux(_) => Linux
		MacOS(_) => MacOS
		Windows(_) => Windows
	}
	{ arch: native.arch(), os }
}

target_for : Machine -> Try(Target, [UnsupportedMachine])
target_for = |machine| match (machine.os, machine.arch) {
	(MacOS, Arm64) => Ok(make_target("arm64mac", "libhost.a", [], "macos_arm64_metal", ".a", ".bin", MacSdk))
	(Linux, X64) => Ok(make_target("x64glibc", "libhost.a", [], "linux_x64_gl", ".a", "_linux.bin", LinuxStubs))
	# Roc links x64win with /nodefaultlib, so the host takes no CRT either. With
	# no CRT, nothing writes the TLS directory, so Odin's thread_local variables
	# must be plain globals.
	(Windows, X64) => Ok(make_target("x64win", "host.lib", ["-no-crt", "-no-thread-local"], "windows_x64_d3d11", ".lib", ".exe", WindowsImportLibs))
	_ => Err(UnsupportedMachine)
}

make_target : Str, Str, List(Str), Str, Str, Str, [MacSdk, WindowsImportLibs, LinuxStubs] -> Target
make_target = |roc_target, host_lib, host_flags, sokol_platform, lib_ext, exe, extra_inputs| {
	roc_target,
	dir: "platform/targets/${roc_target}",
	host_lib,
	host_flags,
	sokol_platform,
	lib_ext,
	exe,
	extra_inputs,
	# The python.org installer for Windows puts python on PATH, not python3.
	python: match extra_inputs {
		WindowsImportLibs => "python"
		_ => "python3"
	},
	# radlink, Odin's default Windows linker and archiver since dev-2026-09, crashes on CI.
	odin_linker: match extra_inputs {
		WindowsImportLibs => "msvc"
		_ => ""
	},
}

# The check scripts eval these lines, so they must stay shell-safe.
target_lines : Target -> Str
target_lines = |target| "target=${target.roc_target}\nsuffix=${target.exe}\nhost_lib=${target.dir}/${target.host_lib}\nodin_linker=${target.odin_linker}"

Run : { program : Str, args : List(Str), cwd : Str }

# The glue cache can return the output of an older glue/OdinGlue.roc.
glue_run : Run
glue_run = { program: "roc", args: ["glue", "--no-cache", "glue/OdinGlue.roc", "./engine", "platform/main.roc"], cwd: "." }

host_run : Target, Mode, HostAlloc, HostSpans -> Run
host_run = |target, mode, alloc, spans| {
	opt = match mode {
		Local => ["-debug", "-o:speed"]
		Debug => ["-debug"]
		Release => ["-o:speed"]
	}
	track = match alloc {
		Tracked => ["-define:ROCCO_TRACK_ALLOC=true"]
		Untracked => []
	}
	span_defines = match spans {
		Spans => ["-define:ROCCO_SPANS=true"]
		NoSpans => []
	}
	{
		program: "odin",
		args: ["build", "engine", "-build-mode:static", "-out:${target.dir}/${target.host_lib}"].concat(target.host_flags).concat(opt).concat(track).concat(span_defines).concat(["-vet", "-strict-style"]).concat(linker_flags(target)),
		cwd: ".",
	}
}

# Odin's -no-crt runtime and a Roc --opt=speed object both define _fltused on x64win.
host_fixups : Target -> List(Run)
host_fixups = |target| match target.extra_inputs {
	WindowsImportLibs => [{ program: target.python, args: ["scripts/host_fltused.py", "${target.dir}/${target.host_lib}"], cwd: "." }]
	_ => []
}

# The binary takes the name of the last folder, so tutorial/01-window builds 01-window.bin.
game_binary : Str -> Str
game_binary = |name| name.split_on("/").last() ?? name

game_run : Target, Str, Str -> Run
game_run = |target, dir, name| {
	program: "roc",
	args: ["build", "--target=${target.roc_target}", "--output=./${name}${target.exe}", "main.roc"],
	cwd: dir,
}

# The tool binary goes in build/ so it stays out of the checkout. Each name is a
# font tag of the Vocabulary's Text.
font_run : Run
font_run = {
	program: "odin",
	args: ["run", "scripts/font_bake", "-out:build/font_bake", "--", "engine/font_baked.odin", "AtkinsonHyperlegible=scripts/fonts/AtkinsonHyperlegible-Regular.ttf", "JetBrainsMono=scripts/fonts/JetBrainsMono-Medium.ttf", "SpaceGrotesk=scripts/fonts/SpaceGrotesk-Medium.ttf"],
	cwd: ".",
}

guide_dir : Str
guide_dir = "guide"

docs_out_dir : Str
docs_out_dir = "build/docs"

ApiPackage : { name : Str, main : Str }

# The platform and the packages that the release bundles.
api_packages : List(ApiPackage)
api_packages = [
	{ name: "platform", main: "platform/main.roc" },
	{ name: "linalg", main: "packages/linalg/main.roc" },
	{ name: "mesh", main: "packages/mesh/main.roc" },
	{ name: "ui", main: "packages/ui/main.roc" },
	{ name: "camera", main: "packages/camera/main.roc" },
	{ name: "collide", main: "packages/collide/main.roc" },
	{ name: "controller", main: "packages/controller/main.roc" },
	{ name: "stream", main: "packages/stream/main.roc" },
]

api_docs_run : ApiPackage -> Run
api_docs_run = |api| { program: "roc", args: ["docs", api.main, "--output=${docs_out_dir}/${api.name}"], cwd: "." }

bench_host : Step
bench_host = Host(Release, Untracked, Spans)

# An Odin twin is an Odin package that builds into one executable with the
# engine, so it needs no host library and no roc build. It does not take the
# host flags: -no-crt is only for Roc's /nodefaultlib link, and an Odin
# executable needs the CRT and the default system libraries for sokol.
is_twin : Str -> Bool
is_twin = |game| game.ends_with("-twin")

twin_run : Target, Str -> Run
twin_run = |target, name| {
	program: "odin",
	args: ["build", "bench/${name}", "-out:bench/${name}/${name}${target.exe}", "-o:speed", "-define:ROCCO_SPANS=true", "-vet", "-strict-style"].concat(linker_flags(target)),
	cwd: ".",
}

linker_flags : Target -> List(Str)
linker_flags = |target| if (target.odin_linker == "") [] else ["-linker:${target.odin_linker}"]

bench_warmup_frames : U64
bench_warmup_frames = 120

bench_measured_frames : U64
bench_measured_frames = 2000

bench_out_dir : Str
bench_out_dir = "bench/out"

# Every bench process gets this Seed in ROCCO_SEED, so a ROCCO_SEED in the
# caller's environment cannot change a run. bench_meta records it.
bench_seed : U64
bench_seed = 0

# Powers of two from 64 to 16,384.
sweep_ns : List(U64)
sweep_ns = [64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384]

bench_processes : List(U64)
bench_processes = [1, 2, 3, 4, 5]

# The pause after each timed process, so heat from one run does not slow the next.
bench_cooldown_ms : U64
bench_cooldown_ms = 1000

BenchProcess : { game : Str, n : U64, process : U64 }

# Every timed process of every game and N, in one shuffled order, so thermal
# drift spreads across all configurations.
sweep_order : List(Str), List(U64), U64 -> List(BenchProcess)
sweep_order = |games, ns, seed| shuffle(games.join_map(|game| ns.join_map(|n| bench_processes.map(|process| { game, n, process }))), seed)

shuffle : List(a), U64 -> List(a)
shuffle = |items, seed| shuffle_help(items, List.with_capacity(items.len()), shuffle_rng(seed))

shuffle_help : List(a), List(a), U64 -> List(a)
shuffle_help = |left, picked, rng| {
	if left.is_empty() {
		picked
	} else {
		i = rng.shr_zf_wrap(33) % left.len()
		match left.get(i) {
			Ok(item) => shuffle_help(left.take_first(i).concat(left.drop_first(i + 1)), picked.append(item), shuffle_rng(rng))
			Err(_) => picked
		}
	}
}

shuffle_rng : U64 -> U64
shuffle_rng = |s| s.times_wrap(6364136223846793005).plus_wrap(1442695040888963407)

bench_dir : Str -> Str
bench_dir = |game| "${bench_out_dir}/${game}"

# File names inside bench_dir.
bench_csv : BenchProcess -> Str
bench_csv = |p| "${p.game}-${p.n.to_str()}-p${p.process.to_str()}.csv"

bench_stem : Str, U64 -> Str
bench_stem = |game, n| "${game}-${n.to_str()}"

# root is the absolute repository root. The engine writes the Spans CSV to
# ROCCO_SPANS_CSV and runs Headless or windowed Lockstep for
# ROCCO_EXIT_AFTER_FRAMES Frames.
bench_run : Target, Str, BenchMode, U64, Str, Str -> { run : Run, env : List((Str, Str)) }
bench_run = |target, game, mode, n, csv, root| {
	frames = bench_warmup_frames + bench_measured_frames
	mode_env = match mode {
		Headless => ("ROCCO_HEADLESS", "1")
		Windowed => ("ROCCO_LOCKSTEP", "1")
	}
	{
		run: {
			program: "${root}/bench/${game}/${game}${target.exe}",
			args: [n.to_str()],
			cwd: "bench/${game}",
		},
		env: [
			mode_env,
			("ROCCO_SEED", bench_seed.to_str()),
			("ROCCO_EXIT_AFTER_FRAMES", frames.to_str()),
			("ROCCO_SPANS_CSV", "${root}/${bench_dir(game)}/${csv}"),
		],
	}
}

# The Roc heap counters come from an extra, untimed process, because the
# alloc report prints a line on every step. The counters do not depend on the
# window, so this process always runs Headless.
bench_heap_run : Target, Str, U64, Str -> { run : Run, env : List((Str, Str)) }
bench_heap_run = |target, game, n, root| {
	planned = bench_run(target, game, Headless, n, "${bench_stem(game, n)}-heap.csv", root)
	{ ..planned, env: planned.env.append(("ROCCO_ALLOC_REPORT", "1")) }
}

# What bench/analyse.py needs beside the CSVs. The host flags decide ODIN_DEBUG:
# odin sets it only for -debug. machine is the JSON object that
# bench/machine.py printed.
BenchMeta : { game : Str, mode : BenchMode, n : U64, git_hash : Str, shuffle_seed : U64, machine : Str }

# The Roc heap stores each block's size in a header before it. The
# allocation map version lost the comparison and is gone.
roc_heap_version : Str
roc_heap_version = "header"

bench_meta : Target, BenchMeta -> Str
bench_meta = |target, meta| {
	(host_flags, game_flags) =
		if is_twin(meta.game) {
			(twin_run(target, meta.game).args, [])
		} else {
			(host_run(target, Release, Untracked, Spans).args, game_run(target, "bench/${meta.game}", meta.game).args)
		}
	odin_debug = if (host_flags.contains("-debug")) "true" else "false"
	json_list = |words| "[${Str.join_with(words.map(|w| "\"${w}\""), ", ")}]"
	csvs = bench_processes.map(|process| bench_csv({ game: meta.game, n: meta.n, process }))
	lines = [
		"{",
		"  \"game\": \"${meta.game}\",",
		"  \"n\": ${meta.n.to_str()},",
		"  \"mode\": \"${bench_mode_name(meta.mode)}\",",
		"  \"warmup_frames\": ${bench_warmup_frames.to_str()},",
		"  \"measured_frames\": ${bench_measured_frames.to_str()},",
		"  \"processes\": ${bench_processes.len().to_str()},",
		"  \"csvs\": ${json_list(csvs)},",
		"  \"heap_log\": \"${bench_stem(meta.game, meta.n)}.heap.log\",",
		"  \"cooldown_ms\": ${bench_cooldown_ms.to_str()},",
		"  \"shuffle_seed\": ${meta.shuffle_seed.to_str()},",
		"  \"seed\": ${bench_seed.to_str()},",
		"  \"git_hash\": \"${meta.git_hash}\",",
		"  \"target\": \"${target.roc_target}\",",
		"  \"odin_debug\": ${odin_debug},",
		"  \"roc_heap\": \"${roc_heap_version}\",",
		"  \"build_flags\": { \"host\": ${json_list(host_flags)}, \"game\": ${json_list(game_flags)} },",
		"  \"machine\": ${meta.machine.trim()}",
		"}",
		"",
	]
	Str.join_with(lines, "\n")
}

bench_mode_name : BenchMode -> Str
bench_mode_name = |mode| match mode {
	Headless => "headless"
	Windowed => "lockstep"
}

Copy : { from : Str, to : Str }

# platform/main.roc names sokol_<part><ext>, so the copy drops the mode.
sokol_copies : Target, Mode -> List(Copy)
sokol_copies = |target, mode| ["app", "gfx", "glue", "log"].map(
	|part| {
		built = "sokol_${part}_${target.sokol_platform}_${archive_mode(mode)}${target.lib_ext}"
		{ from: "sokol-odin/sokol/${part}/${built}", to: "${target.dir}/sokol_${part}${target.lib_ext}" }
	},
)

clay_odin_dir : Str
clay_odin_dir = "clay/bindings/odin/clay-odin"

# Clay ships one prebuilt archive per OS beside its Odin bindings.
clay_copies : Target -> List(Copy)
clay_copies = |target| match target.extra_inputs {
	MacSdk => [clay_copy("macos-arm64", target)]
	LinuxStubs => [clay_copy("linux", target)]
	WindowsImportLibs => [clay_copy("windows", target)]
}

clay_copy : Str, Target -> Copy
clay_copy = |os_dir, target| { from: "${clay_odin_dir}/${os_dir}/clay${target.lib_ext}", to: "${target.dir}/clay${target.lib_ext}" }

archive_os : Target -> Str
archive_os = |target| match target.extra_inputs {
	MacSdk => "macos_arm64"
	LinuxStubs => "linux_x64"
	WindowsImportLibs => "windows_x64"
}

# The build-miniaudio script for each OS writes these archives.
miniaudio_copy : Target, Mode -> Copy
miniaudio_copy = |target, mode| {
	from: "build/miniaudio/miniaudio_${archive_os(target)}_${archive_mode(mode)}${target.lib_ext}",
	to: "${target.dir}/miniaudio${target.lib_ext}",
}

# The build-basisu script for each OS writes this archive. Every mode takes the
# optimised one.
bc7_copy : Target -> Copy
bc7_copy = |target| { from: "build/basisu/bc7_${archive_os(target)}${target.lib_ext}", to: "${target.dir}/bc7${target.lib_ext}" }

# The Apache License 2.0 asks for its text and the notice beside each copy of
# the library. The platform bundle takes the whole target folder.
bc7_licence_copies : Target -> List(Copy)
bc7_licence_copies = |target| ["LICENSE", "NOTICE"].map(|name| { from: "basis_universal/${name}", to: "${target.dir}/bc7-${name}.txt" })

compiler_rt_copy : Str, Target -> Copy
compiler_rt_copy = |resource_dir, target| {
	from: "${resource_dir}/lib/darwin/libclang_rt.osx.a",
	to: "${target.dir}/libclang_rt.osx.a",
}

usage : Str
usage =
	\\Usage: roc scripts/build.roc <command>
	\\
	\\  inputs          copy sokol, Clay, miniaudio, bc7 and compiler-rt libraries into platform/targets/<target>/
	\\  glue            regenerate engine/roc_platform_abi.odin
	\\  host            build the engine into platform/targets/<target>/. It keeps the
	\\                  library if no input changed since the last build
	\\  game <name>     link examples/<name> against the platform, such as
	\\                  cards or tutorial/01-window
	\\  editor          link the Editor into editor/app/
	\\  web-host        build the web host into platform/targets/wasm32/ with emcc
	\\  web <name>      build examples/<name> for the web into build/web/<name>/:
	\\                  index.html, index.js, index.wasm, index.data and a zip for
	\\                  itch.io. It builds a debug web host first if there is none
	\\  shaders         regenerate the engine/shader_*.odin files of engine/shaders/
	\\                  with the sokol-shdc in ROCCO_SHDC, or on PATH, or else the pinned
	\\                  one, which it downloads once. Without one it keeps the
	\\                  committed files
	\\  font            regenerate engine/font_baked.odin from scripts/fonts/, if odin is on PATH,
	\\                  then font-table
	\\  font-table      regenerate packages/ui/Font.roc from engine/font_baked.odin
	\\  keys            regenerate platform/Key.roc from the sokol Keycode enum
	\\  target          print the Roc target, the binary suffix and the host library for this machine
	\\  docs [--check]  write the API HTML for the platform and each package
	\\                  into build/docs/, fail if an item in it has no ## comment, then
	\\                  copy each region into the guide/ pages. --check writes no
	\\                  guide page and fails if a page differs from its source
	\\  all             glue, font-table, host, inputs, then game for cards,
	\\                  entity-game, pong, bridge-echo, glow, mask, widgets and each tutorial chapter,
	\\                  then editor
	\\  bench <game>[,<game>...] [n...] [--windowed]
	\\                  build a release host with Spans, the release inputs and
	\\                  each bench/<game>, then run a sweep: N from 64 to 16384 in
	\\                  powers of two, or only the N given. Each game and N runs
	\\                  Headless in 5 processes, all in one shuffled order, with N
	\\                  as the first Arg. Raw output goes to bench/out/<game>/.
	\\                  bench/analyse.py then writes the summaries to
	\\                  bench/out/results/<date>-<machine>/. Only
	\\                  bench/reference-run.sh writes to bench/results/.
	\\                  Run all again before you run the examples.
	\\                  A <game> that ends in -twin is an Odin twin: odin builds
	\\                  bench/<game> with the engine into one release executable
	\\                  with Spans, and the run is the same.
	\\                  --windowed runs each process in windowed Lockstep with
	\\                  vsync off instead of Headless, so the render Spans are
	\\                  measured.
	\\
	\\inputs, host and all take a mode:
	\\
	\\  (none)          the local host for daily work: optimised, with debug symbols.
	\\                  It takes the debug sokol and miniaudio archives
	\\  --debug         the debug host for work in a debugger: not optimised. It takes the
	\\                  same archives as the local host
	\\  --release       the release host that ships: optimised, no debug symbols. It takes
	\\                  the release sokol and miniaudio archives
	\\
	\\web-host builds a debug host, or a release host with --release.
	\\
	\\A local or debug host has the host tracking allocator and its leak report. A release
	\\host has it only with host --release --track-alloc.
	\\
	\\host --spans adds the per-Frame Span timers, also after --debug or --release. Such a
	\\host writes one CSV row per Frame to the path in ROCCO_SPANS_CSV, and stops at
	\\startup if ROCCO_SPANS_CSV or ROCCO_EXIT_AFTER_FRAMES is not set.
	\\
	\\Run from the repository root. The target is the machine running the script.

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	steps = match parse(args.map(OsStr.display)) {
		Ok(found) => found
		Err(Usage) => {
			Stderr.line!(usage) ?? {}
			return Err(Exit(2))
		}
	}
	target = match target_for(native_machine(System.target!())) {
		Ok(found) => found
		Err(UnsupportedMachine) => fail!("This machine has no rocco target. Use macOS arm64, Linux x64 or Windows x64.")?
	}
	if !(Path.utf8("platform/main.roc").is_file!() ?? Bool.False) {
		fail!("Run the script from the repository root.")?
	}
	for step in steps {
		match run_step!(step, target) {
			Ok({}) => {}
			Err(Failed(message)) => fail!(message)?
			Err(err) => fail!(Str.inspect(err))?
		}
	}
	Ok({})
}

fail! : Str => Try(a, [Exit(I32)])
fail! = |message| {
	Stderr.line!("build: ${message}") ?? {}
	Err(Exit(1))
}

run_step! : Step, Target => Try({}, _)
run_step! = |step, target| match step {
	Inputs(mode) => inputs!(target, mode)
	Glue => exec!(glue_run)
	Host(mode, alloc, spans) => host!({ target, mode, run: host_run(target, mode, alloc, spans) })
	Game(name) => link_game!(target, "examples/${name}", game_binary(name))
	Editor => link_game!(target, "editor/app", "editor")
	BenchGame(name) => link_game!(target, "bench/${name}", name)
	WebHost(mode) => web_host!(mode)
	Web(name) => web_game!(target, name)
	BenchTwin(name) => exec!(twin_run(target, name))
	BenchRun(bench) => bench!(target, bench)
	Shaders =>
		match SokolShdc.find!({ python: target.python }) {
			Compiler(shdc) => SokolShdc.build!(shdc)
			NoCompiler => Stdout.line!("== shaders: found no sokol-shdc and could not download the pinned one, keeping the committed engine shaders")
		}
	Font =>
		if Cmd.check_available!(font_run.program) {
			Path.utf8("build").create_all!()?
			# The tool writes only after a full bake, so a failed run leaves the committed file whole.
			# On Linux it fails until Odin's stb libraries are built.
			match exec!(font_run) {
				Ok({}) => Ok({})
				Err(_) => Stdout.line!("== font: the bake tool did not run, keeping the committed engine/font_baked.odin")
			}
		} else {
			Stdout.line!("== font: odin is not on PATH, keeping the committed engine/font_baked.odin")
		}
	FontTable => font_table!()
	Keys => keys!()
	Target => Stdout.line!(target_lines(target))
	Docs(mode) => docs!(mode)
}

# The stamp of the last host build of each target. The Linux image shares the
# checkout with macOS, so one stamp cannot serve both.
host_record_dir : Str
host_record_dir = "build/host"

host_record : Target, Run -> HostStamp.Build
host_record = |target, run| {
	fixups = host_fixups(target)
	{
		command: Str.join_with([run].concat(fixups).map(command_line), " && "),
		# The script of a fixup is its first argument.
		extra_files: fixups.keep_oks(|fixup| fixup.args.first()),
		library: "${target.dir}/${target.host_lib}",
		stamp: "${host_record_dir}/${target.roc_target}.stamp",
		reads: "${host_record_dir}/${target.roc_target}.reads.json",
	}
}

host! : { target : Target, mode : Mode, run : Run } => Try({}, _)
host! = |{ target, mode, run }| {
	record = host_record(target, run)
	if HostStamp.is_current!(record) {
		return Stdout.line!("== ${mode_name(mode)} host for ${target.roc_target}: no input changed, so ${record.library} stays. Delete it to build it again.")
	}
	Stdout.line!("== ${mode_name(mode)} host for ${target.roc_target}")?
	Path.utf8(target.dir).create_all!()?
	Path.utf8(host_record_dir).create_all!()?
	HostStamp.forget!(record)?
	# odin adds members to an existing archive, so an object from an older
	# build with other defines can survive.
	match Path.utf8("${target.dir}/${target.host_lib}").delete!() {
		Ok({}) => {}
		Err(PathErr(NotFound, _)) => {}
		Err(err) => return Err(err)
	}
	started = Utc.now!()
	exec!({ ..run, args: run.args.concat(HostStamp.report_flags(record)) })?
	for fixup in host_fixups(target) {
		exec!(fixup)?
	}
	match HostStamp.record!(record, started) {
		Ok({}) => Ok({})
		Err(NoStamp(why)) => Stdout.line!("== The next host step builds again: ${why}.")
	}
}

# roc build exits 2 when it wrote the binary with warnings and no errors.
# The dbg in examples/entity-game is such a warning, and roc has no flag to hide it.
link_game! : Target, Str, Str => Try({}, _)
link_game! = |target, dir, name| {
	if !(Path.utf8("${dir}/main.roc").is_file!() ?? Bool.False) {
		return Err(Failed("${dir}/main.roc does not exist."))
	}
	if Path.utf8("${dir}/shaders.json").is_file!() ?? Bool.False {
		root = (Env.cwd!() ? |_| Failed("The working directory is unavailable.")).display()
		exec!({ program: target.python, args: ["${root}/platform/shader-tools/build.py", "--install"], cwd: dir })?
	}
	exec_allowing!(game_run(target, dir, name), [2])
}

web_host_dir : Str
web_host_dir = "platform/targets/wasm32"

web_host_run : WebMode -> Run
web_host_run = |mode| { program: "sh", args: ["scripts/web/build-host.sh", web_mode_name(mode)], cwd: "." }

# The page folder holds index.html, the loader, the game's wasm, its packed
# assets and the zip for itch.io.
web_page_dir : Str -> Str
web_page_dir = |name| "build/web/${game_binary(name)}"

# rocco_web.py builds the shaders and the wasm, then packages the page. It
# finds the platform through the game's header, which names ../../platform.
web_package_run : Target, Str -> Run
web_package_run = |target, name| {
	program: target.python,
	args: ["scripts/rocco_web.py", "examples/${name}", "--out", web_page_dir(name)],
	cwd: ".",
}

web_host! : WebMode => Try({}, _)
web_host! = |mode| {
	if !Cmd.check_available!("emcc") {
		return Err(Failed("emcc is not on PATH. Run sh scripts/toolchain.sh install-emsdk, then run this through sh scripts/toolchain.sh run."))
	}
	exec!(web_host_run(mode))
}

# With no web host yet, web builds a debug one first.
web_game! : Target, Str => Try({}, _)
web_game! = |target, name| {
	dir = "examples/${name}"
	if !(Path.utf8("${dir}/main.roc").is_file!() ?? Bool.False) {
		return Err(Failed("${dir}/main.roc does not exist."))
	}
	if !(Path.utf8("${web_host_dir}/host.o").is_file!() ?? Bool.False) {
		web_host!(WebDebug)?
	}
	exec!(web_package_run(target, name))
}

bench! : Target, Bench => Try({}, _)
bench! = |target, bench| {
	root = (Env.cwd!() ? |_| Failed("The working directory is unavailable.")).display()
	git = Cmd.new("git").args(["rev-parse", "HEAD"]).capture!() ? |_| Failed("git rev-parse HEAD failed.")
	# A reference run replaces bench/results/, so a change there is not dirty.
	status = Cmd.new("git").args(["status", "--porcelain", "--", ".", ":(exclude)bench/results"]).capture!() ? |_| Failed("git status failed.")
	dirty = if (status.trim() == "") "" else "-dirty"
	git_hash = "${git.trim()}${dirty}"
	for game in bench.games {
		Path.utf8(bench_dir(game)).create_all!()?
	}
	machine = Cmd.new(OsStr.from_str(target.python)).args(["bench/machine.py"]).capture!() ? |_| Failed("${target.python} bench/machine.py failed. The bench needs Python 3 on PATH.")
	shuffle_seed = Random.seed_u64!() ? |_| Failed("The OS gave no random seed.")
	Stdout.line!("== shuffle seed ${shuffle_seed.to_str()}")?
	for p in sweep_order(bench.games, bench.ns, shuffle_seed) {
		planned = bench_run(target, p.game, bench.mode, p.n, bench_csv(p), root)
		exec_env_allowing!(planned.run, planned.env, [])?
		Sleep.millis!(bench_cooldown_ms)?
	}
	configs = bench.games.join_map(|game| bench.ns.map(|n| { game, n }))
	for config in configs {
		stem = "${bench_dir(config.game)}/${bench_stem(config.game, config.n)}"
		heap = bench_heap_run(target, config.game, config.n, root)
		Stdout.line!("== Roc heap counters: ${heap.run.program} ${config.n.to_str()}")?
		out = command(heap.run, heap.env).capture!() ? |_| Failed("The Roc heap counter run of ${config.game} at N=${config.n.to_str()} failed.")
		Path.utf8("${stem}.heap.log").write_utf8!(out)?
		Path.utf8("${stem}.run.json").write_utf8!(bench_meta(target, { game: config.game, mode: bench.mode, n: config.n, git_hash, shuffle_seed, machine }))?
	}
	runs = configs.map(|config| "${bench_dir(config.game)}/${bench_stem(config.game, config.n)}.run.json")
	exec!({ program: target.python, args: ["bench/analyse.py"].concat(runs), cwd: "." })
}

exec! : Run => Try({}, _)
exec! = |run| exec_allowing!(run, [])

exec_allowing! : Run, List(I32) => Try({}, _)
exec_allowing! = |run, ok_codes| exec_env_allowing!(run, [], ok_codes)

exec_env_allowing! : Run, List((Str, Str)), List(I32) => Try({}, _)
exec_env_allowing! = |run, env, ok_codes| {
	env_words = env.map(|(name, value)| "${name}=${value} ")
	Stdout.line!("== ${Str.join_with(env_words, "")}${command_line(run)}")?
	match command(run, env).call!() {
		Ok({}) => Ok({})
		Err(BadExitStatus(output)) =>
			match output.status {
				Exited(code) if ok_codes.contains(code) => Ok({})
				Exited(code) => Err(Failed("${run.program} exited with ${code.to_str()}"))
				Signaled(signal) => Err(Failed("${run.program} was stopped by signal ${signal.to_str()}"))
			}
		Err(other) => Err(other)
	}
}

command_line : Run -> Str
command_line = |run| Str.join_with(List.join([[run.program], run.args]), " ")

command : Run, List((Str, Str)) -> Cmd.Command
command = |run, env| {
	os_env = env.map(|(name, value)| (OsStr.from_str(name), OsStr.from_str(value)))
	Cmd.new(OsStr.from_str(run.program)).args(run.args.map(OsStr.from_str)).envs(os_env).cwd(Path.utf8(run.cwd))
}

docs! : DocsMode => Try({}, _)
docs! = |mode| {
	api_docs!()?
	undocumented = undocumented!()?
	var $stale = []
	for page in markdown_files!(guide_dir)? {
		text = Path.utf8(page).read_utf8!()?
		sources = read_sources!(Regions.refs(text))
		filled = Regions.fill(text, { page, sources }) ? |err| Failed(Regions.message(err))
		match mode {
			Write =>
				if filled.text != text {
					Path.utf8(page).write_utf8!(filled.text)?
					Stdout.line!("== docs: updated ${page}")?
				}
			Check => {
				$stale = $stale.concat(filled.stale.map(|ref| "${page}: region ${ref} differs from its source."))
			}
		}
	}
	undocumented_lines = if (undocumented.is_empty()) [] else undocumented.append("Write a ## comment directly above each one.")
	stale_lines = if ($stale.is_empty()) [] else $stale.append("Run roc scripts/build.roc docs to copy the regions.")
	problems = undocumented_lines.concat(stale_lines)
	if problems.is_empty() {
		Ok({})
	} else {
		Err(Failed(Str.join_with(problems, "\n")))
	}
}

# A package with one module puts that module on its own index page. A
# package with more gives each module a folder.
undocumented! : () => Try(List(Str), _)
undocumented! = || {
	var $lines = []
	for api in api_packages {
		dir = "${docs_out_dir}/${api.name}"
		var $pages = [dir]
		for entry in Path.utf8(dir).list!()? {
			if entry.is_dir!()? {
				$pages = $pages.append(entry.display())
			}
		}
		var $checked = False
		for page in $pages {
			html = Path.utf8("${page}/index.html").read_utf8!()?
			$checked = $checked or DocCheck.has_items(html)
			$lines = $lines.concat(DocCheck.missing(html).map(|item| "${api.name}: ${item} has no ## comment."))
		}
		if !$checked {
			$lines = $lines.append("${api.name}: ${dir} has no item that the check can read. Did the roc docs HTML change?")
		}
	}
	Ok($lines)
}

api_docs! : () => Try({}, _)
api_docs! = || {
	for api in api_packages {
		# roc docs leaves the pages of a module that no longer exists.
		match Path.utf8("${docs_out_dir}/${api.name}").delete_all!() {
			Ok({}) => {}
			Err(PathErr(NotFound, _)) => {}
			Err(err) => return Err(err)
		}
		exec!(api_docs_run(api))?
	}
	Ok({})
}

markdown_files! : Str => Try(List(Str), _)
markdown_files! = |dir| {
	var $found = []
	for entry in Path.utf8(dir).list!()? {
		name = entry.display()
		if entry.is_dir!()? {
			$found = $found.concat(markdown_files!(name)?)
		} else if name.ends_with(".md") {
			$found = $found.append(name)
		}
	}
	Ok($found)
}

# A file that cannot be read stays out of the list, so Regions reports it as missing.
read_sources! : List(Str) => List((Str, Str))
read_sources! = |paths| {
	var $sources = []
	for path in paths {
		match Path.utf8(path).read_utf8!() {
			Ok(text) => {
				$sources = $sources.append((path, text))
			}
			Err(_) => {}
		}
	}
	$sources
}

key_module_path : Str
key_module_path = "platform/Key.roc"

key_table_path : Str
key_table_path = "engine/key_tags.odin"

keys! : () => Try({}, _)
keys! = || {
	Stdout.line!("== keys: ${Keys.sokol_app_path} -> ${key_module_path}, ${key_table_path}")?
	source = Path.utf8(Keys.sokol_app_path).read_utf8!() ? |_| Failed("${Keys.sokol_app_path} is missing. Run git submodule update --init.")
	keys = match Keys.parse_keycodes(source) {
		Ok(found) => found
		Err(NoKeycodeEnum) => return Err(Failed("${Keys.sokol_app_path} has no Keycode enum."))
		Err(BadKeycodeLine(line)) => return Err(Failed("${Keys.sokol_app_path} has a Keycode line that is not NAME = code: ${line}"))
	}
	Path.utf8(key_module_path).write_utf8!(Keys.key_module(keys))?
	Path.utf8(key_table_path).write_utf8!(Keys.key_table(keys))
}

font_table! : () => Try({}, _)
font_table! = || {
	Stdout.line!("== font-table: ${FontTable.baked_path} -> ${FontTable.module_path}")?
	source = Path.utf8(FontTable.baked_path).read_utf8!()?
	metrics = FontTable.parse_baked(source) ? |problem| Failed("${FontTable.baked_path}: ${font_table_problem(problem)}")
	Path.utf8(FontTable.module_path).write_utf8!(FontTable.font_module(metrics))
}

font_table_problem : [MissingConstant(Str), BadConstantLine(Str), BadFaceLine(Str), BadGlyphLine(Str), BadKernLine(Str), KernRange(Str), GlyphCount(U64), ExponentNumber(Str)] -> Str
font_table_problem = |problem| match problem {
	MissingConstant(name) => "${name} is missing."
	BadConstantLine(line) => "a constant is not NAME :: number or NAME :: f32(number): ${line}"
	BadFaceLine(line) => "a FONT_FACES line is not .Tag = {line_height = number, kern_start = number, kern_end = number}: ${line}"
	KernRange(name) => "FONT_KERNING does not hold the kern_start to kern_end of ${name}."
	BadGlyphLine(line) => "a FONT_GLYPHS line has no {advance = number,: ${line}"
	BadKernLine(line) => "a FONT_KERNING line is not {pair = hex, advance = number}: ${line}"
	GlyphCount(count) => "FONT_GLYPHS has ${count.to_str()} lines, not FONT_LAST - FONT_FIRST + 1 for each font."
	ExponentNumber(text) => "${text} is in exponent form, which the generator does not copy."
}

copy! : Copy => Try({}, _)
copy! = |file| Path.copy!(Path.utf8(file.from), Path.utf8(file.to))

inputs! : Target, Mode => Try({}, _)
inputs! = |target, mode| {
	Stdout.line!("== ${mode_name(mode)} inputs for ${target.roc_target}: the ${archive_mode(mode)} sokol and miniaudio archives")?
	Path.utf8(target.dir).create_all!()?
	for file in sokol_copies(target, mode) {
		copy!(file) ? |_| Failed("${file.from} is missing. Build it with sokol's build_clibs script for this OS.")
	}
	for file in clay_copies(target) {
		copy!(file) ? |_| Failed("${file.from} is missing. Run git submodule update --init.")
	}
	audio = miniaudio_copy(target, mode)
	copy!(audio) ? |_| Failed("${audio.from} is missing. Build it with the build-miniaudio script in scripts/ for this OS.")
	bc7 = bc7_copy(target)
	copy!(bc7) ? |_| Failed("${bc7.from} is missing. Build it with the build-basisu script in scripts/ for this OS.")
	for file in bc7_licence_copies(target) {
		copy!(file)?
	}
	match target.extra_inputs {
		MacSdk => {
			out = Cmd.new("xcrun").args(["clang", "-print-resource-dir"]).capture!()?
			copy!(compiler_rt_copy(out.trim(), target))
		}
		# roc scripts/tools.roc make-windows-import-libs writes these inputs, and they are committed.
		WindowsImportLibs => Ok({})
		# roc scripts/tools.roc make-linux-stubs writes these inputs, and they are committed.
		LinuxStubs => Ok({})
	}
}

expect parse(["inputs"]) == Ok([Inputs(Local)])
expect parse(["inputs", "--debug"]) == Ok([Inputs(Debug)])
expect parse(["inputs", "--release"]) == Ok([Inputs(Release)])
expect parse(["glue"]) == Ok([Glue])
expect parse(["host"]) == Ok([Host(Local, Tracked, NoSpans)])
expect parse(["host", "--spans"]) == Ok([Host(Local, Tracked, Spans)])
expect parse(["host", "--debug"]) == Ok([Host(Debug, Tracked, NoSpans)])
expect parse(["host", "--debug", "--spans"]) == Ok([Host(Debug, Tracked, Spans)])
expect parse(["host", "--debug", "--release"]) == Err(Usage)
expect parse(["host", "--release"]) == Ok([Host(Release, Untracked, NoSpans)])
expect parse(["host", "--release", "--spans"]) == Ok([Host(Release, Untracked, Spans)])
expect parse(["host", "--release", "--track-alloc"]) == Ok([Host(Release, Tracked, NoSpans)])
expect parse(["game", "cards"]) == Ok([Game("cards")])
expect parse(["editor"]) == Ok([Editor])
expect parse(["shaders"]) == Ok([Shaders])
expect parse(["all", "--debug"]) == Ok([Glue, FontTable, Host(Debug, Tracked, NoSpans), Inputs(Debug)].concat((parse(["all"]) ?? []).drop_first(4)))
expect parse(["all"]) == Ok([Glue, FontTable, Host(Local, Tracked, NoSpans), Inputs(Local), Game("cards"), Game("entity-game"), Game("pong"), Game("bridge-echo"), Game("glow"), Game("mask"), Game("widgets"), Game("clustered-lights"), Game("particles"), Game("environment-lighting"), Game("village"), Game("attach"), Game("inventory"), Game("farm"), Game("primitives"), Game("debug-draw"), Game("prefabs"), Game("streaming"), Game("animation"), Game("third-person"), Game("tutorial/00-start"), Game("tutorial/01-window"), Game("tutorial/02-character"), Game("tutorial/03-moving"), Game("tutorial/04-lights"), Game("tutorial/05-pickups"), Game("tutorial/06-door"), Game("tutorial/07-hud"), Game("tutorial/08-sound"), Game("tutorial/09-gamepad"), Game("tutorial/10-animation"), Editor])
expect parse(["all", "--release"]) == Ok([Glue, FontTable, Host(Release, Untracked, NoSpans), Inputs(Release), Game("cards"), Game("entity-game"), Game("pong"), Game("bridge-echo"), Game("glow"), Game("mask"), Game("widgets"), Game("clustered-lights"), Game("particles"), Game("environment-lighting"), Game("village"), Game("attach"), Game("inventory"), Game("farm"), Game("primitives"), Game("debug-draw"), Game("prefabs"), Game("streaming"), Game("animation"), Game("third-person"), Game("tutorial/00-start"), Game("tutorial/01-window"), Game("tutorial/02-character"), Game("tutorial/03-moving"), Game("tutorial/04-lights"), Game("tutorial/05-pickups"), Game("tutorial/06-door"), Game("tutorial/07-hud"), Game("tutorial/08-sound"), Game("tutorial/09-gamepad"), Game("tutorial/10-animation"), Editor])
expect game_binary("pong") == "pong"
expect target_for(mac).map_ok(|target| web_package_run(target, "tutorial/08-sound").args) == Ok(["scripts/rocco_web.py", "examples/tutorial/08-sound", "--out", "build/web/08-sound"])
expect game_binary("tutorial/01-window") == "01-window"
expect parse(["web-host"]) == Ok([WebHost(WebDebug)])
expect parse(["web-host", "--release"]) == Ok([WebHost(WebRelease)])
expect parse(["web", "tutorial/08-sound"]) == Ok([Web("tutorial/08-sound")])
expect parse(["web"]) == Err(Usage)
expect parse(["web-host", "--spans"]) == Err(Usage)
expect parse(["glue", "--release"]) == Err(Usage)
expect parse(["inputs", "--release", "--track-alloc"]) == Err(Usage)
expect parse(["host", "--track-alloc"]) == Err(Usage)
expect parse(["host", "--spans", "--release"]) == Err(Usage)
expect parse([]) == Err(Usage)
expect parse(["game"]) == Err(Usage)
expect parse(["host", "extra"]) == Err(Usage)
expect parse(["deploy"]) == Err(Usage)
expect parse(["bench", "model-size", "64"]) == Ok([Host(Release, Untracked, Spans), Inputs(Release), BenchGame("model-size"), BenchRun({ games: ["model-size"], ns: [64], mode: Headless })])
expect parse(["bench", "model-size"]) == Ok([Host(Release, Untracked, Spans), Inputs(Release), BenchGame("model-size"), BenchRun({ games: ["model-size"], ns: sweep_ns, mode: Headless })])
expect parse(["bench", "model-size-twin", "64"]) == Ok([BenchTwin("model-size-twin"), BenchRun({ games: ["model-size-twin"], ns: [64], mode: Headless })])
expect parse(["bench", "model-size-twin"]) == Ok([BenchTwin("model-size-twin"), BenchRun({ games: ["model-size-twin"], ns: sweep_ns, mode: Headless })])
expect parse(["bench", "draws", "--windowed"]) == Ok([Host(Release, Untracked, Spans), Inputs(Release), BenchGame("draws"), BenchRun({ games: ["draws"], ns: sweep_ns, mode: Windowed })])
expect parse(["bench", "draws", "4096", "--windowed"]) == Ok([Host(Release, Untracked, Spans), Inputs(Release), BenchGame("draws"), BenchRun({ games: ["draws"], ns: [4096], mode: Windowed })])
expect parse(["bench", "draws", "64", "--headless"]) == Err(Usage)
expect parse(["bench", "model-size", "0"]) == Err(Usage)
expect parse(["bench", "model-size", "many"]) == Err(Usage)
expect parse(["bench"]) == Err(Usage)

mac = { arch: Arm64, os: MacOS }

linux = { arch: X64, os: Linux }

windows = { arch: X64, os: Windows }

expect target_for(mac).map_ok(|target| target.roc_target) == Ok("arm64mac")
expect target_for(linux).map_ok(|target| target.roc_target) == Ok("x64glibc")
expect target_for(windows).map_ok(|target| target.roc_target) == Ok("x64win")
expect target_for({ arch: X64, os: MacOS }) == Err(UnsupportedMachine)
expect target_for({ arch: Arm64, os: Linux }) == Err(UnsupportedMachine)

expect glue_run == { program: "roc", args: ["glue", "--no-cache", "glue/OdinGlue.roc", "./engine", "platform/main.roc"], cwd: "." }

expect {
	run = target_for(mac).map_ok(|target| host_run(target, Local, Tracked, NoSpans))
	run == Ok({ program: "odin", args: ["build", "engine", "-build-mode:static", "-out:platform/targets/arm64mac/libhost.a", "-debug", "-o:speed", "-define:ROCCO_TRACK_ALLOC=true", "-vet", "-strict-style"], cwd: "." })
}

expect {
	run = target_for(mac).map_ok(|target| host_run(target, Debug, Tracked, NoSpans))
	run == Ok({ program: "odin", args: ["build", "engine", "-build-mode:static", "-out:platform/targets/arm64mac/libhost.a", "-debug", "-define:ROCCO_TRACK_ALLOC=true", "-vet", "-strict-style"], cwd: "." })
}

expect {
	run = target_for(mac).map_ok(|target| host_run(target, Release, Untracked, NoSpans))
	run == Ok({ program: "odin", args: ["build", "engine", "-build-mode:static", "-out:platform/targets/arm64mac/libhost.a", "-o:speed", "-vet", "-strict-style"], cwd: "." })
}

expect {
	run = target_for(mac).map_ok(|target| host_run(target, Release, Tracked, NoSpans))
	run == Ok({ program: "odin", args: ["build", "engine", "-build-mode:static", "-out:platform/targets/arm64mac/libhost.a", "-o:speed", "-define:ROCCO_TRACK_ALLOC=true", "-vet", "-strict-style"], cwd: "." })
}

expect {
	run = target_for(mac).map_ok(|target| host_run(target, Release, Untracked, Spans))
	run == Ok({ program: "odin", args: ["build", "engine", "-build-mode:static", "-out:platform/targets/arm64mac/libhost.a", "-o:speed", "-define:ROCCO_SPANS=true", "-vet", "-strict-style"], cwd: "." })
}

expect {
	# basic-cli names the Windows host host.lib, which is what lld-link looks for.
	out = target_for(windows).map_ok(|target| host_run(target, Debug, Tracked, NoSpans).args.get(3))
	out == Ok(Ok("-out:platform/targets/x64win/host.lib"))
}

expect {
	run = target_for(windows).map_ok(|target| host_run(target, Release, Untracked, NoSpans))
	run.map_ok(|r| r.args) == Ok(["build", "engine", "-build-mode:static", "-out:platform/targets/x64win/host.lib", "-no-crt", "-no-thread-local", "-o:speed", "-vet", "-strict-style", "-linker:msvc"])
}

expect target_for(linux).map_ok(|target| target.host_flags) == Ok([])

# The mode, the target and the fixup script are inputs of the host.
expect {
	record_of = |machine, mode| target_for(machine).map_ok(|target| host_record(target, host_run(target, mode, Tracked, NoSpans)))
	commands = [record_of(mac, Local), record_of(mac, Debug), record_of(mac, Release), record_of(windows, Local)].map(|record| record.map_ok(|r| r.command))
	all_unique(commands) and record_of(windows, Local).map_ok(|record| record.extra_files) == Ok(["scripts/host_fltused.py"])
}
expect target_for(linux).map_ok(|target| host_record(target, host_run(target, Local, Tracked, NoSpans)).stamp) == Ok("build/host/x64glibc.stamp")

expect target_for(mac).map_ok(host_fixups) == Ok([])
expect target_for(windows).map_ok(host_fixups) == Ok([{ program: "python", args: ["scripts/host_fltused.py", "platform/targets/x64win/host.lib"], cwd: "." }])

expect {
	run = target_for(mac).map_ok(|target| game_run(target, "examples/cards", "cards"))
	run == Ok({ program: "roc", args: ["build", "--target=arm64mac", "--output=./cards.bin", "main.roc"], cwd: "examples/cards" })
}

expect {
	out = target_for(windows).map_ok(|target| game_run(target, "examples/cards", "cards").args.get(2))
	out == Ok(Ok("--output=./cards.exe"))
}

expect {
	copies = target_for(mac).map_ok(|target| sokol_copies(target, Debug))
	copies.map_ok(|all| all.first()) == Ok(Ok({ from: "sokol-odin/sokol/app/sokol_app_macos_arm64_metal_debug.a", to: "platform/targets/arm64mac/sokol_app.a" }))
}

expect {
	copies = target_for(mac).map_ok(|target| sokol_copies(target, Release))
	copies.map_ok(|all| all.first()) == Ok(Ok({ from: "sokol-odin/sokol/app/sokol_app_macos_arm64_metal_release.a", to: "platform/targets/arm64mac/sokol_app.a" }))
}

expect {
	copies = target_for(linux).map_ok(|target| sokol_copies(target, Release))
	copies.map_ok(|all| all.last()) == Ok(Ok({ from: "sokol-odin/sokol/log/sokol_log_linux_x64_gl_release.a", to: "platform/targets/x64glibc/sokol_log.a" }))
}

expect target_for(mac).map_ok(|target| sokol_copies(target, Debug).len()) == Ok(4)
expect target_for(mac).map_ok(|target| sokol_copies(target, Local) == sokol_copies(target, Debug)) == Ok(Bool.True)
expect target_for(mac).map_ok(|target| miniaudio_copy(target, Local) == miniaudio_copy(target, Debug)) == Ok(Bool.True)

expect target_for(mac).map_ok(clay_copies) == Ok([{ from: "clay/bindings/odin/clay-odin/macos-arm64/clay.a", to: "platform/targets/arm64mac/clay.a" }])
expect target_for(linux).map_ok(clay_copies) == Ok([{ from: "clay/bindings/odin/clay-odin/linux/clay.a", to: "platform/targets/x64glibc/clay.a" }])
expect target_for(windows).map_ok(clay_copies) == Ok([{ from: "clay/bindings/odin/clay-odin/windows/clay.lib", to: "platform/targets/x64win/clay.lib" }])

expect target_for(mac).map_ok(|target| miniaudio_copy(target, Debug)) == Ok({ from: "build/miniaudio/miniaudio_macos_arm64_debug.a", to: "platform/targets/arm64mac/miniaudio.a" })
expect target_for(linux).map_ok(|target| miniaudio_copy(target, Release)) == Ok({ from: "build/miniaudio/miniaudio_linux_x64_release.a", to: "platform/targets/x64glibc/miniaudio.a" })
expect target_for(windows).map_ok(|target| miniaudio_copy(target, Release)) == Ok({ from: "build/miniaudio/miniaudio_windows_x64_release.lib", to: "platform/targets/x64win/miniaudio.lib" })

expect target_for(mac).map_ok(bc7_copy) == Ok({ from: "build/basisu/bc7_macos_arm64.a", to: "platform/targets/arm64mac/bc7.a" })
expect target_for(linux).map_ok(bc7_copy) == Ok({ from: "build/basisu/bc7_linux_x64.a", to: "platform/targets/x64glibc/bc7.a" })
expect target_for(windows).map_ok(bc7_copy) == Ok({ from: "build/basisu/bc7_windows_x64.lib", to: "platform/targets/x64win/bc7.lib" })
expect {
	copies = target_for(mac).map_ok(bc7_licence_copies)
	copies == Ok([{ from: "basis_universal/LICENSE", to: "platform/targets/arm64mac/bc7-LICENSE.txt" }, { from: "basis_universal/NOTICE", to: "platform/targets/arm64mac/bc7-NOTICE.txt" }])
}

expect {
	names = target_for(windows).map_ok(|target| sokol_copies(target, Debug).map(|file| file.to))
	names == Ok([
		"platform/targets/x64win/sokol_app.lib",
		"platform/targets/x64win/sokol_gfx.lib",
		"platform/targets/x64win/sokol_glue.lib",
		"platform/targets/x64win/sokol_log.lib",
	])
}

expect {
	copies = target_for(windows).map_ok(|target| sokol_copies(target, Release))
	copies.map_ok(|all| all.first()) == Ok(Ok({ from: "sokol-odin/sokol/app/sokol_app_windows_x64_d3d11_release.lib", to: "platform/targets/x64win/sokol_app.lib" }))
}

expect parse(["font"]) == Ok([Font, FontTable])
expect parse(["font-table"]) == Ok([FontTable])
expect font_run.args == ["run", "scripts/font_bake", "-out:build/font_bake", "--", "engine/font_baked.odin", "AtkinsonHyperlegible=scripts/fonts/AtkinsonHyperlegible-Regular.ttf", "JetBrainsMono=scripts/fonts/JetBrainsMono-Medium.ttf", "SpaceGrotesk=scripts/fonts/SpaceGrotesk-Medium.ttf"]

expect target_for(mac).map_ok(|target| target.extra_inputs) == Ok(MacSdk)
expect target_for(linux).map_ok(|target| target.extra_inputs) == Ok(LinuxStubs)
expect target_for(windows).map_ok(|target| target.extra_inputs) == Ok(WindowsImportLibs)

expect {
	# The Linux image mounts the checkout, so the Mac binary must survive a Linux build.
	out = target_for(linux).map_ok(|target| game_run(target, "examples/entity-game", "entity-game").args.get(2))
	out == Ok(Ok("--output=./entity-game_linux.bin"))
}

expect {
	copy = target_for(mac).map_ok(|target| compiler_rt_copy("/Xcode/usr/lib/clang/21", target))
	copy == Ok({ from: "/Xcode/usr/lib/clang/21/lib/darwin/libclang_rt.osx.a", to: "platform/targets/arm64mac/libclang_rt.osx.a" })
}

expect parse(["keys"]) == Ok([Keys])

expect parse(["target"]) == Ok([Target])
expect target_for(mac).map_ok(target_lines) == Ok("target=arm64mac\nsuffix=.bin\nhost_lib=platform/targets/arm64mac/libhost.a\nodin_linker=")
expect target_for(linux).map_ok(target_lines) == Ok("target=x64glibc\nsuffix=_linux.bin\nhost_lib=platform/targets/x64glibc/libhost.a\nodin_linker=")
expect target_for(windows).map_ok(target_lines) == Ok("target=x64win\nsuffix=.exe\nhost_lib=platform/targets/x64win/host.lib\nodin_linker=msvc")

expect {
	planned = target_for(mac).map_ok(|target| bench_run(target, "model-size", Headless, 64, "model-size-64-p2.csv", "/repo"))
	planned
		== Ok({
			run: { program: "/repo/bench/model-size/model-size.bin", args: ["64"], cwd: "bench/model-size" },
			env: [("ROCCO_HEADLESS", "1"), ("ROCCO_SEED", "0"), ("ROCCO_EXIT_AFTER_FRAMES", "2120"), ("ROCCO_SPANS_CSV", "/repo/bench/out/model-size/model-size-64-p2.csv")],
		})
}

expect {
	planned = target_for(mac).map_ok(|target| bench_heap_run(target, "model-size", 64, "/repo").env)
	planned
		== Ok([
			("ROCCO_HEADLESS", "1"),
			("ROCCO_SEED", "0"),
			("ROCCO_EXIT_AFTER_FRAMES", "2120"),
			("ROCCO_SPANS_CSV", "/repo/bench/out/model-size/model-size-64-heap.csv"),
			("ROCCO_ALLOC_REPORT", "1"),
		])
}

expect bench_csv({ game: "model-size", n: 1024, process: 3 }) == "model-size-1024-p3.csv"

expect {
	meta = target_for(mac).map_ok(|target| bench_meta(target, { game: "model-size", mode: Headless, n: 64, git_hash: "abc123", shuffle_seed: 7, machine: "{\"slug\": \"apple-m5\"}\n" }))
	match meta {
		Ok(text) =>
			text.contains("\"n\": 64,")
				and text.contains("\"git_hash\": \"abc123\",")
				and text.contains("\"odin_debug\": false,")
				and text.contains("\"roc_heap\": \"header\",")
				and text.contains("\"processes\": 5,")
				and text.contains("\"csvs\": [\"model-size-64-p1.csv\", \"model-size-64-p2.csv\", \"model-size-64-p3.csv\", \"model-size-64-p4.csv\", \"model-size-64-p5.csv\"],")
				and text.contains("\"heap_log\": \"model-size-64.heap.log\",")
				and text.contains("\"shuffle_seed\": 7,")
				and text.contains("\"machine\": {\"slug\": \"apple-m5\"}\n}")
				and text.contains("\"mode\": \"headless\",")
				and text.contains("\"-define:ROCCO_SPANS=true\"")
		Err(_) => Bool.False
	}
}

expect {
	meta = target_for(mac).map_ok(|target| bench_meta(target, { game: "model-size-twin", mode: Headless, n: 64, git_hash: "abc123", shuffle_seed: 7, machine: "{}" }))
	match meta {
		Ok(text) =>
			text.contains("\"host\": [\"build\", \"bench/model-size-twin\"")
				and text.contains("\"game\": []")
				and text.contains("\"odin_debug\": false,")
		Err(_) => Bool.False
	}
}

expect sweep_ns.len() == 9 and sweep_ns.first() == Ok(64) and sweep_ns.last() == Ok(16384)

# Every process of every game and N runs once, whatever the order.
expect {
	order = sweep_order(["a", "b"], [64, 128], 99)
	all = ["a", "b"].join_map(|game| [64, 128].join_map(|n| bench_processes.map(|process| { game, n, process })))
	order.len() == 20 and all.all(|p| order.contains(p))
}

# The games share one order: the first half is not all one game.
expect {
	first_half = sweep_order(["a", "b"], [64, 128], 99).take_first(10)
	first_half.any(|p| p.game == "a") and first_half.any(|p| p.game == "b")
}

expect sweep_order(["a"], sweep_ns, 1) == sweep_order(["a"], sweep_ns, 1)
expect sweep_order(["a"], sweep_ns, 1) != sweep_order(["a"], sweep_ns, 2)
expect shuffle([1, 2, 3, 4, 5, 6, 7, 8], 5) != [1, 2, 3, 4, 5, 6, 7, 8]
expect shuffle([], 5) == []

expect {
	planned = target_for(mac).map_ok(|target| bench_run(target, "draws", Windowed, 8192, "draws-8192-p1.csv", "/repo").env)
	planned == Ok([("ROCCO_LOCKSTEP", "1"), ("ROCCO_SEED", "0"), ("ROCCO_EXIT_AFTER_FRAMES", "2120"), ("ROCCO_SPANS_CSV", "/repo/bench/out/draws/draws-8192-p1.csv")])
}

expect {
	meta = target_for(mac).map_ok(|target| bench_meta(target, { game: "draws", mode: Windowed, n: 8192, git_hash: "abc123", shuffle_seed: 7, machine: "{}" }))
	meta.map_ok(|text| text.contains("\"mode\": \"lockstep\",")) == Ok(Bool.True)
}

expect parse(["bench", "ui", "--windowed"]) == Ok([Host(Release, Untracked, Spans), Inputs(Release), BenchGame("ui"), BenchRun({ games: ["ui"], ns: sweep_ns, mode: Windowed })])

# A windowed sweep still takes the Roc heap counters Headless.
expect target_for(mac).map_ok(|target| bench_heap_run(target, "ui", 64, "/repo").env.first()) == Ok(Ok(("ROCCO_HEADLESS", "1")))

# The Seed in the environment of a bench process is the Seed in its run.json.
expect {
	checked = target_for(mac).map_ok(
		|target| {
			env = bench_run(target, "model-size", Headless, 64, "model-size-64-p1.csv", "/repo").env
			meta = bench_meta(target, { game: "model-size", mode: Headless, n: 64, git_hash: "abc123", shuffle_seed: 7, machine: "{}" })
			env.contains(("ROCCO_SEED", bench_seed.to_str())) and meta.contains("\"seed\": ${bench_seed.to_str()},")
		},
	)
	checked == Ok(Bool.True)
}

expect {
	steps = parse(["bench", "model-size,model-size-twin,colliders", "64", "128"])
	steps
		== Ok([
			Host(Release, Untracked, Spans),
			Inputs(Release),
			BenchGame("model-size"),
			BenchTwin("model-size-twin"),
			BenchGame("colliders"),
			BenchRun({ games: ["model-size", "model-size-twin", "colliders"], ns: [64, 128], mode: Headless }),
		])
}

expect parse(["bench", "draws,ui", "--windowed"]) == Ok([Host(Release, Untracked, Spans), Inputs(Release), BenchGame("draws"), BenchGame("ui"), BenchRun({ games: ["draws", "ui"], ns: sweep_ns, mode: Windowed })])
expect parse(["bench", "model-size-twin,colliders-twin", "64"]) == Ok([BenchTwin("model-size-twin"), BenchTwin("colliders-twin"), BenchRun({ games: ["model-size-twin", "colliders-twin"], ns: [64], mode: Headless })])
expect parse(["bench", "model-size,", "64"]) == Err(Usage)
expect parse(["bench", "model-size,model-size"]) == Err(Usage)
expect parse(["bench", "model-size", "64", "64"]) == Err(Usage)
expect parse(["bench", "model-size", "--windowed", "64"]) == Err(Usage)

expect {
	run = target_for(windows).map_ok(|target| twin_run(target, "model-size-twin"))
	run.map_ok(|r| r.args) == Ok(["build", "bench/model-size-twin", "-out:bench/model-size-twin/model-size-twin.exe", "-o:speed", "-define:ROCCO_SPANS=true", "-vet", "-strict-style", "-linker:msvc"])
}

expect {
	run = target_for(mac).map_ok(|target| twin_run(target, "model-size-twin"))
	run.map_ok(|r| r.args) == Ok(["build", "bench/model-size-twin", "-out:bench/model-size-twin/model-size-twin.bin", "-o:speed", "-define:ROCCO_SPANS=true", "-vet", "-strict-style"])
}

expect parse(["docs"]) == Ok([Docs(Write)])
expect parse(["docs", "--check"]) == Ok([Docs(Check)])
expect parse(["docs", "--write"]) == Err(Usage)
expect parse(["docs", "--check", "extra"]) == Err(Usage)

expect
	api_packages.map(|api| api_docs_run(api).args)
		== [
			["docs", "platform/main.roc", "--output=build/docs/platform"],
			["docs", "packages/linalg/main.roc", "--output=build/docs/linalg"],
			["docs", "packages/mesh/main.roc", "--output=build/docs/mesh"],
			["docs", "packages/ui/main.roc", "--output=build/docs/ui"],
			["docs", "packages/camera/main.roc", "--output=build/docs/camera"],
			["docs", "packages/collide/main.roc", "--output=build/docs/collide"],
			["docs", "packages/controller/main.roc", "--output=build/docs/controller"],
			["docs", "packages/stream/main.roc", "--output=build/docs/stream"],
		]
