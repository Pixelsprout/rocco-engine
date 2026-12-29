import Bar
import Gallery
import LauncherForm
import NewProject
import Opened
import PanelId
import ProjectList
import ProjectPath
import Recents
import StoredTheme
import editor.Editor
import pf.Key
import pf.Input
import pf.QueryResults
import pf.Vocabulary
import ui.Button
import ui.DoubleClick
import ui.Focus
import ui.GridKeys
import ui.KeyRepeat
import ui.MenuBar
import ui.Shortcut
import ui.TextField
import ui.Ui
import ui.Widget

## The first screen of the Editor with no start arguments: the projects that the
## person opened before, a search over them, a form for the path of another one
## and a form for a new one. It touches no disk. `update` and `receive` give Requests, and the app
## gives the Answers to `receive`.
Launcher :: {
	system : Widget.System,
	clock : Opened.Clock,
	theme : Editor.Theme,
	list : ProjectList,
	folders : List({ path : ProjectPath, state : [Asked, Found(Found)] }),
	window : Gallery.Window,
	form : LauncherForm,
	# The folder that the Editor started in.
	folder : [NoFolder, Folder(ProjectPath)],
	refusal : Refusal,
	opening : [Idle, Asking({ path : ProjectPath, from : Asker }), Making(NewProject.Order), Opening(ProjectPath)],
	# The folder dialog of the system stays open when the person goes on.
	dialog : [NoDialog, Choosing(LauncherForm.Target)],
	failure : [NoFailure, NotSaved(Str), NotOpened(Str)],
	widgets : Widgets,
	clicks : DoubleClick,
	requests : List(Request),
}.{

	## What is at a path. A `Project` is a folder with an `assets` folder in it.
	## The Str of `Unreadable` says why the system did not let the Editor look.
	Found : [Project, NoAssets, Missing, Unreadable(Str)]

	## - `Check`: look at the folder at a whole path and answer with `Folder`.
	## - `Open`: start the Editor again with this project.
	## - `Make`: make a new project and answer with `Made` or `NotMade`.
	## - `Choose`: open the folder dialog of the system and answer with `Chosen`
	##   or `NotChosen`. There is one at a time.
	## - `Save`: keep a value in the Store.
	## - `Remove`: remove the value of a key from the Store.
	## - `Copy`: put a text on the clipboard.
	Request : [Check(ProjectPath), Open({ folder : ProjectPath, last : [NoPrefab, Prefab(Str)] }), Make(NewProject.Order), Choose({ title : Str, start : [NoFolder, Folder(ProjectPath)] }), Save(Recents.Saved), Remove(Str), Copy(Str)]

	## `path` is the one of the `Check`, and `real` is the real path of its
	## folder, or `path` again when there is none. `folder` is the one of the
	## `Make`. The Str of `Removed` is the key. The Str of the others says why.
	Answer : [Folder({ path : ProjectPath, real : ProjectPath, found : Found }), Made(ProjectPath), NotMade({ folder : ProjectPath, failure : NewProject.Failure }), Chosen(ProjectPath), NotChosen([Cancelled, Failed(Str)]), Removed(Str), NotSaved(Str), NotOpened(Str)]

	Widgets : { buttons : Button, focus : Focus, menu : MenuBar, search : TextField, path : TextField, repeat : KeyRepeat, shortcut : Shortcut }

	Asker : [Cards, Query, PathForm]

	## Why a path does not open, or why a form makes no project or got no folder
	## from the dialog. `Wrong` has the path of the project that is there already.
	Refusal : [NoRefusal, NoPath, NoHome, NotFull, At(ProjectPath, Found), Wrong({ says : Str, taken : [NoFolder, Files(ProjectPath), Project(ProjectPath)] })]

	Card : { id : U64, path : ProjectPath, last : [NoPrefab, Prefab(Str)], opened : { short : Str, long : Str }, found : Found }

	## All that shows. `cards` are the ones of the page, which holds the chosen
	## one. `total` counts the projects and `count` the ones that match.
	View : {
		theme : Editor.Theme,
		system : Widget.System,
		layout : Gallery.Layout,
		menus : List(MenuBar.Menu),
		widgets : Widgets,
		problems : List(Str),
		opening : [Idle, Asking, Making, Opening(ProjectPath)],
		is_choosing : Bool,
		query : Str,
		search : TextField.Field,
		total : U64,
		count : U64,
		cards : List(Card),
		page : { index : U64, count : U64 },
		chosen : [NoCard, Chosen(Card)],
		form : LauncherForm.Shown,
		refusal : Refusal,
	}

	## `saved` holds the values of the Store, and `folder` is the one that the
	## Editor started in.
	init : { folder : [NoFolder, Folder(ProjectPath)], system : Widget.System, clock : Opened.Clock, saved : List(Recents.Saved), window : Gallery.Window } -> Launcher
	init = |{ folder, system, clock, saved, window }| {
		launcher = {
			system,
			clock,
			theme: StoredTheme.read(saved),
			list: ProjectList.new({ recents: Recents.read(saved), system }),
			folders: [],
			window,
			form: NoForm,
			folder,
			refusal: NoRefusal,
			opening: Idle,
			dialog: NoDialog,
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
			clicks: DoubleClick.idle,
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
		{ system, theme, list, widgets, .. } = launcher
		layout = Gallery.layout(launcher.window)
		found = list.matches()
		page = Gallery.page({ index: list.index(), count: found.len() }, layout)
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
				Making(_) => Making
				Opening(path) => Opening(path)
			},
			is_choosing: launcher.dialog != NoDialog,
			query: list.query(),
			search: search_field(launcher),
			total: list.projects().len(),
			count: found.len(),
			cards,
			page,
			chosen: match list.chosen() {
				Ok(project) => Chosen(card_of(launcher, project))
				Err(NoProject) => NoCard
			},
			form: launcher.form.shown({ width: form_width(launcher), system }),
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
	Go(GridKeys.Way),
	Pick(ProjectPath),
	OpenChosen,
	OpenQuery,
	OpenForm(Str),
	OpenNew,
	Use([Released, Local]),
	ChooseFolder(LauncherForm.Target),
	CloseForm,
	Submit,
	OpenFolder(ProjectPath),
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
			searched = { ..calm, list: calm.list.search(query) }
			on(end_edits(searched), PanelId.launcher.search)
		}
		FocusSearch => on(calm, PanelId.launcher.search)
		ClearSearch => {
			cleared = { ..calm, list: calm.list.search("") }
			if (launcher.widgets.focus.is_on(PanelId.launcher.search)) on(end_edits(cleared), PanelId.launcher.search) else on(cleared, PanelId.launcher.cards)
		}
		FocusCards => on(calm, PanelId.launcher.cards)
		Go(way) => {
			found = calm.list.matches()
			match Gallery.move({ index: calm.list.index(), count: found.len() }, { layout: Gallery.layout(calm.window), way }) {
				Search => on(calm, PanelId.launcher.search)
				To(next) => match found.get(next) {
					Ok(project) => on(pick(calm, project.path), PanelId.launcher.cards)
					Err(_) => calm
				}
			}
		}
		Pick(path) => on(pick({ ..calm, form: NoForm }, path), PanelId.launcher.cards)
		OpenChosen => match calm.list.chosen() {
			Ok({ path, .. }) => ask(calm, { path, from: Cards })
			Err(NoProject) => calm
		}
		OpenQuery => open_text(calm, { text: calm.list.query(), from: Query })
		OpenForm(text) => {
			form = calm.form.for_path(text)
			on(end_edits({ ..calm, form }), if (form == Form("")) PanelId.launcher.choose else PanelId.launcher.path)
		}
		OpenNew => on(end_edits({ ..calm, form: calm.form.for_new({ folder: calm.folder, newest: calm.list.newest() }) }), PanelId.launcher.name)
		Use(engine) => { ..calm, form: calm.form.with_engine(engine) }
		ChooseFolder(target) => match (launcher.dialog, launcher.form.text_at(target)) {
			# The refusal stays, because a cancel changes nothing in the form.
			(NoDialog, Ok(text)) => {
				start = match ProjectPath.read(text, launcher.system) {
					Ok(path) => Folder(path)
					Err(_) => NewProject.first_parent({ folder: launcher.folder, newest: launcher.list.newest() })
				}
				send({ ..launcher, opening: Idle, failure: NoFailure, dialog: Choosing(target) }, Choose({ title: dialog_title(target), start }))
			}
			_ => launcher
		}
		CloseForm => {
			home = match calm.form {
				Form(_) if calm.list.projects().is_empty() => PanelId.launcher.open_form
				_ => PanelId.launcher.cards
			}
			on({ ..calm, form: NoForm }, home)
		}
		Submit => match calm.form {
			Form(text) => open_text(calm, { text, from: PathForm })
			New(form) => match NewProject.order(form, calm.system) {
				Ok(order) => send({ ..calm, opening: Making(order) }, Make(order))
				Err(wrong) => refuse(calm, { wrong, taken: NoFolder })
			}
			NoForm => calm
		}
		OpenFolder(path) => ask(
			calm,
			{
				path,
				from: match calm.form {
					NoForm => Query
					_ => PathForm
				},
			},
		)
		Remove => calm.list.chosen_keys().fold(calm, |all, key| send(all, Remove(key)))
		SwitchTheme => {
			theme = Bar.other_theme(calm.theme)
			send({ ..calm, theme }, Save(StoredTheme.write(theme)))
		}
	}
}

