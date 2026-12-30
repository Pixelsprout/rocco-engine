import Launcher
import NewProject
import ProjectPath
import pf.Input
import pf.Vocabulary exposing [Command]

## The launcher's Requests as Commands of the host, and the host's results as
## its Answers, with a reason that a person can read.
Host := [].{

	## The results of the Store come first, as `Launcher.receive` needs.
	answers : Vocabulary.Input -> List(Launcher.Answer)
	answers = |input| List.join([
		input.values.keep_oks(
			|{ key, result }| match result {
				Removed => Ok(Removed(key))
				Failed(error) => Ok(NotSaved(value_reason(error)))
				Saved => Err(NoAnswer)
			},
		),
		restart_failures(input).map(|reason| NotOpened(reason)),
		input.projects.map(
			|{ folder, result }| match result {
				Made => Made(ProjectPath.trusted(folder))
				Failed(error) => NotMade({ folder: ProjectPath.trusted(folder), failure: failure_of(error) })
			},
		),
		input.choices.keep_oks(choice_of),
		input.folders.map(|{ path, result }| Folder({ path: ProjectPath.trusted(path), real: ProjectPath.trusted(real_path(result) ?? path), found: found(result) })),
	])

	command : Launcher.Request -> Command
	command = |request| match request {
		Check(path) => CheckFolder(path.to_str())
		Open({ folder, last: Prefab(name) }) => Restart([folder.to_str(), name])
		Open({ folder, last: NoPrefab }) => Restart([folder.to_str()])
		Make({ folder, name, engine }) => MakeProject({
			folder: folder.to_str(),
			name,
			engine: match engine {
				Released => Released
				Local(path) => Local(path.to_str())
			},
		})
		Choose({ title, start }) => ChooseFolder({
			title,
			start: match start {
				Folder(path) => path.to_str()
				NoFolder => ""
			},
		})
		Save(saved) => SaveValue(saved)
		Remove(key) => RemoveValue(key)
		Copy(text) => Copy(text)
	}

	## Why each write of a value failed.
	value_failures : Vocabulary.Input -> List(Str)
	value_failures = |input| input.values.keep_oks(
		|{ result, .. }| match result {
			Failed(error) => Ok(value_reason(error))
			_ => Err(Worked)
		},
	)

	## Why the host could not look at a folder.
	folder_failure : [BadPath, NotSupported, Unreadable(Str)] -> Str
	folder_failure = |error| match error {
		BadPath => "It is not a full path."
		NotSupported => "This system has no folders."
		Unreadable(why) => why
	}

	## Why the program did not start again.
	restart_failures : Vocabulary.Input -> List(Str)
	restart_failures = |input| input.restarts.map(
		|error| match error {
			BadArgs => "The path is too long."
			NotSupported => "This system cannot start the Editor again."
			StartFailed(why) => why
		},
	)
}

found : Vocabulary.FolderCheck -> Launcher.Found
found = |check| match check {
	Found({ holds: Assets, .. }) => Project
	Found(_) => NoAssets
	Missing => Missing
	Failed(error) => Unreadable(Host.folder_failure(error))
}

real_path : Vocabulary.FolderCheck -> Try(Str, [NoFolder])
real_path = |check| match check {
	Found({ real, .. }) => Ok(real)
	_ => Err(NoFolder)
}

choice_of : Vocabulary.FolderChoice -> Try(Launcher.Answer, [StillOpen])
choice_of = |choice| match choice {
	Chosen(path) => Ok(Chosen(ProjectPath.trusted(path)))
	Cancelled => Ok(NotChosen(Cancelled))
	Failed(AlreadyOpen) => Err(StillOpen)
	Failed(NotUtf8) => Ok(NotChosen(Failed("The Editor cannot read the name of this folder. Choose another one.")))
	Failed(NotAvailable(why)) => Ok(NotChosen(Failed("There is no folder dialog: ${why.drop_suffix(".")}. Type or paste the path.")))
	Failed(BadStart) | Failed(BadTitle) => Ok(NotChosen(Failed("The folder dialog did not open. Type or paste the path.")))
}

