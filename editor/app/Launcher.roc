import Bar
import Gallery
import Opened
import PanelId
import ProjectPath
import Recents
import StoredTheme
import editor.Editor
import pf.Key
import pf.Input
import pf.QueryResults
import pf.Vocabulary
import ui.Button
import ui.Focus
import ui.KeyRepeat
import ui.MenuBar
import ui.Shortcut
import ui.TextField
import ui.Ui
import ui.Widget

## The first screen of the Editor with no start arguments: the projects that the
## person opened before, a search over them and a form for the path of another
## one. It touches no disk. `update` and `receive` give Requests, and the app
## gives the Answers to `receive`.
Launcher :: {
	system : Widget.System,
	clock : Opened.Clock,
	theme : Editor.Theme,
	recents : Recents,
	folders : List({ path : Str, state : [Asked, Found(Found)] }),
	window : Gallery.Window,
	query : Str,
	selected : Str,
	# The project that a clear of the search goes back to.
	kept : Str,
	form : [NoForm, Form(Str)],
	refusal : Refusal,
	opening : [Idle, Asking({ path : Str, from : Asker }), Opening(Str)],
	failure : [NoFailure, NotSaved(Str), NotOpened(Str)],
	widgets : Widgets,
	tap : [NoTap, Tap({ path : Str, wait : F32 })],
	requests : List(Request),
}.{

	## What is at a path. A `Project` is a folder with an `assets` folder in it.
	## The Str of `Unreadable` says why the system did not let the Editor look.
	Found : [Project, NoAssets, Missing, Unreadable(Str)]

	## - `Check`: look at the folder at a whole path and answer with `Folder`.
	## - `Open`: start the Editor again with this project.
	## - `Save`: keep a value in the Store.
	## - `Remove`: remove the value of a key from the Store.
	## - `Copy`: put a text on the clipboard.
	Request : [Check(Str), Open({ folder : Str, last : [NoPrefab, Prefab(Str)] }), Save(Recents.Saved), Remove(Str), Copy(Str)]

	## `path` is the one of the `Check`, and the Str of `Removed` is the key. The
	## Str of the others says why.
	Answer : [Folder({ path : Str, found : Found }), Removed(Str), NotSaved(Str), NotOpened(Str)]

	Widgets : { buttons : Button, focus : Focus, menu : MenuBar, search : TextField, path : TextField, repeat : KeyRepeat, shortcut : Shortcut }

	Asker : [Cards, Query, PathForm]

	## Why a typed path does not open.
	Refusal : [NoRefusal, NoPath, NoHome, NotFull, At(Str, Found)]

	Card : { id : U64, path : Str, last : [NoPrefab, Prefab(Str)], opened : { short : Str, long : Str }, found : Found }

	## All that shows. `cards` are the ones of the page, which holds the chosen
	## one. `total` counts the projects and `count` the ones that match.
	View : {
		theme : Editor.Theme,
		system : Widget.System,
		layout : Gallery.Layout,
		menus : List(MenuBar.Menu),
		widgets : Widgets,
		problems : List(Str),
		opening : [Idle, Asking, Opening(Str)],
		query : Str,
		search : TextField.Field,
		total : U64,
		count : U64,
		cards : List(Card),
		page : { index : U64, count : U64 },
		chosen : [NoCard, Chosen(Card)],
		form : [NoForm, Form(TextField.Field)],
		refusal : Refusal,
	}

	## `saved` holds the values of the Store.
	init : { system : Widget.System, clock : Opened.Clock, saved : List(Recents.Saved), window : Gallery.Window } -> Launcher
	init = |{ system, clock, saved, window }| {
		recents = Recents.read(saved)
		first = recents.projects().first().map_ok(|project| project.path) ?? ""
		launcher = {
			system,
			clock,
			theme: StoredTheme.read(saved),
			recents,
			folders: [],
			window,
			query: "",
			selected: first,
			kept: first,
			form: NoForm,
			refusal: NoRefusal,
			opening: Idle,
			failure: NoFailure,
			widgets: {
				buttons: Button.idle,
				focus: Focus.none,
				menu: MenuBar.closed,
				search: TextField.new(system),
				path: TextField.new(system),
				repeat: KeyRepeat.idle,
				shortcut: Shortcut.idle,
			},
			tap: NoTap,
			requests: [],
		}
		settle(launcher)
	}

	## Takes the answers of the app. Call it before `update` in each step. Put the
	## answers of the Store first, because a failed write stops an `Open`.
	receive : Launcher, List(Answer) -> { launcher : Launcher, requests : List(Request) }
	receive = |launcher, answers| flush(settle(answers.fold(launcher, take)))

	## One step of the input. The results are the ones of the last view.
	update : Launcher, { input : Vocabulary.Input, results : Vocabulary.QueryResults, dt : F32 } -> { launcher : Launcher, requests : List(Request) }
	update = |launcher, { input, results, dt }| {
		sized = { ..launcher, window: input.window }
		match sized.opening {
			Opening(_) => { launcher: sized, requests: [] }
			_ => flush(ask_for_cards(settle(step(sized, { input, results, dt }))))
		}
	}

	shown : Launcher -> View
	shown = |launcher| {
		{ system, theme, query, widgets, .. } = launcher
		layout = Gallery.layout(launcher.window)
		found = matching(launcher)
		index = found.find_first_index(|project| project.path == launcher.selected)
		page = Gallery.page({ index: index ?? 0, count: found.len() }, layout)
		cards = Gallery.on_page(found, { page: page.index, layout }).map(|project| card_of(launcher, project))
		{
			theme,
			system,
			layout,
			menus: menus_of(theme),
			widgets,
			problems: problems_of(launcher),
			opening: match launcher.opening {
				Idle => Idle
				Asking(_) => Asking
				Opening(path) => Opening(path)
			},
			query,
			search: search_field(launcher),
			total: launcher.recents.projects().len(),
			count: found.len(),
			cards,
			page,
			chosen: match cards.find_first(|card| card.path == launcher.selected) {
				Ok(card) => Chosen(card)
				Err(_) => NoCard
			},
			form: match path_fields(launcher).first() {
				Ok(field) => Form(field)
				Err(_) => NoForm
			},
			refusal: launcher.refusal,
		}
	}

	## The UI theme of the search, which leaves room for the Clear button in it.
	search_theme : Ui.Theme -> Ui.Theme
	search_theme = |ui| { ..ui, pad: { ..ui.pad, field: { ..ui.pad.field, right: 62.0 } } }

	is_eq : _
}