dialog_title : LauncherForm.Target -> Str
dialog_title = |target| match target {
	Project => "Choose a project"
	Parent => "Choose the parent folder"
	Copy => "Choose a copy of the engine"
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

pick : Launcher, ProjectPath -> Launcher
pick = |launcher, path| {
	picked = { ..launcher, list: launcher.list.choose(path) }
	# The person can put a missing folder back while the launcher shows.
	match found_at(launcher, path) {
		Project => picked
		_ => send(picked, Check(path))
	}
}

found_at : Launcher, ProjectPath -> Launcher.Found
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

ask : Launcher, { path : ProjectPath, from : Launcher.Asker } -> Launcher
ask = |launcher, asked| send({ ..launcher, opening: Asking(asked) }, Check(asked.path))

# The edit of the field at fault selects its whole text.
refuse : Launcher, { wrong : NewProject.Wrong, taken : [NoFolder, Files(ProjectPath), Project(ProjectPath)] } -> Launcher
refuse = |launcher, { wrong: { at, says }, taken }| {
	on(end_edits({ ..launcher, opening: Idle, refusal: Wrong({ says, taken }) }), LauncherForm.field_id(at))
}

# The person can leave the form or start to make the project while the dialog is
# open. The choice then changes nothing.
end_dialog : Launcher, [Chosen(ProjectPath), NotChosen([Cancelled, Failed(Str)])] -> Launcher
end_dialog = |launcher, choice| {
	closed = { ..launcher, dialog: NoDialog }
	is_busy = match launcher.opening {
		Making(_) | Opening(_) => True
		_ => False
	}
	match (launcher.dialog, choice) {
		(Choosing(target), Chosen(path)) if !is_busy => match launcher.form.with_text({ target, text: path.to_str() }) {
			Ok(form) => {
				filled = end_edits({ ..closed, form, refusal: NoRefusal, opening: Idle })
				if (target == Project) ask(filled, { path, from: PathForm }) else filled
			}
			Err(Gone) => closed
		}
		(Choosing(target), NotChosen(Failed(says))) if !is_busy and launcher.form.text_at(target).is_ok() => {
			on(end_edits({ ..closed, opening: Idle, refusal: Wrong({ says, taken: NoFolder }) }), LauncherForm.target_id(target))
		}
		_ => closed
	}
}

take : Launcher, Launcher.Answer -> Launcher
take = |launcher, answer| match answer {
	NotSaved(reason) => {
		opening = match launcher.opening {
			Asking(_) => Idle
			_ => launcher.opening
		}
		{ ..launcher, opening, failure: NotSaved(reason) }
	}
	# The card stays until the Store removed its key, so a failure loses nothing.
	Removed(key) => { ..launcher, list: launcher.list.without(key) }
	Chosen(path) => end_dialog(launcher, Chosen(path))
	NotChosen(why) => end_dialog(launcher, NotChosen(why))
	NotOpened(reason) => { ..launcher, opening: Idle, failure: NotOpened(reason) }
	Made(folder) => match launcher.opening {
		Making(order) if order.folder == folder => send({ ..launcher, opening: Opening(folder) }, Open({ folder, last: Prefab(first_prefab) }))
		_ => launcher
	}
	NotMade({ folder, failure }) => match launcher.opening {
		Making(order) if order.folder == folder => {
			wrong = NewProject.wrong(order, failure)
			# The answer says if the folder is a project that can open.
			if (failure == NotEmpty) send(refuse(launcher, { wrong, taken: Files(folder) }), Check(folder)) else refuse(launcher, { wrong, taken: NoFolder })
		}
		_ => launcher
	}
	Folder({ path, real, found }) => {
		known = looked(launcher, { path, real, found })
		match launcher.opening {
			Asking(asked) if asked.path == path => {
				idle = { ..known, opening: Idle }
				match (found, asked.from) {
					(Project, _) => send({ ..known, opening: Opening(real) }, Open({ folder: real, last: known.list.last_of(real) }))
					# The card and the side card show what is wrong with a project.
					(_, Cards) => idle
					_ => { ..idle, refusal: At(path, found) }
				}
			}
			_ => match launcher.refusal {
				Wrong({ says, taken: Files(taken) }) if taken == path and found == Project => { ..known, refusal: Wrong({ says, taken: Project(path) }) }
				_ => known
			}
		}
	}
}

# Two cards with one real path become one.
looked : Launcher, { path : ProjectPath, real : ProjectPath, found : Launcher.Found } -> Launcher
looked = |launcher, { path, real, found }| {
	{ list, gone } = launcher.list.at_real({ path, real })
	folders = launcher.folders.drop_if(|folder| folder.path == path or folder.path == real).append({ path: real, state: Found(found) })
	gone.fold(
		{ ..launcher, list, folders },
		|all, key| send(all, Remove(key)),
	)
}

# The Prefab that the Template starts with.
first_prefab : Str
first_prefab = "prefab/start"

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
	repeated = repeat.update({ input, keys: GridKeys.codes, dt })
	commanded = shortcut.update({ input, keys: [Key.code(F)], command: CmdOrCtrl })
	{ pressed, clicks } = presses(pointer.events, { view, clicks: launcher.clicks.wait(dt) })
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
		clicks,
		widgets: { ..launcher.widgets, buttons: pointer.buttons, focus: opened.focus, menu: opened.bar, repeat: repeated.repeat, shortcut: commanded.shortcut },
	}
	acted = List.join([pressed, pushed, typed]).fold(routed, act)
	written = write({ launcher: acted, events: pointer.events }, { input, results, dt })
	# Enter comes last, because the same step can hold the last typed character.
	is_entered = !menu.is_open() and [Enter, KpEnter].any(|key| input.pressed.contains(Key.code(key)))
	if (is_entered) enter(written, focus) else written
}

