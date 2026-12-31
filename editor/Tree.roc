import Editor
import Filter

## Lists the nodes of the open Prefab. The person picks one and shortens the
## list with a filter.
Tree :: { query : Str }.{
	Input : List([Click(Editor.Path), Filter(Str)])
	Step : Editor.Output(Tree, { observed : Editor.Selection })

	## `query` is the text of the filter. Each of its words must be in the name of
	## a node or in the word for its kind. A Group with such a node in it stays in
	## the rows, so its place shows.
	View : { rows : List({ path : Editor.Path, name : Str, kind : Editor.Kind }), selection : Editor.Selection, query : Str }

	init : {} -> Editor.Output(Tree, {})
	init = |_| { model: { query: "" }, commands: [] }

	step : Tree, { context : Editor.Context, input : Input } -> Step
	step = |model, { context, input }| {
		model: {
			query: input.fold(
				model.query,
				|query, each| match each {
					Filter(text) => text
					Click(_) => query
				},
			),
		},
		observed: context.selection,
		commands: input.keep_oks(
			|each| match each {
				Click(path) => Ok(Select([path]))
				Filter(_) => Err(NoCommand)
			},
		),
	}

	view : Tree, Editor.Context -> View
	view = |{ query }, { prefab, selection, .. }| {
		rows: matching(prefab.nodes, Filter.words(query)).map(|{ path, name, kind, .. }| { path, name, kind }),
		selection,
		query,
	}
}

matching : List(Editor.Node), List(Str) -> List(Editor.Node)
matching = |nodes, words| if words.is_empty() {
	nodes
} else {
	# From the end, the row that was kept last is the next one of the list. A
	# Group comes just before its first child, so it holds a kept node only if
	# that row is under it.
	nodes.fold_rev(
		{ kept: [], below: [] },
		|node, { kept, below }| if below.len() > node.path.len() and below.starts_with(node.path) or Filter.is_match(words, "${node.name} ${Editor.kind_name(node.kind)}") {
			{ kept: kept.append(node), below: node.path }
		} else {
			{ kept, below }
		},
	).kept.rev()
}
