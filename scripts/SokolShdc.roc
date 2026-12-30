import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stdout

SokolShdc := [].{

	## The sokol-shdc to run: ROCCO_SHDC when it is set, else sokol-shdc on
	## PATH, else the pinned one in the user's cache. The shader tool downloads
	## that one the first time.
	find! : { python : Str } => [Compiler(Str), NoCompiler]
	find! = |{ python }| match Env.var_str!(OsStr.from_str("ROCCO_SHDC")) {
		Ok(path) if !path.is_empty() => Compiler(path)
		_unset =>
			if Cmd.check_available!("sokol-shdc") {
				Compiler("sokol-shdc")
			} else {
				match Cmd.new(OsStr.from_str(python)).args(["platform/shader-tools/build.py", "--install", "--print-compiler"]).capture!() {
					Ok(path) => Compiler(path.trim())
					Err(_) => NoCompiler
				}
			}
	}

	## Regenerates engine/shader_basic.odin with compact GL storage bindings,
	## engine/shader_particles.odin, engine/shader_debug_lines.odin,
	## engine/shader_impostor_bake.odin, and the default impostor package.
	## On a failure all generated files keep their
	## old bytes.
	build! : Str => Try({}, _)
	build! = |shdc| {
		var $before = []
		for name in outputs {
			path = Path.utf8(name)
			$before = $before.append({ path, bytes: path.read_bytes!()? })
		}
		match generate!(shdc) {
			Ok(compacted) => Path.utf8(basic.output).write_utf8!(compacted)
			Err(problem) => {
				for { path, bytes } in $before {
					path.write_bytes!(bytes)?
				}
				Err(problem)
			}
		}
	}
}

Shader : { input : Str, output : Str }

basic : Shader
basic = { input: "engine/shaders/basic.glsl", output: "engine/shader_basic.odin" }

particles : Shader
particles = { input: "engine/shaders/particles.glsl", output: "engine/shader_particles.odin" }

debug_lines : Shader
debug_lines = { input: "engine/shaders/debug_lines.glsl", output: "engine/shader_debug_lines.odin" }

impostor : Shader
impostor = { input: "engine/shaders/impostor_bake.glsl", output: "engine/shader_impostor_bake.odin" }

default_impostor = "engine/shaders/impostor-default.shaderpack"

outputs : List(Str)
outputs = [basic, particles, debug_lines, impostor].map(|shader| shader.output).append(default_impostor)

shdc_args : Shader -> List(Str)
shdc_args = |shader| ["-i", shader.input, "-o", shader.output, "-l", "metal_macos:glsl430:hlsl5:wgsl", "-f", "sokol_odin"]

# Gives the compacted basic shader text. The caller writes it, so a failure
# here leaves nothing half written.
generate! : Str => Try(Str, _)
generate! = |shdc| {
	Cmd.new("python3").args(["platform/shader-tools/build.py", "--engine-impostor", default_impostor, "--shdc", shdc].map(OsStr.from_str)).call!()?
	run_shdc!(shdc, basic)?
	text = Path.utf8(basic.output).read_utf8!()?
	compacted = compact_odin(text) ? |problem| Failed("${basic.output}: ${describe(problem)}")
	run_shdc!(shdc, particles)?
	run_shdc!(shdc, debug_lines)?
	run_shdc!(shdc, impostor)?
	Ok(compacted)
}

run_shdc! : Str, Shader => Try({}, _)
run_shdc! = |shdc, shader| {
	args = shdc_args(shader)
	Stdout.line!("== ${shdc} ${Str.join_with(args, " ")}")?
	match Cmd.new(OsStr.from_str(shdc)).args(args.map(OsStr.from_str)).call!() {
		Ok({}) => Ok({})
		Err(BadExitStatus(_)) => Err(Failed("sokol-shdc failed on ${shader.input}"))
		Err(other) => Err(other)
	}
}

describe : _ -> Str
describe = |problem| match problem {
	StorageDeclarations({ name, found }) => "${name}: expected one GL storage declaration, found ${found.to_str()}"
	ClusteredSources(found) => "expected ${U64.to_str(clustered_sources)} clustered GL sources, found ${found.to_str()}"
	ReflectedBindings({ name, found }) => "${name}: expected ${U64.to_str(reflected_per_storage)} reflected GL bindings, found ${found.to_str()}"
	BadGlEncoding(name) => "${name}: unexpected GL source encoding"
}

Storage : { name : Str, logical : U64, compact : U64 }

# The engine declares these storage buffers at logical bindings 12 to 14.
# Portable GL has only a few storage slots, so the GL sources use 0 to 2.
storages : List(Storage)
storages = [
	{ name: "engine_points", logical: 12, compact: 0 },
	{ name: "engine_clusters", logical: 13, compact: 1 },
	{ name: "engine_indices", logical: 14, compact: 2 },
]

