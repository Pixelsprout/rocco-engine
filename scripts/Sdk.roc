import "build.roc" as build_script : Str
import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.JsonValue
import lib.Text
import RocPatches
import TestFiles

Sdk := [].{
	usage =
		\\usage: roc scripts/tools.roc sdk bundle <out dir> [--base <url>]
		\\       roc scripts/tools.roc sdk candidate <out dir>
		\\       roc scripts/tools.roc sdk packages
		\\
		\\bundle runs roc bundle for the platform and each package in packages/,
		\\writes each archive into <out dir> as <name>-<hash>.tar.zst and prints its
		\\path. A package that imports a sibling names it by the sibling's URL under
		\\<url>. Without --base, such a package is not bundled.
		\\
		\\candidate bundles every package with a placeholder base, and adds the
		\\external authoring fixture, candidate.json and SHA256SUMS. It needs the
		\\host of every release target in platform/targets/.
		\\
		\\packages prints the name of the platform and each package, one a line,
		\\in bundle order.
		\\
		\\  --base   the release download URL that holds the bundles

	Command : [Bundle({ out : Str, base : Base }), Candidate(Str), Packages]

	Base : [SkipImporters, Base(Str)]

	# The one list of the platform and the packages that a release bundles and
	# documents. A package comes after each package that it imports.
	package_names = ["platform", "linalg", "mesh", "ui", "camera", "collide", "controller", "stream"]

	parse : List(Str) -> Try(Command, [Usage])
	parse = |args| match args {
		["bundle", out] if is_operand(out) => Ok(Bundle({ out, base: SkipImporters }))
		["bundle", out, "--base", url] if is_operand(out) and is_operand(url) => Ok(Bundle({ out, base: Base(url) }))
		["bundle", "--base", url, out] if is_operand(out) and is_operand(url) => Ok(Bundle({ out, base: Base(url) }))
		["candidate", out] if is_operand(out) => Ok(Candidate(out))
		["packages"] => Ok(Packages)
		_ => Err(Usage)
	}

	run! : Command => Try({}, [Exit(I32)])
	run! = |command| match run_command!(command) {
		Ok({}) => Ok({})
		Err(problem) => {
			Stderr.line!("sdk: ${describe(problem)}") ?? {}
			Err(Exit(1))
		}
	}
}

# A candidate has no release URL. Bundling still needs a base, so CI bundles
# every package on each PR and a broken one fails before a release tag.
candidate_base = "https://candidate.invalid"

# Only these files of examples/authoring/ ship, so the fixture carries no
# built output and no file that needs the repo.
fixture_files = [
	"main.roc",
	"shaders.json",
	"wind.glsl",
	"leaves.glsl",
	"outline.glsl",
	"selection.glsl",
	"proof.py",
	"bridge.py",
	"README.md",
	"assets/meshes/tree.glb",
	"source/make_tree.py",
]

fixture_archive = "authoring-fixture.tar.gz"

checksums = "SHA256SUMS"

release_hosts = ["arm64mac/libhost.a", "x64glibc/libhost.a", "x64win/host.lib", "wasm32/host.o"]

# roc bundle takes no file outside the package folder and does not find the
# platform's other inputs by itself.
platform_tool_folders = ["targets", "shader-tools"]

Bundled : { name : Str, file : Str, archive : Path.Path }

run_command! : Sdk.Command => Try({}, _)
run_command! = |command| match command {
	Bundle({ out, base }) => {
		# The release job reads the archive paths from stdout, so roc's own
		# output goes to stderr.
		for bundled in bundle!(Path.utf8(out), base)? {
			Stdout.line!(bundled.archive.display())?
		}
		Ok({})
	}
	Candidate(out) => candidate!(Path.utf8(out))
	Packages => {
		for name in Sdk.package_names {
			Stdout.line!(name)?
		}
		Ok({})
	}
}

# roc bundle downloads each URL that a header names, but the release is not
# published yet. Roc looks in its cache by hash first, so each bundle is
# unpacked into a private cache before a later package names it.
bundle! : Path.Path, Sdk.Base => Try(List(Bundled), _)
bundle! = |out, base| {
	folders = TestFiles.expand!(["packages/*/main.roc"])?.map(|main| main.drop_prefix("packages/").drop_suffix("/main.roc"))
	check_package_list(folders)?
	out.create_all!()?
	cache = Env.create_temp_dir_with_prefix!("rocco-cache-")?
	bundled = bundle_into!({ out: out.absolute!()?, base, cache })
	removed = cache.delete_all!()
	removed?
	bundled
}

