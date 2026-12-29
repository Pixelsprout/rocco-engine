import Font

## Walks one line of text the way `font_pen_next` does in `engine/font.odin`.
## `x` is in pixels at `Font.bake_size`.
Pen :: { face : Font.Face, x : F32, prev : [LineStart, After(U8)] }.{

	start : Font.Face -> Pen
	start = |face| { face, x: 0.0, prev: LineStart }

	x : Pen -> F32
	x = |pen| pen.x

	## The pen where it draws the character of `byte`: the kern goes before the
	## advance, as in the host.
	kerned : Pen, U8 -> Pen
	kerned = |pen, code| match pen.prev {
		LineStart => pen
		After(prev) => { ..pen, x: pen.x + kern(pen.face, { first: prev, second: known(code) }) }
	}

	## The pen after one byte of UTF-8. A character outside the font stands in
	## as '?', so a continuation byte adds nothing.
	byte : Pen, U8 -> Pen
	byte = |pen, code|
		if code.bitwise_and(0xC0) == 0x80 {
			pen
		} else {
			char = known(code)
			at = pen.kerned(code)
			{ ..at, x: at.x + advance(pen.face, char), prev: After(char) }
		}

	width : Font.Face, List(U8) -> F32
	width = |face, bytes| bytes.fold(Pen.start(face), Pen.byte).x
}

known : U8 -> U8
known = |byte| if (byte >= Font.first and byte <= Font.last) byte else '?'

advance : Font.Face, U8 -> F32
advance = |face, char| match face.advances.get((char - Font.first).to_u64()) {
	Ok(found) => found
	Err(_) => crash "Pen.advance: a font character is inside the table"
}

kern : Font.Face, { first : U8, second : U8 } -> F32
kern = |face, { first, second }| match face.kerns.get((first - Font.first).to_u64()) {
	Ok(row) => row.find_first(|pair| pair.second == second).map_ok(|pair| pair.advance) ?? 0.0
	Err(_) => crash "Pen.kern: a font character is inside the table"
}
