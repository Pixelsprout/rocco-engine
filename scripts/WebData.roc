import pf.Path
import lib.JsonValue
import lib.Text

## The data file of a Web page: index.data holds the asset bytes, and
## index.data.js puts them into the Emscripten FS before main runs.
## rocco_web.py writes the same files for a game's Web build.
WebData := [].{

	## A folder that the page creates in the FS: its parent path and its name.
	Folder : { parent : Str, name : Str }

	## A file of index.data: its FS path and the file it comes from.
	AssetFile : { path : Str, source : Path.Path }

	## An index.data entry: the FS path and the byte range of its data.
	Entry : { path : Str, start : U64, end : U64 }

	## The folders and files under assets as FS paths below /assets, without
	## dotfiles, in the order of Python's os.walk with sorted names. The engine
	## never reads a shaders/<name>.sources folder, so a page leaves it out.
	asset_files! : Path.Path => Try({ folders : List(Folder), files : List(AssetFile) }, _)
	asset_files! = |assets| {
		walked = walk!({ dir: assets, fs_path: "/assets" })?
		Ok({ folders: walked.folders.prepend({ parent: "/", name: "assets" }), files: walked.files })
	}

	## The FS path of the asset file list in index.data. The web host takes its
	## names on disk from it, because a Game page fetches most files later.
	file_list_path : Str
	file_list_path = "/asset-files.txt"

	## The asset file list: each FS path below the page, without its first
	## "/", one per line.
	file_list : List(Str) -> Str
	file_list = |paths| Str.join_with(paths.map(|path| "${path.drop_prefix("/")}\n"), "")

	## index.data.js: it fetches index.data at once, then fills the Emscripten
	## FS in preRun, before main runs. index.js reads Module.preRun when it
	## loads, after this script. For the Tour, the Preview loader names
	## index.data and index.wasm through globalThis.tourLocateFile.
	data_loader : { folders : List(Folder), entries : List(Entry), page : [Game, Tour] } -> Str
	data_loader = |{ folders, entries, page }| {
		dirs = JsonValue.Array(folders.map(|{ parent, name }| JsonValue.Array([JsonValue.String(parent), JsonValue.String(name)])))
		files = JsonValue.Array(entries.map(|{ path, start, end }| JsonValue.Array([JsonValue.String(path), JsonValue.Int(start.to_i64_wrap()), JsonValue.Int(end.to_i64_wrap())])))
		(locate, url) = match page {
			Game => ("", "\"index.data\"")
			Tour => ("\n\tModule[\"locateFile\"] = globalThis.tourLocateFile;", "Module[\"locateFile\"](\"index.data\", \"\")")
		}
		head =
			\\(function () {
			\\	var Module = window.Module;${locate}
			\\	var dirs = ${dirs.to_str()};
			\\	var files = ${files.to_str()};
			\\	var data = fetch(${url}).then(function (response) {
			\\
		"${head}${loader_body}"
	}
}

loader_body =
	\\		if (!response.ok) {
	\\			throw new Error(response.status + " " + response.url);
	\\		}
	\\		return response.arrayBuffer();
	\\	});
	\\	Module["preRun"] = Module["preRun"] || [];
	\\	Module["preRun"].push(function () {
	\\		Module["addRunDependency"]("index.data");
	\\		data.then(function (buffer) {
	\\			var bytes = new Uint8Array(buffer);
	\\			dirs.forEach(function (dir) { Module["FS_createPath"](dir[0], dir[1], true, true); });
	\\			files.forEach(function (file) { Module["FS_createDataFile"](file[0], null, bytes.subarray(file[1], file[2]), true, true, true); });
	\\			Module["removeRunDependency"]("index.data");
	\\		}, function (error) {
	\\			console.error(error);
	\\			window.dispatchEvent(new CustomEvent("rocco:stopped", { detail: { reason: "load", message: "The page could not load index.data." } }));
	\\		});
	\\	});
	\\})();
	\\

## itch.io takes at most this many files in one upload.
page_file_limit : U64
page_file_limit = 1000

## True when the file goes into index.data. A Game page packs the shaders
## and every Prefab, so a World Load walks with no fetch, and the host
## fetches each other file when a Load needs it. A Tour page packs every
## file.
packed : { path : Str, page : [Game, Tour] } -> Bool
packed = |{ path, page }| match page {
	Game => path.starts_with("/assets/shaders/") or path.starts_with("/assets/prefabs/")
	Tour => True
}

## An error when the page has more files than itch.io takes.
file_count_problem : U64 -> Try({}, [TooManyFiles(Str)])
file_count_problem = |count|
	if (count > page_file_limit)
		Err(TooManyFiles("the page has ${count.to_str()} files, but itch.io takes at most 1,000 in an upload. Use fewer asset files."))
	else
		Ok({})