Action : [
	Search(Str),
	FocusSearch,
	ClearSearch,
	FocusCards,
	Go(Gallery.Way),
	Pick(Str),
	OpenChosen,
	OpenQuery,
	OpenForm(Str),
	CloseForm,
	Submit,
	OpenFolder(Str),
	Remove,
	SwitchTheme,
]

# Each action drops the refusal and the question of the one before. A folder that
# answers late must not open after the person went on.
act : Launcher, Action -> Launcher
act = |launcher, action| {
	calm = { ..launcher, refusal: NoRefusal, opening: Idle, failure: NoFailure }
	match action {
		Search(query) => {
			searched = search_for(calm, query)
			on(end_edits(searched), PanelId.launcher.search)
		}
		FocusSearch => on(calm, PanelId.launcher.search)
		ClearSearch => {
			cleared = search_for(calm, "")
			if (launcher.widgets.focus.is_on(PanelId.launcher.search)) on(end_edits(cleared), PanelId.launcher.search) else on(cleared, PanelId.launcher.cards)
		}
		FocusCards => on(calm, PanelId.launcher.cards)
		Go(way) => {
			found = matching(calm)
			index = found.find_first_index(|project| project.path == calm.selected) ?? 0
			match Gallery.move({ index, count: found.len() }, { layout: Gallery.layout(calm.window), way }) {
				Search => on(calm, PanelId.launcher.search)
				To(next) => match found.get(next) {
					Ok(project) => on(pick(calm, project.path), PanelId.launcher.cards)
					Err(_) => calm
				}
			}
		}
		Pick(path) => on(pick({ ..calm, form: NoForm }, path), PanelId.launcher.cards)
		OpenChosen => if (matching(calm).any(|project| project.path == calm.selected)) ask(calm, { path: calm.selected, from: Cards }) else calm
		OpenQuery => open_text(calm, { text: calm.query, from: Query })
		OpenForm(text) => {
			# A second ask for the form keeps what the person typed.
			form = if (text == "" and calm.form != NoForm) calm.form else Form(text)
			on(end_edits({ ..calm, form }), PanelId.launcher.path)
		}
		CloseForm => on({ ..calm, form: NoForm }, PanelId.launcher.cards)
		Submit => match calm.form {
			Form(text) => open_text(calm, { text, from: PathForm })
			NoForm => calm
		}
		OpenFolder(path) => ask(
			calm,
			{
				path,
				from: match calm.form {
					Form(_) => PathForm
					NoForm => Query
				},
			},
		)
		Remove => if (matching(calm).any(|project| project.path == calm.selected)) calm.recents.keys(calm.selected).fold(calm, |all, key| send(all, Remove(key))) else calm
		SwitchTheme => {
			theme = Bar.other_theme(calm.theme)
			send({ ..calm, theme }, Save(StoredTheme.write(theme)))
		}
	}
}

send : Launcher, Launcher.Request -> Launcher
send = |launcher, request| { ..launcher, requests: launcher.requests.append(request) }

flush : Launcher -> { launcher : Launcher, requests : List(Launcher.Request) }
flush = |launcher| { launcher: { ..launcher, requests: [] }, requests: launcher.requests }

on : Launcher, U64 -> Launcher
on = |launcher, id| { ..launcher, widgets: { ..launcher.widgets, focus: Focus.on(id) } }

# A field with no edit starts one with the text of the launcher, all selected.
end_edits : Launcher -> Launcher
end_edits = |launcher| {
	{ widgets, .. } = launcher
	{ ..launcher, widgets: { ..widgets, search: widgets.search.cancel(), path: widgets.path.cancel() } }
}

matching : Launcher -> List(Recents.Project)
matching = |{ recents, query, system, .. }| Gallery.matches(recents.projects(), { query, system })

has_query : Launcher -> Bool
has_query = |{ query, .. }| query.trim() != ""

# The first match gets the selection, or the project whose whole path it is.
search_for : Launcher, Str -> Launcher
search_for = |launcher, query| {
	next = { ..launcher, query, kept: if (has_query(launcher)) launcher.kept else launcher.selected }
	if has_query(next) {
		found = matching(next)
		path = ProjectPath.read(query, next.system) ?? ""
		first = found.find_first(|project| project.path == path) ?? (found.first() ?? { path: "", last: NoPrefab, opened: 0 })
		{ ..next, selected: first.path }
	} else {
		projects = next.recents.projects()
		is_there = projects.any(|project| project.path == next.kept)
		{ ..next, selected: if (is_there) next.kept else projects.first().map_ok(|project| project.path) ?? "" }
	}
}

pick : Launcher, Str -> Launcher
pick = |launcher, path| {
	picked = { ..launcher, selected: path, kept: path }
	# The person can put a missing folder back while the launcher shows.
	match found_at(launcher, path) {
		Project => picked
		_ => send(picked, Check(path))
	}
}

found_at : Launcher, Str -> Launcher.Found
found_at = |{ folders, .. }, path| match folders.find_first(|folder| folder.path == path) {
	Ok({ state: Found(found), .. }) => found
	_ => Project
}

