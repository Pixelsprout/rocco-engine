import editor.Editor
import pf.Config
import pf.Prefab
import pf.Vocabulary exposing [Manifest, PrefabNode]

## The files of the project for the Assets Pane. The names come from the host
## and the users from the Prefabs that are loaded, so the list loads nothing.
ProjectAssets := [].{

	## The assets that the Editor brings and loads for itself. They are no part of
	## the project.
	own : List(Str)
	own = ["image/editor_icons", "shader/EditorOutline"]

	## The names of the project's assets, in the order of the alphabet.
	names : Vocabulary.Config -> List(Str)
	names = |config| config.assets.drop_if(|name| own.contains(name)).map(
		|name| { name, sorted_by: name.with_ascii_lowercased().to_utf8() },
	).sort_with(|a, b| compare(a.sorted_by, b.sorted_by)).map(|{ name, .. }| name)

	## The assets of the project, then each name that a loaded Prefab uses and
	## the project does not have. `manifest` is the one of the open Prefab. It
	## also holds the Prefabs under that one.
	list : List(Str), { manifest : Manifest, open : [NoPrefab, Prefab(Str)] } -> List(Editor.Asset)
	list = |found, { manifest, open }| {
		uses = manifest.join_map(
			|entry| match entry.content {
				Prefab(nodes) => distinct(nodes.join_map(used_by)).map(|name| { name, user: entry.name })
				_ => []
			},
		)
		users_of = |name| uses.keep_if(|use| use.name == name).map(|use| use.user)
		is_known = |name| found.contains(name) or own.contains(name) or name.starts_with("primitive/") or manifest.any(|entry| entry.name == name and entry.id != 0)
		missing = distinct(uses.map(|use| use.name)).drop_if(is_known)
		List.join([
			found.map(|name| { name, state: if (open == Prefab(name)) Open else Present, users: users_of(name) }),
			missing.map(|name| { name, state: Missing, users: users_of(name) }),
		])
	}
}

used_by : PrefabNode -> List(Str)
used_by = |node| {
	properties = node.properties.keep_oks(
		|{ value, .. }| match value {
			Asset(name) => Ok(name)
			_ => Err(NoAsset)
		},
	)
	kind = match node.kind {
		Draw({ mesh, .. }) => [mesh]
		Speaker({ sound, .. }) => [sound]
		Scatter({ scatter, .. }) => [scatter]
		Prefab(name) => [name]
		Group | Light(_) | Collider(_) | Marker => []
	}
	kind.concat(properties)
}

distinct : List(Str) -> List(Str)
distinct = |all| all.fold([], |found, name| if (found.contains(name)) found else found.append(name))

compare : List(U8), List(U8) -> [Before, Same, After]
compare = |left, right| match (left, right) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([a, .. as left_rest], [b, .. as right_rest]) => if (a < b) Before else if (a > b) After else compare(left_rest, right_rest)
}

## The Editor's own icons and shader are not in the list, and the case of a letter does not change the order.
expect ProjectAssets.names({ ..Config.empty, assets: ["shader/EditorOutline", "mesh/barrel", "image/editor_icons", "mesh/Apple", "image/Bark"] }) == ["image/Bark", "mesh/Apple", "mesh/barrel"]

node : [Draw(Str), Prefab(Str), Speaker(Str), Asset(Str)] -> PrefabNode
node = |use| {
	base = { path: [1], name: "", tags: [], properties: [], pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, kind: Group }
	white = { r: 1.0, g: 1.0, b: 1.0 }
	match use {
		Draw(mesh) => { ..base, kind: Draw({ mesh, tint: white, glow: white, casts_shadow: True }) }
		Prefab(name) => { ..base, kind: Prefab(name) }
		Speaker(sound) => { ..base, kind: Speaker({ sound, gain: 1.0, pitch: 1.0, range: 1.0, repeat: Once }) }
		Asset(name) => { ..base, properties: [{ name: "opens", value: Asset(name) }] }
	}
}

entry : Str, [Plain, Nodes(List(PrefabNode))] -> _
entry = |name, content| {
	name,
	id: 7.U32,
	clips: [],
	scatters: [],
	size: { w: 0, h: 0 },
	bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } },
	duration: 0.0,
	content: match content {
		Plain => Plain
		Nodes(nodes) => Prefab(nodes)
	},
}

## Each asset has the loaded Prefabs that use it, and each name without a file is Missing. A primitive needs no file.
expect {
	manifest = [
		entry("prefab/yard", Nodes([node(Draw("mesh/lantern")), node(Prefab("prefab/tree")), node(Draw("mesh/Bark")), node(Draw("mesh/Bark")), node(Draw("primitive/cube"))])),
		entry("prefab/tree", Nodes([node(Draw("mesh/Bark")), node(Speaker("sound/wind")), node(Asset("prefab/inn"))])),
		{ ..entry("mesh/lantern", Plain), id: 0 },
		entry("mesh/Bark", Plain),
	]
	ProjectAssets.list(["mesh/Bark", "prefab/tree", "prefab/yard"], { manifest, open: Prefab("prefab/yard") }) == [
		{ name: "mesh/Bark", state: Present, users: ["prefab/yard", "prefab/tree"] },
		{ name: "prefab/tree", state: Present, users: ["prefab/yard"] },
		{ name: "prefab/yard", state: Open, users: [] },
		{ name: "mesh/lantern", state: Missing, users: ["prefab/yard"] },
		{ name: "sound/wind", state: Missing, users: ["prefab/tree"] },
		{ name: "prefab/inn", state: Missing, users: ["prefab/tree"] },
	]
}
