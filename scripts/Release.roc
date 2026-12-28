import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Text
import Sdk

Release := [].{
	usage =
		\\usage: roc scripts/tools.roc release app <app dir> <out dir> --url <name>=<url>...
		\\       roc scripts/tools.roc release notes <tag> <roc pin> --url <name>=<url>...
		\\       roc scripts/tools.roc release docs <api dir> <out file> <roc pin> --url <name>=<url>...
		\\       roc scripts/tools.roc release check-docs <docs.tar.gz> <release download URL> <asset name>...
		\\
		\\Helpers for .github/workflows/release.yml.
		\\
		\\  app          writes the app's .roc files to <out dir> with its header on
		\\               the bundle URLs. A package with no URL is copied beside the app.
		\\  notes        prints the release notes.
		\\  docs         writes docs.tar.gz: the API HTML of each bundle and urls.json.
		\\               It needs GNU tar (gtar on macOS).
		\\  check-docs   fails if the tarball is malformed or a URL in urls.json names
		\\               no asset of the release.

	Options : [
		App({ app_dir : Str, out_dir : Str, urls : List(Str) }),
		Notes({ tag : Str, roc_pin : Str, urls : List(Str) }),
		Docs({ api_dir : Str, out_file : Str, roc_pin : Str, urls : List(Str) }),
		CheckDocs({ docs_file : Str, release_base : Str, assets : List(Str) }),
	]

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		{ words, urls } = split_urls(args, { words: [], urls: [] })?
		match words {
			["app", app_dir, out_dir] => Ok(App({ app_dir, out_dir, urls }))
			["notes", tag, roc_pin] => Ok(Notes({ tag, roc_pin, urls }))
			["docs", api_dir, out_file, roc_pin] => Ok(Docs({ api_dir, out_file, roc_pin, urls }))
			["check-docs", docs_file, release_base, first_asset, .. as other_assets] if urls.is_empty() =>
				Ok(CheckDocs({ docs_file, release_base, assets: other_assets.prepend(first_asset) }))
			_ => Err(Usage)
		}
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match run_command!(options) {
		Ok(Passed) => Ok({})
		Ok(Problems(problems)) => {
			for problem in problems {
				Stderr.line!(problem) ?? {}
			}
			Err(Exit(1))
		}
		Err(problem) => {
			Stderr.line!("release: ${describe(problem)}") ?? {}
			Err(Exit(1))
		}
	}

	BundleUrl : { name : Str, url : Str }

	## A key of urls.json and its value. The keys are the marker names in the
	## guide pages, such as {{platform_url}}.
	Marker : { key : Str, value : Str }

	## The bundle name of a local import path such as ../../packages/mesh/main.roc,
	## or "platform" for ../../platform/main.roc.
	local_package : Str -> Try(Str, [NotLocal])
	local_package = |path| {
		if !path.starts_with("../") {
			return Err(NotLocal)
		}
		var $rest = path
		while $rest.starts_with("../") {
			$rest = $rest.drop_prefix("../")
		}
		name = $rest.drop_prefix("packages/").drop_suffix("/main.roc")
		if $rest == "platform/main.roc" {
			Ok("platform")
		} else if $rest.starts_with("packages/") and $rest.ends_with("/main.roc") and is_package_name(name) {
			Ok(name)
		} else {
			Err(NotLocal)
		}
	}

	## Reads --url values of the form name=url.
	parse_urls : List(Str) -> Try(List(BundleUrl), [BadUrl(Str)])
	parse_urls = |pairs| {
		var $urls = []
		for pair in pairs {
			bundle = match pair.split_first("=") {
				Ok({ before, after }) if !before.is_empty() and !after.is_empty() => { name: before, url: after }
				_ => return Err(BadUrl(pair))
			}
			$urls = if $urls.any(|known| known.name == bundle.name) {
				$urls.map(|known| if (known.name == bundle.name) bundle else known)
			} else {
				$urls.append(bundle)
			}
		}
		Ok($urls)
	}
}

## Release assets that the guide links but that have no API pages.
docs_tools = ["rocco_web"]

