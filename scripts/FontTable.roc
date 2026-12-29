FontTable := [].{
	baked_path : Str
	baked_path = "engine/font_baked.odin"

	module_path : Str
	module_path = "packages/ui/Font.roc"

	# Each Str number is Roc literal text, copied from the Odin text, so the
	# generated table holds the same f32 values as the host.
	Metrics : { first : U8, last : U8, bake_size : Str, faces : List(Face) }

	# name is a font tag of the Vocabulary's Text.
	Face : { name : Str, line_height : Str, advances : List(Str), kerns : List(Kern) }

	Kern : { first : U8, second : U8, advance : Str }

	parse_baked : Str -> Try(Metrics, [MissingConstant(Str), BadConstantLine(Str), BadFaceLine(Str), BadGlyphLine(Str), BadKernLine(Str), KernRange(Str), GlyphCount(U64), ExponentNumber(Str)])
	parse_baked = |source| {
		var $section = Constants
		var $first = Missing
		var $last = Missing
		var $bake_size = Missing
		var $faces = []
		var $advances = []
		var $kerns = []
		# A trim drops the \r of a CRLF checkout, so Font.roc is the same on every OS.
		for line in source.split_on("\n").map(Str.trim) {
			match $section {
				Faces =>
					if line == "}" {
						$section = Constants
					} else {
						$faces = $faces.append(face_row(line)?)
					}
				Glyphs =>
					if line == "}" {
						$section = Constants
					} else if !line.starts_with(".") and line != "}," {
						$advances = $advances.append(glyph_advance(line)?)
					}
				Kerns =>
					if line == "}" {
						$section = Constants
					} else {
						$kerns = $kerns.append(kern(line)?)
					}
				Constants =>
					if line.starts_with("FONT_FACES := [") {
						$section = Faces
					} else if line.starts_with("FONT_GLYPHS := [") {
						$section = Glyphs
					} else if line.starts_with("FONT_KERNING := [") {
						$section = Kerns
					} else {
						match line.split_first(" :: ") {
							Ok({ before: "FONT_FIRST", after }) => {
								$first = Found(U8.from_str(after) ? |_| BadConstantLine(line))
							}
							Ok({ before: "FONT_LAST", after }) => {
								$last = Found(U8.from_str(after) ? |_| BadConstantLine(line))
							}
							Ok({ before: "FONT_BAKE_SIZE", after }) => {
								$bake_size = Found(f32_constant(line, after)?)
							}
							_ => {}
						}
					}
			}
		}
		first = match $first {
			Found(value) => value
			Missing => return Err(MissingConstant("FONT_FIRST"))
		}
		last = match $last {
			Found(value) => value
			Missing => return Err(MissingConstant("FONT_LAST"))
		}
		bake_size = match $bake_size {
			Found(value) => value
			Missing => return Err(MissingConstant("FONT_BAKE_SIZE"))
		}
		if last < first {
			return Err(GlyphCount($advances.len()))
		}
		chars = last.to_u64() - first.to_u64() + 1
		if $advances.len() != chars * $faces.len() {
			return Err(GlyphCount($advances.len()))
		}
		var $split = []
		for { name, line_height, kern_start, kern_end } in $faces {
			if kern_end < kern_start or kern_end > $kerns.len() {
				return Err(KernRange(name))
			}
			advances = $advances.sublist({ start: $split.len() * chars, len: chars })
			kerns = $kerns.sublist({ start: kern_start, len: kern_end - kern_start })
			$split = $split.append({ name, line_height, advances, kerns })
		}
		Ok({ first, last, bake_size, faces: $split })
	}

	font_module : Metrics -> Str
	font_module = |metrics| {
		tags = Str.join_with(metrics.faces.map(|face| face.name), ", ")
		arms = Str.join_with(metrics.faces.map(|face| "\t\t${face.name} => ${snake(face.name)}\n"), "")
		Str.join_with(
			[
				font_module_head,
				"\tfirst : U8\n\tfirst = ${metrics.first.to_str()}\n\n",
				"\tlast : U8\n\tlast = ${metrics.last.to_str()}\n\n",
				"\tbake_size : F32\n\tbake_size = ${metrics.bake_size}\n\n",
				"\t# Sizes are in pixels at bake_size. advances holds each character from first to\n",
				"\t# last. Row i of kerns holds the pairs whose first character is first + i.\n",
				"\tFace : { line_height : F32, advances : List(F32), kerns : List(List({ second : U8, advance : F32 })) }\n\n",
				"\tface : [${tags}] -> Face\n\tface = |font| match font {\n${arms}\t}\n}\n",
				Str.join_with(metrics.faces.map(|face| face_text(metrics, face)), ""),
			],
			"",
		)
	}
}

