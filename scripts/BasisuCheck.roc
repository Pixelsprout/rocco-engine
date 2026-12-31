import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.JsonValue
import lib.Text

BasisuCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc basisu-check
		\\
		\\Checks that each file in basis_universal/ but README.md is equal to the
		\\file of the upstream commit that README.md names. It asks the GitHub API
		\\for the hashes, so it needs the network.

	parse : List(Str) -> Try({}, [Usage])
	parse = |args| if (args.is_empty()) Ok({}) else Err(Usage)

	run! : {} => Try({}, [Exit(I32)])
	run! = |{}| match check!() {
		Ok(count) => {
			Stdout.line!("basisu-check: ${count.to_str()} files match upstream") ?? {}
			Ok({})
		}
		Err(problem) => {
			Stderr.line!("basisu-check: ${describe(problem)}") ?? {}
			Err(Exit(1))
		}
	}
}

folder = "basis_universal"

File : { path : Str, sha : Str }

check! : () => Try(U64, _)
check! = || {
	commit = find_commit(Path.utf8("${folder}/README.md").read_utf8!()?)?
	upstream = upstream_files(fetch!("https://api.github.com/repos/BinomialLLC/basis_universal/git/trees/${commit}?recursive=1")?)?
	listed = Cmd.new("git").args(["ls-files", "--cached", "--others", "--exclude-standard", folder].map(OsStr.from_str)).capture!()?
	paths = Text.lines(listed).keep_if(|line| !line.is_empty() and line != "${folder}/README.md")
	# --no-filters hashes the bytes on disk, as upstream has them.
	hashes = Cmd.new("git").args(List.join([["hash-object", "--no-filters", "--"], paths]).map(OsStr.from_str)).capture!()?
	copies = paths.map2(Text.lines(hashes).keep_if(|line| !line.is_empty()), |path, sha| { path: path.drop_prefix("${folder}/"), sha })
	match different({ copies, upstream }) {
		[] => Ok(copies.len())
		names => Err(Different({ commit, names }))
	}
}

# curl, not Http: basic-cli trusts only its bundled WebPKI roots, so it fails
# behind a proxy that re-signs TLS with a root from the OS trust store.
fetch! : Str => Try(Str, _)
fetch! = |url| {
	options = [
		"--fail",
		"--silent",
		"--show-error",
		"--location",
		"--max-time",
		"60",
		"--user-agent",
		"rocco-engine",
	]
	Cmd.new("curl").args(options.append(url).map(OsStr.from_str)).capture!()
}

# The first 40-digit hash in backticks.
find_commit : Str -> Try(Str, [NoCommit])
find_commit = |readme| readme.split_on("`").find_first(|part| part.count_utf8_bytes() == 40 and part.to_utf8().all(is_hex)).map_err(|_| NoCommit)

is_hex : U8 -> Bool
is_hex = |byte| (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'f')

upstream_files : Str -> Try(List(File), [BadTree])
upstream_files = |json| {
	read = || JsonValue.parse(json)?.get("tree")?.items()?.map_try(|entry| Ok({ path: entry.get("path")?.text()?, sha: entry.get("sha")?.text()? }))
	read().map_err(|_| BadTree)
}

# The copies that upstream does not have with the same bytes.
different : { copies : List(File), upstream : List(File) } -> List(Str)
different = |{ copies, upstream }| copies.keep_if(|copy| !upstream.contains(copy)).map(|copy| copy.path)

describe : _ -> Str
describe = |problem| match problem {
	NoCommit => "${folder}/README.md names no upstream commit"
	BadTree => "the GitHub API gave no file tree"
	Different({ commit, names }) => "these files differ from upstream ${commit}: ${Str.join_with(names, " ")}"
	other => Str.inspect(other)
}

## Other text in backticks is not the commit.
expect find_commit("at commit `820d071034adb8615a818b4a9f7916667236d9d8`, under `LICENSE`") == Ok("820d071034adb8615a818b4a9f7916667236d9d8")

## A README without a hash cannot pass.
expect find_commit("no hash, only `LICENSE`") == Err(NoCommit)

## Only the path and the hash of an entry count.
expect upstream_files("{\"tree\":[{\"path\":\"LICENSE\",\"sha\":\"ab\",\"size\":3}]}") == Ok([{ path: "LICENSE", sha: "ab" }])

## The API answers with a message and no tree when it refuses.
expect upstream_files("{\"message\":\"rate limit\"}") == Err(BadTree)

## A changed file and a file that upstream does not have are both different.
expect {
	upstream = [{ path: "LICENSE", sha: "ab" }, { path: "transcoder/a.h", sha: "cd" }, { path: "webgl/demo.html", sha: "ef" }]
	copies = [{ path: "LICENSE", sha: "ab" }, { path: "transcoder/a.h", sha: "00" }, { path: "extra.h", sha: "11" }]
	different({ copies, upstream }) == ["transcoder/a.h", "extra.h"]
}
