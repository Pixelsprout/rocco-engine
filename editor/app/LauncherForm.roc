import NewProject
import PanelId
import ProjectPath
import ui.TextField
import ui.Widget

## The form of the launcher: the path of a project to open, or a new project.
## The fields share one TextField, because one of them at a time has an edit.
LauncherForm := [NoForm, Form(Str), New(NewProject.Form)].{

	## The fields to show. `folder` is the path of the new project.
	Shown : [NoForm, Form(TextField.Field), New({ name : TextField.Field, parent : TextField.Field, engine : [Released, Local(TextField.Field)], folder : Str })]

	## The field that a chosen folder goes to.
	Target : [Project, Parent, Copy]

	## A form for a path. With no text, an open one keeps what the person typed.
	for_path : LauncherForm, Str -> LauncherForm
	for_path = |form, text| match form {
		Form(old) if text == "" => Form(old)
		_ => Form(text)
	}

	for_new : LauncherForm, { folder : [NoFolder, Folder(ProjectPath)], newest : [NoProject, Project(ProjectPath)] } -> LauncherForm
	for_new = |form, start| match form {
		New(old) => New(old)
		_ => New(NewProject.start(start))
	}

	with_engine : LauncherForm, [Released, Local] -> LauncherForm
	with_engine = |form, engine| match form {
		New(new) => New({ ..new, engine })
		_ => form
	}

	## The fields that show, in their order.
	fields : LauncherForm, F32 -> List(TextField.Field)
	fields = |form, width| match form {
		NoForm => []
		Form(text) => [{ id: ids.path, text, placeholder: "Paste or type a path", width }]
		New(new) => {
			{ name, parent, copy } = new_fields(new, width)
			[name, parent].concat(if (new.engine == Local) [copy] else [])
		}
	}

	shown : LauncherForm, { width : F32, system : Widget.System } -> Shown
	shown = |form, { width, system }| match form {
		NoForm => NoForm
		Form(text) => Form({ id: ids.path, text, placeholder: "Paste or type a path", width })
		New(new) => {
			{ name, parent, copy } = new_fields(new, width)
			New({ name, parent, engine: if (new.engine == Local) Local(copy) else Released, folder: NewProject.preview(new, system) })
		}
	}

	## The form after an edit. `text_of` gives the text of a field by its id, or
	## the old text of a field that does not show.
	written : LauncherForm, ({ id : U64, old : Str } -> Str) -> LauncherForm
	written = |form, text_of| match form {
		NoForm => NoForm
		Form(old) => Form(text_of({ id: ids.path, old }))
		New(new) => New({ ..new, name: text_of({ id: ids.name, old: new.name }), parent: text_of({ id: ids.parent, old: new.parent }), copy: text_of({ id: ids.copy, old: new.copy }) })
	}

	## The text of the field of a target. `Gone` when another form shows.
	text_at : LauncherForm, Target -> Try(Str, [Gone])
	text_at = |form, target| match (form, target) {
		(Form(text), Project) => Ok(text)
		(New(new), Parent) => Ok(new.parent)
		(New(new), Copy) => Ok(new.copy)
		_ => Err(Gone)
	}

	with_text : LauncherForm, { target : Target, text : Str } -> Try(LauncherForm, [Gone])
	with_text = |form, { target, text }| match (form, target) {
		(Form(_), Project) => Ok(Form(text))
		(New(new), Parent) => Ok(New({ ..new, parent: text }))
		(New(new), Copy) => Ok(New({ ..new, copy: text }))
		_ => Err(Gone)
	}

	target_id : Target -> U64
	target_id = |target| match target {
		Project => ids.path
		Parent => ids.parent
		Copy => ids.copy
	}

	## The id of the field to change.
	field_id : NewProject.Field -> U64
	field_id = |field| match field {
		Name => ids.name
		Parent => ids.parent
		Copy => ids.copy
	}

	field_ids : List(U64)
	field_ids = [ids.path, ids.name, ids.parent, ids.copy]

	is_eq : _
}

ids = PanelId.launcher

new_fields : NewProject.Form, F32 -> { name : TextField.Field, parent : TextField.Field, copy : TextField.Field }
new_fields = |{ name, parent, copy, .. }, width| {
	name: { id: ids.name, text: name, placeholder: "Such as Paper Boats", width },
	parent: { id: ids.parent, text: parent, placeholder: "The folder that gets the new one", width },
	copy: { id: ids.copy, text: copy, placeholder: "The folder of the engine copy", width },
}

## A second ask for a form keeps its text. The other form takes its place, and the field of the engine copy shows only for a local engine.
expect {
	start = { folder: Folder("/work"), newest: NoProject }
	typed = LauncherForm.NoForm.for_new(start).written(|{ id, old }| if (id == ids.name) "Orchard" else old)
	local = typed.for_new(start).with_engine(Local)
	texts = |form| form.fields(100.0).map(|field| field.text)
	([typed, local, local.for_path("")].map(texts), LauncherForm.Form("/a").for_path("") == Form("/a")) == ([["Orchard", "/work"], ["Orchard", "/work", ""], [""]], True)
}