face_text : FontTable.Metrics, FontTable.Face -> Str
face_text = |{ first, last, .. }, face| {
	var $rows = ""
	for char in first.to(last) {
		$rows = $rows.concat(kern_row(face.kerns.keep_if(|pair| pair.first == char)))
	}
	name = snake(face.name)
	Str.join_with(
		[
			"\n${name} : Font.Face\n${name} = {\n",
			"\tline_height: ${face.line_height},\n",
			"\tadvances: [\n",
			Str.join_with(face.advances.map(|advance| "\t\t${advance},\n"), ""),
			"\t],\n\tkerns: [\n",
			$rows,
			"\t],\n}\n",
		],
		"",
	)
}

# SpaceGrotesk becomes space_grotesk.
snake : Str -> Str
snake = |tag| {
	var $bytes = []
	for byte in tag.to_utf8() {
		if byte >= 'A' and byte <= 'Z' {
			if !$bytes.is_empty() {
				$bytes = $bytes.append('_')
			}
			$bytes = $bytes.append(byte + 32)
		} else {
			$bytes = $bytes.append(byte)
		}
	}
	Str.from_utf8_lossy($bytes)
}

font_module_head : Str
font_module_head =
	\\# Generated by roc scripts/build.roc font-table from engine/font_baked.odin. Do not edit.
	\\# Ui.measure reads it, so a game measures text with the host's numbers.
	\\Font := [].{
	\\

kern_row : List({ first : U8, second : U8, advance : Str }) -> Str
kern_row = |pairs| match pairs {
	[] => "\t\t[],\n"
	[pair] => "\t\t[${kern_record(pair)}],\n"
	_ => "\t\t[\n${Str.join_with(pairs.map(|pair| "\t\t\t${kern_record(pair)},\n"), "")}\t\t],\n"
}

kern_record : { first : U8, second : U8, advance : Str } -> Str
kern_record = |pair| "{ second: ${pair.second.to_str()}, advance: ${pair.advance} }"

# .SpaceGrotesk = {ascent = 24.677114, line_height = 32, kern_start = 336, kern_end = 1221},
face_row : Str -> Try({ name : Str, line_height : Str, kern_start : U64, kern_end : U64 }, [BadFaceLine(Str), ExponentNumber(Str)])
face_row = |line| {
	{ before, after } = line.split_first(" = {") ? |_| BadFaceLine(line)
	field = |name, end| after.split_first("${name} = ").map_ok(|parts| parts.after)?.split_first(end).map_ok(|parts| parts.before)
	line_height = field("line_height", ",") ? |_| BadFaceLine(line)
	start = field("kern_start", ",") ? |_| BadFaceLine(line)
	end = field("kern_end", "}") ? |_| BadFaceLine(line)
	Ok({
		name: before.drop_prefix("."),
		line_height: number_text(line_height, BadFaceLine(line))?,
		kern_start: U64.from_str(start) ? |_| BadFaceLine(line),
		kern_end: U64.from_str(end) ? |_| BadFaceLine(line),
	})
}

# {advance = 7.225806, bearing = {0, 0}, rect = {0, 0, 0, 0}}, // ' '
glyph_advance : Str -> Try(Str, [BadGlyphLine(Str), ExponentNumber(Str)])
glyph_advance = |line| {
	after = line.split_first("{advance = ").map_ok(|parts| parts.after) ? |_| BadGlyphLine(line)
	text = after.split_first(",").map_ok(|parts| parts.before) ? |_| BadGlyphLine(line)
	number_text(text, BadGlyphLine(line))
}

# {pair = 0x2837, advance = 0.8}, // "(7"
kern : Str -> Try({ first : U8, second : U8, advance : Str }, [BadKernLine(Str), ExponentNumber(Str)])
kern = |line| {
	pair_text = line.split_first("{pair = ").map_ok(|parts| parts.after) ? |_| BadKernLine(line)
	hex = pair_text.split_first(",").map_ok(|parts| parts.before) ? |_| BadKernLine(line)
	pair = U16.from_str(hex) ? |_| BadKernLine(line)
	advance_text = line.split_first("advance = ").map_ok(|parts| parts.after) ? |_| BadKernLine(line)
	text = advance_text.split_first("}").map_ok(|parts| parts.before) ? |_| BadKernLine(line)
	advance = number_text(text, BadKernLine(line))?
	Ok({ first: pair.shr_zf_wrap(8).to_u8_wrap(), second: pair.to_u8_wrap(), advance })
}

# FONT_BAKE_SIZE :: f32(32)
f32_constant : Str, Str -> Try(Str, [BadConstantLine(Str), ExponentNumber(Str)])
f32_constant = |line, value|
	if value.starts_with("f32(") and value.ends_with(")") {
		number_text(value.drop_prefix("f32(").drop_suffix(")"), BadConstantLine(line))
	} else {
		Err(BadConstantLine(line))
	}

# Roc reads a number with no point as an integer, so 7 becomes 7.0. bad is the
# error for text that is not a number.
number_text : Str, [ExponentNumber(Str), ..others] -> Try(Str, [ExponentNumber(Str), ..others])
number_text = |text, bad|
	if text.contains("e") or text.contains("E") {
		Err(ExponentNumber(text))
	} else {
		match F32.from_str(text) {
			Ok(_) if text.contains(".") => Ok(text)
			Ok(_) => Ok("${text}.0")
			Err(_) => Err(bad)
		}
	}

# A \\ string reads escapes, so a backslash in the Odin text is written twice.
baked_sample : Str
baked_sample =
	\\FONT_FIRST :: 32
	\\FONT_LAST :: 34
	\\FONT_BAKE_SIZE :: f32(32)
	\\FONT_FACES := [Text_Font]Font_Face{
	\\	.PlainSans = {ascent = 24.5, line_height = 32, kern_start = 0, kern_end = 2},
	\\	.Mono = {ascent = 24.7, line_height = 32.5, kern_start = 2, kern_end = 2},
	\\}
	\\FONT_GLYPHS := [Text_Font][FONT_LAST - FONT_FIRST + 1]Font_Glyph{
	\\	.PlainSans = {
	\\		{advance = 7.225806, bearing = {0, 0}, rect = {0, 0, 0, 0}}, // ' '
	\\		{advance = 7, bearing = {-4, -23}, rect = {0, 0, 15, 29}}, // '!'
	\\		{advance = 7.7677417, bearing = {-4, -23}, rect = {16, 0, 16, 17}}, // '"'
	\\	},
	\\	.Mono = {
	\\		{advance = 14.5, bearing = {0, 0}, rect = {0, 0, 0, 0}}, // ' '
	\\		{advance = 14.5, bearing = {-4, -23}, rect = {0, 0, 15, 29}}, // '!'
	\\		{advance = 14.5, bearing = {-4, -23}, rect = {16, 0, 16, 17}}, // '"'
	\\	},
	\\}
	\\FONT_KERNING := [2]Font_Kern{
	\\	{pair = 0x2122, advance = -0.5419355}, // "!\\""
	\\	{pair = 0x2221, advance = 0.8}, // "\\"!"
	\\}

## The sample parses to its numbers, with .0 on a whole number, and each font gets its own glyphs and kern pairs.
expect FontTable.parse_baked(baked_sample) == Ok({
	first: 32,
	last: 34,
	bake_size: "32.0",
	faces: [
		{ name: "PlainSans", line_height: "32.0", advances: ["7.225806", "7.0", "7.7677417"], kerns: [{ first: 33, second: 34, advance: "-0.5419355" }, { first: 34, second: 33, advance: "0.8" }] },
		{ name: "Mono", line_height: "32.5", advances: ["14.5", "14.5", "14.5"], kerns: [] },
	],
})

## CRLF line ends parse the same as LF.
expect FontTable.parse_baked(Str.join_with(baked_sample.split_on("\n"), "\r\n")) == FontTable.parse_baked(baked_sample)

## A file with no FONT_LAST is refused.
expect FontTable.parse_baked(baked_sample.replace_first("FONT_LAST", "FONT_END")) == Err(MissingConstant("FONT_LAST"))

## A constant that is not a number is refused.
expect FontTable.parse_baked(baked_sample.replace_first("f32(32)", "f32(big)")) == Err(BadConstantLine("FONT_BAKE_SIZE :: f32(big)"))

## A glyph table shorter than FONT_LAST - FONT_FIRST + 1 for each font is refused.
expect FontTable.parse_baked(baked_sample.replace_first("FONT_LAST :: 34", "FONT_LAST :: 35")) == Err(GlyphCount(6))

## A glyph line with no advance is refused.
expect FontTable.parse_baked(baked_sample.replace_first("{advance = 7,", "{width = 7,")) == Err(BadGlyphLine("{width = 7, bearing = {-4, -23}, rect = {0, 0, 15, 29}}, // '!'"))

## A font line with no kern range is refused.
expect FontTable.parse_baked(baked_sample.replace_first(", kern_end = 2},", "},")) == Err(BadFaceLine(".PlainSans = {ascent = 24.5, line_height = 32, kern_start = 0},"))

## A font whose kern range runs past the table is refused.
expect FontTable.parse_baked(baked_sample.replace_first("kern_end = 2", "kern_end = 3")) == Err(KernRange("PlainSans"))

## A kern pair that is not hex is refused.
expect FontTable.parse_baked(baked_sample.replace_first("0x2122", "0xZZ")) == Err(BadKernLine("{pair = 0xZZ, advance = -0.5419355}, // \"!\\\"\""))

## A number in exponent form is refused, because the generator copies number text.
expect FontTable.parse_baked(baked_sample.replace_first("0.8}", "1e-05}")) == Err(ExponentNumber("1e-05"))

## The module groups the pairs by first character, one row per character.
expect {
	out = FontTable.parse_baked(baked_sample).map_ok(FontTable.font_module) ?? ""
	out.contains("\tkerns: [\n\t\t[],\n\t\t[{ second: 34, advance: -0.5419355 }],\n\t\t[{ second: 33, advance: 0.8 }],\n\t],\n")
		and out.contains("\tface : [PlainSans, Mono] -> Face\n\tface = |font| match font {\n\t\tPlainSans => plain_sans\n\t\tMono => mono\n\t}\n")
		and out.starts_with("# Generated by roc scripts/build.roc font-table")
}

## A row with more than one pair stacks them, one per line.
expect {
	pairs = [{ first: 84, second: 97, advance: "-1.5" }, { first: 84, second: 111, advance: "-1.25" }]
	kern_row(pairs) == "\t\t[\n\t\t\t{ second: 97, advance: -1.5 },\n\t\t\t{ second: 111, advance: -1.25 },\n\t\t],\n"
}
