#+test
package engine

import sapp "../sokol-odin/sokol/app"
import "core:slice"
import "core:strings"
import "core:testing"

// Sends the characters as sokol does, one event for each.
type_text :: proc(latch: ^Input_Latch, text: string, modifiers := u32(0), repeat := false) {
	for r in text {
		type_code(latch, u32(r), modifiers, repeat)
	}
}

type_code :: proc(latch: ^Input_Latch, code: u32, modifiers := u32(0), repeat := false) {
	e := sapp.Event{type = .CHAR, char_code = code, modifiers = modifiers, key_repeat = repeat}
	input_on_event(latch, &e)
}

@(test)
test_the_first_step_takes_the_typed_text_in_order :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers
	testing.expect_value(t, input_take(&latch, &buf).text, "")

	type_text(&latch, "ab")
	input_end_frame(&latch)
	type_text(&latch, "c D")

	testing.expect_value(t, input_take(&latch, &buf).text, "abc D")
	testing.expect_value(t, input_take(&latch, &buf).text, "")
}

@(test)
test_a_repeated_character_is_typed_again :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_text(&latch, "a")
	type_text(&latch, "a", repeat = true)

	testing.expect_value(t, input_take(&latch, &buf).text, "aa")
}

@(test)
test_typed_text_is_utf8 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_text(&latch, "éß日😀")

	testing.expect_value(t, input_take(&latch, &buf).text, "éß日😀")
}

// macOS sends a character past U+FFFF as two UTF-16 halves.
@(test)
test_two_utf16_halves_are_one_character :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_code(&latch, 0xD83D)
	testing.expect_value(t, input_take(&latch, &buf).text, "")
	type_code(&latch, 0xDE00)

	testing.expect_value(t, input_take(&latch, &buf).text, "😀")
}

@(test)
test_a_lone_utf16_half_types_nothing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_code(&latch, 0xDE00)
	type_code(&latch, 0xD83D)
	type_text(&latch, "a")
	type_code(&latch, 0xDE00)

	testing.expect_value(t, input_take(&latch, &buf).text, "a")
}

@(test)
test_control_characters_are_not_text :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_text(&latch, "a\r\t\b\x1b\x7f\u0085b")

	testing.expect_value(t, input_take(&latch, &buf).text, "ab")
}

@(test)
test_shortcuts_are_not_text :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_text(&latch, "c", modifiers = sapp.MODIFIER_SUPER)
	type_text(&latch, "v", modifiers = sapp.MODIFIER_CTRL)
	type_text(&latch, "A", modifiers = sapp.MODIFIER_SHIFT)
	type_text(&latch, "@", modifiers = sapp.MODIFIER_ALT)

	testing.expect_value(t, input_take(&latch, &buf).text, "A@")
}

// Windows and browsers report AltGr as Ctrl and Alt together.
@(test)
test_alt_gr_types_text_where_the_system_reports_it_as_ctrl_and_alt :: proc(t: ^testing.T) {
	testing.expect(t, text_is_typed('@', sapp.MODIFIER_CTRL | sapp.MODIFIER_ALT, alt_gr_is_ctrl_alt = true))
	testing.expect(t, !text_is_typed('@', sapp.MODIFIER_CTRL | sapp.MODIFIER_ALT, alt_gr_is_ctrl_alt = false))
	testing.expect(t, !text_is_typed('@', sapp.MODIFIER_CTRL, alt_gr_is_ctrl_alt = true))
}

@(test)
test_text_typed_before_the_window_loses_focus_reaches_the_step :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	type_text(&latch, "ab")
	type_code(&latch, 0xD83D)
	e := sapp.Event{type = .UNFOCUSED}
	input_on_event(&latch, &e)
	type_code(&latch, 0xDE00)

	testing.expect_value(t, input_take(&latch, &buf).text, "ab")
}

@(test)
test_the_first_step_takes_each_paste_in_order :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	input_on_paste(&latch, "one\ntwo")
	input_on_paste(&latch, "日本")
	first := input_take(&latch, &buf).pastes

	if testing.expect_value(t, len(first), 2) {
		testing.expect_value(t, first[0], Paste("one\ntwo"))
		testing.expect_value(t, first[1], Paste("日本"))
	}
	testing.expect_value(t, len(input_take(&latch, &buf).pastes), 0)
}

// A clipboard with no text, such as an image, gives an empty paste.
@(test)
test_an_empty_paste_is_no_paste :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	input_on_paste(&latch, "")

	testing.expect_value(t, len(input_take(&latch, &buf).pastes), 0)
}

