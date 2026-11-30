# 0049: A frame rate cap rounds down to a whole divisor of the display rate

Status: accepted, 2026-11-30.

## Context

With vsync, the display shows each Frame for a whole number of refreshes.
So an even 60 fps needs a display at 60, 120 or 240 Hz, or a variable
refresh rate display. On a fixed 144 Hz display the even rates are 144, 72
and 48. The unicorn game has Frames of 12 to 16 ms, and the cap must keep
every Frame inside its budget.

sokol paces every native backend with `swap_interval`: the macOS display
link asks for the screen's maximum rate divided by it, D3D11 calls
`Present` with it, and GLX sets it as the swap interval. sokol reads it
once at start and has no setter.

## Decision

- `Window.max_frame_hz` is a Launch-only field. 0 means no cap, and
  `Launch.default` holds 0.
- Before the window opens, the host reads the rate of the display the
  window opens on. It sets the interval n to the display rate divided by
  the cap, rounded up, and limits n to 4. If the host cannot read a rate,
  it uses n = 1 and logs once.
- A cap of 60 gives 60 on 60, 120 and 240 Hz, 48 on 144 Hz, 45 on 90 Hz,
  50 on 100 Hz and 55 on 165 Hz. The rate never goes above the cap, except
  when the limit of 4 applies, and the host logs that once.
- n stays fixed for the run. If the window moves to a display with another
  rate, Windows and Linux run at the new rate divided by n. On macOS, the
  display link picks the whole divisor nearest the start rate divided by n.
- `vsync: False` with a cap above 0 is a bad value. The host exits and
  names `max_frame_hz`.
- Lockstep, the Bridge and Headless ignore the cap. The web page ignores
  it, because no web API sets the `requestAnimationFrame` rate or a WebGPU
  present interval.

## Considered options

- The even rate nearest the cap, which is the CADisplayLink rule. Rejected:
  it gives 72 on 144 Hz, above the cap, and the 13.9 ms budget misses the
  unicorn game's Frames.
- An exact mean of 60 with a skip pattern. Rejected: at 144 Hz the hold
  times alternate between 20.8 ms and 13.9 ms, which Apple and Google call
  stutter. Images that the host shows again queue behind a render that takes
  longer than one refresh.
- A 60 Hz timer with vsync off. Rejected: it is even only on variable
  refresh rate displays, and it tears on fixed ones.
- A live setting in the Scene. Rejected for now: it needs a sokol setter
  for the interval, which upstream sokol does not have.

## Consequences

- A Frame can last more than one refresh. The glossary defines a Frame as
  one render and the Fixed steps before it.
- The interval rule is a pure procedure of the display rate and the cap, so
  a test covers it without a window.
