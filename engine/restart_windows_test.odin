#+build windows
#+test
package engine

import win32 "core:sys/windows"
import "core:testing"

@(test)
test_windows_splits_the_command_line_into_the_same_args :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	words := []string{`C:\my games\g.exe`, "", "a b\tc", `say "hi"`, `C:\a b\`, `\\host\x\\`, `a\"b`, `\\\"`, "日本 😀", "^&|<>%PATH%"}
	line := win32.utf8_to_wstring(restart_command_line(words, context.temp_allocator), context.temp_allocator)
	count: i32
	argv := win32.CommandLineToArgvW(line, &count)
	defer win32.LocalFree(argv)
	if testing.expect_value(t, int(count), len(words)) {
		for word, i in words {
			got, err := win32.wstring_to_utf8(argv[i], -1, context.temp_allocator)
			testing.expect_value(t, err, nil)
			testing.expect_value(t, got, word)
		}
	}
}
