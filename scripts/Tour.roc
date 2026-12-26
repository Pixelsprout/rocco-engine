import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.JsonValue
import lib.Text
import Release
import RocPatches
import Sdk
import TourHost
import TourWorker

Tour := [].{
	usage =
		\\usage: roc scripts/tools.roc tour build [--out <dir>] [--tag <tag>] [--url <name>=<url>...]
		\\       roc scripts/tools.roc tour build --only worker|host [--out <dir>] [--url <name>=<url>...]
		\\       roc scripts/tools.roc tour pack <dir> <tour.tar.gz> --tag <tag> --url <name>=<url>...
		\\       roc scripts/tools.roc tour check <tour.tar.gz> --tag <tag>
		\\
		\\build writes the Tour artifacts into <dir> (default build/tour), in the
		\\layout of the tour.tar.gz release asset:
		\\  manifest.json     { "buildId", "tag", "rocNightly" }
		\\  compile-worker/   compile-worker.wasm, compile-worker.mjs, source-bundle.json
		\\  preview/          host.html, preview.js, rocco.js, index.js, index.wasm,
		\\                    index.data, index.data.js
		\\The compile worker and the Preview get one build id, git describe --always
		\\--dirty. The tag defaults to git describe --tags --always --dirty. Each --url
		\\maps a pinned header URL to its bundle folder. Intermediate files go to
		\\build/tour-work/. Run it through scripts/toolchain.sh run with Zig
		\\ZIG_VERSION (scripts/linux/Dockerfile) on PATH or in ZIG.
		\\
		\\  --only   build only compile-worker/ or only preview/ in <dir>, with no
		\\           manifest.json
		\\
		\\pack writes the source bundle in <dir> again with the release URLs and
		\\writes tour.tar.gz with the files at its root. It needs GNU tar (gtar on
		\\macOS). check checks a tarball against the contract with the site.

	Options : [
		Build({ out : Str, tag : [Describe, Tag(Str)], only : [All, Worker, Host], urls : List(Str) }),
		Pack({ dir : Str, tar_file : Str, tag : Str, urls : List(Str) }),
		Check({ tar_file : Str, tag : Str }),
	]

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		{ words, options } = split_args(args, { words: [], options: [] })?
		urls = options.keep_if(|option| option.name == "url").map(|option| option.value)
		last = |name| options.keep_if(|option| option.name == name).last().map_ok(|option| option.value)
		names = options.map(|option| option.name)
		allows = |known| names.all(|name| known.contains(name))
		match words {
			["build"] if allows(["out", "tag", "url", "only"]) => {
				out = last("out") ?? default_out
				match (last("only"), last("tag")) {
					(Err(_), Ok(tag)) => Ok(Build({ out, tag: Tag(tag), only: All, urls }))
					(Err(_), Err(_)) => Ok(Build({ out, tag: Describe, only: All, urls }))
					(Ok("worker"), Err(_)) => Ok(Build({ out, tag: Describe, only: Worker, urls }))
					(Ok("host"), Err(_)) => Ok(Build({ out, tag: Describe, only: Host, urls }))
					_ => Err(Usage)
				}
			}
			["pack", dir, tar_file] if allows(["tag", "url"]) =>
				match last("tag") {
					Ok(tag) => Ok(Pack({ dir, tar_file, tag, urls }))
					Err(_) => Err(Usage)
				}

			["check", tar_file] if allows(["tag"]) =>
				match last("tag") {
					Ok(tag) => Ok(Check({ tar_file, tag }))
					Err(_) => Err(Usage)
				}

			_ => Err(Usage)
		}
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match run_command!(options) {
		Ok(done) => {
			Stdout.line!(done) ?? {}
			Ok({})
		}
		Err(problem) => {
			Stderr.line!("tour: ${describe(problem)}") ?? {}
			Err(Exit(1))
		}
	}
}

default_out = "build/tour"

source_bundle_name = "compile-worker/source-bundle.json"

