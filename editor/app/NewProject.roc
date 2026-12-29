import ProjectPath
import project.ProjectName
import ui.Widget

## The form for a new project: what the person typed, the folder that it gives
## and what is wrong with it. The host checks the folder again, because only the
## host sees the disk.
NewProject := [].{

	## `copy` is the folder of an engine copy, for `Local`. It keeps its text
	## under `Released`.
	Form : { name : Str, parent : Str, engine : [Released, Local], copy : Str }

	Field : [Name, Parent, Copy]

	## What the host needs to make the project.
	Order : { folder : ProjectPath, name : Str, engine : [Released, Local(ProjectPath)] }

	## Why the host made nothing. The Str of `Other` is for the person.
	Failure : [NoParent, NotEmpty, NoEngine, NoPath, Other(Str)]

	## `at` is the field to change.
	Wrong : { at : Field, says : Str }

	## The first parent folder is the one that the Editor started in. An app that
	## starts from the desktop has the top folder of the disk there, so the folder
	## of the newest project comes next.
	first_parent : { folder : [NoFolder, Folder(ProjectPath)], newest : [NoProject, Project(ProjectPath)] } -> [NoFolder, Folder(ProjectPath)]
	first_parent = |{ folder, newest }| match (folder, newest) {
		(Folder(path), _) if path.parent() != path => folder
		(_, Project(path)) => Folder(path.parent())
		(_, NoProject) => NoFolder
	}

	start : { folder : [NoFolder, Folder(ProjectPath)], newest : [NoProject, Project(ProjectPath)] } -> Form
	start = |from| {
		parent = match NewProject.first_parent(from) {
			Folder(path) => path.to_str()
			NoFolder => ""
		}
		{ name: "", parent, engine: Released, copy: "" }
	}

	## The new folder, for the person to see before the project is there.
	preview : Form, Widget.System -> Str
	preview = |{ name, parent, .. }, system| {
		typed = folder_name(name)
		folder = if (typed == "") "..." else typed
		match ProjectPath.read(parent, system) {
			Ok(home) => home.inside({ name: folder, system }).to_str()
			Err(_) => "...${ProjectPath.separator(system)}${folder}"
		}
	}

	order : Form, Widget.System -> Try(Order, Wrong)
	order = |{ name: typed, parent, engine, copy }, system| {
		folder = folder_name(typed)
		path = |text, at, nothing| ProjectPath.read(text, system).map_err(
			|refusal| match refusal {
				Empty => { at, says: nothing }
				NoHome => { at, says: ProjectPath.advice(NoHome, system) }
				NotFull => { at, says: ProjectPath.advice(NotFull, system) }
			},
		)
		if folder == "" {
			return Err({ at: Name, says: no_letter })
		}
		name = ProjectName.check(typed.trim()) ? |problem| {
			at: Name,
			says: match problem {
				Blank => no_letter
				TooLong => "This name is too long. Use a shorter one."
				BadCharacter => "A name cannot have a \", a \\ or a $ in it."
			},
		}
		if ProjectName.is_device(folder) {
			return Err({ at: Name, says: "Windows keeps the name ${folder} for itself. Use another name." })
		}
		home = path(parent, Parent, "Type or paste the path of the folder that gets the new one.")?
		from = match engine {
			Released => Released
			Local => Local(path(copy, Copy, "Type or paste the path of a copy of the engine.")?)
		}
		Ok({ folder: home.inside({ name: folder, system }), name, engine: from })
	}

	## What to change after a failure of the host.
	wrong : Order, Failure -> Wrong
	wrong = |{ folder, engine, .. }, failure| {
		copy = match engine {
			Local(path) => path.to_str()
			Released => ""
		}
		match failure {
			NoParent => { at: Parent, says: "There is no folder at ${folder.parent().to_str()}." }
			NotEmpty => { at: Name, says: "${folder.to_str()} has files in it. Nothing changed. Use another name or parent folder." }
			NoEngine => { at: Copy, says: "${copy} is not a copy of the engine. It needs a platform folder in it." }
			NoPath => { at: Copy, says: "A project names its engine copy by a relative path, and there is none to ${copy}. Put both on one drive, in folders with no \", \\ or $ in their names." }
			Other(says) => { at: Name, says }
		}
	}
}

no_letter = "Type a name with at least one letter from A to Z or one number."

