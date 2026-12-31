## The name of a project. It goes into a Roc string and gives the name of a
## folder. The host has the same rules in engine/project.odin and has the last word.
ProjectName := [].{

	## The most bytes of UTF-8 in a name.
	limit : U64
	limit = 64

	## Gives the name, or the first rule that it breaks.
	check : Str -> Try(Str, [Blank, TooLong, BadCharacter])
	check = |name| if name.trim() == "" {
		Err(Blank)
	} else if name.count_utf8_bytes() > limit {
		Err(TooLong)
	} else if has_any(name, ['"', '\\', '$']) {
		Err(BadCharacter)
	} else {
		Ok(name)
	}

	## True for a name that Windows keeps for a device, in any case.
	is_device : Str -> Bool
	is_device = |name| devices.contains(name.with_ascii_lowercased())

	## True for a text with one of these bytes or a control character.
	has_any : Str, List(U8) -> Bool
	has_any = |text, refused| text.to_utf8().any(|byte| byte < 0x20 or byte == 0x7f or refused.contains(byte))
}

devices : List(Str)
devices = {
	ports = ["com", "lpt"].join_map(|port| List.from_iter((1.U64).to(9)).map(|number| "${port}${number.to_str()}"))
	["con", "prn", "aux", "nul"].concat(ports)
}

## A name with a mark that ends a Roc string, a control character or too many bytes has a reason.
expect ["Orchard Run", "Été", " ", "a".repeat(64), "a".repeat(65), "a\"b", "a\\b", "a$b", "a\nb"].map(ProjectName.check) == [Ok("Orchard Run"), Ok("Été"), Err(Blank), Ok("a".repeat(64)), Err(TooLong), Err(BadCharacter), Err(BadCharacter), Err(BadCharacter), Err(BadCharacter)]

## Windows has 22 device names.
expect (devices.len(), ["con", "LPT9", "com0", "console"].map(ProjectName.is_device)) == (22, [True, True, False, False])