# The site extracts the tarball root to its tag folder, so the tarball holds exactly these files.
layout = [
	"compile-worker/compile-worker.mjs",
	"compile-worker/compile-worker.wasm",
	source_bundle_name,
	"manifest.json",
	"preview/host.html",
	"preview/index.data",
	"preview/index.data.js",
	"preview/index.js",
	"preview/index.wasm",
	"preview/preview.js",
	"preview/rocco.js",
]

Option : { name : Str, value : Str }

option_names = ["out", "tag", "url", "only"]

split_args : List(Str), { words : List(Str), options : List(Option) } -> Try({ words : List(Str), options : List(Option) }, [Usage])
split_args = |args, found| match args {
	[] => Ok(found)
	[arg, .. as rest] if arg.starts_with("--") => {
		flag = arg.drop_prefix("--")
		match flag.split_first("=") {
			Ok({ before, after }) if option_names.contains(before) and !after.is_empty() =>
				split_args(rest, { ..found, options: found.options.append({ name: before, value: after }) })
			_ =>
				match rest {
					[value, .. as after] if option_names.contains(flag) and !value.starts_with("--") =>
						split_args(after, { ..found, options: found.options.append({ name: flag, value }) })
					_ => Err(Usage)
				}
		}
	}
	[arg, .. as rest] => split_args(rest, { ..found, words: found.words.append(arg) })
}

run_command! : Tour.Options => Try(Str, _)
run_command! = |options| match options {
	Build({ out, tag, only, urls }) => {
		folder = Path.utf8(out).absolute!()?
		build_id = TourWorker.build_id!()?
		bundle_urls = Release.parse_urls(urls)?
		match only {
			All => {
				release_tag = match tag {
					Tag(given) => given
					Describe => Cmd.new("git").args(["describe", "--tags", "--always", "--dirty"]).capture!()?.trim()
				}
				build_all!({ out: folder, build_id, tag: release_tag, urls: bundle_urls })?
			}
			Worker => build_worker!({ out: folder.join("compile-worker"), build_id, urls: bundle_urls })?
			Host => TourHost.build!({ out: folder.join("preview"), build_id })?
		}
		Ok("== ${out}")
	}
	Pack({ dir, tar_file, tag, urls }) => {
		pack!({ dir: Path.utf8(dir).absolute!()?, tar_file: Path.utf8(tar_file), tag, urls: Release.parse_urls(urls)? })?
		Ok("== ${tar_file}")
	}
	Check({ tar_file, tag }) => {
		check!({ tar_file: Path.utf8(tar_file), tag })?
		Ok("${tar_file}: OK")
	}
}

build_worker! : { out : Path.Path, build_id : Str, urls : List(Release.BundleUrl) } => Try({}, _)
build_worker! = |{ out, build_id, urls }| {
	TourWorker.build_worker!({ out, build_id })?
	TourWorker.write_source_bundle!({ urls, out: out.join("source-bundle.json") })
}

build_all! : { out : Path.Path, build_id : Str, tag : Str, urls : List(Release.BundleUrl) } => Try({}, _)
build_all! = |{ out, build_id, tag, urls }| {
	check_tag(tag)?
	roc_pin = RocPatches.pin!("ROC_PIN")?
	if out.exists!()? {
		out.delete_all!()?
	}
	build_worker!({ out: out.join("compile-worker"), build_id, urls })?
	TourHost.build!({ out: out.join("preview"), build_id })?
	check_build_id({
		wasm: out.join("compile-worker").join("compile-worker.wasm").read_bytes!()?,
		preview: out.join("preview").join("preview.js").read_utf8!()?,
		build_id,
	})?
	out.join("manifest.json").write_utf8!(manifest_json({ build_id, tag, roc_pin }))?
	check_layout(files_under!(out, "")?)
}

# Writes the source bundle with the release URLs of the docs tarball, then the
# tarball with the files at its root, and checks it.
pack! : { dir : Path.Path, tar_file : Path.Path, tag : Str, urls : List(Release.BundleUrl) } => Try({}, _)
pack! = |{ dir, tar_file, tag, urls }| {
	docs_urls = release_urls(urls)?
	names = files_under!(dir, "")?
	check_layout(names)?
	check_manifest({ text: dir.join("manifest.json").read_utf8!()?, tag })?
	TourWorker.write_source_bundle!({ urls: docs_urls, out: dir.join(source_bundle_name) })?
	Release.write_tar_gz!({ out_file: tar_file, folders: [{ dir, names: Text.sort(names) }] })?
	check!({ tar_file, tag })
}

