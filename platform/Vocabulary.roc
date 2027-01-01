import Shader
import Material

## The types that cross the seam between your game and the engine. Nothing in
## them names a game. Import them with `import pf.Vocabulary`.
Vocabulary := [].{

	## A point or a direction in 3D. `+y` is up.
	Vec3 : { x : F32, y : F32, z : F32 }

	## A rotation as a unit quaternion.
	Quat : { x : F32, y : F32, z : F32, w : F32 }

	## A colour with linear channels. A Light colour and a Draw glow carry
	## intensity and can exceed 1. A Draw tint stays from 0 to 1.
	Rgb : { r : F32, g : F32, b : F32 }

	## A UI colour with linear channels from 0 to 1. Alpha is not premultiplied.
	Rgba : { r : F32, g : F32, b : F32, a : F32 }

	## What the host gives `launch` and then `init`. Both get the same value,
	## except that `assets` in `init` also holds the names from `Launch.assets`,
	## and only `init` gets `saved`, because `launch` names the Store.
	## Tests start from `Config.empty`.
	##
	## - `seed`: the number that starts your game's randomness. The host reads it
	##   from `ROCCO_SEED`. The default is 0.
	## - `assets`: the names of the asset files on disk, with no ids.
	## - `args`: the words after the game's name on the command line, in the
	##   order typed. The host does not parse them.
	## - `system`: whose shortcuts and editing keys the person expects, such as
	##   Cmd+C on `MacOS` and Ctrl+C elsewhere. On the web it is the person's
	##   system, not the server's. `Other` is Linux, and a web page that cannot
	##   tell. Use it for keys only.
	## - `saved`: the values in the Store that `Launch.store` names, sorted by
	##   key. The host logs a value that it cannot read, and leaves it out. The
	##   list is empty with no Store, and in a Headless, Lockstep or Bridge run
	##   that sets no `ROCCO_STORE`.
	## - `started`: when the game started. `unix_seconds` counts the seconds
	##   since 1970 in UTC. `utc_offset_minutes` is what to add for the
	##   person's local time, such as -300 for New York in winter. The value
	##   does not change during the run. Both are 0 in a Headless, Lockstep or
	##   Bridge run that sets no `ROCCO_START_TIME`.
	## - `folder`: the absolute path of the folder that the game started in,
	##   where a relative path in `args` starts. It does not change during the
	##   run. It is empty on the web, when the system does not give it, and in a
	##   Headless, Lockstep or Bridge run that sets no `ROCCO_START_FOLDER`.
	Config : { seed : U64, assets : List(Str), args : List(Str), system : [MacOS, Windows, Other], saved : List({ key : Str, value : Str }), started : { unix_seconds : I64, utc_offset_minutes : I32 }, folder : Str }

	## What your game decides before the window opens. The host reads a Launch
	## once, before `init`, and never again. Start from `Launch.default`.
	##
	## Each note names the later Scene field that may replace the field and the
	## run mode that overrides it. A field with neither changes only on restart.
	##
	## - `window`: the Window. Headless opens no window. It lays out the UI
	##   against `width` and `height` at dpi 1 and ignores the rest of the Window.
	## - `step_hz`: the fixed step rate in Hz. Above zero. `step` gets a `dt` of
	##   one over it.
	## - `shadow_map`: shadow map width and height, from 8 to 16384 texels.
	##   The device must support this array size. Changes require a restart.
	## - `shadow_cascades`: how many shadow maps the Sun casts along the camera's
	##   view, from 1 to 4. 1 casts one map over every Draw. 2 to 4 split the
	##   view up to Scene.shadow.distance (150 by default), so near shadows are sharp and far ones
	##   are coarse. Each cascade is one more `shadow_map` by `shadow_map` map.
	## - `capacity`: the table sizes. No Scene field replaces them.
	## - `assets`: a second assets folder, such as the one of a project that an
	##   Editor opens. A relative path starts at the working directory. `""` is
	##   none. The game's own assets folder wins if both hold a name. A page on
	##   the web holds no second folder.
	## - `store`: the name of the Store that keeps the person's saved values
	##   between runs, such as `"my-game"`. From 1 to 64 lower-case letters,
	##   digits, `-` and `_`. `""` is none, and then `SaveValue` fails. Two
	##   games with one name share one Store.
	Launch : {
		window : Window,
		step_hz : U32,
		shadow_map : U32,
		shadow_cascades : U32,
		capacity : Capacity,
		assets : Str,
		store : Str,
	}

	## The window that a Launch opens. As in Launch, a field with no note about
	## a Scene field or a run mode changes only on restart.
	##
	## - `width`, `height`: the size in logical pixels. Above zero. No Scene
	##   field replaces them.
	## - `title`: the title at start. A later Scene field may replace it.
	## - `fullscreen`: start fullscreen. A later Scene field may replace it.
	## - `high_dpi`: render at the full resolution of the display. UI sizes
	##   stay in logical pixels.
	## - `samples`: the MSAA for the window and the pipelines.
	## - `vsync`: wait for the display each frame. Lockstep turns it off, whatever
	##   this field says.
	Window : {
		width : U32,
		height : U32,
		title : Str,
		fullscreen : Bool,
		high_dpi : Bool,
		samples : Msaa,
		vsync : Bool,
	}

	## The MSAA sample count. `Off` is one sample.
	Msaa : [Off, X2, X4, X8]

	## The sizes of the engine's tables. Past a capacity, a Load gives id 0,
	## the host draws the first entries, or a new Speaker waits for a voice, and
	## the host logs once.
	##
	## - `meshes`: mesh slots. At least 5, for the Fallback mesh and the four
	##   Primitives, and at most 65536.
	## - `skies`: sky slots. At least 2, for the reserved slot and one sky, and
	##   at most 65536.
	## - `images`: Image slots. At least 2, for the reserved slot and one Image,
	##   and at most 65536.
	## - `draws`: mesh part draws per Frame. A Draw uses one for each distinct
	##   material of its mesh, so a primitive uses 1 and a mesh with three
	##   materials uses up to 3. A double-sided Blend material uses 2. Above
	##   zero and at most 273191. The uniform buffer grows with it.
	## - `groups`: the Groups per Scene that the host pairs to interpolate.
	##   Above zero and at most 1048576. Past it, the host pairs the first
	##   Groups.
	## - `ui_quads`: UI and debug text quads per Frame. Above zero and at most 16384, the u16
	##   index bound.
	## - `sounds`: Sound slots. At least 2, for the reserved slot and one Sound,
	##   and at most 65536.
	## - `voices`: the Plays and Speakers that sound at once. Above zero and at
	##   most 65536. When the voices are full, a Play takes the voice of the
	##   oldest Play, and a new Speaker waits silent for a free voice.
	Capacity : {
		meshes : U32,
		skies : U32,
		images : U32,
		draws : U32,
		groups : U32,
		ui_quads : U32,
		sounds : U32,
		voices : U32,
	}

	## The name-to-id list that `loaded` gets for one Pack. It holds every name
	## that the Load asked for. A name that did not load has id 0. Keep the ids
	## you need in your Model.
	##
	## - `name`: an asset name from the Load.
	## - `id`: the mesh, sky, Sound or Image id of the name, or 0.
	## - `duration`: the length of a Sound in seconds at pitch 1. Every other
	##   entry has 0. `Sound.duration` reads it.
	## - `size`: the width and height of an Image in pixels. Every other entry
	##   has 0 by 0. `Image.size` reads it.
	## - `bounds`: the lowest and the highest corner of the box around a mesh, in
	##   the mesh's own space. The box of a skinned mesh is larger than its bind
	##   pose on each side, because a Clip can reach past that. An LOD set has the
	##   box of its nearest mesh. Every other entry, and a mesh that did not load,
	##   has 0 for both corners.
	## - `clips`: the Clips of a skinned mesh, in file order. Every other entry
	##   has an empty list. Each Clip has its `name` in the file, its Clip
	##   `id`, and its `duration`, the time of its last key in seconds. Clip
	##   ids start at 1 and are unique across a Pack. `Mesh.clip` and
	##   `Mesh.clip_duration` in the mesh package read them.
	## - `content`: what the host read from the asset. A Prefab entry has the
	##   Prefab's nodes and a heightfield entry has its grid. A World entry has
	##   the World's nodes and its grid. Every other entry, and an asset that
	##   did not load, has `Plain`.
	##
	## A name such as `chunk/world/-1_3` names a Chunk: the square in column
	## -1 and row 3 of the World `prefab/world`. Its entry has a non-zero id
	## while the World is loaded and the square has content, and the entries
	## after it list the assets of the square's nodes. Its content is
	## `Heightfield` with the square's Heightfield tile, or `Plain` for a
	## square without one. A World whose heightfield cannot be cut into tiles
	## lists the heightfield after its own entry, with the whole grid.
	## One placed Scatter point in metres, with yaw in radians and uniform scale.
	ScatterPoint : { x : F32, y : F32, z : F32, yaw : F32, scale : F32 }

	## Points in one Chunk, grouped by Scatter and mesh asset names.
	ChunkScatter : { scatter : Str, meshes : List({ mesh : Str, points : List(ScatterPoint) }) }

	## Chunk entries include their square’s Scatter points alongside other content.
	## Other entries have an empty scatters list.
	Manifest : List({ scatters : List(ChunkScatter), name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, bounds : { min : Vec3, max : Vec3 }, clips : List({ name : Str, id : U32, duration : F32 }), content : [Plain, Prefab(List(PrefabNode)), World({ nodes : List(PrefabNode), grid : WorldGrid }), Heightfield(Heightfield)] })

	## The squares of a World, as the World's Manifest entry gives them. A
	## square holds the nodes whose origin lies in it. Square (0, 0) spans
	## x and z from 0 to `size` in the World's own space, and indices can be
	## negative.
	##
	## - `size`: the side of a square in metres, from the World's `chunks`
	##   field.
	## - `squares`: each square with content, by row and then column. A square
	##   with nodes or a Heightfield tile has content. `tile` marks a square
	##   whose Chunk entry gives a Heightfield tile.
	WorldGrid : { size : F32, squares : List({ column : I32, row : I32, tile : [Tile, NoTile] }) }

	## One node of a Prefab, as `loaded` gets it in the Prefab's Manifest
	## entry. The list is depth-first pre-order.
	##
	## - `path`: the local ids from the Prefab root to the node. The last id is
	##   the node's own. A root node has one id. The parent is the node whose
	##   path is one shorter and a prefix.
	## - `name`, `tags`, `properties`: what the author gave the node.
	## - `pos`, `rot`, `scale`: the Pose, local to the parent node. Only Draw,
	##   Group and Prefab nodes use `scale`. Other nodes carry 1 on each axis.
	## - `kind`: what the node is. A nested Prefab stays unexpanded here. Its
	##   own Manifest entry holds its nodes.
	PrefabNode : { path : List(U64), name : Str, tags : List(Str), properties : List({ name : Str, value : Property }), pos : Vec3, rot : Quat, scale : Vec3, kind : PrefabKind }

	## A typed value on a Prefab node. `Asset` holds an asset name.
	Property : [Bool(Bool), I64(I64), F32(F32), Str(Str), Vec3(Vec3), Rgba(Rgba), Asset(Str)]

	## What a Prefab node is. `Draw.mesh`, `Speaker.sound` and `Prefab` hold
	## asset names. The same Manifest lists them with their ids.
	##
	## - `Group`: composes the Poses of its children and draws nothing.
	## - `Draw`: a mesh with a tint, a glow and a shadow switch.
	## - `Light`: a Light. A Point Light's `range` does not scale.
	## - `Collider`: a shape. A Sphere radius takes the largest scale factor.
	## - `Speaker`: a sound at the node.
	## - `Prefab`: another Prefab, placed at the node.
	## - `Marker`: a named Pose with tags and properties. It draws nothing.
	PrefabKind : [Scatter({ scatter : Str, tint : Rgb, glow : Rgb, casts_shadow : Bool }), Group, Draw({ mesh : Str, tint : Rgb, glow : Rgb, casts_shadow : Bool }), Light(Light), Collider([Box(Vec3), Sphere(F32), Capsule({ radius : F32, half_height : F32 })]), Speaker({ sound : Str, gain : F32, pitch : F32, range : F32, repeat : [Loop, Once] }), Prefab(Str), Marker]

	## A grid of heights from a heightfield asset.
	##
	## - `columns`, `rows`: the grid size. Rows run along +z.
	## - `cell`: the distance between two neighbour samples.
	## - `scale`, `origin`: a sample's height is `origin.y + value * scale`.
	## - `values`: `columns * rows` samples, row by row, the first row first.
	Heightfield : { columns : U64, rows : U64, cell : F32, scale : F32, origin : Vec3, values : List(U16) }

	## An Image from a Pack and the part of it to show. UI Panels show it, and
	## 2D sprites will take the same value. Start from `Image.default`.
	##
	## - `id`: an Image id from a Manifest, such as the id of `image/coin`. An
	##   id of 0, or an id whose Image is not loaded, draws a magenta and black
	##   checker, and the host logs each such id once.
	## - `region`: `Whole` shows the whole Image. `Px` shows a rectangle of it
	##   in source pixels, from its top-left corner. A sprite sheet gives each
	##   frame its own `Px`, and a flipbook changes the `Px` over time. The host
	##   cuts a `Px` to the Image's edges, and draws nothing for an empty one.
	## - `tint`: multiplies each pixel. White shows the Image unchanged.
	## - `filter`: `Linear` blends nearby pixels when the Image scales.
	##   `Nearest` keeps hard pixel edges, for pixel art.
	Image : { id : U32, region : [Whole, Px({ x : U32, y : U32, w : U32, h : U32 })], tint : Rgba, filter : [Linear, Nearest] }

	## What the host gives `step` each fixed step. Tests start from `Input.empty`.
	##
	## - `held`: the key codes that are down at this step.
	## - `pressed`: the key codes that went down since the previous step.
	## - `mouse`: the mouse movement since the previous step.
	## - `gamepads`: one Gamepad for each connected pad, at most 4. With no pad
	##   the list is empty.
	## - `window`: the window size in logical pixels, read once per frame, so
	##   it follows a resize. Headless gives the Launch width and height.
	## - `pointer`: the pointer in logical window pixels, with the origin at the
	##   top left. `inside` is false when the pointer is outside the window, or
	##   while `Scene.cursor` is `Locked`. Then the position keeps its last
	##   value. `held`, `pressed` and `released` hold button codes, with the
	##   rules of the keys. Use `MouseButton` to name them. `wheel` is the
	##   scroll since the previous step, in the units that the OS gives. Your
	##   game scales it. `mouse` stays for mouse look.
	## - `saves`: the result of each `SavePrefab` that the previous step sent,
	##   in the order sent.
	## - `text`: the characters typed since the previous step, in order. The
	##   system applies the keyboard layout, Shift, dead keys and its own key
	##   repeat. It holds no control characters, such as Enter or Backspace,
	##   and no shortcuts with Cmd or Ctrl. Read those from `pressed`.
	## - `pastes`: one entry for each paste since the previous step, in order.
	##   A paste comes only when the person pastes, with Cmd+V or Ctrl+V. The
	##   game cannot read the clipboard at any other time. `TooLarge` is text
	##   of more than 65,536 bytes of UTF-8, which the host does not cut.
	## - `copies`: the result of each `Copy` that the previous step sent, in the
	##   order sent.
	## - `values`: the result of each `SaveValue` and `RemoveValue` that the
	##   previous step sent, in the order sent.
	## - `restarts`: why each `Restart` that the previous step sent did not
	##   start. A `Restart` that works ends the run, so it gives no entry.
	## - `folders`: the answer to each `CheckFolder` that ended since the
	##   previous step. `path` is the path that the game sent.
	## - `projects`: the result of each `MakeProject` that the previous step
	##   sent, in the order sent. `folder` is the path that the game sent.
	## - `choices`: the answer to each `ChooseFolder` that ended since the
	##   previous step.
	## - `close_asked`: true if the person tried to close the window since the
	##   previous step and `Scene.holds_close` kept it open. Return `Quit` to
	##   close it. A web page never gets this.
	## - `links`: what happened to the Link since the previous step, in order.
	##   The messages that came before a `Closed` arrive in the same step as it
	##   or earlier.
	##
	## The key codes are sokol's. Use `Key` to name them.
	Input : { saves : List({ prefab : Str, result : [Saved, Failed(SaveError)] }), text : Str, pastes : List([Pasted(Str), TooLarge]), copies : List(CopyResult), values : List({ key : Str, result : [Saved, Removed, Failed(ValueError)] }), restarts : List(RestartError), folders : List({ path : Str, result : FolderCheck }), projects : List({ folder : Str, result : [Made, Failed(ProjectError)] }), choices : List(FolderChoice), close_asked : Bool, links : List(LinkEvent), held : List(U16), pressed : List(U16), mouse : { dx : F32, dy : F32 }, gamepads : List(Gamepad), window : { width : F32, height : F32 }, pointer : { x : F32, y : F32, inside : Bool, held : List(U8), pressed : List(U8), released : List(U8), wheel : { dx : F32, dy : F32 } } }

	## What the host did with a `Copy`. The clipboard changes only on `Copied`.
	##
	## - `Copied`: the system clipboard holds the text.
	## - `Refused`: the system did not take the text. A web page can copy only
	##   soon after the person presses a key or clicks. A Headless run and
	##   `init` have no clipboard. Text with a zero byte is refused too.
	## - `TooLarge`: the text has more than 65,536 bytes of UTF-8.
	CopyResult : [Copied, Refused, TooLarge]

	## Why a `SavePrefab` did not save. The Prefab file did not change, and
	## `loaded` does not follow. A `Str` says what went wrong.
	##
	## - `BadPrefab`: the file on disk cannot be read as a Prefab, or an added
	##   node names an asset of the wrong kind.
	## - `ContainsItself`: the added node `id` places `prefab`, which is the
	##   saved Prefab or contains it, also through another Prefab.
	## - `DuplicateId`: an added node has the id of a node that is there.
	## - `IntoItself`: the Group `id` cannot move to `parent`, because that is
	##   the Group or a node in it.
	## - `NotGroup`: the node `id` cannot go under `parent`, which is no Group.
	## - `NotFinite`: the node with this id has a NaN or an infinite number.
	## - `NotLoaded`: no loaded Pack holds a Prefab of that name.
	## - `NotSupported`: a web page cannot save, and the host does not save a
	##   World.
	## - `UnknownNode`: the Prefab has no node with this id.
	## - `UnknownParent`: the node `id` cannot go under `parent`, because the
	##   Prefab has no such node.
	## - `WriteFailed`: the host could not write the file.
	SaveError : [BadPrefab(Str), ContainsItself({ id : U64, prefab : Str }), DuplicateId(U64), IntoItself({ id : U64, parent : U64 }), NotGroup({ id : U64, parent : U64 }), NotFinite(U64), NotLoaded, NotSupported(Str), UnknownNode(U64), UnknownParent({ id : U64, parent : U64 }), WriteFailed(Str)]

	## One edit of a Prefab file, for `SavePrefab`. Each `id` is a local id, the
	## last id of a Path. A Pose is local to the parent.
	##
	## - `SetFields`: change a node of any kind. `Set` gives a field its value,
	##   and `Keep` leaves what the file holds. A kind that uses no `scale` gets
	##   none. `fields` and `properties` have only what changes, and the file
	##   keeps the others. A field that the kind does not have changes nothing,
	##   and so does a property with a name or a type that the node does not have.
	## - `AddNode`: add `node` with a new id. It has no children. To add a Group
	##   with children, add the Group first and then each child under it.
	## - `DeleteNode`: delete the node with this id and all its children. If the
	##   file has no such node, nothing happens.
	## - `MoveNode`: move a node with its children to another parent, or to
	##   another place in the same parent. Its Pose keeps its numbers, so send a
	##   `SetFields` too if the node must stay where it is in the Prefab.
	PrefabEdit : [
		AddNode({ node : NewNode, parent : PrefabParent, place : PrefabPlace }),
		DeleteNode(U64),
		MoveNode({ id : U64, parent : PrefabParent, place : PrefabPlace }),
		SetFields({ id : U64, name : [Keep, Set(Str)], pos : [Keep, Set(Vec3)], rot : [Keep, Set(Quat)], scale : [Keep, Set(Vec3)], fields : List(PrefabField), properties : List({ name : Str, value : Property }) }),
	]

	## One field of a `PrefabKind`, with its new value. Two kinds can share a
	## field.
	##
	## - `CastsShadow`, `Tint`: of a `Draw` and of a `Scatter`.
	## - `Color`: of each `Light`.
	## - `Range`: of a `Point` Light and of a `Speaker`.
	## - `HalfSize`: of a `Box`, from its middle to each side.
	## - `Radius`: of a `Sphere` and of a `Capsule`. `HalfHeight`: of a `Capsule`.
	## - `Gain`, `Sound`: of a `Speaker`.
	PrefabField : [CastsShadow(Bool), Color(Rgb), Gain(F32), HalfHeight(F32), HalfSize(Vec3), Radius(F32), Range(F32), Sound(Str), Tint(Rgb)]

	## A node to add to a Prefab file: a `PrefabNode` with its own `id` in the
	## place of its Path. A Point Light sits at its node, so the file does not
	## keep the light's own `pos`.
	NewNode : { id : U64, name : Str, tags : List(Str), properties : List({ name : Str, value : Property }), pos : Vec3, rot : Quat, scale : Vec3, kind : PrefabKind }

	## Where a node goes: the top level of the Prefab, or under the Group with
	## this id.
	PrefabParent : [TopLevel, Under(U64)]

	## The place of a node among the children of its parent. If the parent has
	## no child with the id of `After`, the node becomes the last child.
	PrefabPlace : [First, Last, After(U64)]

	## Why a `SaveValue` or a `RemoveValue` failed. The Store keeps the old value.
	##
	## - `BadKey`: the key is empty or has more than 64 bytes of UTF-8.
	## - `NoStore`: the Launch names no Store.
	## - `TooLarge`: the value has more than 1,048,576 bytes of UTF-8. The host
	##   does not cut it.
	## - `WriteFailed`: the system did not take the change. The `Str` says why.
	ValueError : [BadKey, NoStore, TooLarge, WriteFailed(Str)]

	## Why a `Restart` did not start the program again. The run goes on.
	##
	## - `BadArgs`: an Arg holds a zero byte, or the Args have more than 8,192
	##   bytes of UTF-8 together, with one more counted for each Arg.
	## - `NotSupported`: a web page cannot start itself again.
	## - `StartFailed`: the host did not find the program's own file. The `Str`
	##   says why.
	RestartError : [BadArgs, NotSupported, StartFailed(Str)]

	## What a `CheckFolder` found.
	##
	## - `Missing`: the path does not exist, or it is not a folder.
	## - `Found`: `real` is the real path of the folder: it has no link and no
	##   `..` in it, and the letter case of the disk. So two paths of one folder
	##   give the same `real`. `holds` says what is in the folder:
	##   - `Nothing`: it is empty.
	##   - `Assets`: a folder with the name `assets`.
	##   - `Files`: something, also a hidden file, but no `assets` folder.
	## - `Failed(BadPath)`: the path is not absolute, or it holds a zero byte.
	## - `Failed(NotSupported)`: a web page cannot look at a folder.
	## - `Failed(Unreadable)`: the system did not let the host look. The `Str`
	##   says why.
	FolderCheck : [Missing, Found({ real : Str, holds : [Nothing, Assets, Files] }), Failed([BadPath, NotSupported, Unreadable(Str)])]

	## What came of a `ChooseFolder`.
	##
	## - `Chosen`: the absolute path of the folder that the person chose.
	## - `Cancelled`: the person closed the dialog without a choice.
	## - `Failed(AlreadyOpen)`: an earlier `ChooseFolder` still waits for its
	##   answer. The host drops this one, and the first dialog stays open.
	## - `Failed(BadStart)`: `start` is not empty and not an absolute path, or it
	##   holds a zero byte.
	## - `Failed(BadTitle)`: `title` has more than 256 bytes of UTF-8 or holds a
	##   control character.
	## - `Failed(NotAvailable)`: this run or this system has no folder dialog.
	##   The `Str` says why. Let the person type a path instead.
	## - `Failed(NotUtf8)`: the person chose a folder whose path is not UTF-8,
	##   so a `Str` cannot hold it.
	FolderChoice : [Chosen(Str), Cancelled, Failed([AlreadyOpen, BadStart, BadTitle, NotAvailable(Str), NotUtf8])]

	## What happened to the Link that `OpenLink` asked for.
	##
	## - `Opened`: the Runner took the connection. Its answer to the host is the
	##   first message on the port.
	## - `Closed`: an open Link ended, such as when the Runner stopped. Messages
	##   that the host had not sent yet are in a `Lost` before it. Send `OpenLink`
	##   to try again.
	## - `Failed`: no Link opened, for the reason in `LinkError`.
	## - `Lost`: how many messages the host dropped since the last `Lost`.
	##   `OpenLink` has the limits.
	LinkEvent : [Opened, Closed, Failed(LinkError), Lost({ sent : U64, received : U64 })]

	## Why an `OpenLink` opened nothing.
	##
	## - `AlreadyOpen`: this run has a Link, or it still opens one. That Link and
	##   its port stay as they are.
	## - `NoRunner`: no Runner started this app. A shipped game always gets this.
	## - `NotSupported`: a web page has no Link.
	## - `NotReached`: the host got no answer from the Runner. The `Str` says why.
	## - `Refused`: the Runner answered and did not take the connection. The `Str`
	##   is its reason.
	LinkError : [AlreadyOpen, NoRunner, NotSupported, NotReached(Str), Refused(Str)]

	## Why a `MakeProject` made nothing. A folder that was there is as it was.
	##
	## - `BadFolder`: the folder is not an absolute path, or its last part
	##   cannot name a folder on macOS, Linux and Windows. Such a part starts
	##   with a `.` or a space, ends with one, holds a control character or one
	##   of `<>:"/\|?*`, or is a Windows device name such as `con`.
	## - `BadName`: the name is blank, has more than 64 bytes of UTF-8, or holds
	##   a control character, `"`, `\` or `$`.
	## - `NoEngine`: the path of a `Local` engine is not absolute, or it holds no
	##   `platform/main.roc`.
	## - `NoParent`: the folder that must hold the new folder does not exist.
	## - `NoPath`: a Roc header needs a relative path to a `Local` engine, and
	##   there is none. The engine is on another Windows drive, or its path
	##   holds `"`, `\` or `$`.
	## - `NoTemplate`: the app has no `assets/template/main.roc`.
	## - `NotEmpty`: the folder holds something, or its path is a file or a link.
	## - `NotSupported`: a web page cannot make a folder.
	## - `WriteFailed`: the system did not take a file. `why` is its reason.
	##   `left` is `Nothing`, or the path of the `Part` that the host could not
	##   remove.
	ProjectError : [BadFolder, BadName, NoEngine, NoParent, NoPath, NoTemplate, NotEmpty, NotSupported, WriteFailed({ why : Str, left : [Nothing, Part(Str)] })]

	## One connected gamepad at one step. Use `GamepadButton` to name the buttons.
	##
	## - `slot`: from 0 to 3. A pad keeps its slot while it stays connected. A
	##   new pad takes the lowest free slot.
	## - `held`: the button codes that are down at this step. A button that is
	##   down when its pad connects is held, not pressed.
	## - `pressed`: the button codes that went down since the previous step.
	## - `left_stick`, `right_stick`: inside the unit disc. `+x` is right and
	##   `+y` is up. The host applies a dead zone, so a stick at rest is 0.
	## - `left_trigger`, `right_trigger`: from 0.0, at rest, to 1.0, pulled all
	##   the way. The host applies a small dead zone.
	Gamepad : {
		slot : U8,
		held : List(U8),
		pressed : List(U8),
		left_stick : { x : F32, y : F32 },
		right_stick : { x : F32, y : F32 },
		left_trigger : F32,
		right_trigger : F32,
	}

	## Where the eye is, the point it looks at, the up direction and the
	## vertical field of view in radians. The host interpolates it.
	Camera : { eye : Vec3, target : Vec3, up : Vec3, fov_y : F32 }

	## One thing to draw in a Scene. Start from `Draw.default`.
	##
	## - `id`: the draw id. The host pairs a Draw with the Draw of the same id
	##   in the previous Scene and interpolates between them. It is optional:
	##   id 0 means no id. The host pairs a Draw with id 0 by its place among
	##   the Draws with id 0 in the same Group, so a new one ahead of it shifts
	##   it. Give an id to anything that comes, goes or moves between lists. An
	##   Attach cannot name id 0. Only the nodes of a placed Prefab set bit 63.
	## - `mesh`: a mesh id from a Manifest. An id that the engine does not know
	##   draws the Fallback mesh.
	## - `pos`: the position in the space of the Draw's Group, or in the world
	##   for a Draw with no Group.
	## - `scale`: acts along the axes of `scale_rot`. Then `rot` turns the result.
	##   A Group's rot turns it after that. A Group has no scale.
	## - `rot`, `scale_rot`: unit quaternions.
	## - `tint`: the host multiplies the mesh colour by it.
	## - `glow`: the light that the surface gives off. The host adds it to the
	##   mesh's glTF emissive, after the lights and before the tone map, so it
	##   shows in the dark. A channel can exceed 1, and a negative channel
	##   counts as 0. A glow lights no other surface: put a Point Light
	##   beside the Draw for that. The fallback mesh ignores it.
	## - `pose`: the Clips that pose a skinned mesh. A mesh with no Skin
	##   ignores it.
	## - `ground`: Grounding for a skinned mesh. `feet` names foot Joints, as
	##   an Attach names its Joint. After the Clip mix, if a named foot is
	##   below its height in the bind pose, the host lifts the whole Draw by the
	##   depth of the lowest foot. It never lowers the Draw. The lift is in
	##   model units, before `scale`, and Attach children and shadows follow
	##   it. An empty list, the default, turns Grounding off. An unknown name
	##   logs once per Draw and Joint and is skipped.
	## - `casts_shadow`: whether this Draw adds a shadow to the Sun's map. It is
	##   `Bool.True` by default. `Bool.False` removes it from shadow fitting and
	##   shadow submissions, but keeps it in colour and selection rendering.
	## - `material`: partial changes for every Mesh part. Start from `Material.default`.
	## - `materials`: generated named Surface assignments. These replace the whole-Draw Surface for that slot.
	## - `slot_materials`: partial changes for named slots. An `Imported` Surface inherits the whole-Draw Surface.
	##   Two named Surface assignments for one slot are invalid. Duplicate slot entries are invalid.
	## - `shader_values`: generated Draw-scope values. Scene-scope values belong in `Scene.shader_values`.
	##   Invalid assignments omit affected parts from every related pass and write a development log.
	Draw : { id : U64, mesh : U32, pos : Vec3, scale : Vec3, rot : Quat, scale_rot : Quat, tint : Rgb, glow : Rgb, pose : Pose, ground : { feet : List(Str) }, casts_shadow : Bool, material : Material.Override, materials : List(Shader.SlotAssignment), slot_materials : List(Material.SlotOverride), shader_values : List(Shader.Values) }

	## Static points from a Scatter asset. Pose and colours rebuild its persistent buffer.
	Scatter : { id : U64, scatter : U32, pos : Vec3, rot : Quat, tint : Rgb, glow : Rgb, casts_shadow : Bool, material : Material.Override, shader_values : List(Shader.Values) }

	## The Clips that pose a skinned mesh in one Draw. Your Model owns every
	## value. The host samples both Clips and mixes them by `fade`. Start from
	## `Pose.still`.
	##
	## - `clip`: a Clip id from the Manifest entry of the Draw's mesh. 0 is no
	##   Clip, and the mesh draws in its bind pose. A Clip of another mesh also
	##   draws the bind pose, and the host logs once.
	## - `time`: the time in `clip`, in seconds. The host does not wrap it. Use
	##   `Pose.loop` to repeat a Clip.
	## - `fade_clip`, `fade_time`: a second Clip and its time, with the same
	##   rules.
	## - `fade`: the weight of `fade_clip`, from 0 to 1. At 0 the host draws
	##   only `clip`.
	Pose : { clip : U32, time : F32, fade_clip : U32, fade_time : F32, fade : F32 }

	## A shape that Queries can test. Build one with `Collider.box`,
	## `Collider.sphere` or `Collider.capsule`.
	##
	## - `id`: the draw id of the Collider. A Query skips the Collider whose id
	##   is the Query's owner. A Collider with id 0 collides, and Contacts and
	##   hits report it as id 0. As with every id, only the first Collider with
	##   id 0 collides.
	## - `pos`, `rot`: the Pose in the space of the Collider's Group. `rot` turns
	##   the shape and is a unit quaternion. The host composes the world Pose
	##   from the current Scene before it answers the Queries.
	## - `shape`: a `Box` carries its half extents. A `Capsule` is a radius
	##   around a segment of `half_height` along its own `y`, which `rot` turns.
	##   The host does not test a `Capsule` yet.
	Collider : { id : U64, pos : Vec3, rot : Quat, shape : [Box(Vec3), Sphere(F32), Capsule({ radius : F32, half_height : F32 })] }

	## Two Colliders that overlap, from a `ContactsOf` Query. `normal` and `depth`
	## separate them.
	Contact : { a : U64, b : U64, normal : Vec3, depth : F32 }

	## The nearest Collider that a `Raycast` hit, or the nearest Draw that a
	## `DrawRay` hit, with the owner and slot of its Query. `id` is the draw id. A
	## Draw of a placed Prefab has the id that `Prefab.node_id` gives.
	RayHit : { owner : U64, slot : U32, id : U64, point : Vec3, normal : Vec3, distance : F32 }

	## One Collider that an `Overlap` touched, with the owner and slot of its Query.
	OverlapHit : { owner : U64, slot : U32, id : U64 }

	## What the host gives `step` for the Queries of the previous Scene. Each
	## kind of Query has one flat list. A miss has no row. The first step gets
	## `QueryResults.empty`. Read it with the functions in `QueryResults`.
	##
	## `ports` holds the messages a Driver or an extension sent to each port that
	## the previous Scene Listened on, in arrival order. Read them with
	## `Port.messages`. `port_bytes` holds the byte messages of a Link in the same
	## way. Read them with `Port.byte_messages`. The two lists do not say if a text came
	## before or after a byte message, so a byte message must say what it is.
	##
	## `ui.over` lists the tagged Panels under the pointer, innermost first, from
	## the layout that the window last showed. A floating Panel that blocks the
	## pointer hides the Panels under it. `ui.corner` is the top-left corner of
	## the first Panel of `ui.over`, in logical window pixels, and (0, 0) while
	## `ui.over` is empty. Take it from `Input.pointer` to get the place in that
	## Panel. `ui.scroll` lists each tagged `Scroll`
	## Panel with its `view` size and its `content` size in logical pixels. All
	## arrive every step, with no Query, one step after the Scene that drew
	## them.
	##
	## `ui.drawn` lists the id of each `SmallScene` whose picture shows what the
	## previous Scene asked for. It is empty in a step that runs before the host
	## has drawn that Scene.
	QueryResults : { contacts : List(Contact), rays : List(RayHit), overlaps : List(OverlapHit), draw_rays : List(RayHit), ports : List({ port : Str, msg : Str }), port_bytes : List({ port : Str, bytes : List(U8) }), ui : { over : List(U64), corner : { x : F32, y : F32 }, scroll : List({ id : U64, view : { width : F32, height : F32 }, content : { width : F32, height : F32 } }), drawn : List(U64) } }

	## A value in `Scene.queries` that asks the engine about the Colliders or the
	## Draws. The host runs it against that Scene and gives the QueryResults to the next
	## `step`. Build one with the functions in `Query`.
	##
	## The host skips the owner's own Collider. Two Queries of one kind with the
	## same owner and slot: the host keeps the first. An `Overlap` box carries
	## its half extents and does not turn.
	##
	## `DrawRay` tests the triangles of the Draws, so it needs no Collider. It
	## skips the Draw whose id is the owner and each Draw in `exclude`. It hits
	## what the Scene shows: a skinned mesh in its pose, and no back face that the
	## host does not draw. It ignores textures, so it hits the clear part of a
	## leaf card. It passes through a Scatter and the far ground of a World. The
	## host reads the triangles of a mesh again from its file for the first
	## `DrawRay` that reaches it, and keeps them until the mesh unloads.
	##
	## `Listen` asks for the messages sent to a port since the last step. A game
	## that wants a port's messages sends it every step. Build one with
	## `Port.listen`.
	Query : [ContactsOf(U64), Raycast({ owner : U64, slot : U32, origin : Vec3, dir : Vec3, max_distance : F32, exclude : List(U64) }), Overlap({ owner : U64, slot : U32, shape : [Box(Vec3), Sphere(F32)], pos : Vec3, exclude : List(U64) }), DrawRay({ owner : U64, slot : U32, origin : Vec3, dir : Vec3, max_distance : F32, exclude : List(U64) }), Listen(Str)]

	## One light in the Scene. Build one with the functions in `Light`.
	##
	## - `Ambient`: light from all directions. A Group does not change it.
	## - `Directional`: `dir` is the direction the light travels. A Group turns
	##   it. The first Directional that sets `shadow` is the Sun, the only Light
	##   that casts a shadow.
	## - `Point`: falls off to zero at `range`. A Group moves and turns `pos`.
	##
	## A colour carries its intensity and can exceed 1. The host uses the first
	## Ambient. The host accepts four Directionals, including the Sun, and
	## 1024 Points in Scene order. The Sun always keeps the first Directional
	## slot. Each camera cluster keeps its nearest 64 Points when full.
	## The host logs each limit once. A Scene with no Light draws black.
	Light : [Ambient(Rgb), Directional({ dir : Vec3, color : Rgb, shadow : Bool }), Point({ pos : Vec3, color : Rgb, range : F32 })]

	## How a Panel sizes along one axis, in logical pixels. The names and the
	## defaults are Clay's.
	##
	## - `Fit`: fits its children, between `min` and `max`.
	## - `Grow`: fills the free space, between `min` and `max`.
	## - `Fixed`: the given size.
	## - `Percent`: a fraction of the parent, from 0 to 1.
	##
	## A `max` of 0 means no limit.
	Sizing : [Fit({ min : F32, max : F32 }), Grow({ min : F32, max : F32 }), Fixed(F32), Percent(F32)]

	## Where a Panel puts its children along one axis.
	Align : [Start, Center, End]

	## A point of a Panel, of its parent or of the window.
	AttachPoint : [LeftTop, LeftCenter, LeftBottom, CenterTop, CenterCenter, CenterBottom, RightTop, RightCenter, RightBottom]

	## The rectangle that a `Panel` Element draws. The names and the defaults
	## are Clay's. Sizes are in logical pixels.
	##
	## - `id`: tags the Panel for the hit test and for `QueryResults.ui`. 0 is not
	##   tagged. Give each tagged Panel its own id. For a repeated id the host
	##   logs once and uses the first Panel.
	## - `direction`: lays out the children in a `Row` or a `Col`.
	## - `radius`: the corner radius.
	## - `border`: a line inside the Panel's edges that follows `radius`. The host
	##   rounds `width` to whole pixels, after the DPI scale. It draws over the
	##   background, the Image and the children, and takes no room in the
	##   layout, so give the Panel a `pad` of at least the width. A `width` of 0
	##   draws none.
	## - `overflow`: `Visible` draws the children past the edges. `Clip` cuts
	##   them at the Panel edges. `Scroll` cuts them and moves them by the
	##   offset, so a negative `y` shows later content. A `Scroll` Panel needs a
	##   non-zero `id`.
	## - `floating`: a `Float` Panel puts its `attach` point on the `on` point of
	##   the window (`to: Window`) or of its parent Panel (`to: Parent`), moves by
	##   `offset`, and ignores its parent's layout. A root Panel with
	##   `to: Parent` floats on the window. A floating Panel blocks the pointer
	##   when it, or any Panel inside it, has a non-zero `id`. A floating Panel with
	##   no tagged Panel inside it lets the pointer through.
	## - `image`: `Show` draws an Image over the background and under the
	##   children, cut by `radius`. `Stretch` fills the Panel. `Fit` keeps the
	##   region's shape and centres it in the Panel. The Image does not size
	##   the Panel. `SmallScene` shows the picture of the `SmallScene` with that
	##   id, in the same place and cut the same way. `NoImage` draws none.
	PanelConfig : { id : U64, width : Sizing, height : Sizing, pad : { left : F32, right : F32, top : F32, bottom : F32 }, gap : F32, direction : [Row, Col], child_align : { x : Align, y : Align }, background : Rgba, radius : F32, border : { width : F32, color : Rgba }, overflow : [Visible, Clip, Scroll({ x : F32, y : F32 })], floating : [NoFloat, Float({ to : [Window, Parent], attach : AttachPoint, on : AttachPoint, offset : { x : F32, y : F32 } })], image : [NoImage, Show(Image, [Stretch, Fit]), SmallScene(U64)] }

	## One string in one of the engine's fonts, at a size in logical pixels and a
	## colour. The names and the defaults are Clay's. The layout measures it. With `wrap` set to `Words`, the layout
	## breaks lines between words. With `None`, it does not break lines.
	##
	## `size` is the height of a line in every font. The default `font` is
	## `AtkinsonHyperlegible`. In `JetBrainsMono` every character has the same
	## width. `SpaceGrotesk` is a medium weight for the UI of a tool.
	Text : { str : Str, size : F32, color : Rgba, wrap : [Words, None], font : [AtkinsonHyperlegible, JetBrainsMono, SpaceGrotesk] }

	## One part of the UI tree. Write the tags directly.
	##
	## - `Panel`: a rectangle and its children, laid out in list order inside it.
	## - `Text`: one string, a leaf.
	##
	## An Element keeps its identity by its place in the tree. The type is
	## nominal, because only a nominal recursive union crosses the seam.
	Element := [Panel(PanelConfig, List(Element)), Text(Text)].{

		## Two Elements are equal when their tags, configs, Texts and children
		## are equal. A nominal type gets no `==` of its own.
		is_eq : Element, Element -> Bool
		is_eq = |a, b|
			match (a, b) {
				(Panel(config_a, children_a), Panel(config_b, children_b)) => config_a == config_b and children_a == children_b
				(Text(text_a), Text(text_b)) => text_a == text_b
				_ => Bool.False
			}
	}

	## One part of the 3D tree. Write the tags directly.
	##
	## - `Group`: a Group id, a Pose and the children. The children's Poses are
	##   local to the Group. The host pairs a Group with the first Group of the
	##   same id in the previous Scene. Group ids and draw ids are apart. The
	##   id is optional: id 0 means no id. The host pairs a Group with id 0 by
	##   its place among the Groups with id 0 in the same parent. If that
	##   parent has id 0 too, its own place counts, up to the nearest Group
	##   with an id. Only the nodes of a placed Prefab set bit 63.
	##   `selected` includes all descendant Draws in one coverage and nearest-depth union.
	##   The current Scene supplies selection membership without interpolation.
	## - `Attach`: a draw id, a joint name and the children. The children's
	##   Poses are local to that Joint of the Draw's Skin. They take the
	##   Joint's position and rot, never its scale. The parent of the Attach
	##   does not move it. The joint is the node name in the .glb. If the Draw,
	##   its Skin or the Joint is missing, the host logs once and omits the
	##   children. It does the same for draw id 0.
	## - `Draw`, `Light`, `Collider`, `Speaker`, `Emitter`: the leaves.
	## - `Prefab`: places a Prefab. `id` is the placement id. `prefab` is the
	##   Prefab's id from a Manifest, as a Draw's `mesh` is a mesh id. `pos`,
	##   `rot` and `scale` place the Prefab's root. Each Change alters one node
	##   for this step: `Replace(path, node)` sends `node` in its place, and
	##   `Hide(path)` leaves it out. A path holds local ids and starts below the
	##   placed Prefab. It may continue into nested Prefabs. A replacement's
	##   Pose is in the placed Prefab's space. A replacement Draw, Collider or
	##   Speaker with id 0 takes the replaced node's id. The host expands the
	##   Prefab into a Group with the id `Prefab.node_id(id, [])`.
	##
	## The host interpolates a Node's local Pose and then composes it, if its
	## parent Group id is the same in both Scenes. If the parent changed, it
	## interpolates between the two world Poses. A game with no Groups writes a
	## flat list of leaves. The type is nominal, because only a nominal
	## recursive union crosses the seam.
	Node := [Group({ id : U64, pos : Vec3, rot : Quat, selected : Bool }, List(Node)), Attach({ draw : U64, joint : Str }, List(Node)), Draw(Draw), Scatter(Scatter), Light(Light), Collider(Collider), Speaker(Speaker), Emitter(Emitter), Prefab({ id : U64, prefab : U32, pos : Vec3, rot : Quat, scale : Vec3, changes : List([Replace(List(U64), Node), Hide(List(U64))]) })].{

		## Two Nodes are equal when their tags, payloads and children are
		## equal. A nominal type gets no `==` of its own.
		is_eq : Node, Node -> Bool
		is_eq = |a, b|
			match (a, b) {
				(Group(group_a, children_a), Group(group_b, children_b)) => group_a == group_b and children_a == children_b
				(Attach(attach_a, children_a), Attach(attach_b, children_b)) => attach_a == attach_b and children_a == children_b
				(Draw(draw_a), Draw(draw_b)) => draw_a == draw_b
				(Scatter(scatter_a), Scatter(scatter_b)) => scatter_a == scatter_b
				(Light(light_a), Light(light_b)) => light_a == light_b
				(Collider(collider_a), Collider(collider_b)) => collider_a == collider_b
				(Speaker(speaker_a), Speaker(speaker_b)) => speaker_a == speaker_b
				(Emitter(emitter_a), Emitter(emitter_b)) => emitter_a == emitter_b
				(Prefab(prefab_a), Prefab(prefab_b)) => prefab_a == prefab_b
				_ => Bool.False
			}
	}

	## One enabled effect. The host runs at most 32 valid enabled effects per Scene.
	## Excess effects log and skip. Each location preserves list order and independent values.
	Post : { values : Shader.Values, location : [BeforeBloom, AfterToneMap], enabled : Bool }

	## What `view` returns each fixed step. Start from `Scene.empty` and set only
	## the fields you decide.
	##
	## - `nodes`: the root Nodes of the 3D tree. A root Node's Pose is in the
	##   world.
	## - `environment`: the look of the 3D view. `Scene.empty` has
	##   `Environment.default`.
	## - `shadow`: live shadow appearance, with `Shadow.default` in Scene.empty.
	## - `ui`: the root Elements of the UI tree, drawn flat over the 3D view.
	##   The layout reads them in list order. `[]` draws no UI.
	## - `queries`: the Queries that the host runs against this Scene. The next
	##   `step` gets their QueryResults.
	## - `post`: ordered world effects. Disabled or invalid effects allocate no extra inputs.
	## - `shader_values`: generated Scene-scope values. Omitted parameters use their Shader defaults.
	## - `debug`: lines, text and Collider wireframes that show what the game
	##   computes. `Scene.empty` has `Debug.off`, which draws nothing.
	## - `small_scenes`: the Small Scenes that Panels of `ui` show. `[]` draws
	##   none.
	## - `holds_close`: while it is true, the window stays open when the person
	##   closes it, and the next `step` gets `Input.close_asked`. A web page asks
	##   its own "Leave site?" question instead. `Quit` and `Restart` do not
	##   wait. Set it only while the player can lose something. `Scene.empty` has
	##   false, so the window closes at once.
	Scene : { small_scenes : List(SmallScene), debug : Debug, post : List(Post), shader_values : List(Shader.Values), camera : Camera, nodes : List(Node), cursor : Cursor, holds_close : Bool, environment : Environment, shadow : Shadow, ui : List(Element), queries : List(Query) }

	## A 3D picture inside a Panel, such as an item in an inventory. A Panel with
	## `image: SmallScene(id)` shows it. The host draws it to a texture of the
	## Panel's size, at most 2048 pixels on a side.
	##
	## - `id`: names it for the Panel and for `QueryResults.ui.drawn`. Give each
	##   one its own id. Panel ids and Node ids are apart from it.
	## - `nodes`: the Draws, Groups, Attaches, Lights and Prefabs to draw. The
	##   host skips each other kind of Node. No Light casts a shadow, and the
	##   host uses the first 16 Points.
	## - `environment`: `sky_blend` and `bloom` do nothing here.
	## - `update`: with `OnChange` the host draws the picture again when the
	##   Small Scene, the Panel's size or the loaded Packs change. With `Keep`
	##   it leaves the picture as it is and reads no Nodes, so the game can
	##   unload their Pack.
	##
	## The host takes it from the current Scene, with no interpolation. On the
	## real clock it draws at most two in one Frame, so a picture can come a few
	## Frames late. Until then the Panel shows its `background`. The host frees the
	## picture when the id leaves `Scene.small_scenes`. It draws at most 64 and logs
	## once past that.
	SmallScene : { id : U64, camera : Camera, nodes : List(Node), environment : Environment, update : [OnChange, Keep] }

	## What a game or a tool draws over the 3D view to see what it computes.
	## Start from `Debug.off`. The host takes it from the current Scene, with no
	## interpolation.
	##
	## - `lines`: the lines, drawn in list order. Those that test depth draw
	##   first.
	## - `texts`: strings at world points.
	## - `colliders`: draw the shape of each Collider in the Scene as green
	##   lines on top of the 3D view, at the world Pose that the Queries test.
	##
	## The host draws at most 16384 lines, and a Collider uses 12 for a Box, 72
	## for a Sphere and 100 for a Capsule. `lines` come first. Past the limit,
	## the host logs once and drops the rest.
	Debug : { lines : List(DebugLine), texts : List(DebugText), colliders : Bool }

	## One straight line between two world points.
	##
	## - `color`: linear. A channel can exceed 1. The line draws before bloom
	##   and the tone map, so both change it. Fog and Lights do not.
	## - `depth`: `Tested` hides the parts behind an opaque or masked surface.
	##   `OnTop` shows the whole line.
	##
	## A line is 1.5 logical pixels wide at any distance. The host skips a line
	## with a number that is not finite.
	DebugLine : { from : Vec3, to : Vec3, color : Rgba, depth : [Tested, OnTop] }

	## One line of text, centred on a world point.
	##
	## - `size`: in logical pixels at any distance.
	## - `color`: a UI colour. The tone map does not change it.
	##
	## The text uses the default UI font and draws over the 3D view and under the UI. A
	## point behind the camera draws nothing. Each character uses one of
	## `Capacity.ui_quads`, after the UI has taken its own.
	DebugText : { str : Str, pos : Vec3, size : F32, color : Rgba }

	## A leaf Node that the host turns into Particles. Start from `Emitter.default`.
	##
	## - `id`: the Emitter id. The host pairs an Emitter with the Emitter of the
	##   same id anywhere in the previous Scene, so an Emitter that moves to
	##   another Group keeps its Particles and its random sequence. If two share
	##   an id, the first in a depth-first walk wins and the host logs once. An
	##   Emitter with id 0 pairs by its place among the id-0 Emitters under its
	##   nearest Group with an id, and a Burst cannot name it.
	## - `pos`: local to the parent Group, as a Draw's `pos` is. A root Emitter's
	##   `pos` is in the world. The host takes the world place from the current
	##   Scene, with no interpolation.
	## - `velocity` and `velocity_spread` turn with the Group. The spread gives
	##   independent uniform offsets on each axis before the turn.
	##
	## A Particle lives in the world after it spawns, so a moving Emitter leaves
	## a trail. Particles of one step spawn along the line from the Emitter's
	## previous world place to the current one. A Burst spawns at the current
	## one. An Emitter that leaves the Scene stops emitting. Its Particles drain
	## with its last world place and settings. A reappearing id keeps its seed
	## sequence until its Particles drain. A changed seed restarts the random
	## sequence for future Particles.
	##
	## Size and colour interpolate across each Particle's lifetime, in world units
	## and linear HDR colour. Rate is Particles per second; drag is per second.
	## Image 0 uses a soft round sprite. Missing or unloaded Pack images omit their
	## Particles and log once per image id. Particles never retain a Pack reference.
	## Alpha Emitters sort by world place with Blend Draws. Add Emitters draw last.
	## The host accepts 128 Emitters, including draining ones, and 8192 Particles.
	## New Emitters take the first free host slot.
	## Bursts fill Particle slots in command order before continuous emission.
	## Continuous emission fills remaining Particle slots in host slot order.
	## Dropped emissions do not queue for later steps.
	## Non-finite fields use Emitter.default values. Finite values clamp to the documented limits.
	## Pos and velocity clamp to +/-1000000; spread, size and drag to 0..1000000.
	## Rate clamps to 0..8192; lifetime to 0.001..3600; colour channels to 0..65504.
	## Alpha clamps to 0..1. Settings changes also affect Particles already alive.
	##
	## The outdoor fields stay in the world under any Group, each 0 for none:
	## - `acceleration` is added to every Particle's velocity each second, before
	##   drag: gravity for falling dust or spray, a lift for rising smoke.
	## - `spawn_radius` starts each new Particle at an even random place on a
	##   level disc of that radius round the world place, not at the place itself.
	## - `swirl` turns every Particle about the upright line through the
	##   Emitter's current world place, in radians a second, counter-clockwise
	##   seen from above: a dust devil, a whirlpool, leaves in an eddy.
	## - `outward` moves every Particle straight away from that line, in metres
	##   a second (negative: in toward it), never past it.
	## `time_scale` is the Emitter's own clock against the host's step: 1 runs
	## at the host's pace, 0 holds its Particles still and emits none, so a game
	## with its own pause or tempo keeps its Particles on its clock.
	## Acceleration and outward clamp to +/-1000000, spawn radius to
	## 0..1000000, swirl to +/-1000 and time scale to 0..100.
	Emitter : { id : U64, pos : Vec3, rate : F32, lifetime : F32, start_size : F32, end_size : F32, start_colour : Rgba, end_colour : Rgba, velocity : Vec3, velocity_spread : Vec3, drag : F32, acceleration : Vec3, spawn_radius : F32, swirl : F32, outward : F32, time_scale : F32, seed : U64, image : U32, blend : [Alpha, Add] }

	## Live shadow appearance. The host uses the current Scene without interpolation.
	## Invalid fields use their Shadow.default values and log once per field.
	## No field changes the map allocation, cascade count or MSAA.
	##
	## - `distance`: 0 preserves legacy fitting: all casters with one cascade,
	##   or 150 units with multiple cascades. Otherwise, view depth above 0.1
	##   and at most 1000000 units. The last cascade fades to no shadow.
	## - `normal_bias`: world units along the geometric normal, from 0 to 10.
	## - `depth_bias`: comparison depth offset, from 0 to 0.1. Positive values
	##   reduce acne in reversed Z, but can detach shadows.
	## - `distribution`: 0 gives linear splits; 1 gives logarithmic splits.
	## - `blend`: fraction of each cascade that blends into the next, from 0
	##   to 0.5. The last band fades out. Zero gives hard transitions.
	## - `filter`: Hard uses one comparison sample; Pcf3 uses nine; Pcf5 uses 25.
	##   Each comparison sample uses the hardware's linear depth filter.
	Shadow : { distance : F32, normal_bias : F32, depth_bias : F32, distribution : F32, blend : F32, filter : [Hard, Pcf3, Pcf5] }

	## The look of the 3D view: what is behind it, how its linear colour maps
	## to the screen, its fog and its bloom. Start from `Environment.default`.
	## The host takes it from the current Scene, with no interpolation. The UI
	## draws after the tone map, so none of it changes the UI.
	##
	## - `sky`: a sky id from a Manifest. 0, or an id that the engine does not
	##   know, draws no sky.
	## - `sky_blend`: a second sky id, `to`, and an `amount` from 0 to 1. The
	##   host blends the background and the image-based light from `sky`
	##   toward `to` together. `to` 0 or `amount` 0 draws `sky` alone, and
	##   `amount` 1 draws `to` alone. A blend from no `sky` starts at `clear`
	##   and no image-based light. An `amount` outside 0 to 1 is clamped into
	##   it and logs once.
	## - `clear`: the linear colour behind the 3D view. The host clears to it
	##   each frame, before any mesh. A sky draws over it.
	## - `tone_map`: how linear colour above 1 rolls off to the screen. `Aces`
	##   is Stephen Hill's fit of ACES. `AgX` keeps a saturated highlight from
	##   shifting hue. `Neutral` is Khronos PBR Neutral, which keeps a colour
	##   closest to its authored value.
	## - `exposure`: a linear multiplier on every colour before the tone map.
	##   1 changes nothing. At or below 0, the host draws with 1 and logs once.
	## - `fog`: linear fog by distance from the camera. It starts at `start`
	##   and reaches `amount` of `color` at `end`. `amount` runs from 0 to 1,
	##   and 0 draws no fog. It mixes the lit colour of every mesh, glow and
	##   unlit surfaces included, towards the linear `color`. `sky` from 0 to
	##   1 mixes `color` into the sky by height, by `sky` at the horizon and
	##   below and not at all overhead. It works with `amount` 0 too. `clear`
	##   does not fog, so match `color` to `clear` when there is no sky. An
	##   `amount` or `sky` outside 0 to 1 is clamped into it. With fog on, an
	##   `end` at or below `start` moves just past `start`. Each logs once.
	## - `bloom`: a halo around light above `threshold`, scaled by `strength`,
	##   with `knee` to soften the threshold. The halo starts where the
	##   brightest channel passes `threshold - knee`. Past `threshold + knee`
	##   it takes the light above `threshold`. The threshold reads the colour
	##   before `exposure`, so an exposure change does not change which
	##   surfaces bloom. A `strength` of 0 draws no bloom and runs no bloom
	##   pass. A negative number becomes 0 and logs once.
	Environment : {
		sky : U32,
		sky_blend : { to : U32, amount : F32 },
		clear : Rgb,
		tone_map : [Aces, AgX, Neutral],
		exposure : F32,
		fog : { color : Rgb, start : F32, end : F32, amount : F32, sky : F32 },
		bloom : { strength : F32, threshold : F32, knee : F32 },
	}

	## Where a Play or a Speaker sounds. The Listener is the Camera of the
	## current Scene.
	##
	## - `Here`: at the Listener, with no direction. A `Here` Speaker ignores
	##   its Group.
	## - `At`: at `pos`. It falls off linearly to zero at `range`, as a Point
	##   Light does, and pans to the side it is on. A `range` of 0 or less is
	##   silent. A Play's `pos` is in the world. A Speaker's `pos` is local to
	##   its Group, as a Draw's `pos` is.
	Place : [Here, At({ pos : Vec3, range : F32 })]

	## A Sound that the game controls while its Speaker stays in the Scene.
	## Start from `Speaker.default`.
	##
	## - `id`: the Speaker id. The host pairs a Speaker with the Speaker of the
	##   same id anywhere in the previous Scene, so a Speaker that moves to
	##   another Group keeps playing. A new id starts the Sound and a missing id
	##   stops it with a short fade. If two Speakers in one Scene share an id,
	##   the first in a depth-first walk plays and the host logs once. Speaker
	##   ids are apart from draw ids and Group ids.
	## - `sound`: a Sound id from a Manifest. Id 0, or an id that the engine does
	##   not know, plays nothing and logs once. A changed Sound id restarts the
	##   Speaker.
	## - `gain`: linear. 1 plays the Sound as recorded. A negative gain plays
	##   as 0.
	## - `pitch`: the playback rate. 1 plays the Sound as recorded. 0 or less
	##   plays at 1 and logs once.
	## - `at`: the Place. The host takes it from the current Scene, with no
	##   interpolation, as it takes the Listener.
	## - `repeat`: `Loop` plays the Sound again at its end. `Once` plays it to
	##   its end. `Sound.duration` gives its length.
	##
	## A changed gain, pitch or Place applies on the next fixed step.
	Speaker : { id : U64, sound : U32, gain : F32, pitch : F32, at : Place, repeat : [Loop, Once] }

	## If the mouse is `Free` or `Locked`. The host locks or frees the mouse only
	## when the value changes.
	Cursor : [Free, Locked]

	## A thing for the host to do once. `init` and `step` return them, and the
	## host runs them in list order.
	##
	## - `Burst`: emit `count` particles from the current Scene source with that id.
	##   Unknown ids emit nothing. Each count clamps to 8192. The first 128 distinct
	##   burst ids per step are accepted; repeated ids combine up to 8192.
	## - `Quit`: stop the game. The host binds no key to it.
	## - `Load`: load each named asset of the pack, then call `loaded` with the
	##   pack name and its Manifest.
	## - `Unload`: drop the pack, and unload each asset that no other loaded
	##   pack holds.
	## - `SavePrefab`: write edits of nodes into the file of a loaded Prefab, such
	##   as `prefab/village`, in list order. `PrefabEdit` says what each edit
	##   does. If one edit fails, the host writes none of them. The rest of the
	##   file keeps its text. The next step gets the result in `Input.saves`. After
	##   a save the host reads the Prefab again and calls `loaded` again for
	##   each Pack that holds it, also if `edits` is empty. The Prefab keeps
	##   its id.
	## - `Copy`: put text on the system clipboard, for copy and cut. The next
	##   step gets the result in `Input.copies`. For a cut, delete the text
	##   after `Copied`, so a refused copy loses nothing.
	## - `SaveValue`: keep a value under a key in the Store that `Launch.store`
	##   names. It replaces the whole old value, and a crash leaves the old one
	##   or the new one. A key is any text of 1 to 64 bytes. A value is text of at
	##   most 1,048,576 bytes. The next step gets the result in
	##   `Input.values`, and `init` of the next run gets the value in
	##   `Config.saved`. In a Headless, Lockstep or Bridge run that sets no
	##   `ROCCO_STORE`, the result is the same and nothing is kept.
	## - `RemoveValue`: remove the value with this key from the Store. The next
	##   step gets the result in `Input.values`. It is `Removed` also if the
	##   Store has no such key.
	## - `Restart`: stop the game as `Quit` does, then start the same program
	##   again with these Args, the same environment and the same working
	##   directory. It cannot start another program. If a list holds both
	##   `Quit` and `Restart`, the later one wins. If the host cannot start it,
	##   the run goes on and the next step gets the reason in `Input.restarts`.
	## - `CheckFolder`: ask what the folder at an absolute path is, such as a
	##   project that a launcher offers. The answer comes in `Input.folders`. It
	##   names no file and holds no file text. The host looks on a thread of its
	##   own, so a slow drive holds up no frame, and the answer can take many
	##   steps. A Headless, Lockstep or Bridge run waits for it, so there the
	##   next step always gets it.
	## - `ChooseFolder`: open the folder dialog of the system, so the person can
	##   choose one folder. The game learns only the path of that folder.
	##   `title` says what the folder is for, and `""` leaves the text of the
	##   system. `start` is the absolute path of the folder that the dialog shows
	##   first, and `""` lets the system pick it. The dialog opens after the
	##   step, and the game goes on while it is open. The answer comes in
	##   `Input.choices` of a later step. Only one dialog can be open. A web page
	##   and a Headless, Lockstep or Bridge run open none. In a Bridge run, the
	##   Driver gives the answer.
	## - `MakeProject`: copy the app's own Template into a new folder. The Template
	##   is the folder `assets/template` of the app. The host copies its top
	##   `.roc` files, its `README.md` and its `assets` folder, and nothing
	##   else. In the `.roc` and `.md` files it writes `name`
	##   in the place of `{{project_name}}`. `folder` is an absolute path that
	##   does not exist yet, or an empty folder, in a folder that exists. The
	##   whole project appears there, or nothing does. `Released` keeps the
	##   package URLs of the Template. `Local` is the absolute path of a copy of
	##   the engine, and the host writes the path of its packages in the place of
	##   their URLs. The next step gets the result in `Input.projects`.
	## - `Play`: play a Sound once, to its end or until its pack unloads. The
	##   game cannot stop it. It starts after the `view` of the same step, from
	##   the Listener of that Scene. `sound`, `gain`, `pitch` and `at` follow
	##   the rules of a Speaker, but `at` is in the world. Build one with
	##   `Sound.play`.
	## - `Tell`: send a message to a port. The host does nothing with it, and a
	##   Driver reads it in the `step` reply. Build one with `Port.tell`. On the
	##   port of a Link, the host also sends it to the Runner.
	## - `TellBytes`: send bytes to the Runner, on the port of a Link. On any other
	##   port only a Driver sees them. Build one with `Port.tell_bytes`.
	## - `OpenLink`: make this port the Link, which is a port whose far end is the
	##   Runner. The host takes the address and the token of the Runner from its
	##   environment, and the app learns neither. `Input.links` of a later step
	##   says if it opened. Then each `Tell` on the port is one line of text for
	##   the Runner, and each line of the Runner is a message on the port. Messages
	##   that you send while it opens wait for it. A run has one Link at a time.
	##   No step and no frame waits for the Runner. In each direction at most
	##   16 MiB can wait, and one message has at most 4 MiB. Past that, the host
	##   drops the newest message that you send and the oldest one that you get. It
	##   also drops a text that has a line break or starts with `#`, and a message
	##   that no `Listen` asked for. A `Lost` in `Input.links` counts them.
	## - `Log`: write a line to stderr as `game: <msg>`. A Driver also reads it
	##   in the `step` reply. The host writes at most 32 Log lines per step. If
	##   it drops some, it writes one `game: N lines dropped` line.
	Command : [Burst({ emitter : U64, count : U32 }), Copy(Str), Quit, Load({ pack : Str, assets : List(Str) }), Unload(Str), SavePrefab({ prefab : Str, edits : List(PrefabEdit) }), SaveValue({ key : Str, value : Str }), RemoveValue(Str), Restart(List(Str)), CheckFolder(Str), ChooseFolder({ title : Str, start : Str }), MakeProject({ folder : Str, name : Str, engine : [Released, Local(Str)] }), Play({ sound : U32, gain : F32, pitch : F32, at : Place }), Tell({ port : Str, msg : Str }), TellBytes({ port : Str, bytes : List(U8) }), OpenLink(Str), Log(Str)]
}

placed : List([Replace(List(U64), Vocabulary.Node), Hide(List(U64))]) -> Vocabulary.Node
placed = |changes| Prefab({ id: 7, prefab: 3, pos: { x: 0, y: 0, z: 0 }, rot: { x: 0, y: 0, z: 0, w: 1 }, scale: { x: 1, y: 1, z: 1 }, changes })

expect placed([Hide([5])]) == placed([Hide([5])])
expect placed([Hide([5])]) != placed([Hide([6])])
expect placed([Replace([5], Light(Ambient({ r: 1, g: 1, b: 1 })))]) == placed([Replace([5], Light(Ambient({ r: 1, g: 1, b: 1 })))])
expect placed([Replace([5], Light(Ambient({ r: 1, g: 1, b: 1 })))]) != placed([Replace([5], Light(Ambient({ r: 0, g: 1, b: 1 })))])
