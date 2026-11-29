# Research: display frame pacing for a 60 fps cap

Date: 2026-11-30.
Status: open. Answers dex `cmkj524f`. Feeds the grilling "A frame rate cap on any display rate" (dex `u9cjvdto`) and the build task "A frame rate cap in the Launch window" (dex `9r284dfo`). This note decides nothing.

## Question

The build task wants a Window field that caps the frame rate, with a steady 60 fps on any display rate. Today the host never sets sokol's `swap_interval`, so it is 1. This note answers five questions:

1. Does CADisplayLink honour a preferred rate of 60 on a fixed 90 or 144 Hz display, and on a ProMotion display? What does macOS do when 60 does not divide the refresh rate?
2. What does a skip pattern (render on some vsyncs only) do to frame pacing and judder?
3. How do Chrome and Safari pace `requestAnimationFrame` (rAF) on a 144 Hz display, and can a page cap it to 60 with no judder?
4. On D3D11, what do DXGI sync intervals, flip-model swap chains and waitable swap chains give for a 60 cap at 144 Hz? On Linux GL, what does the swap interval give?
5. For each platform, which methods give an even 60, and what do they cost?

## Summary

- With vsync, a frame stays on screen for a whole number of refreshes. An even 60 fps needs a display that refreshes at a multiple of 60 (60, 120, 240 Hz), or a variable refresh rate (VRR) display. On a fixed 90 or 144 Hz display, no platform can show an even 60 with vsync. The even rates there are 90 or 45, and 144, 72 or 48.
- macOS: a CADisplayLink fires only at the screen's maximum rate divided by a whole number [A1]. A measurement on macOS 27.2.1 shows the rule: the link picks the rate whose frame interval is nearest to the preferred interval, and an exact tie goes to the higher rate (section 1). A preferred 60 gave an exact 60 on a 60 Hz display and on a 120 Hz ProMotion built-in display. By the same rule, 144 Hz gives 72 and 90 Hz is an exact tie between 90 and 45. Nobody tested a 90 or 144 Hz display for this note.
- A skip pattern for 60 on 144 Hz holds frames for 3, 2, 3, 2, 2 refreshes (20.8 ms and 13.9 ms). On 90 Hz it holds 2, 1 refreshes (22.2 ms and 11.1 ms). Apple calls this "micro stuttering" and Google calls it stutter. Both advise a lower rate that the display divides evenly [A9][G1].
- Browsers: Chromium ticks frames on every vblank, so rAF runs at 144 on a 144 Hz display [C1][C4]. WebKit by default picks a whole divisor of the display rate near 60: 72 on 144 Hz, 60 on 120 Hz, 90 on 90 Hz [W4][W7]. No web API sets the rAF rate or a WebGPU present interval [W1][W2][W3]. A page can skip callbacks to get an even 72 or 48 on 144 Hz, but not an even 60.
- D3D11: `Present(n)` shows each frame for at least n vblanks [M1]. At 144 Hz that gives 144, 72 or 48. The flip model and the waitable swap chain lower latency and power, but they do not change the set of rates [M3][M4]. An even 60 at 144 Hz needs VRR (flip model, tearing allowed, sync interval 0, and the app's own 60 Hz timer) or a 60 Hz display mode [M2][M7].
- Linux GL: the GLX and EGL swap interval n means "at most every n-th video frame" [K1][K4]. That is the same whole-divisor set. Mesa's Wayland EGL caps the interval at 1 [K5].
- macOS with an Adaptive-Sync display in full screen can show any rate in the display's range with `presentDrawable:afterMinimumDuration:`, so an even 60 works there [A8].

## sokol and rocco today

These facts come from the vendored sokol (`sokol-odin` pin `baf5f3e2`, `sokol/c/sokol_app.h`) and the rocco host.

- macOS Metal: `_sapp_macos_max_fps` returns `NSScreen.mainScreen.maximumFramesPerSecond` (line 5421). `_sapp_macos_mtl_start_display_link` makes the link with `[view displayLinkWithTarget:selector:]` and sets `preferredFrameRateRange` to `{p, p, p}`, where `p = max_fps / swap_interval` in integer division (lines 5461 to 5476). So the property is `preferredFrameRateRange`, not `preferredFramesPerSecond`. Apple lists `preferredFramesPerSecond` for iOS, iPadOS, tvOS, visionOS and Mac Catalyst only, not macOS [A3].
- `NSScreen.mainScreen` is the screen with the window that has keyboard focus [A6]. sokol reads it once, when the link starts. The link itself fires "in-sync with the display the view is on" [A5]. So with two screens at different rates, `p` can come from the wrong screen.
- macOS Metal frame time: `_sapp_macos_mtl_timing_update` uses the delta of `display_link.timestamp` (line 5436).
- D3D11: on Windows 10 and later, sokol makes a 2-buffer `FLIP_DISCARD` swap chain with `Windowed = true` (lines 8925 to 8945). It calls `SetMaximumFrameLatency(1)` (line 8997) and `Present(swap_interval, flags)` (lines 9103 to 9117).
- Linux: rocco builds sokol with `SOKOL_GLCORE` and no `SOKOL_FORCE_EGL` (`scripts/linux/build-sokol.sh`), so it uses GLX on X11. `_sapp_glx_swapinterval` calls `glXSwapIntervalEXT` or `glXSwapIntervalMESA` (line 12967).
- Web: sokol runs `emscripten_request_animation_frame_loop` (line 8385). rocco's web build is WebGPU. `engine/app.odin` keeps vsync on there, because "a browser presents only on its own refresh".
- rocco steps a fixed clock from the frame time and draws a blend of the previous and current Scene with `alpha` (`engine/time.odin`, `engine/frame.odin` lines 34 and 78).

## 1. CADisplayLink on fixed and ProMotion displays

### What Apple documents

- "Actual frame rates are always a factor of the maximum refresh rate of the device." "The system rounds, to the nearest factor, preferred frame rates that aren't a divisor of the maximum frame rate." The example: 26 or 35 on a 60 Hz device gives 30 [A1].
- `preferredFrameRateRange` is a best attempt. "The system typically provides a consistent frame rate by choosing one that's a factor of the display's maximum refresh rate." Low Power Mode, thermal state and accessibility settings can change the available rates [A2].
- On ProMotion, "you can't force a ProMotion display to show your content at any specific rate" [A4]. The iPad Pro table lists only 120, 60, 40, 30 and 24 Hz. The iPhone table also lists 80, 48, 20, 16, 15, 12 and 10 Hz [A4].
- WWDC21 says that on a 60 Hz display a request for 40 Hz "will automatically adjust itself to 30Hz" [A8]. That was an iPad example. The macOS measurement below gives 60 for the same request.
- `NSScreen.displayUpdateGranularity` gives the step between supported rates on a screen with fixed update rates [A7].

The documents do not say how a tie is broken, and they do not describe a fixed 90 or 144 Hz external display.

### Measurement on macOS 27.2.1

Machine: Apple M5 MacBook Pro, macOS 27.2.1. Screens:

- External 2560x1440 display at a fixed 60 Hz. `NSScreen` reports max 60 fps, and min and max refresh interval 16.67 ms.
- Built-in Liquid Retina XDR display in ProMotion mode. `NSScreen` reports max 120 fps, refresh interval 8.33 ms to 41.67 ms, and granularity 4.17 ms.

Method: a small Swift program opens a 200x200 borderless window on each screen. It makes the link the way sokol does, with `view.displayLink(target:selector:)` and `preferredFrameRateRange = {r, r, r}`. It records `timestamp` for 1.5 s per value of r, and reports the median interval. In every case the median interval was equal to `targetTimestamp - timestamp`. In the second run the 10th and 90th percentiles were equal to the median.

| Preferred r | 60 Hz fixed external | 120 Hz ProMotion built-in |
| ---: | ---: | ---: |
| 30 | 30 | 30 |
| 35 | 30 | 40 |
| 38 | 30 | 40 |
| 40 | 60 | 40 |
| 41 | 60 | 40 |
| 42 | 60 | 40 |
| 45 | 60 | 40 |
| 48 | 60 | 60 |
| 50 | 60 | 60 |
| 55 | 60 | 60 |
| 60 | **60** | **60** |
| 72 | 60 | 60 |
| 80 | 60 | 120 |
| 85 | 60 | 120 |
| 90 | 60 | 120 |
| 100 | 60 | 120 |
| 120 | 60 | 120 |

### The rule the data shows

- The link only fires at max/n: 60 and 30 on the external display, and 120, 60, 40 and 30 on the ProMotion display. A windowed link on the ProMotion display did not give 48 or 80. The reported granularity of 4.17 ms suggests that the panel itself supports those rates [A7].
- The link picks the rate whose interval is nearest to the preferred interval, not the rate nearest in Hz. On the 60 Hz display, 41 gave 60. Nearest in Hz would give 30. On the 120 Hz display, 85 gave 120. Nearest in Hz would give 60.
- An exact tie goes to the higher rate. 40 on 60 Hz (25 ms, midway between 16.67 ms and 33.33 ms) gave 60. 48 and 80 on 120 Hz gave 60 and 120.
- A preferred rate above the maximum gives the maximum [A1].

### What this means for 60 on each display

The rows for 90, 100, 144 and 165 Hz use the rule above. Nobody measured them.

| Display | Rates the link can give near 60 | Preferred 60 gives | Even 60 possible with the link |
| --- | --- | --- | --- |
| 60 Hz fixed | 60, 30 | 60 (measured) | yes |
| 120 Hz ProMotion | 120, 60, 40 | 60 (measured) | yes |
| 120 Hz fixed | 120, 60, 40 | 60 (rule, and Apple's factor rule [A1]) | yes |
| 90 Hz fixed | 90, 45 | exact tie: 90 by the tie rule, but float rounding can pick 45 | no |
| 100 Hz fixed | 100, 50 | 50 (16.67 ms is nearer 20 ms than 10 ms) | no |
| 144 Hz fixed | 144, 72, 48 | 72 (16.67 ms is 2.78 ms from 13.89 ms, 4.17 ms from 20.83 ms) | no |
| 165 Hz fixed | 165, 82.5, 55 | 55 (16.67 ms is 1.52 ms from 18.18 ms) | no |

sokol's current formula gives the same whole divisors: `swap_interval` 2 gives 72 at 144 Hz and 45 at 90 Hz. A host that wants a known rate can compute `max_fps / n` itself and pass that, so it does not depend on the tie rule. `targetTimestamp - timestamp` then reports the rate the link really gives [A1].

### Full screen and Adaptive-Sync

- macOS 12 and later support Adaptive-Sync external displays on Apple silicon Macs and some Intel Macs. The user turns on the Variable or Adaptive rate in Displays settings [A14].
- For Adaptive-Sync scheduling, the app must run in full screen. `NSScreen.minimumRefreshInterval` differs from `maximumRefreshInterval` on such a screen [A8].
- In that mode, `presentDrawable:afterMinimumDuration:` and `presentDrawable:atTime:` set the frame rate. WWDC21 shows a fixed 78 Hz and says the same technique gives "a user-adjustable FPS slider" [A8][A10][A11]. So an even 60 is possible on an Adaptive-Sync display whose range includes 60.
- A frame shown for less than the display's minimum rate can make the display briefly unavailable, which "could induce judder" [A8].
- `present(afterMinimumDuration:)` presents "as soon as possible after a previous drawable is visible for the specified duration" [A10]. On a fixed display, a new frame can only appear on a refresh [A8]. So at a fixed 144 Hz, a minimum duration of 1/60 s should hold each frame for 3 refreshes, which is an even 48 fps. This is an inference. Nobody tested it.
- The built-in ProMotion screen reports different min and max intervals, so it passes Apple's Adaptive-Sync check [A8]. Whether full-screen presents there give rates such as 48 or 50 was not tested.

### Changing the display mode

`CGDisplaySetDisplayMode` switches a display to another mode, for example a 60 Hz mode. The switch is synchronous. The mode lasts for the life of the program and reverts when it exits [A12]. The 14-inch and 16-inch MacBook Pro displays offer ProMotion and fixed 120, 60, 59.94, 50, 48 and 47.95 Hz rates. Apple advises users to "choose a refresh rate that divides evenly into the frame rate of your content" [A13].

## 2. What a skip pattern does

A skip pattern renders on some refreshes only, so that the mean rate is 60. Each frame then stays on screen for a whole number of refreshes, and the numbers differ from frame to frame. The table uses simple arithmetic: refresh period = 1 / rate, and the pattern spreads 60 frames over the refreshes in one second.

| Display | Refreshes per frame | Hold times | Pattern repeats | Hold range vs 16.67 ms |
| --- | --- | --- | --- | --- |
| 60 Hz | 1 | 16.67 ms | every frame | even |
| 75 Hz | 2, 1, 1, 1 | 26.67, 13.33, 13.33, 13.33 ms | 15 times a second | 0.80x to 1.60x |
| 90 Hz | 2, 1 | 22.22, 11.11 ms | 30 times a second | 0.67x to 1.33x |
| 100 Hz | 2, 2, 1 | 20, 20, 10 ms | 20 times a second | 0.60x to 1.20x |
| 120 Hz | 2 | 16.67 ms | every frame | even |
| 144 Hz | 3, 2, 3, 2, 2 | 20.83, 13.89 ms | 12 times a second | 0.83x to 1.25x |
| 165 Hz | 3, 3, 3, 2 | 18.18, 12.12 ms | 15 times a second | 0.73x to 1.09x |

At 144 Hz the 60 fps pattern renders on 5 of every 12 refreshes. Rendering on 2 of every 5 refreshes gives 57.6 fps, not 60.

What the platform owners say about uneven holds:

- Apple, WWDC18: a game that targets 60 but reaches 40 on a 60 Hz display "seems jittery". "This issue's known as micro stuttering or inconsistent frame pace." A game at a steady 30 looks smoother. The fix is to "target the frame rate your game can achieve" and to set a minimum duration with `presentAfterMinimumDuration` [A9].
- Apple, WWDC21: on a fixed display, "slow down your rendering to hit the next factor of the display's fastest refresh rate" [A8].
- Apple, CADisplayLink: "An app with a slower but consistent frame rate appears smoother to the user than an app that skips frames" [A1].
- Google, Android Frame Pacing: a 30 fps game on a 60 Hz display gives frame times such as "49 milliseconds, 16 milliseconds, 33 milliseconds". "Short frames followed by long frames are perceived by the player as stuttering" [G1].

rocco already draws each frame at the time of its own callback, with the `alpha` blend. So a skip pattern would keep each frame's content correct for its callback time. It cannot fix the hold times. At 144 Hz, motion moves in steps of 13.9 ms and 20.8 ms of game time, held for 13.9 ms and 20.8 ms. That uneven step is the judder.

## 3. Browsers and requestAnimationFrame

### The specs

- The HTML Standard leaves the rate to the browser. "This specification does not mandate any particular model for selecting rendering opportunities." Rendering opportunities follow "hardware constraints such as display refresh rates" and "typically occur at regular intervals". A browser "might drop to a more sustainable 30 rendering opportunities per second" instead of dropping frames now and then [W1].
- WebGPU presents a canvas during "update the rendering" of the event loop. `GPUCanvasConfiguration` has `device`, `format`, `usage`, `viewFormats`, `colorSpace`, `toneMapping` and `alphaMode`. It has no present mode, swap interval or frame rate [W2].
- A WHATWG proposal for a target frame rate for animations has been open since 2019 (whatwg/html#5025). It says pages today "have to deliberately 'do nothing' for some callbacks" to get a steady lower rate [W3].

### Chrome (Chromium main, 2026-11-29)

- macOS: `ExternalBeginFrameSourceMac` sends a BeginFrame on each display link callback. `vsync_subsampling_factor_` defaults to 1. When viz asks for a longer interval, the source sets a whole-number subsampling factor, so any lower rate is the display rate divided by a whole number [C1].
- Windows: `VSyncThreadWinDXGI` waits on `IDXGIOutput::WaitForVBlank` of the primary monitor [C4].
- `kThrottleMainFrameTo60Hz` is on by default only on Android. When on, it acts only on refresh intervals below 8.33 ms / 0.9 (faster than about 108 Hz), and the comment says it ignores 90 Hz displays on purpose. It throttles to 0.9 times twice the refresh interval, so main frames land on every second vblank. The comment names 144 Hz, which gives 72 [C2][C3].
- So on a 144 Hz display, Chrome's rendering updates, and the rAF callbacks in them, run at 144 per second. A page cannot change this.

### Safari (WebKit main, 2026-11-29)

- The UI process runs a `CVDisplayLink` per display and reads the display's nominal rate as a whole number [W6].
- The page rate comes from `preferredFramesPerSecond(throttlingReasons, nominalFramesPerSecond, preferFrameRatesNear60FPS)` [W8]. The setting "Prefer Page Rendering Updates near 60fps" defaults to on, except on visionOS [W7].
- With that setting on, `framesPerSecondNearestFullSpeed` returns the display rate divided by a whole number near 60 [W4]:
  - 60 Hz gives 60, 90 Hz gives 90, 120 Hz gives 60, 144 Hz gives 72.
  - The code divides two unsigned integers before it rounds, so the fraction is lost. 165 Hz gives 82, where a rounded ratio would give 55.
- The display link wakes the page only on updates where `updateIndex % (display rate / page rate) == 0`, when the page rate divides the display rate [W5]. So 72 on 144 Hz is every second vblank, which is even.
- Low Power Mode and some other throttling reasons halve the rate [W4].
- WebGPU canvases: since August 2026, WebKit main has a `WebGPUFramePacer`. After 4 presents in a row that stall for 1 ms or more, it steps the page down a ladder of `display rate / n` rates, and it steps back up when presents stop stalling [W9]. The page then runs at the lower of the default rate and the canvas rate [W8]. Which Safari release ships this is not known.
- In a 2024 WebKit bug about rates above 120 Hz, Simon Fraser wrote: "We tested a 144Hz display with a Mac and the settings worked as expected" [W10].

### Can a page cap rAF to 60 with no judder?

Only where the rAF rate is a multiple of 60. A page can skip callbacks and use the rAF timestamp to count time. That gives an even rate only when the cap divides the rAF rate.

| Display | Chrome rAF | Even page rates | Safari rAF (default) | Even page rates |
| --- | --- | --- | --- | --- |
| 60 Hz | 60 | 60, 30 | 60 | 60, 30 |
| 90 Hz | 90 | 90, 45 | 90 | 90, 45 |
| 120 Hz | 120 | 120, 60 | 60 | 60, 30 |
| 144 Hz | 144 | 144, 72, 48 | 72 | 72, 36 |

60 on Safari's 72 Hz callbacks is worse than 60 on 144 Hz. The page would render 5 of every 6 callbacks, so one frame in five stays for 27.8 ms and the others for 13.9 ms.

## 4. D3D11 and Linux GL

### D3D11 and DXGI

- Sync interval: for flip-model swap chains, 1 to 4 means "Synchronize presentation for at least n vertical blanks". 0 cancels the rest of the previous frame's time [M1]. At 144 Hz, intervals 1, 2 and 3 give 144, 72 and 48. At 90 Hz they give 90, 45 and 30. No interval gives 60.
- With several outputs, Present syncs to the output that holds the largest part of the window [M1].
- Flip model: lower power use than the blt model. In independent flip, the DWM can sleep, and frames reach the screen "with the same efficiency as fullscreen exclusive" [M4]. It does not change the vblank rule.
- Waitable swap chain (`DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT`): the app waits until the swap chain can take a new frame before it starts the frame. This removes up to "almost a full extra frame" of latency. With latency 1, the app "will only render after each VSync, minimizing power consumption" [M3]. It changes when the app starts work, not the rate. sokol already sets the device latency to 1.
- VRR: needs tearing support. Create a flip-model swap chain with `DXGI_SWAP_CHAIN_FLAG_ALLOW_TEARING` and present with sync interval 0 and `DXGI_PRESENT_ALLOW_TEARING`. This works in windowed and borderless full-screen mode. Disabling vsync "does not necessarily uncap your frame rate" [M2]. The app then sets the rate with its own timer. `CREATE_WAITABLE_TIMER_HIGH_RESOLUTION` (Windows 10 1803 and later) is for waits where "a few milliseconds" of error is too much [M8]. On a fixed-rate display the same method tears.
- Mode switch: a full-screen swap chain with `DXGI_SWAP_CHAIN_FLAG_ALLOW_MODE_SWITCH` can change the display mode [M7]. sokol creates a windowed swap chain, never calls `SetFullscreenState`, and turns off Alt-Enter (line 9004). So its `RefreshRate = 60/1` does not switch modes.
- `IDXGISwapChainMedia::SetPresentDuration` asks for a custom refresh rate without a mode switch. It is for media apps, and it works only on integrated panels. On an external display, `CheckPresentDurationSupport` returns 0 for both bounds [M5][M6].

### Linux GL

- `glXSwapIntervalEXT` sets "the minimum number of video frame periods per buffer swap". "A value of two means that the color buffers will be swapped at most every other video frame" [K1]. `glXSwapIntervalMESA` has the same meaning [K1]. So 144 Hz gives 144, 72 or 48, the same as D3D11.
- `GLX_EXT_swap_control_tear` allows a negative interval: a late swap happens without sync, which tears instead of waiting [K2].
- `GLX_OML_sync_control` lets `glXSwapBuffersMscOML` target an exact refresh count (MSC), or the next MSC where `MSC % divisor = remainder` [K3]. It can schedule a stable 5-in-12 pattern at 144 Hz, but each frame still holds a whole number of refreshes.
- `eglSwapInterval` has the same meaning, and the value is clamped to `EGL_MIN_SWAP_INTERVAL` and `EGL_MAX_SWAP_INTERVAL` [K4].
- Mesa's Wayland EGL sets the maximum interval to 1, because it paces with Wayland frame callbacks [K5]. So under native Wayland EGL, only 0 and 1 work.

## 5. Methods that give an even 60, and their cost

| Platform | Method | Even 60 on | Cost |
| --- | --- | --- | --- |
| macOS Metal | Display link at `max_fps / n` with n = max / 60 (sokol `swap_interval` or `preferredFrameRateRange`) | 60 Hz, 120 Hz fixed or ProMotion (measured for 60 and ProMotion) | None beyond vsync. A lower rate holds each frame longer. |
| macOS Metal | Full screen, Adaptive-Sync display, `presentDrawable:afterMinimumDuration:1/60` | Adaptive-Sync displays whose range includes 60 [A8] | Full screen only. Needs a supported Mac and display, with Variable mode on [A14]. |
| macOS | `CGDisplaySetDisplayMode` to a 60 Hz mode | Displays that list a 60 Hz mode [A12][A13] | Changes the whole display for the life of the program. The switch is synchronous. |
| Windows D3D11 | `Present(n)` with n = rate / 60 | 60, 120, 240 Hz [M1] | None beyond vsync. |
| Windows D3D11 | Flip model, `ALLOW_TEARING`, `Present(0, ALLOW_TEARING)`, own 60 Hz timer | VRR displays whose range includes 60 [M2] | Tears on a fixed display. The app owns timing [M8]. |
| Windows D3D11 | Full-screen swap chain with a 60 Hz mode and `ALLOW_MODE_SWITCH` | Displays with a 60 Hz mode [M7] | Mode switch, exclusive full screen. sokol is windowed. |
| Windows D3D11 | `IDXGISwapChainMedia::SetPresentDuration` | Integrated panels that report support [M5][M6] | Media API. External displays return no support. |
| Linux GLX | `glXSwapIntervalEXT(n)` with n = rate / 60 | 60, 120 Hz [K1] | None beyond vsync. |
| Linux GLX | `glXSwapBuffersMscOML` with a divisor | Same rates as the swap interval [K3] | More control, same whole-refresh limit. |
| Web | Skip rAF callbacks | 60 and 120 Hz in Chrome; Safari gives 60 on 120 Hz by itself [W4] | No method gives 60 on 90 or 144 Hz. |

Costs that apply on every platform:

- Tearing: only the VRR methods and sync interval 0 present off the vblank [M1][M2][K2].
- Power: higher refresh rates cost power [A4]. Rendering 60 fps while a display updates at 120 Hz updates the screen twice per frame [G1]. A waitable swap chain with latency 1 renders only after each vsync [M3].
- Latency: a lower even rate (48 or 45) holds each frame longer, so the time from input to screen grows by about one frame period at that rate. The waitable swap chain removes up to one queued frame [M3].

### Notes for the grilling

These notes record arithmetic, not a decision.

- On a fixed display, the only even rates are `max / n`. A cap of 60 can mean "the largest even rate at or below 60" (n = ceiling of max / 60) or "the even rate nearest to 60". The first gives 48 on 144 Hz, 45 on 90 Hz, 55 on 165 Hz and 50 on 100 Hz. The second gives 72 on 144 Hz.
- The build task's reason for the cap is frames of 12 to 16 ms in the unicorn game. 72 fps gives a 13.9 ms budget, which those frames miss. 48 fps gives 20.8 ms.
- The build task's "Done when" names 60 Hz and 120 Hz displays. The measurement shows that a preferred 60 gives an exact 60 on both on macOS.

## Gaps

- No 90, 100, 144 or 165 Hz display was tested. The macOS rows for those rates use the rule from the 60 Hz and 120 Hz measurement. At 90 Hz the preferred 60 is an exact tie, so the result can be 90 or 45.
- The measurement used small borderless windows, not full screen. Full-screen behaviour on the ProMotion display, including `presentDrawable:afterMinimumDuration:` at rates such as 48 or 50, was not tested.
- `presentDrawable:afterMinimumDuration:` on a fixed-rate display was not tested. The 48 fps at 144 Hz figure is an inference from the docs.
- The WWDC21 iPad example (40 gives 30 on a 60 Hz display) differs from the macOS 27.2.1 result (40 gives 60). The note cannot say if the rule differs by platform or changed over time.
- Which Safari release has WebKit's `WebGPUFramePacer` is not known. Shipping Safari versions were not checked against WebKit main.
- Chrome's rAF rate was read from source, not measured. Chrome on Windows waits on the primary monitor's vblank. Its behaviour for a window on a second monitor with a different rate was not checked.
- Browser behaviour on VRR displays was not found in any primary source.
- Windows VRR in a normal window (not borderless full screen) depends on driver and Windows settings. No Microsoft source for this was read.
- Linux: the rocco build uses GLX on X11. Under a Wayland session it runs through Xwayland. How Xwayland and Mesa's current X11 path honour a GLX swap interval of 2 was not read. Linux VRR was not researched.

## Sources

Apple

- [A1] CADisplayLink, "Preferred and Actual Frame Rates". https://developer.apple.com/documentation/quartzcore/cadisplaylink
- [A2] CADisplayLink.preferredFrameRateRange. https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframeraterange
- [A3] CADisplayLink.preferredFramesPerSecond (availability list has no macOS). https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframespersecond
- [A4] Optimizing iPhone and iPad apps to support ProMotion displays. https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays
- [A5] NSView.displayLink(target:selector:). https://developer.apple.com/documentation/appkit/nsview/displaylink(target:selector:)
- [A6] NSScreen.main. https://developer.apple.com/documentation/appkit/nsscreen/main
- [A7] NSScreen.displayUpdateGranularity. https://developer.apple.com/documentation/appkit/nsscreen/displayupdategranularity
- [A8] WWDC21 session 10147, "Optimize for variable refresh rate displays". https://developer.apple.com/videos/play/wwdc2021/10147/
- [A9] WWDC18 session 612, "Metal Game Performance Optimization". https://developer.apple.com/videos/play/wwdc2018/612/
- [A10] MTLDrawable.present(afterMinimumDuration:). https://developer.apple.com/documentation/metal/mtldrawable/present(afterminimumduration:)
- [A11] MTLDrawable.present(at:). https://developer.apple.com/documentation/metal/mtldrawable/present(at:)
- [A12] CGDisplaySetDisplayMode. https://developer.apple.com/documentation/coregraphics/cgdisplaysetdisplaymode(_:_:_:)
- [A13] Apple Support 102297, "Change the refresh rate on your MacBook Pro or Apple display". https://support.apple.com/en-us/102297
- [A14] Apple Support 102144, "Use an Adaptive Sync external display with your Mac". https://support.apple.com/en-us/102144

Web specs and WebKit (WebKit main at `88f017c3`, 2026-11-29)

- [W1] HTML Standard, event loop processing model, "rendering opportunity". https://html.spec.whatwg.org/multipage/webappapis.html#rendering-opportunity
- [W2] WebGPU, W3C Candidate Recommendation Draft, 16 November 2026, sections on `GPUCanvasConfiguration` and updating the rendering of a WebGPU canvas. https://www.w3.org/TR/webgpu/#canvas-configuration
- [W3] whatwg/html#5025, "Allow animations to be given a target framerate" (open). https://github.com/whatwg/html/issues/5025
- [W4] `AnimationFrameRate.cpp`, `framesPerSecondNearestFullSpeed` and `preferredFramesPerSecond`. https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebCore/platform/graphics/AnimationFrameRate.cpp#L35-L65
- [W5] `DisplayUpdate.cpp`, `relevantForUpdateFrequency`. https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebCore/platform/graphics/DisplayUpdate.cpp#L35-L43
- [W6] `UIProcess/DisplayLink.cpp` (`notifyObserversDisplayDidRefresh`) and `UIProcess/mac/DisplayLinkMac.cpp` (`nominalFramesPerSecondFromDisplayLink`). https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebKit/UIProcess/DisplayLink.cpp#L185-L215 and https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebKit/UIProcess/mac/DisplayLinkMac.cpp#L85-L95
- [W7] `UnifiedWebPreferences.yaml`, `PreferPageRenderingUpdatesNear60FPSEnabled`. https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WTF/Scripts/Preferences/UnifiedWebPreferences.yaml#L5153-L5161
- [W8] `Page.cpp`, `preferredRenderingUpdateFramesPerSecond`. https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebCore/page/Page.cpp#L3055-L3092
- [W9] `WebGPUFramePacer.cpp` and `GPUCanvasContextCocoa.mm` (`updateFramePacing`). First commit `186929fd217c`, 2026-08-07. https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebCore/platform/graphics/WebGPUFramePacer.cpp and https://github.com/WebKit/WebKit/blob/88f017c336b81349f93ae3097eb2fd9d2631e6c9/Source/WebCore/html/canvas/GPUCanvasContextCocoa.mm#L826-L856
- [W10] WebKit bug 272753, comment 3. https://bugs.webkit.org/show_bug.cgi?id=272753

Chromium (main at `e1a5d3e3`, 2026-11-29)

- [C1] `external_begin_frame_source_mac.cc` (`SetPreferredInterval`, display link callback) and `.h` (default `vsync_subsampling_factor_ = 1`). https://github.com/chromium/chromium/blob/e1a5d3e3b83178fb5400e7b482926df58ad4a88a/components/viz/service/frame_sinks/external_begin_frame_source_mac.cc#L448-L488 and https://github.com/chromium/chromium/blob/e1a5d3e3b83178fb5400e7b482926df58ad4a88a/components/viz/service/frame_sinks/external_begin_frame_source_mac.h#L97-L98
- [C2] `cc/base/features.cc`, `kThrottleMainFrameTo60Hz`. https://github.com/chromium/chromium/blob/e1a5d3e3b83178fb5400e7b482926df58ad4a88a/cc/base/features.cc#L181-L187
- [C3] `cc/scheduler/scheduler_state_machine.cc`, `GetMainFrameThrottledInterval`. https://github.com/chromium/chromium/blob/e1a5d3e3b83178fb5400e7b482926df58ad4a88a/cc/scheduler/scheduler_state_machine.cc#L1476-L1502
- [C4] `ui/gl/vsync_thread_win_dxgi.cc`, `WaitForVSyncImpl`. https://github.com/chromium/chromium/blob/e1a5d3e3b83178fb5400e7b482926df58ad4a88a/ui/gl/vsync_thread_win_dxgi.cc#L132-L159

Microsoft

- [M1] IDXGISwapChain::Present. https://learn.microsoft.com/en-us/windows/win32/api/dxgi/nf-dxgi-idxgiswapchain-present
- [M2] Variable refresh rate displays. https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/variable-refresh-rate-displays
- [M3] Reduce latency with DXGI 1.3 swap chains. https://learn.microsoft.com/en-us/windows/uwp/gaming/reduce-latency-with-dxgi-1-3-swap-chains
- [M4] DirectX Developer Blog, "For best performance, use DXGI flip model". https://devblogs.microsoft.com/directx/dxgi-flip-model/
- [M5] IDXGISwapChainMedia. https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_3/nn-dxgi1_3-idxgiswapchainmedia
- [M6] IDXGISwapChainMedia::CheckPresentDurationSupport. https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_3/nf-dxgi1_3-idxgiswapchainmedia-checkpresentdurationsupport
- [M7] DXGI overview, "Switching modes". https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/d3d10-graphics-programming-guide-dxgi
- [M8] CreateWaitableTimerExW. https://learn.microsoft.com/en-us/windows/win32/api/synchapi/nf-synchapi-createwaitabletimerexw

Khronos and Mesa

- [K1] GLX_EXT_swap_control and GLX_MESA_swap_control. https://github.com/KhronosGroup/OpenGL-Registry/blob/main/extensions/EXT/EXT_swap_control.txt and https://github.com/KhronosGroup/OpenGL-Registry/blob/main/extensions/MESA/GLX_MESA_swap_control.txt
- [K2] GLX_EXT_swap_control_tear. https://github.com/KhronosGroup/OpenGL-Registry/blob/main/extensions/EXT/GLX_EXT_swap_control_tear.txt
- [K3] GLX_OML_sync_control. https://github.com/KhronosGroup/OpenGL-Registry/blob/main/extensions/OML/GLX_OML_sync_control.txt
- [K4] eglSwapInterval reference page. https://github.com/KhronosGroup/EGL-Registry/blob/main/sdk/docs/man/eglSwapInterval.xml
- [K5] Mesa `platform_wayland.c`, `dri2_wl_setup_swap_interval` (main at `fe06c784`). https://gitlab.freedesktop.org/mesa/mesa/-/blob/fe06c784531ec3c4eef39465c43953215a8bf769/src/egl/drivers/dri2/platform_wayland.c#L2399-L2408

Google

- [G1] Android Frame Pacing library. https://developer.android.com/games/sdk/frame-pacing

Local

- sokol: `sokol-odin/sokol/c/sokol_app.h` at the `sokol-odin` pin `baf5f3e2`.
- rocco: `engine/app.odin`, `engine/time.odin`, `engine/frame.odin`, `scripts/linux/build-sokol.sh`.
- Measurement: a Swift probe run on 2026-11-30, described in section 1. It is not committed.
