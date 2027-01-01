import pf.Env
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue
import lib.Text
import Project
import WebPage

BridgeCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc bridge-check [--web [--headless]] [<out.png>]
		\\
		\\The Bridge check that CI runs. It starts each game below with the
		\\Bridge on a free port, drives it and checks the replies and the
		\\screenshots. Each game must already be linked for this machine.
		\\
		\\  bridge-echo           tells, ui.over, ui.scroll, picks, typed text, a paste,
		\\                        a copy, and a real click injected with devices on.
		\\                        A second run saves values in a folder of the check
		\\                        and restarts with new Args, which reads both back.
		\\                        It also asks about folders and gives each answer
		\\                        to the folder dialog. Five more runs end when
		\\                        the connection of the check closes
		\\  editor                the launcher in a folder of the check: the first run,
		\\                        the folder dialog with no portal, a cancel and a
		\\                        choice, a folder with no assets,
		\\                        an edit that the way back saves, the recent
		\\                        project, a missing folder and a remove. A second
		\\                        run opens a project by a relative path. Three more
		\\                        open a Prefab, one that does not load and one
		\\                        argument too many, and the Store keeps the good
		\\                        one. The last makes a new project, which must
		\\                        have the files of tools.roc project new, and
		\\                        refuses a folder that has a file. The closes of
		\\                        the window ask only with an unsaved edit
		\\  tutorial/03-moving    W moves Pip; the screenshot has the window size
		\\  tutorial/08-sound     the Play of the blip, and the door's creak Speaker
		\\  tutorial/09-gamepad   a pad's stick halfway up walks at half speed
		\\  tutorial/10-animation D fades Pip's Pose to Walk
		\\  attach                the lantern on Pip's hand moves with the Walk
		\\  primitives            each cylinder shows its tint on its axis
		\\  animation             Grounding keeps the shoes level in a fade
		\\  pong                  the scoreboard is a Panel tree; South pauses
		\\  widgets               drag, wheel, focus, accordion, dropdown, menus,
		\\                        icon tools, tree, tabs, value fields, number
		\\                        fields, a text field, icon, a held arrow
		\\                        key that repeats, a checkbox, a slider and nested split Panes
		\\  inventory             each Small Scene has a picture, the right way up; a
		\\                        click and a held arrow change only the large one
		\\  glow                  neon, the panel's normal map, the glass tube,
		\\                        tone maps and bloom
		\\                        A second start reads the copies that the first
		\\                        left in the Import cache and shows the same frame
		\\  streaming             the loaded order of the World, its base Pack and
		\\                        its Chunks, which crates draw, the held player
		\\                        at a pending tile, the same Scenes with and
		\\                        without Load workers, windowed and Headless,
		\\                        and the log lines of a Load of a loading Pack,
		\\                        an empty square and an Unload of the World
		\\
		\\  --web        drive only two pages, which roc scripts/build.roc web builds.
		\\               widgets: typed text, pastes, a held key and a cut in its
		\\               text field. glow: a second visit reads the textures that
		\\               the first left in the browser. It opens a Chrome window,
		\\               and Chrome's output goes to chrome.log beside <out.png>.
		\\  --headless   run Chrome headless, as screenshot --web --headless does
		\\
		\\It saves the first screenshot to <out.png>, by default in a temporary
		\\folder, and each later one next to it with a suffix such as -walk. It
		\\makes the folder of <out.png> if it is missing.
		\\
		\\RUN_PREFIX wraps each game, as in run-games, for example the xvfb-run
		\\line in the Linux image. Keep your mouse off the windows during a local
		\\run, because the real pointer moves the widgets.
		\\
		\\Exit status: 0 when every check passed, 1 when one failed or the page is
		\\not built.

	Options : { games : [Native, Web, Headless], out : [OutFile(Str), OutTemp] }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		(games, rest) = match args {
			["--web", "--headless", .. as more] => (Headless, more)
			["--web", .. as more] => (Web, more)
			_ => (Native, args)
		}
		match rest {
			[] => Ok({ games, out: OutTemp })
			[path] if !path.starts_with("-") => Ok({ games, out: OutFile(path) })
			_ => Err(Usage)
		}
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match check_games!(options) {
		Ok({}) => {
			Stdout.line!("PASS: bridge check") ?? {}
			Ok({})
		}

		Err(problem) => {
			Stderr.line!("FAIL: ${Checks.failure_text(problem)}") ?? {}
			Err(Exit(1))
		}
	}
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

check_games! = |{ games, out }| {
	tmp = Env.create_temp_dir!()?
	first = match out {
		OutFile(path) => Path.absolute!(path_of(path))?
		OutTemp => tmp.join("bridge-check.png")
	}
	folder = first.parent() ?? tmp
	Path.create_all!(folder)?
	shot = first.display()
	result = match games {
		Native => drive_games!({ shot, tmp })
		Web => drive_pages!({ shot, folder, tmp, window: Windowed })
		Headless => drive_pages!({ shot, folder, tmp, window: Headless })
	}
	Path.delete_all!(tmp) ?? {}
	result
}

drive_pages! = |{ shot, folder, tmp, window }| {
	drive_field_page!({ shot, folder, window })?
	check_page_copies!({ shot, folder, tmp, window })
}

# The Bridge sends Input past the browser's own keyboard and paste events, so
# this checks the wasm build and not those events.
drive_field_page! = |{ shot, folder, window }| {
	port = (BridgeIo.checks.free_port!)()?
	drive_field! = |bridge| {
		match Driver.send!(bridge, Hello({ on_leave: RunEnds })) {
			Err(Refused(reply)) => {
				error = text_at(reply.value, ["error"]) ?? ""
				check!(error == "a web run cannot see its Driver leave", "a page refuses ends_with_driver: ${error}")?
			}
			Ok(_) => check!(Bool.False, "a page must refuse ends_with_driver")?
			Err(other) => return Err(other)
		}
		_ = send!(bridge, Hello({}))?
		_ = send!(bridge, Step({ count: 3 }))?
		_ = tap_at!(bridge, values_point)?
		drive_text!(bridge, shot)?
		_ = send!(bridge, Quit)?
		Ok({})
	}
	WebPage.run!({
		game: "widgets",
		port,
		folder,
		window,
		origin: NewOrigin,
		args: [],
		drive!: |bridge| drive_field!(bridge).map_err(|problem| Failed(Checks.failure_text(problem))),
	}).map_err(
		|problem| match problem {
			NotBuilt(why) | Failed(why) => CheckFailed(why)
		},
	)
}

# Visits the glow page twice as one person. The browser keeps the copies for a
# profile and an address, so both visits have the same two.
check_page_copies! = |{ shot, folder, tmp, window }| {
	profile = tmp.join("chrome-profile")
	Path.create_all!(profile)?
	http_port = (BridgeIo.checks.free_port!)()?
	visit! = |tag| {
		Stdout.line!("== glow, the ${tag} visit to its page") ?? {}
		port = (BridgeIo.checks.free_port!)()?
		WebPage.run!({
			game: "glow",
			port,
			folder,
			window,
			origin: Origin({ profile, http_port }),
			args: [],
			drive!: |bridge| count_imports!(bridge, beside(shot, "-imports-${tag}")).map_err(|problem| Failed(Checks.failure_text(problem))),
		}).map_err(
			|problem| match problem {
				NotBuilt(why) | Failed(why) => CheckFailed(why)
			},
		)
	}
	first = visit!("first")?
	second = visit!("second")?
	check_copies_read!({ first, second })
}

drive_games! = |{ shot, tmp }| {
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	log_dir = tmp.display()
	io = BridgeIo.checks
	Checks.run_game!(io, { game: "bridge-echo", suffix, log_dir, drive!: drive_echo! })?
	check_restart!({ io, suffix, log_dir })?
	check_ends_with_driver!({ io, suffix, log_dir })?
	check_launcher!({ io, suffix, log_dir }, shot)?
	Checks.run_game!(io, { game: "tutorial/03-moving", suffix, log_dir, drive!: |bridge| drive_moving!(bridge, shot) })?
	Checks.run_game!(io, { game: "tutorial/08-sound", suffix, log_dir, drive!: drive_sound! })?
	Checks.run_game!(io, { game: "tutorial/09-gamepad", suffix, log_dir, drive!: drive_gamepad! })?
	Checks.run_game!(io, { game: "tutorial/10-animation", suffix, log_dir, drive!: |bridge| drive_animation!(bridge, shot) })?
	Checks.run_game!(io, { game: "attach", suffix, log_dir, drive!: |bridge| drive_attach!(bridge, shot) })?
	Checks.run_game!(io, { game: "primitives", suffix, log_dir, drive!: |bridge| drive_primitives!(bridge, shot) })?
	Checks.run_game!(io, { game: "animation", suffix, log_dir, drive!: |bridge| drive_grounding!(bridge, shot) })?
	Checks.run_game!(io, { game: "pong", suffix, log_dir, drive!: drive_ui! })?
	Checks.run_game!(io, { game: "widgets", suffix, log_dir, drive!: |bridge| drive_widgets!(bridge, shot) })?
	Checks.run_game!(io, { game: "inventory", suffix, log_dir, drive!: |bridge| drive_inventory!(bridge, shot) })?
	Checks.run_game!(io, { game: "glow", suffix, log_dir, drive!: |bridge| drive_glow!(bridge, shot) })?
	check_import_cache!({ io, suffix, log_dir }, shot)?
	check_streaming!({ io, suffix, log_dir }, { window: Windowed, shots: Shots(shot) })?
	check_streaming!({ io, suffix, log_dir }, { window: Headless, shots: NoShots })?
	Ok({})
}

# The protocol of engine/bridge_ops.odin.
protocol : I64
protocol = 29

# examples/bridge-echo/main.roc
echo_button_id : I64
echo_button_id = 7

echo_menu_id : I64
echo_menu_id = 8

echo_log_id : I64
echo_log_id = 9

echo_button : Point
echo_button = { x: 884, y: 36 }

pip_id : I64
pip_id = 1

held_steps : U64
held_steps = 30

# examples/tutorial/03-moving/main.roc: speed 2.5 units a second, 120 steps a
# second, W walks along -z.
expected_dz : F64
expected_dz = -2.5 * 30 / 120

tolerance : F64
tolerance = 0.0001

window_width : U64
window_width = 960

window_height : U64
window_height = 540

# examples/tutorial/08-sound/main.roc: the Speaker ids, the door's Group id,
# and the place of the door's Speakers in the Group. With W held, Pip touches
# pickup 5 in step 27 (guide/bridge.md), so the game collects it in step 28.
music_speaker_id : I64
music_speaker_id = 1

hum_speaker_id : I64
hum_speaker_id = 2

creak_speaker_id : I64
creak_speaker_id = 3

door_group_id : I64
door_group_id = 2

door_speaker_at : JsonValue
door_speaker_at = json("{\"At\":{\"pos\":{\"x\":0,\"y\":0,\"z\":0},\"range\":10}}")

# Pip walks 2.5 / 120 units a step. After the first 30 steps of W, these legs
# take pickups 3, 6 and 7, and stop just short of pickup 4.
pickup_route : List({ key : Str, count : U64 })
pickup_route = [{ key: "W", count: 54 }, { key: "A", count: 96 }, { key: "S", count: 168 }, { key: "D", count: 190 }, { key: "W", count: 144 }]

# W then takes pickup 4, and the door starts to rise. A walks Pip to the middle
# of the doorway, and W pushes Pip into the door until it opens.
last_pickup_steps : U64
last_pickup_steps = 12

to_doorway_steps : U64
to_doorway_steps = 94

through_steps : U64
through_steps = 80

# examples/tutorial/source/make_sounds.py: the creak lasts 4 seconds.
creak_steps : F64
creak_steps = 4 * 120

# examples/tutorial/10-animation/main.roc: the walk time moves by dt x speed
# over the walk speed, and both speeds are 2.5, so it moves 1 s each second. D
# for 70 steps puts Pip mid-stride in the 1 s Walk Clip.
walk_steps : U64
walk_steps = 70

expected_walk_time : F64
expected_walk_time = 70 / 120

walk_tolerance : F64
walk_tolerance = 0.001

# Pip and the camera move between the still and the walk screenshots, so far
# more pixels than this change.
min_changed_pixels : U64
min_changed_pixels = 1000

# examples/attach/main.roc: the sphere lantern on Pip's right forearm is
# furthest back at step 30 of the 1 s Walk Clip and furthest forward half a
# Clip later.
attach_first_steps : U64
attach_first_steps = 30

attach_half_clip_steps : U64
attach_half_clip_steps = 60

min_lantern_pixels : U64
min_lantern_pixels = 20

min_lantern_move : F64
min_lantern_move = 15

# examples/primitives/main.roc: the Draw ids of the unit cylinder, the post and
# the disc, and the world points on each axis that the camera sees through its
# side or cap. The post is 3 tall, so the point above it shows the ground or
# the sky.
cylinder_mesh : I64
cylinder_mesh = 4

primitive_ids : List(I64)
primitive_ids = [4, 5, 6]

primitive_points : List({ name : Str, points : List(Checks.Vec3), is_tint : Rgb -> Bool })
primitive_points = [
	{ name: "unit cylinder", points: [{ x: 0.8, y: 0.3, z: 0 }, { x: 0.8, y: 0.7, z: 0 }], is_tint: is_yellow },
	{ name: "post", points: [{ x: 2.2, y: 0.5, z: 0 }, { x: 2.2, y: 1.5, z: 0 }, { x: 2.2, y: 2.8, z: 0 }], is_tint: is_green },
	{ name: "disc", points: [{ x: 0, y: 0.1, z: 1.6 }, { x: 0.5, y: 0.1, z: 1.6 }], is_tint: is_pale },
]

above_post : Checks.Vec3
above_post = { x: 2.2, y: 3.3, z: 0 }

# examples/animation/main.roc: Pip's Draw id and foot Joints. Walk is 1 s and
# the fade from Walk to Run takes 60 steps. The shoes show below the point 0.1
# above Pip's origin.
animation_pip_id : I64
animation_pip_id = 1

animation_feet : List(Str)
animation_feet = ["lower_leg.L", "lower_leg.R"]

stride_steps : U64
stride_steps = 120

half_fade_steps : U64
half_fade_steps = 30

shoe_top : Checks.Vec3
shoe_top = { x: 0, y: 0.1, z: 0 }

min_shoe_pixels : U64
min_shoe_pixels = 100

shoe_row_tolerance : I64
shoe_row_tolerance = 1

# examples/pong/main.roc: the scoreboard is the first root, a cell, a colon and
# a cell. Each cell is a Panel that holds the score as one Text.
scoreboard_texts : List(Str)
scoreboard_texts = ["0", ":", "0"]

# examples/widgets/main.roc: the ids, the accordion body and the points, in
# logical pixels of the 960 by 540 window. A button is 32 pixels high. The log
# is 108 high and shows six rows of 18. The thumb point is in the thumb while
# the log is at the bottom of 12 rows.
widgets_filter_id : I64
widgets_filter_id = 2

widgets_menu_id : I64
widgets_menu_id = 3

widgets_log_id : I64
widgets_log_id = 5

widgets_icon_id : I64
widgets_icon_id = 7

body_text : Str
body_text = "Tab moves the focus. Enter clicks."

add_point : Point
add_point = { x: 96, y: 32 }

filter_point : Point
filter_point = { x: 264, y: 32 }

# The menu's second item, Ready, at y 80 to 112, floats over the header at y 56
# to 88.
item_point : Point
item_point = { x: 264, y: 84 }

log_point : Point
log_point = { x: 200, y: 150 }

thumb_point : Point
thumb_point = { x: 432, y: 177 }

empty_point : Point
empty_point = { x: 480, y: 300 }

# The menu bar, at y 16 to 60. A menu opens at y 64.
edit_point : Point
edit_point = { x: 550, y: 38 }

view_point : Point
view_point = { x: 593, y: 38 }

# The View menu's item, at y 70 to 102, covers the last pixels of the icon
# Button, at y 24 to 72.
pictures_point : Point
pictures_point = { x: 744, y: 71 }

heart_point : Point
heart_point = { x: 749, y: 185 }

values_point : Point
values_point = { x: 612, y: 185 }

# The tree shows its rows from y 213, one every 36 pixels. The Bulb is the
# fourth.
bulb_point : Point
bulb_point = { x: 700, y: 338 }

# The x of the Values tab, with its y and z to the right.
number_point : Point
number_point = { x: 590, y: 248 }

name_id : I64
name_id = 53

name_point : Point
name_point = { x: 690, y: 303 }

tree_thumb_point : Point
tree_thumb_point = { x: 924, y: 230 }

widgets_tree_id : I64
widgets_tree_id = 40

# The lamp's Split, at x 16 to 436 and y 288 to 524. Its handle is at x 223 to
# 229, and the inner one at y 449 to 455. The slider is at x 28 to 211, with
# its thumb at x 111 to 127 for the first value, 50.
lit_id : I64
lit_id = 70

slider_id : I64
slider_id = 71

lit_point : Point
lit_point = { x: 60, y: 316 }

slider_thumb_point : Point
slider_thumb_point = { x: 119, y: 386 }

panes_point : Point
panes_point = { x: 226, y: 480 }

rows_point : Point
rows_point = { x: 332, y: 452 }

# The icon Button is 48 pixels square, first in the Images row at the top right.
icon_point : Point
icon_point = { x: 744, y: 48 }

# examples/glow/main.roc: the salvage block's Draw id. Its neon tubes are the
# only teal in the Scene, about 640 pixels at 960 by 540.
salvage_id : I64
salvage_id = 4

min_neon_pixels : U64
min_neon_pixels = 200

tube_id : I64
tube_id = 7

tube_orb_id : I64
tube_orb_id = 11

tube_half_length : F64
tube_half_length = 0.8

tube_radius : F64
tube_radius = 0.42

min_tube_blue_pixels : U64
min_tube_blue_pixels = 50

