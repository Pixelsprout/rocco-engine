import parser.CSV

## Text for a roc-parser CSV error that names the line of the problem.
CsvProblem := [].{

	to_text : CSV.Error -> Str
	to_text = |error| {
		line = match error.location {
			Text({ line: number, .. }) => "line ${number.to_str()}"
			LineColumn({ line: number, .. }) => "line ${number.to_str()}"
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
