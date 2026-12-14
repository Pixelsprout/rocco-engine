import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import pf.Tcp
import pf.Utc
import lib.Checks
import lib.Driver

## The effects of lib.Driver and lib.Checks on basic-cli, for tools.roc and
## the check apps.
BridgeIo := [].{
	io : Driver.Io(Tcp.Connection)
	io = {
		# A full village scene reply is several MiB, past basic-cli's 1 MiB default line limit.
		connect!: |port|
			Tcp.connect!("127.0.0.1", port, { connect_timeout: Duration.seconds(5), io_timeout: Duration.seconds(300) })
				.map_ok(|conn| conn.with_line_limit(256 * 1024 * 1024))
				.map_err(|problem| ConnectFailed(Str.inspect(problem))),
		write!: |conn, text| conn.write_utf8!(text).map_err(|problem| WriteFailed(Str.inspect(problem))),
		read_line!: |conn| match conn.read_line!() {
			Ok(line) => Ok(line)
			Err(EndOfInput) => Err(HostClosed)
			Err(problem) => Err(ReadFailed(Str.inspect(problem)))
		},
		sleep_millis!: |millis| Sleep.millis!(millis) ?? {},
		now_millis!: || (Utc.now!().to_millis_since_epoch()).to_u64_wrap(),
	}

	checks : Checks.Io(Tcp.Connection)
	checks = {
		driver: BridgeIo.io,
		line!: |text| Stdout.line!(text) ?? {},
		error_line!: |text| Stderr.line!(text) ?? {},
		env_var!: |name| Env.var_str!(OsStr.from_str(name)) ?? "",
		free_port!: || {
			listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5)).map_err(|problem| NoFreePort(Str.inspect(problem)))?
			listener.local_port!().map_err(|problem| NoFreePort(Str.inspect(problem)))
		},
		start!: start_game!,
		read_text!: |path| match Path.read_bytes!(path_of(path)) {
			Ok(bytes) => Ok(Str.from_utf8_lossy(bytes))
			Err(problem) => Err(ReadFailed(Str.inspect(problem)))
		},
		target!: ||
			Cmd.new("roc")
				.args(["scripts/build.roc", "target"])
				.capture!()
				.map_err(|problem| TargetFailed("roc scripts/build.roc target: ${Str.inspect(problem)}")),
	}
}

# Cmd resolves a relative program against a cwd that differs by OS, so the
# game's path is absolute.
start_game! : Checks.Launch => Try(Checks.Game, [StartFailed(Str)])
start_game! = |{ prefix, binary, args, env, dir, port, log }| {
	root = Env.cwd!() ? |_| StartFailed("cannot read the current folder")
	under_root = |relative| if (Driver.is_absolute(relative)) path_of(relative) else relative.split_on("/").fold(root, |path, part| path.join(part))
	game = under_root(binary).to_os_str()
	game_args = args.map(OsStr.from_str)
	command = match prefix {
		[first, .. as rest] => Cmd.new(OsStr.from_str(first)).args(List.join([rest.map(OsStr.from_str), [game], game_args]))
		[] => Cmd.new(game).args(game_args)
	}
	child = env.fold(command, |cmd, { name, value }| cmd.env(OsStr.from_str(name), OsStr.from_str(value)))
		.cwd(under_root(dir))
		.env("ROCCO_BRIDGE", "${port.to_str()}")
		.stdout(File(path_of(log), Truncate, {}))
		.stderr(MergeWithStdout)
		.spawn!()
		.map_err(|problem| StartFailed("cannot start ${binary}: ${Str.inspect(problem)}"))?
	Ok({
		poll!: || match child.poll!() {
			Ok(Running) => Running
			Ok(Finished(output)) =>
				match output.status {
					Exited(code) => Exited(code)
					Signaled(signal) => Lost("the game ended on signal ${signal.to_str()}")
				}

			Err(problem) => Lost(Str.inspect(problem))
		},
		stop!: || child.close!() ?? {},
	})
}

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))
