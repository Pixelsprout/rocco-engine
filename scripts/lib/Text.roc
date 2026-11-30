## Str helpers that the builtins lack: a byte order and a line splitter.
Text := [].{

	## Compares the UTF-8 bytes, which is code point order. Str has no
	## ordering, so List.sort does not take a List(Str).
	compare : Str, Str -> [Before, Same, After]
	compare = |left, right| compare_bytes(left.to_utf8(), right.to_utf8())

	## Sorts by the UTF-8 bytes, as compare orders them.
	sort : List(Str) -> List(Str)
	sort = |strs| strs.sort_with(Text.compare)

	## The lines of the text, split on "\n" with a trailing "\r" dropped, so
	## a file that Windows checks out with CRLF reads the same. Text that ends
	## in a line end gives a last empty line.
	lines : Str -> List(Str)
	lines = |text| text.split_on("\n").map(|line| line.drop_suffix("\r"))
}

compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |left, right| match (left, right) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([a, .. as left_rest], [b, .. as right_rest]) =>
		if (a < b) Before else if (a > b) After else compare_bytes(left_rest, right_rest)
}

## Names sort by bytes: a prefix comes first, and capitals before lower case.
expect Text.sort(["libc.so.6", "libX11.so.6", "libGL.so.1", "lib", "libc"]) == ["lib", "libGL.so.1", "libX11.so.6", "libc", "libc.so.6"]

## A shorter name sorts before a longer one that starts with it.
expect ["pong", "post", "camera", "cards", "card"].sort_with(Text.compare) == ["camera", "card", "cards", "pong", "post"]

## A byte past ASCII sorts after every ASCII byte, as code point order does.
expect [Text.compare("é", "z"), Text.compare("a", "a"), Text.compare("b", "a")] == [After, Same, After]

## CRLF and LF text give the same lines, and a final line end gives a last empty line.
expect [Text.lines("a\r\nb\r\n"), Text.lines("a\nb\n"), Text.lines("one"), Text.lines("")] == [["a", "b", ""], ["a", "b", ""], ["one"], [""]]

## Only a "\r" at the end of a line goes.
expect Text.lines("a\rb\r\r\n") == ["a\rb\r", ""]
