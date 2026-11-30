## A JSON value, written the way Python's json module writes it.
JsonValue := [Null, Bool(Bool), Int(I64), Float(F64), String(Str), Array(List(JsonValue)), Object(List({ key : Str, value : JsonValue }))].{

	## The text of `json.dumps(value, indent=2)`, with no final newline.
	to_pretty_str : JsonValue -> Str
	to_pretty_str = |value| write(value, "\n")
}

# newline is the line break and indent before this value's own closing bracket.
write : JsonValue, Str -> Str
write = |value, newline| match value {
	Null => "null"
	Bool(flag) => if (flag) "true" else "false"
	Int(number) => number.to_str()
	Float(number) => float_text(number)
	String(text) => quote(text)
	Array(items) =>
		if items.is_empty() {
			"[]"
		} else {
			inner = "${newline}  "
			"[${inner}${Str.join_with(items.map(|item| write(item, inner)), ",${inner}")}${newline}]"
		}

	Object(members) =>
		if members.is_empty() {
			"{}"
		} else {
			inner = "${newline}  "
			lines = members.map(|{ key, value: member }| "${write(String(key), inner)}: ${write(member, inner)}")
			"{${inner}${Str.join_with(lines, ",${inner}")}${newline}}"
		}
}

# F64.to_str and Python's repr pick the same shortest digits. Only the layout
# differs, so this takes the digits apart and lays them out Python's way.
float_text : F64 -> Str
float_text = |number| {
	if number.is_nan() {
		return "NaN"
	}
	if number.is_infinite() {
		return if (number.is_negative()) "-Infinity" else "Infinity"
	}
	text = number.to_str()
	sign = if (text.starts_with("-")) "-" else ""
	(mantissa, exponent) = match text.drop_prefix("-").split_first("e") {
		Ok({ before, after }) => (before, I64.from_str(after.drop_prefix("+")) ?? crash "JsonValue.float_text: F64.to_str wrote a bad exponent")
		Err(NotFound) => (text.drop_prefix("-"), 0)
	}
	(whole, fraction) = match mantissa.split_first(".") {
		Ok({ before, after }) => (before.to_utf8(), after.to_utf8())
		Err(NotFound) => (mantissa.to_utf8(), [])
	}
	all_digits = List.join([whole, fraction])
	leading_zeros = all_digits.find_first_index(|digit| digit != '0') ?? all_digits.len()
	significant = all_digits.drop_first(leading_zeros)
	digits = significant.take_first(significant.find_last_index(|digit| digit != '0').map_ok(|last| last + 1) ?? 0)
	# The digits are 0.d1d2d3... times ten to the power of point.
	point = whole.len().to_i64_wrap() + exponent - leading_zeros.to_i64_wrap()
	count = digits.len().to_i64_wrap()
	text_of = |bytes| Str.from_utf8(bytes) ?? crash "JsonValue.float_text: digits are UTF-8"
	zeros = |amount| "0".repeat(amount.to_u64_try() ?? crash "JsonValue.float_text: a zero count is positive")
	body =
		if digits.is_empty() {
			"0.0"
		} else if point < -3 or point > 16 {
			power = point - 1
			first = text_of(digits.take_first(1))
			rest = if (count > 1) ".${text_of(digits.drop_first(1))}" else ""
			power_sign = if (power < 0) "-" else "+"
			magnitude = if (power < 0) -power else power
			"${first}${rest}e${power_sign}${if (magnitude < 10) "0" else ""}${magnitude.to_str()}"
		} else if point <= 0 {
			"0.${zeros(-point)}${text_of(digits)}"
		} else if point >= count {
			"${text_of(digits)}${zeros(point - count)}.0"
		} else {
			split = point.to_u64_try() ?? crash "JsonValue.float_text: the point is inside the digits"
			"${text_of(digits.take_first(split))}.${text_of(digits.drop_first(split))}"
		}
	"${sign}${body}"
}

