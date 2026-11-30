# Each roc-lint rule finds one line in this folder. This comment is the first: PR 47.
Sample := [].{
	label : Str, Str, Str -> Str
	label = |first, second, third| "${first} ${second} ${third}"

	shout : Str -> Str
	shout = |text| Str.with_ascii_uppercased(text)

	helper : Str -> Str
	helper = |text| text
}
