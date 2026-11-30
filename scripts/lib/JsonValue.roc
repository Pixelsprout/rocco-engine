## A JSON value, read and written the way Python's json module does it.
JsonValue := [Null, Bool(Bool), Int(I64), Float(F64), String(Str), Array(List(JsonValue)), Object(List({ key : Str, value : JsonValue }))].{

	## Two values are equal when they write the same compact text. A Float
	## has no structural equality, so this compares the text.
	is_eq : JsonValue, JsonValue -> Bool
	is_eq = |first, second| first.to_compact_str() == second.to_compact_str()

	## The text of `json.dumps(value, indent=2)`, with no final newline.
	to_pretty_str : JsonValue -> Str
	to_pretty_str = |value| write(value, "\n")

	## The text of `json.dumps(value, separators=(",", ":"))`: one line with
	## no spaces.
	to_compact_str : JsonValue -> Str
	to_compact_str = |value| write_compact(value)

	## Reads one JSON value with whitespace around it, as `json.loads` does.
	## A number with a fraction or an exponent is a Float, any other number
	## an Int. `BadJson` holds the byte offset where the text stops being JSON.
	parse : Str -> Try(JsonValue, [BadJson(U64)])
	parse = |source| {
		bytes = source.to_utf8()
		parsed = parse_value(bytes, skip_space(bytes, 0))?
		end = skip_space(bytes, parsed.next)
		if (end == bytes.len()) Ok(parsed.value) else Err(BadJson(end))
	}

	## The member of an object with this key. A repeated key gives its last
	## member, as `json.loads` keeps.
	get : JsonValue, Str -> Try(JsonValue, [KeyMissing(Str)])
	get = |value, wanted| match value {
		Object(members) =>
			match members.find_last(|member| member.key == wanted) {
				Ok(member) => Ok(member.value)
				Err(_) => Err(KeyMissing(wanted))
			}

		_ => Err(KeyMissing(wanted))
	}

	## The items of an array.
	items : JsonValue -> Try(List(JsonValue), [NotArray])
	items = |value| match value {
		Array(list) => Ok(list)
		_ => Err(NotArray)
	}

	## An Int or a Float as an F64.
	number : JsonValue -> Try(F64, [NotNumber])
	number = |value| match value {
		Int(whole) => Ok(whole.to_f64())
		Float(real) => Ok(real)
		_ => Err(NotNumber)
	}

	## The text of a string.
	text : JsonValue -> Try(Str, [NotString])
	text = |value| match value {
		String(content) => Ok(content)
		_ => Err(NotString)
	}

	## The value of a true or a false.
	flag : JsonValue -> Try(Bool, [NotBool])
	flag = |value| match value {
		Bool(on) => Ok(on)
		_ => Err(NotBool)
	}
}

write_compact : JsonValue -> Str
write_compact = |value| match value {
	Array(items) => "[${Str.join_with(items.map(write_compact), ",")}]"
	Object(members) => "{${Str.join_with(members.map(|{ key, value: member }| "${quote(key)}:${write_compact(member)}"), ",")}}"
	_ => write(value, "")
}

Parsed : { value : JsonValue, next : U64 }

parse_value : List(U8), U64 -> Try(Parsed, [BadJson(U64)])
parse_value = |bytes, start| match bytes.get(start) {
	Ok('{') => parse_object(bytes, start + 1)
	Ok('[') => parse_array(bytes, start + 1)
	Ok('"') => {
		parsed = parse_string(bytes, start + 1)?
		Ok({ value: String(parsed.text), next: parsed.next })
	}

	Ok('t') => parse_word(bytes, start, "true", Bool(Bool.True))
	Ok('f') => parse_word(bytes, start, "false", Bool(Bool.False))
	Ok('n') => parse_word(bytes, start, "null", Null)
	Ok(byte) if byte == '-' or is_digit(byte) => parse_number(bytes, start)
	_ => Err(BadJson(start))
}

parse_word : List(U8), U64, Str, JsonValue -> Try(Parsed, [BadJson(U64)])
parse_word = |bytes, start, word, value| {
	spelled = word.to_utf8()
	if bytes.sublist({ start, len: spelled.len() }) == spelled {
		Ok({ value, next: start + spelled.len() })
	} else {
		Err(BadJson(start))
	}
}

parse_object : List(U8), U64 -> Try(Parsed, [BadJson(U64)])
parse_object = |bytes, after_brace| {
	var $index = skip_space(bytes, after_brace)
	if bytes.get($index) == Ok('}') {
		return Ok({ value: Object([]), next: $index + 1 })
	}
	var $members = []
	while Bool.True {
		if bytes.get($index) != Ok('"') {
			return Err(BadJson($index))
		}
		key = parse_string(bytes, $index + 1)?
		colon = skip_space(bytes, key.next)
		if bytes.get(colon) != Ok(':') {
			return Err(BadJson(colon))
		}
		member = parse_value(bytes, skip_space(bytes, colon + 1))?
		$members = $members.append({ key: key.text, value: member.value })
		after = skip_space(bytes, member.next)
		match bytes.get(after) {
			Ok(',') => {
				$index = skip_space(bytes, after + 1)
			}
			Ok('}') => {
				return Ok({ value: Object($members), next: after + 1 })
			}
			_ => {
				return Err(BadJson(after))
			}
		}
	}
}

