import Launcher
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
		input.folders.map(|{ path, result }| Folder({ path, found: found(result) })),
	])

	command : Launcher.Request -> Command
	command = |request| match request {
		Check(path) => CheckFolder(path)
		Open({ folder, last: Prefab(name) }) => Restart([folder, name])
		Open({ folder, last: NoPrefab }) => Restart([folder])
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
	HasAssets => Project
	Empty | HasFiles => NoAssets
	Missing => Missing
	Failed(BadPath) => Unreadable("It is not a full path.")
	Failed(NotSupported) => Unreadable("This system has no folders.")
	Failed(Unreadable(why)) => Unreadable(why)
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

## A failed write comes before the folder that a project waits for.
expect {
	input = {
		..Input.empty,
		folders: [{ path: "/a", result: HasAssets }, { path: "/b", result: HasFiles }, { path: "/c", result: Failed(Unreadable("Access denied")) }],
		restarts: [StartFailed("No file")],
		values: [{ key: "theme", result: Saved }, { key: "k", result: Removed }, { key: "theme", result: Failed(WriteFailed("C:\\Store\\value-theme: permission denied")) }],
	}
	Host.answers(input) == [Removed("k"), NotSaved("permission denied"), NotOpened("No file"), Folder({ path: "/a", found: Project }), Folder({ path: "/b", found: NoAssets }), Folder({ path: "/c", found: Unreadable("Access denied") })]
}