min_tube_wall_pixels : U64
min_tube_wall_pixels = 300

glass_floor_box : PixelBox
glass_floor_box = { left: 570, top: 355, right: 700, bottom: 390 }

max_glass_floor_loss : F64
max_glass_floor_loss = 5

# examples/glow/main.roc: the spark circles the panel once every 4 seconds. It
# is on the left of the panel at 2 seconds and on the right at 4.
panel_id : I64
panel_id = 5

spark_id : I64
spark_id = 6

half_turn_steps : U64
half_turn_steps = 2 * 120

# examples/glow/main.roc: T cycles the tone map in this order from Aces. The
# spark's light moves every step, so a step alone changes pixels; a tone map
# change must change this many times as many as one step does.
tone_maps : List(Str)
tone_maps = ["Aces", "AgX", "Neutral"]

min_tone_map_ratio : U64
min_tone_map_ratio = 10

# examples/glow/main.roc: the window's Draw id. B turns the bloom on and off.
# The ring runs from ring_inner to ring_outer logical pixels outside the
# window's face, clear of the panel on its left. Its mean brightness, from 0
# to 255, rises by about 47 with the bloom at 960 by 540, at 1x or 2x.
window_id : I64
window_id = 3

ring_inner : I64
ring_inner = 3

ring_outer : I64
ring_outer = 12

min_ring_gain : F64
min_ring_gain = 5

min_bloom_ratio : F64
min_bloom_ratio = 10

# A patch of floor in the left orb's pool of light, in logical pixels. It is
# lit, with a mean brightness of about 34, but is far from the orbs, the window
# and the neon. Its mean rises by about 0.6 with the bloom, from the faint edge
# of the left orb's halo, and by about 30 with a threshold of 0.
quiet_box : PixelBox
quiet_box = { left: 180, top: 370, right: 230, bottom: 410 }

min_quiet_brightness : F64
min_quiet_brightness = 15

max_quiet_gain : F64
max_quiet_gain = 2

# examples/glow/source/make_panel.py: the panel's face is 0.02 in front of its
# Draw pos. Each rib has a cosine profile, so its steepest lines are a quarter
# of its width each side of its crest. The samples stay near those lines and
# away from the rounded ends at y 0.3.
panel_face : F64
panel_face = 0.02

rib_centres : List(F64)
rib_centres = [-0.255, -0.085, 0.085, 0.255]

flank_offsets : List(F64)
flank_offsets = [0.2 * 0.13, 0.25 * 0.13, 0.3 * 0.13]

flank_ys : List(F64)
flank_ys = [-0.2, -0.15, -0.1, -0.05, 0, 0.05, 0.1, 0.15, 0.2]

# On a flat panel the two flanks of a rib differ by about 15 percent, from their
# distances to the spark.
min_flank_ratio : F64
min_flank_ratio = 1.5

# A logical or physical pixel.
Point : { x : I64, y : I64 }

# A pixel box: left and top are in it, right and bottom are not.
PixelBox : { left : I64, top : I64, right : I64, bottom : I64 }

Rgb : { r : F64, g : F64, b : F64 }

Side : [Left, Right]

drive_echo! = |bridge| {
	hello = send!(bridge, Hello({}))?
	check!(Checks.field(hello, ["protocol"])?.same_as(JsonValue.Int(protocol)), "hello: ${hello.to_compact_str()}")?

	check!(start_text!(bridge)? == Str.inspect({ args: no_args, saved: no_values, started: { unix_seconds: 0.I64, utc_offset_minutes: 0.I32 }, folder: "" }), "a Bridge run gets no saved values, a start time of 0 and no start folder")?

	tricky = "a \"q\"\n\tü"
	_ = send!(bridge, Tell({ port: "echo", message: "" }))?
	_ = send!(bridge, Tell({ port: "echo", message: tricky }))?
	echoed = Checks.field(send!(bridge, Step({}))?, ["commands"])?
	check!(echoed.same_as(JsonValue.Array([tell_command("echo", ""), tell_command("echo", tricky)])), "bridge-echo Tells both messages back in order: ${echoed.to_compact_str()}")?

	_ = send!(bridge, Tell({ port: "nobody", message: "lost" }))?
	dropped = Checks.field(send!(bridge, Step({}))?, ["commands"])?
	check!(dropped.same_as(JsonValue.Array([])), "a tell on a port that nobody Listens to is dropped: ${dropped.to_compact_str()}")?

	idle = Checks.field(send!(bridge, Step({}))?, ["commands"])?
	check!(idle.same_as(JsonValue.Array([])), "with nothing queued, nothing comes back: ${idle.to_compact_str()}")?

	_ = send!(bridge, hover(echo_button))?
	ui = Checks.field(send!(bridge, Scene)?, ["results", "ui"])?
	check!(Checks.field(ui, ["over"])?.same_as(ints([echo_button_id])), "the pointer is over the button: ${ui.to_compact_str()}")?
	want_scroll = json("[{\"id\":9,\"view\":{\"width\":200,\"height\":100},\"content\":{\"width\":200,\"height\":200}}]")
	check!(Checks.field(ui, ["scroll"])?.same_as(want_scroll), "the log lists its view and content sizes: ${ui.to_compact_str()}")?

	clicked = Checks.field(send!(bridge, point_step(echo_button, tap_left))?, ["commands"])?
	check!(clicked.same_as(JsonValue.Array([tell_command("click", echo_button_id.to_str())])), "a click on the button Tells click: ${clicked.to_compact_str()}")?

	_ = send!(bridge, hover({ x: 884, y: 75 }))?
	over_menu = Checks.field(send!(bridge, Scene)?, ["results", "ui", "over"])?
	check!(over_menu.same_as(ints([echo_menu_id])), "the menu floats under the button: ${over_menu.to_compact_str()}")?

	_ = send!(bridge, hover({ x: 100, y: 500 }))?
	over_log = Checks.field(send!(bridge, Scene)?, ["results", "ui", "over"])?
	check!(over_log.same_as(ints([echo_log_id])), "the pointer is over the log: ${over_log.to_compact_str()}")?

	_ = send!(bridge, Step({}))?
	over_nothing = Checks.field(send!(bridge, Scene)?, ["results", "ui", "over"])?
	check!(over_nothing.same_as(JsonValue.Array([])), "with no pointer, nothing is under it: ${over_nothing.to_compact_str()}")?

	check!(pick_at!(bridge, { x: 480, y: 270 })? == "1", "a click on the cube in the middle of the window picks it")?
	check!(pick_at!(bridge, { x: 900, y: 300 })? == "none", "a click on empty sky picks nothing")?

	drive_echo_text!(bridge)?
	drive_echo_devices!(bridge)?
	drive_echo_play!(bridge)?
	_ = send!(bridge, Quit)?
	Ok({})
}

# An Arg that is empty, or has a space, a quote or a backslash at its end,
# breaks a command line that does not quote it.
restart_args : List(Str)
restart_args = ["", "two words", "say \"hi\"", "C:\\a b\\", "é"]

# The path that the host gives for a folder that exists.
real_folder! = |folder| Ok(Path.canonicalize!(path_of(folder))?.display().drop_prefix("\\\\?\\"))

# Asks about each folder in one step. The next step has every answer.
check_folders! = |bridge, folder| {
	for name in ["project/assets", "files/src", "empty"] {
		Path.create_all!(path_of("${folder}/${name}"))?
	}
	found! = |name, holds| Ok(Str.inspect(Found({ real: real_folder!("${folder}/${name}")?, holds })))
	paths = ["${folder}/project", "${folder}/files/../project", "${folder}/files", "${folder}/empty", "${folder}/none", "project"]
	for path in paths {
		_ = send!(bridge, Tell({ port: "folder", message: path }))?
	}
	_ = send!(bridge, Step({}))?
	answers = tell_messages(commands_of(send!(bridge, Step({}))?)?, "folder")
	project = found!("project", Assets)?
	results = [project, project, found!("files", Files)?, found!("empty", Nothing)?, "Missing", "Failed(BadPath)"]
	want = paths.map2(results, |path, result| "${path} ${result}")
	check!(answers == want, "folders: the next step gets one answer for each path: ${Str.inspect(answers)}")
}

# A Bridge run opens no dialog. The game goes on until the Driver answers, and a
# second request in that time is refused.
check_choices! = |bridge, folder| {
	ask! = || {
		_ = send!(bridge, Tell({ port: "choose", message: "Open a project\n${folder}" }))?
		commands_of(send!(bridge, Step({}))?)
	}
	answer! = |step| Ok(tell_messages(commands_of(send!(bridge, Step(step))?)?, "choice"))
	first = ask!()?
	want = JsonValue.Object([member("ChooseFolder", JsonValue.Object([member("title", JsonValue.String("Open a project")), member("start", JsonValue.String(folder))]))])
	check!(first.any(|command| command.same_as(want)), "folder dialog: the step reply holds the ChooseFolder: ${list_text(first)}")?
	waiting = answer!({ count: 5 })?
	check!(waiting.is_empty(), "folder dialog: the game goes on with no answer: ${Str.inspect(waiting)}")?
	_ = ask!()?
	refused = answer!({})?
	check!(refused == ["Failed(AlreadyOpen)"], "folder dialog: a second request is refused: ${Str.inspect(refused)}")?
	chosen = answer!({ choice: Chosen(folder) })?
	check!(chosen == ["Chosen(${Str.inspect(folder)})"], "folder dialog: the game gets the chosen folder: ${Str.inspect(chosen)}")?
	_ = ask!()?
	cancelled = answer!({ choice: Cancelled })?
	check!(cancelled == ["Cancelled"], "folder dialog: the game gets a cancel: ${Str.inspect(cancelled)}")?
	_ = ask!()?
	missing = answer!({ choice: NotAvailable("no portal") })?
	check!(missing == ["Failed(NotAvailable(\"no portal\"))"], "folder dialog: the game gets the reason when there is no dialog: ${Str.inspect(missing)}")
}

# Saves two values, restarts bridge-echo on the same port with new Args, and
# reads both back from its init. On Windows the restarted game is not a child
# of this check, so the last step waits until the port is free.
check_restart! = |{ io, suffix, log_dir }| {
	port = (io.free_port!)()?
	store = "${log_dir}/store"
	started = { unix_seconds: 1_798_617_600.I64, utc_offset_minutes: -300.I32 }
	folder = log_dir
	drive! = |bridge| {
		_ = send!(bridge, Hello({}))?
		check!(start_text!(bridge)? == Str.inspect({ args: ["first"], saved: no_values, started, folder }), "restart: the first run gets its Args, no saved values and the start time and folder of the variables")?
		check_folders!(bridge, "${log_dir}/folders")?
		check_choices!(bridge, "${log_dir}/folders")?
		for text in ["recent\n/a b\n\"é\"", "../out\nold", "../out\nnew", "gone\n1"] {
			_ = send!(bridge, Tell({ port: "save", message: text }))?
		}
		_ = send!(bridge, Tell({ port: "remove", message: "gone" }))?
		_ = send!(bridge, Tell({ port: "save", message: "\nno key" }))?
		_ = send!(bridge, Step({}))?
		results = tell_messages(commands_of(send!(bridge, Step({}))?)?, "value")
		check!(results == ["recent Saved", "../out Saved", "../out Saved", "gone Saved", " Failed(BadKey)", "gone Removed"], "restart: the next step gets the result of each write: ${Str.inspect(results)}")?

		_ = send!(bridge, Tell({ port: "restart", message: Str.join_with(restart_args, "\n") }))?
		commands = commands_of(send!(bridge, Step({}))?)?
		want = JsonValue.Object([member("Restart", strings(restart_args))])
		check!(commands.any(|command| command.same_as(want)), "restart: the step reply holds the Restart: ${list_text(commands)}")
	}
	Checks.run!(
		{ ..io, free_port!: || Ok(port) },
		{
			label: "bridge-echo with a Store and a restart",
			binary: "examples/bridge-echo/bridge-echo${suffix}",
			dir: "examples/bridge-echo",
			args: ["first"],
			env: [{ name: "ROCCO_STORE", value: store }, { name: "ROCCO_START_TIME", value: "1798617600,-300" }, { name: "ROCCO_START_FOLDER", value: folder }],
			log: "${log_dir}/bridge-echo-restart.log",
			drive!: |bridge| {
				drive!(bridge)?
				again = reconnect!(io, port)?
				start = start_text!(again)
				_ = send!(again, Quit)?
				want = Str.inspect({ args: restart_args, saved: [{ key: "../out", value: "new" }, { key: "recent", value: "/a b\n\"é\"" }], started, folder })
				check!(start? == want, "restart: the second run gets the new Args and the saved values: ${start?}")
			},
		},
	)?
	names = names_in!("${store}/rocco-bridge-echo")?
	check!(names.len() == 2 and names.all(|name| name.contains("value-")), "restart: the Store holds one file for each value: ${Str.inspect(names)}")?
	wait_for_free_port!(io, port)
}

# Each run gets no Quit. Checks.run! closes the connection after drive!, and then
# waits for the game to exit with code 0.
check_ends_with_driver! = |{ io, suffix, log_dir }| {
	run! = |{ name, env, drive! }| Checks.run!(
		io,
		{
			label: "bridge-echo loses its Driver ${name}",
			binary: "examples/bridge-echo/bridge-echo${suffix}",
			dir: "examples/bridge-echo",
			args: no_args,
			env,
			log: "${log_dir}/bridge-echo-leave.log",
			drive!: |bridge| {
				hello = send!(bridge, Hello({ on_leave: RunEnds }))?
				check!(Checks.field(hello, ["ends_with_driver"])? == JsonValue.Bool(Bool.True), "hello with RunEnds: ${hello.to_compact_str()}")?
				drive!(bridge)
			},
		},
	)
	headless = [{ name: "ROCCO_HEADLESS", value: "1" }]
	run!({
		name: "in Lockstep",
		env: no_env,
		drive!: |_| Ok({}),
	})?
	run!({
		name: "while it plays",
		env: no_env,
		drive!: |bridge| send!(bridge, Play).map_ok(|_| {}),
	})?
	run!({
		name: "in a pause",
		env: no_env,
		drive!: |bridge| {
			_ = send!(bridge, Play)?
			_ = send!(bridge, Pause)?
			Ok({})
		},
	})?
	run!({
		name: "during a step request",
		env: no_env,
		drive!: start_long_step!,
	})?
	run!({
		name: "during a step request in Headless",
		env: headless,
		drive!: start_long_step!,
	})
}

# Reads no reply, so the check leaves while the steps still run.
start_long_step! : Driver.Bridge(conn) => Try({}, [WriteFailed(Str)])
start_long_step! = |bridge| {
	request = Driver.request_of(Step({ count: 1_000_000_000 })).to_compact_str()
	(bridge.io.write!)(bridge.conn, "${request}\n")?
	Ok({})
}

