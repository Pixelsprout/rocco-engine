#+build !freestanding
package engine

import "core:fmt"
import "core:strings"
import "system"

// The most staging folders of earlier crashes that a new project steps over.
PROJECT_STAGES :: 100

// Has a path from the project folder, with /. A folder comes before its files.
Template_Entry :: struct {
	path:   string,
	folder: bool,
	data:   []byte,
}

// Runs on the main thread, as a SavePrefab does. Everything goes into a staging
// folder beside the target, and one rename puts it in place, so the target
// holds the whole project or what it held before.
project_make :: proc(assets_dir: string, order: Project_Order) -> Project_Answer {
	person := person_system()
	if !project_name_ok(order.name) { return {problem = .Bad_Name} }
	if !project_folder_ok(order.folder, person) { return {problem = .Bad_Folder} }
	template := fmt.tprintf("%v/template", assets_dir)
	if !system.is_file(fmt.tprintf("%v/main.roc", template)) { return {problem = .No_Template} }
	if engine, local := order.engine.?; local {
		if !folder_path_ok(engine, person) || !system.is_file(fmt.tprintf("%v/platform/main.roc", engine)) { return {problem = .No_Engine} }
	}

	parent, last := project_split(order.folder, person)
	look, look_err := system.look_at_folder(parent)
	if look_err != nil { return project_failure(look_err) }
	if look.holds == .Missing { return {problem = .No_Parent} }
	info, info_err := system.lstat(order.folder, context.temp_allocator)
	if info_err == nil {
		if info.type != .Directory { return {problem = .Not_Empty} }
		look, look_err = system.look_at_folder(order.folder)
		if look_err != nil { return project_failure(look_err) }
		if look.holds != .Nothing { return {problem = .Not_Empty} }
	} else if info_err != .Not_Exist {
		return project_failure(info_err)
	}

	entries, read_err := template_read(template)
	if read_err != nil { return project_failure(read_err) }
	engine_path := ""
	if engine, local := order.engine.?; local {
		ok: bool
		if engine_path, ok = project_engine_path(parent, last, engine); !ok { return {problem = .No_Path} }
	}
	for &entry in entries {
		text := strings.has_suffix(entry.path, ".roc") || strings.has_suffix(entry.path, ".md")
		if entry.folder || !text || strings.has_prefix(entry.path, "assets/") { continue }
		filled, _ := strings.replace_all(string(entry.data), PROJECT_NAME_MARK, order.name, context.temp_allocator)
		if engine_path != "" { filled = project_local_urls(filled, order.engine.?, engine_path) }
		entry.data = transmute([]byte)filled
	}
	return project_write(parent, order.folder, entries)
}

// Only what a project needs: the .roc files, README.md and assets. A file of
// another kind in a folder that a game chooses could start a program, such as
// one in ~/.config/autostart. A link or a hidden file stays out at any depth.
@(private = "file")
template_read :: proc(template: string) -> (entries: []Template_Entry, err: system.Error) {
	list := make([dynamic]Template_Entry, context.temp_allocator)
	infos := system.read_all_directory_by_path(template, context.temp_allocator) or_return
	for info in infos {
		#partial switch info.type {
		case .Regular:
			if strings.has_prefix(info.name, ".") || (!strings.has_suffix(info.name, ".roc") && info.name != "README.md") { continue }
			data := system.read_entire_file(fmt.tprintf("%v/%v", template, info.name), context.temp_allocator) or_return
			append(&list, Template_Entry{path = strings.clone(info.name, context.temp_allocator), data = data})
		case .Directory:
			if info.name == "assets" { template_read_folder(&list, template, "assets") or_return }
		}
	}
	return list[:], nil
}

