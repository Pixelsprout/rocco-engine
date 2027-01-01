import pf.Cmd
import pf.Duration

## The version of Roc that a game needs and the one on PATH.
RocVersion := [].{
	Needed : [Needs(Str), NoPin]

	Installed : [Found(Str), NotOnPath, NoAnswer]

	## The roc entry in the header of a main.roc.
	needed : Str -> Needed
	needed = |source| {
		header = source.split_on("}").first() ?? source
		lines = header.split_on("\n").drop_if(|line| line.trim_start().starts_with("#"))
		# An entry follows the brace, a comma or a space, so my_roc: is no pin.
		words = Str.join_with(lines, " ").replace_each(",", " ").replace_each("{", " ").replace_each("\t", " ").split_on(" ").drop_if(Str.is_empty)
		match words.find_first_index(|word| word == "roc:").map_ok(|index| words.get(index + 1)) {
			Ok(Ok(quoted)) => Needs(quoted.replace_each("\"", ""))
			_ => NoPin
		}
	}

	## Asks the roc that a build would use.
	ask! : () => Installed
	ask! = || match Cmd.new("roc").args(["version"]).timeout(Duration.seconds(30)).run!() {
		Ok({ status: Exited(0), stdout_bytes, .. }) => version_in(Str.from_utf8_lossy(stdout_bytes))
		Ok(_) => NoAnswer
		Err(CmdErr(StartFailed(NotFound, _))) => NotOnPath
		Err(_) => NoAnswer
	}
}

# roc prints "Roc compiler version 0.1.0".
version_in : Str -> RocVersion.Installed
version_in = |printed| match printed.trim().split_last("version ") {
	Ok({ after, .. }) if after != "" => Found(after)
	_ => NoAnswer
}

## The pin can be anywhere in the header, on one line or on many.
expect {
	one_line = "app [main!] { pf: platform \"../platform/main.roc\", roc: \"0.1.0\", ui: \"../ui/main.roc\" }\nx = { roc: \"9\" }"
	many_lines = "# roc: \"7\" is a comment\napp [main!] {\n\tmy_roc: \"a.tar.zst\",\n\troc: \"0.2.0-rc1\",\n}\n"
	[one_line, many_lines, "app [main!] { pf: platform \"p\" }", ""].map(RocVersion.needed) == [Needs("0.1.0"), Needs("0.2.0-rc1"), NoPin, NoPin]
}

## Only the line of roc version has a version.
expect ["Roc compiler version 0.1.0\n", "roc: command failed", ""].map(version_in) == [Found("0.1.0"), NoAnswer, NoAnswer]
