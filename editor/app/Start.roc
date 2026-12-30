import ProjectPath
import pf.Config
import pf.Vocabulary

## What the start arguments ask for: a project folder, then a Prefab in it. With
## none, the launcher asks the person.
Start := [].{

	## `Pick` is a project with no Prefab to open, and `Refused` opens no project.
	## The message says why.
	Result : [Launcher, Open({ folder : Str, root : Str }), Pick({ folder : Str, message : Str }), Refused(Str)]

	## The folder for `Launch.assets`, or "" when no project opens.
	assets : Vocabulary.Config -> Str
	assets = |config| match config.args {
		[folder] | [folder, _] => "${folder}/assets"
		_ => ""
	}

	## The folder that the Editor started in. A run that keeps nothing has none.
	started_in : Vocabulary.Config -> [NoFolder, Folder(ProjectPath)]
	started_in = |config| if (config.folder == "") NoFolder else Folder(ProjectPath.trusted(config.folder))

	## The Prefabs of the project. The Editor's own assets hold none.
	prefabs : Vocabulary.Config -> List(Str)
	prefabs = |config| config.assets.keep_if(|name| name.starts_with("prefab/"))

	## Check the arguments against the names that the host found.
	read : Vocabulary.Config -> Result
	read = |config| {
		names = prefabs(config)
		match config.args {
			[] => Launcher
			[_, _, _, ..] => Refused("The Editor takes two arguments, a project folder and a Prefab, such as: ${example}")
			[folder, ..] if names.is_empty() => Pick({ folder, message: "There is no Prefab in ${folder}/assets/prefabs. Check the project folder. A relative path starts at the folder that you run the Editor from." })
			[folder] => Pick({ folder, message: "Open a Prefab from the Assets Pane." })
			[folder, root] if names.contains(root) => Open({ folder, root })
			[folder, root] => Pick({ folder, message: "${folder} has no Prefab named ${root}. Open one from the Assets Pane." })
		}
	}
}

example = "examples/village prefab/village"

village : List(Str) -> Vocabulary.Config
village = |args| { ..Config.empty, args, assets: ["image/editor_icons", "prefab/house_a", "prefab/village"] }

## The first argument is the project folder and the second is the Prefab.
expect {
	config = village(["examples/village", "prefab/village"])
	(Start.assets(config), Start.read(config)) == ("examples/village/assets", Open({ folder: "examples/village", root: "prefab/village" }))
}

## No arguments start the launcher. It loads no project, and a refused start loads none either.
expect (Start.assets(village([])), Start.read(village([])), Start.assets(village(["a", "b", "c"]))) == ("", Launcher, "")

## A folder alone, a Prefab that is not there and a folder without one open the project with no Prefab. A third argument opens nothing.
expect {
	missing = { ..Config.empty, args: ["examples/nowhere", "prefab/village"], assets: ["image/editor_icons"] }
	says = |config, words| match Start.read(config) {
		Pick({ folder, message }) => folder == config.args.first() ?? "" and message.contains(words)
		_ => False
	}
	(
		says(village(["examples/village"]), "Open a Prefab"),
		says(village(["examples/village", "prefab/inn"]), "no Prefab named prefab/inn"),
		says(missing, "examples/nowhere/assets/prefabs"),
		Start.prefabs(village([])),
		Start.read(village(["a", "b", "c"])),
	) == (True, True, True, ["prefab/house_a", "prefab/village"], Refused("The Editor takes two arguments, a project folder and a Prefab, such as: ${example}"))
}
