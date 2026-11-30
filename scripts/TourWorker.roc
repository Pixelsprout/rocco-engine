import "../tour/compile-worker/build.zig.zon" as worker_zon : Str
import "linux/Dockerfile" as linux_dockerfile : Str
import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import lib.JsonValue
import LinkStubs
import Release
import RocPatches

## The Tour compile worker and its source bundle. `roc scripts/tools.roc tour`
## runs it.
TourWorker := [].{

	## Intermediate files stay out of build/tour/, which holds only the Tour artifacts.
	work : Path.Path
	work = Path.utf8("build/tour-work")

	## Builds compile-worker.wasm with the build id, and copies it and
	## compile-worker.mjs into out. The first build downloads the pinned Roc
	## package and takes a few minutes.
	build_worker! : { out : Path.Path, build_id : Str } => Try({}, _)
	build_worker! = |{ out, build_id }| {
		zig = TourWorker.check_zig!()?
		deps = TourWorker.empty_roc_deps!()?
		prefix = TourWorker.work.join("zig-out").absolute!()?
		Cmd.new(OsStr.from_str(zig))
			.args(["build", "--prefix", prefix.display(), "-Droc-deps-path=${deps.display()}", "-Dbuild-id=${build_id}"].map(OsStr.from_str))
			.cwd(worker_dir.absolute!()?)
			.call!()?
		out.create_all!()?
		prefix.join("compile-worker.wasm").copy!(out.join("compile-worker.wasm"))?
		worker_dir.join("js").join("compile-worker.mjs").copy!(out.join("compile-worker.mjs"))?
		Ok({})
	}

	## Writes the Roc sources of the platform and each package, and the folder
	## that each --url mounts, as one JSON file for the compile worker.
	write_source_bundle! : { urls : List(Release.BundleUrl), out : Path.Path } => Try({}, _)
	write_source_bundle! = |{ urls, out }| {
		folders = package_folders!()?
		var $files = []
		for folder in folders {
			for path in roc_files!(folder.dir)? {
				$files = $files.append({ path, text: Path.utf8(path).read_utf8!()? })
			}
		}
		text = source_bundle({ folders, files: $files, urls })?
		match out.parent() {
			Ok(parent) => parent.create_all!()?
			Err(NoParent) => {}
		}
		out.write_utf8!(text)
	}

	## The build id of the worker and the Preview: git describe --always --dirty.
	build_id! : () => Try(Str, _)
	build_id! = || Ok(Cmd.new("git").args(["describe", "--always", "--dirty"]).capture!()?.trim())

	## The zig in ZIG, else zig on PATH. Fails unless it is ZIG_VERSION.
	check_zig! : () => Try(Str, _)
	check_zig! = || {
		zig = Env.var_str!("ZIG") ?? "zig"
		want = RocPatches.pin!("ZIG_VERSION")?
		got = Cmd.new(OsStr.from_str(zig)).args(["version"]).capture!()?.trim()
		if (got == want) Ok(zig) else Err(WrongZig({ zig, got, want }))
	}

	## Roc's build.zig needs an LLVM bundle at configure time unless it gets a
	## local one. The Tour links no LLVM, so an empty bundle skips the fetch.
	empty_roc_deps! : () => Try(Path.Path, _)
	empty_roc_deps! = || {
		deps = TourWorker.work.join("roc-deps-empty")
		deps.join("include").create_all!()?
		deps.join("lib").create_all!()?
		deps.absolute!()
	}
}

worker_dir : Path.Path
worker_dir = Path.utf8("tour/compile-worker")

# The root the worker mounts the bundle at. App headers resolve against it.
bundle_root = "/rocco"

# Host link inputs and tools, not Roc modules of the platform or a package.
skipped_folders = ["targets", "shader-tools", "assets"]

codeload_prefix = "\"https://codeload.github.com/roc-lang/roc/tar.gz/"

Folder : { name : Str, dir : Str }

package_folders! : () => Try(List(Folder), _)
package_folders! = || {
	var $names = []
	for entry in Path.utf8("packages").list!()? {
		if entry.join("main.roc").is_file!() ?? False {
			$names = $names.append(entry.filename()?.display())
		}
	}
	Ok(LinkStubs.sort_strs($names).map(|name| { name, dir: "packages/${name}" }).prepend({ name: "platform", dir: "platform" }))
}

# The .roc files under dir, a folder's own before its subfolders', in name order.
roc_files! : Str => Try(List(Str), _)
roc_files! = |dir| {
	var $files = []
	var $folders = []
	for entry in Path.utf8(dir).list!()? {
		name = entry.filename()?.display()
		if entry.is_dir!()? {
			if !skipped_folders.contains(name) {
				$folders = $folders.append(name)
			}
		} else if name.ends_with(".roc") {
			$files = $files.append("${dir}/${name}")
		}
	}
	var $all = LinkStubs.sort_strs($files)
	for name in LinkStubs.sort_strs($folders) {
		$all = $all.concat(roc_files!("${dir}/${name}")?)
	}
	Ok($all)
}

