package engine

import sapp "../sokol-odin/sokol/app"
import "core:strings"
import "core:unicode/utf8"
import "core:unicode/utf16"

// The most bytes of UTF-8 in one paste or one Copy. It stays below the size
// from which an X11 program sends its clipboard in parts, which sokol does
// not read.
CLIPBOARD_LIMIT :: 65_536
// A macOS build has no AltGr, and X11 gives AltGr its own modifier.
ALT_GR_IS_CTRL_ALT :: ODIN_OS == .Windows || ODIN_OS == .Freestanding

// The text typed and pasted since the last step. It owns its bytes in the
// allocator of the first event.
Text_Latch :: struct {
	typed:  [dynamic]u8,
	pastes: [dynamic]Paste,
	// The first UTF-16 half of a character whose second half has not come.
	half:   rune,
}

Paste_Too_Large :: struct {}

Paste :: union #no_nil {
	string,
	Paste_Too_Large,
}

text_on_char :: proc(latch: ^Text_Latch, code: u32, modifiers: u32) {
	char := rune(code)
	first := latch.half
	latch.half = 0
	if code >= 0xD800 && code <= 0xDBFF {
		latch.half = char
		return
	}
	if code >= 0xDC00 && code <= 0xDFFF {
		if first == 0 {
			return
		}
		char = utf16.decode_surrogate_pair(first, char)
	}
	if text_is_typed(char, modifiers, ALT_GR_IS_CTRL_ALT) {
		bytes, size := utf8.encode_rune(char)
		append(&latch.typed, ..bytes[:size])
	}
}

text_is_typed :: proc(char: rune, modifiers: u32, alt_gr_is_ctrl_alt: bool) -> bool {
	if text_is_control(char) || modifiers & sapp.MODIFIER_SUPER != 0 {
		return false
	}
	alt_gr := alt_gr_is_ctrl_alt && modifiers & sapp.MODIFIER_ALT != 0
	return modifiers & sapp.MODIFIER_CTRL == 0 || alt_gr
}

text_is_control :: proc(char: rune) -> bool {
	return char < 0x20 || (char >= 0x7F && char < 0xA0)
}

// The clipboard can hold no text, so an empty paste is no paste.
text_on_paste :: proc(latch: ^Text_Latch, text: string) {
	if len(text) > CLIPBOARD_LIMIT {
		append(&latch.pastes, Paste_Too_Large{})
	} else if text != "" {
		valid := strings.to_valid_utf8(text, "\uFFFD", context.temp_allocator)
		append(&latch.pastes, strings.clone(valid))
	}
}

// Copies the text of other after the text of latch.
text_append :: proc(latch, other: ^Text_Latch) {
	append(&latch.typed, ..other.typed[:])
	for paste in other.pastes {
		if text, is_text := paste.(string); is_text {
			append(&latch.pastes, strings.clone(text))
		} else {
			append(&latch.pastes, paste)
		}
	}
}

// Moves the text into the step. The result lives in the Frame allocator.
text_take :: proc(latch: ^Text_Latch, step_input: ^Step_Input) {
	step_input.text = strings.clone(string(latch.typed[:]), context.temp_allocator)
	step_input.pastes = text_pastes_clone(latch.pastes[:])
	text_drop(latch)
}

// Half a character stays for the event that ends it.
text_drop :: proc(latch: ^Text_Latch) {
	clear(&latch.typed)
	for paste in latch.pastes {
		if text, is_text := paste.(string); is_text {
			delete(text)
		}
	}
	clear(&latch.pastes)
}

text_destroy :: proc(latch: ^Text_Latch) {
	text_drop(latch)
	delete(latch.typed)
	delete(latch.pastes)
	latch^ = {}
}

@(private = "file")
text_pastes_clone :: proc(pastes: []Paste) -> []Paste {
	if len(pastes) == 0 {
		return nil
	}
	out := make([]Paste, len(pastes), context.temp_allocator)
	for paste, i in pastes {
		out[i] = paste
		if text, is_text := paste.(string); is_text {
			out[i] = strings.clone(text, context.temp_allocator)
		}
	}
	return out
}
