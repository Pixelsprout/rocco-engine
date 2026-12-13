# 0051: A heightfield is a Pack asset that the game reads in `loaded`

Status: accepted, 2026-12-13. Approved with the Prefabs and heightfields
design (unicorn game, project H). Builds on: ADR 0003, ADR 0044, ADR 0046,
ADR 0050.

## Context

Same-step collision is pure Roc (ADR 0046). A game that walks on terrain
keeps the grid of heights in its Model and builds a Ground with
`Ground.heights`. The game must hold the height values themselves, so a
host heightfield Collider would not remove the need.

A game gets data from assets only through `loaded` and the Manifest. The
Manifest gives an Image its size, not its pixels. So the only route for
bulk data is Roc source. The unicorn game keeps 131,841 heights in a
generated `Heights.roc` of 878 KB. The Roc language server uses a lot of
memory on it, and each terrain change needs a rebuild.

ADR 0050 lets an Image hold data for a Surface shader, and keeps 16 bits
in its linear copy. It deferred a data kind to "the heightmap asset that
the game gets in `loaded`", for when the CPU needs the values. ADR 0044
says that the first import setting goes in a sidecar file named after its
asset.

## Decision

- A heightfield is a Pack asset with the `heightfield/` prefix. Its
  source is a greyscale PNG in `assets/heightfields/`, such as
  `assets/heightfields/world.png` for `heightfield/world`.
- A sidecar JSON file with the same base name, such as
  `assets/heightfields/world.json`, holds three import settings:
  `cell`, the distance in metres between two samples; `scale`, the
  metres of one step of a sample value; and `origin`, the world position
  of sample 0 as `[x, y, z]`. All three are required.
- The sample at column `c` and row `r` lies at
  `x = origin.x + c * cell`, `z = origin.z + r * cell`, with the height
  `y = origin.y + value * scale`. Columns run along `+x` and rows along
  `+z`. PNG row 0 is row 0.
- The host decodes a 16-bit grey PNG to its 16-bit values. An 8-bit grey
  PNG widens each value by 257, so that 255 becomes 65535. A colour PNG,
  a missing or bad sidecar, or a grid smaller than 2 by 2 gets id 0 and
  one log line, as ADR 0003 says for a failed load.
- The Manifest entry of a heightfield carries its grid:
  `{ columns, rows, cell, scale, origin, values : List(U16) }`, with the
  values row-major. Every other entry carries none. The `size` of the
  entry is the PNG size, as for an Image.
- The host reads the files once, when a Load first names the heightfield.
  It keeps the values on the CPU while a loaded Pack holds the asset, so
  each `loaded` whose Manifest names it carries the grid. The values
  cross the seam in `loaded` only, never in `step` or `view`.
- A heightfield has no GPU copy. A Surface shader that needs the heights
  loads the same picture as an Image (ADR 0050).
- A Prefab may name a heightfield with a property of the asset-name type.
  A Load of that Prefab then loads the heightfield (ADR 0043).
- A platform module, `Heightfield.roc`, finds a heightfield's grid in a
  Manifest and converts it to the record that `Ground.heights` takes.

## Considered options

- An Image whose Manifest entry carries its pixels. Rejected: every Image
  would keep a CPU copy, or need an import setting to ask for one. A data
  Image also pays for an sRGB copy and a mip chain that it never reads.
- Heights in Prefab JSON. Rejected: 131,841 numbers make a slow file to
  parse and a large git diff on each terrain change.
- A raw 16-bit file or EXR. Rejected: the host has no reader for either,
  and the Editor cannot show them. The host already decodes PNG, and
  every paint tool writes a 16-bit grey PNG.
- A fixed height range with no sidecar. Rejected: each game would write
  its metres in Roc source.
- A plain data asset that hands the game bytes or JSON. Rejected: Roc
  would parse scene data, and the Editor could not open it.
- A host heightfield Collider (engine task 95cvkeun). Not needed here:
  same-step collision needs the values in Roc. It stays a separate task.
- 32-bit float samples. Deferred: 16 bits at a 2 mm step cover 131 m,
  which is enough for the games that exist.

## Consequences

- The Manifest entry gains a field for heightfield and Prefab data. This
  is a Vocabulary change, and every game rebuilds.
- A loaded heightfield costs two bytes per sample on the CPU, and again
  in the game's Model.
- The web build needs a 16-bit decode, through stb's 16-bit loader.
- A game that both collides with terrain and shades it from the heights
  ships the picture twice: once as a heightfield and once as an Image.
  A later decision can let one file serve both.
- The Editor can show a heightfield and, later, paint it, because it is
  a PNG with a small sidecar.
