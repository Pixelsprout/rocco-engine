# The Editor

The Editor opens a Prefab of a project. It adds, copies, deletes, renames, groups,
moves and turns the nodes in it and saves them. After you build the native host (see [CONTRIBUTING.md](../../CONTRIBUTING.md)), run
this command from the repository root. The build compiles the outline shader
with the pinned `sokol-shdc`, which it downloads the first time.

```sh
roc scripts/build.roc editor
```

Start the Editor with a project folder and the name of a Prefab in it. This
opens the village:

```sh
editor/app/editor.bin examples/village prefab/village
```

With no arguments, the Editor opens on [the launcher](#the-launcher).

On Linux the program is `editor/app/editor_linux.bin` and on Windows it is
`editor\app\editor.exe`. The same program opens any other project, such as
`examples/prefabs prefab/yard`. If you leave out the Prefab or name one that
does not exist, the Editor opens with an empty Tree and an empty Scene pane.
Choose a Prefab from [the Assets Pane](#the-assets-pane).

`roc scripts/tools.roc runner examples/village prefab/village` starts the Editor with
a [Runner](../../docs/guides/runner.md) beside it, which builds and plays the
project's game. See [Play the game](#play-the-game).

A project is a folder with an `assets` folder in it. A relative path starts at
the folder that you run the Editor from. The Editor reads the project's files
in place and keeps its own icons and shader in [assets](assets). If a project
uses its own shaders, build the project first so that they exist.
[ADR 0069](../../docs/adr/0069-a-launch-can-name-a-second-assets-folder.md)
explains how the two folders work together.

The Editor loads the Prefab and its dependencies in one Pack. The first load
of the village can take a minute. The host expands the Prefab in the Editor's
own Scene. No game process is needed. The rest of this page uses the village.

The Tree is the Pane on the left. At its right is the Scene pane, where the Edit
modes, the Properties card and the snap capsule float over the Scene. The Assets
Pane is below the Scene pane. Drag the handle between two Panes to change their
sizes. The camera moves to keep the same view in the middle of the Scene pane. If
the Properties card is longer than the Scene pane, it scrolls.

The Tree lists every node of the Prefab with its kind, and a Group has its children
under it. The village has more than 1,300 nodes, so type in the filter above the
list to find one. Each word must be in the name of a node or in the name of its
kind: `barrel` and `light` both work. A Group stays in the list while a node in it
matches.

| Key | What it does |
| --- | --- |
| Up, Down | Select the node above or below |
| `/`, in the Tree | Go to the filter |
| Enter, in the filter | Go to the Tree |
| Down, in the filter | Go to the Tree and select the next node |
| Escape, in the filter | Clear the filter, then go back to the Tree |

You can also click a node in the Scene pane. The first click selects the outermost
node, so a wall of HouseA selects **HouseA**. Another click at the same spot goes one
level deeper, to the nested house, and stops there. To select what is inside it, open
that Prefab. A click on empty space selects nothing. The Tree scrolls to the selected
row, but a filter that hides the row keeps it hidden. A Scatter takes no click in the
Scene, so select it in the Tree. A click moves less than 4 pixels, and a drag selects
nothing.

A Light, a Speaker and a Marker draw nothing, so each has a mark: a small disc with
the letter **L**, **S** or **M**. A mark shows through walls, and it takes the click
before the Draws under it. Selecting by a mark follows the same levels, so the mark of
a lamp in HouseA selects HouseA first. The **View** menu has a switch for each kind:
**Light marks**, **Speaker marks** and **Marker marks**. Marker marks start off,
because the village keeps its data in 93 Markers at one point.

A Collider has no mark, but the selected one shows its size as lines. A selected Point
Light or Speaker shows its range in the same way. The lines follow each edit. Turn on
**Colliders** in the **View** menu to see every Collider at once.

Hold the right mouse button in the Scene pane to look around, and add the keys to
fly. The other drags and keys work with the pointer in the Scene pane too:

| Control | What it does |
| --- | --- |
| Click | Select a node, then go one level deeper |
| Right drag | Look around |
| W, A, S, D with the right button down | Fly forward, left, back and right |
| Q, E with the right button down | Fly down and up |
| Left drag on a Handle | Move, turn or scale the selected node |
| Command or Ctrl during that drag | Snap to the grid, to 15 degrees or to 0.1 |
| Escape during that drag | Put the node back |
| Alt and a left drag | Orbit the point in the middle of the Scene pane |
| Middle drag, or Shift, Alt and a left drag | Pan |
| Scroll | Zoom toward the pointer |
| F | Frame the selected node, or the whole Prefab with nothing selected |
| Q, W, E, R with the right button up | Pick Select, Move, Rotate or Scale |

A flight is slow near the thing that you framed and fast above the whole village.
A drag goes on when the pointer leaves the Pane, and a card or an open menu keeps
the pointer from the camera. Q, W, E and R pick the Edit mode wherever the pointer
is. In a text field each key is text, and a press of the right button in the Scene
pane ends the edit. A save, an undo and another selection leave the camera where it
is.

Move, Rotate and Scale each put a **Handle** on the selected node. It has the same size
on screen near and far, it shows through walls, and it takes the click before a mark
or a mesh behind it. The part under the pointer lights up.

- **Move** has an arrow for each axis, and a small square between two arrows that moves
  along both.
- **Rotate** has a ring for each axis.
- **Scale** has a box at the end of each axis, and one in the middle that scales all
  three. Pull the middle one right or up to make the node larger. Scale stays above zero.

A part that points at the camera is hidden, because you could not aim at it. Orbit a
little to get it back. Scale always follows the axes of the node, also with **World**,
because a node cannot hold a slanted scale.

The Handle starts at the middle of what the node draws, and a turn or a scale goes around
that point. So a house turns on the spot although its own place, the pivot, is the middle
of the village. Its Position changes too, in the same undo. Click **Center** in the
capsule to change it to **Pivot**, which puts the Handle on the pivot and goes around it.
The number fields show what the file holds with both, and the step buttons in the card
always go around the pivot.

A snapped move goes in steps of the grid from where the node was. **Snap 1** in the
capsule puts the node on the grid itself. During a drag, the camera, the Tree and all
other keys wait. Escape leaves nothing to undo.

1. Type `HouseA` in the filter and click **HouseA** in the Tree. Under it are the
   nested house and the ten windows authored alongside it. The Scene outlines the
   Group. In **Select**, it also draws the x, y and z axis lines from the pivot. Properties shows its
   local transform and its World Pose.
2. Pick an Edit mode from the rail at the top left of the Scene pane.
   **Select** shows the values alone. **Move** adds steps of 0.5 units under each Position
   field, **Rotate** turns by 15 degrees about local Y, and **Scale** changes
   all three components by 0.125. Scale stays positive. Only a Group, a Draw and a
   Prefab have a scale, so the other kinds show none. The house and windows
   use village coordinates, so these buttons turn and scale the house around the
   village origin.
3. Click the name at the top of Properties to change it. A double click selects
   a word. The Tree shows the new name when you press Enter. A blank name
   changes nothing.
4. Click a Position, Rotation or Scale field to type a number. The click selects
   the old number, so the new one takes its place. Enter applies
   it, Escape restores the old one, and Tab applies it and goes on to the next
   field. A click elsewhere applies it too. The field turns to the error
   colour while its text is not a number, or not above zero for Scale, and
   such text never applies. See [Type a rotation](#type-a-rotation).
5. **Local** in the capsule makes the Move steps, the Handle and the axis lines follow
   the node's rotation. Click it to change to **World**, which keeps them
   on the axes of the open Prefab. **Frame Group** does the same as F. Until the
   camera moves again, the button is **Whole village** and shows all of it. The
   button has the kind of the selected node, such as **Frame Light**.
6. Select another node to see HouseA without its outline. Its edits stay in
   the preview. A Light, a Collider, a Speaker or a Marker has no outline, and its
   axis lines show where it is. The mark of a selected node has the accent colour. Tab moves the keys from the Tree to the card.
7. Select HouseA and click **Open source Prefab** to inspect the original
   `prefab/house_a` by itself. The **Prefab** menu opens each Prefab that the
   village uses with no selection. The windows belong to the village.
   **Back to village**, in the card and in the Prefab menu, clears the
   selection and keeps your edits.

## Change what a node has

Under the Pose, the card has the fields of the kind of the selected node:

| Kind | Fields |
| --- | --- |
| Draw, Scatter | Tint, and a switch for its shadow |
| Light | Colour, and the range of a Point Light |
| Collider | The size of a box, or the radius and the half height of the other shapes |
| Speaker | Sound, gain and range |

The size of a box is the whole size, and the Prefab file holds half of it. A tint
goes from 0 to 1. The colour of a Light can go above 1, which makes it brighter. A sound is the name of
one in the project, such as `sound/creak`. If the project has no such sound, the field
goes back to the old one and the menu bar says why.

**Properties** has the values that the game reads from the node, such as the `group` of
a house in the village. Each one has a field for its type: a number, a text, a switch,
the name of an asset, or the three or four numbers of a vector or a colour. You can
change a value here. To add, remove or rename a property, edit the Prefab file.

Tab goes through all the fields, and Space turns a switch on or off. Each change is one
undo.

## Place, duplicate and delete nodes

To add a mesh or a Prefab, choose it in [the Assets Pane](#the-assets-pane) and click
**Place**. The new node goes on the ground, at y = 0, in the middle of the Scene pane.
If the camera looks past the ground, it goes below the point that the camera looks at.
It is always the last node of the top level, also while a Group is selected. The
Editor selects it and picks **Move**, so you can drag it to its spot.

If the open Prefab does not use that asset yet, it must load first. The menu bar says
**Loading mesh/Barrel ...** and the node comes when the asset is there, at the spot of
your click. You can place more assets meanwhile, and each one gets an undo of its own.
The node waits while you drag or type a value, and while you look at a source. If you
close the Editor or open another Prefab before it comes, the Editor asks first.

A Prefab cannot go into itself, also not through another one. The menu bar then says
why, such as **Not placed. village has village_static in it.**

| Key | What it does |
| --- | --- |
| Cmd+D or Ctrl+D | Copy the selected node with all that is in it |
| Delete or Backspace | Delete the selected node with all that is in it |

A copy lands at the same place as the original, right after it in the same Group, and
the Editor selects it. A copy of **HouseA** gets the name **HouseA 2**, or the next
number that no node beside it has. The nodes inside keep their names, and everything
keeps its properties. A delete asks nothing, because Undo brings the nodes back.

The **Prefab** menu has the same three, such as **Place Barrel**, **Duplicate HouseA**
and **Delete HouseA**, and it has **New Group**. In a text field the keys edit the text, and during a flight
they wait. In a source, which you can only look at, none of them do anything.

## Put nodes in a Group

**New Group** in the **Prefab** menu adds an empty Group as the last node of the top
level and selects it. It is at the origin, so what you put in it keeps its numbers.

Drag a row of the Tree onto a Group to put the node in it, with all that is in the
node. The Group under the pointer gets a border. The node becomes the last one in
that Group. To take it out again, drag it to **Top level**, the space below the rows
that shows during a drag. The order of the other nodes stays.

If the Group is not in view, hold the pointer over the first or the last row and the
Tree scrolls. The wheel, Page Up, Page Down, Home and End scroll it too. The filter
stays on during a drag. It must show both rows, so clear it first if it hides the
Group. Press Escape or let go outside the Tree to leave the node where it was.

The node keeps its place, its turn and its size in the Scene, so its numbers change if
the Group has a place of its own. Sometimes no numbers can say that. A barrel with a
turn of 30 degrees would slant in a Group that is stretched along x. The Editor then
leaves it, and the menu bar says why: **Not moved. Barrel is turned and Shed is
stretched, so Barrel would slant.** A quarter turn is fine, and so is a Group with the
same scale on each axis. A Collider has no scale, so it goes only into a Group that
keeps its size. A Group cannot go into itself or into a Group in it.

Undo puts the node back at its old place in the Tree. If it is selected, it stays
selected.

## Play the game

Start the Editor [with its Runner](#the-editor) and click Play, the triangle in the
middle of the menu bar. The Editor saves the open Prefab, the Runner builds the
project's game, and the game opens in its own window. So a house that you moved is at
its new place in the game. If the save fails, nothing is built and the menu bar says why.

The four buttons are, from the left:

| Button | Keys | What it does |
| --- | --- | --- |
| Play | Cmd+P or Ctrl+P | Save, build and start the game |
| Pause | Shift+Cmd+P or Ctrl+Shift+P | Hold the game, or let it go on |
| Stop | Cmd+P or Ctrl+P again | End the build or the game |
| Step | Alt+Cmd+P or Ctrl+Alt+P | Move a paused game by one step |

These are Unity's keys. They do nothing while you type in a field or a menu is open.

The right side of the menu bar says what the game does: **Saving**, **Building**,
**Starting**, **Running**, **Paused** with the number of the step, or **Ended**. After a
fault it says **Build failed**, or **Crashed** with the exit code or the signal. You can
edit and save during a run. The game does not see those edits before the next Play.

**Stop** ends the game at once, also one that hangs, so the game gets no last step to
save in. Closing the Editor's window ends the game too, and so does **Back to the
launcher**. Ctrl+C in the terminal ends the Runner, the game and the Editor together,
and the Editor does not ask about unsaved edits.

An Editor that started alone has no Runner. Its menu bar says **No Runner**, Play is
off, and the Log tab says how to start both. An Editor in a web page cannot play a game.

### The Log tab

**Log**, beside **Assets** in the lower Pane, shows what the compiler, the game and the
Runner said. Each Play starts a new log. A failed build or a crash opens the tab at the
last line.

Two kinds of line are hidden at first, because a game can send many of them. Click
**Port messages** to show what the game tells its ports, and **Commands** to show its
other Commands.

The log stays at its last line until you scroll up. Click in it to use Page Up,
Page Down, Home and End. A long line goes on in the next row. The log keeps
up to 6,000 lines. When it is full, the oldest Commands and Port messages go first.

## The UI theme

**Light theme** in the **View** menu changes the whole Editor to light
colours, and a second click changes it back. The next start has the
same one. Every Pane
reads the same [UI theme](../../docs/adr/0070-the-shell-owns-one-ui-theme-and-passes-it-to-every-mod.md)
from the Shell's Context. The two stock ones are `dark` and `light` in
[Editor.roc](../Editor.roc).

## The Assets Pane

The Assets Pane lists what the project has in its `assets` folder: Prefabs,
meshes, images, sounds and then the rest. The Editor's own icons and shader are
not in the list. A Prefab that the open one uses says so, such as **In village**,
and the open one says **Open**. A name that the open Prefab uses but the project
does not have comes first, under **Missing**. The Editor reads which names a
Prefab uses when it loads that Prefab, so the list knows this only for the open
Prefab and the Prefabs in it.

Each Prefab has a picture, and the chosen one has a larger preview at the right.
Drag the preview to turn it. The Editor loads the Prefabs in view one after the
other to draw their pictures, and unloads each one when its picture is ready, so
a new project fills in over a few seconds. A picture shows the file, not your
unsaved edits, and it changes after a save. A narrow Pane has no preview.

Double click a Prefab to open it, or choose it and press Enter or click **Open**.
**Place** adds the chosen mesh or Prefab to the open one, as
[Place, duplicate and delete nodes](#place-duplicate-and-delete-nodes) says.
Type in the filter to shorten the list. Each word must match.

| Key | What it does |
| --- | --- |
| Arrows | Move along the list |
| Home, End | Go to the first and the last asset |
| Page Up, Page Down | Move by the height of the Pane |
| Enter | Open the chosen Prefab |
| Cmd+F or Ctrl+F | Go to the filter from anywhere, also from the Log tab |
| `/`, in the list | Go to the filter |
| Down, in the filter | Go to the list |
| Enter, in the filter | Open the chosen Prefab |
| Escape, in the filter | Clear the filter, then go back to the list |

If the open Prefab has unsaved edits, the Editor asks if it should save them
before it opens another one. If the save fails, the Prefab and its edits stay
open. The new Prefab starts with no selection and no undo history, and the camera
shows all of it. The Edit mode, the axes, the grid, the filter and the sizes of
the Panes stay as they are. The project opens with this Prefab the next time.

This differs from **Open source Prefab**, which is a look at a Prefab inside the
village. That one cannot be edited, asks nothing, and **Back to village** brings
back the edits and their undo. To edit a house, open it from the Assets Pane.

The Editor reads the list of files when it starts. Start it again to see a new
file, or to open a Prefab whose file could not load.

## The launcher

The launcher shows the projects that you opened before as cards, the newest
first. The card at the right has the last Prefab of the chosen project, the time
that you opened it and the buttons. In a narrow window, a strip at the bottom
takes its place. The size of the window sets how many cards a page has.

A project opens with its last Prefab, or with only the Assets Pane filled if it
has none yet. **Back to the launcher** in the **Project** menu closes the project. If
the Prefab has unsaved edits, the Editor first asks if it should save them.

The Editor asks the same when you close its window or choose Quit in the Dock of
macOS. **Save and close** closes only after the save worked. If the save fails, the
window stays open and the menu bar says why. A name or a number that you still type
is not an edit yet, so it does not hold the window. With nothing unsaved, the window
closes at once.

**Open project** has a form with **Choose folder...**, which opens the folder
dialog of the system. The project that you choose there opens at once. If the
folder is not a project, the form says so. If you cancel the dialog, the form
stays as it was. You can also paste or type the path in the form. On Linux, the
dialog comes from the desktop portal. If a system has no dialog, the form says
why and waits for the path.
[ADR 0079](../../docs/adr/0079-the-host-opens-the-folder-dialog-of-the-system.md)
explains how the host opens the dialog.

Type in the search field to filter the cards by name and folder. Each word must
match. If you paste the full path of a folder that is not in the list, the
launcher offers to open that folder. Quotes around a path, `file://` before it
and a slash after it do not matter.

| Key | What it does |
| --- | --- |
| Arrows | Move along the cards and on to the next page. Up from the first row goes to the search |
| Home, End | Go to the first and the last card |
| Page Up, Page Down | Turn the page |
| `/`, Cmd+F or Ctrl+F | Go to the search |
| Down, in the search | Go to the cards |
| Enter | Open the chosen project |
| N | Show the form for a new project |
| O | Show the form to open a project. Enter then opens the folder dialog |
| Delete or Backspace | Remove the chosen project from the list |
| Escape | Close the form, or clear the search |
| Tab, Shift+Tab | Go to the next or the last control |

A double click on a card opens its project. Removing a project takes it out of
the list only. Its files stay.

### Make a new project

**New project** asks for a name and a parent folder. The first parent folder is
the one that you run the Editor from. **Choose folder...** below the field changes
it with the dialog. The form shows the new folder: the name in lower case with
`-` between the words. **Make project** copies the Template to that folder and
opens its Prefab. If the folder has files, the form says so and nothing changes.
If those files are a project, the form offers to open it.

With **Released**, the game names the platform and the packages of a release by
URL. With **Local copy**, it uses the engine in the folder that you choose or
type. Build that engine first with `roc scripts/build.roc host` and `inputs`, or
with `worktree setup` in a new worktree. A new project with a release can lag
behind this Editor. The game does not load a Prefab with a part that its release
does not know, such as the scale of a Group in v0.18.0.

Run `roc main.roc` in the new folder to play the game. This command makes the
same project without the Editor:

```sh
roc scripts/tools.roc project new ../orchard-run --name "Orchard Run"
```

The Template is in [assets/template](assets/template). It is a whole game, so
`roc main.roc` runs there too.
[ADR 0076](../../docs/adr/0076-a-new-project-is-a-copy-of-one-template.md) gives
the rules of the copy.

### The list of projects

The Editor also remembers a project that you open from the command line. The list
keeps the real path of the folder, so `editor/app/editor.bin examples/village`
opens the same folder later from any place. A path through a link or with a `..`
is the same project. The list keeps the last Prefab that opened. If the Editor
cannot remember a project, the menu bar says why.

The list and the UI theme are in the [Store](../../guide/saving.md) with the name
`editor`. Each project has values of its own, so two open Editors keep each
other's projects, and neither puts back one that the other removed. The last
Editor to change the UI theme wins.
[Recents.roc](Recents.roc) describes the value. The Editor never writes over a
value that it cannot read or that a newer Editor wrote, and the menu bar says how
many there are. A window shows the list as it was when that window opened.

Set `ROCCO_STORE` to an empty folder to try the launcher without your own list.
`roc scripts/tools.roc bridge-check` does that and drives the launcher from a
first run to a removed project. It also makes a new project. A Bridge run opens no
dialog, so the check gives the choice itself.

## Type a rotation

Rotation is in degrees: a turn about y, then about the turned x, then about
the turned z. World Pose shows the quaternion that the file holds. A field
that you do not change leaves the quaternion as it is.

Many degrees give one quaternion. While the Editor is open, it shows the
degrees that you typed. After a new start, or after another edit of the
rotation, it shows x from -90 to 90 and y and z from -180 to 180. So y 270
comes back as -90, and x 120 comes back as x 60 with y and z at 180. At exactly
x 90 or -90, the turns about y and z have the same axis, so z comes back as 0
and y holds both.

## Undo an edit

| | macOS | Windows and Linux |
| --- | --- | --- |
| Undo | Cmd+Z | Ctrl+Z |
| Redo | Shift+Cmd+Z | Ctrl+Y or Ctrl+Shift+Z |

The **Prefab** menu has the same two with the name of the edit, such as
**Undo Move HouseA**. An item shows only when it has an edit to change.

A new name, position, rotation or scale has an undo, and so has a new or a deleted
node. One click on a step button
or **Snap** is one undo, and so are one typed value and one drag of a Handle. A Mod that moves a node
during a drag or a held key also gets one undo for the whole drag. The
selection, the UI theme, the camera, the Edit mode and the grid have none, and
an undo leaves them as they are.

While you type in a field, the first Cmd+Z or Ctrl+Z drops the typed text and
ends the edit of the field, as Escape does. The Prefab stays as it was. The next
one takes back the last edit of the Prefab. If you have typed nothing in the
field, such as after a Tab, the first one already does that. Redo does nothing
while a field has typed text.

An undo of a delete brings back the node with all that was in it, at its old place in
the Tree, and selects it. It is the same node for the game too, because it keeps its
id. If its mesh is not loaded any more, it shows a moment later.

A save keeps the undo. After it, an undo is an unsaved edit like any other, and
the next save writes the old value. If you undo every edit since the last save,
nothing is unsaved. **Open source Prefab** keeps the undo of the village for the
way back.

If someone removed a node from the file, the next save makes the Editor load
the file again, and the edits of that node lose their undo. The menu bar says **Undo
can no longer change HouseA.** until your next save. The undo of the other
nodes still works.

## Save the Prefab

An edit changes only the Editor's preview until you save it. While an edit is
unsaved, the right end of the menu bar shows **Unsaved** and the **Prefab**
menu has **Save village**. You can also press Cmd+S or Ctrl+S. During the edit
of a field, those keys apply the text or the number first and then save. The
undo keys work there too, as [Undo an edit](#undo-an-edit) says. No other
shortcut of the Editor works during an edit.

A save writes each name, position, rotation or scale you changed, each field of a
Draw, Light, Collider, Scatter or Speaker, each property, and each node you
added, moved to another parent or deleted, into
`examples/village/assets/prefabs/village.json`. That file owns the
placement of its nodes. The house Prefabs stay as they are, and `git diff`
shows one changed line for each node:

```diff
-  {"id": "9057650765bacd2f", "name": "HouseA", "properties": [{"name": "group", "i64": 10}], "group": {}, "children": [
+  {"id": "9057650765bacd2f", "name": "HouseA", "properties": [{"name": "group", "i64": 10}], "pos": [0.5, 0, 0], "rot": [0, 0.13052621, 0, 0.9914449], "scale": [1.125, 1.125, 1.125], "group": {}, "children": [
```

A new node is a new line, or one line for each node of a new Group. A deleted node
takes its lines with it. A node that you moved to another parent takes its lines along,
with a new indent. The other lines stay as they are, except that a new last node
puts a comma after the one before it.

The next start of the Editor opens the saved placement. The
village's `source/prepare.py` writes a Prefab file only if it is missing, so it
keeps your edits. To see the saved village in the game,
[play it](#play-the-game).

If a save fails, the menu bar says why, such as
**Not saved. village.json: permission denied**. The file stays as it was and
your edits stay in the Editor. Correct the cause and save again.

An agent can edit `village.json` while the Editor is open. The next save
keeps those changes and the Editor then shows them, also for a node that you
edited too. If you both changed the same field of one node, such as its
position, the save writes your value.

If someone removed a node that you edited, or gave it another id, the save
still writes your other edits. The Tree then shows the file, and the menu bar
says **The edit of HouseA had no place in the file.** until your next save. The
Editor never writes that edit to another node. It says the same if someone gave the
node another kind, or took away the property that you edited.

If someone removed the Group that you added or moved a node to, the node goes to the top level
and keeps its place in the Scene. The menu bar says **Window 2 is at the top level,
because the file lost its Group.** until your next save.

`source/icons.svg` draws the logo, the Edit mode icons and the icons of the run in
`assets/images/editor_icons.png`. After a change, save it as a 160 by 144 PNG
with a transparent background.

## Repeat the placement check

Run `roc test editor/app/main.roc` for the pointer and Scene tests.
For the real village, use the [Bridge](../../guide/bridge.md) with the
default 1440 by 900 window. For each row, step with the pointer at the
given coordinates, then tap Left there. Use two steps before the first tap
to let the Pack load. After the click on the filter, step with the text `HouseA`.

| Button | Pointer | Result |
| --- | --- | --- |
| Tree filter | `100,155` | The filter takes the text |
| HouseA | `100,188` | Position (0, 0, 0), identity rotation, unit scale |
| Move mode | `342,136` | Steps under Position |
| X +0.5 | `1183,228` | Position (0.5, 0, 0) |
| Rotate mode | `342,170` | Steps under Rotation |
| +15 deg yaw | `1322,289` | World Pose rot (0, 0.131, 0, 0.991) |
| Scale mode | `342,204` | Steps under Scale |
| +0.125 | `1322,350` | Scale (1.125, 1.125, 1.125) |
| Open source Prefab | `1254,531` | Original house without the village windows |
| Back to village | `1254,167` | The village with the edits and no selection |

Before opening the source, inspect the village Prefab Changes in `scene`.
The 44 nested Draws, two nested Lights, ten window Draws and one box Collider
all have Paths starting with HouseA's local id `9057650765bacd2f` (hex). The box
center is approximately (-6.1635, 3.375, 2.9502) and its half extents
are (3.375, 3.375, 2.25).

### Check Village Placement

Select HouseA in a fresh village with the filter, pick the Move mode and click **X -0.5** at
`1138,228` and **Z +0.5** at `1367,228` once each. Properties should show
Position **(-0.5, 0, 0.5)**, identity rotation and unit scale. Choose **Grid 1**
from the **View** menu. The orange marker at the center of the grid predicts
**(0, 0, 1)**. Snap rounds local X and Z to the nearest grid intersection,
breaking ties toward positive coordinates and keeping Y.

Click **Snap 1** in the capsule at `486,588` twice. The first click should move
the house and windows together and update Properties immediately. The second
should leave them still. Check that rotation and scale stayed the same,
HouseB stayed put and **Open source Prefab** still shows the original house.
The grid only appears for an editable selection in the village. For a node in a
Group, the grid is the one of that Group.

### Check Save

Save writes to the project's own file, so work on a copy of the project:

```sh
mkdir -p /tmp/village
cp -R examples/village/assets /tmp/village/
editor/app/editor.bin /tmp/village prefab/village
```

1. Move, turn and scale HouseA as in the first table, then press Cmd+S or
   Ctrl+S. The mark changes from **Unsaved** to **Saved**. `diff -r` against
   `examples/village/assets/prefabs` shows only the HouseA line.
2. Close the Editor and start it again on the copy. HouseA has position
   (0.5, 0, 0), rotation y 0.131 and scale 1.125.
3. Run `chmod a-w /tmp/village/assets/prefabs`, make another edit and save. The
   menu bar names the reason and the edit stays. Run
   `chmod u+w /tmp/village/assets/prefabs` and save again.
4. Remove the last line of the copied `village.json` and save an edit. The
   menu bar says that the file is not JSON, and the file does not change.
5. Start again on a new copy. Move HouseB and HouseA, change the id of HouseA
   in the copied `village.json`, then save. The file gets only the HouseB edit,
   and the menu bar names HouseA beside **Saved**.

6. Start again on a new copy and select HouseA. Click Position x at
   `1162,193` and type `-8.25`. Click Rotation y at `1253,255` and type `90`. Press Cmd+S or Ctrl+S during that edit. Start
   the Editor again on the copy: Position shows (-8.25, 0, 0) and Rotation
   (0, 90, 0). Press Tab through the Rotation fields and save. The file does not
   change.
7. Move a barrel, a Light and a Collider. The village has no Light, so add one to
   `village_static.json` first, such as
   `{"id": "5a5a5a5a5a5a5a5a", "name": "Lamp", "pos": [-3, 1.2, 9], "light": {"point": {"color": [30, 6, 30], "range": 5}}},`
   before the line of **Collider 50**. Commit the copy to a temporary Git
   repository and open `prefab/village_static`. Find `Barrel2`, `Lamp` and
   `Collider 60` with the filter, type a new Position for each, and save. `git diff`
   shows three changed lines. The Light and the Collider have no Scale in the card.
   To see all three in the game, run `village.bin` in the copy.
8. Double click the name at `1240,110`, press Cmd+A or Ctrl+A, type `The "Old" Inn`
   and press Cmd+S or Ctrl+S. `diff -r` shows only the name of HouseA. Start the
   Editor again on the copy: the Tree shows the new name.

### Check Undo

Start the Editor on a new copy, as for the save check.

1. Click **HouseA**, the Move mode and **X +0.5** twice. Click Position x at
   `1162,193` and type `7.5`. Press Cmd+Z or Ctrl+Z: the field shows 1.0 again.
   Press it once more: Position x is 0.5.
2. Open the **Prefab** menu at `201,21`. It has **Undo Move HouseA** and
   **Redo Move HouseA**. Click the undo at `232,103`. Position x is 0 and the
   **Unsaved** mark is gone.
3. Redo twice and save. The copied `village.json` has `"pos": [1, 0, 0]` for
   HouseA. Undo once: the mark says **Unsaved**. Save again: the file has
   `"pos": [0.5, 0, 0]`.

To check the clicks and the camera of the Scene pane, run
`roc examples/village/checks/scene_pane.roc /tmp/scene-pane` after you build the
Editor and the village. It selects HouseA, the Prefab in it, nothing and a Light by its
mark. It flies, orbits, pans, zooms and frames HouseB. Then it moves, turns and scales
HouseB with the Handles in a copy of the village, with and without a snap, and takes
each one back with one undo. Last, it saves a turned and stretched HouseB and compares
each part of it with the village game. It writes a screenshot of each view.

To check new, copied and deleted nodes, run
`roc examples/village/checks/arrange.roc /tmp/arrange` after the same two builds. In a
copy of the village, it duplicates and moves HouseA, places a barrel and deletes a
crate. It takes each back with undo, before and after a save, and compares the files.
It also places a mesh that must load first, asks for a Prefab that has the open one in
it, and saves a new node whose Group is gone from the file. Then the village plays the
copy with one more house.

To check New Group and the drags of the Tree, run
`roc examples/village/checks/reparent.roc /tmp/reparent` after the same two builds. In
a copy of `prefab/village_static`, it puts two barrels in a new Group, moves the Group,
takes all of it back with undo, before and after a save, and compares the files. It also
tries a drag that ends with Escape, one that ends in the Scene and one that the Editor
refuses. Then the village plays the copy, and `play.png` shows both barrels in the lane.

To check the fields of a Light and a Collider and a property, run
`roc examples/village/checks/edit_fields.roc /tmp/edit-fields` after the same two
builds. In a copy of the village, it makes a lamp of HouseA blue, makes its wall thicker
and changes a property of a tree. It takes an edit back with undo and compares the files
after each save. The village then plays the copy: the lamp and the trees look different,
and a walk stops one metre earlier at the wall. It takes about a minute.

To check Play, run `roc examples/village/checks/play.roc` after you build the Editor. It
plays a copy of the village in `build/village-play`, pauses it, steps it and stops it.
Then it moves HouseA, plays again with no save between them, and reads the new place from
the game. `roc scripts/tools.roc runner-check` checks a crash and the end of the Editor
with a small game.

To check a saved edit in the village game itself, build both and run
`roc examples/village/checks/saved_edit.roc /tmp/saved-edit`. It makes the
edit of the first table with the Editor and again as text, on copies of the
Prefab files, and compares both with an unedited game. The
[saved edit evidence](../../docs/evidence/saved-village-edit-2026-12-29.md)
records a run.