# The name of the folder: the letters and the digits of the project's name
# in lower case, with one "-" in each other place.
folder_name : Str -> Str
folder_name = |name| {
	plain = name.with_ascii_lowercased().to_utf8().map(|byte| if ((byte >= 'a' and byte <= 'z') or (byte >= '0' and byte <= '9')) byte else ' ')
	Str.join_with(Str.from_utf8_lossy(plain).split_on(" ").drop_if(Str.is_empty), "-")
}

typed : NewProject.Form
typed = { name: "Orchard Run", parent: "/home/pip/games", engine: Released, copy: "" }

## The folder name has only the characters that every system and every shell take.
expect ["Orchard Run", "  Pip's 2nd -- game! ", "a/b\\c", "..", "Été", "v1.2"].map(folder_name) == ["orchard-run", "pip-s-2nd-game", "a-b-c", "", "t", "v1-2"]

## The form shows the folder while the person types. A text that is not a path yet shows as "...".
expect {
	forms = [typed, { ..typed, name: "" }, { ..typed, parent: "games" }, { ..typed, parent: "/" }]
	windows = NewProject.preview({ ..typed, parent: "C:\\games\\" }, Windows)
	(forms.map(|form| NewProject.preview(form, MacOS)), windows) == (["/home/pip/games/orchard-run", "/home/pip/games/...", ".../orchard-run", "/orchard-run"], "C:\\games\\orchard-run")
}

## A good form gives the host the whole folder, the name as typed and the packages.
expect {
	local = { ..typed, name: " Orchard Run ", engine: Local, copy: "'/home/pip/rocco engine/'" }
	(NewProject.order(typed, MacOS), NewProject.order(local, MacOS)) == (
		Ok({ folder: "/home/pip/games/orchard-run", name: "Orchard Run", engine: Released }),
		Ok({ folder: "/home/pip/games/orchard-run", name: "Orchard Run", engine: Local("/home/pip/rocco engine") }),
	)
}

## Each mistake names its field. The path of an engine copy counts only for `Local`.
expect {
	at = |form| match NewProject.order(form, MacOS) {
		Ok(_) => "none"
		Err({ at: field, says }) => "${Str.inspect(field)}: ${says}"
	}
	long = "a".repeat(65)
	names = ["", "?!", long, "Say \"hi\"", "Con", "LPT 1"].map(|name| at({ ..typed, name }))
	paths = [{ ..typed, parent: "" }, { ..typed, parent: "~/games" }, { ..typed, parent: "games" }, { ..typed, engine: Local }, { ..typed, copy: "x" }].map(at)
	actual = Str.join_with(names.concat(paths), "\n")
	expected =
		\\Name: Type a name with at least one letter from A to Z or one number.
		\\Name: Type a name with at least one letter from A to Z or one number.
		\\Name: This name is too long. Use a shorter one.
		\\Name: A name cannot have a ", a \\ or a $ in it.
		\\Name: Windows keeps the name con for itself. Use another name.
		\\none
		\\Parent: Type or paste the path of the folder that gets the new one.
		\\Parent: Type the whole path, such as /Users/pip/games/village. The Editor does not know the folder that ~ stands for.
		\\Parent: Type the whole path, such as /Users/pip/games/village.
		\\Copy: Type or paste the path of a copy of the engine.
		\\none
	actual == expected
}

## The first parent folder is the start folder, or else the folder of the newest project.
expect {
	newest = Project("/home/pip/games/village")
	places = [{ folder: Folder("/work"), newest }, { folder: Folder("/"), newest }, { folder: NoFolder, newest }, { folder: Folder("C:\\"), newest: Project("C:\\games\\a") }, { folder: NoFolder, newest: NoProject }]
	places.map(|place| NewProject.start(place).parent) == ["/work", "/home/pip/games", "/home/pip/games", "C:\\games", ""]
}

## A failure of the host points at the field that the person can change.
expect {
	order = { folder: "/games/orchard", name: "Orchard", engine: Local("/rocco") }
	found = [NoParent, NotEmpty, NoEngine, NoPath, Other("Disk full.")].map(|failure| NewProject.wrong(order, failure))
	(found.map(|{ at, .. }| at), found.first().map_ok(|{ says, .. }| says)) == ([Parent, Name, Copy, Copy, Name], Ok("There is no folder at /games."))
}
