package engine

import sapp "../sokol-odin/sokol/app"
import slog "../sokol-odin/sokol/log"
import "core:mem"
import "core:strings"

// sokol cuts text that does not fit its buffer. With one byte past the limit
// and the end byte, text that sokol cut is still longer than the limit.
CLIPBOARD_BUFFER :: CLIPBOARD_LIMIT + 2

// On Windows and X11, sokol logs a paste that does not fit and gives no text.
g_clipboard_too_big: bool
// sokol's own buffer. nil before the first read.
g_clipboard_buffer: [^]u8

// sokol's logger, without the one message that the host reports to the game.
app_log :: proc "c" (tag: cstring, level, item: u32, message: cstring, line: u32, file: cstring, user: rawptr) {
	if item == u32(sapp.Log_Item.CLIPBOARD_STRING_TOO_BIG) {
		g_clipboard_too_big = true
		return
	}
	slog.func(tag, level, item, message, line, file, user)
}

// Reads the system clipboard, so it runs only for sokol's paste event.
clipboard_read :: proc(latch: ^Input_Latch) {
	when ODIN_OS == .Linux {
		// sokol keeps the last Copy in the buffer when the clipboard holds no
		// text. A web page's paste is already in the buffer here.
		clipboard_buffer_clear()
	}
	g_clipboard_too_big = false
	text := clipboard_buffer_read()
	if g_clipboard_too_big {
		input_on_paste_too_large(latch)
	} else {
		input_on_paste(latch, text)
	}
	// The text can be private, and Windows would give it again for an image.
	clipboard_buffer_clear()
}

clipboard_put :: proc(text: string) -> bool {
	ctext := strings.clone_to_cstring(text, context.temp_allocator)
	when ODIN_OS == .Freestanding {
		return platform_clipboard_put(ctext)
	} else {
		sapp.set_clipboard_string(ctext)
		when ODIN_OS == .Windows || ODIN_OS == .Linux {
			// sokol does not report a failure, so read the text back.
			took := clipboard_buffer_read() == text
			clipboard_buffer_clear()
			return took
		} else {
			return true
		}
	}
}

@(private = "file")
clipboard_buffer_read :: proc() -> string {
	text := sapp.get_clipboard_string()
	g_clipboard_buffer = ([^]u8)(text)
	return string(text)
}

// While the window owns the X11 selection, the buffer is the clipboard that
// other programs read.
@(private = "file")
clipboard_buffer_clear :: proc() {
	if g_clipboard_buffer != nil && !platform_clipboard_owned() {
		mem.zero(g_clipboard_buffer, CLIPBOARD_BUFFER)
	}
}