docs_markers : { roc_pin : Str, urls : List(BundleUrl) } -> Try(List(Marker), [NoUrl(List(Str))])
docs_markers = |{ roc_pin, urls }| {
	var $markers = []
	var $missing = []
	for name in List.join([Sdk.package_names, docs_tools]) {
		match urls.find_first(|bundle| bundle.name == name) {
			Ok(bundle) => {
				$markers = $markers.append({ key: "${name}_url", value: bundle.url })
			}
			Err(NotFound) => {
				$missing = $missing.append(name)
			}
		}
	}
	# The site reads roc_nightly, so the key keeps its nightly-era name.
	if ($missing.is_empty()) Ok($markers.append({ key: "roc_nightly", value: roc_pin })) else Err(NoUrl($missing))
}

## Points each local import path in an app's source at its bundle URL. A
## package with no URL points at a copy beside the app instead, and
## `copied` names it.
point_header : Str, List(BundleUrl) -> Try({ source : Str, copied : List(Str) }, [NoPlatformUrl, NoLocalPlatform])
point_header = |source, urls| {
	parts = source.split_on("\"")
	last = parts.len() - 1
	var $pointed = []
	var $copied = []
	var $found_platform = False
	# A path ends at a quote, so the part after a path cannot start one.
	var $after_path = True
	var $index = 0
	for part in parts {
		candidate = if ($after_path or $index == last) Err(NotLocal) else Release.local_package(part)
		$after_path = False
		match candidate {
			Ok(name) => {
				$after_path = True
				match urls.find_first(|bundle| bundle.name == name) {
					Ok(bundle) => {
						$found_platform = $found_platform or name == "platform"
						$pointed = $pointed.append(bundle.url)
					}
					Err(NotFound) if name == "platform" => return Err(NoPlatformUrl)
					Err(NotFound) => {
						$copied = $copied.append(name)
						$pointed = $pointed.append("${name}/main.roc")
					}
				}
			}
			Err(NotLocal) => {
				$pointed = $pointed.append(part)
			}
		}
		$index = $index + 1
	}
	if ($found_platform) Ok({ source: Str.join_with($pointed, "\""), copied: $copied }) else Err(NoLocalPlatform)
}

notes : { tag : Str, roc_pin : Str, urls : List(BundleUrl) } -> Str
notes = |{ tag, roc_pin, urls }| {
	lines = List.join([
		[
			"rocco ${tag}",
			"",
			"Built with Roc `${roc_pin}`. Use the same Roc to run an app on these bundles.",
			"",
			"| Bundle | URL |",
			"| --- | --- |",
		],
		urls.map(|{ name, url }| "| ${name} | ${url} |"),
	])
	"${Str.join_with(lines, "\n")}\n"
}

## Writes a .tar.gz of the named entries of each folder, in that order.
## The entries have a fixed mtime and owner, so the same files give the same
## archive. The system tar must be GNU tar until Roc has a tar writer.
write_tar_gz! : { out_file : Path.Path, folders : List({ dir : Path.Path, names : List(Str) }) } => Try({}, _)
write_tar_gz! = |{ out_file, folders }| {
	var $members = []
	for folder in folders {
		# Each -C after the first is relative to the one before, so pass an absolute folder.
		dir = folder.dir.absolute!()?
		$members = List.join([$members, [OsStr.from_str("-C"), dir.to_os_str()], folder.names.map(OsStr.from_str)])
	}
	tar = if (Cmd.check_available!("gtar")) "gtar" else "tar"
	flags = ["--sort=name", "--mtime=@0", "--owner=0", "--group=0", "--numeric-owner", "-czf"].map(OsStr.from_str)
	Ok(Cmd.new(OsStr.from_str(tar)).args(List.join([flags, [out_file.to_os_str()], $members])).call!() ? |_| TarFailed(tar))
}

run_command! : Release.Options => Try([Passed, Problems(List(Str))], _)
run_command! = |options| match options {
	App({ app_dir, out_dir, urls }) => {
		prepare_app!({ app_dir: Path.utf8(app_dir), out_dir: Path.utf8(out_dir), urls: Release.parse_urls(urls)? })?
		Ok(Passed)
	}
	Notes({ tag, roc_pin, urls }) => {
		Stdout.write!(notes({ tag, roc_pin, urls: Release.parse_urls(urls)? }))?
		Ok(Passed)
	}
	Docs({ api_dir, out_file, roc_pin, urls }) => {
		pack_docs!({ api_dir: Path.utf8(api_dir), out_file: Path.utf8(out_file), roc_pin, urls: Release.parse_urls(urls)? })?
		Ok(Passed)
	}
	CheckDocs({ docs_file, release_base, assets: release_assets }) => {
		{ members, urls_file } = read_docs!(docs_file)?
		problems = docs_problems({ members, urls_file, release_base, assets: release_assets })
		Ok(if (problems.is_empty()) Passed else Problems(problems))
	}
}

