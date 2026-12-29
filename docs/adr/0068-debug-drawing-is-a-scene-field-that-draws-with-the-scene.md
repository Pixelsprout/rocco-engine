# 0068: Debug drawing is a Scene field that draws with the Scene

Status: accepted, 2026-12-29. Ticket czru7n07.
Builds on: ADR 0004, ADR 0009, ADR 0014, ADR 0036, ADR 0048.

## Context

A game cannot show what it computes: a Raycast, the size of a Collider or
the target of an enemy. A thin cube Draw can stand in for a line, but its
width changes with distance and it casts a shadow. The Editor's Scene pane
needs the same lines and labels for its gizmos.

`view` describes the frame, and the host owns the drawing. A draw call from
`step` would break that rule.

## Decision

- **One field.** `Scene.debug` holds `lines`, `texts` and `colliders`.
  `Debug.off` is in `Scene.empty`. With it, the host submits nothing and
  makes no GPU buffer or pipeline.
- **No interpolation.** The host takes the field from the current Scene. A
  line has no id to pair by.
- **Lines.** A line has two world points, a linear colour with alpha and a
  `depth` of `Tested` or `OnTop`. Lines draw at the end of the Main pass,
  because only that pass has the depth of the Scene. So bloom, Post shaders,
  exposure and the tone map change them. `Tested` lines draw first.
- **Width.** Each line is one instance that the vertex shader widens to 1.5
  logical pixels. The host projects each end and cuts the line at the near
  plane, so the shader never divides by a `w` of zero or less.
- **Depth offset.** The host scales the depth of a line by 1.001 toward the
  camera. A line on a surface then shows without flicker.
- **Colliders.** One flag draws every Collider in one colour, on top, at the
  world Pose that the Queries test. A Box takes 12 lines, a Sphere 72 and a
  Capsule 100.
- **Text.** The host projects the point and adds the characters to the UI
  quads, in the default UI font. The UI keeps its quads at the `ui_quads` capacity, and the text
  takes the rest. Text draws under the UI, after the tone map, and does not
  test depth.
- **Capacity.** The host draws at most 16384 lines, those of the game first.
  It counts lines before it cuts them to the view, so the limit does not
  depend on the camera. Past the limit, it logs once.
- **Shaders.** `engine/shaders/debug_lines.glsl` generates MSL, GLSL, HLSL
  and WGSL with the other engine shaders. A shader attribute must not have a
  WGSL reserved word, such as `from`, as its name. sokol-shdc accepts it and
  only the browser refuses it.
- **Bridge.** The `scene` reply has the field as the game wrote it. It does
  not list the lines that the host makes for Colliders.

## Considered options

- A `Line` leaf in the Node tree. Rejected: a debug line must show world
  results such as a hit point, and it would then need an id and a Pose.
- The line primitive of the GPU. Rejected: it is one device pixel wide, so
  it almost disappears on a Retina display.
- Lines after the tone map. Rejected: the Post pass has no Scene depth, and
  a copy of the depth would cost every game that draws a line a pass.
- A `Launch.capacity` field for lines. Rejected for now: every game would
  state a size for a tool that is off. Add one when a tool reaches the limit.
- Text as billboards in the 3D view. Rejected: the text would shrink with
  distance and need a second font path.

## Consequences

- A bright scene with bloom can put a halo round a line whose colour is
  above the bloom threshold.
- A line colour is not the exact colour on the screen, but a text colour is.
- The Editor can send its gizmos through this field. Picking a gizmo stays
  the Editor's own work.
- The uniform buffer reserves two more blocks. `DRAW_LIMIT` does not change.
