import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Driver

WebPixelCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc web-pixel-check <native png> <web png> [--tolerance <n>] [--limit <n>]
		\\
		\\Compares a native and a web screenshot of one frame. A pixel has
		\\changed when one of its colour channels differs by more than the
		\\tolerance. The two builds draw through different rasterizers, so the
		\\frames are close but not equal. It prints the count at a few
		\\tolerances, so a CI log holds what a new limit needs.
		\\
		\\  --tolerance   the largest channel difference that is not a change (default ${default_tolerance.to_str()})
		\\  --limit       the most changed pixels that pass (default ${default_limit.to_str()})
		\\
		\\Exit status: 0 within the limit, 1 above it, 2 when a PNG cannot be
		\\read, the two sizes differ, or for a usage error.

	Options : { native : Str, web : Str, tolerance : U64, limit : U64 }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		found = parse_from(args, { paths: [], tolerance: default_tolerance, limit: default_limit })?
		match found.paths {
			[native, web] => Ok({ native, web, tolerance: found.tolerance, limit: found.limit })
			_ => Err(Usage)
		}
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match compare_files!(options) {
		Ok({ lines, passed }) => {
			for line in lines {
				Stdout.line!(line) ?? {}
			}
			if (passed) Ok({}) else Err(Exit(1))
		}
		Err(problem) => {
			Stderr.line!("web-pixel-check: ${problem}") ?? {}
			Err(Exit(2))
		}
	}
}

# For pong after 60 steps: native Linux on Mesa llvmpipe GL, web on headless
# Chrome with WebGPU on Mesa lavapipe, both 960x540. CI run 43571158993
# measured 3768 changed pixels at 0, 280 at 16 and 24 at 64, mostly along
# edges. The limit is about twice the count at 16. A missing paddle changes
# about 900 pixels.
default_tolerance : U64
default_tolerance = 16

default_limit : U64
default_limit = 600

report_tolerances : List(U64)
report_tolerances = [0, 4, 8, 16, 32, 64]

Found : { paths : List(Str), tolerance : U64, limit : U64 }

parse_from : List(Str), Found -> Try(Found, [Usage])
parse_from = |args, found| match args {
	[] => Ok(found)
	["--tolerance", value, .. as rest] => parse_from(rest, { ..found, tolerance: U64.from_str(value) ? |_| Usage })
	["--limit", value, .. as rest] => parse_from(rest, { ..found, limit: U64.from_str(value) ? |_| Usage })
	[word, .. as rest] if !word.starts_with("-") => parse_from(rest, { ..found, paths: found.paths.append(word) })
	_ => Err(Usage)
}

Frames : { native : Driver.Image, web : Driver.Image }

compare_files! : WebPixelCheck.Options => Try({ lines : List(Str), passed : Bool }, Str)
compare_files! = |options| {
	frames = { native: read_png!(options.native)?, web: read_png!(options.web)? }
	check(frames, { tolerance: options.tolerance, limit: options.limit }).map_err(|SizesDiffer(sizes)| "${options.native} is ${size_text(sizes.native)} and ${options.web} is ${size_text(sizes.web)}")
}

read_png! : Str => Try(Driver.Image, Str)
read_png! = |path| {
	bytes = Path.read_bytes!(Path.from_os_str(OsStr.from_str(path))) ? |_| "cannot read ${path}"
	Driver.png_rgba(bytes).map_err(|problem| "${path} is not a PNG that the reader takes: ${Str.inspect(problem)}")
}

size_text : { width : U64, height : U64 } -> Str
size_text = |{ width, height }| "${width.to_str()}x${height.to_str()}"

# The verdict lines, in the order the check prints them.
check : Frames, { tolerance : U64, limit : U64 } -> Try({ lines : List(Str), passed : Bool }, _)
check = |frames, { tolerance, limit }| {
	below = report_tolerances.keep_if(|reported| reported < tolerance)
	tolerances = List.join([below, [tolerance], report_tolerances.keep_if(|reported| reported > tolerance)])
	counts = changed_counts(frames, tolerances)?
	count_lines = tolerances.map2(counts, |reported, count| "tolerance ${reported.to_str()}: ${count.to_str()} changed pixels")
	count = counts.get(below.len()) ?? 0
	passed = count <= limit
	verdict =
		if passed {
			"ok: ${count.to_str()} pixels differ by more than ${tolerance.to_str()}, within the limit of ${limit.to_str()}"
		} else {
			"FAIL: ${count.to_str()} pixels differ by more than ${tolerance.to_str()}, and the limit is ${limit.to_str()}"
		}
	Ok({ lines: count_lines.append(verdict), passed })
}

