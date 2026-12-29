import pf.Vocabulary exposing [Command]

## The Pack of the open Prefab. Each Prefab gets a Pack with a new name, because
## a second Load of one name does nothing while the first Pack is there.
##
## The old Pack stays until the new one is loaded. The two often share assets,
## and an Unload in the step of the Load would drop them and read them again.
Packs :: { count : U64, open : [NoPack, Pack(Str)], wanted : [NoPack, Pack(Str)], old : List(Str) }.{
	none : Packs
	none = { count: 0, open: NoPack, wanted: NoPack, old: [] }

	## Loads a Prefab. A Prefab that is still loading does not open any more.
	open : Packs, Str -> { packs : Packs, commands : List(Command) }
	open = |packs, prefab| {
		pack = "prefab ${(packs.count + 1).to_str()}"
		cancel = match packs.wanted {
			Pack(name) => [Unload(name)]
			NoPack => []
		}
		{
			packs: { ..packs, count: packs.count + 1, wanted: Pack(pack) },
			commands: cancel.append(Load({ pack, assets: [prefab] })),
		}
	}

	## What a `loaded` of the host means. `Opened` is the Prefab that `open`
	## asked for. `Again` is the open one after its file changed. A Pack that
	## leaves is `Other`.
	loaded : Packs, Str -> { packs : Packs, what : [Opened, Again, Other] }
	loaded = |packs, pack| match packs.wanted {
		Pack(name) if name == pack => {
			old = match packs.open {
				Pack(before) => [before]
				NoPack => []
			}
			{ packs: { ..packs, open: Pack(pack), wanted: NoPack, old: packs.old.concat(old) }, what: Opened }
		}
		Pack(_) => { packs, what: Other }
		NoPack => { packs, what: if (packs.open == Pack(pack)) Again else Other }
	}

	## The Unloads that wait for this step, because `loaded` can send no Command.
	step : Packs -> { packs : Packs, commands : List(Command) }
	step = |packs| { packs: { ..packs, old: [] }, commands: packs.old.map(|name| Unload(name)) }

	is_eq : _
}

yard : { packs : Packs, commands : List(Command) }
yard = Packs.none.open("prefab/yard")

in_yard : Packs
in_yard = yard.packs.loaded("prefab 1").packs

## The old Pack goes only in the step after the new one is loaded, and only once.
expect {
	tree = in_yard.open("prefab/tree")
	loaded = tree.packs.loaded("prefab 2")
	first = loaded.packs.step()
	(yard.commands, tree.commands, tree.packs.step().commands, loaded.what, first.commands, first.packs.step().commands) == (
		[Load({ pack: "prefab 1", assets: ["prefab/yard"] })],
		[Load({ pack: "prefab 2", assets: ["prefab/tree"] })],
		[],
		Opened,
		[Unload("prefab 1")],
		[],
	)
}

## A second choice cancels the Prefab that still loads. The open one stays until then.
expect {
	second = in_yard.open("prefab/tree").packs.open("prefab/inn")
	opened = second.packs.loaded("prefab 3")
	(second.commands, opened.packs.step().commands) == ([Unload("prefab 2"), Load({ pack: "prefab 3", assets: ["prefab/inn"] })], [Unload("prefab 1")])
}

## A save makes the host load the open Pack again. While another Prefab loads, that news is for nobody.
expect {
	what = |packs, name| packs.loaded(name).what
	(what(in_yard, "prefab 1"), what(in_yard, "editor"), what(in_yard.open("prefab/tree").packs, "prefab 1")) == (Again, Other, Other)
}
