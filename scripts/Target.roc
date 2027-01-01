import pf.System

## The machine that a host library and a game are built for.
##
## extra_inputs names what inputs copies besides the sokol, Clay, miniaudio and bc7 archives.
## host_flags are the Odin flags that only this target's host build takes.
## odin_linker names the -linker for every Odin build, or is empty for Odin's default.
Target := {
	roc_target : Str,
	dir : Str,
	host_lib : Str,
	host_flags : List(Str),
	sokol_platform : Str,
	lib_ext : Str,
	exe : Str,
	extra_inputs : [MacSdk, WindowsImportLibs, LinuxStubs],
	python : Str,
	odin_linker : Str,
}.{
	Machine : { arch : [X64, Arm64], os : [Linux, MacOS, Windows] }

	## The target of this machine.
	native! : () => Try(Target, [UnsupportedMachine])
	native! = || {
		native = System.target!()
		# Machine drops System.Target's OS witnesses, which tests cannot construct.
		os = match native.os() {
			Linux(_) => Linux
			MacOS(_) => MacOS
			Windows(_) => Windows
		}
		Target.for_machine({ arch: native.arch(), os })
	}

	for_machine : Machine -> Try(Target, [UnsupportedMachine])
	for_machine = |machine| match (machine.os, machine.arch) {
		(MacOS, Arm64) => Ok({
			roc_target: "arm64mac",
			dir: "platform/targets/arm64mac",
			host_lib: "libhost.a",
			host_flags: [],
			sokol_platform: "macos_arm64_metal",
			lib_ext: ".a",
			exe: ".bin",
			extra_inputs: MacSdk,
			python: "python3",
			odin_linker: "",
		})
		(Linux, X64) => Ok({
			roc_target: "x64glibc",
			dir: "platform/targets/x64glibc",
			host_lib: "libhost.a",
			host_flags: [],
			sokol_platform: "linux_x64_gl",
			lib_ext: ".a",
			exe: "_linux.bin",
			extra_inputs: LinuxStubs,
			python: "python3",
			odin_linker: "",
		})
		(Windows, X64) => Ok({
			roc_target: "x64win",
			dir: "platform/targets/x64win",
			host_lib: "host.lib",
			# Roc links x64win with /nodefaultlib, so the host takes no CRT either. With
			# no CRT, nothing writes the TLS directory, so Odin's thread_local variables
			# must be plain globals.
			host_flags: ["-no-crt", "-no-thread-local"],
			sokol_platform: "windows_x64_d3d11",
			lib_ext: ".lib",
			exe: ".exe",
			extra_inputs: WindowsImportLibs,
			# The python.org installer for Windows puts python on PATH, not python3.
			python: "python",
			# radlink, Odin's default Windows linker and archiver since dev-2026-09, crashes on CI.
			odin_linker: "msvc",
		})
		_ => Err(UnsupportedMachine)
	}
}

## Each supported machine has the Roc target of its CPU and system.
expect {
	machines : List(Target.Machine)
	machines = [{ arch: Arm64, os: MacOS }, { arch: X64, os: Linux }, { arch: X64, os: Windows }, { arch: X64, os: MacOS }, { arch: Arm64, os: Linux }]
	names = machines.map(|machine| Target.for_machine(machine).map_ok(|target| target.roc_target))
	names == [Ok("arm64mac"), Ok("x64glibc"), Ok("x64win"), Err(UnsupportedMachine), Err(UnsupportedMachine)]
}
