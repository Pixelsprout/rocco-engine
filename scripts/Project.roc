import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Text

Project := [].{
	usage =
		\\usage: roc scripts/tools.roc project new <folder> [--name <name>] [--engine <path>]
		\\       roc scripts/tools.roc project check
		\\
		\\Makes a new game from the Editor's Template, ${template}. The Editor's
		\\New project form makes the same files.
		\\
		\\  new       Make <folder>. Its parent must exist, and <folder> must not
		\\            exist yet or be empty. The whole project appears there, or
		\\            nothing does.
		\\  --name    The name in the title and the README. The default is the
		\\            last part of <folder>.
		\\  --engine  Use the platform and the packages of the engine copy at
		\\            <path>, which must be built. Without it, the project names
		\\            a release by URL.
		\\  check     Make a project with the release and one with this engine, in
		\\            a temporary folder in build. Check, test, build and run each one. It
		\\            needs the network and a built host.
		\\
		\\Exit status: 0 when the project is there or the check passed, 1 when it
		\\is not, 2 on a usage error or when a program could not start.

	NewOptions : { folder : Str, name : [FromFolder, Name(Str)], engine : [Released, Local(Str)] }

	Options : [New(NewOptions), Check]

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		["new", folder, .. as rest] if folder != "" and !folder.starts_with("--") => parse_new(rest, { folder, name: FromFolder, engine: Released })
		["check"] => Ok(Check)
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| {
		done = match options {
			New(new) => make!(new).map_ok(|_| "made ${new.folder}")
			Check => check!({})
		}
		match done {
			Ok(message) => {
				Stdout.line!("project: ${message}") ?? {}
				Ok({})
			}
			Err(Refused(message)) => {
				Stderr.line!("project: ${message}") ?? {}
				Err(Exit(1))
			}
			Err(CmdErr(err)) => {
				Stderr.line!("project: ${err.to_str()}") ?? {}
				Err(Exit(2))
			}
			Err(other) => {
				Stderr.line!("project: ${Str.inspect(other)}") ?? {}
				Err(Exit(1))
			}
		}
	}

	## Makes the project, or refuses with a reason and changes nothing.
	make! : NewOptions => Try({}, _)
	make! = |{ folder, name: asked, engine }| {
		target = Path.absolute!(Path.utf8(folder))?
		last = target.filename().map_ok(Path.display) ?? ""
		name = match asked {
			Name(text) => text.trim()
			FromFolder => last
		}
		if !is_folder_name(last) {
			return Err(Refused("${folder} cannot name a folder on macOS, Linux and Windows. Nothing changed."))
		}
		if !is_name(name) {
			return Err(Refused("the name must have 1 to ${name_limit.to_str()} bytes and no control character, \", \\ or $. Nothing changed."))
		}
		parent = target.parent() ? |_| Refused("${folder} has no parent folder.")
		if !(parent.is_dir!() ?? False) {
			return Err(Refused("there is no folder at ${parent.display()}. Nothing changed."))
		}
		is_there = target.is_sym_link!() ?? False or target.exists!() ?? False
		if is_there {
			is_empty = target.type!()? == IsDir and target.list!()?.is_empty()
			if !is_empty {
				return Err(Refused("${folder} is not an empty folder. Nothing changed."))
			}
		}
		locals = match engine {
			Released => []
			Local(path) => local_packages!({ engine: path, parent, last })?
		}
		files = read_template!({ name, locals })?
		stage = Env.create_temp_dir_in!(parent, ".rocco-new-")?
		written = write!(files, { stage, target, is_there })
		if written.is_err() {
			stage.delete_all!() ? |_| Refused("the project is not whole, and ${stage.display()} holds a part of it. Remove that folder.")
		}
		written
	}

	## Each file of a folder by its path in the folder, in the order of the paths.
	tree! : Path.Path => Try(List({ path : Str, bytes : List(U8) }), _)
	tree! = |folder| {
		files = files_below!(folder, "")?
		Ok(files.sort_with(|a, b| Text.compare(a.path, b.path)))
	}
}

template = "editor/app/assets/template"

name_mark = "{{project_name}}"

# engine/project.odin has the same rules.
name_limit : U64
name_limit = 64