# The URL of each docs bundle, in docs order. Other names, such as rocco_web, drop out.
release_urls : List(Release.BundleUrl) -> Try(List(Release.BundleUrl), [PackNeedsUrl(List(Str))])
release_urls = |urls| {
	found = Sdk.package_names.keep_oks(|name| urls.find_first(|bundle| bundle.name == name))
	missing = Sdk.package_names.drop_if(|name| found.any(|bundle| bundle.name == name))
	if (missing.is_empty()) Ok(found) else Err(PackNeedsUrl(missing))
}

check! : { tar_file : Path.Path, tag : Str } => Try({}, _)
check! = |{ tar_file, tag }| {
	listing = Cmd.new("tar").args(["-tzf", tar_file.to_os_str()]).output_limit(NoLimit).capture!()?
	check_layout(Text.lines(listing).drop_if(|name| name.is_empty() or name.ends_with("/")))?
	member! = |name| Cmd.new("tar").args(["-xzOf", tar_file.to_os_str(), OsStr.from_str(name)]).output_limit(NoLimit).capture!()
	check_manifest({ text: member!("manifest.json")?, tag })?
	check_source_bundle(member!(source_bundle_name)?)
}

# The files under dir/prefix as paths relative to dir with / separators.
files_under! : Path.Path, Str => Try(List(Str), _)
files_under! = |dir, prefix| {
	var $files = []
	for entry in dir.list!()? {
		relative = "${prefix}${entry.filename()?.display()}"
		if entry.is_dir!()? {
			$files = $files.concat(files_under!(entry, "${relative}/")?)
		} else {
			$files = $files.append(relative)
		}
	}
	Ok($files)
}

# The site serves the artifacts from a folder named after the tag.
check_tag : Str -> Try({}, [UnsafeTag(Str)])
check_tag = |tag| {
	is_safe = |byte| (byte >= 'A' and byte <= 'Z') or (byte >= 'a' and byte <= 'z') or (byte >= '0' and byte <= '9')
	match tag.to_utf8() {
		[first, .. as rest] if is_safe(first) and rest.all(|byte| is_safe(byte) or byte == '.' or byte == '_' or byte == '-') => Ok({})
		_ => Err(UnsafeTag(tag))
	}
}

# The site checks each image against preview.js, so the worker and the Preview must agree.
check_build_id : { wasm : List(U8), preview : Str, build_id : Str } -> Try({}, [WorkerBuildId(Str), PreviewBuildId(Str)])
check_build_id = |{ wasm, preview, build_id }| {
	# The id is ASCII, and the lossy text keeps each ASCII byte of the module.
	if !Str.from_utf8_lossy(wasm).contains("${build_id}\u(0)") {
		Err(WorkerBuildId(build_id))
	} else if !preview.contains("var BUILD_ID = ${Json.to_str(build_id)};") {
		Err(PreviewBuildId(build_id))
	} else {
		Ok({})
	}
}

# The layout of Python's json.dump(indent=2) with a final newline.
manifest_json : { build_id : Str, tag : Str, roc_pin : Str } -> Str
manifest_json = |{ build_id, tag, roc_pin }| {
	manifest = JsonValue.Object([
		{ key: "buildId", value: JsonValue.String(build_id) },
		{ key: "tag", value: JsonValue.String(tag) },
		{ key: "rocNightly", value: JsonValue.String(roc_pin) },
	])
	"${manifest.to_pretty_str()}\n"
}

check_layout : List(Str) -> Try({}, [BadLayout({ missing : List(Str), extra : List(Str) })])
check_layout = |names| {
	missing = layout.drop_if(|name| names.contains(name))
	extra = Text.sort(Set.from_list(names.drop_if(|name| layout.contains(name))).to_list())
	if (missing.is_empty() and extra.is_empty()) Ok({}) else Err(BadLayout({ missing, extra }))
}

