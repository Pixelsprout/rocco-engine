import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout

RocPatches := [].{
	usage =
		\\usage: roc scripts/tools.roc roc-patches apply <out dir> [--roc-src <dir>]
		\\       roc scripts/tools.roc roc-patches check [--roc-src <dir>]
		\\
		\\apply copies the pinned Roc source into <out dir> and applies every patch
		\\in tour/roc-patches/ in name order. check does the same in a temporary
		\\folder, and checks that platform/main.roc pins ROC_PIN. Both fail on the
		\\first patch that does not apply. Without --roc-src, the pinned commit
		\\(ROC_COMMIT in scripts/linux/Dockerfile) is downloaded once into
		\\build/roc-src/.
		\\
		\\  --roc-src   an unpatched Roc tree at the pin, instead of the download

	Options : { command : [Apply(Str), Check], roc_src : [Download, Local(Str)] }

	patch_dir : Path.Path
	patch_dir = Path.utf8("tour/roc-patches")

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| parse_from(args, { command: Unset, roc_src: Download })

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match apply_or_check!(options) {
		Ok({}) => Ok({})
		Err(problem) => {
			Stderr.line!("roc-patches: ${describe(problem)}") ?? {}
			Err(Exit(1))
		}
	}

	## The value of an `ARG <name>=` line in scripts/linux/Dockerfile.
	pin! : Str => Try(Str, [NoPin(Str), PathErr(_, Path.Path)])
	pin! = |name| find_pin(Path.utf8(dockerfile).read_utf8!()?, name)

	## The names of the .patch files in a folder, in apply order. Fails when a
	## patch has no Upstream: line in its header.
	patches! : Path.Path => Try(List(Str), _)
	patches! = |dir| {
		var $names = []
		for entry in dir.list!()? {
			$names = $names.append(entry.filename()?.display())
		}
		sorted = patch_names($names) ? |NoPatches| NoPatches(dir.display())
		for name in sorted {
			check_header(name, dir.join(name).read_utf8!()?)?
		}
		Ok(sorted)
	}

	## Replaces out with a copy of roc_src and applies each patch in patch_dir.
	copy_and_apply! : { roc_src : Path.Path, out : Path.Path, patch_dir : Path.Path } => Try({}, _)
	copy_and_apply! = |{ roc_src, out, patch_dir: dir }| {
		names = patches!(dir)?
		if out.exists!()? {
			out.delete_all!()?
		}
		roc_src.copy_dir_with!(out, { symlinks: Preserve, destination: RequireNew })?
		target = out.absolute!()?
		# The ceiling stops git from treating an enclosing repository as the
		# target, which would apply the patch relative to that repository's root.
		ceiling = match target.parent() {
			Ok(parent) => parent
			Err(NoParent) => crash "RocPatches.copy_and_apply!: the out dir is a root"
		}
		patch_root = dir.absolute!()?
		for name in names {
			patch = patch_root.join(name).to_os_str()
			for flags in [["--check"], []] {
				output = Cmd.new("git")
					.args(List.join([["apply"], flags, [patch]]))
					.cwd(target)
					.env("GIT_CEILING_DIRECTORIES", ceiling.to_os_str())
					.run!()?
				if output.status != Exited(0) {
					return Err(DoesNotApply({ name, detail: output.stderr_utf8_lossy().trim() }))
				}
			}
			Stdout.line!("applied ${name}")?
		}
		Ok({})
	}

	## The unpatched Roc tree at ROC_COMMIT, downloaded into build/roc-src/ once.
	pinned_roc_source! : () => Try(Path.Path, _)
	pinned_roc_source! = || {
		commit = check_commit(pin!("ROC_COMMIT")?)?
		src = source_cache.join(commit)
		if src.join("build.zig").is_file!()? {
			return Ok(src)
		}
		source_cache.create_all!()?
		partial = source_cache.join("${commit}.partial")
		if partial.exists!()? {
			partial.delete_all!()?
		}
		partial.create_all!()?
		archive = source_cache.join("${commit}.tar.gz")
		url = "https://codeload.github.com/roc-lang/roc/tar.gz/${commit}"
		Stdout.line!("== ${url}")?
		download!(url, archive)?
		Cmd.new("tar").args(["-xzf", archive.to_os_str(), "-C", partial.to_os_str()]).call!()?
		archive.delete!()?
		match partial.list!()? {
			[top] => top.rename!(src)?
			entries => return Err(NotOneTopFolder({ archive: url, entries: entries.len() }))
		}
		partial.delete_empty!()?
		Ok(src)
	}
}

dockerfile = "scripts/linux/Dockerfile"

platform_header = "platform/main.roc"

source_cache : Path.Path
source_cache = Path.utf8("build/roc-src")

