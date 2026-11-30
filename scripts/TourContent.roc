import pf.Path
import pf.Stderr
import lib.Text
import LinkStubs
import Release
import Sdk

TourContent := [].{
	usage =
		\\usage: roc scripts/tools.roc tour-content check
		\\
		\\Fails if a Tutorial page has a bad tour marker or a desktop-only part
		\\outside a tour:skip block, if a Tour step source is missing or has a
		\\header that the site cannot point at the release URLs, or if a Tour
		\\step has a shaders.json.
		\\
		\\The marker rules match the site's Tour step builder, so a page that
		\\passes here also builds there.

	parse : List(Str) -> Try({}, [Usage])
	parse = |args| if (args == ["check"]) Ok({}) else Err(Usage)

	run! : {} => Try({}, [Exit(I32)])
	run! = |{}| match read_content!({}) {
		Ok(content) => {
			problems = content_problems(content)
			for problem in problems {
				Stderr.line!(problem) ?? {}
			}
			if (problems.is_empty()) Ok({}) else Err(Exit(1))
		}
		Err(err) => {
			Stderr.line!("tour-content: ${Str.inspect(err)}") ?? {}
			Err(Exit(1))
		}
	}
}

read_content! : {} => Try({ pages : List(Page), steps : List(Step) }, _)
read_content! = |{}| {
	var $page_names = []
	for entry in Path.utf8("guide/tutorial").list!()? {
		name = file_name(entry)
		if name.ends_with(".md") {
			$page_names = $page_names.append(name.drop_suffix(".md"))
		}
	}
	page_names = Text.sort($page_names)
	var $pages = []
	for name in page_names {
		path = "guide/tutorial/${name}.md"
		$pages = $pages.append({ path, text: Path.utf8(path).read_utf8!()? })
	}
	var $steps = []
	for name in page_names.prepend(stub) {
		dir = "examples/tutorial/${name}"
		main = Path.utf8("${dir}/main.roc")
		step = if main.is_file!() ?? False {
			{ name, source: Found(main.read_utf8!()?), shader_packs: shader_packs!(Path.utf8(dir), dir)? }
		} else {
			{ name, source: Missing, shader_packs: [] }
		}
		$steps = $steps.append(step)
	}
	Ok({ pages: $pages, steps: $steps })
}

# Each shaders.json under folder, a folder's own before its subfolders', with
# the subfolders in name order.
shader_packs! : Path.Path, Str => Try(List(Str), _)
shader_packs! = |folder, prefix| {
	var $files = []
	var $folders = []
	for entry in folder.list!()? {
		name = file_name(entry)
		if entry.is_dir!()? {
			$folders = $folders.append(name)
		} else {
			$files = $files.append(name)
		}
	}
	var $packs = if ($files.contains("shaders.json")) ["${prefix}/shaders.json"] else []
	for name in Text.sort($folders) {
		$packs = $packs.concat(shader_packs!(folder.join(name), "${prefix}/${name}")?)
	}
	Ok($packs)
}

file_name : Path.Path -> Str
file_name = |path| match path.filename() {
	Ok(name) => name.display()
	Err(_) => ""
}

BlockKind : [Skip, Only]

Block : [Closed, Open({ kind : BlockKind, line : U64 })]

Fence : { byte : U8, len : U64 }

## A page line, and the tour block that is open when it starts.
Line : { number : U64, text : Str, kind : [FenceOpen, InFence, Marker, Text], block : Block }

skip_open = "<!-- tour:skip -->"

skip_close = "<!-- /tour:skip -->"

# The tour-only text sits inside the comment, so GitHub and the desktop Guide do not show it.
only_open = "<!-- tour-only"

only_close = "-->"

kind_name : BlockKind -> Str
kind_name = |kind| match kind {
	Skip => "tour:skip"
	Only => "tour-only"
}

is_space : U8 -> Bool
is_space = |byte| byte == ' ' or (byte >= 9 and byte <= 13)

# A run of three or more backticks or tildes after any indent.
fence_of : Str -> Try(Fence, [NoFence])
fence_of = |line| match drop_spaces(line.to_utf8()) {
	[byte, .. as rest] if byte == '`' or byte == '~' => {
		len = 1 + (rest.find_first_index(|other| other != byte) ?? rest.len())
		if (len >= 3) Ok({ byte, len }) else Err(NoFence)
	}
	_ => Err(NoFence)
}

