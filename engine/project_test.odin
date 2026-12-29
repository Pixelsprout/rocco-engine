#+test
package engine

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

PROJECT_TEST_HEADER :: `app [init] {
	mesh: "https://example.com/v1/mesh-Ab1.tar.zst",
	other: "https://example.com/v1/other-Cd2.tar.zst",
	pf: platform "https://example.com/v1/platform-Ef3.tar.zst",
}
`

Fake_Project_Answer :: struct {
	folder: string,
	tag:    Project_Answer_Tag,
	failed: Project_Failure_Tag,
	why:    string,
	left:   string,
}

// With engine "", the project keeps the URLs of the Template.
fake_make_project :: proc(folder, name: string, engine := "") -> Command {
	command := Command{tag = .MakeProject, payload = {make_project = {folder = roc_str_from_slice(folder), name = roc_str_from_slice(name), engine = {tag = .Released}}}}
	if engine != "" {
		command.payload.make_project.engine = {tag = .Local, payload = {local = roc_str_from_slice(engine)}}
	}
	return command
}

// An app with a Template, an engine copy, and folders to refuse.
project_test_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["app/template/main.roc"] = transmute([]u8)string(PROJECT_TEST_HEADER + `title = "{{project_name}}"` + "\n")
	files["app/template/README.md"] = transmute([]u8)string("# {{project_name}}\n")
	files["app/template/run.command"] = transmute([]u8)string("no")
	files["app/template/.hidden"] = transmute([]u8)string("no")
	files["app/template/notes/a.roc"] = transmute([]u8)string("no")
	files["app/template/assets/.DS_Store"] = transmute([]u8)string("no")
	files["app/template/assets/prefabs/start.json"] = transmute([]u8)string("{{project_name}}")
	files["engine copy/platform/main.roc"] = {}
	files["engine copy/packages/mesh/main.roc"] = {}
	files["games/full/a.txt"] = transmute([]u8)string("mine")
	files["games/file"] = transmute([]u8)string("mine")
	dir := temp_assets_dir(t, files)
	testing.expect_value(t, os.make_directory(fmt.tprintf("%v/games/empty", dir)), nil)
	return dir
}

// Each path under dir with the text of its file, sorted.
project_test_tree :: proc(dir: string) -> string {
	lines := make([dynamic]string, context.temp_allocator)
	project_test_walk(&lines, dir, "")
	slice.sort(lines[:])
	return strings.join(lines[:], "\n", context.temp_allocator)
}

project_test_walk :: proc(lines: ^[dynamic]string, dir, at: string) {
	entries, _ := os.read_all_directory_by_path(fmt.tprintf("%v/%v", dir, at), context.temp_allocator)
	for entry in entries {
		path := fmt.tprintf("%v/%v", at, entry.name)
		if entry.type == .Directory {
			append(lines, fmt.tprintf("%v/", path))
			project_test_walk(lines, dir, path)
			continue
		}
		data, _ := os.read_entire_file(fmt.tprintf("%v%v", dir, path), context.temp_allocator)
		append(lines, fmt.tprintf("%v %q", path, string(data)))
	}
}

// Runs the Commands in one step and gives the answers of the next step.
project_test_run :: proc(t: ^testing.T, dir: string, commands: ..Command) -> []Fake_Project_Answer {
	s: State
	fake_host_init(&s, mode = .Lockstep, assets_dir = fmt.tprintf("%v/app", dir))
	defer fake_host_destroy(&s)
	g_fake.next_commands = commands
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	answers := g_fake.projects
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, len(g_fake.projects), 0)
	return answers
}

@(test)
test_a_new_project_is_a_filled_copy_of_the_template :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := project_test_dir(t)
	defer os.remove_all(dir)
	made := fmt.tprintf("%v/games/Pip's é", dir)
	empty := fmt.tprintf("%v/games/empty", dir)

	answers := project_test_run(t, dir, fake_make_project(made, "Pip's é"), fake_make_project(empty, "B"))

	if testing.expect_value(t, len(answers), 2) {
		testing.expect_value(t, answers[0], Fake_Project_Answer{folder = made, tag = .Made})
		testing.expect_value(t, answers[1], Fake_Project_Answer{folder = empty, tag = .Made})
	}
	want := strings.concatenate({`/README.md "# Pip's é\n"`, "\n/assets/\n/assets/prefabs/\n", `/assets/prefabs/start.json "{{project_name}}"`, "\n", fmt.tprintf("/main.roc %q", PROJECT_TEST_HEADER + `title = "Pip's é"` + "\n")}, context.temp_allocator)
	testing.expect_value(t, project_test_tree(made), want)
	testing.expect_value(t, strings.contains(project_test_tree(empty), `title = \"B\"`), true)
	names := project_test_tree(fmt.tprintf("%v/games", dir))
	testing.expectf(t, !strings.contains(names, ".rocco-new"), "%v", names)
}