# Opens a copied project from the launcher, renames a Group, asks for another
# Prefab, goes back and opens the project again. Each Restart is a new run on the
# same port. The keys alone do it, so no step names a point of the layout.
check_launcher! = |{ io, suffix, log_dir }, shot| {
	port = (io.free_port!)()?
	Path.create_all!(path_of("${log_dir}/yard-project"))?
	project = real_folder!("${log_dir}/yard-project")?
	bare = "${log_dir}/no-project"
	store = "${log_dir}/editor-store"
	first_run = "Choose a folder that you have."
	yard = path_of("${project}/assets/prefabs/yard.json")
	Path.create_all!(path_of("${bare}/src"))?
	Path.copy_dir!(path_of("examples/prefabs/assets"), path_of("${project}/assets"))?

	tap! = |bridge, key| send!(bridge, Step({ tap: [key] }))
	texts! = |bridge| Ok(Str.join_with(ui_strings(widgets_ui!(bridge)?), " | "))
	shows! = |bridge, { words, what }| {
		texts = texts!(bridge)?
		check!(shows(texts, words), "launcher: ${what}: ${texts}")
	}
	# Reads the reply of the last step, steps on until the Restart, and gives the
	# Bridge of the run after it.
	next_run! = |bridge, { reply, args, what }| {
		want = JsonValue.Object([member("Restart", strings(args))])
		var $found = commands_of(reply)?.any(|command| command.same_as(want))
		var $steps = 0.U64
		while !$found and $steps < 10 {
			commands = commands_of(send!(bridge, Step({}))?)?
			$found = commands.any(|command| command.same_as(want))
			$steps = $steps + 1
		}
		check!($found, "launcher: ${what} restarts with ${Str.inspect(args)}")?
		again = reconnect!(io, port)?
		_ = send!(again, Step({ count: 3 }))?
		Ok(again)
	}
	# Clicks the first or the last item of the menu whose title has the focus.
	pick! = |bridge, way| {
		_ = tap!(bridge, "Enter")?
		_ = tap!(bridge, way)?
		tap!(bridge, "Enter")
	}

	drive! = |first| {
		_ = send!(first, Hello({}))?
		_ = send!(first, Step({ count: 3 }))?
		shows!(first, { words: first_run, what: "with nothing saved, the first run offers a path" })?
		_ = tap!(first, "Tab")?
		_ = tap!(first, "Enter")?
		asked = commands_of(tap!(first, "Enter")?)?
		check!(list_text(asked).contains("ChooseFolder"), "launcher: Enter in the Open project form opens the folder dialog: ${list_text(asked)}")?
		shows!(first, { words: "Choosing ...", what: "the button says that the dialog is open" })?
		again_asked = commands_of(tap!(first, "Enter")?)?
		check!(again_asked.is_empty(), "launcher: a second Enter opens no second dialog: ${list_text(again_asked)}")?
		_ = send!(first, Step({ choice: NotAvailable("no portal") }))?
		shows!(first, { words: "There is no folder dialog: no portal.", what: "with no dialog, the form points to the path" })?
		_ = send!(first, Screenshot(beside(shot, "-launcher-no-dialog")))?
		_ = send!(first, Step({ text: bare }))?
		_ = tap!(first, "Enter")?
		_ = send!(first, Step({}))?
		shows!(first, { words: "has no assets folder", what: "a folder with no assets says so and does not open" })?
		_ = send!(first, Step({ held: ["LeftShift"], tap: ["Tab"] }))?
		_ = tap!(first, "Enter")?
		cancelled = commands_of(send!(first, Step({ choice: Cancelled }))?)?
		check!(cancelled.is_empty(), "launcher: a cancelled dialog asks for nothing: ${list_text(cancelled)}")?
		shows!(first, { words: "${bare} | ", what: "a cancelled dialog keeps the path" })?
		_ = tap!(first, "Enter")?
		opened = send!(first, Step({ choice: Chosen("${bare}/../yard-project") }))?

		folder = next_run!(first, { reply: opened, args: [project], what: "a chosen project" })?
		shows!(folder, { words: "PREFABS | tree | yard", what: "a folder alone lists its Prefabs" })?
		_ = tap!(folder, "Right")?
		_ = tap!(folder, "Enter")?
		_ = send!(folder, Step({ count: 3 }))?
		shows!(folder, { words: "Trees", what: "the picked Prefab opens" })?
		shows!(folder, { words: "MISSING | mesh/lantern", what: "the Assets Pane shows a name that the project lacks" })?
		for key in ["Tab", "Tab", "Tab", "Tab", "Down", "Tab"] {
			_ = tap!(folder, key)?
		}
		_ = send!(folder, Step({ text: "Grove" }))?
		_ = tap!(folder, "Enter")?
		shows!(folder, { words: "Unsaved", what: "a new name of a Group is unsaved" })?
		_ = send!(folder, Step({ held: ["LeftControl"], tap: ["F"] }))?
		_ = send!(folder, Step({ text: "tree" }))?
		_ = tap!(folder, "Enter")?
		shows!(folder, { words: "tree opens in its place.", what: "another Prefab asks before it drops the edit" })?
		_ = tap!(folder, "Escape")?
		_ = tap!(folder, "Tab")?
		_ = pick!(folder, "Down")?
		shows!(folder, { words: "Save yard?", what: "the way back asks before it drops the edit" })?
		_ = send!(folder, Screenshot(beside(shot, "-launcher-question")))?
		saved = tap!(folder, "Enter")?

		list = next_run!(folder, { reply: saved, args: no_args, what: "Save and leave" })?
		check!(Path.read_utf8!(yard)?.contains("\"Grove\""), "launcher: the Prefab file has the new name")?
		shows!(list, { words: "yard-project", what: "the project is in the list" })?
		_ = send!(list, Screenshot(beside(shot, "-launcher-list")))?
		recent = tap!(list, "Enter")?

		again = next_run!(list, { reply: recent, args: [project, "prefab/yard"], what: "Enter on the recent project" })?
		shows!(again, { words: "Grove", what: "the last Prefab opens with the saved name" })?
		_ = send!(again, Step({ count: 12 }))?
		pictures = Checks.items_at(send!(again, Scene)?, ["results", "ui", "drawn"])?
		check!(pictures.len() == 3, "launcher: the Assets Pane has a picture of both Prefabs and the preview: ${Str.inspect(pictures.map(|id| id.to_compact_str()))}")?
		for key in ["Tab", "Tab", "Tab"] {
			_ = tap!(again, key)?
		}
		light = commands_of(pick!(again, "Up")?)?
		check!(list_text(light).contains("SaveValue"), "launcher: the light UI theme goes to the Store: ${list_text(light)}")?
		for _tab in [1, 2] {
			_ = send!(again, Step({ held: ["LeftShift"], tap: ["Tab"] }))?
		}
		left = pick!(again, "Down")?

		last = next_run!(again, { reply: left, args: no_args, what: "the way back with nothing unsaved" })?
		Path.delete_all!(path_of(project))?
		_ = tap!(last, "Enter")?
		_ = send!(last, Step({}))?
		shows!(last, { words: "Missing", what: "a project whose folder is gone says so" })?
		_ = send!(last, Screenshot(beside(shot, "-launcher-missing")))?
		_ = tap!(last, "Delete")?
		_ = send!(last, Step({}))?
		shows!(last, { words: first_run, what: "a remove empties the list" })?
		_ = send!(last, Quit)?
		Ok({})
	}
	Checks.run!(
		{ ..io, free_port!: || Ok(port) },
		{
			label: "the Editor's launcher with a Store",
			binary: "editor/app/editor${suffix}",
			dir: "editor/app",
			args: no_args,
			env: [{ name: "ROCCO_STORE", value: store }, { name: "ROCCO_START_TIME", value: "1798617600,-300" }],
			log: "${log_dir}/launcher.log",
			drive!,
		},
	)?
	names = names_in!("${store}/rocco-editor")?
	check!(names == ["value-theme"], "launcher: the Store keeps the UI theme and no removed project: ${Str.inspect(names)}")?
	wait_for_free_port!(io, port)?
	check_relative_project!({ io, suffix, log_dir })?
	check_project_starts!({ io, suffix, log_dir }, shot)?
	check_new_project!({ io, suffix, log_dir }, shot)?
	check_window_close!({ io, suffix, log_dir }, shot)
}

names_in! = |folder| Ok(Path.list!(path_of(folder))?.map(|path| path.filename().map_ok(Path.display) ?? ""))

# The values in a Store of the Editor whose key starts with a text.
store_values! = |store, start| {
	var $values = []
	for path in Path.list!(path_of("${store}/rocco-editor"))? {
		if path.display().contains("value-${start}") {
			$values = $values.append(Path.read_utf8!(path)?)
		}
	}
	Ok($values)
}

# Opens a project by a relative path and looks for its real path in the Store.
check_relative_project! = |{ io, suffix, log_dir }| {
	store = "${log_dir}/relative-store"
	start = Env.cwd!()?.join("editor").join("app")
	Checks.run!(
		io,
		{
			label: "the Editor with a relative project",
			binary: "editor/app/editor${suffix}",
			dir: "editor/app",
			args: ["../../examples/pong/../prefabs", "prefab/yard"],
			env: [{ name: "ROCCO_STORE", value: store }, { name: "ROCCO_START_FOLDER", value: start.display() }],
			log: "${log_dir}/relative-project.log",
			drive!: |bridge| {
				_ = send!(bridge, Hello({}))?
				_ = send!(bridge, Step({ count: 5 }))?
				_ = send!(bridge, Quit)?
				Ok({})
			},
		},
	)?
	values = store_values!(store, "project-")?
	real = Json.to_str(real_folder!("examples/prefabs")?)
	check!(values.len() == 1 and values.all(|value| value.contains(real)), "relative project: the Store keeps ${real}: ${Str.inspect(values)}")
}

# Starts the Editor three times with one Store: with a good Prefab, with one that
# does not load by another path of the project, and with an argument too many.
check_project_starts! = |{ io, suffix, log_dir }, shot| {
	store = "${log_dir}/starts-store"
	games = "${log_dir}/starts"
	Path.create_all!(path_of("${games}/yard"))?
	Path.copy_dir!(path_of("examples/prefabs/assets"), path_of("${games}/yard/assets"))?
	Path.write_utf8!(path_of("${games}/yard/assets/prefabs/broken.json"), "{ not JSON")?
	run! = |{ name, args, drive! }| {
		Checks.run!(
			io,
			{
				label: "the Editor with ${name}",
				binary: "editor/app/editor${suffix}",
				dir: "editor/app",
				args,
				env: [{ name: "ROCCO_STORE", value: store }],
				log: "${log_dir}/starts.log",
				drive!: |bridge| {
					_ = send!(bridge, Hello({}))?
					_ = send!(bridge, Step({ count: 40 }))?
					drive!(bridge, Str.join_with(ui_strings(widgets_ui!(bridge)?), " | "))?
					_ = send!(bridge, Quit)?
					Ok({})
				},
			},
		)?
		values = store_values!(store, "project-")?
		real = Json.to_str(real_folder!("${games}/yard")?)
		check!(values.len() == 1 and values.all(|value| value.contains(real)), "starts: after ${name}, the Store has the project once: ${Str.inspect(values)}")?
		lasts = store_values!(store, "prefab-")?
		check!(lasts == ["prefab/yard"], "starts: after ${name}, the last Prefab is the yard: ${Str.inspect(lasts)}")
	}
	run!({ name: "a Prefab", args: ["${games}/yard", "prefab/yard"], drive!: |_, texts| check!(shows(texts, "Trees"), "starts: the yard is open: ${texts}") })?
	run!({
		name: "a Prefab that does not load",
		args: ["${games}/yard/assets/../../yard", "prefab/broken"],
		drive!: |bridge, texts| {
			check!(shows(texts, "Cannot open prefab/broken"), "starts: the Editor says that the Prefab does not open: ${texts}")?
			check!(shows(texts, "This Prefab did not load."), "starts: the preview says that the Prefab did not load: ${texts}")?
			_ = send!(bridge, Screenshot(beside(shot, "-broken-prefab")))?
			drawn = Checks.items_at(send!(bridge, Scene)?, ["results", "ui", "drawn"])?
			check!(drawn.len() == 2, "starts: the two other Prefabs have a picture: ${Str.inspect(drawn.map(|id| id.to_compact_str()))}")
		},
	})?
	run!({
		name: "an argument too many",
		args: ["${games}/yard", "prefab/tree", "prefab/yard"],
		drive!: |_, texts| check!(shows(texts, "takes two arguments") and shows(texts, "Open project") and !shows(texts, "PREFABS"), "starts: a refused start opens the launcher: ${texts}"),
	})
}

# Closes the window of the Editor in three runs: with nothing unsaved, and with an
# unsaved name that it drops, cannot save and saves.
check_window_close! = |{ io, suffix, log_dir }, shot| {
	project = "${log_dir}/close-project"
	prefabs = "${project}/assets/prefabs"
	Path.create_all!(path_of(project))?
	Path.copy_dir!(path_of("examples/prefabs/assets"), path_of("${project}/assets"))?
	tap! = |bridge, key| send!(bridge, Step({ tap: [key] }))
	texts! = |bridge| Ok(Str.join_with(ui_strings(widgets_ui!(bridge)?), " | "))
	shows! = |bridge, { words, what }| {
		texts = texts!(bridge)?
		check!(shows(texts, words), "close: ${what}: ${texts}")
	}
	close! = |bridge, { is_held, what }| {
		reply = send!(bridge, Close)?
		check!(Checks.field(reply, ["held"])? == JsonValue.Bool(is_held), "close: ${what}: ${reply.to_compact_str()}")
	}
	# The name of the first Group of the yard is unsaved, and a close asks.
	ask! = |bridge| {
		for key in ["Tab", "Tab", "Tab", "Tab", "Down", "Tab"] {
			_ = tap!(bridge, key)?
		}
		_ = send!(bridge, Step({ text: "Grove" }))?
		_ = tap!(bridge, "Enter")?
		shows!(bridge, { words: "Unsaved", what: "a new name of a Group is unsaved" })?
		close!(bridge, { is_held: True, what: "an unsaved edit holds the close" })?
		_ = send!(bridge, Step({}))?
		shows!(bridge, { words: "The window closes. | Save and close | Drop the edits | Stay", what: "the Editor asks" })
	}
	quits! = |reply, what| {
		commands = commands_of(reply)?
		check!(commands.contains(JsonValue.String("Quit")), "close: ${what} quits: ${list_text(commands)}")
	}
	run! = |{ name, drive! }| Checks.run!(
		io,
		{
			label: "the Editor closes its window with ${name}",
			binary: "editor/app/editor${suffix}",
			dir: "editor/app",
			args: [project, "prefab/yard"],
			env: [{ name: "ROCCO_STORE", value: "${log_dir}/close-store" }],
			log: "${log_dir}/close.log",
			drive!: |bridge| {
				_ = send!(bridge, Hello({}))?
				_ = send!(bridge, Step({ count: 5 }))?
				drive!(bridge)
			},
		},
	)
	run!({ name: "nothing unsaved", drive!: |bridge| close!(bridge, { is_held: False, what: "with nothing unsaved the window closes at once" }) })?
	run!({
		name: "an edit that it drops",
		drive!: |bridge| {
			ask!(bridge)?
			_ = send!(bridge, Screenshot(beside(shot, "-close-question")))?
			close!(bridge, { is_held: True, what: "a second close is held too" })?
			_ = send!(bridge, Step({}))?
			shows!(bridge, { words: "Drop the edits", what: "a second close leaves the question open" })?
			_ = tap!(bridge, "Tab")?
			quits!(tap!(bridge, "Enter")?, "Drop the edits")
		},
	})?
	kept = Path.read_utf8!(path_of("${prefabs}/yard.json"))?
	check!(!kept.contains("\"Grove\""), "close: the dropped name is not in the file")?
	run!({
		name: "a save that fails and one that works",
		drive!: |bridge| {
			ask!(bridge)?
			# The host cannot read the file, so the save fails.
			Path.write_utf8!(path_of("${prefabs}/yard.json"), "{ not JSON")?
			_ = tap!(bridge, "Enter")?
			_ = send!(bridge, Step({}))?
			shows!(bridge, { words: "Not saved.", what: "a failed save keeps the window and says why" })?
			Path.write_utf8!(path_of("${prefabs}/yard.json"), kept)?
			close!(bridge, { is_held: True, what: "the edit is still unsaved" })?
			_ = send!(bridge, Step({}))?
			_ = tap!(bridge, "Enter")?
			quits!(send!(bridge, Step({}))?, "Save and close")
		},
	})?
	check!(Path.read_utf8!(path_of("${prefabs}/yard.json"))?.contains("\"Grove\""), "close: the file has the saved name")
}

# Fills in the New project form. The folder of the check has the name of a real
# project in it, so the first try must change nothing.
check_new_project! = |{ io, suffix, log_dir }, shot| {
	port = (io.free_port!)()?
	games = "${log_dir}/new-games"
	taken = path_of("${games}/orchard")
	made = "${games}/orchard-run"
	Path.create_all!(taken)?
	Path.write_utf8!(taken.join("notes.txt"), "mine")?
	before = Project.tree!(taken)?

	tap! = |bridge, key| send!(bridge, Step({ tap: [key] }))
	shows! = |bridge, { words, what }| {
		texts = Str.join_with(ui_strings(widgets_ui!(bridge)?), " | ")
		check!(shows(texts, words), "new project: ${what}: ${texts}")
	}
	drive! = |first| {
		_ = send!(first, Hello({}))?
		_ = send!(first, Step({ count: 3 }))?
		_ = tap!(first, "Enter")?
		_ = send!(first, Step({ text: "Orchard" }))?
		_ = tap!(first, "Tab")?
		_ = send!(first, Step({ text: "/nowhere" }))?
		_ = tap!(first, "Tab")?
		_ = tap!(first, "Enter")?
		_ = send!(first, Step({ choice: Chosen(games) }))?
		shows!(first, { words: "Orchard | ", what: "a chosen parent folder keeps the name" })?
		for _tab in [1, 2] {
			_ = send!(first, Step({ held: ["LeftShift"], tap: ["Tab"] }))?
		}
		_ = send!(first, Screenshot(beside(shot, "-launcher-new")))?
		_ = tap!(first, "Enter")?
		_ = send!(first, Step({}))?
		shows!(first, { words: "has files in it", what: "a folder with a file is refused" })?
		_ = send!(first, Screenshot(beside(shot, "-launcher-new-refused")))?
		check!(Project.tree!(taken)? == before, "new project: the refused folder stays as it was")?
		_ = send!(first, Step({ text: "Orchard Run" }))?
		_ = tap!(first, "Enter")?
		want = JsonValue.Object([member("Restart", strings([made, "prefab/start"]))])
		commands = commands_of(send!(first, Step({}))?)?
		# The Editor writes the path in the way of the system.
		is_new = list_text(commands).replace_each("\\\\", "/") == list_text([want]).replace_each("\\\\", "/")
		check!(is_new, "new project: the Editor restarts on the new project: ${list_text(commands)}")?
		again = reconnect!(io, port)?
		_ = send!(again, Step({ count: 3 }))?
		shows!(again, { words: "Oak", what: "the starting Prefab is open" })?
		_ = send!(again, Screenshot(beside(shot, "-launcher-new-opened")))?
		_ = send!(again, Quit)?
		Ok({})
	}
	Checks.run!(
		{ ..io, free_port!: || Ok(port) },
		{
			label: "the Editor makes a new project",
			binary: "editor/app/editor${suffix}",
			dir: "editor/app",
			args: no_args,
			env: [{ name: "ROCCO_STORE", value: "${log_dir}/new-store" }, { name: "ROCCO_START_FOLDER", value: games }],
			log: "${log_dir}/new-project.log",
			drive!,
		},
	)?
	tool = Project.make!({ folder: "${games}/by-tool", name: Name("Orchard Run"), engine: Released })
	check!(tool.is_ok(), "new project: tools.roc project new: ${Str.inspect(tool)}")?
	same = Project.tree!(path_of(made))? == Project.tree!(path_of("${games}/by-tool"))?
	check!(same, "new project: the Editor and tools.roc project new make the same files")?
	left = names_in!(games)?.sort_with(Text.compare)
	check!(left == ["by-tool", "orchard", "orchard-run"], "new project: nothing else is left in the parent folder: ${Str.inspect(left)}")
}

no_values : List({ key : Str, value : Str })
no_values = []

no_args : List(Str)
no_args = []

no_env : List(Checks.EnvVar)
no_env = []

start_text! = |bridge| {
	_ = send!(bridge, Tell({ port: "start", message: "" }))?
	messages = tell_messages(commands_of(send!(bridge, Step({}))?)?, "start")
	Ok(messages.first() ?? "bridge-echo Told no start")
}