open_text : Launcher, { text : Str, from : Launcher.Asker } -> Launcher
open_text = |launcher, { text, from }| match ProjectPath.read(text, launcher.system) {
	Ok(path) => ask(launcher, { path, from })
	Err(Empty) => { ..launcher, refusal: NoPath }
	Err(NoHome) => { ..launcher, refusal: NoHome }
	Err(NotFull) => { ..launcher, refusal: NotFull }
}

ask : Launcher, { path : Str, from : Launcher.Asker } -> Launcher
ask = |launcher, asked| send({ ..launcher, opening: Asking(asked) }, Check(asked.path))

take : Launcher, Launcher.Answer -> Launcher
take = |launcher, answer| match answer {
	NotSaved(reason) => {
		opening = match launcher.opening {
			Asking(_) => Idle
			_ => launcher.opening
		}
		{ ..launcher, opening, failure: NotSaved(reason) }
	}
	Removed(key) => removed(launcher, key)
	NotOpened(reason) => { ..launcher, opening: Idle, failure: NotOpened(reason) }
	Folder({ path, found }) => {
		folders = launcher.folders.drop_if(|folder| folder.path == path).append({ path, state: Found(found) })
		known = { ..launcher, folders }
		match launcher.opening {
			Asking(asked) if asked.path == path => {
				idle = { ..known, opening: Idle }
				match (found, asked.from) {
					(Project, _) => {
						last = launcher.recents.projects().find_first(|project| project.path == path).map_ok(|project| project.last) ?? NoPrefab
						send({ ..known, opening: Opening(path) }, Open({ folder: path, last }))
					}
					# The card and the side card show what is wrong with a project.
					(_, Cards) => idle
					_ => { ..idle, refusal: At(path, found) }
				}
			}
			_ => known
		}
	}
}

# The card stays until the Store removed its key, so a failure loses nothing.
# The next match takes the place of the chosen one.
removed : Launcher, Str -> Launcher
removed = |launcher, key| {
	recents = launcher.recents.without(key)
	is_there = |path| recents.projects().any(|project| project.path == path)
	found = matching(launcher)
	rest = found.keep_if(|project| is_there(project.path))
	index = found.find_first_index(|project| project.path == launcher.selected) ?? 0
	selected = if is_there(launcher.selected) {
		launcher.selected
	} else {
		(rest.get(index) ?? (rest.last() ?? { path: "", last: NoPrefab, opened: 0 })).path
	}
	{ ..launcher, recents, selected, kept: if (is_there(launcher.kept)) launcher.kept else selected }
}

# Only the cards that show need an answer, so a long list asks for one page.
ask_for_cards : Launcher -> Launcher
ask_for_cards = |launcher| launcher.shown().cards.fold(
	launcher,
	|asking, { path, .. }| if asking.folders.any(|folder| folder.path == path) {
		asking
	} else {
		send({ ..asking, folders: asking.folders.append({ path, state: Asked }) }, Check(path))
	},
)

step : Launcher, { input : Vocabulary.Input, results : Vocabulary.QueryResults, dt : F32 } -> Launcher
step = |launcher, { input, results, dt }| {
	view = launcher.shown()
	{ buttons, focus, menu, repeat, shortcut, .. } = launcher.widgets
	pointer = buttons.update({ input, results })
	keyed = focus.update({ input, order: focus_order(view) })
	opened = menu.update({ input, events: pointer.events.concat(keyed.events), focus: keyed.focus, menus: view.menus })
	repeated = repeat.update({ input, keys: ways.map(|way| way.code), dt })
	commanded = shortcut.update({ input, keys: [Key.code(F)], command: CmdOrCtrl })
	{ pressed, tap } = taps(pointer.events, { view, tap: launcher.tap, dt })
	pushed = keyed.events.join_map(|event| button_actions(event, view))
	typed = if menu.is_open() {
		[]
	} else if !commanded.fired.is_empty() {
		if (view.total == 0) [] else [FocusSearch]
	} else {
		key_actions({ view, input, fired: repeated.fired })
	}
	routed = {
		..launcher,
		tap,
		widgets: { ..launcher.widgets, buttons: pointer.buttons, focus: opened.focus, menu: opened.bar, repeat: repeated.repeat, shortcut: commanded.shortcut },
	}
	acted = List.join([pressed, pushed, typed]).fold(routed, act)
	written = write({ launcher: acted, events: pointer.events }, { input, results, dt })
	# Enter comes last, because the same step can hold the last typed character.
	is_entered = !menu.is_open() and [Enter, KpEnter].any(|key| input.pressed.contains(Key.code(key)))
	if (is_entered) enter(written, focus) else written
}

ways : List({ code : U16, way : Gallery.Way })
ways = [
	{ code: Key.code(Left), way: Left },
	{ code: Key.code(Right), way: Right },
	{ code: Key.code(Up), way: Up },
	{ code: Key.code(Down), way: Down },
	{ code: Key.code(Home), way: First },
	{ code: Key.code(End), way: Last },
	{ code: Key.code(PageUp), way: PageBack },
	{ code: Key.code(PageDown), way: PageForward },
]

double_click_seconds : F32
double_click_seconds = 0.4

# A second click on one card opens it. The first one has chosen it.
taps : List(Widget.Event), { view : Launcher.View, tap : [NoTap, Tap({ path : Str, wait : F32 })], dt : F32 } -> { pressed : List(Action), tap : [NoTap, Tap({ path : Str, wait : F32 })] }
taps = |events, { view, tap, dt }| {
	waiting = match tap {
		Tap({ path, wait }) if wait > dt => Tap({ path, wait: wait - dt })
		_ => NoTap
	}
	events.fold(
		{ pressed: [], tap: waiting },
		|acc, event| match event {
			Clicked(id) => match view.cards.find_first(|card| card.id == id) {
				Ok({ path, .. }) => {
					is_second = match acc.tap {
						Tap(first) => first.path == path
						NoTap => False
					}
					{
						pressed: acc.pressed.concat(if (is_second) [Pick(path), OpenChosen] else [Pick(path)]),
						tap: if (is_second) NoTap else Tap({ path, wait: double_click_seconds }),
					}
				}
				Err(_) => { ..acc, pressed: acc.pressed.concat(button_actions(event, view)) }
			}
			Pressed(_) => acc
		},
	)
}