# Python's ensure_ascii: the quote, the backslash and every character outside
# space to tilde become a short escape or a \uXXXX escape.
quote : Str -> Str
quote = |text| {
	var $out = "\""
	for point in code_points(text.to_utf8()) {
		$out = Str.concat(
			$out,
			match point {
				0x22 => "\\\""
				0x5c => "\\\\"
				0x0a => "\\n"
				0x0d => "\\r"
				0x09 => "\\t"
				0x08 => "\\b"
				0x0c => "\\f"
				_ if point >= 0x20 and point < 0x7f => Str.from_utf8([point.to_u8_wrap()]) ?? crash "JsonValue.quote: ASCII is UTF-8"
				_ if point >= 0x10000 => {
					offset = point - 0x10000
					"${hex4(0xd800 + offset // 0x400)}${hex4(0xdc00 + offset.bitwise_and(0x3ff))}"
				}
				_ => hex4(point)
			},
		)
	}
	"${$out}\""
}

hex4 : U32 -> Str
hex4 = |unit| {
	digits = "0123456789abcdef".to_utf8()
	nibbles = [0x1000, 0x100, 0x10, 1].map(|place| digits.get((unit // place).bitwise_and(0xf).to_u64()) ?? crash "JsonValue.hex4: a nibble is under 16")
	"\\u${Str.from_utf8(nibbles) ?? crash "JsonValue.hex4: hex digits are UTF-8"}"
}

# The input is a Str's bytes, so it is valid UTF-8.
code_points : List(U8) -> List(U32)
code_points = |bytes| {
	var $points = []
	var $index = 0
	while $index < bytes.len() {
		lead = (bytes.get($index) ?? 0).to_u32()
		width = if (lead < 0x80) 1 else if (lead < 0xe0) 2 else if (lead < 0xf0) 3 else 4
		start = if (width == 1) lead else if (width == 2) lead.bitwise_and(0x1f) else if (width == 3) lead.bitwise_and(0x0f) else lead.bitwise_and(0x07)
		var $point = start
		var $next = 1
		while $next < width {
			$point = $point * 64 + ((bytes.get($index + $next) ?? 0).to_u32().bitwise_and(0x3f))
			$next = $next + 1
		}
		$points = $points.append($point)
		$index = $index + width
	}
	$points
}

## An object writes one member per line, indented by two spaces.
expect {
	value = JsonValue.Object([{ key: "a", value: JsonValue.Int(1) }, { key: "b", value: JsonValue.Null }])
	expected =
		\\{
		\\  "a": 1,
		\\  "b": null
		\\}
	value.to_pretty_str() == expected
}

## Nested values indent two more spaces per level. Empty ones stay on one line.
expect {
	inner = JsonValue.Object([{ key: "b", value: JsonValue.Array([JsonValue.Int(1), JsonValue.Object([]), JsonValue.Bool(True)]) }, { key: "c", value: JsonValue.Array([]) }])
	value = JsonValue.Object([{ key: "a", value: inner }, { key: "d", value: JsonValue.Null }])
	expected =
		\\{
		\\  "a": {
		\\    "b": [
		\\      1,
		\\      {},
		\\      true
		\\    ],
		\\    "c": []
		\\  },
		\\  "d": null
		\\}
	value.to_pretty_str() == expected
}

## A float has Python's repr: the shortest digits that read back, ".0" on a
## whole number, and an exponent below 1e-4 or from 1e16.
expect {
	floats : List(F64)
	floats = [10.0, 0.1 + 0.2, 0.00001, 1.0e16, 1.0e15, 123456789012345680.0, 0.0001, -0.0, 5.0e-324, 1.5e300, 123456789.123, -2.5e-7, F64.nan, F64.infinity, -F64.infinity]
	actual = Str.join_with(floats.map(|number| JsonValue.Float(number).to_pretty_str()), ", ")
	actual == "10.0, 0.30000000000000004, 1e-05, 1e+16, 1000000000000000.0, 1.2345678901234568e+17, 0.0001, -0.0, 5e-324, 1.5e+300, 123456789.123, -2.5e-07, NaN, Infinity, -Infinity"
}

## A string escapes quotes, backslashes, control characters and all non-ASCII.
expect JsonValue.String("a\"b\\c\nd\te\u(1)f\u(7f)é😀").to_pretty_str() == "\"a\\\"b\\\\c\\nd\\te\\u0001f\\u007f\\u00e9\\ud83d\\ude00\""