# The first game can still take a connection while it closes, so a try counts
# only when hello gets its reply.
reconnect! = |io, port| {
	deadline = (io.driver.now_millis!)() + 60_000
	while Bool.True {
		answer = match Driver.connect!(io.driver, { port, wait_millis: 0 }) {
			Ok(bridge) => send!(bridge, Hello({})).map_ok(|_| bridge).map_err(|problem| Str.inspect(problem))
			Err(problem) => Err(Str.inspect(problem))
		}
		match answer {
			Ok(bridge) => {
				return Ok(bridge)
			}
			Err(why) => {
				if (io.driver.now_millis!)() >= deadline {
					return Err(GaveUp("the restarted game did not answer: ${why}"))
				}
				(io.driver.sleep_millis!)(100)
			}
		}
	}
}

wait_for_free_port! = |io, port| {
	deadline = (io.driver.now_millis!)() + 60_000
	while Bool.True {
		match Driver.connect!(io.driver, { port, wait_millis: 0 }) {
			Err(_) => {
				return check!(Bool.True, "restart: no game is left on the port")
			}
			Ok(_) => {
				if (io.driver.now_millis!)() >= deadline {
					return check!(Bool.False, "restart: a game is left on the port")
				}
				(io.driver.sleep_millis!)(100)
			}
		}
	}
}

# bridge-echo casts its rays in the Scene of the click step, so the pick Tell
# arrives one step later. The cube is a Collider and a Draw with one id, so the
# DrawRay gives the same answer.
pick_at! = |bridge, point| {
	_ = send!(bridge, hover(point))?
	clicked = commands_of(send!(bridge, point_step(point, tap_left))?)?
	check!(clicked.is_empty(), "the click step Tells nothing yet: ${list_text(clicked)}")?
	commands = commands_of(send!(bridge, Step({}))?)?
	picks = tell_messages(commands, "pick")
	check!(picks.len() == 1, "one pick Tell after the click: ${Str.inspect(picks)}")?
	pick = picks.first() ?? ""
	meshes = tell_messages(commands, "mesh")
	check!(meshes == picks, "the DrawRay finds what the Raycast finds: ${Str.inspect(meshes)}")?
	log = JsonValue.Object([member("Log", JsonValue.String("picked ${pick}"))])
	check!(commands.any(|command| command.same_as(log)), "the step reply carries the pick Log: ${list_text(commands)}")?
	Ok(pick)
}

# The step reply holds each Copy, and the system clipboard keeps its text.
drive_echo_text! = |bridge| {
	typed = commands_of(send!(bridge, Step({ text: "hé 😀", paste: Paste("a\n\"日本\"") }))?)?
	check!(tell_messages(typed, "typed") == ["hé 😀"], "typed text reaches the game: ${list_text(typed)}")?
	check!(tell_messages(typed, "paste") == ["a\n\"日本\""], "a paste reaches the game: ${list_text(typed)}")?
	after = commands_of(send!(bridge, Step({}))?)?
	check!(after.is_empty(), "the next step gets no text: ${list_text(after)}")?

	large = commands_of(send!(bridge, Step({ paste: Paste("a".repeat(65_537)) }))?)?
	check!(tell_messages(large, "paste") == ["too large"], "a paste past the limit is reported and not cut")?

	copied = commands_of(send!(bridge, Step({ held: ["LeftControl"], tap: ["C"] }))?)?
	check!(copied == [JsonValue.Object([member("Copy", JsonValue.String("a \"q\"\n\tü"))])], "Ctrl+C copies the HUD text: ${list_text(copied)}")?
	result = commands_of(send!(bridge, Step({}))?)?
	check!(tell_messages(result, "copy") == ["Copied"], "the next step gets the result of the copy: ${list_text(result)}")
}

real_click : List(JsonValue)
real_click = [json("{\"type\":\"mouse_down\",\"button\":\"Left\"}"), json("{\"type\":\"mouse_up\",\"button\":\"Left\"}")]

# inject feeds the real devices, as the window does, so the click goes through
# the merge with no OS input.
drive_echo_devices! = |bridge| {
	hello = send!(bridge, Hello({ devices: DevicesOn }))?
	devices_on = Checks.field(hello, ["protocol"])?.same_as(JsonValue.Int(protocol)) and Checks.field(hello, ["devices"])? == JsonValue.Bool(Bool.True)
	check!(devices_on, "hello with devices: ${hello.to_compact_str()}")?

	_ = send!(bridge, Inject([json("{\"type\":\"mouse_move\",\"x\":884,\"y\":36}")]))?
	_ = send!(bridge, Step({}))?
	over = Checks.field(send!(bridge, Scene)?, ["results", "ui", "over"])?
	check!(over.same_as(ints([echo_button_id])), "the real pointer passes through to the button: ${over.to_compact_str()}")?

	_ = send!(bridge, Inject(real_click))?
	clicked = Checks.field(send!(bridge, Step({}))?, ["commands"])?
	check!(clicked.same_as(JsonValue.Array([tell_command("click", echo_button_id.to_str())])), "a real click on the button Tells click: ${clicked.to_compact_str()}")?

	words = [json("{\"type\":\"text\",\"text\":\"real é\"}"), json("{\"type\":\"paste\",\"text\":\"real paste\"}")]
	_ = send!(bridge, Inject(words))?
	merged = commands_of(send!(bridge, Step({ text: "asked, " }))?)?
	check!(tell_messages(merged, "typed") == ["asked, real é"] and tell_messages(merged, "paste") == ["real paste"], "the real text and paste reach the game: ${list_text(merged)}")?

	_ = send!(bridge, Inject(real_click))?
	plain = send!(bridge, Hello({}))?
	check!(Checks.field(plain, ["devices"])? == JsonValue.Bool(Bool.False), "hello without devices turns them off: ${plain.to_compact_str()}")?
	lost = Checks.field(send!(bridge, Step({}))?, ["commands"])?
	check!(lost.same_as(JsonValue.Array([])), "with devices off, the real click does not reach the game: ${lost.to_compact_str()}")?

	match Driver.send!(bridge, Inject(real_click.take_first(1))) {
		Err(Refused(reply)) => {
			error = text_at(reply.value, ["error"]) ?? ""
			check!(error == "inject needs devices on in hello", "inject with devices off: ${error}")
		}

		Ok(_) => check!(Bool.False, "inject with devices off must fail")
		Err(other) => Err(other)
	}
}

# The pointer still points at the button, as the click before this shows.
drive_echo_play! = |bridge| {
	step_hz = Checks.number_at(send!(bridge, Hello({ devices: DevicesOn }))?, ["step_hz"])?
	now_millis! = BridgeIo.io.now_millis!
	before = Checks.number_at(send!(bridge, Play)?, ["steps"])?
	start = now_millis!()
	Sleep.millis!(2000)?
	after = Checks.number_at(send!(bridge, Pause)?, ["steps"])?
	# A slow frame at each end moves the count, so a quarter off is fine.
	speed = (after - before) * 1000 / ((now_millis!() - start).to_f64() * step_hz)
	check!(speed > 0.75 and speed < 1.25, "the run plays at its normal speed with no step request: ${speed.to_str()} times")?

	_ = send!(bridge, Inject(real_click))?
	paused = send!(bridge, Step({}))?
	check!(Checks.number_at(paused, ["steps"])? == after + 1 and commands_of(paused)?.is_empty(), "a step in the pause drops the real click: ${paused.to_compact_str()}")
}

drive_moving! = |bridge, out| {
	hello = send!(bridge, Hello({}))?
	check!(Checks.number_at(hello, ["step_hz"])? == 120 and Checks.field(hello, ["headless"])? == JsonValue.Bool(Bool.False), "hello: ${hello.to_compact_str()}")?

	before = pip_pos(send!(bridge, Scene)?)?
	stepped = send!(bridge, Step({ count: held_steps, held: ["W"] }))?
	steps = Checks.number_at(stepped, ["steps"])?
	check!(steps == Checks.number_at(hello, ["steps"])? + held_steps.to_f64(), "step ran ${held_steps.to_str()} steps, steps is now ${steps.to_str()}")?
	loaded = Checks.items_at(stepped, ["loaded"])?
	check!(loaded == [JsonValue.String("pip")], "the Load from init fires loaded in the first step: ${list_text(loaded)}")?
	after_reply = send!(bridge, Scene)?
	scene_steps = Checks.number_at(after_reply, ["steps"])?
	check!(scene_steps == steps, "scene is from step ${scene_steps.to_str()}")?
	after = pip_pos(after_reply)?
	dz = after.z - before.z
	check!((dz - expected_dz).abs() < tolerance, "Pip moved ${dz.to_str()} along z, expected ${expected_dz.to_str()}")?
	check!(after.x == before.x and after.y == before.y, "Pip stayed at x ${after.x.to_str()}, y ${after.y.to_str()}")?

	shot = send!(bridge, Screenshot(out))?
	_ = check_screenshot!({ shot, path: out, label: "PNG" })?
	_ = send!(bridge, Quit)?
	Ok({})
}

# physical is logical times the display scale: 1 under xvfb, 1 or 2 on a Mac.
check_screenshot! = |{ shot, path, label }| {
	logical = Checks.field(shot, ["logical"])?
	check!(logical.same_as(ints([window_width.to_i64_wrap(), window_height.to_i64_wrap()])), "screenshot logical size ${logical.to_compact_str()}")?
	size = Driver.png_size(Path.read_bytes!(path_of(path))?)?
	physical = Checks.field(shot, ["physical"])?
	check!(ints([size.width.to_i64_wrap(), size.height.to_i64_wrap()]).same_as(physical), "${label} size ${size.width.to_str()}x${size.height.to_str()} is the physical size ${physical.to_compact_str()}")?
	Ok(size)
}

drive_sound! = |bridge| {
	_ = send!(bridge, Hello({}))?
	# The Sounds load at the top of the first step's frame.
	_ = send!(bridge, Step({}))?

	scene = Checks.field(send!(bridge, Scene)?, ["scene"])?
	root = speakers_in(Checks.items_at(scene, ["nodes"])?)
	check!(root.map(id_of) == [music_speaker_id], "the root Speaker is the music: ${list_text(root)}")?
	music = root.first() ?? JsonValue.Null
	music_sound = Checks.number_at(music, ["sound"])?
	check!(music_sound != 0 and Checks.field(music, ["at"])? == JsonValue.String("Here"), "the music plays Here: ${music.to_compact_str()}")?
	door = door_speakers(scene)?
	check!(door.map(id_of) == [hum_speaker_id], "the door's Group holds the hum and no creak: ${list_text(door)}")?
	hum = door.first() ?? JsonValue.Null
	hum_sound = Checks.number_at(hum, ["sound"])?
	check!(hum_sound != 0 and Checks.field(hum, ["at"])?.same_as(door_speaker_at), "the hum plays at the centre of the door's Group: ${hum.to_compact_str()}")?

	stepped = send!(bridge, Step({ count: held_steps, held: ["W"] }))?
	commands = commands_of(stepped)?
	plays = commands.keep_oks(|command| command.get("Play"))
	check!(plays.len() == 1, "one Play in ${held_steps.to_str()} steps, commands ${list_text(commands)}")?
	play = plays.first() ?? JsonValue.Null
	play_sound = Checks.number_at(play, ["sound"])?
	check!(![0, music_sound, hum_sound].contains(play_sound), "the Play has the blip's Sound id ${play_sound.to_str()}")?
	is_plain_play = Checks.number_at(play, ["gain"])? == 1 and Checks.number_at(play, ["pitch"])? == 1 and Checks.field(play, ["at"])? == JsonValue.String("Here")
	check!(is_plain_play, "the Play is Sound.play: ${play.to_compact_str()}")?

	for leg in pickup_route {
		_ = send!(bridge, Step({ count: leg.count, held: [leg.key] }))?
	}
	shut = send!(bridge, Scene)?
	check!(ui_strings(Checks.items_at(shut, ["scene", "ui"])?).contains("Pickups: 4 / 5"), "Pip took four pickups")?
	check!(door_speakers(Checks.field(shut, ["scene"])?)?.map(id_of) == [hum_speaker_id], "the door is shut, so there is no creak")?

	_ = send!(bridge, Step({ count: last_pickup_steps, held: ["W"] }))?
	rising = door_speakers(Checks.field(send!(bridge, Scene)?, ["scene"])?)?
	check!(rising.map(id_of) == [hum_speaker_id, creak_speaker_id], "the door rises with the hum and the creak in its Group: ${list_text(rising)}")?
	creak = rising.get(1) ?? JsonValue.Null
	creak_sound = Checks.number_at(creak, ["sound"])?
	check!(![0, music_sound, hum_sound, play_sound].contains(creak_sound), "the creak has its own Sound id ${creak_sound.to_str()}")?
	check!(Checks.field(creak, ["repeat"])? == JsonValue.String("Once") and Checks.field(creak, ["at"])?.same_as(door_speaker_at), "the creak plays once at the door: ${creak.to_compact_str()}")?

	_ = send!(bridge, Step({ count: to_doorway_steps, held: ["A"] }))?
	_ = send!(bridge, Step({ count: through_steps, held: ["W"] }))?
	won = send!(bridge, Scene)?
	check!(ui_strings(Checks.items_at(won, ["scene", "ui"])?).contains("You win! Press Escape to quit."), "Pip walked through the open door")?
	check!(door_speakers(Checks.field(won, ["scene"])?)?.is_empty(), "the creak left the door's Group, after the hum")?
	elapsed = Checks.number_at(won, ["steps"])? - Checks.number_at(shut, ["steps"])?
	check!(elapsed < creak_steps, "Pip walked through less than ${elapsed.to_str()} steps after the creak started, before it ended")?

	_ = send!(bridge, Quit)?
	Ok({})
}

drive_gamepad! = |bridge| {
	_ = send!(bridge, Hello({}))?

	before = pip_pos(send!(bridge, Scene)?)?
	_ = send!(bridge, Step({ count: held_steps, gamepads: [json("{\"slot\":0,\"left_stick\":[0.0,0.5]}")] }))?
	after_reply = send!(bridge, Scene)?
	after = pip_pos(after_reply)?
	dz = after.z - before.z
	half_stick_dz = expected_dz / 2
	check!((dz - half_stick_dz).abs() < tolerance, "the stick halfway up moved Pip ${dz.to_str()} along z, expected ${half_stick_dz.to_str()}")?
	check!(after.x == before.x, "Pip stayed at x ${after.x.to_str()}")?

	stepped = send!(bridge, Step({ count: 10, gamepads: [json("{\"slot\":0,\"tap\":[\"Start\"]}")] }))?
	commands = Checks.field(stepped, ["commands"])?
	check!(commands.same_as(JsonValue.Array([JsonValue.String("Quit")])), "a tap of Start returns Quit: ${commands.to_compact_str()}")?
	steps = Checks.number_at(stepped, ["steps"])?
	check!(steps == Checks.number_at(after_reply, ["steps"])? + 1, "the run stopped at the step that quit, step ${steps.to_str()}")
}

drive_animation! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	# Pip's Clips load at the top of the first step's frame.
	_ = send!(bridge, Step({}))?

	still = Checks.field(draw_with_id(send!(bridge, Scene)?, pip_id)?, ["pose"])?
	clip = Checks.number_at(still, ["clip"])?
	fade_clip = Checks.number_at(still, ["fade_clip"])?
	check!(clip != 0 and ![0, clip].contains(fade_clip), "Pip's Pose names Idle and Walk: ${still.to_compact_str()}")?
	check!(Checks.number_at(still, ["fade"])? == 0, "Pip stands in Idle: ${still.to_compact_str()}")?
	still_out = beside(out, "-still")
	_ = send!(bridge, Screenshot(still_out))?

	_ = send!(bridge, Step({ count: walk_steps, held: ["D"] }))?
	walking = Checks.field(draw_with_id(send!(bridge, Scene)?, pip_id)?, ["pose"])?
	check!(Checks.number_at(walking, ["fade"])? == 1, "D held faded all the way to Walk: ${walking.to_compact_str()}")?
	walk_time = Checks.number_at(walking, ["fade_time"])?
	check!((walk_time - expected_walk_time).abs() < walk_tolerance, "the walk time is ${walk_time.to_str()}, expected ${expected_walk_time.to_str()}")?

	walk_out = beside(out, "-walk")
	shot = send!(bridge, Screenshot(walk_out))?
	physical = Checks.field(shot, ["physical"])?
	walk = read_image!(walk_out)?
	check!(ints([walk.width.to_i64_wrap(), walk.height.to_i64_wrap()]).same_as(physical), "PNG of Pip mid-walk is the physical size ${physical.to_compact_str()}")?
	changed = Driver.changed_pixels(read_image!(still_out)?, walk)?
	check!(changed > min_changed_pixels, "${changed.to_str()} pixels differ between the still and the walk screenshots")?

	_ = send!(bridge, Quit)?
	Ok({})
}

drive_attach! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ count: attach_first_steps }))?
	first_out = beside(out, "-attach-a")
	_ = send!(bridge, Screenshot(first_out))?
	_ = send!(bridge, Step({ count: attach_half_clip_steps }))?
	second_out = beside(out, "-attach-b")
	_ = send!(bridge, Screenshot(second_out))?
	first = lantern_centre!(first_out)?
	second = lantern_centre!(second_out)?
	moved = ((second.x - first.x) * (second.x - first.x) + (second.y - first.y) * (second.y - first.y)).sqrt()
	check!(moved > min_lantern_move, "the lantern moved ${fixed(moved, 1)} pixels with Pip's hand over half a Walk Clip")?
	_ = send!(bridge, Quit)?
	Ok({})
}

lantern_centre! = |path| {
	lantern = lantern_pixels(read_image!(path)?)
	check!(lantern.count >= min_lantern_pixels, "${path} shows ${lantern.count.to_str()} lantern pixels")?
	Ok({ x: lantern.sum_x.to_f64() / lantern.count.to_f64(), y: lantern.sum_y.to_f64() / lantern.count.to_f64() })
}

