## A JSON value, read and written the way Python's json module does it.
JsonValue := [Null, Bool(Bool), Int(I64), Float(F64), String(Str), Array(List(JsonValue)), Object(List({ key : Str, value : JsonValue }))].{

	## The text of `json.dumps(value, indent=2)`, with no final newline.
	to_pretty_str : JsonValue -> Str
	to_pretty_str = |value| write(value, "\n")

	## The text of `json.dumps(value)`: one line, with ", " and ": " between items.
	to_str : JsonValue -> Str
	to_str = |value| write_line(value, { item: ", ", key: ": " })

	## The text of `json.dumps(value, separators=(",", ":"))`.
	to_compact_str : JsonValue -> Str
	to_compact_str = |value| write_line(value, { item: ",", key: ":" })

	## Reads one JSON document as `json.loads` does. Objects keep their key
	## order. A number with no fraction or exponent is an Int, unless it is too
	## big for I64. The error gives the byte offset of the problem.
	parse : Str -> Try(JsonValue, [InvalidJson(U64)])
	parse = |source| {
		bytes = source.to_utf8()
		parsed = read_value(bytes, skip_space(bytes, 0))?
		end = skip_space(bytes, parsed.next)
		if (end == bytes.len()) Ok(parsed.value) else Err(InvalidJson(end))
	}

	## The value of the first member named key, if the value is an object.
	get : JsonValue, Str -> Try(JsonValue, [Missing])
	get = |value, key| match value {
		Object(members) => members.find_first(|member| member.key == key).map_ok(|member| member.value).map_err(|_| Missing)
		_ => Err(Missing)
	}

	## The items of an array.
	items : JsonValue -> Try(List(JsonValue), [NotArray])
	items = |value| match value {
		Array(list) => Ok(list)
		_ => Err(NotArray)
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

	## The value of a number, with or without a fraction.
	number : JsonValue -> Try(F64, [NotNumber])
	number = |value| match value {
		Int(whole) => Ok(whole.to_f64())
		Float(fraction) => Ok(fraction)
		_ => Err(NotNumber)
	}

	## Python's == on two json.loads values. Unlike ==, it ignores the order
	## of an object's members, and an Int equals a Float of the same value.
	same_as : JsonValue, JsonValue -> Bool
	same_as = |first, second| match (first, second) {
		(Int(whole), Float(fraction)) => whole.to_f64() == fraction
		(Float(fraction), Int(whole)) => whole.to_f64() == fraction
		(Array(firsts), Array(seconds)) => same_items(firsts, seconds)
		(Object(firsts), Object(seconds)) =>
			firsts.len() == seconds.len() and firsts.all(
				|member| match seconds.find_first(|other| other.key == member.key) {
					Ok(other) => member.value.same_as(other.value)
					Err(_) => Bool.False
				},
			)

		_ => first == second
	}

	is_eq : _
}

same_items : List(JsonValue), List(JsonValue) -> Bool
same_items = |firsts, seconds| match (firsts, seconds) {
	([], []) => Bool.True
	([first, .. as first_rest], [second, .. as second_rest]) => first.same_as(second) and same_items(first_rest, second_rest)
	_ => Bool.False
}

# A value read from the bytes, and the offset just after it.
Read : { value : JsonValue, next : U64 }

read_value : List(U8), U64 -> Try(Read, [InvalidJson(U64)])
read_value = |bytes, at| match bytes.get(at) {
	Ok('{') => read_object(bytes, at + 1)
	Ok('[') => read_array(bytes, at + 1)
	Ok('"') => {
		next = string_end(bytes, at)?
		token = Str.from_utf8(bytes.sublist({ start: at, len: next - at })) ? |_| InvalidJson(at)
		text : Str
		text = Json.parse(token) ? |_| InvalidJson(at)
		Ok({ value: String(text), next })
	}
	Ok('t') => read_literal(bytes, at, { word: "true", value: Bool(True) })
	Ok('f') => read_literal(bytes, at, { word: "false", value: Bool(False) })
	Ok('n') => read_literal(bytes, at, { word: "null", value: Null })
	Ok(byte) if byte == '-' or is_digit(byte) => read_number(bytes, at)
	_ => Err(InvalidJson(at))
}

read_object : List(U8), U64 -> Try(Read, [InvalidJson(U64)])
read_object = |bytes, start| {
	var $members = []
	var $at = skip_space(bytes, start)
	var $open = bytes.get($at) != Ok('}')
	if !$open {
		$at = $at + 1
	}
	while $open {
		if bytes.get($at) != Ok('"') {
			return Err(InvalidJson($at))
		}
		key = read_value(bytes, $at)?
		colon = skip_space(bytes, key.next)
		if bytes.get(colon) != Ok(':') {
			return Err(InvalidJson(colon))
		}
		member = read_value(bytes, skip_space(bytes, colon + 1))?
		name = match key.value {
			String(text) => text
			_ => crash "JsonValue.read_object: a quoted key reads as a String"
		}
		$members = $members.append({ key: name, value: member.value })
		after = skip_space(bytes, member.next)
		match bytes.get(after) {
			Ok(',') => {
				$at = skip_space(bytes, after + 1)
			}
			Ok('}') => {
				$at = after + 1
				$open = False
			}
			_ => return Err(InvalidJson(after))
		}
	}
	Ok({ value: Object($members), next: $at })
}

read_array : List(U8), U64 -> Try(Read, [InvalidJson(U64)])
read_array = |bytes, start| {
	var $items = []
	var $at = skip_space(bytes, start)
	var $open = bytes.get($at) != Ok(']')
	if !$open {
		$at = $at + 1
	}
	while $open {
		item = read_value(bytes, $at)?
		$items = $items.append(item.value)
		after = skip_space(bytes, item.next)
		match bytes.get(after) {
			Ok(',') => {
				$at = skip_space(bytes, after + 1)
			}
			Ok(']') => {
				$at = after + 1
				$open = False
			}
			_ => return Err(InvalidJson(after))
		}
	}
	Ok({ value: Array($items), next: $at })
}

# The offset after the closing quote of the string that starts at start.
string_end : List(U8), U64 -> Try(U64, [InvalidJson(U64)])
string_end = |bytes, start| {
	var $at = start + 1
	while $at < bytes.len() {
		match bytes.get($at) {
			Ok('"') => return Ok($at + 1)
			Ok('\\') => {
				$at = $at + 2
			}
			_ => {
				$at = $at + 1
			}
		}
	}
	Err(InvalidJson(start))
}

read_literal : List(U8), U64, { word : Str, value : JsonValue } -> Try(Read, [InvalidJson(U64)])
read_literal = |bytes, at, { word, value }| {
	length = word.count_utf8_bytes()
	if (bytes.sublist({ start: at, len: length }) == word.to_utf8()) Ok({ value, next: at + length }) else Err(InvalidJson(at))
}

read_number : List(U8), U64 -> Try(Read, [InvalidJson(U64)])
read_number = |bytes, at| {
	rest = bytes.drop_first(at)
	length = rest.find_first_index(|byte| !(is_digit(byte) or byte == '-' or byte == '+' or byte == '.' or byte == 'e' or byte == 'E')) ?? rest.len()
	lexeme = Str.from_utf8(rest.take_first(length)) ? |_| InvalidJson(at)
	is_integer = lexeme.to_utf8().all(|byte| is_digit(byte) or byte == '-')
	value = match (is_integer, I64.from_str(lexeme), F64.from_str(lexeme)) {
		(True, Ok(number), _) => Int(number)
		(_, _, Ok(number)) => Float(number)
		_ => return Err(InvalidJson(at))
	}
	Ok({ value, next: at + length })
}

skip_space : List(U8), U64 -> U64
skip_space = |bytes, start| {
	rest = bytes.drop_first(start)
	start + (rest.find_first_index(|byte| !(byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r')) ?? rest.len())
}

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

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

write_line : JsonValue, { item : Str, key : Str } -> Str
write_line = |value, separators| match value {
	Array(items) => "[${Str.join_with(items.map(|item| write_line(item, separators)), separators.item)}]"
	Object(members) => {
		pairs = members.map(|{ key, value: member }| "${quote(key)}${separators.key}${write_line(member, separators)}")
		"{${Str.join_with(pairs, separators.item)}}"
	}
	other => write(other, "")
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
		$out = $out.concat(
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
					"${hex4(0xd800 + offset.shr_zf_wrap(10))}${hex4(0xdc00 + offset.bitwise_and(0x3ff))}"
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
	nibbles = [12, 8, 4, 0].map(|shift| digits.get(unit.shr_zf_wrap(shift).bitwise_and(0xf).to_u64()) ?? crash "JsonValue.hex4: a nibble is under 16")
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
			$point = $point.shl_wrap(6).bitwise_or((bytes.get($index + $next) ?? 0).to_u32().bitwise_and(0x3f))
			$next = $next + 1
		}
		$points = $points.append($point)
		$index = $index + width
	}
	$points
}

## The one-line writers give the text of json.dumps with its default and its compact separators.
expect {
	value = JsonValue.Object([
		{ key: "a", value: JsonValue.Array([JsonValue.Int(1), JsonValue.String("é"), JsonValue.Object([])]) },
		{ key: "b", value: JsonValue.Null },
		{ key: "c", value: JsonValue.Object([{ key: "d", value: JsonValue.Bool(True) }, { key: "e", value: JsonValue.Array([]) }]) },
	])
	actual = [value.to_str(), value.to_compact_str()]
	expected = [
		"{\"a\": [1, \"\\u00e9\", {}], \"b\": null, \"c\": {\"d\": true, \"e\": []}}",
		"{\"a\":[1,\"\\u00e9\",{}],\"b\":null,\"c\":{\"d\":true,\"e\":[]}}",
	]
	actual == expected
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

## A document reads into values with the key order kept.
expect {
	backslash = "\\"
	text =
		\\ {"b": [1, -2.5, 1e2, true, false, null], "a": {}, "s": "x${backslash}"${backslash}u00e9${backslash}ud83d${backslash}ude00", "e": []}
	expected = JsonValue.Object([
		{ key: "b", value: JsonValue.Array([JsonValue.Int(1), JsonValue.Float(-2.5), JsonValue.Float(100.0), JsonValue.Bool(True), JsonValue.Bool(False), JsonValue.Null]) },
		{ key: "a", value: JsonValue.Object([]) },
		{ key: "s", value: JsonValue.String("x\"é😀") },
		{ key: "e", value: JsonValue.Array([]) },
	])
	JsonValue.parse(text) == Ok(expected)
}

## Reading and writing again gives the same text.
expect {
	text =
		\\{
		\\  "name": "_strdup",
		\\  "line": 3,
		\\  "sources": [
		\\    {
		\\      "url": "https://x/y",
		\\      "documented_modules": []
		\\    }
		\\  ]
		\\}
	JsonValue.parse(text).map_ok(|value| value.to_pretty_str()) == Ok(text)
}

## A broken document gives the offset of the problem.
expect {
	actual =
		\\missing value: ${Str.inspect(JsonValue.parse("{\"a\": }"))}
		\\trailing comma: ${Str.inspect(JsonValue.parse("[1,]"))}
		\\extra text: ${Str.inspect(JsonValue.parse("{} x"))}
		\\unclosed string: ${Str.inspect(JsonValue.parse("\"abc"))}
		\\bad literal: ${Str.inspect(JsonValue.parse("nul"))}
		\\empty: ${Str.inspect(JsonValue.parse(""))}
	expected =
		\\missing value: Err(InvalidJson(6))
		\\trailing comma: Err(InvalidJson(3))
		\\extra text: Err(InvalidJson(3))
		\\unclosed string: Err(InvalidJson(0))
		\\bad literal: Err(InvalidJson(0))
		\\empty: Err(InvalidJson(0))
	actual == expected
}

## An integer too big for I64 reads as a Float.
expect JsonValue.parse("[18446744073709551616]") == Ok(JsonValue.Array([JsonValue.Float(18446744073709551616.0)]))

## get finds a member of an object and nothing in other values.
expect {
	value = JsonValue.Object([{ key: "a", value: JsonValue.Int(1) }])
	actual =
		\\a: ${Str.inspect(value.get("a"))}
		\\b: ${Str.inspect(value.get("b"))}
		\\array: ${Str.inspect(JsonValue.Array([]).get("a"))}
	expected =
		\\a: Ok(Int(1))
		\\b: Err(Missing)
		\\array: Err(Missing)
	actual == expected
}

## The compact form has no spaces, as the Bridge's request lines do.
expect {
	value = JsonValue.Object([{ key: "op", value: JsonValue.String("step") }, { key: "n", value: JsonValue.Int(30) }, { key: "mouse", value: JsonValue.Array([JsonValue.Float(4.0), JsonValue.Float(-0.5)]) }, { key: "x", value: JsonValue.Object([]) }])
	value.to_compact_str() == "{\"op\":\"step\",\"n\":30,\"mouse\":[4.0,-0.5],\"x\":{}}"
}

## Reading and writing the compact form gives the same text.
expect {
	text = "{\"a\":[1,-2.5,1e+16,true,false,null],\"b\":{\"c\":\"d\"},\"e\":[],\"f\":{}}"
	JsonValue.parse(text).map_ok(JsonValue.to_compact_str) == Ok(text)
}

## Each escape reads back, a surrogate pair included.
expect JsonValue.parse("\"q\\\"b\\\\s\\/n\\nt\\tu\\u00e9\\ud83d\\ude00\"").map_ok(JsonValue.text) == Ok(Ok("q\"b\\s/n\nt\tué😀"))

## The accessors read their own kind and refuse the others.
expect {
	value = JsonValue.parse("[[1],2,2.5,\"s\",true]") ?? JsonValue.Null
	list = value.items() ?? []
	actual = [
		Str.inspect(list.map(|item| item.items().is_ok())),
		Str.inspect(list.map(|item| item.text().is_ok())),
		Str.inspect(list.map(|item| item.flag().is_ok())),
	]
	actual == ["[True, False, False, False, False]", "[False, False, False, True, False]", "[False, False, False, False, True]"]
}

## number reads an integer or a fraction as an F64 and refuses the other kinds.
expect {
	value = JsonValue.parse("[2,-2.5,\"2\"]") ?? JsonValue.Null
	(value.items() ?? []).map(JsonValue.number) == [Ok(2.0), Ok(-2.5), Err(NotNumber)]
}

## same_as compares as Python compares json.loads values: an object is a map, and 1 is 1.0.
expect {
	read = |text| JsonValue.parse(text) ?? JsonValue.Null
	pairs = [
		{ first: "{\"a\":1,\"b\":[2,{\"c\":null}]}", second: "{\"b\":[2.0,{\"c\":null}],\"a\":1.0}", same: Bool.True },
		{ first: "{\"a\":1}", second: "{\"a\":1,\"b\":2}", same: Bool.False },
		{ first: "{\"a\":1,\"b\":2}", second: "{\"a\":1,\"c\":2}", same: Bool.False },
		{ first: "[1,2]", second: "[2,1]", same: Bool.False },
		{ first: "[1]", second: "[1,1]", same: Bool.False },
		{ first: "1.5", second: "1", same: Bool.False },
		{ first: "\"1\"", second: "1", same: Bool.False },
		{ first: "true", second: "true", same: Bool.True },
	]
	pairs.all(|{ first, second, same }| read(first).same_as(read(second)) == same)
}