bundle_into! : { out : Path.Path, base : Sdk.Base, cache : Path.Path } => Try(List(Bundled), _)
bundle_into! = |{ out, base, cache }| {
	unpacked = cache.join("roc").join("packages")
	unpacked.create_all!()?
	var $bundled = []
	for name in Sdk.package_names {
		source = Path.utf8(if (name == "platform") "platform" else "packages/${name}").absolute!()?
		header = source.join("main.roc").read_utf8!()?
		importer = !sibling_names(header).is_empty()
		if !importer or base != SkipImporters {
			inputs = package_inputs!(name, source)?
			scratch = Env.create_temp_dir_with_prefix!("rocco-bundle-")?
			made = bundle_one!({ name, source, inputs, header, base, cache, scratch, out, bundled: $bundled })
			removed = scratch.delete_all!()
			{ file, archive } = made?
			removed?
			$bundled = $bundled.append({ name, file, archive })
			if name != "platform" {
				generated = file.drop_prefix("${name}-")
				cached = unpacked.join(generated)
				archive.copy!(cached)?
				Cmd.new("roc")
					.args(["unbundle", OsStr.from_str(generated)])
					.cwd(unpacked)
					.env("XDG_CACHE_HOME", cache.to_os_str())
					.stdout(InheritStderr)
					.call!()?
				cached.rename!(unpacked.join(generated.drop_suffix(".tar.zst")).join(generated))?
			}
		}
	}
	Ok($bundled)
}

bundle_one! : { name : Str, source : Path.Path, inputs : List(Str), header : Str, base : Sdk.Base, cache : Path.Path, scratch : Path.Path, out : Path.Path, bundled : List(Bundled) } => Try({ file : Str, archive : Path.Path }, _)
bundle_one! = |job| {
	cwd = match job.base {
		SkipImporters => job.source
		Base(url) =>
			if sibling_names(job.header).is_empty() {
				job.source
			} else {
				urls = job.bundled.map(|done| { name: done.name, url: "${url}/${done.file}" })
				copy = job.scratch.join("source").join(job.name)
				copy.create_all!()?
				for input in job.inputs {
					job.source.join(input).copy!(copy.join(input))?
				}
				copy.join("main.roc").write_utf8!(point_siblings(job.header, urls)?)?
				copy
			}
	}
	output = job.scratch.join("output")
	output.create_dir!()?
	Cmd.new("roc")
		.args(List.join([["bundle"], job.inputs.map(OsStr.from_str), ["--output-dir", output.to_os_str()]]))
		.cwd(cwd)
		.env("XDG_CACHE_HOME", job.cache.to_os_str())
		.stdout(InheritStderr)
		.call!()?
	generated = match output.list!()?.keep_if(|path| path.display().ends_with(".tar.zst")) {
		[archive] => archive
		archives => return Err(NotOneArchive({ name: job.name, count: archives.len() }))
	}
	file = "${job.name}-${generated.filename()?.display()}"
	archive = job.out.join(file)
	generated.copy!(archive)?
	Ok({ file, archive })
}

# main.roc, package.toml, the other .roc files of the package, then for the
# platform each shipped file under its tool folders, as paths relative to the
# package folder.
package_inputs! : Str, Path.Path => Try(List(Str), _)
package_inputs! = |name, source| {
	var $modules = []
	for entry in source.list!()? {
		file = entry.filename()?.display()
		if file.ends_with(".roc") and file != "main.roc" and entry.is_file!()? {
			$modules = $modules.append(file)
		}
	}
	var $tools = []
	if name == "platform" {
		for folder in platform_tool_folders {
			$tools = $tools.concat(Text.sort(walk!(source, folder)?.keep_if(is_shipped)))
		}
	}
	Ok(List.join([package_metadata_inputs, Text.sort($modules), $tools]))
}

# Talon reads package.toml next to main.roc at the root of a bundle for the
# package's description, tags, licence and docs link, so roc bundle gets it
# right after main.roc. See
# https://github.com/roc-talon/talon/blob/main/docs/package-metadata.md
package_metadata_inputs = ["main.roc", "package.toml"]

# Each file under folder, as a path relative to root with / separators.
walk! : Path.Path, Str => Try(List(Str), _)
walk! = |root, folder| {
	var $files = []
	for entry in root.join(folder).list!()? {
		relative = "${folder}/${entry.filename()?.display()}"
		match entry.type!()? {
			IsDir => {
				$files = $files.concat(walk!(root, relative)?)
			}
			IsFile => {
				$files = $files.append(relative)
			}
			IsSymLink =>
				if entry.is_file!()? {
					$files = $files.append(relative)
				}
			IsOther => {}
		}
	}
	Ok($files)
}