@(test)
test_a_local_engine_gives_its_paths_to_the_header :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := project_test_dir(t)
	defer os.remove_all(dir)

	answers := project_test_run(t, dir, fake_make_project(fmt.tprintf("%v/games/orchard", dir), "Orchard", engine = fmt.tprintf("%v/engine copy", dir)))

	if testing.expect_value(t, len(answers), 1) { testing.expect_value(t, answers[0].tag, Project_Answer_Tag.Made) }
	source, _ := os.read_entire_file(fmt.tprintf("%v/games/orchard/main.roc", dir), context.temp_allocator)
	testing.expect_value(t, string(source), `app [init] {
	mesh: "../../engine copy/packages/mesh/main.roc",
	other: "https://example.com/v1/other-Cd2.tar.zst",
	pf: platform "../../engine copy/platform/main.roc",
}
title = "Orchard"
`)
}

@(test)
test_a_refused_project_changes_no_file :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := project_test_dir(t)
	defer os.remove_all(dir)
	games := fmt.tprintf("%v/games", dir)
	before := project_test_tree(dir)
	at :: proc(folder, name: string) -> string {return fmt.tprintf("%v/%v", folder, name)}
	cases := []struct {
		command: Command,
		failed:  Project_Failure_Tag,
	} {
		{fake_make_project(at(games, "full"), "A"), .NotEmpty},
		{fake_make_project(at(games, "file"), "A"), .NotEmpty},
		{fake_make_project(at(games, "none/a"), "A"), .NoParent},
		{fake_make_project(at(games, "file/a"), "A"), .NoParent},
		{fake_make_project("a", "A"), .BadFolder},
		{fake_make_project(at(games, ".."), "A"), .BadFolder},
		{fake_make_project(at(games, "a"), `A"`), .BadName},
		{fake_make_project(at(games, "a"), "A", engine = "engine copy"), .NoEngine},
		{fake_make_project(at(games, "a"), "A", engine = games), .NoEngine},
	}
	commands := make([]Command, len(cases), context.temp_allocator)
	for c, i in cases { commands[i] = c.command }

	answers := project_test_run(t, dir, ..commands)

	if testing.expect_value(t, len(answers), len(cases)) {
		for c, i in cases {
			testing.expectf(t, answers[i].tag == .Failed && answers[i].failed == c.failed, "%v: %v, not %v", answers[i].folder, answers[i].failed, c.failed)
		}
	}
	testing.expect_value(t, project_test_tree(dir), before)
}

@(test)
test_an_app_with_no_template_makes_no_project :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := project_test_dir(t)
	defer os.remove_all(dir)
	testing.expect_value(t, os.remove(fmt.tprintf("%v/app/template/main.roc", dir)), nil)
	before := project_test_tree(dir)

	answers := project_test_run(t, dir, fake_make_project(fmt.tprintf("%v/games/a", dir), "A"))

	if testing.expect_value(t, len(answers), 1) { testing.expect_value(t, answers[0].failed, Project_Failure_Tag.NoTemplate) }
	testing.expect_value(t, project_test_tree(dir), before)
}

@(test)
test_a_copy_that_stops_half_way_leaves_nothing :: proc(t: ^testing.T) {
	dir := project_test_dir(t)
	defer free_all(context.temp_allocator)
	defer os.remove_all(dir)
	before := project_test_tree(dir)
	// The second main.roc is there already, so its write fails.
	entries := []Template_Entry{{path = "main.roc"}, {path = "assets", folder = true}, {path = "assets/a.png"}, {path = "main.roc"}}

	answer := project_write(fmt.tprintf("%v/games/", dir), fmt.tprintf("%v/games/empty", dir), entries)

	testing.expect_value(t, answer.problem, Project_Problem.Write_Failed)
	testing.expect_value(t, answer.left, "")
	testing.expect_value(t, project_test_tree(dir), before)
}