parse_array : List(U8), U64 -> Try(Parsed, [BadJson(U64)])
parse_array = |bytes, after_bracket| {
	var $index = skip_space(bytes, after_bracket)
	if bytes.get($index) == Ok(']') {
		return Ok({ value: Array([]), next: $index + 1 })
	}
	var $items = []
	while Bool.True {
		item = parse_value(bytes, $index)?
		$items = $items.append(item.value)
		after = skip_space(bytes, item.next)
		match bytes.get(after) {
			Ok(',') => {
				$index = skip_space(bytes, after + 1)
			}
			Ok(']') => {
				return Ok({ value: Array($items), next: after + 1 })
			}
			_ => {
				return Err(BadJson(after))
			}
		}
	}
}

# start is the byte after the opening quote. Like json.loads, a raw control
# character inside the string is an error.
parse_string : List(U8), U64 -> Try({ text : Str, next : U64 }, [BadJson(U64)])
parse_string = |bytes, start| {
	var $out = []
	var $index = start
	while $index < bytes.len() {
		byte = bytes.get($index) ?? 0
		if byte == '"' {
			text = Str.from_utf8($out) ? |_| BadJson(start)
			return Ok({ text, next: $index + 1 })
		} else if byte < 0x20 {
			return Err(BadJson($index))
		} else if byte == '\\' {
			escaped = read_escape(bytes, $index + 1)?
			$out = $out.concat(escaped.bytes)
			$index = escaped.next
		} else {
			$out = $out.append(byte)
			$index = $index + 1
		}
	}
	Err(BadJson($index))
}

# start is the byte after the backslash.
read_escape : List(U8), U64 -> Try({ bytes : List(U8), next : U64 }, [BadJson(U64)])
read_escape = |bytes, start| {
	short = |byte| Ok({ bytes: [byte], next: start + 1 })
	match bytes.get(start) {
		Ok('"') => short('"')
		Ok('\\') => short('\\')
		Ok('/') => short('/')
		Ok('b') => short(0x08)
		Ok('f') => short(0x0c)
		Ok('n') => short(0x0a)
		Ok('r') => short(0x0d)
		Ok('t') => short(0x09)
		Ok('u') => {
			unit = read_hex4(bytes, start + 1)?
			is_high = unit >= 0xd800 and unit < 0xdc00
			low_start = start + 5
			has_low_escape = bytes.get(low_start) == Ok('\\') and bytes.get(low_start + 1) == Ok('u')
			if is_high and has_low_escape {
				low = read_hex4(bytes, low_start + 2)?
				if low >= 0xdc00 and low < 0xe000 {
					point = 0x10000 + (unit - 0xd800) * 0x400 + (low - 0xdc00)
					return Ok({ bytes: utf8_of(point), next: low_start + 6 })
				}
			}
			Ok({ bytes: utf8_of(unit), next: start + 5 })
		}

		_ => Err(BadJson(start))
	}
}

read_hex4 : List(U8), U64 -> Try(U32, [BadJson(U64)])
read_hex4 = |bytes, start| {
	var $unit = 0.U32
	for offset in [0, 1, 2, 3] {
		digit = match bytes.get(start + offset) {
			Ok(byte) if byte >= '0' and byte <= '9' => byte - '0'
			Ok(byte) if byte >= 'a' and byte <= 'f' => byte - 'a' + 10
			Ok(byte) if byte >= 'A' and byte <= 'F' => byte - 'A' + 10
			_ => return Err(BadJson(start + offset))
		}
		$unit = $unit * 16 + digit.to_u32()
	}
	Ok($unit)
}

