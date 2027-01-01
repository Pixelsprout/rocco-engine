## The newest lines of a run, up to a limit of bytes.
##
## It keeps two halves and drops the older one whole, so a full log does not
## copy its lines for each new one.
RunnerLog :: { older : Half, newer : Half, lost : U64, limit : U64 }.{

	empty : { limit : U64 } -> RunnerLog
	empty = |{ limit }| RunnerLog.({ older: no_lines, newer: no_lines, lost: 0, limit })

	append : RunnerLog, Str -> RunnerLog
	append = |RunnerLog.(log), line| {
		bytes = line.count_utf8_bytes()
		if log.newer.bytes + bytes > log.limit // 2 and !log.newer.lines.is_empty() {
			RunnerLog.({ ..log, older: log.newer, newer: { lines: [line], bytes }, lost: log.lost + log.older.lines.len() })
		} else {
			RunnerLog.({ ..log, newer: { lines: log.newer.lines.append(line), bytes: log.newer.bytes + bytes } })
		}
	}

	## The lines from old to new, and the count of older ones that are gone.
	read : RunnerLog -> { lines : List(Str), lost : U64 }
	read = |RunnerLog.({ older, newer, lost, .. })| { lines: older.lines.concat(newer.lines), lost }
}

Half : { lines : List(Str), bytes : U64 }

no_lines : Half
no_lines = { lines: [], bytes: 0 }

## A log under its limit keeps every line in order.
expect ["a", "b", "c"].fold(RunnerLog.empty({ limit: 100 }), RunnerLog.append).read() == { lines: ["a", "b", "c"], lost: 0 }

## A full log drops its oldest lines and counts them, and stays under its limit.
expect {
	lines : List(Str)
	lines = (0.U64).until(100).map(|number| "line ${number.to_str()}").collect()
	kept = lines.fold(RunnerLog.empty({ limit: 200 }), RunnerLog.append).read()
	bytes = kept.lines.fold(0, |total, line| total + line.count_utf8_bytes())
	kept.lines == lines.drop_first(kept.lost) and bytes > 100 and bytes <= 200
}

## A line over the limit still shows, because it can be the error.
expect RunnerLog.empty({ limit: 4 }).append("ab").append("a long error").read().lines.last() == Ok("a long error")