# Pip's white body has as much blue as red, and the lantern's yellow has far less.
lantern_pixels : Driver.Image -> { count : U64, sum_x : U64, sum_y : U64 }
lantern_pixels = |image| {
	var $count = 0.U64
	var $sum_x = 0.U64
	var $sum_y = 0.U64
	var $index = 0.U64
	while $index < image.pixels.len() {
		red = byte_at(image.pixels, $index)
		green = byte_at(image.pixels, $index + 1)
		blue = byte_at(image.pixels, $index + 2)
		if red > 200 and green > 200 and blue.to_i64() < red.to_i64() - 60 {
			pixel = $index // 4
			$count = $count + 1
			$sum_x = $sum_x + pixel % image.width
			$sum_y = $sum_y + pixel // image.width
		}
		$index = $index + 4
	}
	{ count: $count, sum_x: $sum_x, sum_y: $sum_y }
}

drive_primitives! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ count: 2 }))?
	reply = send!(bridge, Scene)?
	for draw_id in primitive_ids {
		draw = draw_with_id(reply, draw_id)?
		check!(Checks.number_at(draw, ["mesh"])? == cylinder_mesh.to_f64(), "Draw ${draw_id.to_str()} carries the cylinder mesh id: ${draw.to_compact_str()}")?
	}

	shot = beside(out, "-primitives")
	_ = send!(bridge, Screenshot(shot))?
	camera = Checks.camera_of(Checks.field(reply, ["scene", "camera"])?)?
	image = read_image!(shot)?
	for primitive in primitive_points {
		for point in primitive.points {
			rgb = colour_at(image, { camera, point })
			check!((primitive.is_tint)(rgb), "the ${primitive.name} shows its tint at ${vec3_text(point)}: ${rgb_text(rgb)}")?
		}
	}
	above = colour_at(image, { camera, point: above_post })
	check!(!is_green(above), "the post ends at 3 units: ${rgb_text(above)} above it")?
	_ = send!(bridge, Quit)?
	Ok({})
}

# The mean colour of the 3 by 3 pixels around a world point.
colour_at : Driver.Image, { camera : Checks.Camera, point : Checks.Vec3 } -> Rgb
colour_at = |image, { camera, point }| {
	centre = Checks.project(camera, { point, width: image.width, height: image.height })
	near = [-1, 0, 1].join_map(|dy| [-1, 0, 1].map(|dx| Checks.pixel_at(image, { x: centre.x + dx, y: centre.y + dy })))
	{ r: near.map(|rgb| rgb.r).sum() / 9, g: near.map(|rgb| rgb.g).sum() / 9, b: near.map(|rgb| rgb.b).sum() / 9 }
}

# examples/streaming/main.roc. Its grid has columns -1 to 1 and rows -1 and
# 0. The policy keeps at most four Chunks within 10 m of the player, who
# spawns at (-4, 2). Each square's crate answers the Raycast in the slot of
# its square, in the grid's order.
streaming_first_chunks : List(Str)
streaming_first_chunks = ["chunk/world/-1_0", "chunk/world/-1_-1", "chunk/world/0_0", "chunk/world/0_-1"]

streaming_west_slots : List(U64)
streaming_west_slots = [0, 1, 3, 4]

# Square (-1, -1) has unloaded and square (1, 0) has loaded.
streaming_east_slots : List(U64)
streaming_east_slots = [1, 3, 4, 5]

streaming_player_id : I64
streaming_player_id = 3

# The run with workers sets ROCCO_LOAD_WORKERS to this.
streaming_workers : Str
streaming_workers = "2"

# The height of sample (2, 2) of each square's Heightfield tile, by slot,
# from examples/streaming/assets/heightfields/world.png. The game puts a
# marker with the id streaming_tile_marker_id + slot there for each tile it
# keeps.
streaming_tile_heights : List(F64)
streaming_tile_heights = [0.06, 0.14, 0.22, 0.22, 0.30, 0.38]

streaming_tile_marker_id : I64
streaming_tile_marker_id = 10

# The top of each square's crate, by slot.
streaming_crate_tops : List(Checks.Vec3)
streaming_crate_tops = [-1.0, 0.0].join_map(|row| [-1.0, 0.0, 1.0].map(|column| { x: column * 8 + 4, y: 1.5, z: row * 8 + 4 }))

# The lines that the host logs once in a streaming run, after the drive's
# E and Q: a Load of a loading Pack, a Load of an empty square, and an
# Unload of the World while a Chunk Pack stays.
streaming_log_lines : List(Str)
streaming_log_lines = [
	"pack \"chunk/world/3_3\" is loading; ignoring the Load",
	"pack \"chunk/world/3_3\" names \"chunk/world/3_3\", but square (3, 3) of World \"prefab/world\" is empty; its id is 0",
	"World \"prefab/world\" unloads while a Pack holds its Chunk \"chunk/world/",
]

# Runs the streaming example with ROCCO_LOAD_WORKERS=0 and again with
# workers, and checks that both runs give the same Scenes. Each run's log
# holds each line of streaming_log_lines once.
check_streaming! = |{ io, suffix, log_dir }, { window, shots }| {
	log = "${log_dir}/streaming.log"
	run! = |workers, run_shots| {
		label = "streaming with ROCCO_LOAD_WORKERS=${workers}${if (window == Headless) ", Headless" else ""}"
		scenes = Checks.run!(
			io,
			{
				label,
				binary: "examples/streaming/streaming${suffix}",
				dir: "examples/streaming",
				args: [],
				env: List.join([[{ name: "ROCCO_LOAD_WORKERS", value: workers }], if (window == Headless) [{ name: "ROCCO_HEADLESS", value: "1" }] else []]),
				log,
				drive!: |bridge| drive_streaming!(bridge, { window, shots: run_shots }),
			},
		)?
		text = (io.read_text!)(log) ? |ReadFailed(why)| CheckFailed("streaming: cannot read ${log}: ${why}")
		for line in streaming_log_lines {
			count = text.split_on(line).len() - 1
			check!(count == 1, "streaming: ${label} logs once: ${line}... (${count.to_str()} times)")?
		}
		Ok(scenes)
	}
	none = run!("0", shots)?
	workers = run!(streaming_workers, NoShots)?
	first_change = none.map_with_index(|scene, index| { scene, index }).find_first(|{ scene, index }| workers.get(index) != Ok(scene)).map_ok(|{ index, .. }| index.to_str()) ?? "none"
	check!(none == workers, "streaming: ${if (window == Headless) "Headless" else "Lockstep"} gives the same ${none.len().to_str()} Scenes with ROCCO_LOAD_WORKERS=0 and ${streaming_workers}, first difference: ${first_change}")
}

# A Lockstep run, windowed or Headless. Each Load's loaded fires in the
# step after the step that sent it. The player is held at spawn until its
# tile arrives, and at the pending tile of square (1, 0) until a walk south
# lets the policy unload square (-1, -1). It gives each Scene reply.
drive_streaming! = |bridge, { window, shots }| {
	hello = send!(bridge, Hello({}))?
	headless = window == Headless
	check!(Checks.field(hello, ["headless"])? == JsonValue.Bool(headless), "streaming: hello headless is ${Str.inspect(headless)}: ${hello.to_compact_str()}")?
	first = Checks.items_at(send!(bridge, Step({ held: ["D"] }))?, ["loaded"])?
	check!(first == [JsonValue.String("world"), JsonValue.String("base")], "streaming: the World and the base Pack fire loaded in Load order: ${list_text(first)}")?
	spawn = send!(bridge, Scene)?
	at_spawn = streaming_player(spawn)?
	check!(at_spawn.held and at_spawn.pos.x == -4 and at_spawn.pos.z == 2, "streaming: the player is held at spawn while its tile is pending: ${streaming_player_text(at_spawn)}")?
	chunks = Checks.items_at(send!(bridge, Step({ held: ["D"] }))?, ["loaded"])?
	check!(chunks == streaming_first_chunks.map(|name| JsonValue.String(name)), "streaming: the policy's Chunks fire loaded in Load order, the player's square first: ${list_text(chunks)}")?
	west = check_crates!(bridge, shots, { resident: streaming_west_slots, tag: "-streaming" })?
	walking = streaming_player(west)?
	check!(!walking.held and walking.pos.x > -4, "streaming: once its tile is resident, the player walks east: ${streaming_player_text(walking)}")?
	var $scenes = [spawn, west]
	var $east = walking
	var $loaded = []
	var $tries = 0
	while !$east.held and $tries < 40 {
		$loaded = $loaded.concat(Checks.items_at(send!(bridge, Step({ count: 20, held: ["D"] }))?, ["loaded"])?)
		reply = send!(bridge, Scene)?
		$scenes = $scenes.append(reply)
		$east = streaming_player(reply)?
		$tries = $tries + 1
	}
	check!($loaded.is_empty(), "streaming: no Chunk loads while four are resident within the load radius: ${list_text($loaded)}")?
	check!($east.held and $east.pos.x > 7.9 and $east.pos.x < 8, "streaming: the player is held at the pending tile of square (1, 0): ${streaming_player_text($east)}")?
	_ = send!(bridge, Step({ count: 10, held: ["D"] }))?
	pending = check_crates!(bridge, shots, { resident: streaming_west_slots, tag: "-streaming-held" })?
	still = streaming_player(pending)?
	check!(still.held and still.pos == $east.pos, "streaming: the player stays held while D is down: ${streaming_player_text(still)}")?
	var $arrived = []
	var $south = 0
	while $arrived.is_empty() and $south < 20 {
		$arrived = Checks.items_at(send!(bridge, Step({ count: 20, held: ["S"] }))?, ["loaded"])?
		$south = $south + 1
	}
	check!($arrived == [JsonValue.String("chunk/world/1_0")], "streaming: a walk south unloads square (-1, -1), and the Chunk of square (1, 0) fires loaded: ${list_text($arrived)}")?
	east = check_crates!(bridge, shots, { resident: streaming_east_slots, tag: "-streaming-east" })?
	$scenes = $scenes.concat([pending, east])
	var $crossed = streaming_player(east)?
	var $held_steps = 0
	for _ in List.repeat({}, 12) {
		_ = send!(bridge, Step({ count: 5, held: ["D"] }))?
		reply = send!(bridge, Scene)?
		$scenes = $scenes.append(reply)
		$crossed = streaming_player(reply)?
		if $crossed.held {
			$held_steps = $held_steps + 1
		}
	}
	check!($held_steps == 0 and $crossed.pos.x > 8.5 and $crossed.pos.y > 0.75, "streaming: with its tile resident, the player walks into square (1, 0) with no held step: ${streaming_player_text($crossed)}")?
	_ = send!(bridge, Step({ tap: ["E"] }))?
	empty = Checks.items_at(send!(bridge, Step({}))?, ["loaded"])?
	check!(empty == [JsonValue.String("chunk/world/3_3")], "streaming: the Load of the empty square fires loaded once: ${list_text(empty)}")?
	_ = send!(bridge, Step({ tap: ["Q"] }))?
	_ = send!(bridge, Quit)?
	Ok($scenes.map(|scene| scene.to_compact_str()))
}

# The player's Draw: its pos, half its height above the foot, and whether
# its red tint shows a held step.
streaming_player = |reply| {
	draw = draw_with_id(reply, streaming_player_id)?
	pos = Checks.vec3_of(Checks.field(draw, ["pos"])?)?
	red = Checks.number_at(draw, ["tint", "r"])?
	Ok({ pos, held: red > 0.5 })
}

streaming_player_text : { pos : Checks.Vec3, held : Bool } -> Str
streaming_player_text = |{ pos, held }| "${vec3_text(pos)}${if (held) ", held" else ""}"

# The Raycasts hit only the crates of resident Chunks, and the game keeps
# only their tiles. With shots, the crate of each such square shows orange
# and every other square shows the grey ground. It gives the Scene reply.
check_crates! = |bridge, shots, { resident, tag }| {
	reply = send!(bridge, Scene)?
	var $slots = []
	for ray in Checks.items_at(reply, ["results", "rays"])? {
		$slots = $slots.append(Checks.number_at(ray, ["slot"])?)
	}
	check!($slots == resident.map(|slot| slot.to_f64()), "streaming: the rays hit the crates of slots ${Str.inspect(resident)}: ${Str.inspect($slots)}")?
	check_tiles!(reply, resident)?
	match shots {
		NoShots => Ok(reply)
		Shots(out) => {
			shot = beside(out, tag)
			_ = send!(bridge, Screenshot(shot))?
			camera = Checks.camera_of(Checks.field(reply, ["scene", "camera"])?)?
			image = read_image!(shot)?
			for crate in streaming_crate_tops.map_with_index(|point, slot| { point, slot }) {
				rgb = colour_at(image, { camera, point: crate.point })
				drawn = resident.contains(crate.slot)
				check!(is_crate(rgb) == drawn, "streaming: the crate of slot ${crate.slot.to_str()} ${if (drawn) "draws" else "draws nothing"} at ${vec3_text(crate.point)}: ${rgb_text(rgb)}")?
			}
			Ok(reply)
		}
	}
}

# A Chunk's loaded gave the game its tile: the marker of each resident slot
# sits at the tile's height, and no other slot has a marker.
check_tiles! = |reply, resident| {
	draws = Checks.items_at(reply, ["scene", "nodes"])?.keep_oks(|node| node.get("Draw"))
	slots = streaming_tile_heights.map_with_index(|_, slot| slot)
	marked = slots.keep_if(|slot| draws.any(|draw| has_id(draw, streaming_tile_marker_id + slot.to_i64_wrap())))
	check!(marked == resident, "streaming: the game keeps the tiles of slots ${Str.inspect(resident)}: ${Str.inspect(marked)}")?
	for slot in resident {
		pos = Checks.vec3_of(Checks.field(draw_with_id(reply, streaming_tile_marker_id + slot.to_i64_wrap())?, ["pos"])?)?
		height = streaming_tile_heights.get(slot) ?? 0.0
		check!((pos.y - height).abs() < 0.0001, "streaming: the tile of slot ${slot.to_str()} gives the height ${height.to_str()} at its marker: ${vec3_text(pos)}")?
	}
	Ok({})
}

# The lit top of a crate. The grey ground has about equal channels.
is_crate : Rgb -> Bool
is_crate = |{ r, g, b }| r > 120 and r > g + 40 and r > b + 80

# The Fallback mesh is magenta, so under these tints it shows purple, with
# almost no green.
is_yellow : Rgb -> Bool
is_yellow = |{ r, g, b }| r > 150 and g > 0.75 * r and b < 0.7 * r

is_green : Rgb -> Bool
is_green = |{ r, g, b }| g > 80 and g > r + 30 and g > b + 20

is_pale : Rgb -> Bool
is_pale = |{ r, g, b }| r > 120 and g > 120 and b > 120 and (r - g).abs() < 30

is_orange : Rgb -> Bool
is_orange = |{ r, g, b }| r > 150 and g < 0.6 * r and b < 0.4 * r

drive_grounding! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ count: 2 }))?
	first = draw_with_id(send!(bridge, Scene)?, animation_pip_id)?
	ground = Checks.field(first, ["ground"])?
	check!(Checks.field(ground, ["feet"])?.same_as(strings(animation_feet)), "Pip's Draw names its foot Joints: ${ground.to_compact_str()}")?

	time = Checks.number_at(first, ["pose", "time"])?
	to_stride = (round_int((1 - time) * stride_steps.to_f64()) % stride_steps.to_i64_wrap()).to_u64_wrap()
	_ = send!(bridge, Step({ count: if (to_stride == 0) stride_steps else to_stride }))?
	walk_reply = send!(bridge, Scene)?
	walk_pose = Checks.field(draw_with_id(walk_reply, animation_pip_id)?, ["pose"])?
	check!(Checks.number_at(walk_pose, ["fade"])? == 0 and is_stride_start(Checks.number_at(walk_pose, ["time"])?), "Pip walks at the start of a stride: ${walk_pose.to_compact_str()}")?
	walk_row = shoe_row!(bridge, { reply: walk_reply, path: beside(out, "-animation-walk") })?

	_ = send!(bridge, Step({ count: stride_steps - half_fade_steps }))?
	_ = send!(bridge, Step({ count: half_fade_steps, tap: ["Space"] }))?
	fade_reply = send!(bridge, Scene)?
	fade_pose = Checks.field(draw_with_id(fade_reply, animation_pip_id)?, ["pose"])?
	fade = Checks.number_at(fade_pose, ["fade"])?
	check!(fade > 0 and fade < 1 and is_stride_start(Checks.number_at(fade_pose, ["time"])?), "Pip is in the Walk-to-Run fade at the start of a stride: ${fade_pose.to_compact_str()}")?
	fade_row = shoe_row!(bridge, { reply: fade_reply, path: beside(out, "-animation") })?
	check!((fade_row - walk_row).abs() <= shoe_row_tolerance, "the lowest shoe row is ${fade_row.to_str()} in the fade and ${walk_row.to_str()} in Walk, want at most ${shoe_row_tolerance.to_str()} apart")?
	_ = send!(bridge, Quit)?
	Ok({})
}

is_stride_start : F64 -> Bool
is_stride_start = |time| (time - round_int(time).to_f64()).abs() < 0.01

# The lowest row of the orange shoes, below the shoe top.
shoe_row! = |bridge, { reply, path }| {
	_ = send!(bridge, Screenshot(path))?
	image = read_image!(path)?
	camera = Checks.camera_of(Checks.field(reply, ["scene", "camera"])?)?
	top = Checks.project(camera, { point: shoe_top, width: image.width, height: image.height }).y.max(0).to_u64_wrap()
	shoes = orange_below(image, top)
	check!(shoes.count >= min_shoe_pixels, "${shoes.count.to_str()} orange shoe pixels show below row ${top.to_str()} in ${path}, want ${min_shoe_pixels.to_str()}")?
	Ok(shoes.lowest.to_i64_wrap())
}