button_actions : Widget.Event, Launcher.View -> List(Action)
button_actions = |event, view| {
	ids = PanelId.launcher
	bindings = [
		(ids.clear, Search("")),
		(ids.clear_query, Search("")),
		(ids.open_form, OpenForm("")),
		(ids.previous, Go(PageBack)),
		(ids.next, Go(PageForward)),
		(ids.open, OpenChosen),
		(ids.open_query, OpenQuery),
		(ids.remove, Remove),
		(ids.submit, Submit),
		(ids.back, CloseForm),
		(PanelId.theme, SwitchTheme),
	]
	holder = match view.refusal {
		At(path, NoAssets) => [(ids.holder, OpenFolder(ProjectPath.parent(path)))]
		_ => []
	}
	bindings.concat(holder).keep_oks(|(id, action)| if (event == Clicked(id)) Ok(action) else Err(Idle))
}

# The keys of the launcher. A field keeps the ones that change its text.
key_actions : { view : Launcher.View, input : Vocabulary.Input, fired : List(U16) } -> List(Action)
key_actions = |{ view, input, fired }| {
	is_on = |id| view.widgets.focus.is_on(id)
	is_pressed = |key| input.pressed.contains(Key.code(key))
	is_modified = [LeftSuper, RightSuper, LeftControl, RightControl, LeftAlt, RightAlt].any(|key| input.held.contains(Key.code(key)))
	is_writing = is_on(PanelId.launcher.search) or is_on(PanelId.launcher.path)
	gone = ways.keep_if(|{ code, .. }| fired.contains(code)).map(|{ way, .. }| way)
	pasted = input.pastes.keep_oks(
		|paste| match paste {
			Pasted(text) => Ok(text.replace_each("\r", " ").replace_each("\n", " ").trim())
			TooLarge => Err(TooLarge)
		},
	)
	if is_pressed(Escape) {
		if view.form != NoForm {
			[CloseForm]
		} else if view.query != "" {
			[ClearSearch]
		} else {
			[FocusCards]
		}
	} else if is_writing {
		if (is_on(PanelId.launcher.search)) gone.join_map(
			|way| match way {
				Down if view.count > 0 => [FocusCards]
				PageBack | PageForward => [Go(way), FocusSearch]
				_ => []
			},
		) else []
	} else if !pasted.is_empty() {
		text = Str.join_with(pasted, " ")
		if (view.total == 0 or view.form != NoForm) [OpenForm(text)] else [Search(text)]
	} else if is_modified {
		[]
	} else if is_pressed(Slash) and view.total > 0 {
		[FocusSearch]
	} else if is_pressed(O) {
		[OpenForm("")]
	} else if is_on(PanelId.launcher.cards) {
		if (is_pressed(Delete) or is_pressed(Backspace)) [Remove] else gone.map(|way| Go(way))
	} else {
		gone.keep_if(|way| way == PageBack or way == PageForward).map(|way| Go(way))
	}
}

# Enter on a button is a click, which Focus gives.
enter : Launcher, Focus -> Launcher
enter = |launcher, focus| {
	is_on = |id| focus.is_on(id)
	if is_on(PanelId.launcher.path) {
		act(launcher, Submit)
	} else if is_on(PanelId.launcher.search) and matching(launcher).is_empty() {
		if (ProjectPath.is_like(launcher.query)) act(launcher, OpenQuery) else launcher
	} else if is_on(PanelId.launcher.search) or is_on(PanelId.launcher.cards) {
		act(launcher, OpenChosen)
	} else {
		launcher
	}
}

# The two fields. A field with the focus always has its edit open, so the keys
# that would end the edit do not reach it.
write : { launcher : Launcher, events : List(Widget.Event) }, { input : Vocabulary.Input, results : Vocabulary.QueryResults, dt : F32 } -> Launcher
write = |{ launcher, events }, { input, results, dt }| {
	ends = [Enter, KpEnter, Escape].map(Key.code)
	keys = { ..input, pressed: input.pressed.drop_if(|code| ends.contains(code)) }
	ui = launcher.theme.ui
	change = |text, { focus, id, fields, theme }| {
		begun = if (focus.is_on(id) and !text.is_editing()) [Clicked(id)] else []
		text.update({ input: keys, results, events: events.concat(begun), focus, fields, is_finished: False, theme, dt })
	}
	{ widgets, .. } = launcher
	# Without the projects there is no search to write in.
	searches = if (launcher.recents.projects().is_empty()) [] else [search_field(launcher)]
	search = change(widgets.search, { focus: widgets.focus, id: PanelId.launcher.search, fields: searches, theme: Launcher.search_theme(ui) })
	paths = path_fields(launcher)
	path = change(widgets.path, { focus: search.focus, id: PanelId.launcher.path, fields: paths, theme: ui })
	next = { ..launcher, widgets: { ..widgets, search: search.text, path: path.text, focus: path.focus } }
	copied = search.copies.concat(path.copies).fold(next, |all, text| send(all, Copy(text)))
	query = searches.first().map_ok(|field| search.text.current(field)) ?? launcher.query
	searched = if (query == launcher.query) copied else search_for({ ..copied, refusal: NoRefusal, opening: Idle }, query)
	match (searched.form, paths) {
		(Form(old), [field]) => {
			text = path.text.current(field)
			if (text == old) searched else { ..searched, form: Form(text), refusal: NoRefusal, opening: Idle }
		}
		_ => searched
	}
}

