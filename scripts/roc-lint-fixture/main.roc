app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst", roc: "0.1.0" }

import pf.OsStr
import pf.Path
import pf.Stdout
import Sample

main! : List(OsStr) => Try({}, _)
main! = |_args| Stdout.line!(Sample.shout(Sample.label("roc", "lint", "fixture")))

last_part : Path.Path -> Str
last_part = |path| path.display().split_on("/").last() ?? ""