# Copies only .roc files, so built binaries stay behind.
prepare_app! : { app_dir : Path.Path, out_dir : Path.Path, urls : List(Release.BundleUrl) } => Try({}, _)
prepare_app! = |{ app_dir, out_dir, urls }| {
	out_dir.create_all!()?
	for path in app_dir.list!()? {
		name = path.filename()?.display()
		if name.ends_with(".roc") and path.is_file!()? {
			text = path.read_utf8!()?
			pointed = if name == "main.roc" {
				{ source, copied } = point_header(text, urls)?
				for copied_name in copied {
					packages_dir.join(copied_name).copy_dir_with!(out_dir.join(copied_name), { symlinks: Follow, destination: Merge })?
				}
				source
			} else {
				text
			}
			out_dir.join(name).write_utf8!(pointed)?
		}
	}
	Ok({})
}

packages_dir : Path.Path
packages_dir = Path.utf8("packages")

pack_docs! : { api_dir : Path.Path, out_file : Path.Path, roc_pin : Str, urls : List(Release.BundleUrl) } => Try({}, _)
pack_docs! = |{ api_dir, out_file, roc_pin, urls }| {
	markers = docs_markers({ roc_pin, urls })?
	var $missing = []
	for name in Sdk.package_names {
		if !api_dir.join(name).join("index.html").is_file!()? {
			$missing = $missing.append(name)
		}
	}
	if !$missing.is_empty() {
		return Err(NoApiHtml({ names: $missing, dir: api_dir.display() }))
	}
	scratch = Env.create_temp_dir!()?
	packed = match scratch.join("urls.json").write_utf8!(urls_json(markers)) {
		Ok({}) => write_tar_gz!({ out_file, folders: [{ dir: api_dir, names: Sdk.package_names }, { dir: scratch, names: ["urls.json"] }] })
		Err(PathErr(err, path)) => Err(PathErr(err, path))
	}
	removed = scratch.delete_all!()
	packed?
	removed?
	Ok({})
}

# The layout of Python's json.dumps(indent=2), which the earlier tarballs used.
urls_json : List(Release.Marker) -> Str
urls_json = |markers| {
	lines = markers.map(|{ key, value }| "  ${Json.to_str(key)}: ${Json.to_str(value)}")
	"{\n${Str.join_with(lines, ",\n")}\n}\n"
}

## The member names of a docs tarball and its urls.json, read with the system tar.
read_docs! : Str => Try({ members : List(Str), urls_file : [Missing, Read(List(Release.Marker))] }, _)
read_docs! = |docs_file| {
	listing = Cmd.new("tar").args(["-tzf", OsStr.from_str(docs_file)]).capture!()?
	stored = Text.lines(listing).drop_if(Str.is_empty)
	members = stored.map(member_name)
	urls_file = match stored.find_first(|name| member_name(name) == "urls.json") {
		Err(NotFound) => Missing
		Ok(name) => {
			text = Cmd.new("tar").args(["-xzOf", OsStr.from_str(docs_file), OsStr.from_str(name)]).capture!()?
			parsed : Try(Dict(Str, Str), _)
			parsed = Json.parse(text)
			dict = parsed ? |_| BadUrlsJson
			Read(dict.to_list().map(|(key, value)| { key, value }))
		}
	}
	Ok({ members, urls_file })
}

# Archives list a folder with a trailing slash, and some list ./ in front.
member_name : Str -> Str
member_name = |stored| stored.drop_prefix("./").drop_suffix("/")

## One line per problem with a docs tarball: a missing file, a missing or
## unknown key in urls.json, or a URL that names no asset of the release.
docs_problems : { members : List(Str), urls_file : [Missing, Read(List(Release.Marker))], release_base : Str, assets : List(Str) } -> List(Str)
docs_problems = |{ members, urls_file, release_base, assets: release_assets }| {
	markers = match urls_file {
		Missing => return ["the tarball has no urls.json"]
		Read(read) => read
	}
	url_keys = List.join([Sdk.package_names, docs_tools]).map(|name| "${name}_url")
	marker_keys = url_keys.append("roc_nightly")
	is_release_asset = |url| match url.split_last("/") {
		Ok({ before, after }) => before == release_base and release_assets.contains(after)
		Err(NotFound) => False
	}
	List.join([
		marker_keys.drop_if(|key| markers.any(|marker| marker.key == key)).map(|key| "urls.json has no ${key}"),
		markers.drop_if(|marker| marker_keys.contains(marker.key)).map(|marker| "urls.json has the unknown key ${marker.key}"),
		Sdk.package_names.drop_if(|name| members.contains("${name}/index.html")).map(|name| "the tarball has no ${name}/index.html"),
		url_keys
			.keep_oks(|key| markers.find_first(|marker| marker.key == key))
			.drop_if(|marker| is_release_asset(marker.value))
			.map(|marker| "${marker.key} ${marker.value} names no asset of ${release_base}"),
	])
}