walk : Str -> { lines : List(Line), last : Block }
walk = |text| {
	var $fence = Err(NoFence)
	var $block = Closed
	var $lines = []
	var $number = 0.U64
	for text_line in text.split_on("\n") {
		$number = $number + 1
		trimmed = text_line.trim()
		block = $block
		var $kind = Text
		match $fence {
			Ok(fence) => {
				$kind = InFence
				if closes(fence, text_line) {
					$fence = Err(NoFence)
				}
			}
			Err(NoFence) => match fence_of(text_line) {
				Ok(opener) => {
					$fence = Ok(opener)
					$kind = FenceOpen
				}
				Err(NoFence) =>
					if trimmed == skip_open or trimmed == only_open {
						$kind = Marker
						if block == Closed {
							$block = Open({ kind: if (trimmed == skip_open) Skip else Only, line: $number })
						}
					} else if trimmed == skip_close or (trimmed == only_close and block_kind(block) == Ok(Only)) {
						$kind = Marker
						$block = Closed
					} else {
						{}
					}
			}
		}
		$lines = $lines.append({ number: $number, text: text_line, kind: $kind, block })
	}
	{ lines: $lines, last: $block }
}

closes : Fence, Str -> Bool
closes = |fence, line| match fence_of(line) {
	Ok(run) => run.byte == fence.byte and run.len >= fence.len and line.trim().to_utf8().len() == run.len
	Err(NoFence) => False
}

block_kind : Block -> Try(BlockKind, [Closed])
block_kind = |block| match block {
	Open(open) => Ok(open.kind)
	Closed => Err(Closed)
}

# A comment that starts with tour or /tour, as the regex <!--\s*/?tour\b finds it.
has_tour_marker : Str -> Bool
has_tour_marker = |line| line.split_on("<!--").drop_first(1).any(
	|rest| {
		name = drop_spaces(rest.to_utf8())
		word = if (name.first() == Ok('/')) name.drop_first(1) else name
		word.take_first(4) == "tour".to_utf8() and !(word.get(4).map_ok(is_word_byte) ?? False)
	},
)

drop_spaces : List(U8) -> List(U8)
drop_spaces = |bytes| match bytes.find_first_index(|byte| !is_space(byte)) {
	Ok(index) => bytes.drop_first(index)
	Err(NotFound) => []
}

# A byte past ASCII is part of a letter more often than not, as for Python's \w.
is_word_byte : U8 -> Bool
is_word_byte = |byte| LinkStubs.is_letter(byte) or LinkStubs.is_digit(byte) or byte == '_' or byte >= 128

Page : { path : Str, text : Str }

## A Tour step: its source, and the shaders.json files in its folder.
Step : { name : Str, source : [Missing, Found(Str)], shader_packs : List(Str) }

content_problems : { pages : List(Page), steps : List(Step) } -> List(Str)
content_problems = |{ pages, steps }| {
	page_problems = pages.map(|page| List.join([marker_problems(page.text, page.path), desktop_problems(page.text, page.path)])).join()
	step_problems = steps.map(
		|step| {
			file = "examples/tutorial/${step.name}/main.roc"
			match step.source {
				Missing => {
					role = if (step.name == stub) "the starting source of step 1" else "the answer of guide/tutorial/${step.name}.md"
					["${file} is missing: it is ${role}"]
				}
				Found(source) => List.join([header_problems(source, file), step.shader_packs.map(|pack| "${pack}: a Tour step cannot use shader packs")])
			}
		},
	).join()
	List.join([page_problems, step_problems])
}

stub = "00-start"

## The site points each local path in a step's app header at the release URL
## of its bundle, so the path must name the platform or a bundled package.
header_problems : Str, Str -> List(Str)
header_problems = |source, file| {
	header = source.split_on("\n").find_first(|line| line.starts_with("app ")) ?? ""
	quoted_paths(header).keep_if(
		|path| match Release.local_package(path) {
			Ok(name) => !Sdk.package_names.contains(name)
			Err(NotLocal) => True
		},
	).map(|path| "${file}: the header names \"${path}\", which has no release URL marker")
}