declaration : Storage, U64 -> Str
declaration = |storage, binding| "layout(binding = ${binding.to_str()}, std430) readonly buffer ${storage.name}"

count : Str, Str -> U64
count = |text, part| text.split_on(part).len() - 1

compact_source : Str -> Try(Str, [StorageDeclarations({ name : Str, found : U64 })])
compact_source = |source| {
	var $compacted = source
	for storage in storages {
		logical = declaration(storage, storage.logical)
		found = count($compacted, logical)
		if found != 1 {
			return Err(StorageDeclarations({ name: storage.name, found }))
		}
		$compacted = $compacted.replace_each(logical, declaration(storage, storage.compact))
	}
	Ok($compacted)
}

# Three GL sources in basic.glsl read the light clusters, and eight programs
# reflect each storage buffer.
clustered_sources : U64
clustered_sources = 3

reflected_per_storage : U64
reflected_per_storage = 8

GlArray : { name : Str, size : U64, rows : List(Str) }

# sokol-shdc stores each GL source as a NUL-terminated byte array of hex rows.
compact_odin : Str -> Try(Str, _)
compact_odin = |text| {
	var $lines = []
	var $open = Closed
	var $changed = 0
	# sokol-shdc can write CRLF on Windows. The committed file is LF.
	for line in text.replace_each("\r\n", "\n").split_on("\n") {
		match $open {
			Closed =>
				match gl_array_header(line) {
					Ok({ name, size }) => {
						$open = Open({ name, size, rows: [] })
					}
					Err(NotGlArray) => {
						$lines = $lines.append(line)
					}
				}
			Open(array) =>
				if line == "}" {
					source = gl_source(array)?
					if source.contains("readonly buffer engine_points") {
						compacted = compact_source(source)?
						$lines = $lines.concat(gl_array_lines(array.name, compacted))
						$changed = $changed + 1
					} else {
						$lines = List.join([$lines, ["${array.name} := [${array.size.to_str()}]u8 {"], array.rows, ["}"]])
					}
					$open = Closed
				} else {
					$open = Open({ ..array, rows: array.rows.append(line) })
				}
		}
	}
	match $open {
		Open(array) => return Err(BadGlEncoding(array.name))
		Closed => {}
	}
	if $changed != clustered_sources {
		return Err(ClusteredSources($changed))
	}
	var $compacted = Str.join_with($lines, "\n")
	for storage in storages {
		reflected = "desc.views[${storage.logical.to_str()}].storage_buffer.glsl_binding_n = "
		logical = "${reflected}${storage.logical.to_str()}\n"
		found = count($compacted, logical)
		if found != reflected_per_storage {
			return Err(ReflectedBindings({ name: storage.name, found }))
		}
		$compacted = $compacted
			.replace_each(logical, "${reflected}${storage.compact.to_str()}\n")
			.replace_each(declaration(storage, storage.logical), declaration(storage, storage.compact))
	}
	Ok($compacted)
}

# A header line reads `fs_source_glsl430 := [10635]u8 {`.
gl_array_header : Str -> Try({ name : Str, size : U64 }, [NotGlArray])
gl_array_header = |line| {
	parts = line.split_first(" := [") ? |NotFound| NotGlArray
	if !parts.before.ends_with("_source_glsl430") or !parts.after.ends_with("]u8 {") {
		return Err(NotGlArray)
	}
	size = U64.from_str(parts.after.drop_suffix("]u8 {")) ? |_| NotGlArray
	Ok({ name: parts.before, size })
}

gl_source : GlArray -> Try(Str, [BadGlEncoding(Str)])
gl_source = |array| {
	bad = BadGlEncoding(array.name)
	bytes = array.rows.join_map(|row| row.trim().split_on(",").drop_if(Str.is_empty)).map_try(hex_byte) ? |_| bad
	if bytes.len() != array.size or bytes.last() != Ok(0) {
		return Err(bad)
	}
	Ok(Str.from_utf8(bytes.drop_last(1)) ? |_| bad)
}

hex_byte : Str -> Try(U8, [NotHex])
hex_byte = |token| match token.to_utf8() {
	['0', 'x', high, low] => Ok(hex_digit(high)? * 16 + hex_digit(low)?)
	_ => Err(NotHex)
}

hex_digit : U8 -> Try(U8, [NotHex])
hex_digit = |char| {
	if char >= '0' and char <= '9' {
		Ok(char - '0')
	} else if char >= 'a' and char <= 'f' {
		Ok(char - 'a' + 10)
	} else {
		Err(NotHex)
	}
}

