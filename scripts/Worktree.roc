import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.System
import lib.Text

Worktree := [].{
	usage =
		\\usage: roc scripts/tools.roc worktree new <path> <branch> [<base>] [--task <id>]
		\\       roc scripts/tools.roc worktree setup
		\\
		\\Makes a git worktree ready to build and test, on macOS.
		\\
		\\  new      Fetch origin, add a worktree at <path> on a new branch from
		\\           <base>, then set it up. The default <base> is ${default_base}.
		\\           It stops when a local <base> is behind its upstream.
		\\  --task   Stop, and remove the new worktree, when dex does not find
		\\           task <id> in it.
		\\  setup    Fill the submodules of this worktree, then build the sokol,
		\\           miniaudio and bc7 archives and the local inputs. It also puts the
		\\           pinned sokol-shdc in the user's cache, where builds find it.
		\\
		\\A new worktree starts with empty submodules and no built archives.
		\\Run setup again after a rebase or pull that moves a submodule pin.
		\\
		\\Exit status: 0 when the worktree is ready, 1 when a step failed or a
		\\check stopped it, 2 on a usage error, on another OS, or when a program
		\\could not start.

	NewOptions : { path : Str, branch : Str, base : Str, task : [NoTask, Task(Str)] }

	Options : [New(NewOptions), Setup]

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		["new", .. as rest] => parse_new(rest, { words: [], task: NoTask })
		["setup"] => Ok(Setup)
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match prepare!(options) {
		Ok({}) => Ok({})
		Err(Stopped(message)) => {
			Stderr.line!(message) ?? {}
			Err(Exit(1))
		}
		Err(CommandFailed(text)) => {
			Stderr.line!("worktree: ${text} failed") ?? {}
			Err(Exit(1))
		}
		Err(NotMacOS) => {
			Stderr.line!("worktree: macOS only. See the Requirements table in CONTRIBUTING.md.") ?? {}
			Err(Exit(2))
		}
		Err(CmdErr(err)) => {
			Stderr.line!("worktree: ${err.to_str()}") ?? {}
			Err(Exit(2))
		}
		Err(other) => {
			Stderr.line!("worktree: ${Str.inspect(other)}") ?? {}
			Err(Exit(2))
		}
	}
}

Command : { program : Str, args : List(Str) }

default_base = "origin/main"

prepare! : Worktree.Options => Try({}, _)
prepare! = |options| {
	match System.target!().os() {
		MacOS(_) => {}
		Linux(_) | Windows(_) => return Err(NotMacOS)
	}
	match options {
		Setup => {
			root = Cmd.new("git").args(["rev-parse", "--show-toplevel"]).capture!()?.trim()
			setup!(Path.utf8(root))
		}
		New(new) => {
			add!(new)?
			setup!(Path.canonicalize!(Path.utf8(new.path))?)
		}
	}
}

add! : Worktree.NewOptions => Try({}, _)
add! = |{ path, branch, base, task }| {
	if task != NoTask and !Cmd.check_available!("dex") {
		return Err(Stopped("worktree: --task needs dex on PATH."))
	}
	here = Path.utf8(".")
	call_in!(here, { program: "git", args: ["fetch", "origin"] })?
	check_base_fresh!(base)?
	# Without --no-track, a branch made from origin/main tracks main.
	call_in!(here, { program: "git", args: ["worktree", "add", "--no-track", "-b", branch, path, base] })?
	match task {
		NoTask => Ok({})
		Task(id) => match Cmd.new("dex").args(["show", OsStr.from_str(id)]).cwd(Path.utf8(path)).stdout(Null).call!() {
			Ok({}) => Ok({})
			Err(BadExitStatus(_)) => {
				call_in!(here, { program: "git", args: ["worktree", "remove", "--force", path] })?
				call_in!(here, { program: "git", args: ["branch", "-D", branch] })?
				Err(Stopped("worktree: task ${id} is not on ${base}."))
			}
			Err(other) => Err(other)
		}
	}
}

# A stale local main hides the tasks and commits that are on origin/main.
check_base_fresh! : Str => Try({}, _)
check_base_fresh! = |base| {
	is_branch = Cmd.new("git").args(["show-ref", "--verify", "--quiet", OsStr.from_str("refs/heads/${base}")]).run!()?.status == Exited(0)
	upstream = Cmd.new("git").args(["rev-parse", "--abbrev-ref", "--symbolic-full-name", OsStr.from_str("${base}@{upstream}")]).run!()?
	match (is_branch, upstream.status) {
		(True, Exited(0)) => {
			upstream_name = upstream.stdout_utf8_lossy().trim()
			count = Cmd.new("git").args(["rev-list", "--count", OsStr.from_str("${base}..${upstream_name}")]).capture!()?.trim()
			behind = U64.from_str(count) ? |_| UnexpectedCount(count)
			check_behind({ base, upstream: upstream_name, behind })
		}
		_ => Ok({})
	}
}