// Windows needs a right to make a link, and only a superuser writes into a
// folder that has no write permission.
@(test)
test_a_project_follows_no_link_and_leaves_nothing_after_a_failure :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		roc_heap_test_begin()
		defer roc_heap_test_end()
		defer free_all(context.temp_allocator)
		dir := project_test_dir(t)
		defer os.remove_all(dir)
		games := fmt.tprintf("%v/games", dir)
		link := fmt.tprintf("%v/link", games)
		testing.expect_value(t, os.symlink(fmt.tprintf("%v/empty", games), link), nil)
		testing.expect_value(t, os.symlink(fmt.tprintf("%v/full", games), fmt.tprintf("%v/app/template/assets/out", dir)), nil)
		testing.expect_value(t, os.symlink(fmt.tprintf("%v/file", games), fmt.tprintf("%v/app/template/more.roc", dir)), nil)
		locked := fmt.tprintf("%v/locked", dir)
		testing.expect_value(t, os.make_directory(locked), nil)
		testing.expect_value(t, os.chmod(locked, {.Read_User, .Execute_User}), nil)
		defer os.chmod(locked, os.perm(0o755))

		answers := project_test_run(t, dir, fake_make_project(link, "A"), fake_make_project(fmt.tprintf("%v/a", locked), "A"), fake_make_project(fmt.tprintf("%v/a", games), "A"))

		if !testing.expect_value(t, len(answers), 3) { return }
		testing.expect_value(t, answers[0].failed, Project_Failure_Tag.NotEmpty)
		testing.expect_value(t, project_test_tree(fmt.tprintf("%v/empty", games)), "")
		if os.get_uid() != 0 {
			testing.expect_value(t, answers[1].failed, Project_Failure_Tag.WriteFailed)
			testing.expect(t, answers[1].why != "" && answers[1].left == "")
			testing.expect_value(t, project_test_tree(locked), "")
		}
		testing.expect_value(t, answers[2].tag, Project_Answer_Tag.Made)
		copied := project_test_tree(fmt.tprintf("%v/a", games))
		testing.expectf(t, !strings.contains(copied, "/assets/out") && !strings.contains(copied, "more.roc"), "%v", copied)
	}
}

@(test)
test_a_project_name_fits_in_a_roc_string :: proc(t: ^testing.T) {
	for name in ([]string{"Orchard", "Pip's 2nd game", "Été", "a/b", "con", strings.repeat("a", 64, context.temp_allocator)}) {
		testing.expectf(t, project_name_ok(name), "%q", name)
	}
	for name in ([]string{"", "  ", `a"b`, `a\b`, "${a}", "a\nb", "a\x00", "a\x7f", strings.repeat("a", 65, context.temp_allocator)}) {
		testing.expectf(t, !project_name_ok(name), "%q", name)
	}
	free_all(context.temp_allocator)
}

@(test)
test_a_project_folder_has_a_name_for_every_system :: proc(t: ^testing.T) {
	for folder in ([]string{"/orchard", "/games/my game", "/games/v1.2", "/games/Été", "/games/console", "/games/com10", "/.hidden/a", "/games/a b"}) {
		testing.expectf(t, project_folder_ok(folder, .MacOS), "%q", folder)
	}
	for folder in ([]string{"", "/", "games", "/games/", "/games/.", "/games/..", "/games/.a", "/games/ a", "/games/a ", "/games/a.", `/games/a\b`, "/games/a:b", "/games/a*", "/games/a?", "/games/a|b", "/games/<a>", `/games/"a"`, "/games/a\n", "/games/CON", "/games/nul.txt", "/games/Lpt1", "/games/con .a"}) {
		testing.expectf(t, !project_folder_ok(folder, .MacOS), "%q", folder)
		testing.expectf(t, !project_folder_ok(folder, .Other), "%q", folder)
	}
	for folder in ([]string{`C:\orchard`, `C:\games\orchard`, "C:/games/orchard", `\\server\share\orchard`}) {
		testing.expectf(t, project_folder_ok(folder, .Windows), "%q", folder)
	}
	for folder in ([]string{`C:\`, "C:orchard", `\orchard`, `C:\games\`, `C:\games\a:b`, `C:\games\aux`, `\\?\C:\a`, "/games/a"}) {
		testing.expectf(t, !project_folder_ok(folder, .Windows), "%q", folder)
	}
	free_all(context.temp_allocator)
}