# The layout of Python's json.dump(..., separators=(",", ":"), sort_keys=True).
source_bundle : { folders : List(Folder), files : List({ path : Str, text : Str }), urls : List(Release.BundleUrl) } -> Try(Str, [UnknownUrl(List(Str))])
source_bundle = |{ folders, files, urls }| {
	unknown = urls.drop_if(|bundle| folders.any(|folder| folder.name == bundle.name)).map(|bundle| bundle.name)
	if !unknown.is_empty() {
		return Err(UnknownUrl(LinkStubs.sort_strs(unknown)))
	}
	by_key = |left, right| LinkStubs.compare_strs(left.key, right.key)
	file_members = files.map(|{ path, text }| { key: "${bundle_root}/${path}", value: JsonValue.String(text) }).sort_with(by_key)
	mounts = urls.keep_oks(
		|bundle| folders.find_first(|folder| folder.name == bundle.name).map_ok(|folder| { key: bundle.url, value: JsonValue.String("${bundle_root}/${folder.dir}") }),
	).sort_with(by_key)
	bundle = JsonValue.Object([{ key: "files", value: JsonValue.Object(file_members) }, { key: "urls", value: JsonValue.Object(mounts) }])
	Ok("${bundle.to_compact_str()}\n")
}

## The Roc commit in the codeload URL of the roc dependency in build.zig.zon.
zon_roc_commit : Str -> Try(Str, [NoRocUrl])
zon_roc_commit = |text| {
	for line in text.split_on("\n") {
		match line.split_first(codeload_prefix) {
			Ok({ before, after }) if before.trim().drop_suffix("=").trim() == ".url" => {
				commit = match after.split_first("\"") {
					Ok(parts) => parts.before
					Err(NotFound) => ""
				}
				bytes = commit.to_utf8()
				if !bytes.is_empty() and bytes.all(|byte| (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'f')) {
					return Ok(commit)
				}
			}
			_ => {}
		}
	}
	Err(NoRocUrl)
}

## The worker builds the Roc commit of the Dockerfile.
expect zon_roc_commit(worker_zon) == RocPatches.find_pin(linux_dockerfile, "ROC_COMMIT").map_err(|_| NoRocUrl)

## The commit is read from the codeload URL, and a zon with no Roc URL fails.
expect {
	zon = ".roc = .{\r\n    .url = \"https://codeload.github.com/roc-lang/roc/tar.gz/abc123\",\r\n    .hash = \"roc-0.0.0-X\",\n},\n"
	actual = [zon_roc_commit(zon), zon_roc_commit(".dependencies = .{},\n"), zon_roc_commit(".url = \"https://codeload.github.com/roc-lang/roc/tar.gz/main\",")]
	actual == [Ok("abc123"), Err(NoRocUrl), Err(NoRocUrl)]
}

sample_folders = [{ name: "platform", dir: "platform" }, { name: "linalg", dir: "packages/linalg" }]

sample_files = [
	{ path: "platform/main.roc", text: "platform \"\"\n" },
	{ path: "platform/Draw.roc", text: "module [Draw]\n" },
	{ path: "packages/linalg/main.roc", text: "package [Vec3] {}\n" },
]

## The bundle holds the sources in repo layout below /rocco, with sorted keys,
## as Python's json.dump wrote it.
expect {
	expected = "{\"files\":{\"/rocco/packages/linalg/main.roc\":\"package [Vec3] {}\\n\",\"/rocco/platform/Draw.roc\":\"module [Draw]\\n\",\"/rocco/platform/main.roc\":\"platform \\\"\\\"\\n\"},\"urls\":{}}\n"
	source_bundle({ folders: sample_folders, files: sample_files, urls: [] }) == Ok(expected)
}

## Each pinned URL maps to its bundle folder.
expect {
	urls = [{ name: "platform", url: "https://example.com/platform-AAA.tar.zst" }, { name: "linalg", url: "https://example.com/linalg-BBB.tar.zst" }]
	expected = "{\"files\":{},\"urls\":{\"https://example.com/linalg-BBB.tar.zst\":\"/rocco/packages/linalg\",\"https://example.com/platform-AAA.tar.zst\":\"/rocco/platform\"}}\n"
	source_bundle({ folders: sample_folders, files: [], urls }) == Ok(expected)
}

## A URL for an unknown package fails.
expect source_bundle({ folders: sample_folders, files: [], urls: [{ name: "nope", url: "https://example.com/nope-A.tar.zst" }] }) == Err(UnknownUrl(["nope"]))
