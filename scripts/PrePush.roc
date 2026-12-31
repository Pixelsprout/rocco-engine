import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdin
import pf.Stdout
import pf.System
import lib.Text

PrePush := [].{
	usage =
		\\usage: roc scripts/tools.roc pre-push [<base> | --hook]
		\\
		\\Runs the checks that catch CI failures before a push, on the files that
		\\changed since <base> (default origin/main). With --hook, it reads the
		\\pushed refs that Git writes to standard input. .githooks/pre-push runs
		\\it that way.
		\\
		\\  - No CI workflow names spikes/.
		\\  - No changed file under docs/evidence/ is over 1 MiB.
		\\  - No Odin test but test_temp_dir calls os.make_directory_temp.
		\\  - When an .odin file changed, odin check passes on each Odin package
		\\    for each CI target.
		\\  - On macOS, when the engine, the platform or an archive input changed,
		\\    the archives build and a game links.
		\\  - When a package or the Roc pin changed, the package tests pass.
		\\  - When a file in basis_universal/ changed, it is equal to upstream.
		\\  - When a .roc file or scripts/roc-lint-allow.txt changed, roc-lint passes.
		\\
		\\The checks read the working tree, not the pushed commits. Skip them once
		\\with git push --no-verify.
		\\
		\\Exit status: 0 when every check passed, 1 when a check failed, 2 when a
		\\command could not start.

	Options : { changes : [Hook, Since(Str)] }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[] => Ok({ changes: Since("origin/main") })
		["--hook"] => Ok({ changes: Hook })
		[base] if !base.starts_with("-") => Ok({ changes: Since(base) })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match check!(options) {
		Ok({}) => {
			Stdout.line!("pre-push: checks passed") ?? {}
			Ok({})
		}
		Err(Refused(lines)) => {
			for line in lines {
				Stderr.line!("pre-push: ${line}") ?? {}
			}
			Err(Exit(1))
		}
		Err(CommandFailed(text)) => {
			Stderr.line!("pre-push: ${text} failed") ?? {}
			Err(Exit(1))
		}
		Err(GitFailed(text)) => {
			Stderr.line!("pre-push: ${text}") ?? {}
			Err(Exit(1))
		}
		Err(CmdErr(err)) => {
			Stderr.line!("pre-push: ${err.to_str()}") ?? {}
			Err(Exit(2))
		}
		Err(other) => {
			Stderr.line!("pre-push: ${Str.inspect(other)}") ?? {}
			Err(Exit(2))
		}
	}
}

Push : { tip : Str, start : [ForkPoint, OldTip(Str)] }

Check : [CheckBasisu, CheckOdin, LintRoc, LinkGame([RebuildArchives, KeepArchives]), TestPackages]

Command : { program : Str, args : List(Str) }

zero_sha = "0000000000000000000000000000000000000000"

evidence_limit : U64
evidence_limit = 1048576

archive_inputs = ["sokol-odin", "miniaudio", "basis_universal", "scripts/macos/", "scripts/miniaudio/", "scripts/basisu/"]

link_inputs = List.join([archive_inputs, ["engine/", "platform/", "glue", "clay", "scripts/build.roc", "scripts/HostStamp.roc"]])

ci_targets = ["darwin_arm64", "linux_amd64", "windows_amd64"]

