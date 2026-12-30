#+test
package engine

import "core:slice"
import "core:strings"
import "core:testing"

fake_restart :: proc(args: ..string) -> Command {
	strs := make([]Roc_Str, len(args), context.temp_allocator)
	for arg, i in args {
		strs[i] = roc_str_from_slice(arg)
	}
	return {tag = .Restart, payload = {restart = roc_list_from_slice(strs)}}
}

@(test)
test_a_restart_quits_and_keeps_the_args :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	defer restart_drop(&s.restart)

	args := []string{"", "a b", `C:\é\`, `say "hi"`}
	g_fake.next_commands = {fake_restart(..args)}
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	testing.expect_value(t, g_fake.runs_len, 1)
	testing.expect(t, s.restart.on)
	if testing.expect_value(t, len(s.restart.words), 1 + len(args)) {
		testing.expect_value(t, s.restart.words[0], platform_command_line(context.temp_allocator)[0])
		testing.expect(t, slice.equal(s.restart.words[1:], args))
	}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, len(g_fake.restarts), 0)
}

@(test)
test_a_restart_with_bad_args_goes_on_and_tells_the_game :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	defer restart_drop(&s.restart)

	fits := strings.repeat("a", RESTART_ARGS_LIMIT - 1, context.temp_allocator)
	g_fake.next_commands = {fake_restart("a\x00b"), fake_restart(fits, "")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, g_fake.runs_len, 0)
	testing.expect(t, !s.restart.on)

	g_fake.next_commands = {fake_restart(fits)}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, slice.equal(g_fake.restarts, []Restart_Failure_Tag{.BadArgs, .BadArgs}))
	testing.expect(t, s.restart.on)
}

@(test)
test_the_later_of_a_quit_and_a_restart_wins :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	defer restart_drop(&s.restart)

	g_fake.next_commands = {fake_restart("a"), {tag = .Quit}}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, !s.restart.on)

	g_fake.next_commands = {{tag = .Quit}, fake_restart("b")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, s.restart.on)
	testing.expect(t, slice.equal(s.restart.words[1:], []string{"b"}))
}

// The rules of CommandLineToArgvW: backslashes count only before a quote.
@(test)
test_the_windows_command_line_quotes_each_arg :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [][2]string {
		{``, `""`},
		{`plain`, `"plain"`},
		{"a b\tc", "\"a b\tc\""},
		{`say "hi"`, `"say \"hi\""`},
		{`C:\a b\`, `"C:\a b\\"`},
		{`a\\b`, `"a\\b"`},
		{`a\"b`, `"a\\\"b"`},
		{`%PATH% & x`, `"%PATH% & x"`},
	}
	for c in cases {
		line := restart_command_line({`C:\my games\g.exe`, c[0], "z"}, context.temp_allocator)
		testing.expect_value(t, line, strings.concatenate({`"C:\my games\g.exe" `, c[1], ` "z"`}, context.temp_allocator))
	}
}