# Each quoted string that starts with ./ or ../, read left to right as the
# regex "(\.\.?/[^"]*)" finds them.
quoted_paths : Str -> List(Str)
quoted_paths = |line| {
	parts = line.split_on("\"")
	quotes = parts.len() - 1
	var $paths = []
	var $quote = 0
	while $quote < quotes {
		part = parts.get($quote + 1) ?? ""
		if $quote + 1 < quotes and (part.starts_with("./") or part.starts_with("../")) {
			$paths = $paths.append(part)
			$quote = $quote + 2
		} else {
			$quote = $quote + 1
		}
	}
	$paths
}

desktop_problems : Str, Str -> List(Str)
desktop_problems = |text, page| {
	var $problems = []
	for line in walk(text).lines {
		at = "${page}:${line.number.to_str()}"
		heading = line.text.drop_prefix("## ")
		problem = match line.kind {
			_ if block_kind(line.block) == Ok(Skip) => Err(NoProblem)
			FenceOpen => {
				info = fence_info(line.text)
				if (desktop_fences.contains(info)) Ok("${at} has a ${info} block outside a tour:skip block") else Err(NoProblem)
			}
			Text if line.text.starts_with("## ") and desktop_sections.any(|section| heading.starts_with(section)) =>
				Ok("${at} has the desktop-only section \"${heading}\" outside a tour:skip block")
			_ => Err(NoProblem)
		}
		match problem {
			Ok(message) => {
				$problems = $problems.append(message)
			}
			Err(NoProblem) => {}
		}
	}
	$problems
}

desktop_fences = ["sh", "diff"]

desktop_sections = ["Before you start", "Run the game", "Play the game", "Test ", "Get the "]

# The info string of a fence line, such as sh in ```sh.
fence_info : Str -> Str
fence_info = |line| {
	bytes = line.trim().to_utf8()
	start = bytes.find_first_index(|byte| byte != '`' and byte != '~') ?? bytes.len()
	(Str.from_utf8(bytes.drop_first(start)) ?? "").trim()
}

marker_problems : Str, Str -> List(Str)
marker_problems = |text, page| {
	{ lines, last } = walk(text)
	var $problems = []
	for line in lines {
		at = "${page}:${line.number.to_str()}"
		trimmed = line.text.trim()
		problem = match line.kind {
			Marker if trimmed == skip_open or trimmed == only_open => match line.block {
				Open(open) => Ok("${at} opens a ${kind_name(if (trimmed == skip_open) Skip else Only)} block inside the ${kind_name(open.kind)} block from line ${open.line.to_str()}")
				Closed => Err(NoProblem)
			}
			Marker if trimmed == skip_close and block_kind(line.block) != Ok(Skip) => Ok("${at} closes a tour:skip block that is not open")
			Text if has_tour_marker(line.text) => Ok("${at} has the unknown tour marker ${trimmed}")
			_ => Err(NoProblem)
		}
		match problem {
			Ok(message) => {
				$problems = $problems.append(message)
			}
			Err(NoProblem) => {}
		}
	}
	match last {
		Open(open) => $problems.append("${page}:${open.line.to_str()} opens a ${kind_name(open.kind)} block that never closes")
		Closed => $problems
	}
}

## A skip block that never closes names its opening line.
expect marker_problems("a\n<!-- tour:skip -->\nb\n", "p.md") == ["p.md:2 opens a tour:skip block that never closes"]

## A close with no open block names its line.
expect marker_problems("<!-- /tour:skip -->\n", "p.md") == ["p.md:1 closes a tour:skip block that is not open"]

## Blocks do not nest.
expect marker_problems("<!-- tour:skip -->\n<!-- tour-only\nx\n-->\n<!-- /tour:skip -->\n", "p.md").contains("p.md:2 opens a tour-only block inside the tour:skip block from line 1")

## A tour-only marker that closes on its own line is unknown.
expect marker_problems("<!-- tour-only -->\n", "p.md") == ["p.md:1 has the unknown tour marker <!-- tour-only -->"]

## Only a comment that starts with tour or /tour as a word is a tour marker.
expect marker_problems("<!-- a note -->\n<!-- tours -->\nx <!--/tour:end -->\n", "p.md") == ["p.md:3 has the unknown tour marker x <!--/tour:end -->"]

## A marker inside a fenced block is text.
expect marker_problems("```md\n<!-- tour:skip -->\n```\n", "p.md") == []