candidate! : Path.Path => Try({}, _)
candidate! = |out| {
	for host in release_hosts {
		path = "platform/targets/${host}"
		if !(Path.utf8(path).is_file!() ?? False) {
			return Err(MissingTarget(path))
		}
	}
	bundled = bundle!(out, Base(candidate_base))?
	target = out.absolute!()?
	Cmd.new("tar")
		.args(List.join([["-czf", target.join(fixture_archive).to_os_str(), "-C", "examples"], fixture_files.map(|file| OsStr.from_str("authoring/${file}"))]))
		# macOS tar adds an AppleDouble ._ entry for each file with extended
		# attributes unless this is set.
		.env("COPYFILE_DISABLE", "1")
		.call!()?
	commit = Cmd.new("git").args(["rev-parse", "HEAD"]).capture!()?.trim()
	metadata = candidate_json({
		commit,
		roc_release: RocPatches.pin!("ROC_RELEASE")?,
		run_id: env_value!("GITHUB_RUN_ID")?,
		run_attempt: env_value!("GITHUB_RUN_ATTEMPT")?,
		repository: env_value!("GITHUB_REPOSITORY")?,
		bundles: bundled.map(|done| { name: done.name, file: done.file }),
	})
	target.join("candidate.json").write_utf8!(metadata)?
	var $files = []
	for entry in target.list!()? {
		file = entry.filename()?.display()
		if file != checksums and entry.is_file!()? {
			$files = $files.append(file)
		}
	}
	var $hashed = []
	for file in Text.sort($files) {
		$hashed = $hashed.append({ name: file, bytes: target.join(file).read_bytes!()? })
	}
	target.join(checksums).write_utf8!(checksum_lines($hashed))
}

# The SHA256SUMS text that sha256sum prints: the hex digest, two spaces and
# the name, one file a line.
checksum_lines : List({ name : Str, bytes : List(U8) }) -> Str
checksum_lines = |files| Str.join_with(files.map(|{ name, bytes }| "${Crypto.SHA256.hash(bytes).to_hex()}  ${name}\n"), "")

env_value! : Str => Try([Unset, Set(Str)], _)
env_value! = |name| match Env.var!(OsStr.from_str(name)) {
	Ok(value) => Ok(Set(value.display()))
	Err(VarNotFound(_)) => Ok(Unset)
	Err(EnvErr(err)) => Err(EnvErr(err))
}

is_operand : Str -> Bool
is_operand = |word| !word.starts_with("--")

## The names of the sibling packages that a package header imports by a
## "../<name>/main.roc" path, in header order.
sibling_names : Str -> List(Str)
sibling_names = |header| {
	var $names = []
	for piece in header.split_on("\"../").drop_first(1) {
		match piece.split_on("/main.roc\"") {
			[name, _, ..] if is_package_name(name) => {
				$names = $names.append(name)
			}
			_ => {}
		}
	}
	$names
}

is_package_name : Str -> Bool
is_package_name = |name| {
	bytes = name.to_utf8()
	!bytes.is_empty() and bytes.all(|byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '_' or byte == '-')
}

## Points each sibling import of a header at the URL of the sibling's bundle.
point_siblings : Str, List({ name : Str, url : Str }) -> Try(Str, [SiblingNotBundled(Str)])
point_siblings = |header, urls| {
	var $header = header
	for name in sibling_names(header) {
		match urls.find_first(|bundle| bundle.name == name) {
			Ok(bundle) => {
				$header = Str.join_with($header.split_on("\"../${name}/main.roc\""), "\"${bundle.url}\"")
			}
			Err(NotFound) => return Err(SiblingNotBundled(name))
		}
	}
	Ok($header)
}

## A platform tool file ships unless it is a test, a Python cache or a
## Windows debug database.
is_shipped : Str -> Bool
is_shipped = |relative| !relative.split_on("/").any(|part| part == "tests" or part == "__pycache__") and !relative.ends_with(".pdb")

## The package folders on disk must be the bundled packages, or a new package
## would not ship.
check_package_list : List(Str) -> Try({}, [PackageListDiffers({ folders : List(Str), listed : List(Str) })])
check_package_list = |folders| {
	on_disk = Text.sort(folders.prepend("platform"))
	listed = Text.sort(Sdk.package_names)
	if (on_disk == listed) Ok({}) else Err(PackageListDiffers({ folders: on_disk, listed }))
}

