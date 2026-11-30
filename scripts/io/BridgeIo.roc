import pf.Duration
import pf.Sleep
import pf.Tcp
import pf.Utc
import lib.Driver

## The effects of lib.Driver on basic-cli, for each Driver in tools.roc and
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
}