# A second click on one card opens it. The first one has chosen it.
presses : List(Widget.Event), { view : Launcher.View, clicks : DoubleClick } -> { pressed : List(Action), clicks : DoubleClick }
presses = |events, { view, clicks: waiting }| events.fold(
	{ pressed: [], clicks: waiting },
	|{ pressed, clicks }, event| match event {
		Clicked(id) => match view.cards.find_first(|card| card.id == id) {
			Ok({ path, .. }) => {
				next = clicks.click(path.to_str())
				{ pressed: pressed.concat(if (next.is_second) [Pick(path), OpenChosen] else [Pick(path)]), clicks: next.clicks }
			}
			Err(_) => { pressed: pressed.concat(button_actions(event, view)), clicks }
		}
		Pressed(_) => { pressed, clicks }
	},
)

button_actions : Widget.Event, Launcher.View -> List(Action)
button_actions = |event, view| {
	ids = PanelId.launcher
	bindings = [
		(ids.clear, Search("")),
		(ids.clear_query, Search("")),
		(ids.open_form, OpenForm("")),
		(ids.new_form, OpenNew),
		(ids.released, Use(Released)),
		(ids.local, Use(Local)),
		(ids.choose, ChooseFolder(Project)),
		(ids.choose_parent, ChooseFolder(Parent)),
		(ids.choose_copy, ChooseFolder(Copy)),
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
		At(path, NoAssets) => [(ids.holder, OpenFolder(path.parent()))]
		Wrong({ taken: Project(path), .. }) => [(ids.holder, OpenFolder(path))]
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
	is_writing = is_on(PanelId.launcher.search) or LauncherForm.field_ids.any(is_on)
	ways = GridKeys.ways(fired)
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
		if (is_on(PanelId.launcher.search)) ways.join_map(
			|way| match way {
				Down if view.count > 0 => [FocusCards]
				PageBack | PageForward => [Go(way), FocusSearch]
				_ => []
			},
		) else []
	} else if !pasted.is_empty() {
		text = Str.join_with(pasted, " ")
		match view.form {
			New(_) => []
			Form(_) => [OpenForm(text)]
			NoForm => if (view.total == 0) [OpenForm(text)] else [Search(text)]
		}
	} else if is_modified {
		[]
	} else if is_pressed(Slash) and view.total > 0 {
		[FocusSearch]
	} else if is_pressed(O) {
		[OpenForm("")]
	} else if is_pressed(N) {
		[OpenNew]
	} else if is_on(PanelId.launcher.cards) {
		if (is_pressed(Delete) or is_pressed(Backspace)) [Remove] else ways.map(|way| Go(way))
	} else {
		ways.keep_if(|way| way == PageBack or way == PageForward).map(|way| Go(way))
	}
}