# A Panel that is gone cannot keep the focus. The cards get it, or the one button
# that helps.
settle : Launcher -> Launcher
settle = |launcher| {
	view = launcher.shown()
	order = focus_order(view)
	if order.any(|id| launcher.widgets.focus.is_on(id)) {
		launcher
	} else {
		homes = [PanelId.launcher.cards, PanelId.launcher.open_query, PanelId.launcher.clear_query, PanelId.launcher.open_form]
		on(launcher, homes.find_first(|id| order.contains(id)) ?? PanelId.launcher.path)
	}
}

focus_order : Launcher.View -> List(U64)
focus_order = |view| {
	ids = PanelId.launcher
	when = |is_shown, id| if (is_shown) [id] else []
	is_below = view.layout.side == Below
	form = match view.form {
		NoForm => []
		Form(_) => List.join([
			[ids.path],
			match view.refusal {
				At(path, NoAssets) => when(ProjectPath.name(path) == "assets", ids.holder)
				_ => []
			},
			[ids.submit, ids.back],
		])
	}
	side = if view.form != NoForm {
		form
	} else {
		match view.chosen {
			NoCard => []
			Chosen({ found, .. }) => when(found == Project, ids.open).append(ids.remove)
		}
	}
	main = if view.total == 0 {
		[ids.open_form]
	} else {
		List.join([
			[ids.search],
			when(view.query != "", ids.clear),
			[ids.open_form],
			when(view.count > 0, ids.cards),
			when(view.count == 0 and ProjectPath.is_like(view.query), ids.open_query),
			when(view.count == 0, ids.clear_query),
			when(view.page.index > 0, ids.previous),
			when(view.page.index + 1 < view.page.count, ids.next),
		])
	}
	List.join([view.widgets.menu.focus_order(view.menus), if (is_below and view.form != NoForm) [] else main, side])
}

menus_of : Editor.Theme -> List(MenuBar.Menu)
menus_of = |theme| [{ id: PanelId.menus.view, label: "View", items: [Bar.theme_item(theme)] }]

problems_of : Launcher -> List(Str)
problems_of = |{ recents, failure, .. }| List.join([
	match failure {
		NoFailure => []
		NotSaved(reason) => ["Not saved. ${reason}"]
		NotOpened(reason) => ["The project did not open. ${reason}"]
	},
	counted(
		recents.problems().newer,
		{ one: "A newer Editor saved one of your projects. This one leaves it as it is.", more: |count| "A newer Editor saved ${count} of your projects. This one leaves them as they are." },
	),
	counted(
		recents.problems().unread,
		{ one: "One saved project does not read. The Editor leaves it as it is.", more: |count| "${count} saved projects do not read. The Editor leaves them as they are." },
	),
])

counted : U64, { one : Str, more : Str -> Str } -> List(Str)
counted = |count, { one, more }| if (count == 0) [] else if (count == 1) [one] else [more(count.to_str())]

card_of : Launcher, Recents.Project -> Launcher.Card
card_of = |launcher, { path, last, opened }| {
	place = launcher.recents.projects().find_first_index(|project| project.path == path) ?? crash "card_of: a card is in the list"
	{ id: PanelId.card(place), path, last, opened: Opened.label(launcher.clock, opened), found: found_at(launcher, path) }
}

search_field : Launcher -> TextField.Field
search_field = |{ query, window, theme, .. }| {
	{ width, head, .. } = Gallery.layout(window)
	title = Ui.measure_text(Ui.text_in(theme.ui.fonts.text, { str: "Projects", size: Title, color: theme.ui.text })).width
	{
		id: PanelId.launcher.search,
		text: query,
		placeholder: "Search by name or folder",
		width: match head {
			Tight => width
			# The rest of the row holds the count and the Open project button.
			Wide => (width - title - 250.0).min(460.0)
		},
	}
}

# The side card with a border and its padding, or the form in place of the cards.
path_fields : Launcher -> List(TextField.Field)
path_fields = |{ form, window, theme, .. }| match form {
	NoForm => []
	Form(text) => {
		{ width, side, .. } = Gallery.layout(window)
		card = match side {
			Beside => Gallery.side_width
			Below => width.min(520.0)
		}
		{ left, right, .. } = theme.ui.pad.card
		[{ id: PanelId.launcher.path, text, placeholder: "Paste or type a path", width: card - left - right }]
	}
}

# The tests: a person at a launcher with a disk that answers.
village : Str
village = "/home/pip/games/village"

# The first path is the newest.
saved : List(Str) -> List(Recents.Saved)
saved = |paths| paths.map_with_index(
	|path, index| Recents.none.open({ path, last: Prefab("prefab/${ProjectPath.name(path)}"), opened: 1000 - index.to_i64_wrap() }).saved,
)

numbered : U64 -> List(Str)
numbered = |count| List.from_iter((1.U64).to(count)).map(|number| "/home/pip/games/project-${number.to_str()}")

begin : List(Str) -> Launcher
begin = |paths| Launcher.init({ system: MacOS, clock: { unix_seconds: 1200, utc_offset_minutes: 0 }, saved: saved(paths), window: { width: 1440.0, height: 900.0 } })

still : Vocabulary.Input
still = { ..Input.empty, window: { width: 1440.0, height: 900.0 } }

Turn : [Keys(List(Key)), Type(Str), Paste(Str), Click(U64), Wait(F32), With(Key, Key)]