check_behind : { base : Str, upstream : Str, behind : U64 } -> Try({}, [Stopped(Str)])
check_behind = |{ base, upstream, behind }|
	if (behind == 0)
		Ok({})
	else
		Err(Stopped("worktree: ${base} is ${behind.to_str()} commit(s) behind ${upstream}.\nPull ${base}, or leave out <base> to use ${default_base}."))

setup! : Path => Try({}, _)
setup! = |root| {
	Stdout.line!("== submodules in ${root.display()}")?
	Stdout.line!("The clone can use SSH. If it seems stuck, approve the SSH key prompt (1Password).")?
	urls = Cmd.new("git").args(["config", "--file", ".gitmodules", "--get-regexp", "^submodule\\..*\\.url$"]).cwd(root).capture!()?
	call_in!(root, { program: "git", args: List.join([url_args(urls)?, ["submodule", "update", "--init"]]) })?
	check_submodules!(root)?
	call_in!(root, { program: "sh", args: ["scripts/macos/build-sokol.sh"] })?
	call_in!(root, { program: "sh", args: ["scripts/macos/build-miniaudio.sh"] })?
	call_in!(root, { program: "sh", args: ["scripts/macos/build-basisu.sh"] })?
	call_in!(root, { program: "sh", args: ["scripts/toolchain.sh", "run", "roc", "scripts/build.roc", "inputs"] })?
	# Only a build with shaders needs sokol-shdc, and it tries the download again.
	call_optional!(root, { program: "python3", args: ["platform/shader-tools/build.py", "--install", "--print-compiler"] })?
	# A mismatch does not stop setup. The check prints how to fix PATH.
	call_optional!(root, { program: "sh", args: ["scripts/toolchain.sh", "check"] })?
	Stdout.line!("== ready: ${root.display()}")?
	Stdout.line!("Next: sh scripts/toolchain.sh run roc scripts/build.roc host")
}

# git submodule update can exit 0 and still leave an empty folder, and the
# build fails much later.
check_submodules! : Path => Try({}, _)
check_submodules! = |root| {
	status = Cmd.new("git").args(["submodule", "status"]).cwd(root).capture!()?
	var $folders = []
	for submodule in submodules_in(status)? {
		folder = match submodule.clone {
			NotCloned => NotCloned
			Cloned => {
				# A folder that cannot be listed counts as empty.
				entries = Path.list!(root.join(submodule.path)) ?? []
				is_filled = entries.any(
					|entry| match entry.filename() {
						Ok(name) => name.display() != ".git"
						Err(_) => True
					},
				)
				if (is_filled) Filled else Empty
			}
		}
		$folders = $folders.append({ path: submodule.path, folder })
	}
	problems = problem_lines($folders)
	if problems.is_empty() {
		Ok({})
	} else {
		lines = List.join([["worktree: the submodules are not ready:"], problems, ["If a clone failed, run git submodule update --init outside the sandbox."]])
		Err(Stopped(Str.join_with(lines, "\n")))
	}
}

# The program prints its own error.
call_optional! : Path, Command => Try({}, _)
call_optional! = |dir, command| match call_in!(dir, command) {
	Ok({}) | Err(CommandFailed(_)) => Ok({})
	Err(other) => Err(other)
}

call_in! : Path, Command => Try({}, _)
call_in! = |dir, command| match Cmd.new(OsStr.from_str(command.program)).args(command.args.map(OsStr.from_str)).cwd(dir).call!() {
	Ok({}) => Ok({})
	Err(BadExitStatus(_)) => Err(CommandFailed(Str.join_with(List.join([[command.program], command.args]), " ")))
	Err(other) => Err(other)
}

parse_new : List(Str), { words : List(Str), task : [NoTask, Task(Str)] } -> Try(Worktree.Options, [Usage])
parse_new = |args, found| match args {
	["--task", id, .. as rest] => parse_new(rest, { ..found, task: Task(id) })
	[word, ..] if word.starts_with("-") => Err(Usage)
	[word, .. as rest] => parse_new(rest, { ..found, words: found.words.append(word) })
	[] => match found.words {
		[path, branch] => Ok(New({ path, branch, base: default_base, task: found.task }))
		[path, branch, base] => Ok(New({ path, branch, base, task: found.task }))
		_ => Err(Usage)
	}
}