# The count of orange pixels from row top down, and the lowest row with one.
orange_below : Driver.Image, U64 -> { count : U64, lowest : U64 }
orange_below = |image, top| {
	var $count = 0.U64
	var $lowest = 0.U64
	var $index = top * image.width * 4
	while $index < image.pixels.len() {
		if is_orange(rgb_at(image.pixels, $index)) {
			$count = $count + 1
			$lowest = $lowest.max($index // 4 // image.width)
		}
		$index = $index + 4
	}
	{ count: $count, lowest: $lowest }
}

drive_ui! = |bridge| {
	_ = send!(bridge, Hello({}))?

	ui = Checks.items_at(send!(bridge, Scene)?, ["scene", "ui"])?
	scoreboard = match ui {
		[first, ..] => first.get("Panel")
		[] => Err(Missing)
	}
	check!(scoreboard.is_ok(), "the first of ${ui.len().to_str()} UI roots is a Panel")?
	children = Checks.items_at(scoreboard ?? JsonValue.Null, ["children"])?
	cells = children.keep_oks(|child| child.get("Panel"))
	check!(cells.len() == 2, "the scoreboard Panel holds ${cells.len().to_str()} nested Panels, expected 2")?
	texts = children.map(cell_text)
	check!(texts == scoreboard_texts, "the scoreboard shows ${Str.inspect(texts)}")?

	south = [json("{\"slot\":0,\"held\":[\"South\"]}")]
	_ = send!(bridge, Step({ gamepads: south }))?
	paused = Checks.field(send!(bridge, Scene)?, ["scene"])?
	check!(ui_strings(Checks.items_at(paused, ["ui"])?).contains("Paused"), "South on a pad pauses pong")?
	_ = send!(bridge, Step({ count: 10, gamepads: south }))?
	held = send!(bridge, Scene)?
	check!(ball_pos(Checks.field(held, ["scene"])?)?.same_as(ball_pos(paused)?), "South held for 10 steps does not press again, so the ball stays")?

	match Driver.send!(bridge, Step({ gamepads: [json("{\"held\":[\"Jump\"]}")] })) {
		Err(Refused(reply)) => {
			error = text_at(reply.value, ["error"]) ?? ""
			check!(error == "unknown GamepadButton \"Jump\" in \"held\"", "an unknown GamepadButton fails the step: ${error}")?
		}

		Ok(_) => check!(Bool.False, "an unknown GamepadButton fails the step")?
		Err(other) => return Err(other)
	}
	check!(Checks.number_at(send!(bridge, Scene)?, ["steps"])? == Checks.number_at(held, ["steps"])?, "the failed step ran no step")?

	_ = send!(bridge, Quit)?
	Ok({})
}

# A scoreboard child: a Text, or a Panel that holds one Text.
cell_text : JsonValue -> Str
cell_text = |child| {
	text = match child.get("Text") {
		Ok(found) => found
		Err(_) => Checks.field(child, ["Panel", "children"]).map_ok(|cell| cell.items() ?? []).map_ok(|cell| cell.first() ?? JsonValue.Null).map_ok(|first| first.get("Text") ?? JsonValue.Null) ?? JsonValue.Null
	}
	text_at(text, ["str"]) ?? ""
}

# The ball's draw id changes with each serve, and it is the last root Draw.
ball_pos = |scene| {
	draws = Checks.items_at(scene, ["nodes"])?.keep_oks(|node| node.get("Draw"))
	Checks.field(draws.last() ?? JsonValue.Null, ["pos"])
}

drive_widgets! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	for _step in [1, 2, 3] {
		_ = send!(bridge, Step({}))?
	}
	reply = send!(bridge, Scene)?
	rows = Checks.items_at(reply, ["results", "ui", "scroll"])?.keep_if(|row| has_id(row, widgets_log_id))
	sizes = rows.map(|row| (Checks.number_at(row, ["view", "height"]) ?? 0, Checks.number_at(row, ["content", "height"]) ?? 0))
	check!(sizes == [(108, 216)], "the log is 108 high and its 12 rows are 216: ${list_text(rows)}")?
	check!(log_y(Checks.items_at(reply, ["scene", "ui"])?)? == -108, "the log starts stuck to the bottom")?

	_ = send!(bridge, hover(thumb_point))?
	_ = send!(bridge, point_step(thumb_point, held_left))?
	_ = send!(bridge, point_step({ x: thumb_point.x, y: 150 }, held_left))?
	_ = send!(bridge, hover({ x: thumb_point.x, y: 150 }))?
	dragged = log_y(widgets_ui!(bridge)?)?
	check!(dragged == -54, "a drag of the thumb up by 27 pixels scrolls the log up by 54: ${dragged.to_str()}")?

	_ = send!(bridge, hover(log_point))?
	_ = send!(bridge, point_step(log_point, [member("wheel", ints([0, -3]))]))?
	wheeled = log_y(widgets_ui!(bridge)?)?
	check!(wheeled == -108, "the wheel down by 3 lines scrolls the log to the bottom: ${wheeled.to_str()}")?

	added = tells(tap_at!(bridge, add_point)?)
	check!(added == ["clicked 1"], "a click on Add Tells it: ${Str.inspect(added)}")?
	_ = send!(bridge, Step({}))?
	followed = log_y(widgets_ui!(bridge)?)?
	check!(followed == -126, "the stuck log follows the new line one step later: ${followed.to_str()}")?

	_ = send!(bridge, hover(log_point))?
	_ = send!(bridge, point_step(log_point, [member("wheel", ints([0, 1]))]))?
	scrolled_up = log_y(widgets_ui!(bridge)?)?
	check!(scrolled_up == -108, "the wheel up by one line scrolls the log up by 18: ${scrolled_up.to_str()}")?
	added_again = tells(tap_at!(bridge, add_point)?)
	check!(added_again == ["clicked 1"], "a second click on Add Tells it: ${Str.inspect(added_again)}")?
	_ = send!(bridge, Step({}))?
	kept = log_y(widgets_ui!(bridge)?)?
	check!(kept == -108, "a log that the person scrolled up keeps its offset as a line arrives: ${kept.to_str()}")?

	for _tab in [1, 2, 3, 4] {
		_ = send!(bridge, Step({ tap: ["Tab"] }))?
	}
	_ = send!(bridge, Step({ tap: ["End"] }))?
	ended = log_y(widgets_ui!(bridge)?)?
	check!(ended == -144, "four Tabs focus the log, and End scrolls it to the bottom of 14 rows: ${ended.to_str()}")?
	_ = send!(bridge, Step({ held: ["LeftShift"], tap: ["Tab"] }))?
	entered = tells(send!(bridge, Step({ tap: ["Enter"] }))?)
	check!(entered == ["clicked 4"], "Shift-Tab focuses the header, and Enter clicks it: ${Str.inspect(entered)}")?
	check!(ui_strings(widgets_ui!(bridge)?).contains(body_text), "the accordion body shows")?

	filtered = tells(tap_at!(bridge, filter_point)?)
	check!(filtered == ["clicked 2"], "a click on the filter Tells it: ${Str.inspect(filtered)}")?
	check!(find_panel(widgets_ui!(bridge)?, widgets_menu_id).is_ok(), "the click opens the menu")?
	_ = send!(bridge, Screenshot(beside(out, "-widgets")))?
	picked = tells(tap_at!(bridge, item_point)?)
	check!(picked == ["clicked 11", "selected 1"], "a click on Ready, over the header, reaches the item only: ${Str.inspect(picked)}")?
	ui = widgets_ui!(bridge)?
	check!(find_panel(ui, widgets_menu_id).is_err(), "the pick closes the menu")?
	check!(ui_strings(ui).contains(body_text), "the header got no click, so the body still shows")?
	label = match find_element(ui, widgets_filter_id) {
		Ok(filter) => ui_strings([filter])
		Err(_) => []
	}
	check!(label == ["Ready"], "the filter shows the picked item: ${Str.inspect(label)}")?

	reopened = tells(tap_at!(bridge, filter_point)?)
	check!(reopened == ["clicked 2"], "a click on the filter opens the menu again: ${Str.inspect(reopened)}")?
	outside = tells(tap_at!(bridge, empty_point)?)
	check!(outside.is_empty(), "a press outside the menu Tells nothing: ${Str.inspect(outside)}")?
	check!(find_panel(widgets_ui!(bridge)?, widgets_menu_id).is_err(), "a press outside the menu closes it")?

	slid = List.join([
		tells(send!(bridge, hover(add_point))?),
		tells(send!(bridge, point_step(add_point, held_left))?),
		tells(send!(bridge, point_step(filter_point, held_left))?),
		tells(send!(bridge, hover(filter_point))?),
	])
	check!(slid.is_empty(), "a press on Add and a release on the filter click nothing: ${Str.inspect(slid)}")?

	iconed = tells(tap_at!(bridge, icon_point)?)
	check!(iconed == ["clicked 7"], "a click on the icon Button Tells it: ${Str.inspect(iconed)}")?
	show = Checks.field(find_panel(widgets_ui!(bridge)?, widgets_icon_id)?, ["image", "Show"])?
	frame = json("{\"Px\":{\"x\":0,\"y\":0,\"w\":16,\"h\":16}}")
	shows_frame = Checks.field(show, ["fit"])? == JsonValue.String("Fit") and Checks.field(show, ["image", "region"])?.same_as(frame) and Checks.number_at(show, ["image", "id"])? != 0
	check!(shows_frame, "the icon Button shows the first frame of the loaded sheet: ${show.to_compact_str()}")?

	drive_menus!(bridge, out)?
	drive_tree!(bridge)?
	drive_number!(bridge, out)?
	drive_text!(bridge, out)?

	_ = send!(bridge, Step({ held: ["Right"] }))?
	check_level!(bridge, { level: 1, what: "a press of Right raises the level once" })?
	_ = send!(bridge, Step({ count: 45, held: ["Right"] }))?
	check_level!(bridge, { level: 1, what: "Right does not repeat before 0.4 s" })?
	# 117 steps after the press is 0.975 s: the press, one repeat at 0.4 s, and
	# 14 more at 0.04 s each.
	_ = send!(bridge, Step({ count: 72, held: ["Right"] }))?
	check_level!(bridge, { level: 16, what: "Right held for 0.975 s repeats 15 times" })?
	_ = send!(bridge, Step({ count: 60 }))?
	check_level!(bridge, { level: 16, what: "the level stays when Right goes up" })?
	_ = send!(bridge, Step({ tap: ["Left"] }))?
	check_level!(bridge, { level: 15, what: "a tap of Left lowers the level once" })?

	drive_lamp!(bridge, out)?

	_ = send!(bridge, Quit)?
	Ok({})
}

drive_menus! = |bridge, out| {
	edited = tells(tap_at!(bridge, edit_point)?)
	check!(edited == ["clicked 20"] and ui_strings(widgets_ui!(bridge)?).contains("Clear the log"), "a click on Edit opens its menu: ${Str.inspect(edited)}")?
	_ = send!(bridge, Step({}))?
	_ = send!(bridge, Screenshot(beside(out, "-menus")))?
	viewed = tells(tap_at!(bridge, view_point)?)
	strings_now = ui_strings(widgets_ui!(bridge)?)
	check!(viewed == ["clicked 21"] and strings_now.contains("Pictures") and !strings_now.contains("Clear the log"), "a click on View switches the menu: ${Str.inspect(viewed)}")?
	hidden = tells(tap_at!(bridge, pictures_point)?)
	check!(hidden == ["clicked 24"], "a click on Pictures, over the icon Button, reaches the menu item only: ${Str.inspect(hidden)}")?
	ui = widgets_ui!(bridge)?
	check!(find_panel(ui, widgets_icon_id).is_err() and !ui_strings(ui).contains("Pictures"), "the item turns the pictures off and closes the menu")?

	_ = tap_at!(bridge, edit_point)?
	_ = send!(bridge, Step({ tap: ["Escape"] }))?
	check!(!ui_strings(widgets_ui!(bridge)?).contains("Clear the log"), "Escape closes the menu")?
	_ = tap_at!(bridge, edit_point)?
	for key in ["Down", "Right"] {
		_ = send!(bridge, Step({ tap: [key] }))?
	}
	entered = tells(send!(bridge, Step({ tap: ["Enter"] }))?)
	check!(entered == ["clicked 24"], "Down, Right and Enter click the item of the menu beside it: ${Str.inspect(entered)}")?
	check!(find_panel(widgets_ui!(bridge)?, widgets_icon_id).is_ok(), "the pictures show again")
}

drive_tree! = |bridge| {
	tooled = tells(tap_at!(bridge, heart_point)?)
	check!(tooled == ["clicked 36"], "a click on an icon tool Tells it: ${Str.inspect(tooled)}")?

	selected = tells(tap_at!(bridge, bulb_point)?)
	check!(selected == ["clicked 103"] and ui_strings(widgets_ui!(bridge)?).contains("id 103"), "a click on the Bulb selects its row: ${Str.inspect(selected)}")?
	_ = send!(bridge, Step({ tap: ["Down"] }))?
	check!(ui_strings(widgets_ui!(bridge)?).contains("id 105"), "Down goes past the Light, which takes no click, to Lamp 2")?

	_ = send!(bridge, hover(bulb_point))?
	_ = send!(bridge, point_step(bulb_point, [member("wheel", ints([0, -2]))]))?
	wheeled = tree_y(widgets_ui!(bridge)?)?
	check!(wheeled == -72, "the wheel down by 2 steps scrolls the tree by two rows of 36: ${wheeled.to_str()}")?

	_ = send!(bridge, hover(tree_thumb_point))?
	_ = send!(bridge, point_step(tree_thumb_point, held_left))?
	_ = send!(bridge, point_step({ x: tree_thumb_point.x, y: 520 }, held_left))?
	_ = send!(bridge, hover({ x: tree_thumb_point.x, y: 520 }))?
	ui = widgets_ui!(bridge)?
	labels = ui_strings(ui)
	rows = labels.keep_if(|label| label == "Group" or label == "Draw" or label == "Light").len()
	check!(labels.contains("Lamp 8") and !labels.contains("Lamp 1"), "a drag of the thumb scrolls the tree to its last rows")?
	check!(rows >= 8 and rows <= 12, "the tree draws only the rows that show, not all 40: ${rows.to_str()}")?

	valued = tells(tap_at!(bridge, values_point)?)
	page = ui_strings(widgets_ui!(bridge)?)
	check!(valued == ["clicked 31"] and page.contains("mesh/lamp") and !page.contains("Lamp 8"), "a click on the Values tab shows the value fields: ${Str.inspect(valued)}")
}

# The Values tab shows from drive_tree!.
drive_number! = |bridge, out| {
	clicked = tells(tap_at!(bridge, number_point)?)
	check!(clicked == ["clicked 50"] and field_text!(bridge, 50)? == "x4.0", "a click on x starts an edit: ${Str.inspect(clicked)}")?
	_ = send!(bridge, Step({ text: "-1.2.5" }))?
	_ = send!(bridge, Step({ tap: ["Enter"] }))?
	check!(field_text!(bridge, 50)? == "x-1.2.5", "typing takes the place of the number, and Enter keeps the edit of a bad one")?
	_ = send!(bridge, Step({}))?
	_ = send!(bridge, Screenshot(beside(out, "-number")))?
	_ = send!(bridge, Step({ tap: ["Backspace"] }))?
	_ = send!(bridge, Step({ tap: ["Backspace"] }))?
	_ = send!(bridge, Step({ text: "5" }))?
	_ = send!(bridge, Step({ tap: ["Tab"] }))?
	check!(field_text!(bridge, 50)? == "x-1.25", "Tab applies the number")?
	_ = send!(bridge, Step({ paste: Paste(" 7.5\n") }))?
	check!(field_text!(bridge, 51)? == "y7.5", "Tab selects y, and a paste takes its place")?
	_ = send!(bridge, Step({ tap: ["Escape"] }))?
	check!(field_text!(bridge, 51)? == "y0.5", "Escape restores y")
}

# The host sends each Copy in the reply and leaves the system clipboard alone.
drive_text! = |bridge, out| {
	clicked = tells(tap_at!(bridge, name_point)?)
	_ = send!(bridge, Step({ tap: ["End"] }))?
	_ = send!(bridge, Step({ text: " 中" }))?
	boxed = field_text!(bridge, name_id)?
	check!(clicked == ["clicked 53"] and boxed == "Lamp post ", "typed text goes to the caret, and a box stands for a character that the font lacks: ${boxed}")?
	_ = send!(bridge, Step({}))?
	_ = send!(bridge, Screenshot(beside(out, "-text")))?
	_ = send!(bridge, Step({ tap: ["Backspace"] }))?
	_ = send!(bridge, Step({ paste: Paste("and\nsons") }))?
	check!(field_text!(bridge, name_id)? == "Lamp post and sons", "Backspace removes the whole character, and a paste goes in on one line")?
	# The press, one repeat at 0.4 s, and 14 more at 0.04 s each.
	_ = send!(bridge, Step({ count: 118, held: ["Backspace"] }))?
	check!(field_text!(bridge, name_id)? == "La", "a held Backspace repeats 15 times: ${field_text!(bridge, name_id)?}")?

	_ = send!(bridge, Step({ paste: Paste("mp") }))?
	# One of the two is the key of the system that runs the check.
	command = ["LeftControl", "LeftSuper"]
	_ = send!(bridge, Step({ held: command, tap: ["A"] }))?
	cut = commands_of(send!(bridge, Step({ held: command, tap: ["X"] }))?)?
	check!(cut == [JsonValue.Object([member("Copy", JsonValue.String("Lamp"))])], "a cut of all the text copies it: ${list_text(cut)}")?
	check!(field_text!(bridge, name_id)? == "Lamp", "the cut waits for the clipboard")?
	_ = send!(bridge, Step({}))?
	check!(field_text!(bridge, name_id)? == "", "the text goes when the clipboard has it")?
	_ = send!(bridge, Step({ text: "Gate" }))?
	_ = send!(bridge, Step({ tap: ["Enter"] }))?
	check!(field_text!(bridge, name_id)? == "Gate", "Enter applies the text")
}

