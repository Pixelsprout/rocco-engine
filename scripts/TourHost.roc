import "../tour/host/tour_glue.c" as tour_glue : Str
import "../engine/roc_platform_abi.odin" as platform_abi : Str
import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stdout
import lib.Text
import RocPatches
import TourWorker
import WebData

## The Tour host: the web host linked with Roc's wasm32 interpreter shim.
## `roc scripts/tools.roc tour` runs it.
TourHost := [].{

	## Writes the Preview folder out: host.html, preview.js, rocco.js, index.js,
	## index.wasm, index.data and index.data.js. It applies the carried Roc
	## patches to the pinned Roc, builds the shim archive with the pinned Zig,
	## runs scripts/web/build-host.sh release (so the normal web host is rebuilt,
	## unchanged), then links the same objects with the shim and
	## tour/host/tour_glue.c. It fails if the Tour host has a memory.grow
	## instruction. odin and emcc must be the pins.
	build! : { out : Path.Path, build_id : Str } => Try({}, _)
	build! = |{ out, build_id }| {
		check_glue_abi({ glue: Path.utf8(glue_path).read_utf8!()?, abi: Path.utf8(abi_path).read_utf8!()? })?
		env = emscripten_env!()?
		shim = build_shim!()?
		Cmd.new("sh").args(["scripts/web/build-host.sh", "release"]).envs(env).call!()?
		if out.exists!()? {
			out.delete_all!()?
		}
		out.create_all!()?
		TourWorker.work.create_all!()?
		link_host!({ shim, out, env })?
		check_no_memory_grow!(out.join("index.wasm"))?
		write_page!({ out, build_id })?
		write_shared_data!(out)
	}

	## The text of a failure of this module, or Err(NotHost) for another failure.
	describe : _ -> Try(Str, [NotHost])
	describe = |problem| match problem {
		NoRocType => Ok("${glue_path} declares no ROC_TYPE")
		NoAbiSize(name) => Ok("${abi_path} asserts no size for ${name}")
		WrongSize({ name, glue_size, abi_size }) => Ok("${name} is ${glue_size} bytes in ${glue_path}, and ${abi_size} bytes on wasm32 in ${abi_path}.")
		NoWasmDis => Ok("wasm-dis is not on PATH. Run the build through scripts/toolchain.sh run.")
		MemoryGrow({ wasm, count }) => Ok("${wasm} has ${count.to_str()} memory.grow instructions. Only emscripten may grow the Tour host memory. Route the allocation to the host heap (memalign).")
		NoBuildIdMarker => Ok("tour/host/preview.js has no \"@BUILD_ID@\" to fill in")
		Differs({ path, first, second }) => Ok("${path} differs between ${first} and ${second}. Every Tour step shares one data file, so give one of them another name.")
		_ => Err(NotHost)
	}
}

host_dir : Path.Path
host_dir = Path.utf8("tour/host")

glue_path = "tour/host/tour_glue.c"

abi_path = "engine/roc_platform_abi.odin"

web_host_objects : Path.Path
web_host_objects = Path.utf8("build/web-host")

shim_archive = "libroc_interpreter_shim_wasm32_freestanding.a"

# The glue posts the game's output to the Tour page before the engine's own call runs.
wrapped = ["roc_dbg", "roc_expect_failed", "roc_crashed"]

EnvVars : List((OsStr, OsStr))

# emscripten fails when EM_CACHE goes through a symlink, such as /tmp on macOS.
emscripten_env! : () => Try(EnvVars, _)
emscripten_env! = || match Env.var_str!("EM_CACHE") {
	Ok(cache) if !cache.is_empty() => {
		real = real_path!(Path.utf8(cache).absolute!()?)?
		Ok([(OsStr.from_str("EM_CACHE"), real.to_os_str())])
	}
	_ => Ok([])
}

# Like Python's os.path.realpath: a part that does not exist yet stays as it is.
real_path! : Path.Path => Try(Path.Path, _)
real_path! = |path| match path.canonicalize!() {
	Ok(real) => Ok(real)
	Err(err) =>
		match (path.parent(), path.filename()) {
			(Ok(parent), Ok(name)) => Ok(real_path!(parent)?.join(name.display()))
			_ => Err(err)
		}
}

# The pinned Roc with the carried patches, applied again only when a patch or the pin changes.
patched_roc! : () => Try(Path.Path, _)
patched_roc! = || {
	tree = TourWorker.work.join("roc")
	var $stamp = RocPatches.pin!("ROC_COMMIT")?
	for name in RocPatches.patches!(RocPatches.patch_dir)? {
		$stamp = "${$stamp}\n${name}\n${RocPatches.patch_dir.join(name).read_utf8!()?}"
	}
	stamp_file = tree.join(".rocco-patches")
	if stamp_file.is_file!() ?? False {
		if stamp_file.read_utf8!()? == $stamp {
			return Ok(tree)
		}
	}
	RocPatches.copy_and_apply!({ roc_src: RocPatches.pinned_roc_source!()?, out: tree, patch_dir: RocPatches.patch_dir })?
	stamp_file.write_utf8!($stamp)?
	Ok(tree)
}