# Every worktree shares .git/config. A URL there can name a local folder, and git
# refuses to clone a submodule from one.
url_args : Str -> Try(List(Str), [UnexpectedUrl(Str)])
url_args = |urls| {
	var $args = []
	for line in Text.lines(urls) {
		if line != "" {
			{ before: key, after: url } = line.split_first(" ") ? |_| UnexpectedUrl(line)
			$args = $args.append("-c").append("${key}=${url}")
		}
	}
	Ok($args)
}

Submodule : { path : Str, clone : [Cloned, NotCloned] }

submodules_in : Str -> Try(List(Submodule), [UnexpectedStatus(Str)])
submodules_in = |status| {
	var $submodules = []
	for line in Text.lines(status) {
		if line != "" {
			bytes = line.to_utf8()
			clone = if (bytes.first() == Ok('-')) NotCloned else Cloned
			match Str.from_utf8_lossy(bytes.drop_first(1)).split_on(" ") {
				[_commit, path, ..] => {
					$submodules = $submodules.append({ path, clone })
				}
				_ => return Err(UnexpectedStatus(line))
			}
		}
	}
	Ok($submodules)
}

problem_lines : List({ path : Str, folder : [NotCloned, Empty, Filled] }) -> List(Str)
problem_lines = |folders| folders.join_map(
	|{ path, folder }| match folder {
		NotCloned => ["  ${path} is not cloned."]
		Empty => ["  ${path} is empty. Run: git -C ${path} checkout -f HEAD -- ."]
		Filled => []
	},
)

## The clone takes each URL from .gitmodules.
expect {
	urls =
		\\submodule.glue.url https://example.com/glue.git
		\\submodule.clay.url https://example.com/clay.git
		\\
	url_args(urls) == Ok(["-c", "submodule.glue.url=https://example.com/glue.git", "-c", "submodule.clay.url=https://example.com/clay.git"])
}

## A leading - marks a submodule that is not cloned. A + or a space marks one that is.
expect {
	status =
		\\ e6cc36941ab2af5d81107617039d6f527a1c660b clay (v0.14-99-ge6cc369)
		\\+2768e7b997cf40186a0d8559603e2612cb178807 glue (heads/main)
		\\-baf5f3e28f8923a8efbc7007f9720066286e7972 sokol-odin
		\\
	expected = [
		{ path: "clay", clone: Cloned },
		{ path: "glue", clone: Cloned },
		{ path: "sokol-odin", clone: NotCloned },
	]
	submodules_in(status) == Ok(expected)
}

## Only a missing or empty folder is a problem, and an empty one says how to fill it.
expect {
	folders = [
		{ path: "clay", folder: Filled },
		{ path: "glue", folder: NotCloned },
		{ path: "sokol-odin", folder: Empty },
	]
	expected = [
		"  glue is not cloned.",
		"  sokol-odin is empty. Run: git -C sokol-odin checkout -f HEAD -- .",
	]
	problem_lines(folders) == expected
}

## A local base that is level with its upstream is fresh.
expect check_behind({ base: "main", upstream: "origin/main", behind: 0 }) == Ok({})

## A local base behind its upstream stops new, and the message says how to fix it.
expect {
	expected =
		\\worktree: main is 3 commit(s) behind origin/main.
		\\Pull main, or leave out <base> to use origin/main.
	check_behind({ base: "main", upstream: "origin/main", behind: 3 }) == Err(Stopped(expected))
}

## new takes a path and a branch, and starts from origin/main.
expect Worktree.parse(["new", "../wt", "feat/x"]) == Ok(New({ path: "../wt", branch: "feat/x", base: "origin/main", task: NoTask }))

## --task can come before, between or after the words, and a third word is the base.
expect Worktree.parse(["new", "../wt", "--task", "uf01vcjf", "feat/x", "main"]) == Ok(New({ path: "../wt", branch: "feat/x", base: "main", task: Task("uf01vcjf") }))

## setup takes no arguments.
expect Worktree.parse(["setup"]) == Ok(Setup)

## Any other option, a missing task id, or a wrong word count is a usage error.
expect [["new", "../wt", "feat/x", "--force"], ["new", "../wt", "feat/x", "--task"], ["new", "../wt"], ["new", "a", "b", "c", "d"], ["setup", "x"], []].all(|args| Worktree.parse(args) == Err(Usage))
