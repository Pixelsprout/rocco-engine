import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.JsonValue

ForestAssets := [].{
	run! : () => Try({}, [Exit(I32)])
	run! = || match prepare!() {
		Ok({}) => Ok({})
		Err(problem) => {
			Stderr.line!("forest-assets: ${Str.inspect(problem)}") ?? {}
			Err(Exit(1))
		}
	}
}

manifest_path = "examples/forest/assets/manifest.json"

cache_dir = "build/forest-assets"

prepare! : () => Try({}, _)
prepare! = || {
	manifest = JsonValue.parse(Path.utf8(manifest_path).read_utf8!()?)?
	url = manifest.get("url")?.text()?
	sha256 = manifest.get("sha256")?.text()?
	files = manifest.get("files")?.items()?.map_try(
		|entry| {
			path = entry.get("path")?.text()?
			if !is_safe_path(path) {
				return Err(UnsafePath(path))
			}
			Ok({ path, sha256: entry.get("sha256")?.text()? })
		},
	)?
	cache = Path.utf8(cache_dir)
	cache.create_all!()?
	archive = cache.join("${sha256}.tar.gz")
	if !(archive.is_file!() ?? Bool.False) {
		# curl uses the OS trust store, including roots installed by a network proxy.
		call!("curl", ["--fail", "--location", "--silent", "--show-error", "--connect-timeout", "30", "--max-time", "300", "--output", "${cache_dir}/download.tmp", url])?
		bytes = cache.join("download.tmp").read_bytes!()?
		verify({ bytes, expected: sha256, name: "download" })?
		archive.write_bytes!(bytes)?
		cache.join("download.tmp").delete!()?
	}
	verify({ bytes: archive.read_bytes!()?, expected: sha256, name: "cached archive" })?
	stage = cache.join("stage")
	if stage.is_dir!() ?? Bool.False {
		stage.delete_all!()?
	}
	stage.create_all!()?
	archive_path = Path.canonicalize!(archive)?
	Cmd.new("tar").args(["-xzf", archive_path.to_os_str()]).cwd(stage).call!()?
	# Verify every member before replacing any installed asset.
	for file in files {
		verify({ bytes: stage.join(file.path).read_bytes!()?, expected: file.sha256, name: file.path })?
	}
	assets = Path.utf8("examples/forest/assets")
	for file in files {
		parts = file.path.split_on("/")
		folder = Str.join_with(parts.drop_last(1), "/")
		if !folder.is_empty() {
			assets.join(folder).create_all!()?
		}
		assets.join(file.path).write_bytes!(stage.join(file.path).read_bytes!()?)?
	}
	call!("roc", ["examples/forest/tools/generate.roc"])?
	Stdout.line!("Forest assets are ready.")?
	Ok({})
}

verify : { bytes : List(U8), expected : Str, name : Str } -> Try({}, [ChecksumMismatch(Str)])
verify = |{ bytes, expected, name }| {
	if Crypto.SHA256.hash(bytes).to_hex() == expected {
		Ok({})
	} else {
		Err(ChecksumMismatch(name))
	}
}

is_safe_path : Str -> Bool
is_safe_path = |path| {
	!path.is_empty() and !path.starts_with("/") and !path.contains("\\") and !path.contains(":") and path.split_on("/").all(|part| part != ".." and part != "." and !part.is_empty())
}

call! : Str, List(Str) => Try({}, _)
call! = |program, args| Cmd.new(OsStr.from_str(program)).args(args.map(OsStr.from_str)).call!()

expect verify({ bytes: "asset".to_utf8(), expected: "0000000000000000000000000000000000000000000000000000000000000000", name: "asset" }).is_err()

expect {
	bytes = "asset".to_utf8()
	verify({ bytes, expected: Crypto.SHA256.hash(bytes).to_hex(), name: "asset" }) == Ok({})
}

expect ["meshes/ash.glb", "SOURCES.md"].all(is_safe_path)

expect ["../x", "/x", "x/../../y", "C:/x", "x\\y", "x//y"].all(|path| !is_safe_path(path))