# One step for each turn, and the requests of all of them.
play : Launcher, List(Turn) -> { launcher : Launcher, requests : List(Launcher.Request) }
play = |start, turns| turns.fold(
	{ launcher: start, requests: [] },
	|{ launcher, requests }, turn| {
		over = |id| { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: [id] } }
		{ input, results, dt } = match turn {
			Keys(pressed) => { input: { ..still, pressed: pressed.map(Key.code) }, results: QueryResults.empty, dt: 0.01 }
			With(held, pressed) => { input: { ..still, held: [Key.code(held)], pressed: [Key.code(pressed)] }, results: QueryResults.empty, dt: 0.01 }
			Type(text) => { input: { ..still, text }, results: QueryResults.empty, dt: 0.01 }
			Paste(text) => { input: { ..still, pastes: [Pasted(text)] }, results: QueryResults.empty, dt: 0.01 }
			Click(id) => { input: { ..still, pointer: { ..still.pointer, pressed: [0], released: [0] } }, results: over(id), dt: 0.01 }
			Wait(seconds) => { input: still, results: QueryResults.empty, dt: seconds }
		}
		next = launcher.update({ input, results, dt })
		# The Store of a test removes each value at once.
		gone = next.requests.keep_oks(
			|request| match request {
				Remove(key) => Ok(Removed(key))
				_ => Err(NotRemoved)
			},
		)
		{ launcher: next.launcher.receive(gone).launcher, requests: requests.concat(next.requests) }
	},
)

after : Launcher, List(Turn) -> Launcher
after = |launcher, turns| play(launcher, turns).launcher

# The name of the chosen project, the page and the count of the matches.
seen : Launcher -> { chosen : Str, page : U64, count : U64 }
seen = |launcher| {
	view = launcher.shown()
	chosen = match view.chosen {
		Chosen({ path, .. }) => ProjectPath.name(path)
		NoCard => ""
	}
	{ chosen, page: view.page.index + 1, count: view.count }
}

is_focused : Launcher, U64 -> Bool
is_focused = |launcher, id| launcher.shown().widgets.focus.is_on(id)

ids = PanelId.launcher

forty : Launcher
forty = begin(numbered(40))

## The launcher starts on the newest project with the focus on the cards, and asks what is at each folder that shows.
expect {
	first = play(forty, [Wait(0.01), Wait(0.01)])
	view = first.launcher.shown()
	actual =
		\\Chosen: ${Str.inspect(seen(first.launcher))}
		\\Cards: ${Str.inspect((view.cards.len(), view.page.count, view.total))}
		\\Focus: ${Str.inspect(is_focused(first.launcher, ids.cards))}
		\\Checks: ${Str.inspect(first.requests == numbered(12).map(|path| Check(path)))}
		\\Next page: ${Str.inspect(after(first.launcher, [Keys([PageDown])]).shown().cards.first().map_ok(|card| card.path))}
	actual ==
		\\Chosen: { chosen: "project-1", count: 40, page: 1 }
		\\Cards: (12, 4, 40)
		\\Focus: True
		\\Checks: True
		\\Next page: Ok("/home/pip/games/project-13")
}

## The arrows move along the cards and across a page. Up from the first row goes to the search, and Down comes back.
expect {
	walks = [[Right], [Down, Down, Down], [Down, Right, Up], [End], [End, Home], [PageDown, PageDown], [PageDown, Left, PageUp]]
	ends = walks.map(|keys| seen(after(forty, keys.map(|key| Keys([key])))))
	up = after(forty, [Keys([Right]), Keys([Up])])
	down = after(up, [Keys([Down])])
	(ends.map(|{ chosen, page, .. }| (chosen.drop_prefix("project-"), page)), is_focused(up, ids.search), is_focused(down, ids.cards), seen(down).chosen) == ([("2", 1), ("13", 2), ("2", 1), ("40", 4), ("1", 1), ("25", 3), ("12", 1)], True, True, "project-2")
}

## Next and Previous keep the place on the page. The first and the last page do not take a click past them.
expect {
	next = after(forty, [Keys([Right]), Click(ids.next)])
	back = after(next, [Click(ids.previous)])
	pages = [next, back].map(seen)
	(pages.map(|{ chosen, page, .. }| (chosen, page)), focus_order(forty.shown()).contains(ids.previous), focus_order(after(forty, [Keys([End])]).shown()).contains(ids.next)) == ([("project-14", 2), ("project-2", 1)], False, False)
}

## Each typed character filters the cards and chooses the first match on page 1. A clear goes back to the project from before the search.
expect {
	typed = after(forty, [Keys([End]), Keys([Slash]), Type("project"), Type("-3")])
	none = after(typed, [Type("z")])
	cleared = after(typed, [Keys([Escape])])
	by_button = after(typed, [Click(ids.clear)])
	again = after(by_button, [Type("-7")])
	actual =
		\\Typed: ${Str.inspect(seen(typed))}
		\\None: ${Str.inspect(seen(none))}
		\\Cleared: ${Str.inspect(seen(cleared))}
		\\Focus: ${Str.inspect((is_focused(cleared, ids.search), is_focused(by_button, ids.search)))}
		\\Types on: ${Str.inspect(seen(again))}
	actual ==
		\\Typed: { chosen: "project-3", count: 11, page: 1 }
		\\None: { chosen: "", count: 0, page: 1 }
		\\Cleared: { chosen: "project-40", count: 40, page: 4 }
		\\Focus: (True, True)
		\\Types on: { chosen: "project-7", count: 1, page: 1 }
}

## A card that the person picked in a search stays chosen after a clear.
expect {
	searched = after(forty, [With(LeftSuper, F), Type("-3")])
	picked = after(searched, [Keys([Down]), Keys([Right])])
	(seen(picked).chosen, seen(after(picked, [Keys([Escape])]))) == ("project-30", { chosen: "project-30", count: 40, page: 3 })
}