# A lone surrogate from a \u escape becomes U+FFFD, since a Str holds only
# valid UTF-8.
utf8_of : U32 -> List(U8)
utf8_of = |point| {
	byte = |value| value.to_u8_wrap()
	if point < 0x80 {
		[byte(point)]
	} else if point < 0x800 {
		[byte(0xc0 + point // 64), byte(0x80 + point % 64)]
	} else if point >= 0xd800 and point < 0xe000 {
		[0xef, 0xbf, 0xbd]
	} else if point < 0x10000 {
		[byte(0xe0 + point // 4096), byte(0x80 + (point // 64) % 64), byte(0x80 + point % 64)]
	} else {
		[byte(0xf0 + point // 262144), byte(0x80 + (point // 4096) % 64), byte(0x80 + (point // 64) % 64), byte(0x80 + point % 64)]
	}
}

parse_number : List(U8), U64 -> Try(Parsed, [BadJson(U64)])
parse_number = |bytes, start| {
	sign_end = if (bytes.get(start) == Ok('-')) start + 1 else start
	whole_end = skip_digits(bytes, sign_end)
	if whole_end == sign_end {
		return Err(BadJson(sign_end))
	}
	if bytes.get(sign_end) == Ok('0') and whole_end > sign_end + 1 {
		return Err(BadJson(sign_end + 1))
	}
	fraction_end =
		if bytes.get(whole_end) == Ok('.') {
			end = skip_digits(bytes, whole_end + 1)
			if end == whole_end + 1 {
				return Err(BadJson(end))
			}
			end
		} else {
			whole_end
		}
	exponent_end =
		match bytes.get(fraction_end) {
			Ok(byte) if byte == 'e' or byte == 'E' => {
				digits_start = match bytes.get(fraction_end + 1) {
					Ok(sign) if sign == '+' or sign == '-' => fraction_end + 2
					_ => fraction_end + 1
				}
				end = skip_digits(bytes, digits_start)
				if end == digits_start {
					return Err(BadJson(end))
				}
				end
			}

			_ => fraction_end
		}
	spelled = Str.from_utf8(bytes.sublist({ start, len: exponent_end - start })) ? |_| BadJson(start)
	value =
		if exponent_end == whole_end {
			match I64.from_str(spelled) {
				Ok(whole) => Int(whole)
				Err(_) => Float(F64.from_str(spelled) ? |_| BadJson(start))
			}
		} else {
			Float(F64.from_str(spelled) ? |_| BadJson(start))
		}
	Ok({ value, next: exponent_end })
}

skip_digits : List(U8), U64 -> U64
skip_digits = |bytes, start| {
	var $index = start
	while is_digit(bytes.get($index) ?? 0) {
		$index = $index + 1
	}
	$index
}

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

skip_space : List(U8), U64 -> U64
skip_space = |bytes, start| {
	var $index = start
	while is_space(bytes.get($index) ?? 0) {
		$index = $index + 1
	}
	$index
}

is_space : U8 -> Bool
is_space = |byte| byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r'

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

## The compact form has no spaces, as the Bridge's request lines do.
expect {
	value = JsonValue.Object([{ key: "op", value: JsonValue.String("step") }, { key: "n", value: JsonValue.Int(30) }, { key: "mouse", value: JsonValue.Array([JsonValue.Float(4.0), JsonValue.Float(-0.5)]) }, { key: "x", value: JsonValue.Object([]) }])
	value.to_compact_str() == "{\"op\":\"step\",\"n\":30,\"mouse\":[4.0,-0.5],\"x\":{}}"
}

## parse reads each kind of value, and the compact writer gives the same text back.
expect {
	text = "{\"a\":[1,-2.5,1e+16,true,false,null],\"b\":{\"c\":\"d\"},\"e\":[],\"f\":{}}"
	JsonValue.parse(text).map_ok(JsonValue.to_compact_str) == Ok(text)
}

## parse skips whitespace around and between tokens.
expect JsonValue.parse(" { \"a\" :\n[ 1 ,\t2 ] }\r\n").map_ok(JsonValue.to_compact_str) == Ok("{\"a\":[1,2]}")

## A number with a fraction or an exponent is a Float, and any other is an Int.
expect JsonValue.parse("[0, -7, 1.0, 2e3, 3E-2]").map_ok(JsonValue.to_compact_str) == Ok("[0,-7,1.0,2000.0,0.03]")

## parse decodes each escape, a surrogate pair included.
expect JsonValue.parse("\"q\\\"b\\\\s\\/n\\nt\\tu\\u00e9\\ud83d\\ude00\"").map_ok(JsonValue.text) == Ok(Ok("q\"b\\s/n\nt\tué😀"))

## Text that is not JSON gives the byte offset where it goes wrong.
expect {
	actual = ["", "{", "[1,]", "{\"a\" 1}", "01", "1.", "-", "tru", "\"a", "\"\u(1)\"", "{} x", "\"\\x\""].map(|text| JsonValue.parse(text).map_ok(JsonValue.to_compact_str))
	actual == [Err(BadJson(0)), Err(BadJson(1)), Err(BadJson(3)), Err(BadJson(5)), Err(BadJson(1)), Err(BadJson(2)), Err(BadJson(1)), Err(BadJson(0)), Err(BadJson(2)), Err(BadJson(1)), Err(BadJson(3)), Err(BadJson(2))]
}

## get finds an object member, and the last one of a repeated key.
expect {
	value = JsonValue.parse("{\"ok\":true,\"n\":1,\"n\":2}") ?? JsonValue.Null
	actual = [value.get("ok").map_ok(JsonValue.to_compact_str), value.get("n").map_ok(JsonValue.to_compact_str), value.get("x").map_ok(JsonValue.to_compact_str)]
	actual == [Ok("true"), Ok("2"), Err(KeyMissing("x"))]
}