# Gives the count of changed pixels at each tolerance, from one histogram of
# each pixel's largest colour channel difference.
changed_counts : Frames, List(U64) -> Try(List(U64), _)
changed_counts = |{ native, web }, tolerances| {
	if native.width != web.width or native.height != web.height {
		return Err(SizesDiffer({ native: { width: native.width, height: native.height }, web: { width: web.width, height: web.height } }))
	}
	var $pixels_at = List.repeat(0.U64, 256)
	var $index = 0
	while $index < native.pixels.len() {
		difference = [0, 1, 2].fold(0.U8, |largest, channel| largest.max(byte_difference({ native: native.pixels, web: web.pixels }, $index + channel)))
		$pixels_at = $pixels_at.update(difference.to_u64(), |count| count + 1) ?? $pixels_at
		$index = $index + 4
	}
	histogram = $pixels_at
	Ok(tolerances.map(|tolerance| histogram.drop_first(tolerance + 1).sum()))
}

byte_difference : { native : List(U8), web : List(U8) }, U64 -> U8
byte_difference = |{ native, web }, index| {
	a = native.get(index) ?? 0
	b = web.get(index) ?? 0
	if (a > b) a - b else b - a
}

image_of : List(List(U8)) -> Driver.Image
image_of = |pixels| { width: pixels.len(), height: 1, pixels: List.join(pixels) }

## A pixel has changed when one of its colour channels differs by more than the tolerance.
expect {
	native = image_of([[10, 10, 10, 255], [10, 10, 10, 255], [10, 10, 10, 255]])
	web = image_of([[10, 10, 10, 255], [14, 10, 10, 255], [10, 10, 30, 255]])
	changed_counts({ native, web }, [3, 4]) == Ok([2, 1])
}

## Alpha is not compared.
expect changed_counts({ native: image_of([[10, 10, 10, 255]]), web: image_of([[10, 10, 10, 0]]) }, [0]) == Ok([0])

## Two sizes cannot be compared.
expect {
	native = { width: 2, height: 1, pixels: List.repeat(0, 8) }
	web = { width: 1, height: 2, pixels: List.repeat(0, 8) }
	changed_counts({ native, web }, [0]) == Err(SizesDiffer({ native: { width: 2, height: 1 }, web: { width: 1, height: 2 } }))
}

## The paths come first, and the tolerance and the limit have defaults.
expect {
	actual = [
		WebPixelCheck.parse(["native.png", "web.png"]),
		WebPixelCheck.parse(["native.png", "--tolerance", "8", "web.png", "--limit", "1"]),
		WebPixelCheck.parse(["native.png"]),
		WebPixelCheck.parse(["native.png", "web.png", "--limit", "-1"]),
	]
	actual == [Ok({ native: "native.png", web: "web.png", tolerance: 16, limit: 600 }), Ok({ native: "native.png", web: "web.png", tolerance: 8, limit: 1 }), Err(Usage), Err(Usage)]
}

## The check prints the count at each report tolerance and at the chosen one, and fails above the limit.
expect {
	frames = { native: image_of([[0, 0, 0, 255], [0, 0, 0, 255]]), web: image_of([[0, 0, 0, 255], [200, 0, 0, 255]]) }
	counts = ["tolerance 0: 1 changed pixels", "tolerance 4: 1 changed pixels", "tolerance 8: 1 changed pixels", "tolerance 10: 1 changed pixels", "tolerance 16: 1 changed pixels", "tolerance 32: 1 changed pixels", "tolerance 64: 1 changed pixels"]
	actual = [check(frames, { tolerance: 10, limit: 1 }), check(frames, { tolerance: 10, limit: 0 })]
	expected = [
		Ok({ lines: counts.append("ok: 1 pixels differ by more than 10, within the limit of 1"), passed: Bool.True }),
		Ok({ lines: counts.append("FAIL: 1 pixels differ by more than 10, and the limit is 0"), passed: Bool.False }),
	]
	actual == expected
}