build_shim! : () => Try(Path.Path, _)
build_shim! = || {
	zig = TourWorker.check_zig!()?
	tree = patched_roc!()?.absolute!()?
	# The shim links no LLVM.
	deps = TourWorker.empty_roc_deps!()?
	Stdout.line!("== zig: wasm32 interpreter shim")?
	Cmd.new(OsStr.from_str(zig))
		.args(["build", "tour-shim-wasm32-freestanding", "-Doptimize=ReleaseFast", "-Droc-deps-path=${deps.display()}"].map(OsStr.from_str))
		.cwd(tree)
		.call!()?
	Ok(tree.join("zig-out").join("lib").join(shim_archive))
}

# The emcc reference link of scripts/web/build-host.sh, with the shim and the
# glue defining the six game calls. So no symbol may stay undefined.
link_host! : { shim : Path.Path, out : Path.Path, env : EnvVars } => Try({}, _)
link_host! = |{ shim, out, env }| {
	glue = TourWorker.work.join("tour_glue.o")
	Cmd.new("emcc").args(["-c", "-O2", OsStr.from_str(glue_path), "-o", glue.to_os_str()]).envs(env).call!()?
	objects = ["main", "rocco_web", "engine", "sokol_log", "sokol_gfx", "sokol_app", "sokol_glue", "miniaudio", "stb_image", "bc7"]
		.map(|name| web_host_objects.join("${name}.o").display())
		.append("clay/bindings/odin/clay-odin/wasm/clay.o")
	flags = ["--use-port=emdawnwebgpu", "-lwebsocket.js", "-sDEFAULT_TO_CXX", "-sALLOW_MEMORY_GROWTH=1", "-sSTACK_SIZE=8MB", "-sFORCE_FILESYSTEM=1"]
	Stdout.line!("== emcc: Tour host")?
	Cmd.new("emcc")
		.args(List.join([objects, [glue.display(), shim.display(), "-o", out.join("index.js").display()], flags, wrapped.map(|name| "-Wl,--wrap=${name}")]).map(OsStr.from_str))
		.envs(env)
		.call!()
}

# emscripten grows memory only from JS. A memory.grow in wasm code takes
# pages behind its sbrk, and a later malloc hands the same pages out again.
check_no_memory_grow! : Path.Path => Try({}, _)
check_no_memory_grow! = |wasm| {
	dis = wasm_dis!()?
	text = Cmd.new(OsStr.from_str(dis)).args([wasm.to_os_str()]).output_limit(NoLimit).capture!()?
	count = memory_grow_count(text)
	if (count == 0) Ok({}) else Err(MemoryGrow({ wasm: wasm.display(), count }))
}

# emsdk's wasm-dis (binaryen).
wasm_dis! : () => Try(Str, [NoWasmDis])
wasm_dis! = || {
	if Cmd.check_available!("wasm-dis") {
		return Ok("wasm-dis")
	}
	if !Cmd.check_available!("em-config") {
		return Err(NoWasmDis)
	}
	llvm = Cmd.new("em-config").args(["LLVM_ROOT"]).capture!() ?? ""
	candidate = Path.utf8(llvm.trim()).join("wasm-dis")
	if (candidate.is_file!() ?? False) Ok(candidate.display()) else Err(NoWasmDis)
}

memory_grow_count : Str -> U64
memory_grow_count = |text| text.split_on("memory.grow").len() - 1

write_page! : { out : Path.Path, build_id : Str } => Try({}, _)
write_page! = |{ out, build_id }| {
	host_dir.join("host.html").copy!(out.join("host.html"))?
	Path.utf8("scripts/web/rocco.js").copy!(out.join("rocco.js"))?
	page = fill_build_id({ loader: host_dir.join("preview.js").read_utf8!()?, build_id })?
	out.join("preview.js").write_utf8!(page)
}

fill_build_id : { loader : Str, build_id : Str } -> Try(Str, [NoBuildIdMarker])
fill_build_id = |{ loader, build_id }| {
	marker = "\"@BUILD_ID@\""
	if (loader.contains(marker)) Ok(loader.replace_each(marker, Json.to_str(build_id))) else Err(NoBuildIdMarker)
}

## The assets of one Tutorial step, as FS paths and bytes.
Step : { name : Str, folders : List(WebData.Folder), files : List({ path : Str, bytes : List(U8) }) }