## Page Down turns the page from the search too, and the person types on. The characters of O and / go in the text.
expect {
	turned = after(forty, [Keys([Slash]), Keys([PageDown])])
	typed = after(forty, [Keys([Slash]), Type("p"), Keys([O]), Type("ro/")])
	(seen(turned).page, is_focused(turned, ids.search), seen(after(turned, [Type("-9")])).chosen, typed.shown().query, typed.shown().form) == (2, True, "project-9", "pro/", NoForm)
}

disk : List(Launcher.Request), List((Str, Launcher.Found)) -> List(Launcher.Answer)
disk = |requests, places| requests.keep_oks(
	|request| match request {
		Check(path) => Ok(Folder({ path, found: places.find_first(|(at, _)| at == path).map_ok(|(_, found)| found) ?? Missing }))
		_ => Err(NoAnswer)
	},
)

# Plays the turns, and then gives the answers to all that they asked.
answered : Launcher, { turns : List(Turn), places : List((Str, Launcher.Found)) } -> { launcher : Launcher, requests : List(Launcher.Request) }
answered = |launcher, { turns, places }| {
	{ launcher: asked, requests } = play(launcher, turns)
	asked.receive(disk(requests, places))
}

two : Launcher
two = answered(begin([village, "/home/pip/tidepool"]), { turns: [Wait(0.01)], places: [(village, Project)] }).launcher

## Enter and a double click look at the folder again and then open the project with its last Prefab.
expect {
	opens = [[Keys([Enter])], [Click(PanelId.card(0)), Click(PanelId.card(0))], [Click(ids.open)], [Keys([Slash]), Type("vill"), Keys([Enter])]]
		.map(|turns| answered(two, { turns, places: [(village, Project)] }))
	slow = play(two, [Click(PanelId.card(0)), Wait(0.5), Click(PanelId.card(0))])
	is_opening = opens.all(|{ launcher, .. }| launcher.shown().opening == Opening(village))
	(opens.map(|{ requests, .. }| requests), is_opening, slow.requests) == (List.repeat([Open({ folder: village, last: Prefab("prefab/village") })], 4), True, [])
}

## A project whose folder went away says so and does not open. The launcher looks again each time that the person chooses its card.
expect {
	gone = answered(two, { turns: [Keys([Enter])], places: [] })
	card = |launcher| match launcher.shown().chosen {
		Chosen({ found, .. }) => found
		NoCard => Project
	}
	chosen = play(two, [Keys([Right])])
	back = answered(two, { turns: [Keys([Right])], places: [("/home/pip/tidepool", Project)] })
	(gone.requests, card(gone.launcher), gone.launcher.shown().refusal, card(chosen.launcher), chosen.requests, card(back.launcher)) == ([], Missing, NoRefusal, Missing, [Check("/home/pip/tidepool")], Project)
}

## An answer that comes after the person went on opens nothing.
expect {
	went = play(two, [Keys([Enter]), Keys([Right])])
	went.launcher.receive([Folder({ path: village, found: Project })]).requests == []
}

## After Open, a failed start gives the launcher back with the reason, and the keys wait until then.
expect {
	opening = answered(two, { turns: [Keys([Enter])], places: [(village, Project)] }).launcher
	busy = play(opening, [Keys([Right]), Keys([Delete])])
	failed = busy.launcher.receive([NotOpened("No program.")]).launcher
	(busy.requests, failed.shown().opening, failed.shown().problems, seen(failed).chosen) == ([], Idle, ["The project did not open. No program."], "village")
}

## The form opens a typed path. Each mistake has its own refusal, and the next character clears it.
expect {
	places = [(village, Project), ("/home/pip/new", Project), ("/home/pip/empty", NoAssets), ("${village}/assets", NoAssets), ("/home/pip/locked", Unreadable("Access denied."))]
	submit = |text| answered(two, { turns: [Keys([O]), Type(text), Keys([Enter])], places })
	refusal = |text| submit(text).launcher.shown().refusal
	refusals = ["", "~/games", "games", "/home/pip/none", "/home/pip/empty", "/home/pip/locked"].map(refusal)
	inside = submit("${village}/assets").launcher
	holder = answered(inside, { turns: [Click(ids.holder)], places })
	(
		submit(" '/home/pip/new/' ").requests,
		submit(village).requests,
		refusals,
		holder.requests,
		after(submit("games").launcher, [Type("x")]).shown().refusal,
	) == (
		[Open({ folder: "/home/pip/new", last: NoPrefab })],
		[Open({ folder: village, last: Prefab("prefab/village") })],
		[NoPath, NoHome, NotFull, At("/home/pip/none", Missing), At("/home/pip/empty", NoAssets), At("/home/pip/locked", Unreadable("Access denied."))],
		[Open({ folder: village, last: Prefab("prefab/village") })],
		NoRefusal,
	)
}

## The form keeps its text when the person asks for it again. Escape, Back and a click on a card close it.
expect {
	typed = after(two, [Click(ids.open_form), Type("/ho")])
	text = |launcher| match launcher.shown().form {
		Form(field) => field.text
		NoForm => "closed"
	}
	[after(typed, [Click(ids.open_form)]), after(typed, [Keys([Escape])]), after(typed, [Click(ids.back)]), after(typed, [Click(PanelId.card(1))])].map(text) == ["/ho", "closed", "closed", "closed"]
}

## A paste outside a field goes to the search. A path that no project has offers to open the folder.
expect {
	pasted = after(two, [Paste("'/home/pip/new/'\n")])
	opened = answered(pasted, { turns: [Keys([Enter])], places: [("/home/pip/new", Project)] })
	refused = answered(pasted, { turns: [Click(ids.open_query)], places: [] })
	known = after(two, [Paste("${village}/")])
	(pasted.shown().query, seen(pasted).count, opened.requests, refused.launcher.shown().refusal, seen(known).chosen) == ("'/home/pip/new/'", 0, [Open({ folder: "/home/pip/new", last: NoPrefab })], At("/home/pip/new", Missing), "village")
}