field_text! = |bridge, id| Ok(Str.join_with(ui_strings([find_element(widgets_ui!(bridge)?, id)?]), ""))

drive_lamp! = |bridge, out| {
	marks! = || {
		parts = Checks.items_at(find_element(widgets_ui!(bridge)?, lit_id)?, ["Panel", "children"])?
		Ok(Checks.items_at(parts.first() ?? JsonValue.Null, ["Panel", "children"])?.len())
	}
	before = marks!()?
	cleared = tells(tap_at!(bridge, lit_point)?)
	after = marks!()?
	check!((before, cleared, after) == (1, ["clicked 70"], 0), "a click on the checkbox clears it: ${Str.inspect((before, cleared, after))}")?
	_ = send!(bridge, Step({ tap: ["Space"] }))?
	check!(marks!()? == 0, "Space does nothing to a checkbox without the focus")?

	# 50 of the 167 pixels of travel are 29.9 of 100, and the step is 5.
	drag!(bridge, { from: slider_thumb_point, points: [{ x: slider_thumb_point.x + 50, y: 300 }] })?
	check_text!(bridge, { text: "Brightness 80", what: "a drag of the thumb by 50 pixels, off the slider, adds 30" })?
	_ = send!(bridge, Step({ tap: ["Left"] }))?
	check_text!(bridge, { text: "Brightness 75", what: "the drag gives the slider the focus, and Left takes one step" })?
	check_level!(bridge, { level: 15, what: "the slider keeps Left from the level" })?
	_ = send!(bridge, Step({ count: 117, held: ["Right"] }))?
	check_text!(bridge, { text: "Brightness 100", what: "a held Right repeats and stops at the end" })?
	_ = send!(bridge, Step({ tap: ["Home"] }))?
	check_text!(bridge, { text: "Brightness 0", what: "Home goes to the other end" })?
	_ = tap_at!(bridge, { x: 200, y: 386 })?
	check_text!(bridge, { text: "Brightness 10", what: "a press on the track moves a tenth toward the pointer" })?
	_ = send!(bridge, Step({ held: ["LeftShift"], tap: ["Tab"] }))?
	_ = send!(bridge, Step({ tap: ["Space"] }))?
	check!(marks!()? == 1, "Shift-Tab focuses the checkbox, and Space checks it")?

	check_text!(bridge, { text: "207 x 161", what: "each handle starts at its ratio" })?
	drag!(bridge, { from: panes_point, points: [{ x: 276, y: 480 }] })?
	check_text!(bridge, { text: "157 x 161", what: "a drag of the handle by 50 pixels takes them from the second Pane" })?
	drag!(bridge, { from: { x: 276, y: 480 }, points: [{ x: -300, y: 700 }] })?
	check_text!(bridge, { text: "254 x 161", what: "a drag out of the window stops at the first Pane's minimum of 160" })?
	width = Checks.number_at(find_panel(widgets_ui!(bridge)?, slider_id)?, ["width", "Fixed"])?
	check!(width == 136, "the slider follows the width of its Pane: ${width.to_str()}")?
	drag!(bridge, { from: rows_point, points: [{ x: 600, y: -300 }, { x: 600, y: rows_point.y - 50 }] })?
	check_text!(bridge, { text: "254 x 111", what: "the inner handle moves on the other axis, and follows the pointer back from outside" })?
	_ = send!(bridge, Step({}))?
	_ = send!(bridge, Screenshot(beside(out, "-split")))?
	Ok({})
}

# Presses at `from`, holds the left button at each point and lets go at the
# last one.
drag! : Driver.Bridge(conn), { from : Point, points : List(Point) } => Try({}, _)
drag! = |bridge, { from, points }| {
	_ = send!(bridge, hover(from))?
	_ = send!(bridge, point_step(from, held_left))?
	for point in points {
		_ = send!(bridge, point_step(point, held_left))?
	}
	_ = send!(bridge, hover(points.last() ?? from))?
	Ok({})
}

check_text! : Driver.Bridge(conn), { text : Str, what : Str } => Try({}, _)
check_text! = |bridge, { text, what }| {
	shown = ui_strings(widgets_ui!(bridge)?)
	check!(shown.contains(text), "${what}: ${Str.inspect(shown.keep_if(|str| str.contains(" x ") or str.starts_with("Brightness")))}")
}

tree_y = |ui| Checks.number_at(find_panel(ui, widgets_tree_id)?, ["overflow", "Scroll", "y"])

check_level! = |bridge, { level, what }| {
	shown = ui_strings(widgets_ui!(bridge)?).keep_if(|text| text.starts_with("Level "))
	expected : I64
	expected = level
	check!(shown == ["Level ${expected.to_str()}"], "${what}: ${Str.inspect(shown)}")
}

widgets_ui! = |bridge| Checks.items_at(send!(bridge, Scene)?, ["scene", "ui"])

log_y = |ui| Checks.number_at(find_panel(ui, widgets_log_id)?, ["overflow", "Scroll", "y"])

tells : JsonValue -> List(Str)
tells = |reply| tell_messages(commands_of(reply) ?? [], "widgets")

# Each pointer action is a hover step, then an action step, because the game
# sees the Panels under the pointer one step after the pointer moves there.
tap_at! = |bridge, point| {
	_ = send!(bridge, hover(point))?
	send!(bridge, point_step(point, tap_left))
}

# The Panel Element with the id in a scene UI tree.
find_element : List(JsonValue), I64 -> Try(JsonValue, [NoPanel(I64)])
find_element = |elements, id| {
	for element in elements {
		match element.get("Panel") {
			Ok(panel) => {
				if panel.get("config").map_ok(|config| has_id(config, id)) == Ok(Bool.True) {
					return Ok(element)
				}
				match find_element(Checks.items_at(panel, ["children"]) ?? [], id) {
					Ok(found) => {
						return Ok(found)
					}
					Err(_) => {}
				}
			}

			Err(_) => {}
		}
	}
	Err(NoPanel(id))
}

# The config of the Panel with the id.
find_panel : List(JsonValue), I64 -> Try(JsonValue, [NoPanel(I64)])
find_panel = |elements, id| {
	element = find_element(elements, id)?
	Ok(Checks.field(element, ["Panel", "config"]) ? |_| NoPanel(id))
}

# examples/inventory/main.roc: the ids of the slots and of the large picture,
# and points in logical pixels.
inventory_ids : List(I64)
inventory_ids = [1, 2, 3, 4, 100]

shield_point : Point
shield_point = { x: 232, y: 305 }

# The blade of the sword is near the top of the large picture, and its brass
# pommel near the bottom.
blade_point : Point
blade_point = { x: 624, y: 240 }

pommel_point : Point
pommel_point = { x: 621, y: 392 }

slots_box : PixelBox
slots_box = { left: 166, top: 106, right: 442, bottom: 386 }

large_box : PixelBox
large_box = { left: 462, top: 163, right: 782, bottom: 435 }

drive_inventory! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ count: 2 }))?
	drawn = Checks.items_at(send!(bridge, Scene)?, ["results", "ui", "drawn"])?
	check!(JsonValue.Array(drawn).same_as(ints(inventory_ids)), "each Small Scene has its picture: ${Str.inspect(drawn.map(|id| id.to_compact_str()))}")?

	shoot! = |tag| {
		path = beside(out, tag)
		_ = send!(bridge, Screenshot(path))?
		read_image!(path)
	}
	first = shoot!("-inventory")?
	scale = first.width.to_i64_wrap() // window_width.to_i64_wrap()
	scaled = |{ left, top, right, bottom }| { left: left * scale, top: top * scale, right: right * scale, bottom: bottom * scale }
	colour = |{ x, y }| Checks.patch_mean(first, { centre: { x: x * scale, y: y * scale }, radius: 1 })
	blade = colour(blade_point)
	pommel = colour(pommel_point)
	check!(blade.b >= blade.r and blade.g > 100, "the blade is at the top of the picture: ${rgb_text(blade)}")?
	check!(pommel.r > pommel.b + 40, "the brass pommel is at the bottom of it: ${rgb_text(pommel)}")?

	changed = |image, box| changed_pixels_in_box(image, { other: first, box: scaled(box), threshold: 8 })
	_ = send!(bridge, Step({ count: 20, held: ["Right"] }))?
	turned = shoot!("-inventory-turned")?
	check!(changed(turned, large_box) > 0 and changed(turned, slots_box) == 0, "a held arrow turns only the large picture: ${changed(turned, large_box).to_str()} and ${changed(turned, slots_box).to_str()} pixels")?

	_ = tap_at!(bridge, shield_point)?
	_ = send!(bridge, Step({}))?
	picked = shoot!("-inventory-shield")?
	wood = Checks.patch_mean(picked, { centre: { x: 660 * scale, y: 330 * scale }, radius: 1 })
	check!(wood.r > wood.b + 40, "a click on the shield shows it in the large picture: ${rgb_text(wood)}")?

	_ = send!(bridge, Quit)?
	Ok({})
}

drive_glow! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ count: half_turn_steps }))?
	reply = send!(bridge, Scene)?
	for { id, name } in [{ id: salvage_id, name: "salvage block" }, { id: panel_id, name: "panel" }, { id: tube_id, name: "tube" }] {
		draw = draw_with_id(reply, id)?
		check!(Checks.number_at(draw, ["mesh"])? != 0, "the ${name} has its loaded mesh: ${draw.to_compact_str()}")?
	}
	centre = Checks.vec3_of(Checks.field(draw_with_id(reply, panel_id)?, ["pos"])?)?
	spark_left = Checks.vec3_of(Checks.field(draw_with_id(reply, spark_id)?, ["pos"])?)?
	check!(spark_left.x < centre.x - 0.4, "the spark is left of the panel: ${vec3_text(spark_left)}")?

	glow_out = beside(out, "-glow")
	shot = send!(bridge, Screenshot(glow_out))?
	size = check_screenshot!({ shot, path: glow_out, label: "PNG of the glow Scene" })?
	# physical is 1 or 2 times logical, so scale the minimum by the area.
	scale = size.width // window_width
	glow = read_image!(glow_out)?
	teal = count_pixels(glow, { box: whole(glow), keep: is_teal })
	check!(teal >= min_neon_pixels * scale * (size.height // window_height), "${teal.to_str()} teal pixels show the neon material")?
	camera = Checks.camera_of(Checks.field(reply, ["scene", "camera"])?)?
	check_ribs!(glow, { camera, centre, lit: Left })?
	check_glass!(bridge, { reply, on: glow, out, scale: scale.to_i64_wrap() })?

	_ = send!(bridge, Step({ count: half_turn_steps }))?
	spark_right = Checks.vec3_of(Checks.field(draw_with_id(send!(bridge, Scene)?, spark_id)?, ["pos"])?)?
	check!(spark_right.x > centre.x + 0.4, "the spark is right of the panel: ${vec3_text(spark_right)}")?
	right_out = beside(out, "-glow-right")
	_ = send!(bridge, Screenshot(right_out))?
	right = read_image!(right_out)?
	check_ribs!(right, { camera, centre, lit: Right })?
	check_tone_maps!(bridge, { out, last: right })?
	check_bloom!(bridge, { out, camera, window: draw_with_id(reply, window_id)? })?

	_ = send!(bridge, Quit)?
	Ok({})
}

# A teal pixel has far more green than red, and no less green than blue. The
# blue orb and its light have more blue than green.
is_teal : Rgb -> Bool
is_teal = |{ r, g, b }| g > 150 and g - r >= 20 and g >= b

check_ribs! = |image, { camera, centre, lit }| {
	brightness = |x, y| luminance(Checks.pixel_at(image, Checks.project(camera, { point: { x: centre.x + x, y: centre.y + y, z: centre.z + panel_face }, width: image.width, height: image.height })))
	flank = |x_of| {
		values = flank_offsets.join_map(|offset| flank_ys.map(|y| brightness(x_of(offset), y)))
		values.sum() / values.len().to_f64()
	}
	side = match lit {
		Left => "left"
		Right => "right"
	}
	var $rib = 0.U64
	for rib in rib_centres {
		$rib = $rib + 1
		left = flank(|offset| rib - offset)
		right = flank(|offset| rib + offset)
		(bright, dim) = match lit {
			Left => (left, right)
			Right => (right, left)
		}
		check!(bright > min_flank_ratio * dim, "rib ${$rib.to_str()}: the ${side} flank is ${fixed(bright, 1)} and the other is ${fixed(dim, 1)}, with the spark on the ${side}")?
	}
	Ok({})
}

check_glass! = |bridge, { reply, on, out, scale }| {
	camera = Checks.camera_of(Checks.field(reply, ["scene", "camera"])?)?
	project = |point| Checks.project(camera, { point, width: on.width, height: on.height })
	centre = Checks.vec3_of(Checks.field(draw_with_id(reply, tube_id)?, ["pos"])?)?
	orb = project(Checks.vec3_of(Checks.field(draw_with_id(reply, tube_orb_id)?, ["pos"])?)?)
	left = project({ ..centre, x: centre.x - tube_half_length }).x
	right = project({ ..centre, x: centre.x + tube_half_length }).x
	top = project({ ..centre, y: centre.y + tube_radius }).y
	bottom = project({ ..centre, y: centre.y - tube_radius }).y
	check!(left < orb.x and orb.x < right and top < orb.y and orb.y < bottom, "the blue orb is inside the tube outline at (${orb.x.to_str()}, ${orb.y.to_str()})")?

	is_orb_blue = |{ r, g, b }| r > 125 and g > 160 and b > 185 and b - r > 25
	blue = count_pixels(on, { box: { left: orb.x - 10 * scale, top: orb.y - 10 * scale, right: orb.x + 11 * scale, bottom: orb.y + 11 * scale }, keep: is_orb_blue })
	area = (scale * scale).to_u64_wrap()
	check!(blue >= min_tube_blue_pixels * area, "${blue.to_str()} blue orb pixels show through the tube")?

	_ = send!(bridge, Step({ tap: ["G"] }))?
	hidden = Checks.items_at(send!(bridge, Scene)?, ["scene", "nodes"])?
	check!(hidden.keep_oks(|node| node.get("Draw")).all(|draw| !has_id(draw, tube_id)), "G hides the tube")?
	off_out = beside(out, "-glow-no-tube")
	_ = send!(bridge, Screenshot(off_out))?
	off = read_image!(off_out)?
	check!(off.width == on.width and off.height == on.height, "glass screenshots have the same size")?
	wall_top_left = project({ ..centre, x: centre.x - 0.7, y: centre.y + 0.25 })
	wall_bottom_right = project({ ..centre, x: centre.x - 0.1, y: centre.y - 0.25 })
	wall = { left: wall_top_left.x, top: wall_top_left.y, right: wall_bottom_right.x, bottom: wall_bottom_right.y }
	changed = changed_pixels_in_box(on, { other: off, box: wall, threshold: 8 })
	check!(changed >= min_tube_wall_pixels * area, "${changed.to_str()} tube wall pixels show beside the orb")?

	floor = scaled(glass_floor_box, scale)
	on_floor = mean_brightness(on, { box: floor, hole: no_hole })
	off_floor = mean_brightness(off, { box: floor, hole: no_hole })
	check!(on_floor > off_floor - max_glass_floor_loss, "the tube casts no floor shadow: ${fixed(on_floor, 2)} with glass, ${fixed(off_floor, 2)} without")?
	_ = send!(bridge, Step({ tap: ["G"] }))?
	Ok({})
}

# Starts glow twice with an empty Import cache. The host writes the copies before
# the first run ends.
check_import_cache! = |{ io, suffix, log_dir }, shot| {
	start! = |tag| {
		Checks.run!(
			io,
			{
				label: "glow, the ${tag} start with one Import cache",
				binary: "examples/glow/glow${suffix}",
				dir: "examples/glow",
				args: [],
				env: [{ name: "ROCCO_IMPORT_CACHE", value: "${log_dir}/imports" }],
				log: "${log_dir}/imports.log",
				drive!: |bridge| count_imports!(bridge, beside(shot, "-imports-${tag}")),
			},
		)
	}
	first = start!("first")?
	second = start!("second")?
	check_copies_read!({ first, second })
}

count_imports! = |bridge, out| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ count: 3 }))?
	_ = send!(bridge, Screenshot(out))?
	counts = Checks.field(send!(bridge, Stats)?, ["imports"])?
	_ = send!(bridge, Quit)?
	Ok({
		read: Checks.number_at(counts, ["read"])?,
		made: Checks.number_at(counts, ["made"])?,
		image: read_image!(out)?,
	})
}

check_copies_read! = |{ first, second }| {
	check!(first.made > 0 and first.read == 0, "imports: the first start converts ${first.made.to_str()} textures and reads ${first.read.to_str()} copies")?
	check!(second.read == first.made and second.made == 0, "imports: the second start reads ${second.read.to_str()} copies and converts ${second.made.to_str()} textures")?
	changed = Driver.changed_pixels(first.image, second.image)?
	check!(changed == 0, "imports: ${changed.to_str()} pixels differ between the two starts")
}

check_tone_maps! = |bridge, { out, last }| {
	_ = send!(bridge, Step({}))?
	aces_out = beside(out, "-glow-aces")
	_ = send!(bridge, Screenshot(aces_out))?
	aces = read_image!(aces_out)?
	step_changed = Driver.changed_pixels(last, aces)?
	var $shots = [{ tone_map: "Aces", image: aces }]
	for tone_map in tone_maps.drop_first(1) {
		_ = send!(bridge, Step({ tap: ["T"] }))?
		got = text_at(send!(bridge, Scene)?, ["scene", "environment", "tone_map"])?
		check!(got == tone_map, "a tap of T sets the tone map to ${tone_map}: ${got}")?
		path = beside(out, "-glow-${tone_map.with_ascii_lowercased()}")
		_ = send!(bridge, Screenshot(path))?
		$shots = $shots.append({ tone_map, image: read_image!(path)? })
	}
	least = min_changed_pixels.max(min_tone_map_ratio * step_changed)
	pairs = $shots.join_map(|first| $shots.drop_first(1 + ($shots.find_first_index(|shot| shot.tone_map == first.tone_map) ?? 0)).map(|second| (first, second)))
	for (first, second) in pairs {
		changed = Driver.changed_pixels(first.image, second.image)?
		check!(changed > least, "${first.tone_map} and ${second.tone_map} differ in ${changed.to_str()} pixels, and one step changes ${step_changed.to_str()}")?
	}
	Ok({})
}