failure_of : Vocabulary.ProjectError -> NewProject.Failure
failure_of = |error| match error {
	NoParent => NoParent
	NotEmpty => NotEmpty
	NoEngine => NoEngine
	NoPath => NoPath
	BadFolder => Other("The system cannot use this folder name. Use another name.")
	BadName => Other("A project cannot have this name. Use another one.")
	NoTemplate => Other("This Editor has no Template for a new project. Its assets folder is not whole.")
	NotSupported => Other("This system cannot make a folder.")
	WriteFailed({ why, left: Nothing }) => Other("The system did not make the project: ${why}. Nothing changed.")
	WriteFailed({ why, left: Part(left) }) => Other("The system did not make the project: ${why}. Remove ${left}, which holds a part of it.")
}

value_reason : Vocabulary.ValueError -> Str
value_reason = |error| match error {
	BadKey => "The key is not valid."
	NoStore => "The Editor has no Store."
	TooLarge => "The value is too large."
	# The host names the whole path of its file first. The bar has no room for it.
	WriteFailed(why) => why.split_on(": ").last() ?? why
}

## A project opens with its last Prefab, or with its folder alone.
expect [Prefab("prefab/yard"), NoPrefab].map(|last| Host.command(Open({ folder: "/a b", last }))) == [Restart(["/a b", "prefab/yard"]), Restart(["/a b"])]

## The dialog gives a folder, a cancel or words for the person. A second request gets no answer, because the first dialog is still open.
expect {
	choices = [Chosen("/g/a"), Cancelled, Failed(AlreadyOpen), Failed(NotAvailable("no portal answers.")), Failed(NotUtf8)]
	commands = [Folder(ProjectPath.trusted("/g")), NoFolder].map(|start| Host.command(Choose({ title: "Choose a project", start })))
	(Host.answers({ ..Input.empty, choices }), commands) == (
		[
			Chosen("/g/a"),
			NotChosen(Cancelled),
			NotChosen(Failed("There is no folder dialog: no portal answers. Type or paste the path.")),
			NotChosen(Failed("The Editor cannot read the name of this folder. Choose another one.")),
		],
		["/g", ""].map(|start| ChooseFolder({ title: "Choose a project", start })),
	)
}

## A failed write comes before the folder that a project waits for.
expect {
	input = {
		..Input.empty,
		folders: [{ path: "/a", result: Found({ real: "/real", holds: Assets }) }, { path: "/b", result: Found({ real: "/b", holds: Files }) }, { path: "/c", result: Failed(Unreadable("Access denied")) }],
		restarts: [StartFailed("No file")],
		values: [{ key: "theme", result: Saved }, { key: "k", result: Removed }, { key: "theme", result: Failed(WriteFailed("C:\\Store\\value-theme: permission denied")) }],
	}
	Host.answers(input) == [Removed("k"), NotSaved("permission denied"), NotOpened("No file"), Folder({ path: "/a", real: "/real", found: Project }), Folder({ path: "/b", real: "/b", found: NoAssets }), Folder({ path: "/c", real: "/c", found: Unreadable("Access denied") })]
}

## A new project comes back made, or with what the person can change. A part that stays has its path in the reason.
expect {
	results = [Made, Failed(NotEmpty), Failed(WriteFailed({ why: "disk full", left: Nothing })), Failed(WriteFailed({ why: "disk full", left: Part("/g/.rocco-new-1") }))]
	Host.answers({ ..Input.empty, projects: results.map(|result| { folder: "/g/a", result }) }) == [
		Made("/g/a"),
		NotMade({ folder: "/g/a", failure: NotEmpty }),
		NotMade({ folder: "/g/a", failure: Other("The system did not make the project: disk full. Nothing changed.") }),
		NotMade({ folder: "/g/a", failure: Other("The system did not make the project: disk full. Remove /g/.rocco-new-1, which holds a part of it.") }),
	]
}
