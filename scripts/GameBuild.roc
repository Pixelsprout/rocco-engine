import pf.Env
import pf.Path
import Target

## The commands that build a game. scripts/build.roc and the Runner both run
## them, so a game that the Editor plays is the one that build.roc makes.
GameBuild := [].{
	Run : { program : Str, args : List(Str), cwd : Str }

	## One command of a build. The build goes on after any of ok_codes.
	Step : { run : Run, ok_codes : List(I32) }

	## A game folder, and the name of its program without the file ending.
	Game : { dir : Str, name : Str }

	## The commands that build game, in order. Run them from the repository root.
	plan! : Target, Game => Try(List(Step), [Failed(Str)])
	plan! = |target, game| {
		if !(Path.utf8("${game.dir}/main.roc").is_file!() ?? Bool.False) {
			return Err(Failed("${game.dir}/main.roc does not exist."))
		}
		has_shaders = Path.utf8("${game.dir}/shaders.json").is_file!() ?? Bool.False
		root = Env.cwd!() ? |_| Failed("The working directory is unavailable.")
		Ok(steps(target, { game, shaders: if (has_shaders) ShadersFrom(root.display()) else NoShaders }))
	}

	## The last command of a build, which makes the program.
	link : Target, Game -> Run
	link = |target, { dir, name }| {
		program: "roc",
		args: ["build", "--target=${target.roc_target}", "--output=./${name}${target.exe}", "main.roc"],
		cwd: dir,
	}

	## A game program takes the name of the last folder, so
	## tutorial/01-window builds 01-window.bin.
	binary_name : Str -> Str
	binary_name = |folder| folder.split_on("/").last() ?? folder
}

# ShadersFrom holds the repository root. The shader tool is there, and it runs
# in the game's folder.
steps : Target, { game : GameBuild.Game, shaders : [ShadersFrom(Str), NoShaders] } -> List(GameBuild.Step)
steps = |target, { game, shaders }| {
	link = {
		run: GameBuild.link(target, game),
		# roc build exits 2 when it wrote the binary with warnings and no errors.
		# The dbg in examples/entity-game is such a warning, and roc has no flag to hide it.
		ok_codes: [0, 2],
	}
	match shaders {
		ShadersFrom(root) => [{ run: { program: target.python, args: ["${root}/platform/shader-tools/build.py", "--install"], cwd: game.dir }, ok_codes: [0] }, link]
		NoShaders => [link]
	}
}

## A game in a subfolder has the name of its own folder.
expect ["pong", "tutorial/01-window"].map(GameBuild.binary_name) == ["pong", "01-window"]

## The program goes into the game's folder, with the ending of the machine. The
## Linux image mounts the checkout, so the Mac program must survive a Linux build.
expect {
	built = Target.for_machine({ arch: X64, os: Linux }).map_ok(|target| steps(target, { game: { dir: "examples/pong", name: "pong" }, shaders: NoShaders }))
	built == Ok([{ run: { program: "roc", args: ["build", "--target=x64glibc", "--output=./pong_linux.bin", "main.roc"], cwd: "examples/pong" }, ok_codes: [0, 2] }])
}

## A game with shaders builds them first. Only roc can end with a warning.
expect {
	built = Target.for_machine({ arch: X64, os: Windows }).map_ok(|target| steps(target, { game: { dir: "/g/lod", name: "lod" }, shaders: ShadersFrom("/rocco") }))
	built.map_ok(|all| all.map(|step| (step.run.program, step.run.args.first(), step.ok_codes))) == Ok([("python", Ok("/rocco/platform/shader-tools/build.py"), [0]), ("roc", Ok("build"), [0, 2])])
}
