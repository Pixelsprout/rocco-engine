package engine

import "core:strings"

PROJECT_NAME_LIMIT :: 64
PROJECT_NAME_MARK :: "{{project_name}}"
// Windows gives these names to devices, also with an extension.
WINDOWS_DEVICE_NAMES := [?]string{"con", "prn", "aux", "nul", "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9", "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9"}

Project_Order :: struct {
	folder: string,
	name:   string,
	// A copy of the engine. With none, the Template's own URLs stay.
	engine: Maybe(string),
}

// why and left live in the temp allocator and are only for Write_Failed.
Project_Answer :: struct {
	problem: Project_Problem,
	why:     string,
	left:    string,
}

Project_Problem :: enum {
	None,
	Bad_Folder,
	Bad_Name,
	No_Engine,
	No_Parent,
	No_Path,
	No_Template,
	Not_Empty,
	Not_Supported,
	Write_Failed,
}

// The name goes into a Roc string, where `"` ends it and `\` and `$` start an
// escape.
project_name_ok :: proc(name: string) -> bool {
	if len(name) > PROJECT_NAME_LIMIT || strings.trim_space(name) == "" { return false }
	return !project_has_any(name, `"\$`)
}

project_folder_ok :: proc(folder: string, person: Person_System) -> bool {
	if !folder_path_ok(folder, person) { return false }
	_, last := project_split(folder, person)
	return project_folder_name_ok(last)
}

// The rules of all systems together, so a project can move between them.
project_folder_name_ok :: proc(name: string) -> bool {
	if name == "" || name[0] == '.' || name[0] == ' ' { return false }
	if end := name[len(name) - 1]; end == '.' || end == ' ' { return false }
	if project_has_any(name, `<>:"/\|?*`) { return false }
	stem := name
	if dot := strings.index_byte(name, '.'); dot >= 0 { stem = name[:dot] }
	stem = strings.trim_right(stem, " ")
	for device in WINDOWS_DEVICE_NAMES {
		if strings.equal_fold(stem, device) { return false }
	}
	return true
}

project_split :: proc(folder: string, person: Person_System) -> (parent, last: string) {
	slash := strings.last_index_any(folder, `/\` if person == .Windows else "/")
	// The slash stays, so the parent of /game is / and that of C:\game is C:\.
	return folder[:slash + 1], folder[slash + 1:]
}

@(private = "file")
project_has_any :: proc(text, refused: string) -> bool {
	for char in transmute([]u8)text {
		if char < 0x20 || char == 0x7f || strings.index_byte(refused, char) >= 0 { return true }
	}
	return false
}