# The site build fails on any other manifest.json shape.
check_manifest : { text : Str, tag : Str } -> Try({}, [BadManifest(Str), WrongTag({ manifest : Str, release : Str }), UnsafeTag(Str)])
check_manifest = |{ text, tag }| {
	members = match JsonValue.parse(text) {
		Ok(JsonValue.Object(found)) => found
		_ => return Err(BadManifest(text.trim()))
	}
	keys = Text.sort(members.map(|member| member.key))
	strings = members.keep_oks(
		|member| match member.value {
			JsonValue.String(value) if !value.is_empty() => Ok(value)
			_ => Err(NotAString)
		},
	)
	if keys != ["buildId", "rocNightly", "tag"] or strings.len() != members.len() {
		return Err(BadManifest(text.trim()))
	}
	match members.find_first(|member| member.key == "tag").map_ok(|member| member.value) {
		Ok(JsonValue.String(found)) if found == tag => check_tag(tag)
		Ok(JsonValue.String(found)) => Err(WrongTag({ manifest: found, release: tag }))
		_ => Err(BadManifest(text.trim()))
	}
}

check_source_bundle : Str -> Try({}, [NoMount(List(Str)), BadSourceBundle])
check_source_bundle = |text| {
	bundle = JsonValue.parse(text) ? |_| BadSourceBundle
	mounted = match bundle.get("urls") {
		Ok(JsonValue.Object(urls)) =>
			urls.keep_oks(
				|member| match member.value {
					JsonValue.String(folder) => Ok(folder)
					_ => Err(NotAString)
				},
			)
		_ => []
	}
	want = Sdk.package_names.map(|name| if (name == "platform") "/rocco/platform" else "/rocco/packages/${name}")
	missing = Text.sort(want.drop_if(|folder| mounted.contains(folder)))
	if (missing.is_empty()) Ok({}) else Err(NoMount(missing))
}

describe : _ -> Str
describe = |problem| match problem {
	UnsafeTag(tag) => "The tag ${tag} is not a safe folder name for the site"
	WorkerBuildId(id) => "compile-worker/compile-worker.wasm does not hold the build id ${id}"
	PreviewBuildId(id) => "preview/preview.js does not hold the build id ${id}"
	BadLayout({ missing, extra }) => {
		missing_text = if (missing.is_empty()) "" else " Missing: ${Str.join_with(missing, ", ")}."
		extra_text = if (extra.is_empty()) "" else " Not in the layout: ${Str.join_with(extra, ", ")}."
		"The Tour artifacts do not have the tour.tar.gz layout.${missing_text}${extra_text}"
	}
	BadManifest(text) => "manifest.json must be {\"buildId\", \"tag\", \"rocNightly\"} with string values, not ${text}"
	WrongTag({ manifest, release }) => "manifest.json has the tag ${manifest}, and the release tag is ${release}"
	NoMount(folders) => "${source_bundle_name} mounts no URL at ${Str.join_with(folders, ", ")}"
	BadSourceBundle => "${source_bundle_name} is not valid JSON"
	PackNeedsUrl(names) => "pack needs --url for ${Str.join_with(names, ", ")}"
	BadUrl(pair) => "--url takes name=url, not ${pair}"
	WrongZig({ zig, got, want }) => "${zig} is Zig ${got}, the pin is ZIG_VERSION=${want}"
	UnknownUrl(names) => "no platform or package folder for --url ${Str.join_with(names, ", ")}"
	TarFailed(tar) => "${tar} could not write the archive. pack needs GNU tar (gtar on macOS)."
	BadExitStatus(output) => "${output.command} stopped with ${Str.inspect(output.status)}. Its output above says why."
	other =>
		match TourHost.describe(other) {
			Ok(text) => text
			Err(NotHost) => RocPatches.describe(other)
		}
}

