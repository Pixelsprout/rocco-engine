import Button
import Focus
import KeyRepeat
import Seam
import Ui
import Widget

## A track with a thumb that picks a number between two ends. Keep one Slider
## in your Model for each number.
##
## The host gives a game no Panel sizes, so you give the `width` of the Slider
## in pixels to both `update` and `view`.
Slider :: { ids : { track : U64, fill : U64, thumb : U64 }, min : F32, max : F32, step : F32, value : F32, repeat : KeyRepeat, drag : [Idle, Dragging({ x : F32, value : F32 })] }.{

	## `track` tags the whole Slider and takes the focus. `fill` tags the part
	## of it before the thumb, and `thumb` the thumb. The value goes from `min`
	## to `max` in steps of `step`, counted from `min`. `max` is always a value,
	## also when the steps do not end on it. A `value` past an end becomes that
	## end. It crashes when `max` is not above `min` or `step` is not above 0.
	new : { ids : { track : U64, fill : U64, thumb : U64 }, min : F32, max : F32, step : F32, value : F32 } -> Slider
	new = |{ ids, min, max, step, value: first }| if max > min and step > 0.0 {
		{ ids, min, max, step, value: first.max(min).min(max), repeat: KeyRepeat.idle, drag: Idle }
	} else {
		crash "Slider.new: max must be above min, and step above 0"
	}

	## A drag of the thumb moves the value, also when the pointer leaves the
	## Slider. A press on the track moves the value a tenth of the way toward
	## the pointer, and at least one step. Both give the Slider the focus. With
	## the focus, Left and Down go back one step, Right and Up go on one step,
	## and all four repeat while held. Home and End go to the ends.
	update : Slider, { input : Widget.Input(_, _), results : Widget.Results(_, _), focus : Focus, dt : F32, width : F32 } -> { slider : Slider, focus : Focus }
	update = |slider, { input, results, focus: before, dt, width }| {
		{ ids, min, max, .. } = slider
		is_held = Seam.is_button_held(input, Left)
		dragged = match slider.drag {
			Dragging({ x, value: grabbed_at }) if is_held or Seam.is_button_released(input, Left) => {
				travel = width - thumb_size
				moved = input.pointer.x - x
				if (travel <= 0.0 or moved == 0.0) grabbed_at else snap(slider, grabbed_at + moved * (max - min) / travel)
			}
			_ => slider.value
		}
		hit = if (Seam.is_button_pressed(input, Left)) Widget.hit(results) else Nowhere
		page = ((max - min) / 10.0).max(slider.step)
		pressed =
			if hit == Over(ids.fill) {
				snap(slider, dragged - page)
			} else if hit == Over(ids.track) {
				snap(slider, dragged + page)
			} else {
				dragged
			}
		is_grabbed = [ids.track, ids.fill, ids.thumb].any(|id| hit == Over(id))
		drag =
			if !is_held {
				Idle
			} else if is_grabbed {
				Dragging({ x: input.pointer.x, value: pressed })
			} else if Seam.is_button_pressed(input, Left) {
				Idle
			} else {
				slider.drag
			}
		focus = if (is_grabbed) Focus.on(ids.track) else before
		keys = if (focus.is_on(ids.track)) [Left, Down, Right, Up].map(Seam.key_code) else []
		{ repeat, fired } = slider.repeat.update({ input, keys, dt })
		stepped = fired.fold(pressed, |from, code| beside(slider, { from, way: if ([Seam.key_code(Left), Seam.key_code(Down)].contains(code)) Below else Above }))
		next =
			if !focus.is_on(ids.track) {
				stepped
			} else if Seam.is_key_pressed(input, Home) {
				min
			} else if Seam.is_key_pressed(input, End) {
				max
			} else {
				stepped
			}
		{ slider: { ..slider, value: next, repeat, drag }, focus }
	}

	## The number that the Slider shows.
	value : Slider -> F32
	value = |slider| slider.value

	## The Slider, `width` pixels wide and 24 high. The track before the thumb
	## has `theme.accent` and the rest the colour of `theme.border`. The thumb is
	## `theme.text` while dragged, else `theme.accent`.
	view : Slider, { width : F32, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |slider, { width, focus, theme }| {
		{ ids, min, max, .. } = slider
		filled = (width - thumb_size).max(0.0) * (slider.value - min) / (max - min)
		config = Button.idle.panel({ id: ids.track, width: Fixed(width), theme: Button.themed(theme, Flat), focus })
		thumb_color = if (slider.drag == Idle) theme.accent else theme.text
		part = |id, size, color| Panel(
			{ ..Ui.default_panel, id, width: size, height: Ui.grow, child_align: { x: Start, y: Center } },
			[Panel({ ..Ui.default_panel, width: Ui.grow, height: Fixed(4.0), radius: 2.0, background: color }, [])],
		)
		Panel(
			{ ..config, height: Fixed(24.0), pad: Ui.default_panel.pad },
			[
				part(ids.fill, Fixed(filled), theme.accent),
				Panel({ ..Ui.default_panel, id: ids.thumb, width: Fixed(thumb_size), height: Fixed(thumb_size), radius: thumb_size / 2.0, background: thumb_color }, []),
				part(0, Ui.grow, theme.border.color),
			],
		)
	}

	## Two Sliders are equal when their states are equal.
	is_eq : _
}

# The nearest step to `wanted`, or an end.
snap : Slider, F32 -> F32
snap = |{ min, max, step, .. }, wanted| {
	steps = ((wanted - min) / step + 0.5).div_floor_by(1.0)
	near = (min + steps * step).max(min)
	if (wanted >= max or near > max or max - wanted < (wanted - near).abs()) max else near
}

# The step below or above `from`. A value between two steps goes to one of
# them. The tolerance covers the rounding of a step such as 0.1.
beside : Slider, { from : F32, way : [Below, Above] } -> F32
beside = |slider, { from, way }| {
	{ min, max, step, .. } = slider
	at = (from - min) / step
	index = match way {
		Below => 0.0 - (1.001 - at).div_floor_by(1.0)
		Above => (at + 1.001).div_floor_by(1.0)
	}
	(min + index * step).max(min).min(max)
}

thumb_size : F32
thumb_size = 16.0

ids = { track: 1, fill: 2, thumb: 3 }

# 100 pixels of travel, so one pixel of a drag is one unit.
width : F32
width = 116.0

volume = Slider.new({ ids, min: 0.0, max: 100.0, step: 5.0, value: 50.0 })

pointer_at : F32, [Press, Hold, Release, Tap, LostFocus] -> Seam.TestInput
pointer_at = |x, left| {
	button = [Seam.button_code(Left)]
	pointer = { ..Seam.input.pointer, x }
	{
		..Seam.input,
		pointer: match left {
			Press => { ..pointer, held: button, pressed: button }
			Hold => { ..pointer, held: button }
			Release => { ..pointer, released: button }
			Tap => { ..pointer, pressed: button, released: button }
			LostFocus => pointer
		},
	}
}

send : Slider, { input : Seam.TestInput, over : List(U64) } -> { slider : Slider, focus : Focus }
send = |slider, { input, over }| slider.update({ input, results: { ..Seam.results, ui: { over, scroll: [] } }, focus: Focus.none, dt: 0.0, width })

press_keys : Slider, List(Seam.Key) -> Slider
press_keys = |slider, keys| keys.fold(
	slider,
	|before, key| before.update({ input: { ..Seam.input, pressed: [Seam.key_code(key)] }, results: Seam.results, focus: Focus.on(1), dt: 0.0, width }).slider,
)

grabbed : Slider
grabbed = send(volume, { input: pointer_at(60.0, Press), over: [3, 1] }).slider

drag_to : Slider, F32 -> Slider
drag_to = |slider, x| send(slider, { input: pointer_at(x, Hold), over: [] }).slider

## A drag of the thumb moves the value to the nearest step, also off the Slider.
expect [60.0, 62.0, 63.0, 82.0, 28.0].map(|x| drag_to(grabbed, x).value()) == [50.0, 50.0, 55.0, 70.0, 20.0]

## A drag past an end stops there and follows the pointer again on the way back.
expect {
	out = [-900.0, 900.0].map(|x| drag_to(grabbed, x))
	[out, out.map(|slider| drag_to(slider, 70.0))].map(|sliders| sliders.map(|slider| slider.value())) == [[0.0, 100.0], [60.0, 60.0]]
}

## The release keeps its last move and ends the drag. A lost focus ends it where it was.
expect {
	ends = [Release, LostFocus].map(|left| send(grabbed, { input: pointer_at(70.0, left), over: [] }).slider)
	ends.map(|slider| drag_to(slider, 90.0).value()) == [60.0, 50.0]
}

## A press on the track moves a tenth toward the pointer, and a held one then drags from there.
expect {
	pressed = [[2, 1], [1]].map(|over| send(volume, { input: pointer_at(20.0, Press), over }).slider)
	[pressed, pressed.map(|slider| drag_to(slider, 25.0))].map(|sliders| sliders.map(|slider| slider.value())) == [[40.0, 60.0], [45.0, 65.0]]
}

## A press on any part gives the Slider the focus. A press beside it gives nothing and drags nothing.
expect {
	parts = [[3, 1], [2, 1], [1]].map(|over| send(volume, { input: pointer_at(0.0, Tap), over }).focus)
	missed = send(volume, { input: pointer_at(0.0, Press), over: [9] })
	(parts, missed.focus, drag_to(missed.slider, 50.0).value()) == ([Focus.on(1), Focus.on(1), Focus.on(1)], Focus.none, 50.0)
}

## The keys go one step, to the ends and not past them.
expect [[Right], [Up], [Left], [Down], [Home], [End], [Home, Left], [End, Right]].map(|keys| press_keys(volume, keys).value()) == [55.0, 55.0, 45.0, 45.0, 0.0, 100.0, 0.0, 100.0]

## The keys do nothing without the focus.
expect [Right, Home].map(|key| send(volume, { input: { ..Seam.input, pressed: [Seam.key_code(key)] }, over: [] }).slider.value()) == [50.0, 50.0]

## A held arrow repeats.
expect {
	held = { ..Seam.input, held: [Seam.key_code(Right)] }
	step = |slider, { input, dt }| slider.update({ input, results: Seam.results, focus: Focus.on(1), dt, width }).slider
	pressed = step(volume, { input: { ..held, pressed: held.held }, dt: 0.1 })
	waiting = step(pressed, { input: held, dt: 0.1 })
	[pressed, waiting, step(waiting, { input: held, dt: 0.4 })].map(|slider| slider.value()) == [55.0, 55.0, 60.0]
}

## Steps that do not end on max still reach it, and come back to the last step.
expect {
	short = Slider.new({ ids, min: 0.0, max: 10.0, step: 3.0, value: 9.0 })
	last = press_keys(short, [Right])
	held = send(last, { input: pointer_at(100.0, Press), over: [3, 1] }).slider
	[last, press_keys(last, [Left]), drag_to(held, 100.0), drag_to(held, 99.0), drag_to(held, 92.0)].map(|slider| slider.value()) == [10.0, 9.0, 10.0, 10.0, 9.0]
}

## Every step of 0.1 changes the value, up and down.
expect {
	tenths = Slider.new({ ids, min: 0.0, max: 1.0, step: 0.1, value: 0.0 })
	walk = |from, key| List.repeat(key, 10).fold([from], |seen, each| seen.append(press_keys(seen.last() ?? from, [each])))
	up = walk(tenths, Right)
	down = walk(up.last() ?? tenths, Left)
	near = |sliders, wanted| sliders.map_with_index(|slider, index| (slider.value() - wanted(index.to_f32() / 10.0)).abs() < 0.0001).all(|same| same)
	near(up, |tenth| tenth) and near(down, |tenth| 1.0 - tenth)
}

## A first value past an end becomes that end.
expect [-5.0, 500.0].map(|value| Slider.new({ ids, min: 0.0, max: 100.0, step: 5.0, value }).value()) == [0.0, 100.0]

## A Slider with no room to travel keeps its value in a drag.
expect {
	narrow = |slider, input| slider.update({ input, results: { ..Seam.results, ui: { over: [3, 1], scroll: [] } }, focus: Focus.none, dt: 0.0, width: 10.0 }).slider
	narrow(narrow(volume, pointer_at(5.0, Press)), pointer_at(9.0, Hold)).value() == 50.0
}

## The thumb stands at the value, inside the track at both ends.
expect {
	fill = |slider|
		match slider.view({ width, focus: Focus.none, theme: Ui.dark }) {
			Panel(track, [Panel(filled, _), Panel(thumb, _), Panel(rest, _)]) => (track.width, filled.width, thumb.width, [track.id, filled.id, thumb.id, rest.id])
			_ => crash "the view is a fill, a thumb and the rest"
		}
	[volume, press_keys(volume, [Home]), press_keys(volume, [End])].map(fill) == [50.0, 0.0, 100.0].map(|filled| (Fixed(width), Fixed(filled), Fixed(16.0), [1, 2, 3, 0]))
}