device_names : List(Str)
device_names = {
	ports = ["com", "lpt"].join_map(|port| List.from_iter((1.U64).to(9)).map(|number| "${port}${number.to_str()}"))
	["con", "prn", "aux", "nul"].concat(ports)
}

parse_new : List(Str), Project.NewOptions -> Try(Project.Options, [Usage])
parse_new = |args, options| match args {
	[] => Ok(New(options))
	["--name", name, .. as rest] if options.name == FromFolder => parse_new(rest, { ..options, name: Name(name) })
	["--engine", path, .. as rest] if options.engine == Released and path != "" => parse_new(rest, { ..options, engine: Local(path) })
	_ => Err(Usage)
}

has_any : Str, List(U8) -> Bool
has_any = |text, refused| text.to_utf8().any(|byte| byte < 0x20 or byte == 0x7f or refused.contains(byte))

is_name : Str -> Bool
is_name = |name| name.trim() != "" and name.count_utf8_bytes() <= name_limit and !has_any(name, ['"', '\\', '$'])

is_folder_name : Str -> Bool
is_folder_name = |name| {
	is_edge_plain = name != "" and !name.starts_with(".") and !name.starts_with(" ") and !name.ends_with(".") and !name.ends_with(" ")
	stem = (name.split_on(".").first() ?? name).trim_end().with_ascii_lowercased()
	is_edge_plain and !has_any(name, "<>:\"/\\|?*".to_utf8()) and !device_names.contains(stem)
}

# The path of each package of an engine copy, as an app header in the new folder
# names it.
Package : { name : Str, path : Str }

local_packages! : { engine : Str, parent : Path.Path, last : Str } => Try(List(Package), _)
local_packages! = |{ engine, parent, last }| {
	if !(Path.utf8(engine).join("platform").join("main.roc").is_file!() ?? False) {
		return Err(Refused("${engine} is not a copy of the engine. It needs a platform folder in it. Nothing changed."))
	}
	root = Path.canonicalize!(Path.utf8(engine))?
	from = Path.canonicalize!(parent)?.join(last)
	relative = relative_path({ from: from.display(), to: root.display() }) ? |_| Refused("there is no relative path to ${engine} that a Roc header can hold. Nothing changed.")
	var $locals = [{ name: "platform", path: "${relative}/platform/main.roc" }]
	for folder in root.join("packages").list!()? {
		if folder.join("main.roc").is_file!() ?? False {
			name = folder.filename().map_ok(Path.display) ?? ""
			$locals = $locals.append({ name, path: "${relative}/packages/${name}/main.roc" })
		}
	}
	Ok($locals)
}

# Both paths are whole and have no link in them. Windows can start such a path
# with \\?\.
relative_path : { from : Str, to : Str } -> Try(Str, [NoPath])
relative_path = |{ from, to }| {
	parts = |path| (if (path.starts_with("/")) path else path.drop_prefix("\\\\?\\").replace_each("\\", "/")).split_on("/")
	common = parts(from).map2(parts(to), |a, b| a == b).find_first_index(|is_same| !is_same) ?? parts(from).len().min(parts(to).len())
	path = Str.join_with(List.repeat("..", parts(from).len() - common).concat(parts(to).drop_first(common)), "/")
	# A Windows path starts with its drive, so two drives have no common part.
	if (common == 0 or path == "" or has_any(path, ['"', '\\', '$'])) Err(NoPath) else Ok(path)
}

# A URL of a package ends in <package>-<hash>.tar.zst.
point_at : Str, List(Package) -> Str
point_at = |source, locals| {
	path_for = |text| {
		file = text.split_on("/").last() ?? ""
		is_bundle = text.starts_with("https://") and file.ends_with(".tar.zst")
		match file.split_last("-") {
			Ok({ before, .. }) if is_bundle => locals.find_first(|package_at| package_at.name == before).map_ok(|package_at| package_at.path) ?? text
			_ => text
		}
	}
	Str.join_with(source.split_on("\"").map(path_for), "\"")
}

File : { path : List(Str), content : [Folder, Bytes(List(U8))] }

