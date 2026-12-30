import Recents
import editor.Editor

## The UI theme as a value of the Store.
StoredTheme := [].{

	## A name that this Editor does not know is dark, as no name is.
	read : List(Recents.Saved) -> Editor.Theme
	read = |saved| if (saved.contains(light)) Editor.light else Editor.dark

	write : Editor.Theme -> Recents.Saved
	write = |theme| if (theme == Editor.light) light else { ..light, value: "dark" }
}

light : Recents.Saved
light = { key: "theme", value: "light" }

## Each UI theme reads back. An unknown one is dark.
expect {
	stored = [Editor.light, Editor.dark].map(|theme| StoredTheme.read([StoredTheme.write(theme)]) == theme)
	(stored, StoredTheme.read([]) == Editor.dark, StoredTheme.read([{ ..light, value: "solarized" }]) == Editor.dark) == ([True, True], True, True)
}