gl_array_lines : Str, Str -> List(Str)
gl_array_lines = |name, source| {
	bytes = source.to_utf8().append(0)
	rows = bytes.chunks_of(16).map(
		|chunk| {
			row = chunk.fold("    ".to_utf8(), |text, byte| text.concat(['0', 'x', hex_char(byte // 16), hex_char(byte % 16), ',']))
			match Str.from_utf8(row) {
				Ok(ascii) => ascii
				Err(_) => crash "SokolShdc.gl_array_lines: a hex row is not ASCII"
			}
		},
	)
	List.join([["${name} := [${bytes.len().to_str()}]u8 {"], rows, ["}"]])
}

hex_char : U8 -> U8
hex_char = |digit| if (digit < 10) '0' + digit else 'a' + digit - 10

## sokol-shdc writes every backend the engine runs on, WGSL included.
expect shdc_args(particles) == ["-i", "engine/shaders/particles.glsl", "-o", "engine/shader_particles.odin", "-l", "metal_macos:glsl430:hlsl5:wgsl", "-f", "sokol_odin"]

## Each storage block moves from its logical binding to its compact one, and
## a sampled texture at a logical number keeps it.
expect {
	source =
		\\layout(binding = 12, std430) readonly buffer engine_points {};
		\\layout(binding = 13, std430) readonly buffer engine_clusters {};
		\\layout(binding = 14, std430) readonly buffer engine_indices {};
		\\layout(binding = 12) uniform sampler2D image;
	expected =
		\\layout(binding = 0, std430) readonly buffer engine_points {};
		\\layout(binding = 1, std430) readonly buffer engine_clusters {};
		\\layout(binding = 2, std430) readonly buffer engine_indices {};
		\\layout(binding = 12) uniform sampler2D image;
	compact_source(source) == Ok(expected)
}

## A source without the storage blocks is refused.
expect compact_source("") == Err(StorageDeclarations({ name: "engine_points", found: 0 }))

## A storage block declared twice is refused.
expect {
	twice = "layout(binding = 12, std430) readonly buffer engine_points {};".repeat(2)
	compact_source(twice) == Err(StorageDeclarations({ name: "engine_points", found: 2 }))
}

# The shape of a sokol-shdc Odin file: the GLSL in a comment, three
# clustered GL sources, one other GL source and the reflected bindings.
odin_fixture : { comment : Str, clustered : Str, reflected : List(Str) } -> Str
odin_fixture = |{ comment, clustered, reflected }| {
	sources = ["vs", "fs", "mask_fs"].map(|name| "${name}_source_glsl430 := ${clustered}")
	other =
		\\blit_fs_source_glsl430 := [15]u8 {
		\\    0x76,0x6f,0x69,0x64,0x20,0x6d,0x61,0x69,0x6e,0x28,0x29,0x20,0x7b,0x7d,0x00,
		\\}
	reflections = [12, 13, 14].join_map(|slot| List.repeat("        desc.views[${U64.to_str(slot)}].storage_buffer.glsl_binding_n = ${reflected.get(slot - 12) ?? ""}", 8))
	lines = List.join([["package engine", "/*", comment, "*/"], sources, [other], reflections])
	"${Str.join_with(lines, "\n")}\n"
}

logical_declarations =
	\\layout(binding = 12, std430) readonly buffer engine_points {};
	\\layout(binding = 13, std430) readonly buffer engine_clusters {};
	\\layout(binding = 14, std430) readonly buffer engine_indices {};

logical_fixture : Str
logical_fixture = odin_fixture({
	comment: logical_declarations,
	clustered: \\[192]u8 {
		\\    0x6c,0x61,0x79,0x6f,0x75,0x74,0x28,0x62,0x69,0x6e,0x64,0x69,0x6e,0x67,0x20,0x3d,
		\\    0x20,0x31,0x32,0x2c,0x20,0x73,0x74,0x64,0x34,0x33,0x30,0x29,0x20,0x72,0x65,0x61,
		\\    0x64,0x6f,0x6e,0x6c,0x79,0x20,0x62,0x75,0x66,0x66,0x65,0x72,0x20,0x65,0x6e,0x67,
		\\    0x69,0x6e,0x65,0x5f,0x70,0x6f,0x69,0x6e,0x74,0x73,0x20,0x7b,0x7d,0x3b,0x0a,0x6c,
		\\    0x61,0x79,0x6f,0x75,0x74,0x28,0x62,0x69,0x6e,0x64,0x69,0x6e,0x67,0x20,0x3d,0x20,
		\\    0x31,0x33,0x2c,0x20,0x73,0x74,0x64,0x34,0x33,0x30,0x29,0x20,0x72,0x65,0x61,0x64,
		\\    0x6f,0x6e,0x6c,0x79,0x20,0x62,0x75,0x66,0x66,0x65,0x72,0x20,0x65,0x6e,0x67,0x69,
		\\    0x6e,0x65,0x5f,0x63,0x6c,0x75,0x73,0x74,0x65,0x72,0x73,0x20,0x7b,0x7d,0x3b,0x0a,
		\\    0x6c,0x61,0x79,0x6f,0x75,0x74,0x28,0x62,0x69,0x6e,0x64,0x69,0x6e,0x67,0x20,0x3d,
		\\    0x20,0x31,0x34,0x2c,0x20,0x73,0x74,0x64,0x34,0x33,0x30,0x29,0x20,0x72,0x65,0x61,
		\\    0x64,0x6f,0x6e,0x6c,0x79,0x20,0x62,0x75,0x66,0x66,0x65,0x72,0x20,0x65,0x6e,0x67,
		\\    0x69,0x6e,0x65,0x5f,0x69,0x6e,0x64,0x69,0x63,0x65,0x73,0x20,0x7b,0x7d,0x3b,0x00,
		\\}
	,
	reflected: ["12", "13", "14"],
})

compact_fixture : Str
compact_fixture = odin_fixture({
	comment: \\layout(binding = 0, std430) readonly buffer engine_points {};
		\\layout(binding = 1, std430) readonly buffer engine_clusters {};
		\\layout(binding = 2, std430) readonly buffer engine_indices {};
	,
	clustered: \\[189]u8 {
		\\    0x6c,0x61,0x79,0x6f,0x75,0x74,0x28,0x62,0x69,0x6e,0x64,0x69,0x6e,0x67,0x20,0x3d,
		\\    0x20,0x30,0x2c,0x20,0x73,0x74,0x64,0x34,0x33,0x30,0x29,0x20,0x72,0x65,0x61,0x64,
		\\    0x6f,0x6e,0x6c,0x79,0x20,0x62,0x75,0x66,0x66,0x65,0x72,0x20,0x65,0x6e,0x67,0x69,
		\\    0x6e,0x65,0x5f,0x70,0x6f,0x69,0x6e,0x74,0x73,0x20,0x7b,0x7d,0x3b,0x0a,0x6c,0x61,
		\\    0x79,0x6f,0x75,0x74,0x28,0x62,0x69,0x6e,0x64,0x69,0x6e,0x67,0x20,0x3d,0x20,0x31,
		\\    0x2c,0x20,0x73,0x74,0x64,0x34,0x33,0x30,0x29,0x20,0x72,0x65,0x61,0x64,0x6f,0x6e,
		\\    0x6c,0x79,0x20,0x62,0x75,0x66,0x66,0x65,0x72,0x20,0x65,0x6e,0x67,0x69,0x6e,0x65,
		\\    0x5f,0x63,0x6c,0x75,0x73,0x74,0x65,0x72,0x73,0x20,0x7b,0x7d,0x3b,0x0a,0x6c,0x61,
		\\    0x79,0x6f,0x75,0x74,0x28,0x62,0x69,0x6e,0x64,0x69,0x6e,0x67,0x20,0x3d,0x20,0x32,
		\\    0x2c,0x20,0x73,0x74,0x64,0x34,0x33,0x30,0x29,0x20,0x72,0x65,0x61,0x64,0x6f,0x6e,
		\\    0x6c,0x79,0x20,0x62,0x75,0x66,0x66,0x65,0x72,0x20,0x65,0x6e,0x67,0x69,0x6e,0x65,
		\\    0x5f,0x69,0x6e,0x64,0x69,0x63,0x65,0x73,0x20,0x7b,0x7d,0x3b,0x00,
		\\}
	,
	reflected: ["0", "1", "2"],
})

## The clustered GL sources, their reflected bindings and the commented GLSL
## all move to the compact slots. Other GL sources stay as they are.
expect compact_odin(logical_fixture) == Ok(compact_fixture)

## A file with CRLF line ends gives the same LF output.
expect compact_odin(logical_fixture.replace_each("\n", "\r\n")) == Ok(compact_fixture)

## Compacted output is refused, so a second pass cannot shift the slots again.
expect compact_odin(compact_fixture) == Err(StorageDeclarations({ name: "engine_points", found: 0 }))

## A file with a different number of reflected bindings is refused.
expect {
	missing = logical_fixture.replace_first("        desc.views[13].storage_buffer.glsl_binding_n = 13\n", "")
	compact_odin(missing) == Err(ReflectedBindings({ name: "engine_clusters", found: 7 }))
}

## A GL source whose byte count differs from its declared length is refused.
expect {
	short = logical_fixture.replace_first("[192]u8", "[191]u8")
	compact_odin(short) == Err(BadGlEncoding("vs_source_glsl430"))
}