check! : PrePush.Options => Try({}, _)
check! = |options| {
	if !is_pinned!() {
		Stderr.line!("pre-push: odin or roc differs from the CI pins. Run: sh scripts/toolchain.sh check")?
	}
	changed = changed_files!(options.changes)?
	check_spikes!()?
	check_evidence!(changed)?
	check_test_folders!()?
	os = match System.target!().os() {
		MacOS(_) => MacOS
		Linux(_) | Windows(_) => Other
	}
	for check in checks_for({ changed, os }) {
		match check {
			CheckOdin => {
				for command in odin_checks(lines_of(read_git!(["ls-files", "*.odin"])?)) {
					run_command!(command)?
				}
			}
			LinkGame(archives) => {
				if archives == RebuildArchives {
					run_command!({ program: "sh", args: ["scripts/macos/build-sokol.sh"] })?
					run_command!({ program: "sh", args: ["scripts/macos/build-miniaudio.sh"] })?
					run_command!({ program: "sh", args: ["scripts/macos/build-basisu.sh"] })?
				}
				run_command!({ program: "roc", args: ["scripts/build.roc", "host"] })?
				run_command!({ program: "roc", args: ["scripts/build.roc", "inputs"] })?
				match run_command!({ program: "roc", args: ["scripts/build.roc", "game", "tutorial/01-window"] }) {
					Ok({}) => {}
					Err(CommandFailed(_)) => return Err(Refused(["the game link failed. CI's macOS job fails the same way."]))
					Err(other) => return Err(other)
				}
			}
			CheckBasisu => run_command!({ program: "roc", args: ["scripts/tools.roc", "basisu-check"] })?
			LintRoc => run_command!({ program: "roc", args: ["scripts/tools.roc", "roc-lint"] })?
			TestPackages => run_command!({ program: "roc", args: ["scripts/tools.roc", "test", "--packages"] })?
		}
	}
	Ok({})
}

is_pinned! : () => Bool
is_pinned! = || match Cmd.new("sh").args(["scripts/toolchain.sh", "check"]).run!() {
	Ok(output) => output.status == Exited(0)
	Err(_) => False
}

# The hook diffs each pushed tip against the remote's old tip. A new branch
# starts where it left origin/main. With no base to diff against, every
# tracked file counts as changed.
changed_files! : [Hook, Since(Str)] => Try(List(Str), _)
changed_files! = |changes| match changes {
	Since(base) => Ok(lines_of(read_git!(["diff", "--name-only", "${base}...HEAD"])?))
	Hook => {
		input = Str.from_utf8_lossy(Stdin.read_to_end!()?)
		var $changed = []
		for push in pushes(lines_of(input)) {
			start = match push.start {
				OldTip(sha) => Ok(sha)
				ForkPoint => read_git!(["merge-base", "origin/main", push.tip])
			}
			args = match start {
				Ok(base) => if (is_git_ok!(["cat-file", "-e", base.trim()])) ["diff", "--name-only", base.trim(), push.tip] else ["ls-files"]
				Err(_) => ["ls-files"]
			}
			$changed = List.join([$changed, lines_of(read_git!(args)?)])
		}
		Ok($changed)
	}
}

pushes : List(Str) -> List(Push)
pushes = |lines| lines.keep_oks(
	|line| match line.split_on(" ") {
		[_, tip, _, old_tip] if tip != zero_sha => Ok({ tip, start: if (old_tip == zero_sha) ForkPoint else OldTip(old_tip) })
		_ => Err(NotPushed)
	},
)

# A spike is temporary, so CI must not build it. spikes/README.md gives the rule.
check_spikes! : () => Try({}, _)
check_spikes! = || {
	folder = ".github/workflows"
	var $found = []
	for entry in Path.utf8(folder).list!()? {
		name = match entry.filename() {
			Ok(filename) => filename.display()
			Err(_) => ""
		}
		if name.ends_with(".yml") {
			file = "${folder}/${name}"
			$found = List.join([$found, spike_lines({ file, text: Path.utf8(file).read_utf8!()? })])
		}
	}
	if $found.is_empty() {
		Ok({})
	} else {
		for line in $found {
			Stderr.line!(line)?
		}
		Err(Refused(["a CI workflow names spikes/. Move the check out of the spike first."]))
	}
}

spike_lines : { file : Str, text : Str } -> List(Str)
spike_lines = |{ file, text }| {
	var $found = []
	var $number = 0.U64
	for line in Text.lines(text) {
		$number = $number + 1
		if line.contains("spikes/") {
			$found = $found.append("${file}:${$number.to_str()}:${line}")
		}
	}
	$found
}

# Raw evidence belongs in a release asset, not in git. docs/evidence/README.md
# gives the rule.
check_evidence! : List(Str) => Try({}, _)
check_evidence! = |changed| {
	var $too_big = []
	for file in changed {
		path = Path.utf8(file)
		if file.starts_with("docs/evidence/") and !$too_big.contains(file) and (path.is_file!() ?? False) {
			if path.size_in_bytes!()? > evidence_limit {
				$too_big = $too_big.append(file)
			}
		}
	}
	if $too_big.is_empty() {
		Ok({})
	} else {
		Err(Refused(["these evidence files are over 1 MiB: ${Str.join_with($too_big, " ")}", "upload them as a release asset and link them. See docs/evidence/README.md."]))
	}
}