describe : _ -> Str
describe = |problem| match problem {
	BadUrl(pair) => "--url takes name=url, not ${pair}"
	NoPlatformUrl => "the platform has no URL"
	NoLocalPlatform => "the app header names no local platform"
	NoUrl(names) => "no URL for ${Str.join_with(names, ", ")}"
	NoApiHtml({ names, dir }) => "no API HTML for ${Str.join_with(names, ", ")} in ${dir}"
	BadUrlsJson => "urls.json is not an object of strings"
	TarFailed(tar) => "${tar} could not write the archive. docs needs GNU tar (gtar on macOS)."
	BadExitStatus(output) => "tar could not read the archive:\n${output.stderr_utf8_lossy().trim()}"
	other => Str.inspect(other)
}

split_urls : List(Str), { words : List(Str), urls : List(Str) } -> Try({ words : List(Str), urls : List(Str) }, [Usage])
split_urls = |args, found| match args {
	[] => Ok(found)
	["--url", value, .. as rest] if !value.starts_with("--") => split_urls(rest, { ..found, urls: found.urls.append(value) })
	[arg, .. as rest] if arg.starts_with("--url=") => split_urls(rest, { ..found, urls: found.urls.append(arg.drop_prefix("--url=")) })
	[arg, ..] if arg.starts_with("--") => Err(Usage)
	[arg, .. as rest] => split_urls(rest, { ..found, words: found.words.append(arg) })
}

is_package_name : Str -> Bool
is_package_name = |name| {
	bytes = name.to_utf8()
	!bytes.is_empty() and bytes.all(|byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '_' or byte == '-')
}

## Each command takes its words in order, and --url may come anywhere.
expect {
	actual =
		\\app: ${Str.inspect(Release.parse(["app", "examples/cards", "out", "--url", "platform=p", "--url=camera=c"]))}
		\\notes: ${Str.inspect(Release.parse(["notes", "--url", "platform=p", "v0.1.0", "0.1.0"]))}
		\\docs: ${Str.inspect(Release.parse(["docs", "build/docs", "docs.tar.gz", "0.1.0"]))}
		\\check-docs: ${Str.inspect(Release.parse(["check-docs", "docs.tar.gz", "https://r", "a.tar.zst", "docs.tar.gz"]))}
	expected =
		\\app: Ok(App({ app_dir: "examples/cards", out_dir: "out", urls: ["platform=p", "camera=c"] }))
		\\notes: Ok(Notes({ roc_pin: "0.1.0", tag: "v0.1.0", urls: ["platform=p"] }))
		\\docs: Ok(Docs({ api_dir: "build/docs", out_file: "docs.tar.gz", roc_pin: "0.1.0", urls: [] }))
		\\check-docs: Ok(CheckDocs({ assets: ["a.tar.zst", "docs.tar.gz"], docs_file: "docs.tar.gz", release_base: "https://r" }))
	actual == expected
}

## A missing or extra word, a --url with no value and an unknown option are usage errors.
expect {
	actual = [
		[],
		["app", "examples/cards"],
		["notes", "v0.1.0", "0.1.0", "extra"],
		["check-docs", "docs.tar.gz", "https://r"],
		["check-docs", "docs.tar.gz", "https://r", "a", "--url", "platform=p"],
		["notes", "v0.1.0", "0.1.0", "--url"],
		["notes", "v0.1.0", "0.1.0", "--url", "--fast"],
		["docs", "build/docs", "docs.tar.gz", "0.1.0", "--fast"],
	].map(Release.parse)
	actual.all(|parsed| parsed == Err(Usage))
}

header =
	\\app [init] { pf: platform "../../platform/main.roc", roc: "nightly-2026-11-04-2622062", tools: "../../packages/tools/main.roc", linalg: "../../packages/linalg/main.roc" }
	\\
	\\import linalg.Quat
	\\

