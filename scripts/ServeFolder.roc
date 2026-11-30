import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Serve
import ServeIo

ServeFolder := [].{
	usage =
		\\usage: roc scripts/tools.roc serve [--port <port>] <dir>
		\\
		\\Serves the files in <dir> on 127.0.0.1 until it is stopped, such as a
		\\page from roc scripts/build.roc web <game>. It prints the address when
		\\the listener is open.
		\\
		\\  --port   the port to listen on (default: 8000). 0 picks a free port.
		\\
		\\Exit status: 1 when the listener fails, 2 when <dir> is not a folder.

	Options : { dir : Str, port : U16 }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[dir] if !dir.starts_with("-") => Ok({ dir, port: 8000 })
		["--port", value, dir] if !dir.starts_with("-") => Ok({ dir, port: U16.from_str(value) ? |_| Usage })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| {
		match Path.is_dir!(Path.from_os_str(OsStr.from_str(options.dir))) {
			Ok(Bool.True) => {}
			_ => {
				Stderr.line!("serve: ${options.dir} is not a folder") ?? {}
				return Err(Exit(2))
			}
		}
		var $server = match Serve.start!(ServeIo.io, options) {
			Ok(server) => server
			Err(ListenFailed(why)) => {
				Stderr.line!("serve: cannot listen on 127.0.0.1:${options.port.to_str()}: ${why}") ?? {}
				return Err(Exit(1))
			}
		}
		Stdout.line!("Serving ${options.dir} on http://127.0.0.1:${Serve.port($server).to_str()}/") ?? {}
		var $failure = NoFailure
		while $failure == NoFailure {
			match Serve.poll!($server) {
				Ok(next) => {
					$server = next
				}
				Err(AcceptFailed(why)) => {
					$failure = Failed(why)
				}
			}
		}
		why = match $failure {
			Failed(text) => text
			NoFailure => ""
		}
		Stderr.line!("serve: ${why}") ?? {}
		Err(Exit(1))
	}
}

## The folder comes last, after an optional port.
expect ServeFolder.parse(["build/web/pong"]) == Ok({ dir: "build/web/pong", port: 8000 })

expect ServeFolder.parse(["--port", "0", "build/web"]) == Ok({ dir: "build/web", port: 0 })

expect ServeFolder.parse(["--port", "web", "build/web"]) == Err(Usage)

expect ServeFolder.parse([]) == Err(Usage)