DataFile : { path : Str, bytes : List(U8), step : Str }

# One index.data for every Tour step: the union of the Tutorial steps' assets folders, and their file list.
write_shared_data! : Path.Path => Try({}, _)
write_shared_data! = |out| {
	tutorial = Path.utf8("examples/tutorial")
	var $names = []
	for entry in tutorial.list!()? {
		$names = $names.append(entry.filename()?.display())
	}
	var $steps = []
	for name in Text.sort($names) {
		assets = tutorial.join(name).join("assets")
		if assets.is_dir!() ?? False {
			listed = WebData.asset_files!(assets)?
			var $files = []
			for file in listed.files {
				$files = $files.append({ path: file.path, bytes: file.source.read_bytes!()? })
			}
			$steps = $steps.append({ name, folders: listed.folders, files: $files })
		}
	}
	shared = shared_data($steps)?
	listed = { path: WebData.file_list_path, bytes: WebData.file_list(shared.files.map(|file| file.path)).to_utf8(), step: "" }
	packed = pack_data(shared.files.append(listed))
	out.join("index.data").write_bytes!(packed.data)?
	out.join("index.data.js").write_utf8!(WebData.data_loader({ folders: shared.folders, entries: packed.entries, page: Tour }))
}

# Each folder and each file once, in the order the steps first name them.
shared_data : List(Step) -> Try({ folders : List(WebData.Folder), files : List(DataFile) }, [Differs({ path : Str, first : Str, second : Str })])
shared_data = |steps| {
	var $folders = []
	var $files = []
	for step in steps {
		for folder in step.folders {
			if !$folders.contains(folder) {
				$folders = $folders.append(folder)
			}
		}
		for file in step.files {
			match $files.find_first(|known| known.path == file.path) {
				Ok(known) =>
					if known.bytes != file.bytes {
						return Err(Differs({ path: file.path, first: known.step, second: step.name }))
					}
				Err(NotFound) => {
					$files = $files.append({ path: file.path, bytes: file.bytes, step: step.name })
				}
			}
		}
	}
	Ok({ folders: $folders, files: $files })
}

pack_data : List(DataFile) -> { data : List(U8), entries : List(WebData.Entry) }
pack_data = |files| {
	var $data = []
	var $entries = []
	for file in files {
		start = $data.len()
		$data = $data.concat(file.bytes)
		$entries = $entries.append({ path: file.path, start, end: $data.len() })
	}
	{ data: $data, entries: $entries }
}

# Each ROC_TYPE in the glue must have the wasm32 size that the generated ABI asserts.
check_glue_abi : { glue : Str, abi : Str } -> Try({}, [NoRocType, NoAbiSize(Str), WrongSize({ name : Str, glue_size : Str, abi_size : Str })])
check_glue_abi = |{ glue, abi }| {
	sizes = abi_sizes(abi)
	declared = glue_types(glue)
	if declared.is_empty() {
		return Err(NoRocType)
	}
	for { name, size } in declared {
		want = match sizes.find_first(|entry| entry.name == name) {
			Ok(entry) => entry.size
			Err(NotFound) => return Err(NoAbiSize(name))
		}
		if size != want {
			return Err(WrongSize({ name, glue_size: size, abi_size: want }))
		}
	}
	Ok({})
}

SizedType : { name : Str, size : Str }

# The wasm32 sizes in lines such as
# #assert(size_of(Roc_Str) == (24 when ROC_POINTER_64 else 12)).
abi_sizes : Str -> List(SizedType)
abi_sizes = |abi| {
	var $sizes = []
	for line in abi.split_on("\n") {
		text = line.trim()
		if text.starts_with("#assert(size_of(") {
			match text.drop_prefix("#assert(size_of(").split_first(") == (") {
				Ok(parts) =>
					match parts.after.split_first(" when ROC_POINTER_64 else ") {
						Ok(sizes) if is_number(sizes.before) and text.ends_with("))") and is_number(sizes.after.drop_suffix("))")) => {
							$sizes = $sizes.append({ name: parts.before, size: sizes.after.drop_suffix("))") })
						}
						_ => {}
					}
				Err(NotFound) => {}
			}
		}
	}
	# The glue names the list of bytes Roc_List.
	match $sizes.find_first(|entry| entry.name == "Roc_List(u8)") {
		Ok(entry) => $sizes.append({ name: "Roc_List", size: entry.size })
		Err(NotFound) => $sizes
	}
}

