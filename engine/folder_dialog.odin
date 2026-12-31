package engine

import "core:strconv"
import "core:strings"
import "core:unicode/utf16"
import "core:unicode/utf8"

// The most bytes of the title of a ChooseFolder.
FOLDER_DIALOG_TITLE_LIMIT :: 256

Folder_Choice :: struct {
	kind: Folder_Choice_Kind,
	// The path of Chosen, or the reason of Not_Available.
	text: string,
}

Folder_Choice_Kind :: enum {
	Chosen,
	Cancelled,
	Already_Open,
	Bad_Start,
	Bad_Title,
	Not_Available,
	Not_Utf8,
}

// The dialog of this system. The host calls each one on the main thread and
// between two steps, and none of them waits for the person.
Folder_Dialog_System :: struct {
	// why is "" when the dialog opens.
	open:  proc(title, start: string) -> (why: string),
	// The choice, once. Its text lives in the temp allocator.
	take:  proc() -> (choice: Folder_Choice, done: bool),
	// Closes the dialog with no choice, because the run ends. False while the
	// dialog still holds the window open. The host then calls it again.
	close: proc() -> (gone: bool),
}

// A ChooseFolder waits here until the Frame opens the dialog. So a step never
// waits for the system, and a ChooseFolder from init waits for the window.
Folder_Dialog :: struct {
	state:   Folder_Dialog_State,
	// Only while Asked.
	title:   string,
	start:   string,
	// The next step takes these.
	answers: [dynamic]Folder_Choice,
	// The one that opened the dialog, for the close.
	system:  Folder_Dialog_System,
}

Folder_Dialog_State :: enum {
	Closed,
	Asked,
	Open,
	// The run ends, so no dialog opens again and the game gets no choice.
	Closing,
	Ended,
}

folder_dialog_send :: proc(d: ^Folder_Dialog, title, start: string) {
	switch {
	case d.state == .Closing || d.state == .Ended:
		folder_dialog_answer(d, {kind = .Not_Available, text = "the run ends"})
	case d.state != .Closed:
		folder_dialog_answer(d, {kind = .Already_Open})
	case !folder_dialog_title_ok(title):
		folder_dialog_answer(d, {kind = .Bad_Title})
	case start != "" && !folder_path_ok(start, person_system()):
		folder_dialog_answer(d, {kind = .Bad_Start})
	case:
		d.state = .Asked
		d.title, d.start = strings.clone(title), strings.clone(start)
	}
}

// Opens the dialog that a step asked for, and takes the choice of an open one.
// A zero system has no dialog. A Bridge run does not call this, because its
// Driver gives the choice.
folder_dialog_run :: proc(d: ^Folder_Dialog, system: Folder_Dialog_System, latch: ^Input_Latch) {
	#partial switch d.state {
	case .Asked:
		why := "a run that must repeat opens no folder dialog"
		if system.open != nil { why = system.open(d.title, d.start) }
		if why != "" {
			folder_dialog_settle(d, {kind = .Not_Available, text = why})
			return
		}
		folder_dialog_forget(d)
		d.state, d.system = .Open, system
		// The up events of held keys and buttons can go to the dialog.
		input_release(latch)
	case .Open:
		choice, done := d.system.take()
		if !done { return }
		input_release(latch)
		folder_dialog_settle(d, choice)
	}
}

// The dialog that a step asked for is over, and the next step gets the choice.
folder_dialog_settle :: proc(d: ^Folder_Dialog, choice: Folder_Choice) {
	folder_dialog_forget(d)
	d.state = .Closed
	folder_dialog_answer(d, choice)
}

// For the end of the run. No dialog opens after it. False while a dialog
// still holds the window open.
folder_dialog_end :: proc(d: ^Folder_Dialog) -> (gone: bool) {
	folder_dialog_forget(d)
	if d.state == .Open || d.state == .Closing {
		d.state = .Closing
		if !d.system.close() { return false }
	}
	d.state = .Ended
	return true
}

@(private = "file")
folder_dialog_answer :: proc(d: ^Folder_Dialog, choice: Folder_Choice) {
	append(&d.answers, Folder_Choice{kind = choice.kind, text = strings.clone(choice.text)})
}

// The choice for a path as the system gave it.
folder_choice_of_path :: proc(path: string) -> Folder_Choice {
	return {kind = .Chosen, text = path} if utf8.valid_string(path) else {kind = .Not_Utf8}
}

// The choice for a file URI as the desktop portal of Linux gave it, which has
// %XX for each byte outside ASCII. ok is false for another URI. The text lives
// in the temp allocator.
folder_choice_of_uri :: proc(uri: string) -> (choice: Folder_Choice, ok: bool) {
	if !strings.has_prefix(uri, "file:///") { return }
	rest := uri[len("file://"):]
	path := make([dynamic]u8, 0, len(rest), context.temp_allocator)
	for i := 0; i < len(rest); i += 1 {
		if rest[i] != '%' {
			append(&path, rest[i])
			continue
		}
		if i + 2 >= len(rest) { return }
		byte_ := strconv.parse_uint(rest[i + 1:i + 3], 16) or_return
		// A path cannot hold a zero byte.
		if byte_ == 0 { return }
		append(&path, u8(byte_))
		i += 2
	}
	return folder_choice_of_path(string(path[:])), true
}

// The choice for a path as Windows gave it. A name there can hold half of a
// surrogate pair, which UTF-8 cannot hold. The text lives in the temp allocator.
folder_choice_of_wide :: proc(wide: [^]u16) -> Folder_Choice {
	n := 0
	for wide[n] != 0 { n += 1 }
	units := wide[:n]
	for i := 0; i < n; i += 1 {
		if !utf16.is_surrogate(rune(units[i])) { continue }
		if units[i] >= 0xDC00 || i + 1 == n || units[i + 1] < 0xDC00 || units[i + 1] > 0xDFFF { return {kind = .Not_Utf8} }
		i += 1
	}
	text := make([]u8, 3 * n, context.temp_allocator)
	return {kind = .Chosen, text = string(text[:utf16.decode_to_utf8(text, units)])}
}

// In the temp allocator.
folder_dialog_take :: proc(d: ^Folder_Dialog) -> []Folder_Choice {
	choices := make([]Folder_Choice, len(d.answers), context.temp_allocator)
	for answer, i in d.answers {
		choices[i] = {kind = answer.kind, text = strings.clone(answer.text, context.temp_allocator)}
		delete(answer.text)
	}
	clear(&d.answers)
	return choices
}

folder_dialog_destroy :: proc(d: ^Folder_Dialog) {
	folder_dialog_end(d)
	for answer in d.answers { delete(answer.text) }
	delete(d.answers)
	d^ = {}
}

@(private = "file")
folder_dialog_forget :: proc(d: ^Folder_Dialog) {
	delete(d.title)
	delete(d.start)
	d.title, d.start = "", ""
}

@(private = "file")
folder_dialog_title_ok :: proc(title: string) -> bool {
	if len(title) > FOLDER_DIALOG_TITLE_LIMIT { return false }
	for char in title {
		if char < 0x20 || (char >= 0x7F && char < 0xA0) { return false }
	}
	return true
}