## build takes its options anywhere, in both --name value and --name=value forms.
expect {
	actual =
		\\default: ${Str.inspect(Tour.parse(["build"]))}
		\\tagged: ${Str.inspect(Tour.parse(["build", "--tag", "v0.15.0", "--url=platform=p", "--out", "out"]))}
		\\worker: ${Str.inspect(Tour.parse(["build", "--only", "worker", "--url", "linalg=l"]))}
		\\host: ${Str.inspect(Tour.parse(["build", "--only=host"]))}
		\\pack: ${Str.inspect(Tour.parse(["pack", "build/tour", "tour.tar.gz", "--tag", "v1", "--url=platform=p"]))}
		\\check: ${Str.inspect(Tour.parse(["check", "--tag=v1", "tour.tar.gz"]))}
	expected =
		\\default: Ok(Build({ only: All, out: "build/tour", tag: Describe, urls: [] }))
		\\tagged: Ok(Build({ only: All, out: "out", tag: Tag("v0.15.0"), urls: ["platform=p"] }))
		\\worker: Ok(Build({ only: Worker, out: "build/tour", tag: Describe, urls: ["linalg=l"] }))
		\\host: Ok(Build({ only: Host, out: "build/tour", tag: Describe, urls: [] }))
		\\pack: Ok(Pack({ dir: "build/tour", tag: "v1", tar_file: "tour.tar.gz", urls: ["platform=p"] }))
		\\check: Ok(Check({ tag: "v1", tar_file: "tour.tar.gz" }))
	actual == expected
}

## A missing tag, an unknown --only, a tag with --only and an option of another command are usage errors.
expect {
	actual = [
		[],
		["build", "extra"],
		["build", "--only", "page"],
		["build", "--only", "host", "--tag", "v1"],
		["build", "--url"],
		["pack", "build/tour", "tour.tar.gz"],
		["check", "tour.tar.gz"],
		["check", "tour.tar.gz", "--tag", "v1", "--url", "platform=p"],
		["check", "tour.tar.gz", "--tag", "v1", "--fast"],
	].map(Tour.parse)
	actual.all(|parsed| parsed == Err(Usage))
}

## The manifest names the build, the tag and the Roc pin, as json.dump(indent=2) wrote it.
expect {
	expected =
		\\{
		\\  "buildId": "v0.14.1-44-gabc1234-dirty",
		\\  "tag": "v0.15.0",
		\\  "rocNightly": "0.1.0"
		\\}
		\\
	manifest_json({ build_id: "v0.14.1-44-gabc1234-dirty", tag: "v0.15.0", roc_pin: "0.1.0" }) == expected
}

good_manifest = manifest_json({ build_id: "v0.14.1-44-gabc1234-dirty", tag: "v0.15.0", roc_pin: "0.1.0" })

## A worker or a Preview from another build fails.
expect {
	wasm = List.join(["\u(0)asm".to_utf8(), [0xff, 0xfe], "v1-2-gabc\u(0)".to_utf8()])
	preview = "var BUILD_ID = \"v1-2-gabc\";"
	actual = [
		check_build_id({ wasm, preview, build_id: "v1-2-gabc" }),
		check_build_id({ wasm: "\u(0)asmv0\u(0)".to_utf8(), preview, build_id: "v1-2-gabc" }),
		check_build_id({ wasm, preview: "var BUILD_ID = \"v0\";", build_id: "v1-2-gabc" }),
	]
	actual == [Ok({}), Err(WorkerBuildId("v1-2-gabc")), Err(PreviewBuildId("v1-2-gabc"))]
}

## A tag that is not a safe folder name fails.
expect {
	actual = ["v0.15.0", "main-2_a", "../v1", ".hidden", "", "v1/x"].map(check_tag)
	actual == [Ok({}), Ok({}), Err(UnsafeTag("../v1")), Err(UnsafeTag(".hidden")), Err(UnsafeTag("")), Err(UnsafeTag("v1/x"))]
}