# Enter on a button is a click, which Focus gives.
enter : Launcher, Focus -> Launcher
enter = |launcher, focus| {
	is_on = |id| focus.is_on(id)
	if LauncherForm.field_ids.any(is_on) {
		act(launcher, Submit)
	} else if is_on(PanelId.launcher.search) and launcher.list.matches().is_empty() {
		if (ProjectPath.is_like(launcher.list.query())) act(launcher, OpenQuery) else launcher
	} else if is_on(PanelId.launcher.search) or is_on(PanelId.launcher.cards) {
		act(launcher, OpenChosen)
	} else {
		launcher
	}
}

# The search and the fields of a form. A field with the focus always has its edit open, so the keys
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
	searches = if (launcher.list.projects().is_empty()) [] else [search_field(launcher)]
	search = change(widgets.search, { focus: widgets.focus, id: PanelId.launcher.search, fields: searches, theme: Launcher.search_theme(ui) })
	fields = launcher.form.fields(form_width(launcher))
	id = fields.find_first(|field| widgets.focus.is_on(field.id)).map_ok(|field| field.id) ?? PanelId.launcher.path
	path = change(widgets.path, { focus: search.focus, id, fields, theme: ui })
	next = { ..launcher, widgets: { ..widgets, search: search.text, path: path.text, focus: path.focus } }
	copied = search.copies.concat(path.copies).fold(next, |all, text| send(all, Copy(text)))
	query = searches.first().map_ok(|field| search.text.current(field)) ?? launcher.list.query()
	searched = if (query == launcher.list.query()) copied else { ..copied, list: copied.list.search(query), refusal: NoRefusal, opening: Idle }
	# A Tab ends the edit in the step of the last character.
	text_of = |{ id: field_id, old }| match (path.applied, fields.find_first(|field| field.id == field_id)) {
		(_, Err(_)) => old
		(Applied({ id: ended, text }), _) if ended == field_id => text
		(_, Ok(field)) => path.text.current(field)
	}
	form = searched.form.written(text_of)
	if (form == searched.form) searched else { ..searched, form, refusal: NoRefusal, opening: Idle }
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
		homes = [PanelId.launcher.cards, PanelId.launcher.open_query, PanelId.launcher.clear_query, PanelId.launcher.new_form, PanelId.launcher.name]
		on(launcher, homes.find_first(|id| order.contains(id)) ?? PanelId.launcher.path)
	}
}