apply_or_check! : RocPatches.Options => Try({}, _)
apply_or_check! = |options| {
	roc_src = match options.roc_src {
		Local(dir) => Path.utf8(dir)
		Download => RocPatches.pinned_roc_source!()?
	}
	match options.command {
		Apply(out) => RocPatches.copy_and_apply!({ roc_src, out: Path.utf8(out), patch_dir: RocPatches.patch_dir })
		Check => {
			check_platform_header(Path.utf8(platform_header).read_utf8!()?, RocPatches.pin!("ROC_PIN")?)?
			scratch = Env.create_temp_dir!()?
			applied = RocPatches.copy_and_apply!({ roc_src, out: scratch.join("roc"), patch_dir: RocPatches.patch_dir })
			removed = scratch.delete_all!()
			applied?
			removed?
			Ok({})
		}
	}
}

# curl, not Http: basic-cli trusts only its bundled WebPKI roots, so it fails
# behind a proxy that re-signs TLS with a root from the OS trust store.
download! : Str, Path.Path => Try({}, _)
download! = |url, destination| Cmd.new("curl").args(["-fsSL", "-o", destination.to_os_str(), OsStr.from_str(url)]).call!()

parse_from : List(Str), { command : [Unset, Apply(Str), Check], roc_src : [Download, Local(Str)] } -> Try(RocPatches.Options, [Usage])
parse_from = |args, state| match args {
	[] => match state.command {
		Unset => Err(Usage)
		Apply(out) => Ok({ command: Apply(out), roc_src: state.roc_src })
		Check => Ok({ command: Check, roc_src: state.roc_src })
	}
	["--roc-src", dir, .. as rest] if state.roc_src == Download => parse_from(rest, { ..state, roc_src: Local(dir) })
	["apply", out, .. as rest] if state.command == Unset and !out.starts_with("--") => parse_from(rest, { ..state, command: Apply(out) })
	["check", .. as rest] if state.command == Unset => parse_from(rest, { ..state, command: Check })
	_ => Err(Usage)
}

find_pin : Str, Str -> Try(Str, [NoPin(Str)])
find_pin = |text, name| {
	prefix = "ARG ${name}="
	match text.split_on("\n").find_first(|line| line.starts_with(prefix)) {
		Ok(line) => Ok(line.drop_prefix(prefix).trim())
		Err(NotFound) => Err(NoPin(prefix))
	}
}

check_commit : Str -> Try(Str, [NotAFullHash(Str)])
check_commit = |value| {
	bytes = value.to_utf8()
	if bytes.len() == 40 and bytes.all(|byte| (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'f')) {
		Ok(value)
	} else {
		Err(NotAFullHash(value))
	}
}

patch_names : List(Str) -> Try(List(Str), [NoPatches])
patch_names = |names| {
	sorted = names.keep_if(|name| name.ends_with(".patch")).sort_with(|left, right| compare_bytes(left.to_utf8(), right.to_utf8()))
	if (sorted.is_empty()) Err(NoPatches) else Ok(sorted)
}

# Str has no ordering. The byte order of UTF-8 is code point order.
compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |left, right| match (left, right) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([first_left, .. as rest_left], [first_right, .. as rest_right]) =>
		if (first_left < first_right) Before else if (first_left > first_right) After else compare_bytes(rest_left, rest_right)
}

check_header : Str, Str -> Try({}, [NoUpstreamLine(Str)])
check_header = |name, text| {
	for line in text.split_on("\n") {
		if line.starts_with("--- ") or line.starts_with("diff ") {
			return Err(NoUpstreamLine(name))
		}
		if line.starts_with("Upstream:") {
			return Ok({})
		}
	}
	Err(NoUpstreamLine(name))
}

check_platform_header : Str, Str -> Try({}, [WrongRocPin(Str)])
check_platform_header = |header, roc_pin| {
	entry = "roc: \"${roc_pin}\""
	if (header.contains(entry)) Ok({}) else Err(WrongRocPin(entry))
}

describe : _ -> Str
describe = |problem| match problem {
	NoUpstreamLine(name) => "${name}: the header before the diff needs an Upstream: line"
	DoesNotApply({ name, detail }) => "${name} does not apply to the pinned Roc:\n${detail}"
	NoPatches(dir) => "${dir} holds no .patch file"
	NoPin(line) => "${dockerfile} has no ${line} line"
	NotAFullHash(value) => "ROC_COMMIT is ${value}, not a full commit hash"
	WrongRocPin(entry) => "${platform_header} does not pin ${entry}, the ROC_PIN in ${dockerfile}"
	other => Str.inspect(other)
}

## apply takes an out dir and check takes none.
expect {
	actual =
		\\apply: ${Str.inspect(RocPatches.parse(["apply", "build/roc"]))}
		\\check: ${Str.inspect(RocPatches.parse(["check"]))}
		\\local source: ${Str.inspect(RocPatches.parse(["check", "--roc-src", "../roc"]))}
		\\source first: ${Str.inspect(RocPatches.parse(["--roc-src", "../roc", "apply", "out"]))}
	expected =
		\\apply: Ok({ command: Apply("build/roc"), roc_src: Download })
		\\check: Ok({ command: Check, roc_src: Download })
		\\local source: Ok({ command: Check, roc_src: Local("../roc") })
		\\source first: Ok({ command: Apply("out"), roc_src: Local("../roc") })
	actual == expected
}

