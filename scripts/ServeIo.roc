import pf.Duration
import pf.OsStr
import pf.Path
import pf.Tcp
import lib.Serve

## The effects of lib.Serve on basic-cli, for each tool that serves a folder.
ServeIo := [].{
	io : Serve.Io(Tcp.Listener, Tcp.Connection)
	io = {
		listen!: |port| Tcp.listen!("127.0.0.1", port, Duration.seconds(5)).map_err(|problem| ListenFailed(Str.inspect(problem))),
		local_port!: |listener| listener.local_port!().map_err(|problem| ListenFailed(Str.inspect(problem))),
		accept!: |listener| match listener.accept!({ accept_timeout: After(poll_wait), io_timeout: Duration.seconds(30) }) {
			Ok(conn) => Ok(Accepted(conn))
			Err(TcpErr(TimedOut)) | Err(Interrupted) => Ok(NoClient)
			Err(problem) => Err(AcceptFailed(Str.inspect(problem)))
		},
		read!: |conn| match conn.with_timeout(poll_wait).read_up_to!(65536) {
			Ok(bytes) => Bytes(bytes)
			Err(TcpErr(TimedOut)) | Err(Interrupted) => NoBytes
			Err(_) => Ended
		},
		write!: |conn, bytes| conn.write_bytes!(bytes).map_err(|problem| WriteFailed(Str.inspect(problem))),
		read_file!: |path| Path.read_bytes!(Path.from_os_str(OsStr.from_str(path))).map_err(|problem| ReadFailed(Str.inspect(problem))),
	}
}

# basic-cli has no wait on several sockets, and a zero timeout never returns a
# client or bytes that are waiting, so each poll waits up to 1 ms.
poll_wait : Duration
poll_wait = Duration.millis(1)