focus_order : Launcher.View -> List(U64)
focus_order = |view| {
	ids = PanelId.launcher
	when = |is_shown, id| if (is_shown) [id] else []
	is_below = view.layout.side == Below
	holder = match view.refusal {
		At(path, NoAssets) => when(path.name() == "assets", ids.holder)
		Wrong({ taken: Project(_), .. }) => [ids.holder]
		_ => []
	}
	form = match view.form {
		NoForm => []
		Form(_) => List.join([[ids.choose, ids.path], holder, [ids.submit, ids.back]])
		New({ engine, .. }) => List.join([[ids.name, ids.parent, ids.choose_parent, ids.released, ids.local], if (engine == Released) [] else [ids.copy, ids.choose_copy], holder, [ids.submit, ids.back]])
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
		[ids.new_form, ids.open_form]
	} else {
		List.join([
			[ids.search],
			when(view.query != "", ids.clear),
			[ids.new_form, ids.open_form],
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
problems_of = |{ list, failure, .. }| List.join([
	match failure {
		NoFailure => []
		NotSaved(reason) => ["Not saved. ${reason}"]
		NotOpened(reason) => ["The project did not open. ${reason}"]
	},
	counted(
		list.problems().newer,
		{ one: "A newer Editor saved one of your projects. This one leaves it as it is.", more: |count| "A newer Editor saved ${count} of your projects. This one leaves them as they are." },
	),
	counted(
		list.problems().unread,
		{ one: "One saved project does not read. The Editor leaves it as it is.", more: |count| "${count} saved projects do not read. The Editor leaves them as they are." },
	),
])

counted : U64, { one : Str, more : Str -> Str } -> List(Str)
counted = |count, { one, more }| if (count == 0) [] else if (count == 1) [one] else [more(count.to_str())]

card_of : Launcher, Recents.Project -> Launcher.Card
card_of = |launcher, { path, last, opened }| {
	place = launcher.list.projects().find_first_index(|project| project.path == path) ?? crash "card_of: a card is in the list"
	{ id: PanelId.card(place), path, last, opened: Opened.label(launcher.clock, opened), found: found_at(launcher, path) }
}

search_field : Launcher -> TextField.Field
search_field = |{ list, window, theme, .. }| {
	{ width, head, .. } = Gallery.layout(window)
	title = Ui.measure_text(Ui.text_in(theme.ui.fonts.text, { str: "Projects", size: Title, color: theme.ui.text })).width
	{
		id: PanelId.launcher.search,
		text: list.query(),
		placeholder: "Search by name or folder",
		width: match head {
			Tight => width
			# The rest of the row holds the count and the two buttons.
			Wide => (width - title - 365.0).min(460.0)
		},
	}
}

# As wide as the side card without its padding, or as the form in place of the
# cards.
form_width : Launcher -> F32
form_width = |{ window, theme, .. }| {
	{ width, side, .. } = Gallery.layout(window)
	card = match side {
		Beside => Gallery.side_width
		Below => width.min(520.0)
	}
	{ left, right, .. } = theme.ui.pad.card
	card - left - right
}

# The tests: a person at a launcher with a disk that answers.
village : ProjectPath
village = "/home/pip/games/village"

# The first path is the newest.
saved : List(ProjectPath) -> List(Recents.Saved)
saved = |paths| paths.map_with_index(
	|path, index| Recents.new_value({ path, last: Prefab("prefab/${path.name()}"), opened: 1000 - index.to_i64_wrap() }),
)

numbered : U64 -> List(ProjectPath)
numbered = |count| List.from_iter((1.U64).to(count)).map(|number| ProjectPath.trusted("/home/pip/games/project-${number.to_str()}"))

begin : List(ProjectPath) -> Launcher
begin = |paths| Launcher.init({ folder: NoFolder, system: MacOS, clock: { unix_seconds: 1200, utc_offset_minutes: 0 }, saved: saved(paths), window: { width: 1440.0, height: 900.0 } })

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
		Chosen({ path, .. }) => path.name()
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
		\\Next page: ${Str.inspect(after(first.launcher, [Keys([PageDown])]).shown().cards.first().map_ok(|card| card.path.to_str()))}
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

disk : List(Launcher.Request), List((ProjectPath, Launcher.Found)) -> List(Launcher.Answer)
disk = |requests, places| requests.keep_oks(
	|request| match request {
		Check(path) => Ok(Folder({ path, real: path, found: places.find_first(|(at, _)| at == path).map_ok(|(_, found)| found) ?? Missing }))
		_ => Err(NoAnswer)
	},
)

# Plays the turns, and then gives the answers to all that they asked.
answered : Launcher, { turns : List(Turn), places : List((ProjectPath, Launcher.Found)) } -> { launcher : Launcher, requests : List(Launcher.Request) }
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
	went.launcher.receive([Folder({ path: village, real: village, found: Project })]).requests == []
}

## Two cards whose folder is one folder become one card with the real path, and the older value leaves the Store. A link that the person types opens the project too, with its last Prefab.
expect {
	link = ProjectPath.trusted("/home/pip/link")
	start = begin([link, "/a/reef", village])
	is_link = Folder({ path: link, real: village, found: Project })
	merged = play(start, [Wait(0.01)]).launcher.receive([is_link])
	typed = play(two, [Keys([O]), Click(ids.path), Type(link.to_str()), Keys([Enter])]).launcher.receive([is_link])
	actual =
		\\Before: ${Str.inspect(start.shown().cards.map(|card| card.path.to_str()))}
		\\After: ${Str.inspect(merged.launcher.shown().cards.map(|card| card.path.to_str()))}
		\\Chosen: ${Str.inspect(seen(merged.launcher).chosen)}
		\\Removes: ${Str.inspect(merged.requests == Recents.read(saved([link, "/a/reef", village])).keys(village).map(|key| Remove(key)))}
		\\Opens: ${Str.inspect(typed.requests == [Open({ folder: village, last: Prefab("prefab/village") })])}
	actual ==
		\\Before: ["/home/pip/link", "/a/reef", "/home/pip/games/village"]
		\\After: ["/home/pip/games/village", "/a/reef"]
		\\Chosen: "village"
		\\Removes: True
		\\Opens: True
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
	assets = village.inside({ name: "assets", system: MacOS })
	places = [(village, Project), ("/home/pip/new", Project), ("/home/pip/empty", NoAssets), (assets, NoAssets), ("/home/pip/locked", Unreadable("Access denied."))]
	submit = |text| answered(two, { turns: [Keys([O]), Click(ids.path), Type(text), Keys([Enter])], places })
	refusal = |text| submit(text).launcher.shown().refusal
	refusals = ["", "~/games", "games", "/home/pip/none", "/home/pip/empty", "/home/pip/locked"].map(refusal)
	inside = submit(assets.to_str()).launcher
	holder = answered(inside, { turns: [Click(ids.holder)], places })
	(
		submit(" '/home/pip/new/' ").requests,
		submit(village.to_str()).requests,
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
	typed = after(two, [Click(ids.open_form), Click(ids.path), Type("/ho")])
	text = |launcher| match launcher.shown().form {
		Form(field) => field.text
		_ => "closed"
	}
	[after(typed, [Click(ids.open_form)]), after(typed, [Keys([Escape])]), after(typed, [Click(ids.back)]), after(typed, [Click(PanelId.card(1))])].map(text) == ["/ho", "closed", "closed", "closed"]
}

## A paste outside a field goes to the search. A path that no project has offers to open the folder.
expect {
	pasted = after(two, [Paste("'/home/pip/new/'\n")])
	opened = answered(pasted, { turns: [Keys([Enter])], places: [("/home/pip/new", Project)] })
	refused = answered(pasted, { turns: [Click(ids.open_query)], places: [] })
	known = after(two, [Paste("${village.to_str()}/")])
	(pasted.shown().query, seen(pasted).count, opened.requests, refused.launcher.shown().refusal, seen(known).chosen) == ("'/home/pip/new/'", 0, [Open({ folder: "/home/pip/new", last: NoPrefab })], At("/home/pip/new", Missing), "village")
}

## A whole path chooses its own project before a longer one.
expect {
	launcher = begin([ProjectPath.trusted("${village.to_str()}-2"), village])
	seen(after(launcher, [Paste(village.to_str())])) == { chosen: "village", page: 1, count: 2 }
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
	(seen(middle.launcher).chosen, removes, seen(last.launcher).chosen, seen(found.launcher), seen(after(found.launcher, [Keys([Escape])])).chosen) == ("three", Recents.read(saved(["/a/one", "/a/two", "/b/three"])).keys("/a/two").map(|key| Remove(key)), "two", { chosen: "two", page: 1, count: 1 }, "two")
}

## A search whose last match goes leaves a way to clear it, and the clear shows the other projects.
expect {
	empty = after(begin(["/a/one", "/a/two"]), [Keys([Slash]), Type("one"), Keys([Down]), Keys([Delete])])
	(seen(empty), is_focused(empty, ids.clear_query), seen(after(empty, [Keys([Enter])]))) == ({ chosen: "", page: 1, count: 0 }, True, { chosen: "two", page: 1, count: 1 })
}

## With no projects, the first run offers the two forms and has no search.
expect {
	first = begin([])
	typed = after(first, [Keys([Slash]), With(LeftControl, F), Paste("/home/pip/new")])
	form = after(first, [Keys([Tab]), Keys([Enter])])
	pasted = after(form, [Paste("/home/pip/new")])
	left = after(begin([village]), [Keys([Delete])])
	(is_focused(first, ids.new_form), typed.shown().query, typed.shown().form != NoForm, form.shown().form != NoForm, is_focused(form, ids.choose), is_focused(pasted, ids.path), left.shown().total, is_focused(left, ids.new_form)) == (True, "", True, True, True, True, 0, True)
}

## With no projects, a form that closes gives the focus back to its button.
expect {
	left = |keys| after(begin([]), List.join([keys, [Keys([Enter]), Keys([Escape])]]))
	(is_focused(left([]), ids.new_form), is_focused(left([Keys([Tab])]), ids.open_form)) == (True, True)
}

## Tab goes through the bar, the search, the cards and the side card. A Tab on the search lets the person write.
expect {
	order = focus_order(two.shown())
	tabbed = after(two, List.repeat(With(LeftShift, Tab), 3))
	narrow = Launcher.init({ folder: NoFolder, system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: saved([village]), window: { width: 800.0, height: 900.0 } })
	form = focus_order({ ..narrow.shown(), form: Form({ id: ids.path, text: "", placeholder: "", width: 100.0 }) })
	(order, seen(after(tabbed, [Type("tide")])).chosen, form) == ([PanelId.menus.view, ids.search, ids.new_form, ids.open_form, ids.cards, ids.open, ids.remove], "tidepool", [PanelId.menus.view, ids.choose, ids.path, ids.submit, ids.back])
}

## The View menu changes the UI theme and saves it. An unknown saved theme is dark, and stays saved.
expect {
	switched = play(two, [Click(PanelId.menus.view), Click(PanelId.theme)])
	back = play(switched.launcher, [Click(PanelId.menus.view), Click(PanelId.theme)])
	loaded = ["light", "dark", "", "solarized"].map(|theme| Launcher.init({ folder: NoFolder, system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: [{ key: "theme", value: theme }], window: { width: 1440.0, height: 900.0 } }).shown().theme == Editor.light)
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
	holding = |values| Launcher.init({ folder: NoFolder, system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: saved([village]).concat(values.map(|value| { key: "project-${value}", value })), window: { width: 1440.0, height: 900.0 } }).shown()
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
	stopped = entered.receive([NotSaved("Disk full."), Folder({ path: village, real: village, found: Project })])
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

orchard : NewProject.Order
orchard = { folder: "/home/pip/games/orchard-run", name: "Orchard Run", engine: Released }

# A person who typed a name in the New project form of a launcher with two projects.
named : Launcher
named = after(two, [Keys([N]), Type("Orchard Run")])

new_form : Launcher -> Try({ name : Str, parent : Str, copy : Str, folder : Str }, [Closed])
new_form = |launcher| match launcher.shown().form {
	New({ name, parent, engine, folder }) => {
		copy = match engine {
			Local(field) => field.text
			Released => "released"
		}
		Ok({ name: name.text, parent: parent.text, copy, folder })
	}
	_ => Err(Closed)
}

## The New project form shows the folder while the person types. Make asks the host once, and the project opens with its first Prefab.
expect {
	asked = play(named, [Keys([Enter])])
	made = asked.launcher.receive([Made(orchard.folder)])
	late = after(asked.launcher, [Keys([Escape])]).receive([Made(orchard.folder)])
	(new_form(named), asked.requests, made.requests, made.launcher.shown().opening, late.requests) == (
		Ok({ name: "Orchard Run", parent: "/home/pip/games", copy: "released", folder: "/home/pip/games/orchard-run" }),
		[Make(orchard)],
		[Open({ folder: orchard.folder, last: Prefab("prefab/start") })],
		Opening(orchard.folder),
		[],
	)
}

## Tab goes through the fields, the packages and the buttons. A local engine has its own field, which keeps its text.
expect {
	local = after(named, [Keys([Tab]), Type("/work"), Click(ids.local), Click(ids.copy), Type("/home/pip/rocco"), Keys([Tab])])
	made = play(local, [Click(ids.submit)])
	switched = after(local, [Click(ids.released)])
	(focus_order(local.shown()).drop_first(5), new_form(local), made.requests, new_form(switched).map_ok(|form| form.copy), new_form(after(switched, [Click(ids.local)])).map_ok(|form| form.copy)) == (
		[ids.name, ids.parent, ids.choose_parent, ids.released, ids.local, ids.copy, ids.choose_copy, ids.submit, ids.back],
		Ok({ name: "Orchard Run", parent: "/work", copy: "/home/pip/rocco", folder: "/work/orchard-run" }),
		[Make({ folder: "/work/orchard-run", name: "Orchard Run", engine: Local("/home/pip/rocco") })],
		Ok("released"),
		Ok("/home/pip/rocco"),
	)
}

## A form with a mistake asks nothing. The field at fault gets the focus with its text selected, and the next character clears the refusal.
expect {
	empty = play(two, [Keys([N]), Keys([Enter])])
	parent = play(named, [Keys([Tab]), Type("games"), Keys([Tab]), Click(ids.submit)])
	typed = after(parent.launcher, [Type("/g")])
	(empty.requests, is_focused(empty.launcher, ids.name), parent.requests, is_focused(parent.launcher, ids.parent), parent.launcher.shown().refusal != NoRefusal, new_form(typed).map_ok(|form| form.parent), typed.shown().refusal) == ([], True, [], True, True, Ok("/g"), NoRefusal)
}

## A folder with files keeps the form with the reason. If a project is there, the form offers to open it.
expect {
	refused = after(named, [Keys([Enter])]).receive([NotMade({ folder: orchard.folder, failure: NotEmpty })])
	files = refused.launcher.receive([Folder({ path: orchard.folder, real: orchard.folder, found: NoAssets })]).launcher
	project = refused.launcher.receive([Folder({ path: orchard.folder, real: orchard.folder, found: Project })]).launcher
	opened = answered(project, { turns: [Click(ids.holder)], places: [(orchard.folder, Project)] })
	says = "/home/pip/games/orchard-run has files in it. Nothing changed. Use another name or parent folder."
	(refused.requests, files.shown().refusal, project.shown().refusal, is_focused(project, ids.name), focus_order(files.shown()).contains(ids.holder), opened.requests) == (
		[Check(orchard.folder)],
		Wrong({ says, taken: Files(orchard.folder) }),
		Wrong({ says, taken: Project(orchard.folder) }),
		True,
		False,
		[Open({ folder: orchard.folder, last: NoPrefab })],
	)
}

## The forms take the place of each other. A second N keeps the text, and Escape, Back and a click on a card close the form.
expect {
	closed = [[Keys([Escape])], [Click(ids.back)], [Click(PanelId.card(1))], [Click(ids.open_form)]].map(|turns| new_form(after(named, turns)))
	(closed, new_form(after(named, [Click(ids.new_form)])) == new_form(named), after(named, [Click(ids.open_form)]).shown().form != NoForm) == (List.repeat(Err(Closed), 4), True, True)
}

## The first parent folder is the one that the Editor started in.
expect {
	started = Launcher.init({ folder: Folder("/work"), system: MacOS, clock: { unix_seconds: 0, utc_offset_minutes: 0 }, saved: [], window: { width: 1440.0, height: 900.0 } })
	new_form(after(started, [Keys([Enter])])).map_ok(|form| form.parent) == Ok("/work")
}

# The turns that open a form and its dialog.
dialogs : { project : List(Turn), parent : List(Turn), copy : List(Turn) }
dialogs = {
	project: [Keys([O]), Click(ids.choose)],
	parent: [Keys([N]), Type("Orchard Run"), Click(ids.choose_parent)],
	copy: [Keys([N]), Type("Orchard Run"), Click(ids.local), Click(ids.choose_copy)],
}

## The Open project form starts on its dialog button with no error. A chosen project opens at once by its real path, and a second click while the dialog is open does nothing.
expect {
	form = after(two, [Keys([O])])
	asked = play(form, [Keys([Enter])])
	again = play(asked.launcher, [Click(ids.choose), Keys([Enter])])
	link = ProjectPath.trusted("/home/pip/link")
	chosen = again.launcher.receive([Chosen(link)])
	opened = chosen.launcher.receive([Folder({ path: link, real: village, found: Project })])
	actual =
		\\Focus: ${Str.inspect((is_focused(form, ids.choose), form.shown().refusal))}
		\\Asks: ${Str.inspect(asked.requests == [Choose({ title: "Choose a project", start: Folder("/home/pip/games") })])}
		\\Shows: ${Str.inspect((asked.launcher.shown().is_choosing, again.launcher.shown().is_choosing, chosen.launcher.shown().is_choosing))}
		\\Again: ${Str.inspect(again.requests == [])}
		\\Looks: ${Str.inspect(chosen.requests == [Check(link)])}
		\\Opens: ${Str.inspect(opened.requests == [Open({ folder: village, last: Prefab("prefab/village") })])}
	actual ==
		\\Focus: (True, NoRefusal)
		\\Asks: True
		\\Shows: (True, True, False)
		\\Again: True
		\\Looks: True
		\\Opens: True
}

## A chosen folder that is no project shows in the field with the same reason as a typed one. The next dialog starts there.
expect {
	chosen = after(two, dialogs.project).receive([Chosen("/home/pip/empty")])
	refused = chosen.launcher.receive(disk(chosen.requests, [("/home/pip/empty", NoAssets)])).launcher
	again = play(refused, [Click(ids.choose)])
	text = match refused.shown().form {
		Form(field) => field.text
		_ => "closed"
	}
	(refused.shown().refusal, text, again.requests) == (At("/home/pip/empty", NoAssets), "/home/pip/empty", [Choose({ title: "Choose a project", start: Folder("/home/pip/empty") })])
}

## A cancelled dialog changes nothing in a form.
expect [dialogs.project.concat([Click(ids.path), Type("games"), Click(ids.submit)]), dialogs.parent, dialogs.copy].all(
	|turns| {
		button = match turns.last() {
			Ok(Click(id)) if id == ids.submit => ids.choose
			Ok(Click(id)) => id
			_ => 0
		}
		before = after(two, turns).receive([NotChosen(Cancelled)]).launcher
		asked = play(before, [Click(button)])
		left = asked.launcher.receive([NotChosen(Cancelled)])
		{ form, refusal, .. } = left.launcher.shown()
		asked.requests.len() == 1 and left.requests == [] and (form, refusal) == (before.shown().form, before.shown().refusal)
	},
)

## The dialog of a new project fills its own field, and the name stays.
expect {
	parent = after(two, dialogs.parent).receive([Chosen("/work")])
	copy = after(parent.launcher, [Click(ids.local), Click(ids.choose_copy)]).receive([Chosen("/rocco")])
	made = play(copy.launcher, [Click(ids.submit)])
	starts = [dialogs.parent, dialogs.copy].map(|turns| play(two, turns).requests)
	(parent.requests, new_form(parent.launcher), made.requests, starts) == (
		[],
		Ok({ name: "Orchard Run", parent: "/work", copy: "released", folder: "/work/orchard-run" }),
		[Make({ folder: "/work/orchard-run", name: "Orchard Run", engine: Local("/rocco") })],
		["Choose the parent folder", "Choose a copy of the engine"].map(|title| [Choose({ title, start: Folder("/home/pip/games") })]),
	)
}

## With no dialog, the form says so and its field takes the text that the person types next.
expect [(dialogs.project, ids.path), (dialogs.parent, ids.parent), (dialogs.copy, ids.copy)].all(
	|(turns, field)| {
		failed = after(two, turns).receive([NotChosen(Failed("No dialog."))]).launcher
		# The field starts its edit in the step after the answer.
		typed = after(failed, [Wait(0.01), Type("/g")])
		text = match (typed.shown().form, field == ids.parent) {
			(Form({ text: path, .. }), _) => path
			(New({ parent, .. }), True) => parent.text
			(New({ engine: Local(copy), .. }), _) => copy.text
			_ => "closed"
		}
		(failed.shown().refusal, is_focused(failed, field), text, typed.shown().refusal) == (Wrong({ says: "No dialog.", taken: NoFolder }), True, "/g", NoRefusal)
	},
)

## A choice for a form that the person left changes nothing, and the next dialog can open.
expect {
	left = after(two, dialogs.project.concat([Keys([Escape]), Keys([N])]))
	busy = play(left, [Click(ids.choose_parent)])
	late = busy.launcher.receive([Chosen("/work")])
	next = play(late.launcher, [Click(ids.choose_parent)])
	(busy.requests, late.requests, new_form(late.launcher) == new_form(left), next.requests.len()) == ([], [], True, 1)
}
