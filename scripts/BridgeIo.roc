import pf.Duration
import pf.Sleep
import pf.Tcp
import pf.Utc
import lib.Driver

## The effects of lib.Driver on basic-cli, for each Driver in tools.roc. A
## check app outside scripts/ keeps a copy of this module, since a package
## cannot import the platform.
BridgeIo := [].{
	io : Driver.Io(Tcp.Connection)
	io = {
		connect!: |port|
			Tcp.connect!("127.0.0.1", port, { connect_timeout: Duration.seconds(5), io_timeout: Duration.seconds(300) })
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