check_bloom! = |bridge, { out, camera, window }| {
	_ = send!(bridge, Step({ tap: ["T"] }))?
	environment = Checks.field(send!(bridge, Scene)?, ["scene", "environment"])?
	tone_map = text_at(environment, ["tone_map"])?
	check!(tone_map == "Aces", "a third tap of T sets the tone map back to Aces: ${tone_map}")?
	check!(Checks.number_at(environment, ["bloom", "strength"])? > 0, "glow starts with bloom: ${(Checks.field(environment, ["bloom"]) ?? JsonValue.Null).to_compact_str()}")?
	bloom_out = beside(out, "-glow-bloom")
	_ = send!(bridge, Screenshot(bloom_out))?
	paths = [bloom_out, beside(out, "-glow-no-bloom"), beside(out, "-glow-bloom-again")]
	var $tap = 0.U64
	for path in paths.drop_first(1) {
		$tap = $tap + 1
		_ = send!(bridge, Step({ tap: ["B"] }))?
		strength = Checks.number_at(send!(bridge, Scene)?, ["scene", "environment", "bloom", "strength"])?
		check!((strength > 0) == ($tap == 2), "tap ${$tap.to_str()} of B sets the bloom strength to ${strength.to_str()}")?
		_ = send!(bridge, Screenshot(path))?
	}
	var $images = []
	for path in paths {
		$images = $images.append(read_image!(path)?)
	}
	first = $images.first() ?? { width: 0, height: 0, pixels: [] }
	scale = (first.width // window_width).to_i64_wrap()
	face = face_box(camera, { draw: window, width: first.width, height: first.height })?
	ring = $images.map(|image| mean_brightness(image, { box: grown(face, ring_outer * scale), hole: grown(face, ring_inner * scale) }))
	ring_gain = bloom_gain(ring)
	least = min_ring_gain.max(min_bloom_ratio * ring_gain.step_change)
	check!(ring_gain.gain > least, "the ring around the window is ${fixed(ring_gain.gain, 2)} brighter with bloom, and one step changes it by ${fixed(ring_gain.step_change, 2)}")?

	quiet = $images.map(|image| mean_brightness(image, { box: scaled(quiet_box, scale), hole: no_hole }))
	none = quiet.get(1) ?? 0
	check!(none > min_quiet_brightness, "the quiet floor patch is lit, with a mean brightness of ${fixed(none, 2)}")?
	quiet_gain = bloom_gain(quiet)
	check!(quiet_gain.gain < max_quiet_gain + quiet_gain.step_change, "the quiet floor patch is ${fixed(quiet_gain.gain, 2)} brighter with bloom, and one step changes it by ${fixed(quiet_gain.step_change, 2)}")
}

# The spark moves at each step, so the mean of the two bloom shots stands for
# the bloom at the step of the shot without it.
bloom_gain : List(F64) -> { gain : F64, step_change : F64 }
bloom_gain = |means| match means {
	[bloom, none, again] => { gain: (bloom + again) / 2 - none, step_change: (again - bloom).abs() / 2 }
	_ => { gain: 0, step_change: 0 }
}

# The pixel box of the front face of a box Draw with no rotation.
face_box = |camera, { draw, width, height }| {
	pos = Checks.vec3_of(Checks.field(draw, ["pos"])?)?
	size = Checks.vec3_of(Checks.field(draw, ["scale"])?)?
	corners = [-1, 1].join_map(|sx| [-1, 1].map(|sy| Checks.project(camera, { point: { x: pos.x + sx * size.x / 2, y: pos.y + sy * size.y / 2, z: pos.z + size.z / 2 }, width, height })))
	xs = corners.map(|corner| corner.x)
	ys = corners.map(|corner| corner.y)
	Ok({ left: xs.min() ?? 0, top: ys.min() ?? 0, right: xs.max() ?? 0, bottom: ys.max() ?? 0 })
}

grown : PixelBox, I64 -> PixelBox
grown = |{ left, top, right, bottom }, by| { left: left - by, top: top - by, right: right + by, bottom: bottom + by }

scaled : PixelBox, I64 -> PixelBox
scaled = |{ left, top, right, bottom }, scale| { left: left * scale, top: top * scale, right: right * scale, bottom: bottom * scale }

no_hole : PixelBox
no_hole = { left: 0, top: 0, right: 0, bottom: 0 }

whole : Driver.Image -> PixelBox
whole = |image| { left: 0, top: 0, right: image.width.to_i64_wrap(), bottom: image.height.to_i64_wrap() }

# step folds each pixel position of the box that lies in the image into the
# total, row by row. It builds no list of the positions, since a box can be
# the whole image.
box_fold : Driver.Image, { box : PixelBox, start : total, step : total, Point -> total } -> total
box_fold = |image, { box, start, step }| {
	var $total = start
	var $y = box.top.max(0)
	while $y < box.bottom.min(image.height.to_i64_wrap()) {
		var $x = box.left.max(0)
		while $x < box.right.min(image.width.to_i64_wrap()) {
			$total = step($total, { x: $x, y: $y })
			$x = $x + 1
		}
		$y = $y + 1
	}
	$total
}

count_pixels : Driver.Image, { box : PixelBox, keep : Rgb -> Bool } -> U64
count_pixels = |image, { box, keep }| box_fold(image, { box, start: 0, step: |count, point| if (keep(Checks.pixel_at(image, point))) count + 1 else count })

changed_pixels_in_box : Driver.Image, { other : Driver.Image, box : PixelBox, threshold : F64 } -> U64
changed_pixels_in_box = |image, { other, box, threshold }| {
	is_changed = |point| {
		a = Checks.pixel_at(image, point)
		b = Checks.pixel_at(other, point)
		(a.r - b.r).abs().max((a.g - b.g).abs()).max((a.b - b.b).abs()) > threshold
	}
	box_fold(image, { box, start: 0, step: |count, point| if (is_changed(point)) count + 1 else count })
}

# The mean brightness of the pixels in box and outside hole.
mean_brightness : Driver.Image, { box : PixelBox, hole : PixelBox } -> F64
mean_brightness = |image, { box, hole }| {
	in_hole = |{ x, y }| x >= hole.left and x < hole.right and y >= hole.top and y < hole.bottom
	add = |{ sum, count }, point| if (in_hole(point)) { sum, count } else { sum: sum + luminance(Checks.pixel_at(image, point)), count: count + 1 }
	inside = box_fold(image, { box, start: { sum: 0.F64, count: 0.U64 }, step: add })
	inside.sum / inside.count.to_f64()
}

luminance : Rgb -> F64
luminance = |{ r, g, b }| 0.2126 * r + 0.7152 * g + 0.0722 * b

rgb_at : List(U8), U64 -> Rgb
rgb_at = |pixels, index| { r: byte_at(pixels, index).to_f64(), g: byte_at(pixels, index + 1).to_f64(), b: byte_at(pixels, index + 2).to_f64() }

byte_at : List(U8), U64 -> U8
byte_at = |pixels, index| pixels.get(index) ?? 0

read_image! = |path| Driver.png_rgba(Path.read_bytes!(path_of(path))?)

send! : Driver.Bridge(conn), Driver.Op => Try(JsonValue, _)
send! = |bridge, op| Driver.send!(bridge, op).map_ok(|reply| reply.value)

hover : Point -> Driver.Op
hover = |point| point_step(point, [])

# A one-step Op with the pointer at a logical pixel, plus the pointer fields in rest.
point_step : Point, List({ key : Str, value : JsonValue }) -> Driver.Op
point_step = |{ x, y }, rest| Step({ pointer: Pointer(JsonValue.Object(List.join([[member("x", JsonValue.Int(x)), member("y", JsonValue.Int(y))], rest]))) })

tap_left : List({ key : Str, value : JsonValue })
tap_left = [member("tap", strings(["Left"]))]

held_left : List({ key : Str, value : JsonValue })
held_left = [member("held", strings(["Left"]))]

text_at : JsonValue, List(Str) -> Try(Str, [NoField(Str)])
text_at = |value, keys| Ok(Checks.field(value, keys)?.text() ? |_| NoField("${Str.join_with(keys, ".")} is not a string in ${short_text(value)}"))

commands_of : JsonValue -> Try(List(JsonValue), [NoField(Str)])
commands_of = |reply| Checks.items_at(reply, ["commands"])

# The id of a Speaker or a Draw, or -1 without one.
id_of : JsonValue -> I64
id_of = |value| (Checks.number_at(value, ["id"]) ?? -1).to_i64_wrap()

has_id : JsonValue, I64 -> Bool
has_id = |value, id| value.get("id").map_ok(|found| found.same_as(JsonValue.Int(id))) == Ok(Bool.True)

# The root Draw with the id in a scene reply. Pip is a root Node of the
# tutorial's Scene, so its pos is in the world.
draw_with_id : JsonValue, I64 -> Try(JsonValue, [CheckFailed(Str), NoField(Str)])
draw_with_id = |reply, id| {
	nodes = Checks.items_at(reply, ["scene", "nodes"])?
	match nodes.keep_oks(|node| node.get("Draw")).keep_if(|draw| has_id(draw, id)) {
		[draw] => Ok(draw)
		_ => Err(CheckFailed("expected one root Draw with id ${id.to_str()}, got ${short_text(JsonValue.Array(nodes))}"))
	}
}

pip_pos = |reply| Checks.vec3_of(Checks.field(draw_with_id(reply, pip_id)?, ["pos"])?)

speakers_in : List(JsonValue) -> List(JsonValue)
speakers_in = |nodes| nodes.keep_oks(|node| node.get("Speaker"))

door_speakers : JsonValue -> Try(List(JsonValue), [CheckFailed(Str), NoField(Str)])
door_speakers = |scene| {
	nodes = Checks.items_at(scene, ["nodes"])?
	match nodes.keep_oks(|node| node.get("Group")).keep_if(|group| has_id(group, door_group_id)) {
		[group] => Ok(speakers_in(Checks.items_at(group, ["children"])?))
		_ => Err(CheckFailed("expected one Group with id ${door_group_id.to_str()}, got ${short_text(JsonValue.Array(nodes))}"))
	}
}

# The length of a temporary path decides where a text wraps, and " | " stands
# between two lines.
shows : Str, Str -> Bool
shows = |texts, words| texts.contains(words) or texts.replace_each(" | ", " ").contains(words)

# The strings of the Texts in a UI tree, depth first.
ui_strings : List(JsonValue) -> List(Str)
ui_strings = |elements|
	elements.join_map(
		|element| match (text_at(element, ["Text", "str"]), Checks.items_at(element, ["Panel", "children"])) {
			(Ok(text), _) => [text]
			(_, Ok(children)) => ui_strings(children)
			_ => []
		},
	)

tell_command : Str, Str -> JsonValue
tell_command = |port, message| JsonValue.Object([member("Tell", JsonValue.Object([member("port", JsonValue.String(port)), member("msg", JsonValue.String(message))]))])

# The messages of the Tells on the port. A command such as "Quit" is a string,
# not an object.
tell_messages : List(JsonValue), Str -> List(Str)
tell_messages = |commands, port|
	commands
		.keep_oks(|command| command.get("Tell"))
		.keep_if(|tell| tell.get("port") == Ok(JsonValue.String(port)))
		.keep_oks(|tell| text_at(tell, ["msg"]))

member : Str, JsonValue -> { key : Str, value : JsonValue }
member = |key, value| { key, value }

ints : List(I64) -> JsonValue
ints = |numbers| JsonValue.Array(numbers.map(|number| JsonValue.Int(number)))

strings : List(Str) -> JsonValue
strings = |texts| JsonValue.Array(texts.map(|text| JsonValue.String(text)))

json : Str -> JsonValue
json = |text| match JsonValue.parse(text) {
	Ok(value) => value
	Err(_) => crash "BridgeCheck.json: a JSON literal in this module does not parse"
}

list_text : List(JsonValue) -> Str
list_text = |values| JsonValue.Array(values).to_compact_str()

# A reply in a message, cut short so a whole Scene does not flood the log.
short_text : JsonValue -> Str
short_text = |value| {
	bytes = value.to_compact_str().to_utf8()
	if (bytes.len() > 400) "${Str.from_utf8_lossy(bytes.take_first(400))}..." else Str.from_utf8_lossy(bytes)
}

vec3_text : Checks.Vec3 -> Str
vec3_text = |{ x, y, z }| "{x: ${x.to_str()}, y: ${y.to_str()}, z: ${z.to_str()}}"

rgb_text : Rgb -> Str
rgb_text = |{ r, g, b }| "[${round_int(r).to_str()}, ${round_int(g).to_str()}, ${round_int(b).to_str()}]"

round_int : F64 -> I64
round_int = |value| (value + 0.5).floor_to_i64_try() ?? 0

# The value rounded half up to places digits after the point. A value that
# rounds to zero has no minus sign.
fixed : F64, U64 -> Str
fixed = |value, places| {
	scale = (10.U64).pow(places)
	rounded = (value.abs() * scale.to_f64() + 0.5).to_u64_wrap()
	digits = (rounded % scale).to_str()
	padding = "0".repeat(places - digits.to_utf8().len().min(places))
	sign = if (value < 0 and rounded != 0) "-" else ""
	if (places == 0) "${sign}${rounded.to_str()}" else "${sign}${(rounded // scale).to_str()}.${padding}${digits}"
}

# The path with tag before its extension: "out.png" and "-walk" give "out-walk.png".
beside : Str, Str -> Str
beside = |path, tag| {
	bytes = path.to_utf8()
	name_start = bytes.find_last_index(|byte| byte == '/' or byte == '\\').map_ok(|index| index + 1) ?? 0
	match bytes.find_last_index(|byte| byte == '.') {
		Ok(dot) if dot > name_start => {
			stem = Str.from_utf8_lossy(bytes.take_first(dot))
			extension = Str.from_utf8_lossy(bytes.drop_first(dot))
			"${stem}${tag}${extension}"
		}

		_ => "${path}${tag}"
	}
}

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

## bridge-check takes a page and an optional screenshot path.
expect {
	parsed = [[], ["build/out.png"], ["--web"], ["--web", "--headless", "o.png"]].map(BridgeCheck.parse)
	parsed == [Ok({ games: Native, out: OutTemp }), Ok({ games: Native, out: OutFile("build/out.png") }), Ok({ games: Web, out: OutTemp }), Ok({ games: Headless, out: OutFile("o.png") })]
}

## --headless needs --web first, and there is one path at most.
expect [["--help"], ["a", "b"], ["--headless"], ["--web", "--headless", "--web"]].map(BridgeCheck.parse) == [Err(Usage), Err(Usage), Err(Usage), Err(Usage)]

## beside puts the tag before the extension of the file name only.
expect [beside("/a/out.png", "-walk"), beside("C:\\b.d\\out", "-walk"), beside("/a.b/.png", "-x")] == ["/a/out-walk.png", "C:\\b.d\\out-walk", "/a.b/.png-x"]

## fixed rounds to the places and pads the fraction.
expect [fixed(15.04, 1), fixed(0.4449, 2), fixed(-2.5, 2), fixed(3.0, 2), fixed(-0.001, 2)] == ["15.0", "0.44", "-2.50", "3.00", "0.00"]

## ui_strings reads the Texts of nested Panels in order.
expect ui_strings(json("[{\"Panel\":{\"children\":[{\"Text\":{\"str\":\"0\"}},{\"Panel\":{\"children\":[{\"Text\":{\"str\":\"1\"}}]}}]}},{\"Text\":{\"str\":\"2\"}}]").items() ?? []) == ["0", "1", "2"]

## find_panel finds a nested Panel by its config id.
expect {
	ui = json("[{\"Panel\":{\"config\":{\"id\":1},\"children\":[{\"Text\":{\"str\":\"a\"}},{\"Panel\":{\"config\":{\"id\":5,\"x\":2},\"children\":[]}}]}}]").items() ?? []
	[find_panel(ui, 5).map_ok(JsonValue.to_compact_str), find_panel(ui, 4).map_ok(JsonValue.to_compact_str)] == [Ok("{\"id\":5,\"x\":2}"), Err(NoPanel(4))]
}

## tell_messages keeps the Tells on one port and skips the plain commands.
expect tell_messages(json("[\"Quit\",{\"Tell\":{\"port\":\"pick\",\"msg\":\"1\"}},{\"Tell\":{\"port\":\"other\",\"msg\":\"2\"}},{\"Log\":\"x\"}]").items() ?? [], "pick") == ["1"]

## A pointer step sends the point and the extra pointer fields.
expect Driver.request_of(point_step({ x: 3, y: 4 }, tap_left)).to_compact_str() == "{\"op\":\"step\",\"n\":1,\"pointer\":{\"x\":3,\"y\":4,\"tap\":[\"Left\"]}}"

## mean_brightness leaves out the hole and the pixels outside the image.
expect {
	image = { width: 2, height: 2, pixels: [255, 255, 255, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255] }
	all = mean_brightness(image, { box: { left: -1, top: -1, right: 5, bottom: 5 }, hole: no_hole })
	left_column = mean_brightness(image, { box: whole(image), hole: { left: 1, top: 0, right: 2, bottom: 2 } })
	(all - 255 / 4).abs() < 0.001 and (left_column - 255 / 2).abs() < 0.001
}