# The Template's own files, as engine/project_native.odin picks them: the .roc
# files, README.md and assets, with no link and no hidden file.
read_template! : { name : Str, locals : List(Package) } => Try(List(File), _)
read_template! = |{ name, locals }| {
	root = Path.utf8(template)
	if !(root.join("main.roc").is_file!() ?? False) {
		return Err(Refused("${template} is missing. Run from the repository root."))
	}
	var $files = []
	for path in root.list!()? {
		file = path.filename().map_ok(Path.display) ?? ""
		is_text = !file.starts_with(".") and (file.ends_with(".roc") or file == "README.md")
		match path.type!()? {
			IsFile if is_text => {
				filled = path.read_utf8!()?.replace_each(name_mark, name)
				text = if (file.ends_with(".roc")) point_at(filled, locals) else filled
				$files = $files.append({ path: [file], content: Bytes(text.to_utf8()) })
			}
			IsDir if file == "assets" => {
				$files = $files.concat(read_folder!(path, [file])?)
			}
			_ => {}
		}
	}
	Ok($files)
}

# A folder comes before its files.
read_folder! : Path.Path, List(Str) => Try(List(File), _)
read_folder! = |folder, at| {
	var $files = [{ path: at, content: Folder }]
	for path in folder.list!()? {
		file = path.filename().map_ok(Path.display) ?? ""
		if !file.starts_with(".") {
			match path.type!()? {
				IsFile => {
					$files = $files.append({ path: at.append(file), content: Bytes(path.read_bytes!()?) })
				}
				IsDir => {
					$files = $files.concat(read_folder!(path, at.append(file))?)
				}
				_ => {}
			}
		}
	}
	Ok($files)
}

# create_temp_dir_in! gives the stage to its owner only, so the project gets a
# folder of its own in it, with the usual permissions.
write! : List(File), { stage : Path.Path, target : Path.Path, is_there : Bool } => Try({}, _)
write! = |files, { stage, target, is_there }| {
	project = stage.join("project")
	project.create_dir!()?
	for { path, content } in files {
		place = path.fold(project, |folder, part| folder.join(part))
		match content {
			Folder => place.create_dir!()?
			Bytes(bytes) => place.write_bytes!(bytes)?
		}
	}
	# It fails for a folder that something filled in the meantime.
	if is_there {
		target.delete_empty!()?
	}
	project.rename!(target)?
	stage.delete_empty!()
}

check! : {} => Try(Str, _)
check! = |{}| {
	# The system's temporary folder can be on another drive, which has no relative
	# path to the engine.
	Path.create_all!(Path.utf8("build"))?
	scratch = Env.create_temp_dir_in!(Path.utf8("build"), "project-check-")?
	checked = check_projects!(scratch)
	scratch.delete_all!()?
	checked.map_ok(|{}| "a new project works with the release and with this engine")
}

check_projects! : Path.Path => Try({}, _)
check_projects! = |scratch| {
	for { folder, engine } in [{ folder: "local", engine: Local(".") }, { folder: "released", engine: Released }] {
		project = scratch.join(folder)
		order = { folder: project.display(), name: Name("Project check"), engine }
		Project.make!(order)?
		before = Project.tree!(project)?
		match Project.make!(order) {
			Err(Refused(_)) if Project.tree!(project)? == before => {}
			_ => return Err(Refused("a second new in ${folder} was not refused, or it changed a file"))
		}
		for args in [["check", "main.roc"], ["test", "main.roc"], ["build", "--output=./${binary}", "main.roc"]] {
			call!(project, { program: "roc", args })?
		}
		check_run!(project)?
	}
	Ok({})
}

# Windows runs only a file with this end.
binary : Str
binary = "project.exe"

# The host logs an asset that is missing or that it cannot read, and still ends
# with 0, so any other line is a failure.
check_run! : Path.Path => Try({}, _)
check_run! = |project| {
	Stdout.line!("== ${binary}, Headless for 60 frames")?
	env = [("ROCCO_HEADLESS", "1"), ("ROCCO_EXIT_AFTER_FRAMES", "60")].map(|(name, value)| (OsStr.from_str(name), OsStr.from_str(value)))
	output = Cmd.new(project.join(binary).to_os_str()).envs(env).cwd(project).run!()?
	lines = Text.lines("${output.stdout_utf8_lossy()}${output.stderr_utf8_lossy()}").drop_if(Str.is_empty)
	if (output.status == Exited(0) and lines == ["Frame Count: 60"]) Ok({}) else Err(Refused("the game did not run cleanly: ${Str.inspect(output.status)} ${Str.inspect(lines)}"))
}

