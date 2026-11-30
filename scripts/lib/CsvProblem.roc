import parser.CSV

## Text for a roc-parser CSV error that names the line of the problem.
CsvProblem := [].{

	to_text : CSV.Error -> Str
	to_text = |error| {
		line = match error.location {
			Text({ line: number, .. }) | LineColumn({ line: number, .. }) => "line ${number.to_str()}"
			_ => "a line"
		}
		match error.problem {
			MissingRequiredField(name) => "the CSV has no ${name} column"
			WidthMismatch({ found, expected }) => "${line} has ${found.to_str()} fields, not ${expected.to_str()}"
			ExpectedValue({ expected, source }) => "${line} has ${Str.inspect(Str.from_utf8_lossy(source.bytes))} where ${Str.inspect(expected)} was expected"
			other => "${line}: ${Str.inspect(other)}"
		}
	}
}

## Each problem names its line, except a missing column.
expect {
	text = |source| {
		rows : Try(List({ n : U8, name : Str }), [InvalidCsv(CSV.Error)])
		rows = CSV.decode_str(source, {})
		match rows {
			Ok(_) => "decoded"
			Err(InvalidCsv(error)) => CsvProblem.to_text(error)
		}
	}
	actual =
		\\missing: ${text("n\n1\n")}
		\\short: ${text("n,name\n1,a\n2\n")}
		\\value: ${text("n,name\n300,a\n")}
		\\quote: ${text("n,name\n1,\"a\n")}
	expected =
		\\missing: the CSV has no name column
		\\short: line 3 has 1 fields, not 2
		\\value: line 2 has "300" where U8 was expected
		\\quote: line 2: Syntax(UnterminatedQuotedField)
	actual == expected
}