# The sizes in lines such as ROC_TYPE(Roc_View, 228);
glue_types : Str -> List(SizedType)
glue_types = |glue| {
	var $types = []
	for line in glue.split_on("\n") {
		if line.starts_with("ROC_TYPE(") {
			match line.drop_prefix("ROC_TYPE(").split_first(");") {
				Ok(call) =>
					match call.before.split_first(", ") {
						Ok({ before, after }) if is_word(before) and is_number(after) => {
							$types = $types.append({ name: before, size: after })
						}
						_ => {}
					}
				Err(NotFound) => {}
			}
		}
	}
	$types
}

is_number : Str -> Bool
is_number = |text| {
	bytes = text.to_utf8()
	!bytes.is_empty() and bytes.all(|byte| byte >= '0' and byte <= '9')
}

is_word : Str -> Bool
is_word = |text| {
	bytes = text.to_utf8()
	!bytes.is_empty() and bytes.all(|byte| (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or byte == '_')
}

## The glue types have the wasm32 sizes of the generated ABI.
expect check_glue_abi({ glue: tour_glue, abi: platform_abi }) == Ok({})

## A glue type with another size fails.
expect {
	changed = tour_glue.replace_first("ROC_TYPE(Roc_View, 240)", "ROC_TYPE(Roc_View, 200)")
	actual = [
		tour_glue.contains("ROC_TYPE(Roc_View, 240)"),
		check_glue_abi({ glue: changed, abi: platform_abi }) == Err(WrongSize({ name: "Roc_View", glue_size: "200", abi_size: "240" })),
		check_glue_abi({ glue: "int x;\n", abi: platform_abi }) == Err(NoRocType),
		check_glue_abi({ glue: "ROC_TYPE(Roc_Nope, 4);\n", abi: platform_abi }) == Err(NoAbiSize("Roc_Nope")),
	]
	actual == [True, True, True, True]
}

## The ABI sizes are the wasm32 ones, and Roc_List takes the size of Roc_List(u8).
expect {
	abi = "#assert(size_of(Roc_List(u8)) == (24 when ROC_POINTER_64 else 12))\r\n#assert(size_of(uint) == size_of(uintptr))\n"
	abi_sizes(abi) == [{ name: "Roc_List(u8)", size: "12" }, { name: "Roc_List", size: "12" }]
}

## wasm-dis text with a memory.grow fails the check, and text with none passes.
expect {
	grows =
		\\(func $0
		\\ (drop
		\\  (memory.grow
		\\   (i32.const 1)
		\\  )
		\\ )
		\\)
	still =
		\\(func $0
		\\ (drop
		\\  (i32.const 1)
		\\ )
		\\)
	[memory_grow_count(grows), memory_grow_count(still)] == [1, 0]
}

## The Preview loader gets the build id as a JS string, and a loader without the marker fails.
expect {
	actual = [
		fill_build_id({ loader: "var BUILD_ID = \"@BUILD_ID@\";", build_id: "v0.14.1-44-gabc1234-dirty" }),
		fill_build_id({ loader: "var BUILD_ID = 1;", build_id: "v1" }),
	]
	actual == [Ok("var BUILD_ID = \"v0.14.1-44-gabc1234-dirty\";"), Err(NoBuildIdMarker)]
}

two_steps = [
	{ name: "02-character", folders: [{ parent: "/", name: "assets" }, { parent: "/assets", name: "meshes" }], files: [{ path: "/assets/meshes/pip.glb", bytes: "PIP".to_utf8() }] },
	{
		name: "08-sound",
		folders: [{ parent: "/", name: "assets" }, { parent: "/assets", name: "meshes" }, { parent: "/assets", name: "sound" }],
		files: [{ path: "/assets/meshes/pip.glb", bytes: "PIP".to_utf8() }, { path: "/assets/sound/blip.wav", bytes: "BLIP".to_utf8() }],
	},
]

## One data file holds the assets of every Tutorial step once.
expect {
	actual = shared_data(two_steps).map_ok(
		|shared| {
			packed = pack_data(shared.files)
			{ folders: shared.folders, data: packed.data, entries: packed.entries }
		},
	)
	expected = {
		folders: [{ parent: "/", name: "assets" }, { parent: "/assets", name: "meshes" }, { parent: "/assets", name: "sound" }],
		data: "PIPBLIP".to_utf8(),
		entries: [{ path: "/assets/meshes/pip.glb", start: 0, end: 3 }, { path: "/assets/sound/blip.wav", start: 3, end: 7 }],
	}
	actual == Ok(expected)
}

## Two steps with different bytes under one name fail.
expect {
	changed = two_steps.append({ name: "10-animation", folders: [], files: [{ path: "/assets/meshes/pip.glb", bytes: "NEW".to_utf8() }] })
	shared_data(changed).map_ok(|_| {}) == Err(Differs({ path: "/assets/meshes/pip.glb", first: "02-character", second: "10-animation" }))
}
