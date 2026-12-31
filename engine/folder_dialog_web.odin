#+build freestanding
package engine

platform_folder_dialog_open :: proc(title, start: string) -> (why: string) {
	return "a web page has no folder dialog"
}

platform_folder_dialog_take :: proc() -> (choice: Folder_Choice, done: bool) {
	return
}

platform_folder_dialog_close :: proc() -> (gone: bool) {
	return true
}
