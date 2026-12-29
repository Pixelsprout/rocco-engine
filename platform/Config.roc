import Vocabulary

## Gives a Config for tests. The host builds the real one.
Config := [].{

	## A Config with seed 0, no assets, no args, no saved values, the system `Other` and a start time of 0. Give it to `init` in a test.
	empty : Vocabulary.Config
	empty = { seed: 0, assets: [], args: [], system: Other, saved: [], started: { unix_seconds: 0, utc_offset_minutes: 0 } }
}

expect Config.empty == { seed: 0, assets: [], args: [], system: Other, saved: [], started: { unix_seconds: 0, utc_offset_minutes: 0 } }