@(test)
test_a_paste_past_the_limit_is_too_large_and_not_cut :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers
	fits := strings.repeat("a", 65_536, context.temp_allocator)

	input_on_paste(&latch, fits)
	input_on_paste(&latch, strings.concatenate({fits, "a"}, context.temp_allocator))
	pastes := input_take(&latch, &buf).pastes

	if testing.expect_value(t, len(pastes), 2) {
		testing.expect_value(t, len(pastes[0].(string)), 65_536)
		testing.expect_value(t, pastes[1], Paste(Paste_Too_Large{}))
	}
}

// Roc needs valid UTF-8, and another program can put any bytes on an X11
// clipboard.
@(test)
test_a_paste_is_valid_utf8 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	latch: Input_Latch
	defer input_destroy(&latch)
	buf: Input_Buffers

	input_on_paste(&latch, "a\xffb")
	pastes := input_take(&latch, &buf).pastes

	if testing.expect_value(t, len(pastes), 1) {
		testing.expect_value(t, pastes[0], Paste("a\uFFFDb"))
	}
}

@(test)
test_the_first_step_of_a_frame_gets_the_text_and_the_later_steps_none :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	long := "typed text that does not fit in a small Roc string"

	type_text(&s.input, long)
	input_on_paste(&s.input, "pasted text that does not fit in a small Roc string")
	input_on_paste(&s.input, strings.repeat("a", CLIPBOARD_LIMIT + 1, context.temp_allocator))
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, g_fake.steps, 1)
	testing.expect_value(t, g_fake.text, long)
	if testing.expect_value(t, len(g_fake.pastes), 2) {
		testing.expect_value(t, g_fake.pastes[0], Paste("pasted text that does not fit in a small Roc string"))
		testing.expect_value(t, g_fake.pastes[1], Paste(Paste_Too_Large{}))
	}

	type_text(&s.input, "b")
	frame_run(&s, fake_platform(3 * s.clock.fixed_dt))
	testing.expect_value(t, g_fake.steps, 4)
	testing.expect_value(t, g_fake.text, "")
	testing.expect_value(t, len(g_fake.pastes), 0)
}

@(test)
test_a_frame_with_no_step_keeps_the_text_for_the_next_step :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	type_text(&s.input, "a")
	input_on_paste(&s.input, "p")
	frame_run(&s, fake_platform(s.clock.fixed_dt / 4))
	testing.expect_value(t, g_fake.steps, 0)
	type_text(&s.input, "b")
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	testing.expect_value(t, g_fake.steps, 1)
	testing.expect_value(t, g_fake.text, "ab")
	testing.expect_value(t, len(g_fake.pastes), 1)
}

@(test)
test_a_copy_reaches_the_platform_and_the_next_step_gets_the_result :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	fits := strings.repeat("a", CLIPBOARD_LIMIT, context.temp_allocator)

	g_fake.next_commands = {fake_copy("日本"), fake_copy(fits), fake_copy(strings.concatenate({fits, "b"}, context.temp_allocator)), fake_copy("a\x00b")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, len(g_fake.copies), 0)
	if testing.expect_value(t, len(g_fake_platform.copied), 2) {
		testing.expect_value(t, g_fake_platform.copied[0], "日本")
		testing.expect_value(t, len(g_fake_platform.copied[1]), CLIPBOARD_LIMIT)
	}

	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, slice.equal(g_fake.copies, []Copy_Result{.Copied, .Copied, .TooLarge, .Refused}))
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, len(g_fake.copies), 0)
}

@(test)
test_a_copy_that_the_system_does_not_take_is_refused :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	g_fake_platform.refuses_copies = true

	g_fake.next_commands = {fake_copy("a")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	testing.expect(t, slice.equal(g_fake.copies, []Copy_Result{.Refused}))
}

@(test)
test_a_headless_run_refuses_a_copy :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s, mode = .Headless)
	defer fake_host_destroy(&s)

	g_fake.next_commands = {fake_copy("a")}
	frame_run(&s, headless_platform(&s))
	frame_run(&s, headless_platform(&s))

	testing.expect(t, slice.equal(g_fake.copies, []Copy_Result{.Refused}))
}

// Clipboard text can be private, and the capture file is a log.
@(test)
test_a_capture_records_the_size_of_a_copy_and_not_its_text :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s, exit_after_frames = 1)
	defer fake_host_destroy(&s)
	capture_sink_init(&s.capture, "unused", 1, context.allocator)

	g_fake.next_commands = {fake_copy("secret"), fake_log("kept")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	if testing.expect_value(t, s.capture.command_count, 1) {
		row := &s.capture.commands[0]
		testing.expect_value(t, string(row.bytes[:row.length]), `{"Copy":{"bytes":6}},{"Log":"kept"}`)
	}
}
