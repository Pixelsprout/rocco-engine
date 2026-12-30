import pf.Vocabulary exposing [Command, Manifest]

## The Pack of the open Prefab, and one for each time that a new node needs
## assets which that Pack does not have. Each Prefab gets a Pack with a new name,
## because a second Load of one name does nothing while the first Pack is there.
##
## The old Packs stay until the new one is loaded. The two often share assets,
## and an Unload in the step of the Load would drop them and read them again.
Packs :: { count : U64, open : [NoPack, Pack(Str)], wanted : [NoPack, Pack(Str)], old : List(Str), extra : List(Extra), extra_count : U64 }.{
	none : Packs
	none = { count: 0, open: NoPack, wanted: NoPack, old: [], extra: [], extra_count: 0 }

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

	## Asks for assets that the open Prefab does not have. Each one loads once and
	## stays until another Prefab opens.
	need : Packs, List(Str) -> Packs
	need = |packs, names| {
		new = names.fold([], |found, name| if (found.contains(name) or packs.extra.any(|extra| extra.names.contains(name))) found else found.append(name))
		if (new.is_empty()) packs else { ..packs, extra: packs.extra.append({ pack: NoPack, names: new, manifest: [] }) }
	}

	## What a `loaded` of the host means. `Opened` is the Prefab that `open`
	## asked for. `Again` is the open one after its file changed. `Extra` has the
	## assets of a `need`. A Pack that leaves is `Other`.
	loaded : Packs, { pack : Str, manifest : Manifest } -> { packs : Packs, what : [Opened, Again, Extra, Other] }
	loaded = |packs, { pack, manifest }| match packs.wanted {
		Pack(name) if name == pack => {
			old = match packs.open {
				Pack(before) => [before]
				NoPack => []
			}
			extra = packs.extra.keep_oks(
				|each| match each.pack {
					Pack(old_extra) => Ok(old_extra)
					NoPack => Err(NoPack)
				},
			)
			{ packs: { ..packs, open: Pack(pack), wanted: NoPack, old: List.join([packs.old, old, extra]), extra: [] }, what: Opened }
		}
		Pack(_) => { packs, what: Other }
		NoPack if packs.open == Pack(pack) => { packs, what: Again }
		NoPack if packs.extra.any(|extra| extra.pack == Pack(pack)) => {
			extra = packs.extra.map(|each| if (each.pack == Pack(pack)) { ..each, manifest } else each)
			{ packs: { ..packs, extra }, what: Extra }
		}
		NoPack => { packs, what: Other }
	}

	## The Manifest of the open Prefab with the assets of each `need`.
	with_extra : Packs, Manifest -> Manifest
	with_extra = |{ extra, .. }, manifest| extra.fold(
		manifest,
		|all, { manifest: more, .. }| if (more.is_empty()) all else all.drop_if(|entry_of| more.any(|other| other.name == entry_of.name)).concat(more),
	)

	## The Loads and the Unloads that wait for this step, because `loaded` can send
	## no Command.
	step : Packs -> { packs : Packs, commands : List(Command) }
	step = |packs| {
		named = packs.extra.fold(
			{ count: packs.extra_count, extra: [], loads: [] },
			|{ count, extra, loads }, each| if each.pack == NoPack {
				pack = "extra ${(count + 1).to_str()}"
				{ count: count + 1, extra: extra.append({ ..each, pack: Pack(pack) }), loads: loads.append(Load({ pack, assets: each.names })) }
			} else {
				{ count, extra: extra.append(each), loads }
			},
		)
		{ packs: { ..packs, old: [], extra: named.extra, extra_count: named.count }, commands: named.loads.concat(packs.old.map(|name| Unload(name))) }
	}

	is_eq : _
}

# It has no Pack name until its Load goes out.
Extra : { pack : [NoPack, Pack(Str)], names : List(Str), manifest : Manifest }

yard : { packs : Packs, commands : List(Command) }
yard = Packs.none.open("prefab/yard")

in_yard : Packs
in_yard = yard.packs.loaded({ pack: "prefab 1", manifest: [] }).packs

## The old Pack goes only in the step after the new one is loaded, and only once.
expect {
	tree = in_yard.open("prefab/tree")
	loaded = tree.packs.loaded({ pack: "prefab 2", manifest: [] })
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
	opened = second.packs.loaded({ pack: "prefab 3", manifest: [] })
	(second.commands, opened.packs.step().commands) == ([Unload("prefab 2"), Load({ pack: "prefab 3", assets: ["prefab/inn"] })], [Unload("prefab 1")])
}

## A save makes the host load the open Pack again. While another Prefab loads, that news is for nobody.
expect {
	what = |packs, name| packs.loaded({ pack: name, manifest: [] }).what
	(what(in_yard, "prefab 1"), what(in_yard, "editor"), what(in_yard.open("prefab/tree").packs, "prefab 1")) == (Again, Other, Other)
}

entry : Str, U32 -> _
entry = |name, id| { name, id, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }

## An asset that the open Prefab does not have loads once, in a Pack of its own. The Manifest then has it, also after the open Prefab loads again. It goes with the open Prefab.
expect {
	asked = in_yard.need(["mesh/Barrel", "mesh/Crate"]).need(["mesh/Crate"]).step()
	more = asked.packs.need(["mesh/Crate", "mesh/Lid"]).step()
	there = more.packs.loaded({ pack: "extra 1", manifest: [entry("mesh/Barrel", 7), entry("mesh/Crate", 8)] })
	again = there.packs.loaded({ pack: "extra 1", manifest: [entry("mesh/Barrel", 7), entry("mesh/Crate", 9)] })
	names = |packs| packs.with_extra([entry("prefab/yard", 1), entry("mesh/Crate", 8)]).map(|{ name, id, .. }| (name, id))
	next = again.packs.open("prefab/tree").packs.loaded({ pack: "prefab 2", manifest: [] }).packs
	(asked.commands, more.commands, more.packs.step().commands, there.what, names(there.packs), names(again.packs), names(next).len(), next.step().commands) == (
		[Load({ pack: "extra 1", assets: ["mesh/Barrel", "mesh/Crate"] })],
		[Load({ pack: "extra 2", assets: ["mesh/Lid"] })],
		[],
		Extra,
		[("prefab/yard", 1), ("mesh/Barrel", 7), ("mesh/Crate", 8)],
		[("prefab/yard", 1), ("mesh/Barrel", 7), ("mesh/Crate", 9)],
		2,
		[Unload("prefab 1"), Unload("extra 1"), Unload("extra 2")],
	)
}
