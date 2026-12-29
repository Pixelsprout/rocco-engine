## Finds a double click on one of many things, such as the cards of a list.
## Keep one DoubleClick in your Model. In each step, call `wait` first, and then
## `click` for each click that a Button gave.
DoubleClick :: [NoClick, Clicked({ name : Str, left : F32 })].{

	## No click waits for a second one.
	idle : DoubleClick
	idle = NoClick

	## The most time between the two clicks.
	seconds : F32
	seconds = 0.4

	## Lets the time of one step pass. `dt` is the seconds that `step` gets.
	wait : DoubleClick, F32 -> DoubleClick
	wait = |clicks, dt| match clicks {
		Clicked({ name, left }) if left > dt => Clicked({ name, left: left - dt })
		_ => NoClick
	}

	## Takes a click on the thing with this name. `is_second` is true when the
	## click before it was on the same one. A third click starts again.
	click : DoubleClick, Str -> { clicks : DoubleClick, is_second : Bool }
	click = |clicks, name| match clicks {
		Clicked(first) if first.name == name => { clicks: NoClick, is_second: True }
		_ => { clicks: Clicked({ name, left: seconds }), is_second: False }
	}

	## Two DoubleClicks are equal when their states are equal.
	is_eq : _
}

## Two clicks on one thing in 0.4 seconds are a double click. A slow one, another thing and a third click are not.
expect {
	first = DoubleClick.idle.click("a").clicks
	second = first.wait(0.3).click("a")
	seen = [first.wait(0.5).click("a"), first.click("b"), second.clicks.click("a")].map(|{ is_second, .. }| is_second)
	(second.is_second, seen) == (True, [False, False, False])
}