## A whole path chooses its own project before a longer one.
expect {
	launcher = begin(["${village}-2", village])
	seen(after(launcher, [Paste(village)])) == { chosen: "village", page: 1, count: 2 }
}

## Remove takes the chosen project out of the Store and the list, and chooses the next one in the same place.
expect {
	three = begin(["/a/one", "/a/two", "/b/three"])
	middle = play(three, [Keys([Right]), Keys([Delete])])
	last = play(three, [Keys([End]), Click(ids.remove)])
	found = play(three, [Keys([Slash]), Type("/a/"), Keys([Down]), Keys([Backspace])])
	removes = middle.requests.drop_if(
		|request| match request {
			Check(_) => True
			_ => False
		},
	)
	(seen(middle.launcher).chosen, removes, seen(last.launcher).chosen, seen(found.launcher), seen(after(found.launcher, [Keys([Escape])])).chosen) == ("three", three.recents.keys("/a/two").map(|key| Remove(key)), "two", { chosen: "two", page: 1, count: 1 }, "two")
}

## A search whose last match goes leaves a way to clear it, and the clear shows the other projects.
expect {
	empty = after(begin(["/a/one", "/a/two"]), [Keys([Slash]), Type("one"), Keys([Down]), Keys([Delete])])
	(seen(empty), is_focused(empty, ids.clear_query), seen(after(empty, [Keys([Enter])]))) == ({ chosen: "", page: 1, count: 0 }, True, { chosen: "two", page: 1, count: 1 })
}

## With no projects, the first run offers the form and has no search.
expect {
	first = begin([])
	typed = after(first, [Keys([Slash]), With(LeftControl, F), Paste("/home/pip/new")])
	form = after(first, [Keys([Enter])])
	left = after(begin([village]), [Keys([Delete])])
	(is_focused(first, ids.open_form), typed.shown().query, typed.shown().form != NoForm, form.shown().form != NoForm, is_focused(form, ids.path), left.shown().total, is_focused(left, ids.open_form)) == (True, "", True, True, True, 0, True)
}

## Tab goes through the bar, the search, the cards and the side card. A Tab on the search lets the person write.
expect {
	order = focus_order(two.shown())
	tabbed = after(two, [With(LeftShift, Tab), With(LeftShift, Tab)])
	narrow = Launcher.init({ system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: saved([village]), window: { width: 800.0, height: 900.0 } })
	form = focus_order({ ..narrow.shown(), form: Form({ id: ids.path, text: "", placeholder: "", width: 100.0 }) })
	(order, seen(after(tabbed, [Type("tide")])).chosen, form) == ([PanelId.menus.view, ids.search, ids.open_form, ids.cards, ids.open, ids.remove], "tidepool", [PanelId.menus.view, ids.path, ids.submit, ids.back])
}

## The View menu changes the UI theme and saves it. An unknown saved theme is dark, and stays saved.
expect {
	switched = play(two, [Click(PanelId.menus.view), Click(PanelId.theme)])
	back = play(switched.launcher, [Click(PanelId.menus.view), Click(PanelId.theme)])
	loaded = ["light", "dark", "", "solarized"].map(|theme| Launcher.init({ system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: [{ key: "theme", value: theme }], window: { width: 1440.0, height: 900.0 } }).shown().theme == Editor.light)
	(switched.launcher.shown().theme == Editor.light, switched.requests, back.requests, loaded) == (True, [Save({ key: "theme", value: "light" })], [Save({ key: "theme", value: "dark" })], [True, False, False, False])
}

## An open menu takes the arrows and Enter from the cards.
expect {
	menu = after(two, [Click(PanelId.menus.view)])
	item = play(menu, [Keys([Down]), Keys([Enter])])
	(item.requests, item.launcher.shown().opening, seen(item.launcher).chosen) == ([Save({ key: "theme", value: "light" })], Idle, "village")
}

## The bar says how many saved projects a newer Editor wrote or do not read. The other ones show.
expect {
	holding = |values| Launcher.init({ system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: saved([village]).concat(values.map(|value| { key: "project-${value}", value })), window: { width: 1440.0, height: 900.0 } }).shown()
	newer = holding(["rocco-project 2\nx"])
	broken = holding(["x", "y"])
	(newer.total, newer.problems, broken.total, broken.problems) == (
		1,
		["A newer Editor saved one of your projects. This one leaves it as it is."],
		1,
		["2 saved projects do not read. The Editor leaves them as they are."],
	)
}

## A failed remove keeps the card and says why. A failed write stops the project that waits for its folder.
expect {
	delete = two.update({ input: { ..still, pressed: [Key.code(Delete)] }, results: QueryResults.empty, dt: 0.01 })
	failed = delete.launcher.receive([NotSaved("Disk full.")]).launcher
	entered = play(two, [Keys([Enter])]).launcher
	stopped = entered.receive([NotSaved("Disk full."), Folder({ path: village, found: Project })])
	(seen(failed), failed.shown().problems, stopped.requests, stopped.launcher.shown().problems) == ({ chosen: "village", page: 1, count: 2 }, ["Not saved. Disk full."], [], ["Not saved. Disk full."])
}

## A resize keeps the chosen project on the page that shows.
expect {
	chosen = after(forty, [Keys([End])])
	small = chosen.update({ input: { ..still, window: { width: 420.0, height: 800.0 } }, results: QueryResults.empty, dt: 0.01 }).launcher
	(seen(small).chosen, small.shown().page, small.shown().cards.len()) == ("project-40", { index: 6, count: 7 }, 4)
}

## A copy in a field goes to the clipboard.
expect play(two, [Keys([Slash]), Type("vill"), With(LeftSuper, A), With(LeftSuper, C)]).requests == [Copy("vill")]
