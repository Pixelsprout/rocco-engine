import Bar
import ProjectPath
import Recents
import ui.GridKeys
import ui.Widget

## The cards of the launcher: how many fit in a window, which ones match a
## search and where a key goes.
Gallery := [].{

	Window : { width : F32, height : F32 }

	## The places in a window. `Beside` has the side card at the right, and
	## `Below` has a strip under the cards. `width` and `height` are the ones of
	## all the cards. Only the window sets them, so a search or a page with few
	## cards moves nothing. `Tight` puts the search in a row of its own.
	Layout : {
		window : Window,
		pad : F32,
		side : [Beside, Below],
		head : [Wide, Tight],
		width : F32,
		height : F32,
		columns : U64,
		rows : U64,
		card : { width : F32, height : F32 },
	}

	## The space between two cards.
	gap : F32
	gap = 12.0

	side_width : F32
	side_width = 320.0

	strip_height : F32
	strip_height = 64.0

	## One row of buttons, such as the pages.
	row_height : F32
	row_height = 32.0

	layout : Window -> Layout
	layout = |window| {
		is_narrow = window.width < 1060.0
		is_tight = window.width < 720.0
		pad = if (is_tight) 12.0 else 20.0
		width = window.width - pad * 2.0 - (if (is_narrow) 0.0 else side_width + 20.0)
		head = if (is_tight) row_height * 2.0 + 8.0 else row_height
		strip = if (is_narrow) gap + strip_height else 0.0
		height = (window.height - Bar.height - pad * 2.0 - head - row_height - gap * 2.0 - strip).max(120.0)
		columns = fits({ room: width, part: if (is_tight) 170.0 else 240.0 })
		card_width = share(width, columns)
		picture = card_width - 20.0
		rows = fits({ room: height, part: picture * 0.54 + names_height })
		{
			window,
			pad,
			side: if (is_narrow) Below else Beside,
			head: if (is_tight) Tight else Wide,
			width,
			height,
			columns,
			rows,
			card: { width: card_width, height: share(height, rows).min(whole(picture * 0.75 + names_height)) },
		}
	}

	## The projects that match a search, in their order. Each word must be in the
	## path, and a path matches as a whole.
	matches : List(Recents.Project), { query : Str, system : Widget.System } -> List(Recents.Project)
	matches = |projects, { query, system }| {
		words = if ProjectPath.is_like(query) {
			[plain(ProjectPath.read(query, system).map_ok(ProjectPath.to_str) ?? query.trim().drop_prefix("~"), system)]
		} else {
			plain(query, system).split_on(" ").drop_if(Str.is_empty)
		}
		if words.is_empty() {
			projects
		} else {
			projects.keep_if(
				|project| {
					path = plain(project.path.to_str(), system)
					words.all(|word| path.contains(word))
				},
			)
		}
	}

	## A place in the cards: the `index` of the chosen one of `count`.
	Place : { index : U64, count : U64 }

	## Where a key goes from a place. `Up` from the first row goes to the search.
	move : Place, { layout : Layout, way : GridKeys.Way } -> [To(U64), Search]
	move = |{ index, count }, { layout: { columns, rows, .. }, way }| {
		last = if (count == 0) 0 else count - 1
		size = columns * rows
		match way {
			Left => To(if (index == 0) 0 else index - 1)
			Right => To((index + 1).min(last))
			Up => if (index < columns) Search else To(index - columns)
			Down => To(if (index // columns < last // columns) (index + columns).min(last) else index)
			First => To(0)
			Last => To(last)
			PageBack => To(if (index < size) index else index - size)
			PageForward => To(if (index // size < last // size) (index + size).min(last) else index)
		}
	}

	## The page that shows a place, counted from 0.
	page : Place, Layout -> { index : U64, count : U64 }
	page = |{ index, count }, { columns, rows, .. }| {
		size = columns * rows
		{ index: index // size, count: ((count + size - 1) // size).max(1) }
	}

	on_page : List(a), { page : U64, layout : Layout } -> List(a)
	on_page = |cards, { page: number, layout: { columns, rows, .. } }| cards.sublist({ start: number * columns * rows, len: columns * rows })
}

# The name and the folder under a picture, with the space inside the card.
names_height : F32
names_height = 62.0

# How many parts of at least one size fit side by side.
fits : { room : F32, part : F32 } -> U64
fits = |{ room, part }| ((room + Gallery.gap) / (part + Gallery.gap)).to_u64_wrap().max(1)

share : F32, U64 -> F32
share = |room, count| whole((room - Gallery.gap * (count - 1).to_f32()) / count.to_f32())

# A size in whole pixels keeps the edges sharp.
whole : F32 -> F32
whole = |size| size.to_u64_wrap().to_f32()

plain : Str, Widget.System -> Str
plain = |text, system| {
	lower = text.with_ascii_lowercased()
	if (system == Windows) lower.replace_each("\\", "/") else lower
}

## The first window shows 4 by 3 cards beside the side card. A narrow one has a strip below, and a tight one smaller cards.
expect {
	shown = [(1440.0, 900.0), (800.0, 900.0), (420.0, 800.0), (320.0, 200.0)].map(
		|(width, height)| {
			{ columns, rows, card, side, head, .. } = Gallery.layout({ width, height })
			(columns, rows, card, side, head)
		},
	)
	shown == [(4, 3, { width: 256.0, height: 234.0 }, Beside, Wide), (3, 3, { width: 245.0, height: 209.0 }, Below, Wide), (2, 3, { width: 192.0, height: 168.0 }, Below, Tight), (1, 1, { width: 296.0, height: 120.0 }, Below, Tight)]
}

## The cards and the rows around them fit in the window, at each size.
expect List.from_iter((0.U64).to(120)).all(
	|step| {
		window = { width: 480.0 + step.to_f32() * 17.0, height: 420.0 + step.to_f32() * 9.0 }
		{ pad, side, head, width, height, columns, rows, card, .. } = Gallery.layout(window)
		across = |count, size| count.to_f32() * (size + Gallery.gap) - Gallery.gap
		strip = if (side == Below) Gallery.gap + Gallery.strip_height else 0.0
		head_height = if (head == Tight) 72.0 else 32.0
		across(columns, card.width) <= width and across(rows, card.height) <= height and Bar.height + pad * 2.0 + head_height + Gallery.gap * 2.0 + height + Gallery.row_height + strip <= window.height + 0.01
	},
)

at : ProjectPath -> Recents.Project
at = |path| { path, last: NoPrefab, opened: 0 }

home : List(Recents.Project)
home = ["/home/pip/games/village", "/home/pip/games/orchard-run", "/home/pip/archive/village", "/home/pip/games/Night Bus"].map(at)

found : Str -> List(Str)
found = |query| Gallery.matches(home, { query, system: MacOS }).map(|project| project.path.to_str().drop_prefix("/home/pip/"))

## Each word must be in the path, in any order and case. No words match all the projects.
expect [found("vill"), found("VILLAGE arch"), found(" run "), found("night bus"), found("moss"), found("  ")] == [["games/village", "archive/village"], ["archive/village"], ["games/orchard-run"], ["games/Night Bus"], [], ["games/village", "games/orchard-run", "archive/village", "games/Night Bus"]]

## A path matches as a whole, in quotes, as a URL, and with ~ for a home folder that the Editor does not know.
expect ["/home/pip/games/vil", "'/home/pip/games/village/'", "file:///home/pip/games/village", "~/games/vil", "/home/pip/games village"].map(found) == [["games/village"], ["games/village"], ["games/village"], ["games/village"], []]

## On Windows, either separator matches.
expect Gallery.matches([at("C:\\games\\village")], { query: "c:/games/vil", system: Windows }).len() == 1

# 10 cards on pages of 2 by 2.
two_by_two : Gallery.Layout
two_by_two = { ..Gallery.layout({ width: 1440.0, height: 900.0 }), columns: 2, rows: 2 }

moved : U64, List(GridKeys.Way) -> List([To(U64), Search])
moved = |index, ways| ways.map(|way| Gallery.move({ index, count: 9 }, { layout: two_by_two, way }))

## The arrows cross a page edge and stop at the ends. Down goes to the last card when the last row is short, and stays in the last row.
expect (moved(3, [Left, Right, Up, Down]), moved(0, [Left, Up]), moved(8, [Right, Down]), moved(7, [Down]), moved(1, [Up])) == ([To(2), To(4), To(1), To(5)], [To(0), Search], [To(8), To(8)], [To(8)], [Search])

## A page turns to the card in the same place, or to the last one. The ends stay.
expect (moved(5, [PageBack, PageForward, First, Last]), moved(1, [PageBack]), moved(8, [PageForward])) == ([To(1), To(8), To(0), To(8)], [To(1)], [To(8)])

## The page follows the chosen card, and no cards are one empty page.
expect {
	pages = [(0, 9), (5, 9), (8, 9), (0, 8), (0, 0)].map(|(index, count)| Gallery.page({ index, count }, two_by_two))
	(pages, Gallery.on_page([1, 2, 3, 4, 5, 6], { page: 1, layout: two_by_two })) == ([{ index: 0, count: 3 }, { index: 1, count: 3 }, { index: 2, count: 3 }, { index: 0, count: 2 }, { index: 0, count: 1 }], [5, 6])
}