two_urls = [
	{ name: "platform", url: "https://example.com/p.tar.zst" },
	{ name: "linalg", url: "https://example.com/l.tar.zst" },
]

## The platform and each bundled package point at their URLs, an unbundled
## package at a copy beside the app, and the rest of the file stays.
expect {
	actual = point_header(header, two_urls)
	expected = Ok({
		source: \\app [init] { pf: platform "https://example.com/p.tar.zst", roc: "nightly-2026-11-04-2622062", tools: "tools/main.roc", linalg: "https://example.com/l.tar.zst" }
			\\
			\\import linalg.Quat
			\\
		,
		copied: ["tools"],
	})
	actual == expected
}

## An app needs a local platform, and the platform needs a URL.
expect {
	actual =
		\\remote platform: ${Str.inspect(point_header("app [init] { pf: platform \"https://example.com/p.tar.zst\" }\n", two_urls))}
		\\no platform URL: ${Str.inspect(point_header(header, two_urls.drop_first(1)))}
	expected =
		\\remote platform: Err(NoLocalPlatform)
		\\no platform URL: Err(NoPlatformUrl)
	actual == expected
}

## Only a quoted ../ path to a platform or a package main.roc is local.
expect {
	actual = ["../../platform/main.roc", "../packages/ui-kit_2/main.roc", "platform/main.roc", "../../packages/main.roc", "../../packages/a b/main.roc", "../../packages/mesh/Mesh.roc"].map(Release.local_package)
	expected = [Ok("platform"), Ok("ui-kit_2"), Err(NotLocal), Err(NotLocal), Err(NotLocal), Err(NotLocal)]
	actual == expected
}

## A path is found at any quote, but a quote that closes a path opens none.
expect {
	source = "a \"x\" \"../platform/main.roc\"../packages/mesh/main.roc\" \"../packages/ui/main.roc\""
	actual = point_header(source, two_urls)
	actual == Ok({ source: "a \"x\" \"https://example.com/p.tar.zst\"../packages/mesh/main.roc\" \"ui/main.roc\"", copied: ["ui"] })
}

base = "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0"

bundle_urls = [
	{ name: "platform", url: "${base}/platform-AAA.tar.zst" },
	{ name: "linalg", url: "${base}/linalg-BBB.tar.zst" },
	{ name: "mesh", url: "${base}/mesh-CCC.tar.zst" },
	{ name: "ui", url: "${base}/ui-DDD.tar.zst" },
	{ name: "camera", url: "${base}/camera-EEE.tar.zst" },
	{ name: "collide", url: "${base}/collide-FFF.tar.zst" },
	{ name: "controller", url: "${base}/controller-GGG.tar.zst" },
	{ name: "stream", url: "${base}/stream-HHH.tar.zst" },
	{ name: "websocket", url: "${base}/websocket-III.tar.zst" },
	{ name: "rocco_web", url: "${base}/rocco_web.py" },
]

## urls.json gives each bundle and tool URL under its marker name, and the Roc pin as roc_nightly.
expect {
	actual = docs_markers({ roc_pin: "0.1.0", urls: bundle_urls }).map_ok(urls_json)
	expected =
		\\{
		\\  "platform_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/platform-AAA.tar.zst",
		\\  "linalg_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/linalg-BBB.tar.zst",
		\\  "mesh_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/mesh-CCC.tar.zst",
		\\  "ui_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/ui-DDD.tar.zst",
		\\  "camera_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/camera-EEE.tar.zst",
		\\  "collide_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/collide-FFF.tar.zst",
		\\  "controller_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/controller-GGG.tar.zst",
		\\  "stream_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/stream-HHH.tar.zst",
		\\  "websocket_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/websocket-III.tar.zst",
		\\  "rocco_web_url": "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.2.0/rocco_web.py",
		\\  "roc_nightly": "0.1.0"
		\\}
		\\
	actual == Ok(expected)
}

## The docs need a URL for every bundle and tool.
expect {
	urls = bundle_urls.drop_if(|bundle| bundle.name == "mesh" or bundle.name == "rocco_web")
	docs_markers({ roc_pin: "0.1.0", urls }) == Err(NoUrl(["mesh", "rocco_web"]))
}

assets = ["platform-AAA.tar.zst", "linalg-BBB.tar.zst", "mesh-CCC.tar.zst", "ui-DDD.tar.zst", "camera-EEE.tar.zst", "collide-FFF.tar.zst", "controller-GGG.tar.zst", "stream-HHH.tar.zst", "websocket-III.tar.zst", "rocco_web.py", "docs.tar.gz"]