## A missing out dir, an extra word and an unknown option are usage errors.
expect {
	actual =
		\\no command: ${Str.inspect(RocPatches.parse([]))}
		\\apply alone: ${Str.inspect(RocPatches.parse(["apply"]))}
		\\check with a dir: ${Str.inspect(RocPatches.parse(["check", "out"]))}
		\\missing source: ${Str.inspect(RocPatches.parse(["check", "--roc-src"]))}
		\\two sources: ${Str.inspect(RocPatches.parse(["check", "--roc-src", "a", "--roc-src", "b"]))}
		\\unknown option: ${Str.inspect(RocPatches.parse(["check", "--fast"]))}
	expected =
		\\no command: Err(Usage)
		\\apply alone: Err(Usage)
		\\check with a dir: Err(Usage)
		\\missing source: Err(Usage)
		\\two sources: Err(Usage)
		\\unknown option: Err(Usage)
	actual == expected
}

sample_dockerfile =
	\\FROM ubuntu:24.04
	\\# ROC_PIN as the header spells it.
	\\ARG ROC_PIN=0.1.0-RC2
	\\ARG ROC_COMMIT=ee835686f9eae076bee7422c26e7cf8deb20aa0e
	\\ARG ROC_PINNED=wrong

## A pin is the value of its ARG line, and a missing pin names the line it looked for.
expect {
	actual =
		\\ROC_PIN: ${Str.inspect(find_pin(sample_dockerfile, "ROC_PIN"))}
		\\ZIG_VERSION: ${Str.inspect(find_pin(sample_dockerfile, "ZIG_VERSION"))}
	expected =
		\\ROC_PIN: Ok("0.1.0-RC2")
		\\ZIG_VERSION: Err(NoPin("ARG ZIG_VERSION="))
	actual == expected
}

## The Roc commit must be a full 40-digit lower-case hash.
expect {
	actual =
		\\full: ${Str.inspect(check_commit("ee835686f9eae076bee7422c26e7cf8deb20aa0e"))}
		\\short: ${Str.inspect(check_commit("ee83568"))}
		\\upper: ${Str.inspect(check_commit("EE835686F9EAE076BEE7422C26E7CF8DEB20AA0E"))}
		\\tag: ${Str.inspect(check_commit("0.1.0-RC2"))}
	expected =
		\\full: Ok("ee835686f9eae076bee7422c26e7cf8deb20aa0e")
		\\short: Err(NotAFullHash("ee83568"))
		\\upper: Err(NotAFullHash("EE835686F9EAE076BEE7422C26E7CF8DEB20AA0E"))
		\\tag: Err(NotAFullHash("0.1.0-RC2"))
	actual == expected
}

## Only .patch files count, in name order.
expect patch_names(["0010-last.patch", "README.md", "0002-second.patch", "0001-first.patch"]) == Ok(["0001-first.patch", "0002-second.patch", "0010-last.patch"])

## A folder with no .patch file fails.
expect patch_names(["README.md"]) == Err(NoPatches)

## The header before the diff must state the upstream status.
expect {
	stated =
		\\Change: a test change.
		\\Upstream: not proposed
		\\
		\\--- a/src/a.zig
		\\+++ b/src/a.zig
	bare =
		\\--- a/src/a.zig
		\\+++ b/src/a.zig
	in_the_diff =
		\\Change: a test change.
		\\diff --git a/src/a.zig b/src/a.zig
		\\+Upstream: not proposed
	actual =
		\\stated: ${Str.inspect(check_header("0001-a.patch", stated))}
		\\bare: ${Str.inspect(check_header("0001-a.patch", bare))}
		\\in the diff: ${Str.inspect(check_header("0001-a.patch", in_the_diff))}
	expected =
		\\stated: Ok({})
		\\bare: Err(NoUpstreamLine("0001-a.patch"))
		\\in the diff: Err(NoUpstreamLine("0001-a.patch"))
	actual == expected
}

## The platform header must pin the same Roc as the Dockerfile.
expect {
	header =
		\\platform ""
		\\	requires {}
		\\	roc: "0.1.0-RC2"
	actual = [check_platform_header(header, "0.1.0-RC2"), check_platform_header(header, "0.1.0-RC3")]
	actual == [Ok({}), Err(WrongRocPin("roc: \"0.1.0-RC3\""))]
}

## Each failure names the patch or the pin it is about.
expect {
	actual = [
		NoUpstreamLine("0001-bare.patch"),
		DoesNotApply({ name: "0001-stale.patch", detail: "error: patch failed: src/a.zig:1" }),
		NoPatches("tour/roc-patches"),
		NoPin("ARG ROC_COMMIT="),
		NotAFullHash("ee83568"),
	].map(describe)
	expected = [
		"0001-bare.patch: the header before the diff needs an Upstream: line",
		"0001-stale.patch does not apply to the pinned Roc:\nerror: patch failed: src/a.zig:1",
		"tour/roc-patches holds no .patch file",
		"scripts/linux/Dockerfile has no ARG ROC_COMMIT= line",
		"ROC_COMMIT is ee83568, not a full commit hash",
	]
	actual == expected
}
