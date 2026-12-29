## Says when a project was last opened, in the person's own time zone.
Opened := [].{

	## The time of the start and the local time zone. The seconds count from 1970
	## in UTC, and the offset is positive in the east. A time from another season
	## gets this offset too, so it can be an hour off.
	Clock : { unix_seconds : I64, utc_offset_minutes : I32 }

	## `short` is for a card, and `long` for the side card.
	label : Clock, I64 -> { short : Str, long : Str }
	label = |{ unix_seconds: now, utc_offset_minutes }, opened| {
		offset = utc_offset_minutes.to_i64() * 60
		age = now - opened
		today = date_of(now + offset)
		then = date_of(opened + offset)
		date = "${then.day.to_str()} ${month_name(then.month)}"
		if age >= 0 and age < 60 {
			{ short: "Now", long: "Just now" }
		} else if age >= 0 and age < 3600 {
			minutes = age // 60
			{ short: "${minutes.to_str()} min", long: if (minutes == 1) "1 minute ago" else "${minutes.to_str()} minutes ago" }
		} else if then.days == today.days {
			{ short: then.time, long: "Today at ${then.time}" }
		} else if then.days == today.days - 1 {
			{ short: "Yesterday", long: "Yesterday at ${then.time}" }
		} else if then.year == today.year {
			{ short: "${then.day.to_str()} ${short_month(then.month)}", long: date }
		} else {
			{ short: "${then.day.to_str()} ${short_month(then.month)} ${then.year.to_str()}", long: "${date} ${then.year.to_str()}" }
		}
	}
}

months : List(Str)
months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

month_name : I64 -> Str
month_name = |month| months.get((month - 1).to_u64_wrap()) ?? crash "month_name: a month is from 1 to 12"

short_month : I64 -> Str
short_month = |month| Str.from_utf8_lossy(month_name(month).to_utf8().take_first(3))

# The Gregorian date of a count of seconds from 1970. It counts in eras of 400
# years that start on 1 March, so a leap day is the last day of a year.
date_of : I64 -> { days : I64, year : I64, month : I64, day : I64, time : Str }
date_of = |seconds| {
	days = seconds.div_floor_by(86400)
	second = seconds - days * 86400
	shifted = days + 719468
	era = shifted.div_floor_by(146097)
	day_of_era = shifted - era * 146097
	year_of_era = (day_of_era - day_of_era // 1460 + day_of_era // 36524 - day_of_era // 146096) // 365
	day_of_year = day_of_era - (365 * year_of_era + year_of_era // 4 - year_of_era // 100)
	from_march = (5 * day_of_year + 2) // 153
	month = if (from_march < 10) from_march + 3 else from_march - 9
	two = |number| if (number < 10) "0${number.to_str()}" else number.to_str()
	{
		days,
		year: year_of_era + era * 400 + (if (month <= 2) 1 else 0),
		month,
		day: day_of_year - (153 * from_march + 2) // 5 + 1,
		time: "${two(second // 3600)}:${two(second % 3600 // 60)}",
	}
}

# 2026-12-30 14:00:00 UTC.
afternoon : I64
afternoon = 1798639200

## The label gets coarser with the age, and an older year shows its number.
expect {
	clock = { unix_seconds: afternoon, utc_offset_minutes: 0 }
	ages = [0, 59, 60, 1200, 3599, 17280, 50400, 50401, 140400, 345600, 34387200]
	ages.map(|age| Opened.label(clock, afternoon - age)) == [
		{ short: "Now", long: "Just now" },
		{ short: "Now", long: "Just now" },
		{ short: "1 min", long: "1 minute ago" },
		{ short: "20 min", long: "20 minutes ago" },
		{ short: "59 min", long: "59 minutes ago" },
		{ short: "09:12", long: "Today at 09:12" },
		{ short: "00:00", long: "Today at 00:00" },
		{ short: "Yesterday", long: "Yesterday at 23:59" },
		{ short: "28 Dec", long: "28 December" },
		{ short: "26 Dec", long: "26 December" },
		{ short: "27 Nov 2025", long: "27 November 2025" },
	]
}

## The day and the hour are the ones of the time zone. Auckland is 13 hours ahead, and New York 5 behind.
expect {
	opened = afternoon - 14400
	[780, -300, 0, 330].map(|minutes| Opened.label({ unix_seconds: afternoon, utc_offset_minutes: minutes }, opened).long) == ["Yesterday at 23:00", "Today at 05:00", "Today at 10:00", "Today at 15:30"]
}

## A time after now, from a clock that someone set back, shows as a time or a date.
expect [3600, 172800].map(|ahead| Opened.label({ unix_seconds: afternoon, utc_offset_minutes: 0 }, afternoon + ahead).long) == ["Today at 15:00", "1 January 2027"]

## Leap days and the ends of a year have the right dates. The seconds come from `date -u`.
expect {
	date = |seconds| {
		{ year, month, day, time, .. } = date_of(seconds)
		"${year.to_str()}-${month.to_str()}-${day.to_str()} ${time}"
	}
	[0, 951782399, 951782400, 951868800, 1709164800, 1767225599, 1767225600, -1].map(date) == ["1970-1-1 00:00", "2000-2-28 23:59", "2000-2-29 00:00", "2000-3-1 00:00", "2024-2-29 00:00", "2025-12-31 23:59", "2026-1-1 00:00", "1969-12-31 23:59"]
}