test_folder_helper = "engine/mesh_load_test.odin"

# Every Odin test starts with the same random seed, so two tests that run at
# once can get one name. Windows then refuses the second folder.
check_test_folders! : () => Try({}, _)
check_test_folders! = || {
	var $found = []
	for file in lines_of(read_git!(["ls-files", "*_test.odin"])?) {
		path = Path.utf8(file)
		if path.is_file!() ?? False {
			$found = List.join([$found, shared_folder_lines({ file, text: path.read_utf8!()? })])
		}
	}
	if $found.is_empty() {
		Ok({})
	} else {
		for line in $found {
			Stderr.line!(line)?
		}
		Err(Refused(["a test calls os.make_directory_temp. Use test_temp_dir from ${test_folder_helper}, which gives each test its own folder."]))
	}
}

# The helper's file has the one call that is right.
shared_folder_lines : { file : Str, text : Str } -> List(Str)
shared_folder_lines = |{ file, text }| {
	calls = Text.lines(text).map_with_index(|line, index| { line, number: index + 1 }).keep_if(|{ line, .. }| line.contains("make_directory_temp("))
	extra = if (file == test_folder_helper) calls.drop_first(1) else calls
	extra.map(|{ line, number }| "${file}:${number.to_str()}:${line}")
}

checks_for : { changed : List(Str), os : [MacOS, Other] } -> List(Check)
checks_for = |{ changed, os }| {
	touches = |covers| changed.any(covers)
	starts_with_any = |prefixes| |file| prefixes.any(|prefix| file.starts_with(prefix))
	basisu = if (touches(|file| file.starts_with("basis_universal/"))) [CheckBasisu] else []
	odin = if (touches(|file| file.ends_with(".odin"))) [CheckOdin] else []
	roc_lint = if (touches(|file| file.ends_with(".roc") or file == "scripts/roc-lint-allow.txt")) [LintRoc] else []
	# Games link against the committed macOS sysroot, which lacks some libc
	# symbols, such as snprintf. CI builds every archive fresh. A local archive
	# built before its sources changed can hide a link error, so rebuild it.
	link =
		if os == MacOS and touches(starts_with_any(link_inputs)) {
			[LinkGame(if (touches(starts_with_any(archive_inputs))) RebuildArchives else KeepArchives)]
		} else {
			[]
		}
	# The Dockerfile holds the Roc pin, and the text corpus test writes
	# packages/ui/TextCorpus.roc.
	package_changed = touches(starts_with_any(["packages/", "editor/"]))
	input_changed = touches(|file| file == "scripts/linux/Dockerfile" or file == "engine/text_corpus_test.odin")
	package_tests = if (package_changed or input_changed) [TestPackages] else []
	List.join([basisu, odin, roc_lint, link, package_tests])
}

odin_checks : List(Str) -> List(Command)
odin_checks = |odin_files| {
	var $odin_packages = []
	for file in odin_files {
		folder = match file.split_on("/").drop_last(1) {
			[] => "."
			parts => Str.join_with(parts, "/")
		}
		if !$odin_packages.contains(folder) {
			$odin_packages = $odin_packages.append(folder)
		}
	}
	$odin_packages.join_map(
		|odin_package| {
			rule = odin_rule(odin_package)
			base = List.join([["check", odin_package, "-no-entry-point", "-vet", "-strict-style"], rule.defines])
			match rule.builds {
				Native => [{ program: "odin", args: base }]
				Cross(target_names) => target_names.map(|target| { program: "odin", args: base.append("-target:${target}") })
			}
		},
	)
}