## A good tarball passes: the layout, the manifest and the source bundle mounts.
expect {
	bundle = "{\"files\":{},\"urls\":{\"p\":\"/rocco/platform\",\"l\":\"/rocco/packages/linalg\",\"m\":\"/rocco/packages/mesh\",\"u\":\"/rocco/packages/ui\",\"c\":\"/rocco/packages/camera\",\"o\":\"/rocco/packages/collide\",\"r\":\"/rocco/packages/controller\",\"s\":\"/rocco/packages/stream\",\"w\":\"/rocco/packages/websocket\"}}"
	actual = [check_layout(layout).is_ok(), check_manifest({ text: good_manifest, tag: "v0.15.0" }).is_ok(), check_source_bundle(bundle).is_ok()]
	actual == [True, True, True]
}

## A top-level tour folder, a missing Preview file and an extra file fail the layout.
expect {
	actual = [
		check_layout(layout.map(|name| "tour/${name}")),
		check_layout(layout.drop_if(|name| name == "preview/index.wasm")),
		check_layout(layout.append("roc-deps-empty/lib/x")),
	]
	expected = [
		Err(BadLayout({ missing: layout, extra: Text.sort(layout.map(|name| "tour/${name}")) })),
		Err(BadLayout({ missing: ["preview/index.wasm"], extra: [] })),
		Err(BadLayout({ missing: [], extra: ["roc-deps-empty/lib/x"] })),
	]
	actual == expected
}

## A manifest with another shape fails.
expect {
	shapes = [
		"{\"buildId\": \"v1\", \"tag\": \"v0.15.0\"}",
		"{\"buildId\": \"v1\", \"tag\": \"v0.15.0\", \"rocNightly\": \"r\", \"extra\": \"x\"}",
		"{\"buildId\": 7, \"tag\": \"v0.15.0\", \"rocNightly\": \"r\"}",
		"{\"buildId\": \"v1\", \"tag\": \"v0.15.0\", \"rocNightly\": \"\"}",
		"[]",
	]
	shapes.all(|text| check_manifest({ text, tag: "v0.15.0" }) == Err(BadManifest(text)))
}

## pack takes the docs bundle URLs in docs order, and a missing one fails.
expect {
	release = Sdk.package_names.map(|name| { name, url: "https://example.com/${name}.tar.zst" }).append({ name: "rocco_web", url: "https://example.com/rocco_web.py" })
	actual = [
		release_urls(release).map_ok(|found| found.map(|bundle| bundle.name)),
		release_urls(release.drop_if(|bundle| bundle.name == "ui")).map_ok(|found| found.map(|bundle| bundle.name)),
	]
	actual == [Ok(Sdk.package_names), Err(PackNeedsUrl(["ui"]))]
}

## A manifest tag that is not the release tag fails.
expect check_manifest({ text: good_manifest, tag: "v0.16.0" }) == Err(WrongTag({ manifest: "v0.15.0", release: "v0.16.0" }))

## A source bundle without the docs URLs fails.
expect check_source_bundle("{\"files\":{},\"urls\":{}}") == Err(NoMount(Text.sort(["/rocco/platform", "/rocco/packages/linalg", "/rocco/packages/mesh", "/rocco/packages/ui", "/rocco/packages/camera", "/rocco/packages/collide", "/rocco/packages/controller", "/rocco/packages/stream", "/rocco/packages/websocket"])))

## Each failure says what is wrong.
expect {
	actual = [
		BadLayout({ missing: ["preview/index.wasm"], extra: ["tour/manifest.json"] }),
		PackNeedsUrl(["ui"]),
		WrongTag({ manifest: "v0.15.0", release: "v0.16.0" }),
		UnsafeTag("../v1"),
		Differs({ path: "/assets/meshes/pip.glb", first: "02-character", second: "10-animation" }),
		NoPin("ARG ZIG_VERSION="),
	].map(describe)
	expected = [
		"The Tour artifacts do not have the tour.tar.gz layout. Missing: preview/index.wasm. Not in the layout: tour/manifest.json.",
		"pack needs --url for ui",
		"manifest.json has the tag v0.15.0, and the release tag is v0.16.0",
		"The tag ../v1 is not a safe folder name for the site",
		"/assets/meshes/pip.glb differs between 02-character and 10-animation. Every Tour step shares one data file, so give one of them another name.",
		"scripts/linux/Dockerfile has no ARG ZIG_VERSION= line",
	]
	actual == expected
}
