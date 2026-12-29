import pf.Config
import pf.Vocabulary

## What the start arguments ask for: a project folder, then a Prefab in it. With
## none, the launcher asks the person.
Start := [].{
	Result : [Launcher, Open({ folder : Str, root : Str }), Refused(Str)]

	## The folder for `Launch.assets`, or "" with no project.
	assets : Vocabulary.Config -> Str
	assets = |config| match config.args {
		[folder, ..] => "${folder}/assets"
		[] => ""
	}

	## Check the arguments against the names that the host found. The Editor's
	## own assets hold no Prefab, so each Prefab is one of the project's.
	read : Vocabulary.Config -> Result
	read = |config| {
		prefabs = config.assets.keep_if(|name| name.starts_with("prefab/"))
		match config.args {
			[] => Launcher
			[folder, ..] if prefabs.is_empty() => Refused("There is no Prefab in ${folder}/assets/prefabs. Check the project folder. A relative path starts at the folder that you run the Editor from.")
			[_folder] => Refused("Name the Prefab to open after the project folder. ${choices(prefabs)}")
			[folder, root] if prefabs.contains(root) => Open({ folder, root })
			[folder, root] => Refused("${folder} has no Prefab named ${root}. ${choices(prefabs)}")
			_ => Refused("The Editor takes two arguments, a project folder and a Prefab, such as: ${example}")
		}
	}
}

example = "examples/village prefab/village"

# A project can hold more Prefabs than the window has lines.
choices : List(Str) -> Str
choices = |prefabs| {
	shown = prefabs.take_first(12)
	rest = prefabs.len() - shown.len()
	more = if (rest == 0) "" else " and ${rest.to_str()} more"
	"The project has ${Str.join_with(shown, ", ")}${more}."
}

village : List(Str) -> Vocabulary.Config
village = |args| { ..Config.empty, args, assets: ["image/editor_icons", "prefab/house_a", "prefab/village"] }

## The first argument is the project folder and the second is the Prefab.
expect {
	config = village(["examples/village", "prefab/village"])
	(Start.assets(config), Start.read(config)) == ("examples/village/assets", Open({ folder: "examples/village", root: "prefab/village" }))
}

## No arguments start the launcher, which loads no project.
expect (Start.assets(village([])), Start.read(village([]))) == ("", Launcher)

## Each mistake gets a message that says what to change.
expect {
	refusal = |config| match Start.read(config) {
		Refused(text) => text
		_ => "opened"
	}
	says = |config, words| words.all(|word| refusal(config).contains(word))
	missing = { ..Config.empty, args: ["examples/nowhere", "prefab/village"], assets: ["image/editor_icons"] }
	actual =
		\\No Prefab argument: ${Str.inspect(says(village(["examples/village"]), ["prefab/house_a, prefab/village"]))}
		\\Three arguments: ${Str.inspect(says(village(["a", "b", "c"]), ["two arguments"]))}
		\\Missing folder: ${Str.inspect(says(missing, ["examples/nowhere/assets/prefabs"]))}
		\\Unknown Prefab: ${Str.inspect(says(village(["examples/village", "prefab/inn"]), ["no Prefab named prefab/inn", "prefab/house_a, prefab/village"]))}
	actual ==
		\\No Prefab argument: True
		\\Three arguments: True
		\\Missing folder: True
		\\Unknown Prefab: True
}
