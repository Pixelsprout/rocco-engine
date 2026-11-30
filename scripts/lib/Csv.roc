## Reads comma-separated text the way Python's csv.DictReader does.
Csv := [].{

	## One Dict per row, keyed by the names in the first row. Blank lines are
	## skipped. A row shorter than the header lacks the last keys, and fields
	## past the header are dropped.
	parse_records : Str -> List(Dict(Str, Str))
	parse_records = |text| match parse_rows(text.to_utf8()) {
		[header, .. as rows] => rows.map(|fields| Dict.from_list(header.map2(fields, |name, field| (name, field))))
		[] => []
	}
}

# Python's csv module with its default dialect. Like Python, it saves an
# unclosed quoted field at the end of the text instead of failing.
parse_rows : List(U8) -> List(List(Str))
parse_rows = |bytes| {
	var $rows = []
	var $fields = []
	var $index = 0
	while $index < bytes.len() {
		at_line_end = is_line_end(bytes.get($index) ?? 0)
		if $fields.is_empty() and at_line_end {
			$index = after_line_end(bytes, $index)
		} else {
			field = read_field(bytes, $index)
			$fields = $fields.append(field.text)
			match bytes.get(field.next) {
				Ok(',') => {
					$index = field.next + 1
					if $index == bytes.len() {
						$rows = $rows.append($fields.append(""))
						$fields = []
					}
				}
				Ok(_) => {
					$rows = $rows.append($fields)
					$fields = []
					$index = after_line_end(bytes, field.next)
				}
				Err(OutOfBounds) => {
					$rows = $rows.append($fields)
					$fields = []
					$index = field.next
				}
			}
		}
	}
	$rows
}

# A field ends at a comma, a line end or the end of the text. next is the
# index of that byte.
read_field : List(U8), U64 -> { text : Str, next : U64 }
read_field = |bytes, start| {
	var $out = []
	var $index = start
	if bytes.get(start) == Ok('"') {
		$index = start + 1
		var $quoted = True
		while $quoted and $index < bytes.len() {
			byte = bytes.get($index) ?? 0
			if byte != '"' {
				$out = $out.append(byte)
				$index = $index + 1
			} else if bytes.get($index + 1) == Ok('"') {
				$out = $out.append('"')
				$index = $index + 2
			} else {
				$quoted = False
				$index = $index + 1
			}
		}
	}
	end = bytes.drop_first($index).find_first_index(|byte| byte == ',' or is_line_end(byte)).map_ok(|offset| $index + offset) ?? bytes.len()
	tail = bytes.sublist({ start: $index, len: end - $index })
	text = Str.from_utf8(List.join([$out, tail])) ?? crash "Csv.read_field: a field split at ASCII bytes is UTF-8"
	{ text, next: end }
}

is_line_end : U8 -> Bool
is_line_end = |byte| byte == '\n' or byte == '\r'

after_line_end : List(U8), U64 -> U64
after_line_end = |bytes, index|
	if (bytes.get(index) == Ok('\r') and bytes.get(index + 1) == Ok('\n')) index + 2 else index + 1

## Each row maps the header names to its fields.
expect {
	text =
		\\frame,scope,gpu_ms
		\\1,frame,10.5
		\\1,pass,2
		\\
	Csv.parse_records(text) == [Dict.from_list([("frame", "1"), ("scope", "frame"), ("gpu_ms", "10.5")]), Dict.from_list([("frame", "1"), ("scope", "pass"), ("gpu_ms", "2")])]
}

## Quotes, CRLF, blank lines, short and long rows, and an unclosed quote at
## the end read as Python reads them.
expect {
	text = "a,b,c\r\n\"x,1\",\"say \"\"hi\"\"\",\"two\nlines\"\r\n\r\n2,,\n3\n4,5,6,7\n\"q\"z,\"open"
	actual = Csv.parse_records(text).map(|row| Str.inspect([row.get("a"), row.get("b"), row.get("c")]))
	expected = [
		Str.inspect([Ok("x,1"), Ok("say \"hi\""), Ok("two\nlines")]),
		Str.inspect([Ok("2"), Ok(""), Ok("")]),
		Str.inspect([Ok("3"), Err(KeyNotFound), Err(KeyNotFound)]),
		Str.inspect([Ok("4"), Ok("5"), Ok("6")]),
		Str.inspect([Ok("qz"), Ok("open"), Err(KeyNotFound)]),
	]
	actual == expected
}

## Text with no rows has no records.
expect Csv.parse_records("") == [] and Csv.parse_records("a,b\n") == []