# A file such as platform_linux.odin compiles only for its own OS, so each
# package is checked for every CI target unless its rule says otherwise.
odin_rule : Str -> { builds : [Native, Cross(List(Str))], defines : List(Str) }
odin_rule = |odin_package| match odin_package {
	# font_bake is a local tool. It links vendor:stb, which the Odin release
	# ships prebuilt only for the OS it runs on.
	"scripts/font_bake" => { builds: Native, defines: [] }
	# The fixture is Windows only, and engine.g_gpu_timing exists only with
	# this define. CI builds it the same way.
	"scripts/gpu-timing-check" => { builds: Cross(["windows_amd64"]), defines: ["-define:ROCCO_D3D_GPU_TIMING=true"] }
	# The web host builds these for wasm32, so check that target too.
	"engine" | "engine/arenas" | "engine/system" => { builds: Cross(ci_targets.append("freestanding_wasm32")), defines: [] }
	_ => { builds: Cross(ci_targets), defines: [] }
}

command_line : Command -> Str
command_line = |command| Str.join_with(List.join([[command.program], command.args]), " ")

run_command! : Command => Try({}, _)
run_command! = |command| {
	text = command_line(command)
	Stdout.line!("== ${text}")?
	match Cmd.new(OsStr.from_str(command.program)).args(command.args.map(OsStr.from_str)).call!() {
		Ok({}) => Ok({})
		Err(BadExitStatus(_)) => Err(CommandFailed(text))
		Err(other) => Err(other)
	}
}

# Git's own message stays out of the output when the command may fail on purpose.
read_git! : List(Str) => Try(Str, [GitFailed(Str)])
read_git! = |args| {
	failed = |detail| GitFailed("git ${Str.join_with(args, " ")}: ${detail}")
	output = Cmd.new("git").args(args.map(OsStr.from_str)).run!() ? |err| failed(Str.inspect(err))
	match output.status {
		Exited(0) => Ok(output.stdout_utf8_lossy())
		_ => Err(failed(output.stderr_utf8_lossy().trim()))
	}
}

is_git_ok! : List(Str) => Bool
is_git_ok! = |args| read_git!(args).is_ok()

lines_of : Str -> List(Str)
lines_of = |text| Text.lines(text).keep_if(|line| line != "")

## With no arguments it checks the changes since origin/main.
expect PrePush.parse([]) == Ok({ changes: Since("origin/main") })

## A base names where the changes start.
expect PrePush.parse(["main~3"]) == Ok({ changes: Since("main~3") })

## The hook reads the pushed refs from standard input.
expect PrePush.parse(["--hook"]) == Ok({ changes: Hook })

## A second base, a base with --hook and an unknown option are usage errors.
expect {
	actual =
		\\two bases: ${Str.inspect(PrePush.parse(["a", "b"]))}
		\\hook and base: ${Str.inspect(PrePush.parse(["--hook", "a"]))}
		\\unknown option: ${Str.inspect(PrePush.parse(["--verbose"]))}
	expected =
		\\two bases: Err(Usage)
		\\hook and base: Err(Usage)
		\\unknown option: Err(Usage)
	actual == expected
}

## Each pushed ref gives its new tip and where its changes start. A deleted ref gives nothing.
expect {
	lines = [
		"refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main 2222222222222222222222222222222222222222",
		"refs/heads/topic 3333333333333333333333333333333333333333 refs/heads/topic ${zero_sha}",
		"(delete) ${zero_sha} refs/heads/old 4444444444444444444444444444444444444444",
	]
	expected = [
		{ tip: "1111111111111111111111111111111111111111", start: OldTip("2222222222222222222222222222222222222222") },
		{ tip: "3333333333333333333333333333333333333333", start: ForkPoint },
	]
	pushes(lines) == expected
}

## Each workflow line that names spikes/ is shown as grep -n shows it.
expect {
	text =
		\\jobs:
		\\  run: roc spikes/canopy/main.roc
		\\  run: roc examples/pong/main.roc
		\\  # spikes/ never run here
	spike_lines({ file: ".github/workflows/ci.yml", text }) == [".github/workflows/ci.yml:2:  run: roc spikes/canopy/main.roc", ".github/workflows/ci.yml:4:  # spikes/ never run here"]
}

## A test may not make its own temporary folder. The helper has one call.
expect {
	call = "	dir, err := os.make_directory_temp(\"\", pattern, context.temp_allocator)"
	lines = |file, text| shared_folder_lines({ file, text })
	(lines("engine/a_test.odin", "x\n${call}"), lines(test_folder_helper, call), lines(test_folder_helper, "${call}\n${call}").len()) == (["engine/a_test.odin:2:${call}"], [], 1)
}

