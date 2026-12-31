import Seam

# A drag with the left button along one axis: what Slider, Split and Scroll
# share. In each step, a widget reads `moved` first and then calls `next`.
Drag :: [Idle, Dragging({ from : F32, start : F32 })].{

	idle : Drag
	idle = Idle

	# How far the pointer is from the grab, and the `start` that `next` got
	# then. The step of the release counts. A lost focus ends a drag with no
	# release, so its step moves nothing.
	moved : Drag, { input : { pointer : { held : List(U8), released : List(U8), ..pointer }, ..input }, at : F32 } -> [Moved({ start : F32, by : F32 }), Still]
	moved = |drag, { input, at }| match drag {
		Dragging({ from, start }) if Seam.is_button_held(input, Left) or Seam.is_button_released(input, Left) => Moved({ start, by: at - from })
		_ => Still
	}

	# `is_grabbed` is true when the press of this step landed on the handle.
	# A tap ends in the step of its press, so it starts no drag.
	next : Drag, { input : { pointer : { held : List(U8), pressed : List(U8), ..pointer }, ..input }, at : F32, start : F32, is_grabbed : Bool } -> Drag
	next = |drag, { input, at, start, is_grabbed }|
		if !Seam.is_button_held(input, Left) {
			Idle
		} else if is_grabbed {
			Dragging({ from: at, start })
		} else if Seam.is_button_pressed(input, Left) {
			Idle
		} else {
			drag
		}

	is_dragging : Drag -> Bool
	is_dragging = |drag| drag != Idle

	is_eq : _

	# The Input of a test with the left button in one state of a drag.
	input_at : { x : F32, y : F32 }, [Press, Hold, Release, Tap, LostFocus] -> Seam.TestInput
	input_at = |{ x, y }, left| {
		button = [Seam.button_code(Left)]
		pointer = { ..Seam.input.pointer, x, y }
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
}

# A press at 10 on a handle that stands at 50, then the pointer at 25.
after_press : [Press, Hold, Release, Tap, LostFocus] -> Drag
after_press = |left| Drag.idle.next({ input: Drag.input_at({ x: 10.0, y: 0.0 }, left), at: 10.0, start: 50.0, is_grabbed: True })

## A held button and its release move the handle. A lost focus does not.
expect [Hold, Release, LostFocus].map(|left| after_press(Press).moved({ input: Drag.input_at({ x: 25.0, y: 0.0 }, left), at: 25.0 })) == [Moved({ start: 50.0, by: 15.0 }), Moved({ start: 50.0, by: 15.0 }), Still]

## A tap, a release and a press elsewhere leave no drag. A held button keeps it.
expect {
	next = |left| after_press(Press).next({ input: Drag.input_at({ x: 25.0, y: 0.0 }, left), at: 25.0, start: 0.0, is_grabbed: False })
	[after_press(Tap), next(Release), next(LostFocus), next(Press), next(Hold)].map(|drag| drag.is_dragging()) == [False, False, False, False, True]
}