## Balanced skip and tour-only blocks pass.
expect {
	page =
		\\# 1. A window
		\\<!-- tour:skip -->
		\\## Run the game
		\\```sh
		\\roc main.roc
		\\```
		\\<!-- /tour:skip -->
		\\<!-- tour-only
		\\Press Run.
		\\-->
		\\
	marker_problems(page, "p.md") == []
}

## A shorter fence does not close a longer one.
expect marker_problems("````md\n```\n<!-- tour:skip -->\n````\n", "p.md") == []

## A sh block outside a skip block is desktop-only.
expect desktop_problems("Run:\n\n```sh\nroc main.roc\n```\n", "p.md") == ["p.md:3 has a sh block outside a tour:skip block"]

## Each desktop-only section outside a skip block fails.
expect
	["Before you start", "Run the game", "Play the game", "Test the calls", "Get the mesh file"].all(
		|section| desktop_problems("## ${section}\n", "p.md") == ["p.md:1 has the desktop-only section \"${section}\" outside a tour:skip block"],
	)

sample_header = "app [init, launch, loaded, step, view] { mesh: \"../../../packages/mesh/main.roc\", pf: platform \"../../../platform/main.roc\", roc: \"nightly\" }\n"

sample_pages = [{ path: "guide/tutorial/01-window.md", text: "# Page\n" }, { path: "guide/tutorial/02-character.md", text: "# Page\n" }]

sample_steps = ["00-start", "01-window", "02-character"].map(|name| { name, source: Found(sample_header), shader_packs: [] })

## Complete steps pass.
expect content_problems({ pages: sample_pages, steps: sample_steps }) == []

## The step 1 stub is required.
expect {
	steps = sample_steps.map(|step| if (step.name == "00-start") { name: step.name, source: Missing, shader_packs: [] } else step)
	content_problems({ pages: sample_pages, steps }) == ["examples/tutorial/00-start/main.roc is missing: it is the starting source of step 1"]
}

## Each page needs its answer.
expect {
	pages = sample_pages.append({ path: "guide/tutorial/03-moving.md", text: "# Page\n" })
	steps = sample_steps.append({ name: "03-moving", source: Missing, shader_packs: [] })
	content_problems({ pages, steps }) == ["examples/tutorial/03-moving/main.roc is missing: it is the answer of guide/tutorial/03-moving.md"]
}

## A step cannot use shader packs.
expect {
	packs = ["examples/tutorial/02-character/shaders.json", "examples/tutorial/02-character/assets/shaders.json"]
	steps = sample_steps.map(|step| if (step.name == "02-character") { name: step.name, source: step.source, shader_packs: packs } else step)
	content_problems({ pages: sample_pages, steps })
		== [
			"examples/tutorial/02-character/shaders.json: a Tour step cannot use shader packs",
			"examples/tutorial/02-character/assets/shaders.json: a Tour step cannot use shader packs",
		]
}

## A header path with no release URL fails.
expect {
	source = sample_header.replace_each("packages/mesh", "packages/extra")
	steps = sample_steps.map(|step| if (step.name == "01-window") { name: step.name, source: Found(source), shader_packs: [] } else step)
	content_problems({ pages: sample_pages, steps }) == ["examples/tutorial/01-window/main.roc: the header names \"../../../packages/extra/main.roc\", which has no release URL marker"]
}

## A page problem names the page.
expect {
	pages = [{ path: "guide/tutorial/01-window.md", text: "<!-- tour:skip -->\n## Run the game\n" }, { path: "guide/tutorial/02-character.md", text: "# Page\n" }]
	content_problems({ pages, steps: sample_steps }) == ["guide/tutorial/01-window.md:1 opens a tour:skip block that never closes"]
}

## Only the app line counts, and a path that is not a bundle's main.roc has no URL.
expect header_problems("# \"../x\"\napp [main!] { a: \"./a/main.roc\", pf: platform \"../platform/main.roc\" }\n", "m.roc") == ["m.roc: the header names \"./a/main.roc\", which has no release URL marker"]

## Desktop-only parts inside a skip block pass.
expect desktop_problems("<!-- tour:skip -->\n## Run the game\n\n```sh\nroc main.roc\n```\n<!-- /tour:skip -->\n## The Model\n", "p.md") == []