packed_members = List.join([
	Sdk.package_names.map(|name| [name, "${name}/index.html", "${name}/Module", "${name}/Module/index.html"]).join(),
	["urls.json"],
])

packed_markers = [
	{ key: "platform_url", value: "${base}/platform-AAA.tar.zst" },
	{ key: "linalg_url", value: "${base}/linalg-BBB.tar.zst" },
	{ key: "mesh_url", value: "${base}/mesh-CCC.tar.zst" },
	{ key: "ui_url", value: "${base}/ui-DDD.tar.zst" },
	{ key: "camera_url", value: "${base}/camera-EEE.tar.zst" },
	{ key: "collide_url", value: "${base}/collide-FFF.tar.zst" },
	{ key: "controller_url", value: "${base}/controller-GGG.tar.zst" },
	{ key: "stream_url", value: "${base}/stream-HHH.tar.zst" },
	{ key: "websocket_url", value: "${base}/websocket-III.tar.zst" },
	{ key: "rocco_web_url", value: "${base}/rocco_web.py" },
	{ key: "roc_nightly", value: "0.1.0" },
]

## A tarball passes when every URL names an asset of the release.
expect docs_problems({ members: packed_members, urls_file: Read(packed_markers), release_base: base, assets }) == []

## A URL fails when the release has no such asset or the URL is of another release.
expect {
	actual = [
		docs_problems({ members: packed_members, urls_file: Read(packed_markers), release_base: base, assets: assets.drop_if(|name| name == "mesh-CCC.tar.zst") }),
		docs_problems({ members: packed_members, urls_file: Read(packed_markers.map(|marker| if (marker.key == "ui_url") { ..marker, value: marker.value.replace_first("v0.2.0", "v0.1.0") } else marker)), release_base: base, assets }),
	]
	expected = [
		["mesh_url ${base}/mesh-CCC.tar.zst names no asset of ${base}"],
		["ui_url https://github.com/Pixelsprout/rocco-engine/releases/download/v0.1.0/ui-DDD.tar.zst names no asset of ${base}"],
	]
	actual == expected
}

## urls.json must hold each marker and no other key.
expect {
	markers = Read(packed_markers.drop_if(|marker| marker.key == "roc_nightly").append({ key: "sound_url", value: "${base}/sound.tar.zst" }))
	actual = docs_problems({ members: packed_members, urls_file: markers, release_base: base, assets })
	actual == ["urls.json has no roc_nightly", "urls.json has the unknown key sound_url"]
}

## The tarball must hold urls.json and the API index page of each bundle.
expect {
	actual = [
		docs_problems({ members: packed_members.drop_if(|name| name == "urls.json"), urls_file: Missing, release_base: base, assets }),
		docs_problems({ members: packed_members.drop_if(|name| name == "linalg/index.html"), urls_file: Read(packed_markers), release_base: base, assets }),
	]
	actual == [["the tarball has no urls.json"], ["the tarball has no linalg/index.html"]]
}

## The notes name the Roc pin and each bundle URL in --url order.
expect {
	actual = notes({ tag: "v0.1.0", roc_pin: "0.1.0", urls: two_urls })
	expected =
		\\rocco v0.1.0
		\\
		\\Built with Roc `0.1.0`. Use the same Roc to run an app on these bundles.
		\\
		\\| Bundle | URL |
		\\| --- | --- |
		\\| platform | https://example.com/p.tar.zst |
		\\| linalg | https://example.com/l.tar.zst |
		\\
	actual == expected
}

## A --url value is name=url. A repeated name keeps its place and takes the last URL.
expect {
	actual =
		\\good: ${Str.inspect(Release.parse_urls(["platform=https://a/p=1", "linalg=l", "platform=p2"]))}
		\\no sign: ${Str.inspect(Release.parse_urls(["platform"]))}
		\\no name: ${Str.inspect(Release.parse_urls(["=https://a"]))}
		\\no url: ${Str.inspect(Release.parse_urls(["platform="]))}
	expected =
		\\good: Ok([{ name: "platform", url: "p2" }, { name: "linalg", url: "l" }])
		\\no sign: Err(BadUrl("platform"))
		\\no name: Err(BadUrl("=https://a"))
		\\no url: Err(BadUrl("platform="))
	actual == expected
}