## Each check runs only when a file it covers changed.
expect {
	on_mac = |changed| Str.inspect(checks_for({ changed, os: MacOS }))
	actual =
		\\odin: ${on_mac(["engine/draw.odin"])}
		\\platform roc: ${on_mac(["platform/main.roc"])}
		\\submodule: ${on_mac(["sokol-odin"])}
		\\build script: ${on_mac(["scripts/build.roc"])}
		\\host stamp: ${on_mac(["scripts/HostStamp.roc"])}
		\\miniaudio script: ${on_mac(["scripts/miniaudio/miniaudio.c"])}
		\\bc7 script: ${on_mac(["scripts/basisu/rocco_bc7.cpp"])}
		\\bc7 library: ${on_mac(["basis_universal/transcoder/basisu_transcoder.cpp"])}
		\\package: ${on_mac(["packages/ui/main.roc"])}
		\\editor: ${on_mac(["editor/Shell.roc"])}
		\\text corpus: ${on_mac(["engine/text_corpus_test.odin"])}
		\\pins: ${on_mac(["scripts/linux/Dockerfile"])}
		\\web pins: ${on_mac(["scripts/linux/Dockerfile.web"])}
		\\docs: ${on_mac(["docs/ROADMAP.md"])}
		\\allowed findings: ${on_mac(["scripts/roc-lint-allow.txt"])}
	expected =
		\\odin: [CheckOdin, LinkGame(KeepArchives)]
		\\platform roc: [LintRoc, LinkGame(KeepArchives)]
		\\submodule: [LinkGame(RebuildArchives)]
		\\build script: [LintRoc, LinkGame(KeepArchives)]
		\\host stamp: [LintRoc, LinkGame(KeepArchives)]
		\\miniaudio script: [LinkGame(RebuildArchives)]
		\\bc7 script: [LinkGame(RebuildArchives)]
		\\bc7 library: [CheckBasisu, LinkGame(RebuildArchives)]
		\\package: [LintRoc, TestPackages]
		\\editor: [LintRoc, TestPackages]
		\\text corpus: [CheckOdin, LinkGame(KeepArchives), TestPackages]
		\\pins: [TestPackages]
		\\web pins: []
		\\docs: []
		\\allowed findings: [LintRoc]
	actual == expected
}

## Only macOS links a game.
expect checks_for({ changed: ["engine/draw.odin", "miniaudio"], os: Other }) == [CheckOdin]

## Each Odin package is checked once for each CI target, with the exceptions in its own rule.
expect {
	files = [
		"engine/arenas/arena.odin",
		"engine/draw.odin",
		"engine/text.odin",
		"examples/pong/host.odin",
		"scripts/font_bake/main.odin",
		"scripts/gpu-timing-check/main.odin",
	]
	actual = Str.join_with(odin_checks(files).map(command_line), "\n")
	expected =
		\\odin check engine/arenas -no-entry-point -vet -strict-style -target:darwin_arm64
		\\odin check engine/arenas -no-entry-point -vet -strict-style -target:linux_amd64
		\\odin check engine/arenas -no-entry-point -vet -strict-style -target:windows_amd64
		\\odin check engine/arenas -no-entry-point -vet -strict-style -target:freestanding_wasm32
		\\odin check engine -no-entry-point -vet -strict-style -target:darwin_arm64
		\\odin check engine -no-entry-point -vet -strict-style -target:linux_amd64
		\\odin check engine -no-entry-point -vet -strict-style -target:windows_amd64
		\\odin check engine -no-entry-point -vet -strict-style -target:freestanding_wasm32
		\\odin check examples/pong -no-entry-point -vet -strict-style -target:darwin_arm64
		\\odin check examples/pong -no-entry-point -vet -strict-style -target:linux_amd64
		\\odin check examples/pong -no-entry-point -vet -strict-style -target:windows_amd64
		\\odin check scripts/font_bake -no-entry-point -vet -strict-style
		\\odin check scripts/gpu-timing-check -no-entry-point -vet -strict-style -define:ROCCO_D3D_GPU_TIMING=true -target:windows_amd64
	actual == expected
}