candidate_json : { commit : Str, roc_release : Str, run_id : [Unset, Set(Str)], run_attempt : [Unset, Set(Str)], repository : [Unset, Set(Str)], bundles : List({ name : Str, file : Str }) } -> Str
candidate_json = |facts| {
	run_url = match (facts.repository, facts.run_id) {
		(Set(repository), Set(run_id)) => JsonValue.String("https://github.com/${repository}/actions/runs/${run_id}")
		_ => JsonValue.Null
	}
	document = JsonValue.Object([
		{ key: "kind", value: JsonValue.String("draft-PR candidate; not a stable release") },
		{ key: "commit", value: JsonValue.String(facts.commit) },
		{ key: "roc_release", value: JsonValue.String(facts.roc_release) },
		{ key: "run_id", value: env_json(facts.run_id) },
		{ key: "run_attempt", value: env_json(facts.run_attempt) },
		{ key: "repository", value: env_json(facts.repository) },
		{ key: "run_url", value: run_url },
		{ key: "bundles", value: JsonValue.Object(facts.bundles.map(|bundle| { key: bundle.name, value: JsonValue.String(bundle.file) })) },
		{ key: "fixture", value: JsonValue.String(fixture_archive) },
		{ key: "targets", value: JsonValue.String("ordinary release host; no Spans") },
	])
	"${document.to_pretty_str()}\n"
}

env_json : [Unset, Set(Str)] -> JsonValue
env_json = |value| match value {
	Set(text) => JsonValue.String(text)
	Unset => JsonValue.Null
}

describe : _ -> Str
describe = |problem| match problem {
	MissingTarget(path) => "candidate requires ordinary release target: ${path}"
	PackageListDiffers({ folders, listed }) => "the package folders (${Str.join_with(folders, ", ")}) differ from Sdk.package_names (${Str.join_with(listed, ", ")})"
	SiblingNotBundled(name) => "a package imports ${name} before it is bundled; move ${name} earlier in Sdk.package_names"
	NotOneArchive({ name, count }) => "roc bundle wrote ${U64.to_str(count)} archives for ${name}, not one"
	other => Str.inspect(other)
}

## bundle takes an out dir and an optional base, and candidate takes an out dir.
expect {
	actual =
		\\bundle: ${Str.inspect(Sdk.parse(["bundle", "build/sdk"]))}
		\\with base: ${Str.inspect(Sdk.parse(["bundle", "build/sdk", "--base", "https://example.com/v1"]))}
		\\base first: ${Str.inspect(Sdk.parse(["bundle", "--base", "https://example.com/v1", "build/sdk"]))}
		\\candidate: ${Str.inspect(Sdk.parse(["candidate", "build/candidate"]))}
		\\packages: ${Str.inspect(Sdk.parse(["packages"]))}
	expected =
		\\bundle: Ok(Bundle({ base: SkipImporters, out: "build/sdk" }))
		\\with base: Ok(Bundle({ base: Base("https://example.com/v1"), out: "build/sdk" }))
		\\base first: Ok(Bundle({ base: Base("https://example.com/v1"), out: "build/sdk" }))
		\\candidate: Ok(Candidate("build/candidate"))
		\\packages: Ok(Packages)
	actual == expected
}

## A missing out dir or URL, a base on candidate and an unknown word are usage errors.
expect {
	actual =
		\\no command: ${Str.inspect(Sdk.parse([]))}
		\\bundle alone: ${Str.inspect(Sdk.parse(["bundle"]))}
		\\base without url: ${Str.inspect(Sdk.parse(["bundle", "out", "--base"]))}
		\\option as out: ${Str.inspect(Sdk.parse(["bundle", "--base", "url"]))}
		\\candidate base: ${Str.inspect(Sdk.parse(["candidate", "out", "--base", "url"]))}
		\\unknown: ${Str.inspect(Sdk.parse(["publish", "out"]))}
	expected =
		\\no command: Err(Usage)
		\\bundle alone: Err(Usage)
		\\base without url: Err(Usage)
		\\option as out: Err(Usage)
		\\candidate base: Err(Usage)
		\\unknown: Err(Usage)
	actual == expected
}

## The platform carries its targets and shader tools, but no debug database,
## Python cache or test.
expect {
	files = [
		"targets/arm64mac/libhost.a",
		"targets/arm64mac/bc7-LICENSE.txt",
		"targets/x64win/host.lib",
		"targets/x64win/host.pdb",
		"shader-tools/build.py",
		"shader-tools/contract-v1/compiler.json",
		"shader-tools/__pycache__/build.pyc",
		"shader-tools/tests/test_shader_assets.py",
		"shader-tools/tests/contract/install.py",
	]
	files.keep_if(is_shipped) == ["targets/arm64mac/libhost.a", "targets/arm64mac/bc7-LICENSE.txt", "targets/x64win/host.lib", "shader-tools/build.py", "shader-tools/contract-v1/compiler.json"]
}