call! : Path.Path, { program : Str, args : List(Str) } => Try({}, _)
call! = |cwd, { program, args }| {
	text = Str.join_with([program].concat(args), " ")
	Stdout.line!("== ${text}")?
	match Cmd.new(OsStr.from_str(program)).args(args.map(OsStr.from_str)).cwd(cwd).call!() {
		Ok({}) => Ok({})
		Err(BadExitStatus(_)) => Err(Refused("${text} failed"))
		Err(other) => Err(other)
	}
}

files_below! : Path.Path, Str => Try(List({ path : Str, bytes : List(U8) }), _)
files_below! = |folder, before| {
	var $found = []
	for path in folder.list!()? {
		name = "${before}${path.filename().map_ok(Path.display) ?? ""}"
		if path.is_dir!()? {
			$found = $found.concat(files_below!(path, "${name}/")?)
		} else {
			$found = $found.append({ path: name, bytes: path.read_bytes!()? })
		}
	}
	Ok($found)
}

## new takes a folder and its two options, in any order and once each.
expect {
	all = Project.parse(["new", "../orchard", "--engine", ".", "--name", "Orchard Run"])
	wrong = [[], ["new"], ["new", "--name", "a"], ["new", "a", "--name"], ["new", "a", "--name", "b", "--name", "c"], ["new", "a", "b"], ["check", "a"]]
	(all, Project.parse(["new", "a"]), Project.parse(["check"]), wrong.map(Project.parse).all(|result| result == Err(Usage))) == (
		Ok(New({ folder: "../orchard", name: Name("Orchard Run"), engine: Local(".") })),
		Ok(New({ folder: "a", name: FromFolder, engine: Released })),
		Ok(Check),
		True,
	)
}

## The names follow the rules of the host.
expect {
	good = ["orchard", "my game", "v1.2", "Été", "console", "com10"]
	bad = ["", ".", "..", ".a", " a", "a ", "a.", "a\\b", "a:b", "a*", "a\n", "CON", "nul.txt", "Lpt1", "con .a"]
	names = ["Orchard", "Pip's 2nd game", "a/b", "a".repeat(64)]
	no_names = ["", "  ", "a\"b", "a\\b", "a\$", "a\nb", "a".repeat(65)]
	(good.all(is_folder_name), bad.any(is_folder_name), names.all(is_name), no_names.any(is_name)) == (True, False, True, False)
}

## The path goes up to the common folder. Two Windows drives have none.
expect {
	places = [
		{ from: "/home/pip/games/a", to: "/home/pip/rocco engine" },
		{ from: "/home/pip/rocco/examples/a", to: "/home/pip/rocco" },
		{ from: "C:\\games\\a", to: "C:\\rocco" },
		{ from: "\\\\?\\C:\\games\\a", to: "\\\\?\\C:\\rocco" },
		{ from: "\\\\?\\C:\\games\\a", to: "\\\\?\\D:\\rocco" },
		{ from: "/a", to: "/roc\$co" },
	]
	places.map(relative_path) == [Ok("../../rocco engine"), Ok("../.."), Ok("../../rocco"), Ok("../../rocco"), Err(NoPath), Err(NoPath)]
}

## Only the URL of a package that the engine has becomes a path.
expect {
	header =
		\\app [init] { pf: platform "https://e.com/v1/platform-Ab1.tar.zst", x: "https://e.com/x-Cd2.tar.zst", roc: "0.1.0" }
		\\title = "platform-Ab1.tar.zst"
	expected =
		\\app [init] { pf: platform "../platform/main.roc", x: "https://e.com/x-Cd2.tar.zst", roc: "0.1.0" }
		\\title = "platform-Ab1.tar.zst"
	point_at(header, [{ name: "platform", path: "../platform/main.roc" }]) == expected
}
