import Gallery
import ProjectPath
import Recents
import ui.Widget

## The projects of the launcher with the search over them and the chosen one.
## The chosen project is always one of the matches, or none.
ProjectList :: {
	recents : Recents,
	system : Widget.System,
	query : Str,
	selected : Choice,
	# The project that a clear of the search goes back to.
	kept : Choice,
}.{

	Choice : [NoProject, Project(ProjectPath)]

	## Starts on the newest project, with no search.
	new : { recents : Recents, system : Widget.System } -> ProjectList
	new = |{ recents, system }| {
		first = choice_of(recents.projects().first())
		{ recents, system, query: "", selected: first, kept: first }
	}

	projects : ProjectList -> List(Recents.Project)
	projects = |{ recents, .. }| recents.projects()

	newest : ProjectList -> Choice
	newest = |list| choice_of(list.projects().first())

	last_of : ProjectList, ProjectPath -> Recents.Last
	last_of = |{ recents, .. }, path| recents.last_of(path)

	problems : ProjectList -> { newer : U64, unread : U64 }
	problems = |{ recents, .. }| recents.problems()

	query : ProjectList -> Str
	query = |list| list.query

	matches : ProjectList -> List(Recents.Project)
	matches = |list| Gallery.matches(list.projects(), { query: list.query, system: list.system })

	## The place of the chosen project in the matches, or the first place.
	index : ProjectList -> U64
	index = |list| list.matches().find_first_index(|project| list.selected == Project(project.path)) ?? 0

	chosen : ProjectList -> Try(Recents.Project, [NoProject])
	chosen = |list| list.matches().find_first(|project| list.selected == Project(project.path)).map_err(|_| NoProject)

	choose : ProjectList, ProjectPath -> ProjectList
	choose = |list, path| { ..list, selected: Project(path), kept: Project(path) }

	## The first match gets the choice, or the project whose whole path it is.
	search : ProjectList, Str -> ProjectList
	search = |list, text| {
		next = { ..list, query: text, kept: if (has_query(list)) list.kept else list.selected }
		if has_query(next) {
			found = next.matches()
			path = ProjectPath.read(text, next.system)
			whole = found.find_first(|project| Ok(project.path) == path)
			{ ..next, selected: choice_of(if (whole.is_ok()) whole else found.first()) }
		} else {
			{ ..next, selected: if (holds(next.recents, next.kept)) next.kept else next.newest() }
		}
	}

	## The keys of the Store that hold the chosen project.
	chosen_keys : ProjectList -> List(Str)
	chosen_keys = |list| list.chosen().map_ok(|{ path, .. }| list.recents.keys(path)) ?? []

	## The list after the Store removed a key. The next match takes the place of
	## the chosen project.
	without : ProjectList, Str -> ProjectList
	without = |list, key| {
		recents = list.recents.without(key)
		rest = list.matches().keep_if(|project| holds(recents, Project(project.path)))
		at = list.index()
		selected = if (holds(recents, list.selected)) list.selected else choice_of(if (at < rest.len()) rest.get(at) else rest.last())
		{ ..list, recents, selected, kept: if (holds(recents, list.kept)) list.kept else selected }
	}

	## The list after the host gave the real path of a folder. Two projects with
	## one real path become one, and `gone` are the keys of the older one.
	at_real : ProjectList, { path : ProjectPath, real : ProjectPath } -> { list : ProjectList, gone : List(Str) }
	at_real = |list, { path, real }| {
		{ recents, gone } = list.recents.at_real({ path, real })
		moved = |choice| if (choice == Project(path)) Project(real) else choice
		{ list: { ..list, recents, selected: moved(list.selected), kept: moved(list.kept) }, gone }
	}

	is_eq : _
}

holds : Recents, ProjectList.Choice -> Bool
holds = |recents, choice| recents.projects().any(|project| choice == Project(project.path))

has_query : ProjectList -> Bool
has_query = |list| list.query().trim() != ""

choice_of : Try(Recents.Project, _) -> ProjectList.Choice
choice_of = |project| match project {
	Ok({ path, .. }) => Project(path)
	Err(_) => NoProject
}

three : ProjectList
three = ProjectList.new({ recents: Recents.read(["/a/one", "/a/two", "/b/three"].map_with_index(|path, at| Recents.new_value({ path, last: NoPrefab, opened: 9 - at.to_i64_wrap() }))), system: MacOS })

name_of : ProjectList -> Str
name_of = |list| list.chosen().map_ok(|{ path, .. }| path.name()) ?? "none"

removes : ProjectList -> ProjectList
removes = |list| list.chosen_keys().fold(list, ProjectList.without)

## The project after the one that goes gets the choice, or the last one. A search keeps the choice in its matches.
expect {
	middle = removes(three.choose("/a/two"))
	last = removes(three.choose("/b/three"))
	found = removes(three.search("/a/"))
	([middle, last, found, removes(found), removes(found).search("")].map(name_of), three.search("moss").chosen_keys()) == (["three", "two", "two", "none", "three"], [])
}