## A header names its siblings by relative path, in header order.
expect {
	actual = [
		sibling_names("package [Vec3] {}"),
		sibling_names("package [Ground] { linalg: \"../linalg/main.roc\" }"),
		sibling_names("package [Controller] { collide: \"../collide/main.roc\", linalg: \"../linalg/main.roc\" }"),
		sibling_names("package [A] { far: \"../../far/main.roc\", web: \"https://example.com/b.tar.zst\" }"),
	]
	actual == [[], ["linalg"], ["collide", "linalg"], []]
}

## A sibling import names the release URL of the sibling's bundle.
expect {
	urls = [
		{ name: "linalg", url: "https://example.com/v1/linalg-LINALG.tar.zst" },
		{ name: "collide", url: "https://example.com/v1/collide-COLLIDE.tar.zst" },
	]
	actual = [
		point_siblings("package [Ground] { linalg: \"../linalg/main.roc\" }", urls),
		point_siblings("package [Controller] { collide: \"../collide/main.roc\", linalg: \"../linalg/main.roc\" }", urls),
		point_siblings("package [Kick] { controller: \"../controller/main.roc\" }", urls),
	]
	expected = [
		Ok("package [Ground] { linalg: \"https://example.com/v1/linalg-LINALG.tar.zst\" }"),
		Ok("package [Controller] { collide: \"https://example.com/v1/collide-COLLIDE.tar.zst\", linalg: \"https://example.com/v1/linalg-LINALG.tar.zst\" }"),
		Err(SiblingNotBundled("controller")),
	]
	actual == expected
}

## The package folders must match the bundle list, in any order.
expect {
	actual = [
		check_package_list(["camera", "collide", "controller", "linalg", "mesh", "stream", "ui"]),
		check_package_list(["camera", "collide", "linalg", "mesh", "ui"]),
	]
	expected = [
		Ok({}),
		Err(PackageListDiffers({ folders: ["camera", "collide", "linalg", "mesh", "platform", "ui"], listed: ["camera", "collide", "controller", "linalg", "mesh", "platform", "stream", "ui"] })),
	]
	actual == expected
}

## build.roc writes API docs for every bundled package.
expect {
	prefix = "{ name: \""
	documented = build_script.split_on("\n").keep_if(|line| line.trim().starts_with(prefix) and line.contains("\", main: \"")).map(
		|line| match line.trim().drop_prefix(prefix).split_on("\"") {
			[name, ..] => name
			[] => ""
		},
	)
	Text.sort(documented) == Text.sort(Sdk.package_names)
}

## Each SHA256SUMS line is the digest, two spaces and the name, as sha256sum -c reads it.
expect checksum_lines([{ name: "a.txt", bytes: "abc".to_utf8() }, { name: "empty", bytes: [] }]) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  a.txt\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  empty\n"

## The fixture ships sources, not built outputs.
expect !fixture_files.any(|file| [".odin", ".bin", ".exe", ".shaderpack"].any(|suffix| file.ends_with(suffix)))

## candidate.json records the commit, the run and each bundle by file name.
expect {
	actual = candidate_json({
		commit: "abcdef",
		roc_release: "0.1.0",
		run_id: Set("42"),
		run_attempt: Unset,
		repository: Set("owner/repo"),
		bundles: [{ name: "platform", file: "platform-HASH.tar.zst" }, { name: "linalg", file: "linalg-L.tar.zst" }],
	})
	expected =
		\\{
		\\  "kind": "draft-PR candidate; not a stable release",
		\\  "commit": "abcdef",
		\\  "roc_release": "0.1.0",
		\\  "run_id": "42",
		\\  "run_attempt": null,
		\\  "repository": "owner/repo",
		\\  "run_url": "https://github.com/owner/repo/actions/runs/42",
		\\  "bundles": {
		\\    "platform": "platform-HASH.tar.zst",
		\\    "linalg": "linalg-L.tar.zst"
		\\  },
		\\  "fixture": "authoring-fixture.tar.gz",
		\\  "targets": "ordinary release host; no Spans"
		\\}
		\\
	actual == expected
}

## A local run has no run URL.
expect {
	text = candidate_json({ commit: "abcdef", roc_release: "0.1.0", run_id: Unset, run_attempt: Unset, repository: Unset, bundles: [] })
	text.contains("\"run_url\": null,") and text.contains("\"run_id\": null,")
}

## A missing target names the host file.
expect describe(MissingTarget("platform/targets/x64win/host.lib")) == "candidate requires ordinary release target: platform/targets/x64win/host.lib"