walk! : { dir : Path.Path, fs_path : Str } => Try({ folders : List(WebData.Folder), files : List(WebData.AssetFile) }, _)
walk! = |{ dir, fs_path }| {
	var $dir_names = []
	var $file_names = []
	for entry in dir.list!()? {
		name = entry.filename()?.display()
		if entry.is_dir!()? {
			$dir_names = $dir_names.append(name)
		} else {
			$file_names = $file_names.append(name)
		}
	}
	kept = kept_folders({ fs_path, names: $dir_names })
	var $folders = kept.map(|name| { parent: fs_path, name })
	var $files = kept_files($file_names).map(|name| { path: "${fs_path}/${name}", source: dir.join(name) })
	for name in kept {
		inner = walk!({ dir: dir.join(name), fs_path: "${fs_path}/${name}" })?
		$folders = $folders.concat(inner.folders)
		$files = $files.concat(inner.files)
	}
	Ok({ folders: $folders, files: $files })
}

kept_folders : { fs_path : Str, names : List(Str) } -> List(Str)
kept_folders = |{ fs_path, names }| Text.sort(names.drop_if(|name| name.starts_with(".") or (fs_path == "/assets/shaders" and name.ends_with(".sources"))))

kept_files : List(Str) -> List(Str)
kept_files = |names| Text.sort(names.drop_if(|name| name.starts_with(".")))

sample_folders = [{ parent: "/", name: "assets" }, { parent: "/assets", name: "meshes" }, { parent: "/assets", name: "sound" }]

sample_entries = [{ path: "/assets/meshes/pip.glb", start: 0, end: 3 }, { path: "/assets/sound/blip.wav", start: 3, end: 7 }]

## A game page loads index.data by name. The text is rocco_web.data_loader's.
expect {
	expected =
		\\(function () {
		\\	var Module = window.Module;
		\\	var dirs = [["/", "assets"], ["/assets", "meshes"], ["/assets", "sound"]];
		\\	var files = [["/assets/meshes/pip.glb", 0, 3], ["/assets/sound/blip.wav", 3, 7]];
		\\	var data = fetch("index.data").then(function (response) {
		\\
	WebData.data_loader({ folders: sample_folders, entries: sample_entries, page: Game }) == "${expected}${loader_body}"
}

## The Tour's Preview loader names index.data. The text is rocco_web.data_loader's with locate_file.
expect {
	expected =
		\\(function () {
		\\	var Module = window.Module;
		\\	Module["locateFile"] = globalThis.tourLocateFile;
		\\	var dirs = [["/", "assets"], ["/assets", "meshes"], ["/assets", "sound"]];
		\\	var files = [["/assets/meshes/pip.glb", 0, 3], ["/assets/sound/blip.wav", 3, 7]];
		\\	var data = fetch(Module["locateFile"]("index.data", "")).then(function (response) {
		\\		if (!response.ok) {
		\\			throw new Error(response.status + " " + response.url);
		\\		}
		\\		return response.arrayBuffer();
		\\	});
		\\	Module["preRun"] = Module["preRun"] || [];
		\\	Module["preRun"].push(function () {
		\\		Module["addRunDependency"]("index.data");
		\\		data.then(function (buffer) {
		\\			var bytes = new Uint8Array(buffer);
		\\			dirs.forEach(function (dir) { Module["FS_createPath"](dir[0], dir[1], true, true); });
		\\			files.forEach(function (file) { Module["FS_createDataFile"](file[0], null, bytes.subarray(file[1], file[2]), true, true, true); });
		\\			Module["removeRunDependency"]("index.data");
		\\		}, function (error) {
		\\			console.error(error);
		\\			window.dispatchEvent(new CustomEvent("rocco:stopped", { detail: { reason: "load", message: "The page could not load index.data." } }));
		\\		});
		\\	});
		\\})();
		\\
	WebData.data_loader({ folders: sample_folders, entries: sample_entries, page: Tour }) == expected
}

## A page has no dotfile, and no .sources folder directly under shaders, in name order.
expect {
	actual = [
		kept_folders({ fs_path: "/assets", names: ["sound", ".git", "meshes", "a.sources"] }),
		kept_folders({ fs_path: "/assets/shaders", names: ["wind.sources", "packs"] }),
		kept_files(["pip.glb", ".DS_Store", "Pip.glb"]),
	]
	actual == [["a.sources", "meshes", "sound"], ["packs"], ["Pip.glb", "pip.glb"]]
}

## A Game page packs the shaders and the Prefabs. A Tour page packs every file.
expect {
	paths = ["/assets/shaders/wind.shaderpack", "/assets/prefabs/world.json", "/assets/meshes/tree.glb", "/assets/sound/blip.wav", "/assets/prefabs.txt"]
	game = paths.keep_if(|path| packed({ path, page: Game }))
	tour = paths.keep_if(|path| packed({ path, page: Tour }))
	game == ["/assets/shaders/wind.shaderpack", "/assets/prefabs/world.json"] and tour == paths
}

## The file list names each file below the page, one per line.
expect WebData.file_list(["/assets/meshes/tree.glb", "/assets/sky/clear/px.png"]) == "assets/meshes/tree.glb\nassets/sky/clear/px.png\n"

expect WebData.file_list([]) == ""

## A page of 1,000 files uploads. One more file stops the build.
expect file_count_problem(1000) == Ok({})

expect file_count_problem(1001) == Err(TooManyFiles("the page has 1001 files, but itch.io takes at most 1,000 in an upload. Use fewer asset files."))