@(private = "file")
template_read_folder :: proc(list: ^[dynamic]Template_Entry, template, folder: string) -> system.Error {
	append(list, Template_Entry{path = folder, folder = true})
	infos := system.read_all_directory_by_path(fmt.tprintf("%v/%v", template, folder), context.temp_allocator) or_return
	for info in infos {
		if strings.has_prefix(info.name, ".") { continue }
		path := fmt.tprintf("%v/%v", folder, info.name)
		#partial switch info.type {
		case .Regular:
			data := system.read_entire_file(fmt.tprintf("%v/%v", template, path), context.temp_allocator) or_return
			append(list, Template_Entry{path = path, data = data})
		case .Directory:
			template_read_folder(list, template, path) or_return
		}
	}
	return nil
}

project_write :: proc(parent, target: string, entries: []Template_Entry) -> Project_Answer {
	stage: string
	err := system.Error(.Exist)
	for i := 1; i <= PROJECT_STAGES && err == .Exist; i += 1 {
		stage = fmt.tprintf("%v.rocco-new-%v", parent, i)
		err = system.make_directory(stage)
	}
	if err != nil { return project_failure(err) }

	made := make([dynamic]string, context.temp_allocator)
	append(&made, stage)
	for entry in entries {
		path := fmt.tprintf("%v/%v", stage, entry.path)
		// Before the write, because a write that fails can leave a part.
		append(&made, path)
		err = system.make_directory(path) if entry.folder else system.write_new_file(path, entry.data)
		if err != nil { break }
	}
	if err == nil { err = system.move_new_folder(stage, target) }
	if err == nil { return {} }

	// Only the paths made here, so nothing of another program goes away.
	answer := project_failure(err)
	#reverse for path in made {
		if remove_err := system.remove(path); remove_err != nil && remove_err != .Not_Exist { answer.left = stage }
	}
	return answer
}

@(private = "file")
project_failure :: proc(err: system.Error) -> Project_Answer {
	return {problem = .Write_Failed, why = strings.clone(system.error_string(err), context.temp_allocator)}
}

// The relative path from the project to the engine, with /. Roc refuses an
// absolute path to a platform. The real paths count, because the system reads
// .. from the real folder and not from a link to it.
@(private = "file")
project_engine_path :: proc(parent, last, engine: string) -> (path: string, ok: bool) {
	from, from_err := system.get_absolute_path(parent, context.temp_allocator)
	to, to_err := system.get_absolute_path(engine, context.temp_allocator)
	if from_err != nil || to_err != nil { return "", false }
	from = strings.trim_right(from, "/\\\x00")
	relative, err := system.get_relative_path(fmt.tprintf("%v/%v", from, last), strings.trim_right(to, "\x00"), context.temp_allocator)
	if err != nil { return "", false }
	if person_system() == .Windows { relative, _ = strings.replace_all(relative, `\`, "/", context.temp_allocator) }
	return relative, !strings.contains_any(relative, `"\$`)
}

// Each URL of a package that the engine has becomes the path of that package. A
// URL ends in <package>-<hash>.tar.zst.
@(private = "file")
project_local_urls :: proc(source, engine, engine_path: string) -> string {
	START :: `"https://`
	END :: `.tar.zst"`
	out := strings.builder_make(context.temp_allocator)
	rest := source
	for {
		start := strings.index(rest, START)
		if start < 0 { break }
		end := strings.index_byte(rest[start + 1:], '"')
		if end < 0 { break }
		url := rest[start:start + end + 2]
		strings.write_string(&out, rest[:start])
		rest = rest[start + len(url):]
		package_path := ""
		if strings.has_suffix(url, END) {
			base := url[strings.last_index_byte(url, '/') + 1:]
			name := base[:max(strings.last_index_byte(base, '-'), 0)]
			package_path = "platform/main.roc" if name == "platform" else fmt.tprintf("packages/%v/main.roc", name)
		}
		if package_path != "" && system.is_file(fmt.tprintf("%v/%v", engine, package_path)) {
			fmt.sbprintf(&out, `"%v/%v"`, engine_path, package_path)
		} else {
			strings.write_string(&out, url)
		}
	}
	strings.write_string(&out, rest)
	return strings.to_string(out)
}
