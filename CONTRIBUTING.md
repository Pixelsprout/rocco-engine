# Contributing to rocco

This page is for work on the engine itself. To make a game with rocco, start
with the [docs](https://pixelsprout.dev/projects/rocco/docs/) instead.

rocco builds for three desktop targets from one checkout. Each machine
builds its own target. The renderer goes through sokol with a different
backend per OS. `docs/DESIGN.md` says where the line between Odin and Roc
goes and why. `docs/ROADMAP.md` says where rocco is going, and dex holds
the milestones and tasks.

| | macOS arm64 | Linux x64 | Windows x64 |
|---|---|---|---|
| Roc target | `arm64mac` | `x64glibc` | `x64win` |
| sokol backend | Metal | GL core | D3D11 |
| Host library | `libhost.a` | `libhost.a` | `host.lib` |
| Game binary | `examples/<game>/<game>.bin` | `examples/<game>/<game>_linux.bin` | `examples/<game>/<game>.exe` |
| Tested | Natively | In the Docker image, under `xvfb-run` | Natively, by hand |

## Requirements

Clone with the submodules:

```sh
git clone --recurse-submodules https://github.com/Pixelsprout/rocco-engine.git
```

In an existing clone, run `git submodule update --init`.

| | macOS arm64 | Linux x64 | Windows x64 |
|---|---|---|---|
| Odin | `dev-2026-11`, on `PATH` | In the Docker image | `dev-2026-11` windows-amd64 release, on `PATH` |
| Roc | `0.1.0` release, on `PATH` | In the Docker image | `0.1.0` windows_x86_64 zip, on `PATH` |
| System tools | Xcode command line tools | Docker | Visual Studio Build Tools with the Desktop development with C++ workload and its Windows SDK, for the sokol build. Python 3 and Zig 0.16.0, only to change an import library |
| sokol archives | `sh build_clibs_macos.sh` in `sokol-odin/sokol/`, once | The Linux check builds them | `scripts\windows\build_sokol.cmd` from the repo root, once |
| miniaudio archive | `sh scripts/macos/build-miniaudio.sh`, once | The Linux check builds it | `scripts\windows\build_miniaudio.cmd` from the repo root, once |
| bc7 archive | `sh scripts/macos/build-basisu.sh`, once | The Linux check builds it | `scripts\windows\build_basisu.cmd` from the repo root, once |
| sokol-shdc, dev-only | `bin/osx_arm64` from sokol-tools-bin | Not tested | Not tested |

CI uses the `dev-2026-11` release archive, which reports `9a69916`. A source
build of the same tag can report another commit and compile differently.
`sh scripts/toolchain.sh install` downloads the pinned Odin and Roc into
`~/tools`, and `sh scripts/toolchain.sh check` compares them with `PATH`.

On macOS, `roc scripts/tools.roc worktree setup` fills the submodules and
builds the sokol, miniaudio and bc7 archives and the local inputs. It also puts
the pinned `sokol-shdc` in your cache, where the builds find it. Run it again
after a pull that moves a submodule pin. `roc scripts/tools.roc worktree new
<path> <branch>` fetches origin, adds a git worktree on a new branch from
`origin/main` and sets it up. A third word names another base. `new` stops if
a local base is behind its upstream. With `--task <id>`, it stops if the base
does not have that dex task.

Enable the hooks once per clone with `git config core.hooksPath .githooks`.
The pre-push hook checks every Odin package for each CI target, checks that
tests make their folders with `test_temp_dir`, links a
game on macOS, runs the package tests when a file under `packages/`
changes, runs `roc scripts/tools.roc roc-lint` when a `.roc` file
changes and runs `roc scripts/tools.roc basisu-check` when a file under
`basis_universal/` changes. It runs `roc scripts/tools.roc pre-push --hook`. Without the hook,
run `roc scripts/tools.roc pre-push` to check the changes since origin/main.

The Roc pin lives in `platform/main.roc`, in every app under `examples/`,
in `scripts/runner-game/main.roc` and in `scripts/build.roc`. Each header writes `ROC_PIN` from
`scripts/linux/Dockerfile`. `roc version` prints `ROC_RELEASE`, the release
tag. From `0.1.0`, `ROC_PIN` and `ROC_RELEASE` are the same string. A
compiler of another version reports a "roc version mismatch" on the pin. Fix
the `PATH`, never the pin.

The Tour builds from a copy of the pinned Roc with rocco's patches applied.
`tour/roc-patches/` holds one `.patch` file per change, applied in name order.
The header of each patch states its upstream status. `ARG ROC_COMMIT` in
`scripts/linux/Dockerfile` names the Roc commit of `ROC_RELEASE`. When you move
the Roc pin, change both. Then run `roc scripts/tools.roc roc-patches check`.
If a patch does not apply, update the patch before you move the pin. CI runs
the same check on every push. `roc scripts/tools.roc roc-patches apply <dir>`
writes the patched copy into `<dir>`. Both download the pinned Roc with `curl`.

The compile worker (`tour/compile-worker/`) takes the pinned Roc as a Zig
package. Its `build.zig.zon` names the Roc commit in the package URL, and
an expect in `scripts/TourWorker.roc` fails if that commit is not
`ROC_COMMIT`. When you move the Roc pin, run `zig fetch --save=roc
https://codeload.github.com/roc-lang/roc/tar.gz/<commit>` in
`tour/compile-worker/`. The worker build applies patches 0004 and 0006 to
copies of the files they change. The Roc package itself stays unedited. Also
compare `roc_stack_size` in `tour/compile-worker/build.zig` with
`src/base/stack_budget.zig` in Roc. Nothing checks it for you.

To build the compile worker and the source bundle, put Zig `ZIG_VERSION`
(`scripts/linux/Dockerfile`) on `PATH` and run
`roc scripts/tools.roc tour build --only worker`. It writes
`build/tour/compile-worker/`. Then run
`node --test 'tour/compile-worker/test/*.test.mjs'`. `--only host` builds
only the Preview into `build/tour/preview/`.

To build all the Tour artifacts, run `sh scripts/toolchain.sh run roc
scripts/tools.roc tour build` with the same Zig on `PATH`. It writes
`build/tour/` in the layout of the `tour.tar.gz` release asset:
`manifest.json`, `compile-worker/` and `preview/`. The compile worker and the
Preview get one build id. Intermediate files go to `build/tour-work/`. A site
checkout with `DOCS_SOURCE` set to this checkout reads `build/tour/`. Then run
`node --test 'tour/host/test/*.test.mjs'`. It drives the Preview in headless
Chrome over the ADR 0041 messages, hot reload included.

A site can deploy the large Tour files under other names, for example
`index.wasm.br` for a brotli copy. The page names the suffix. The scripts are
not changed:
- The compile worker reads `suffix` from its own URL. A Worker made from
  `compile-worker.mjs?suffix=.br` loads `compile-worker.wasm.br`.
  `source-bundle.json` keeps its name.
- The Preview reads `suffix` from the `host.html` URL. `host.html?suffix=.br`
  loads `index.wasm.br` and `index.data.br`. The other Preview files keep
  their names.

With no `suffix`, both load the plain names. `rocco.js` and the normal Web
build do not read it.

The release workflow's `tour` job runs the same build with `--tag <release
tag>`. The `bundle` job then runs `roc scripts/tools.roc tour pack`,
which writes the source bundle again with the docs tarball URLs and
writes `tour.tar.gz` with GNU tar. `roc scripts/tools.roc tour check
<tour.tar.gz> --tag <tag>` checks a tarball against the contract with the
site. The `tour` CI job packs and checks a copy with example URLs.

The submodules:

- `sokol-odin/` is floooh/sokol-odin. The engine imports its `sokol/` folder.
  Built archives stay untracked in the submodule.
- `glue/` is roc-odin-glue. `roc glue` uses it to generate
  `engine/roc_platform_abi.odin`.
- `clay/` is nicbarker/clay, pinned to a commit on main. The engine imports
  its Odin bindings, and the `inputs` step copies their prebuilt `clay.a`.
  The x64win target does not link Clay yet.
- `miniaudio/` is mackron/miniaudio, pinned at the `0.11.24` tag. The
  build-miniaudio script for each OS compiles `scripts/miniaudio/rocco_miniaudio.c`,
  which holds miniaudio and its `extras/stb_vorbis.c`, into one archive in
  `build/miniaudio/`. `engine/miniaudio.odin` binds the calls the host makes.
  See ADR 0011.

`basis_universal/` is a copy and not a submodule. It holds the files of
BinomialLLC/basis_universal that its `bc7f` encoder needs, and its `README.md`
names the upstream commit. The build-basisu script for each OS compiles
`scripts/basisu/rocco_bc7.cpp`, which includes them, into one archive in
`build/basisu/`. `scripts/web/build-host.sh` compiles it into the web host.
`engine/image_bc7.odin` binds it. See ADR 0085 and ADR 0086.
If a change makes other blocks from the same PNG, raise `IMPORT_VERSION` in
`engine/import_cache.odin`. Without that, the Import cache gives the old blocks.

You need `sokol-shdc` to change an engine shader and to build a game with a
`shaders.json`, such as the village or the Editor. The build downloads the
pinned one into `~/.cache/rocco/shader-tools/` the first time and checks its
checksum. `ROCCO_SHDC` or a `sokol-shdc` on `PATH` replaces it. The generated
`engine/shader_basic.odin` is committed.

## Build

`scripts/build.roc` runs every build step. Run it from the repository root.
The target is the machine it runs on. Odin and Roc come from `PATH`.

| Command | When | What it runs |
|---|---|---|
| `glue` | When `platform/main.roc` changes. | `roc glue --no-cache glue/OdinGlue.roc ./engine platform/main.roc` |
| `host` | When `engine/` changes. | `odin build engine -build-mode:static -debug -o:speed -define:ROCCO_TRACK_ALLOC=true -vet -strict-style` into `platform/targets/<target>/`. `--debug` and `--release` build another host. See "The host modes". `--release --track-alloc` adds `ROCCO_TRACK_ALLOC` to a release host. `--spans`, also after `--debug` or `--release`, adds `-define:ROCCO_SPANS=true`, which turns on the Span timers. The step keeps the library if no input changed since the last build. Otherwise it deletes the old library first. |
| `inputs` | Once, and after a sokol, Clay, miniaudio, basis_universal or SDK update. | Copies the debug sokol archives, Clay's `clay.a`, the debug miniaudio archive, `bc7.a` and its licence into `platform/targets/<target>/`. `--debug` copies the same archives. With `--release`, it copies the release sokol and miniaudio archives. The copies drop the mode from the name, for example `sokol_gfx.a`. On macOS, copies compiler-rt. On Linux, copies nothing more: the CRT objects and stubs are committed. On Windows, copies nothing more: the import libraries are committed. |
| `game <name>` | When anything changes. | `roc build` in `examples/<name>/`. The binary takes the name of the last folder, so `game tutorial/01-window` writes `examples/tutorial/01-window/01-window.bin`. |
| `editor` | When the Editor changes. | `roc build` in `editor/app/`, after it builds the outline shader with `sokol-shdc`. See [the Editor's README](editor/app/README.md). |
| `shaders` | When a file in `engine/shaders/` changes. | `sokol-shdc` with the command in the header of `engine/shader_basic.odin`, `engine/shader_particles.odin` and `engine/shader_debug_lines.odin`. Then `scripts/SokolShdc.roc` moves the GL storage buffers of the clustered sources to bindings 0 to 2. It runs the `sokol-shdc` in `ROCCO_SHDC`, or the one on `PATH`, or else the pinned one, and skips if the download fails. If a step fails, all files keep their old bytes. CI runs it on each OS and fails if a file changes. |
| `font` | When the bake tool or a font changes. | `odin run scripts/font_bake`, which writes `engine/font_baked.odin` from the three fonts in `scripts/fonts/`. Keeps the committed file if `odin` is not on `PATH` or the tool fails. On Linux, build Odin's stb libraries first with `"$(odin root)/vendor/stb/src/build_stb.sh"`. Then runs `font-table`. |
| `font-table` | When `engine/font_baked.odin` changes. | Writes `packages/ui/Font.roc`, the advances and the kern pairs that `Ui.measure` reads, from `engine/font_baked.odin`. `all` runs it, so CI fails on a stale file. |
| `keys` | After a `sokol-odin` update. | Writes `platform/Key.roc` and `engine/key_tags.odin` from the `Keycode` enum in `sokol-odin/sokol/app/app.odin`. `roc scripts/tools.roc host-check` fails if either file is stale. |
| `docs` | When a guide page, a region in its source or a `##` comment changes. | `roc docs` for `platform/main.roc`, `packages/linalg`, `packages/mesh`, `packages/ui`, `packages/camera`, `packages/collide`, `packages/controller` and `packages/stream`, each into `build/docs/<name>/`. It fails if an item in the API pages has no `##` comment. Then it copies each region into the `guide/` pages. With `--check`, it writes no guide page and fails if a page differs from its source. See "Docs". |
| `target` | When a check script runs. | Prints `target=`, `suffix=` and `host_lib=` lines for this machine. `roc scripts/tools.roc alloc-check` and `roc scripts/tools.roc host-check` read them. |
| `bench <game>[,<game>...] [n...] [--windowed]` | To measure one or more bench games. | `host --release --spans`, `inputs --release` and `roc build` in each `bench/<game>/`. Then it runs one sweep over N from 64 to 16,384 in powers of two, or only the N given, with all games and N in one shuffled order. See "Benchmarks". A Spans host stops any run without `ROCCO_SPANS_CSV` and `ROCCO_EXIT_AFTER_FRAMES`, so run `all` again before you run the examples. |
| `all` | From a fresh checkout. | `glue`, `font-table`, `host`, `inputs`, `game cards`, `game entity-game`, `game pong`, `game bridge-echo`, `game glow`, `game mask`, `game widgets`, then `game` for each tutorial chapter, such as `game tutorial/01-window`, then `editor`. It passes `--debug` or `--release` to `host` and `inputs`. |

The script stops at the first step that fails. After a change, run `glue`,
`host` and `game` in that order. Only `host` can tell whether its inputs
changed. Each other step always runs, and it cannot tell whether the output of
the step before it is stale.

`roc test scripts/build.roc` runs the script's tests. `roc test
scripts/Keys.roc` runs only the tests of the Key generator. `roc test
scripts/FontTable.roc` runs only the tests of the font table generator. `roc test
scripts/Regions.roc` runs only the tests of the region copy. `roc test
scripts/DocCheck.roc` runs only the tests of the missing-comment check.
`roc test packages/ui/TextCorpus.roc` checks `Ui.measure`, `Ui.fit` and
`Ui.wrap` against the host. The Odin test `test_text_corpus_matches_packages_ui`
fails when the file is stale; the command in its header writes it again.
`roc scripts/tools.roc host-check` runs the tests inside `platform/Key.roc`. `odin test
engine -debug` runs the engine's tests. `odin test scripts/font_bake` runs
the tests of the font bake tool.
`roc test scripts/tools.roc` runs the tests of the Roc tools, the Linux stub,
macOS sysroot and Windows import library generators among them.
`roc scripts/tools.roc test` runs `roc check` and `roc test` on every
package, the tools, the build script, every example and every check app, then
the Odin tests that run the same on every OS. `--packages`, `--roc` and
`--odin` run one slice each. `scripts/TestFiles.roc` lists the entry files.
`sh bench/check.sh` runs `roc check` and `roc test` on every bench game, and
`odin test` on every Odin twin.
`python3 -m unittest bench/test_analyse.py bench/test_chart.py bench/test_compare_chart.py bench/test_headline.py bench/test_machine.py bench/test_realclock.py`
runs the tests of the bench scripts.
`python3 -m unittest discover -s examples/authoring -p test_proof.py` checks
that only a clean CI artifact can claim the published gate of the external
authoring proof.
`python3 examples/village/source/test_prefabs.py` checks that the village
converter keeps the edits in a Prefab file, and that a reset gives the
generated files with the same ids.

`.github/workflows/ci.yml` runs on each push to `main` and on each pull
request. The macOS job builds with `--release`, runs cards, entity-game,
pong, bridge-echo, glow, mask, widgets and each tutorial chapter for one
frame, runs the Bridge check, the Runner check, `roc scripts/tools.roc project check` and `roc scripts/tools.roc test`. It regenerates the macOS sysroot, fails on a
diff and runs the audit. The Linux job runs
`scripts/linux/in-container.sh --release` in the Docker image and runs the
stub audit. The container script also runs `docs --check`,
`roc scripts/tools.roc test --packages --roc`, the Bridge check and the Runner check under xvfb.
The Windows job
builds sokol with `scripts\windows\build_sokol.cmd`, miniaudio with
`scripts\windows\build_miniaudio.cmd` and bc7 with
`scripts\windows\build_basisu.cmd`, then builds with
`--release`, runs the same games, the Bridge check and the Runner check, and runs
`roc scripts/tools.roc test --packages --roc` and
`roc scripts/tools.roc make-windows-import-libs --check`. Only
the step for these libraries runs `vcvars64.bat`, so the Roc link runs with `LIB` unset. A
fourth job runs the generator tests, regenerates the Linux stubs
and fails on a diff.

`.github/workflows/release.yml` runs on each `v*` tag. Each OS builds its
host and inputs with `--release` and uploads `platform/targets/<target>/`. A
Linux job runs `roc scripts/tools.roc sdk bundle`, which runs `roc bundle` for the platform
and for `packages/linalg`, `packages/mesh`, `packages/ui`, `packages/camera`,
`packages/collide`, `packages/controller` and `packages/stream`. It publishes each bundle in a
prerelease, named `<name>-<hash>.tar.zst`. `roc bundle` takes no file outside
the package folder, so in a package that imports a sibling, such as
`../linalg/main.roc`, `sdk bundle --base` points the import at the
sibling's release URL. The release is not published yet, so the tool
unpacks each bundle into a private Roc cache, where `roc bundle` finds it by
hash. The CI candidate, `sdk candidate`, passes a placeholder base, so each PR
bundles every package. `sdk` fails if the folders in `packages/` differ from
its package list, and a test in `scripts/Sdk.roc` fails if `api_packages` in
`scripts/build.roc` differs from it. Roc takes URLs that
differ only in the hash as one package, so the name must stay in front. The
notes name each bundle URL and the Roc version. Next, a job on each OS
installs only Roc and runs cards from the bundle URLs. If all three pass, the last job
marks the release final and latest. If one fails, the release stays a
prerelease. A tag with a hyphen, such as `v0.2.0-rc.1`, also stays a
prerelease. `roc scripts/tools.roc release app` points the header of
`examples/cards/main.roc` at the bundle URLs, and `release notes` writes the
notes. The code is in `scripts/Release.roc`, and `roc scripts/tools.roc test
--roc` runs its expects. The `release-dry-run` job in `ci.yml` runs each
`release` command on each pull request with placeholder URLs.

After a release, point the header of `editor/app/assets/template/main.roc` at
the URLs in its notes, with the Roc version. Then run
`roc scripts/tools.roc project check`. Until you do this, a new project uses the
release before it.

The bundle job also runs `roc scripts/build.roc docs --check` and attaches
`docs.tar.gz` to the release. The tarball holds the API HTML of each bundle
and `urls.json`. `urls.json` gives the value of each marker in the guide
pages: `platform_url`, `linalg_url`, `mesh_url`, `ui_url`, `camera_url`,
`collide_url`, `controller_url`, `stream_url` and `roc_nightly`. The `roc_nightly` key keeps its old name because the site
reads it, but its value is `ROC_PIN`. `roc scripts/tools.roc release docs` makes the
tarball with the system tar, which must be GNU tar (`gtar` on macOS). After the
publish, `roc scripts/tools.roc release check-docs` reads the published tarball. It
fails if a URL names no asset of the release. When the release workflow
passes, `.github/workflows/grow-site.yml` asks Vercel to rebuild
pixelsprout.dev.

The macOS sysroot in `platform/targets/macos-sysroot/` is committed. After
a sokol, Clay or engine change, run `roc scripts/tools.roc make-macos-sysroot
--audit`. If it lists a symbol, add the symbol to the catalog as
`scripts/macos-sysroot/PROVENANCE.md` says.

The Linux CRT objects and stubs in `platform/targets/x64glibc/` are
committed. After a sokol, Clay or engine change, run `roc scripts/tools.roc
make-linux-stubs --audit`. If it lists a symbol, add the symbol to the catalog
as `scripts/linux-stubs/README.md` says.

Roc files follow `roc fmt`. Run `git config core.hooksPath .githooks` once
per clone. The pre-commit hook then stops a commit that stages a `.roc` file
that `roc fmt --check` rejects.

`ROCCO_EXIT_AFTER_FRAMES=N` makes the game quit after N rendered frames. The
game then prints `Frame Count: N` and exits with code 0. Without the variable,
the game runs until it returns `Quit` or you close the window. The entity
game quits on Escape. A value that is not a positive integer stops the game
at startup with exit code 1.

The words after the game's name on the command line reach the game as
`Config.args`, in the order typed. The host does not parse them. For
example, `./pong.bin --draws 64` gives `args: ["--draws", "64"]`. With no
words, `args` is an empty list.

The other variables the engine reads:

| Variable | Effect |
|---|---|
| `ROCCO_SEED=N` | The seed in `Config`. The default is 0. A value that is not an unsigned 64-bit integer stops the game with exit code 1. |
| `ROCCO_DEBUG_CAMERA=1` | A fly camera on WASD and the mouse, with the mouse locked. The host ignores `Scene.camera`. The game still gets all input. |
| `ROCCO_ALLOC_REPORT=1` | One line per fixed step: Roc allocs, deallocs, reallocs, live blocks, and `step` and `view` time in microseconds. |
| `ROCCO_START_TIME=SECONDS,MINUTES` | The `started` of the Config: Unix seconds and the offset from UTC in minutes. The offset is optional. Without the variable, a real clock run takes both from the system, and a Lockstep, Headless or Bridge run gets 0. |
| `ROCCO_START_FOLDER=path` | The `folder` of the Config, an absolute path. Without the variable, a real clock run takes the working directory, and a Lockstep, Headless or Bridge run gets `""`. It does not change where a relative path starts. |
| `ROCCO_STORE=path` | The folder of the Stores, in place of the person's own folder. Without it, a Lockstep, Headless or Bridge run keeps no values. ADR 0073 records the decision. |
| `ROCCO_IMPORT_CACHE=path` | The folder of the Import cache, in place of the one in the person's cache folder. Without it, a Lockstep, Headless or Bridge run, and a run with `ROCCO_EXIT_AFTER_FRAMES`, reads and writes no copies. So a test never touches the person's cache. ADR 0085 records the decision. |
| `ROCCO_LOCKSTEP=1` | Lockstep: one fixed step and one render per Frame, whatever the time, with vsync off. On macOS the display link still starts one Frame per display refresh, but the render no longer waits for a drawable. `0` or unset is the real clock. Any other value stops the game with exit code 1. |
| `ROCCO_HEADLESS=1` | Headless: Lockstep with no window and no GPU. The game still gets Queries answered and `loaded` with the Manifest. It needs `ROCCO_EXIT_AFTER_FRAMES`. Without it, or with a value other than `0` or `1`, the game stops with exit code 1. |
| `ROCCO_SPANS_CSV=path` | A host built with `host --spans` writes the Spans there at exit: a header row, then one row per Frame with the Frame number, the fixed steps, the Spans in microseconds, `span_cost_us`, `upload_peak_bytes` and `load_jobs_us`. The first Span is `upload`, the upload pass at the top of the Frame. Then come `input`, `step`, `commands`, `view`, `prefab_expand`, `queries` and `query_results`, summed over the fixed steps of the Frame, then `interpolation`, `ui_layout` (Clay and the quad build), `render_submit` and `commit` (`sg.commit`). Headless rows have zero `render_submit` and `commit`. `span_cost_us` is the time one Span adds, measured once at startup. `upload_peak_bytes` is the most Load job memory that waited for its upload during the Frame's upload pass. `load_jobs_us` is how long the Load jobs ran whose results the pass took, on workers or inside `upload`; it is not a Span, and no Frame total adds it. A Spans host stops with exit code 1 without it or without `ROCCO_EXIT_AFTER_FRAMES`, and exits with code 1 if the CSV does not write. Any other host stops with exit code 1 if it is set. |

`roc scripts/tools.roc alloc-check` builds each game under `--opt=dev` and
`--opt=speed`, runs it with no input, and checks every step after the first
10: the game's expected allocs and as many deallocs, the game's expected
reallocs and a constant live block count. cards expects 2 allocs and 1
realloc: the box shell and the cards list, which the concat after the Lights
grows. entity-game expects 33 allocs and no reallocs under `--opt=speed`, and
42 allocs under `--opt=dev`. Its `view` makes one list for the leaves of each
entity, and `List.keep_if` makes one list for each root it keeps. Under
`--opt=dev`, `List.map` copies the entity list in each of the 9 stages that
map it. With no input the player carries no drops, so the Scene has no
Group. pong expects 6 allocs and 1 realloc: the box shell, the nodes list,
the ui list, the scoreboard's children and its two cells' children. The
realloc is the concat that joins the scoreboard, the banner and the hints.
Tutorial chapter 10 expects 10 allocs and 4 reallocs: its `view` builds the
Nodes, the pickup Draws and Colliders, the HUD with its count text and the
Speakers, and each concat grows a list. It is the one skinned game in the
check. Each count records what the game makes today. None is a target. The games
stay in plain Roc, so a change that moves a count updates the table in
`scripts/AllocCheck.roc`, and its commit says why. The check rebuilds the host with
`host --release --track-alloc` and fails on a `LEAK` or `BAD Free` line. It
leaves that host in place, so run `host` again after it. That run builds the host,
because its flags differ. Run `inputs`
first. Each game opens a window. Do not type into it during the check,
because a key press allocates the `Input` lists.

`roc scripts/tools.roc host-check` regenerates the glue and links cards, entity-game
and pong, then checks that the host library and the glue did not change.

### Benchmarks

[docs/guides/benchmarks.md](docs/guides/benchmarks.md) is the single source for the
benchmarks: the run modes, the Spans, the build flags, the bench games, the
protocol, the headline figure, the hardware rules and the reference run.

The bench games live in `bench/`, outside `examples/`. `roc scripts/tools.roc run-games`,
`roc scripts/tools.roc test` and `roc scripts/tools.roc screenshot` do not run them. To run a quick sweep and
draw its curves:

```sh
roc scripts/build.roc bench model-size,model-size-twin 64 1024
python3 bench/chart.py
roc scripts/build.roc all   # a Spans host stops the examples, so rebuild
```

A manual sweep writes its summaries to `bench/out/results/`, which git
ignores. Only `sh bench/reference-run.sh` writes the committed results in
`bench/results/`.

### Screenshots

`roc scripts/tools.roc screenshot <game> <out.png> [steps] [-- <arg>...]` runs a built game with the
Bridge (see `guide/bridge.md`), runs `steps` fixed steps with no Input
(default: one second of steps at the game's step rate), saves the frame to
`out.png` and quits the game. It prints the `screenshot` reply, which has
the PNG's `physical` size and the window's `logical` size. The PNG has the
window's pixels and no title bar, so a `high_dpi` window on a Retina display
gives a PNG twice the window's size in points. The host reads the frame
back itself, so other windows can cover the game and no Screen Recording
permission is needed. `ROCCO_*` variables pass through, so
`ROCCO_DEBUG_CAMERA=1` and `ROCCO_SEED` work. The words after `--` reach the
game in `Config.args`, on a page too. Build the game first with
`roc scripts/build.roc game <game>`.

The tool works on macOS, Linux and Windows. It picks a free port for
`ROCCO_BRIDGE` unless you set one. `--web` runs the page from
`roc scripts/build.roc web <game>` in Chrome, and `--web --headless` runs it
in headless Chrome as the CI web job does. Both write Chrome's log to
`chrome.log` beside the PNG.

`roc scripts/tools.roc bridge` is the Driver behind it. Use it to drive a
game by hand. A Roc tool or check app uses `scripts/lib/Driver.roc` and
`scripts/lib/Checks.roc`.
`roc scripts/tools.roc bridge-check` is the Bridge check that CI runs. It
first sends `tell` messages to bridge-echo and checks that each one comes
back as a `Tell` in the `step` reply. Then it
drives tutorial chapter 3 and checks that Pip moves and that the screenshot
has the right size. Then it drives chapter 8 to a pickup and checks that the
`step` reply holds the `Play` of the blip. Then it walks Pip in chapter 9
with a pad's stick halfway up and checks the half speed. Then it holds D in
chapter 10, checks that Pip's Pose faded to Walk, saves a screenshot of
Pip mid-walk and checks that it differs from a screenshot of Pip standing.
Last it drives pong and checks that the `scene` reply holds a
Panel nested in a Panel.

`bridge-check --web [<out.png>]` checks the text field of the widgets page in
Chrome: it types, pastes, holds Backspace and cuts. Then it visits the glow
page twice with one Chrome profile. The second visit must read the textures that
the first one left in the browser and show the same picture. Run
`roc scripts/build.roc web widgets` and `roc scripts/build.roc web glow` first.
The CI web job adds `--headless`.
The Bridge sends the Input itself, so the check does not cover the browser's
own keyboard and paste events.

### Docs

`guide/` holds the docs for game authors, as Markdown that reads correctly
on GitHub. Each page starts with YAML frontmatter: `title`, `summary` and
`order`. The site sorts the pages of each folder by `order`. `docs/` holds
the internal documents, not the guide.

The code in a page comes from a region in a Roc file, so it builds. The Roc
file marks the region:

```roc
# region: game
launch = |_config| Launch.default
# endregion
```

The page marks the place for the region with two region lines around a
fenced block. The path is from the repository root:

```md
<!-- region: examples/cards/main.roc#game -->
<!-- endregion -->
```

`roc scripts/build.roc docs` replaces the lines between the two region lines
of a page with the region in a `roc` fenced block. Do not edit those lines by
hand. `docs --check` names each page and region that differs from its source.
It also names a missing file, a missing region and a region with no end line.

The API pages come from `##` comments in the platform and in the bundled
packages. Every exposed module, type and function has a `##` block directly
above its declaration. A `#` line between the block and the declaration
hides the block from `roc docs`. `roc docs` shows no `##` on a record field,
so the type's block describes its fields in a Markdown list. The `docs` step
names each item with no `##` comment, such as `platform: Light.point`, and
fails.

A page cannot hold the bundle URLs of its own release, because the URLs come
from the bundle hashes. The header block of a page holds markers instead:
`{{platform_url}}`, `{{linalg_url}}`, `{{mesh_url}}`, `{{ui_url}}`,
`{{camera_url}}`, `{{collide_url}}`, `{{controller_url}}`, `{{stream_url}}` and `{{roc_nightly}}`. The site replaces them. On GitHub, the page tells the
reader to get the values from the latest release.

Each Tutorial page is also the text of one Tour step. Two kinds of marker
change the page for the Tour and stay hidden on GitHub and in the desktop
Guide. Put each marker on its own line, outside a fenced block:

- `<!-- tour:skip -->` and `<!-- /tour:skip -->` around a desktop-only part:
  a `sh` or `diff` block, a download, "Before you start", "Run the game",
  "Play the game" or a Test section.
- `<!-- tour-only`, then the Tour text, then `-->` on its own line. The text
  shows only in the Tour.

Blocks do not nest. Put markers between paragraphs, so the desktop page keeps
its paragraphs. A Tour step starts from the app of the chapter before it, and
step 1 starts from `examples/tutorial/00-start/`, an empty window. The site
points each header path at the release URL of its bundle, so a header names
the platform and the bundled packages only by their repository path.
`roc scripts/tools.roc tour-content check` fails on a bad marker, a
desktop-only part outside a skip block, a missing step source, another header
path or a `shaders.json` in a step. The `tour` CI job runs it, builds the Tour
artifacts, lowers every step source with the compile worker, runs the
warm-against-cold stale check and drives the Preview in headless Chrome.

### macOS

```sh
cd sokol-odin/sokol && sh build_clibs_macos.sh && cd ../..
sh scripts/macos/build-miniaudio.sh
sh scripts/macos/build-basisu.sh
roc scripts/build.roc all
./examples/entity-game/entity-game.bin
```

On macOS, the script also calls `xcrun` to find compiler-rt and the SDK.

### Linux, in Docker

```sh
./scripts/linux/check.sh
```

The script needs Docker and runs on any machine that has it. It builds the
Docker image in `scripts/linux/`. In the Docker image, it builds the sokol GL
archives, the miniaudio archive and the bc7 archive. Then it runs the `all` command of the build script. Then it runs
each game under `xvfb-run` with software GL and `ROCCO_EXIT_AFTER_FRAMES=120`.
Each run passes on exit code 0 and one `Frame Count: 120` line. Then it runs
the Bridge check, the host check and `bench/check.sh`. The script builds
the debug and the release sokol archives. The script checks the local build.
`./scripts/linux/check.sh --release` checks the release build.

The first run builds the Docker image. On Apple silicon, Docker emulates
x86_64, so that first run takes several minutes. Later runs take about 15
seconds.

The Docker image writes into the same checkout as the macOS build. That is
why the Linux binary has its own name.

The check runs the game with no screen. To see the picture, build on a Linux
x64 desktop.

### Linux, on the machine

You need Odin and Roc on `PATH`, a C compiler, clang, glibc 2.39 or newer, and the
X11, Xi, Xcursor and GL libraries with their headers.

| Distro | Packages |
|---|---|
| Ubuntu, Debian | `build-essential clang libx11-dev libxi-dev libxcursor-dev libgl-dev libglx-mesa0` |
| Arch, tested on Omarchy through XWayland | `base-devel clang libx11 libxi libxcursor libglvnd mesa`. Omarchy has them all by default. |

```sh
cd sokol-odin/sokol && sh build_clibs_linux.sh && cd ../..
sh scripts/linux/build-miniaudio.sh
sh scripts/linux/build-basisu.sh
roc scripts/build.roc all
./examples/entity-game/entity-game_linux.bin
```

The link reads the committed CRT objects and stub shared libraries in
`platform/targets/x64glibc/`. The system libraries load at run time.
`build_clibs_linux.sh` builds the debug and the release
archives. It also builds modules the engine does not use, and it needs the
ALSA headers. `scripts/linux/in-container.sh` shows how to build only the
four archives the engine links.

### Windows

Run every step in one `cmd` window where `vcvars64.bat` has run, so that `cl`
and `lib` are on `PATH`. The Start menu calls this window the x64 Native
Tools Command Prompt.

Roc links x64win with no Visual Studio CRT. `build_sokol.cmd` builds the
sokol libraries with `/Zl /GS-`, so they name no CRT library. sokol's own
`build_clibs_windows.cmd` does not, and its libraries fail that link.
The C runtime comes from `ucrtbase.dll`. `build_miniaudio.cmd` builds
miniaudio with the same flags, and `build_basisu.cmd` also turns off C++
exceptions and RTTI, so the encoder needs no C++ runtime.

The import libraries in `platform/targets/x64win/` are committed, so the link
needs no Windows SDK and no `LIB` variable. `roc scripts/tools.roc
make-windows-import-libs` writes them from `scripts/windows-import-libs/` with
Zig 0.16.0. `roc scripts/tools.roc make-windows-import-libs --check` fails if
a committed library differs from its `.def` file. The sokol build still needs the Windows SDK for
`windows.h`, `d3d11.h` and `dxgi.h`.

```bat
scripts\windows\build_sokol.cmd
scripts\windows\build_miniaudio.cmd
scripts\windows\build_basisu.cmd
roc scripts\build.roc all
examples\entity-game\entity-game.exe
```

`lib.exe` prints warning LNK4044 for the `/PDB` and `/DEBUG` options. The
warnings are harmless. The tested setup is Visual Studio Build Tools 2026,
MSVC 14.51.

### Why there is no cross-compiling

- Roc refuses `x64glibc` from a machine that does not run Linux.
- `x64musl` cross-links from macOS but is always static. sokol needs the
  shared X11 and GL libraries, so `x64musl` cannot open a window.
- sokol's Windows build needs `cl` and the Windows SDK headers.

So each machine builds its own target. The Roc linker takes only files listed
in the `targets:` block of `platform/main.roc`, from
`platform/targets/<target>/`. The `inputs` step fills that directory for the
OS of the machine.

### Hot reload

`cd examples/entity-game && roc run main.roc`. Edit `main.roc`. The
running game picks up the new code and keeps its state. Hot reload needs the
dev backend, which is `roc run`'s default. `roc build` defaults to
`--opt=speed`. It is tested on macOS.

Hot reload keeps the state only when the `Model` type does not change. After
a change to the `Model` type, restart the game.

The host calls `launch` once per process, before the window opens. Hot reload
does not call it again. After a change to `launch`, restart the game.

### The host modes

`host`, `inputs` and `all` take a mode:

| Mode | Flag | Odin flags | Leak report | sokol and miniaudio archives | Use it for |
|---|---|---|---|---|---|
| local | none | `-debug -o:speed` | yes | debug, with sokol's validation layer | Daily work, on a game or on the engine. |
| debug | `--debug` | `-debug` | yes | debug, the same files as local | Work in a debugger. |
| release | `--release` | `-o:speed` | only with `--track-alloc` | release | CI and the bundle, so CI tests the files that ship. |

The first line that `host` and `inputs` print names the mode.

A local host loads and draws as fast as a release host. On an Apple M5 its
build takes 12 to 18 seconds. A debug host builds in about 1 second. It loads the
village about ten times slower and needs about five times the CPU time per
Frame. With `-o:size`, a build is about 3 seconds shorter, but each Frame of the
village takes about 20% more CPU time. So the local host uses `-o:speed`.
`-debug` also sets `ODIN_DEBUG`, so a local host logs a typed id that is
too high, as a debug host does.

`platform/main.roc` names the sokol archives with no mode, so it links the mode
that `inputs` copied last. Run `host` and `inputs` with the same mode. `web-host`
has no local mode: it builds a debug host, or a release host with `--release`.

`host` records the inputs of each build in `build/host/<target>.stamp`:

- the Odin command with its flags
- the version, the root and the program file of Odin
- the library that the build wrote
- the SHA-256 of each file that Odin read, and of each other source file in the
  same folders. These include the generated files, the sokol and Clay bindings,
  the `#load` files and Odin's own core library.

If they are all the same, `host` keeps the library. A change to an engine test
is not a change to the host. If a file changes during the build, or Odin's list
of files cannot be read, `host` writes no stamp and the next run builds again.
To force a build, delete the library.

### Step through the host in a debugger

Use the debug host. In a local host, the debugger finds the lines but most
variables are optimised away.

On macOS, the link that Roc does drops the debug map. In a game that
`build.roc` linked, `lldb` knows the names of the procedures but no source
lines. Link the game again with Apple's linker:

```sh
roc scripts/build.roc host --debug
roc scripts/build.roc inputs --debug
cd examples/pong
roc build --target=arm64mac --keep-temp --output=./pong.bin main.roc   # prints a temporary directory
xcrun --sdk macosx clang -arch arm64 <temporary directory>/*.o ../../platform/targets/arm64mac/*.a \
  -framework Cocoa -framework QuartzCore -framework Metal -framework MetalKit \
  -framework GameController -framework Security -o pong-debug.bin
lldb ./pong-debug.bin
```

## Layout

| Path | Contents |
|---|---|
| `engine/` | The Odin engine. Builds to one host library per target. |
| `engine/platform_darwin.odin`, `platform_linux.odin`, `platform_windows.odin` | The platform files. One per OS, selected by `#+build`. Each holds the expected sokol backend. `when ODIN_OS` may appear only in these files. |
| `engine/roc_platform_abi.odin` | Generated by `roc glue`. Do not edit. |
| `engine/seam.odin` | The Seam: the call protocol over the game calls. |
| `engine/roc_runtime.odin` | The Roc heap and the six hooks the Roc app calls. |
| `engine/shaders/` | Shader source in sokol-shdc annotated GLSL. |
| `engine/shader_basic.odin` | Generated by sokol-shdc, with MSL, GLSL and HLSL. Do not edit. |
| `engine/font_baked.odin` | Generated by `roc scripts/build.roc font`: the SDF atlas, the font and glyph metrics and the kerning pairs. Do not edit. |
| `packages/ui/Font.roc` | Generated by `roc scripts/build.roc font-table`: each font's character advances and kern pairs, for `Ui.measure`. Do not edit. |
| `packages/ui/TextCorpus.roc` | Written by the Odin test `test_text_corpus_matches_packages_ui` from the corpus in `engine/text_corpus_test.odin`: the host's widths and Clay's lines, which its expects compare with `Ui.measure` and `Ui.wrap`. Do not edit. |
| `scripts/fonts/` | Atkinson Hyperlegible Regular, JetBrains Mono Medium and Space Grotesk Medium, each with its OFL licence. The last two are the static files of google/fonts at commit `10a70807`, because the bake tool reads only the default weight of a variable font. |
| `platform/main.roc` | The platform: the header every game links against, the host wrappers, and the link inputs per target. |
| `platform/Key.roc` | Generated by `roc scripts/build.roc keys`. Do not edit. Games import it as `import pf.Key`. |
| `engine/key_tags.odin` | Generated by `roc scripts/build.roc keys`: the Key names that a Bridge request uses. Do not edit. |
| `platform/Vocabulary.roc` | The vocabulary types, among them `Node`, the tree of Groups, Draws, Lights, Colliders and Speakers in `Scene.nodes`. Games import them as `import pf.Vocabulary exposing [...]`. |
| `platform/Query.roc` | Builds the Queries a game puts in `Scene.queries`, for example `Query.contacts_of(owner)`. |
| `platform/QueryResults.roc` | Gives `QueryResults.empty`, which is what the first step gets. Tests use it. |
| `platform/Scene.roc` | Gives `Scene.empty`, the Scene a game starts a record update from in `view`. |
| `platform/Draw.roc` | Gives `Draw.default`, the Draw a game starts a record update from and puts in `Scene.nodes` as `Draw(...)`. |
| `platform/Sound.roc` | Builds the Play Command, for example `Sound.play(id)`, and reads a Sound's length with `Sound.duration(manifest, name)`. |
| `platform/Image.roc` | Gives `Image.default`, the Image a game starts a record update from, and reads an Image's id and size with `Image.resolve(manifest, name)` and `Image.size(manifest, name)`. |
| `platform/Prefab.roc` | Reads the Prefabs of a Manifest in `loaded`: `Prefab.nodes`, `Prefab.world` with `Prefab.identity`, `Prefab.tagged` and `Prefab.property`. `Prefab.node_id(placed, path)` gives the id of an expanded node. |
| `platform/Id.roc` | Makes the game's own ids for Draws, Groups and placed Prefabs: `Id.empty` and `ids.fresh()`. |
| `platform/Pose.roc` | Builds the Pose of a Draw with `Pose.still(clip, time)`, and wraps a Clip's time with `Pose.loop(time, duration)`. |
| `platform/Speaker.roc` | Gives `Speaker.default`, the Speaker a game starts a record update from and puts in `Scene.nodes` as `Speaker(...)`. |
| `platform/Launch.roc` | Gives `Launch.default`, the Launch a game returns from `launch` or starts a record update from. |
| `platform/Config.roc` | Gives `Config.empty`, the Config a test gives `launch` and `init`. |
| `platform/Input.roc` | Gives `Input.empty`, the Input a test gives `step`. |
| `platform/ManifestEntry.roc` | Gives `ManifestEntry.empty`, from which a test builds the Manifest that it gives `loaded`. |
| `platform/targets/arm64mac/` | `libhost.a`, the sokol Metal archives, `clay.a`, `miniaudio.a`, `bc7.a` and compiler-rt. Not committed. |
| `platform/targets/macos-sysroot/` | The stubs the macOS link reads. `roc scripts/tools.roc make-macos-sysroot` writes them. Committed. Do not edit. |
| `platform/targets/x64glibc/` | `libhost.a`, the sokol GL archives, `clay.a`, `miniaudio.a` and `bc7.a` are not committed. `roc scripts/tools.roc make-linux-stubs` writes the CRT objects and the stub shared libraries. They are committed. Do not edit them. |
| `platform/targets/x64win/` | `host.lib`, the sokol D3D11 libraries, `clay.lib`, `miniaudio.lib` and `bc7.lib` are not committed. `roc scripts/tools.roc make-windows-import-libs` writes the import libraries. They are committed. Do not edit them. |
| `examples/cards/` | A game with no entities: SPACE deals a card. |
| `examples/entity-game/` | A game with entities: WASD moves the player, the camera follows, pickups open a door. Its meshes are in `assets/meshes/` and its sky in `assets/sky/meadow/`. |
| `examples/pong/` | Two-player pong: W and S move the left paddle, UP and DOWN the right, SPACE pauses. Its `Scene.ui` shows the score, a banner when paused or won, and the keys. It is the UI test for CI. |
| `examples/bridge-echo/` | A game for the Bridge check: it Listens on the port `echo` and Tells each message back. It also Tells typed text, pastes and copy results, and copies its last message on Cmd+C or Ctrl+C. |
| `examples/debug-draw/` | A sentry whose sight line, hit mark, labels and Colliders show with debug drawing. D turns it off and on. |
| `examples/glow/` | A dark Scene with a glowing window and two orbs. Each orb is a glowing sphere with a Point Light that lights the floor. A ribbed panel with a normal map and an occlusion map hangs on the wall, and a small light circles in front of it. The Scene has bloom with a strength of 0.2. T cycles the tone map from Aces to AgX to Neutral, and B turns the bloom off and on. |
| `examples/glow/source/make_panel.py` | Builds `panel.glb`, the ribbed panel, with its normal map, its packed occlusion, roughness and metallic image, and `TANGENT`. Run it from the repository root with `python3 examples/glow/source/make_panel.py`. A rerun writes the same bytes. |
| `examples/mask/` | Cutout parts under a Sun. A double-sided and a single-sided chain-link fence stand in front of a red and a blue cube, a double-sided leaf turns above Pip, and Pip walks a circle with round holes in its shell. The camera circles the Scene. Space stops and starts the motion, and Left and Right turn the camera. |
| `examples/mask/source/make_props.py` | Builds the mask example's meshes: the two fences, the leaf and `pip_holes.glb` from the tutorial's `pip.glb`. Run it from the repository root with `python3 examples/mask/source/make_props.py`. A rerun writes the same bytes. |
| `examples/attach/` | Pip walks on the spot with an orb on its head and a lantern in its right hand. Each is an Attach to a Joint of Pip's Skin, so it follows the Walk Clip. Its `pip.glb` is a copy of the tutorial's. The Bridge check screenshots it half a Clip apart and checks that the lantern moved. |
| `examples/animation/` | Pip walks on the spot, and SPACE fades it into the Run Clip and back. `Mesh.synced_time` keeps Run at Walk's phase. The camera looks from the side, so the feet show against the ground. Its `ground.feet` turns on Grounding, so the fade does not sink Pip's feet. The Bridge check screenshots it mid-fade. `make_meshes.py` writes its `pip.glb`, the only copy with Run. |
| `examples/inventory/` | An inventory of four items made of Primitives. Each slot shows a Small Scene, and the chosen item has a large one that turns with a drag or the arrow keys. |
| `examples/farm/` | A farm that is split into parts: a clock, weather, crop plots, an inventory and a bell are each their own package, and `Village.roc` connects them. Pick a seed in the bar and click a plot. A click on a ripe crop harvests it. `guide/parts.md` explains the pattern. |
| `examples/primitives/` | The four Primitives: a plane for the ground, a cube, a sphere and a cylinder, with a cylinder stretched into a post and one squashed into a disc by the Draw scale. The Bridge check screenshots it and checks each cylinder's tint at points on its axis, so a missing cylinder, which draws the magenta Fallback mesh, fails. |
| `examples/prefabs/` | Loads `prefab/yard` from `assets/prefabs/`, which places `prefab/tree` three times at different scales and holds a Point Light, a spawn Marker and a lantern whose mesh is missing. `loaded` puts a cube on the Marker from `Prefab.world`. `view` sends one Prefab Node with a Hide of one tree and a red Replace of another tree's crown. |
| `examples/streaming/` | Loads the World `prefab/world`, 8 m squares in columns -1 to 1 and rows -1 and 0, and a base Pack with `mesh/tree`, which two squares share. Each square holds a crate and its box Collider, and a Heightfield tile. The Streaming policy of `packages/stream` picks the Chunks near the player, at most four, and the game sends its Unloads and Loads, each Chunk in a Pack of its own name. WASD walks the player on `Ground.tiles` of the resident tiles, around Solids built once from the World's tree. The player shows red in a held step: at spawn until its tile arrives, and at a square whose tile is pending. Each square gets one Raycast, so a Driver sees which crates the host keeps. The Bridge check runs it windowed and Headless, each with `ROCCO_LOAD_WORKERS` 0 and 2. It checks the `loaded` order of each step, the Raycast hits, the held steps and equal Scenes with and without workers, and in the window the crate colours. |
| `examples/third-person/` | A third-person character from the collide, controller and camera packages: a height-grid field with a slope, boxes, a yawed box, a sphere, a thin platform and a gap that only a glide crosses. WASD or the left stick moves, Space or South jumps and glides, and the arrows or the right stick turn the Orbit. `guide/third-person.md` copies its regions. |
| `editor/` | The package `Editor`, `Shell`, `Tree` and `Properties` that a project's own Shell imports. It names no platform type. |
| `editor/app/` | The Editor app: it opens a Prefab of any project, edits its Groups and saves them. With no arguments it shows the launcher. |
| `examples/widgets/` | A game for the Bridge check: every widget module of `packages/ui`: a button, a dropdown, an accordion, a scrolling log, a menu bar, tabs, icon tools, a tree, a card, value fields, number fields, a text field, a checkbox, a slider and nested split Panes, with the focus. It Tells each click on the port `widgets`. |
| `examples/tutorial/00-start/` | The starting source of Tour step 1: an app that opens an empty window. It is not a chapter. |
| `examples/tutorial/<nn>-<name>/` | One app for each tutorial chapter in `guide/tutorial/`. Each chapter starts from the one before it, so `git diff --no-index` of two `main.roc` files shows the change. |
| `examples/tutorial/source/make_meshes.py` | Builds `pip.glb`, the tutorial character with a 12-Joint Skin and the Clips Idle and Walk, into each chapter in its `CHAPTERS` list. It then keys a Run Clip and writes `pip.glb` with Idle, Walk and Run into `examples/animation`, so the chapter files do not change. It also writes `engine/testdata/skinned.glb`, the small skinned fixture for the loader tests. Run it from the repository root with `/Applications/Blender.app/Contents/MacOS/Blender --background --python examples/tutorial/source/make_meshes.py`. Tested with Blender 5.2.1. A rerun writes the same bytes. |
| `examples/tutorial/source/make_sounds.py` | Writes the tutorial Sounds `blip.wav`, `hum.wav` and `music.wav` into the `assets/sound/` folder of each chapter in its `CHAPTERS` list. Python standard library only: `python3 examples/tutorial/source/make_sounds.py`. A rerun writes the same bytes. |
| `packages/camera/` | The camera package: `look_at` and `follow`, the third-person `orbit` with `orbit_step`, `orbit_view` and `to_world`, `project` from the world to the window, and `unproject` from the pointer to a world ray. Games import it as `import cam.Camera as Cam`. |
| `packages/collide/` | The collide package for same-step collision in `step`. `Solids` files boxes and spheres in a grid and pushes a capsule out of them. `Ground` answers the surface under a point from a plane, a height grid, the resident Heightfield tiles of a World or the tops of Solids. It imports `packages/linalg`. Games import it as `import collide.Solids` and `import collide.Ground`. |
| `packages/controller/` | The controller package for a third-person character. `Controller.step` turns an Intent into a move over a Ground and around Solids in the same step: walk, gallop, jump, glide, coyote time, the jump buffer, step-up, Stick to ground and the slope limit. Tuning sets the numbers. It imports `packages/collide` and `packages/linalg`. Games import it as `import controller.Controller`. |
| `packages/stream/` | The Streaming policy for a World. `Streaming.update` takes the player's position and returns the Chunks to unload, then the Chunks to load, nearest first, under the `max_requests` and `max_chunks` caps. It imports nothing. Games import it as `import stream.Streaming`. |
| `packages/mesh/` | The mesh package resolves mesh ids from the manifest with `primitive` and `resolve`, Clip ids and durations with `clip` and `clip_duration`, and a fade Clip's time at the main Clip's phase with `synced_time`. Games import it as `import mesh.Mesh as Mesh`. |
| `packages/ui/` | The UI package for the `Scene.ui` tree. Games write `Panel(config, [...])` and `Text(...)` themselves and take the configs from here: `default_panel` holds Clay's defaults, `label` gives a Text with the Text defaults, and `float_at`, `panel` and `pad_all` are small helpers. `measure`, `fit` and `wrap` measure, cut and wrap text with the host's font numbers. Games import it as `import ui.Ui`. The widget modules `Button`, `Focus`, `Dropdown`, `Accordion`, `Scroll`, `MenuBar`, `Tabs`, `TreeView`, `Card`, `ValueField`, `TextField`, `NumberField`, `Checkbox`, `Slider` and `Split`, with `Shortcut` for a key with Cmd or Ctrl and `Widget` for their shared types, keep their state in the game's Model and return a `Ui.Node`. The game turns it into an Element with `Node.build`. |
| `bench/model-size/` | The idiomatic Model size bench game: `step` moves N entities, N from the first Arg, and `view` always returns 100 Draws. The Seed places the entities. |
| `bench/model-size/positions.golden` | The entity positions of `bench/model-size` after 600 steps at Seed 7 and N=100. The Roc game and its twin both check them. |
| `bench/model-size/model.golden` | The full Model of `bench/model-size` after 600 steps at Seed 7 and N=100. The idiomatic and the tuned game both check it. |
| `bench/model-size-tuned/` | The tuned Model size bench game: the behaviour of `bench/model-size`, with a `step` that keeps the entity list unique and walks it once. |
| `bench/model-size-twin/` | The Odin twin of `bench/model-size`: the same Model fields and the same logic through the same run loop. |
| `bench/empty-step/` | The Model size bench game with a `step` that does nothing: the lower limit of the seam. |
| `bench/colliders/` | The Colliders bench game: `step` moves N Colliders, N from the first Arg, and `view` asks 8 raycasts, 8 overlaps and one ContactsOf. The arena grows with N, so each Collider keeps 4 square units. The Seed places the Colliders. |
| `bench/colliders/colliders.golden` | The Colliders of `bench/colliders` after 600 steps at Seed 7 and N=100. The Roc game and its twin both check them. |
| `bench/colliders-twin/` | The Odin twin of `bench/colliders`: the same Colliders, motion and Queries through the same run loop. |
| `bench/draws/` | The Draws bench game: `step` moves N primitive cubes, N from the first Arg, and `view` returns one Draw per cube under one Sun with shadows on. The cubes stay in a fixed square at every N. The Seed places the cubes. |
| `bench/prefabs/` | The Prefab cost bench game: N still cubes from `prefab/grid-N`, N 1500 or 20000 from the first Arg. The second Arg picks the mode: `draws` builds N root Draws in `view`, `kept` builds them once in `loaded`, and `prefab` sends one Prefab Node that expands into the N Draws. Set `ROCCO_ASSETS` to its `assets/` folder when the binary is elsewhere. |
| `bench/ui/` | The UI bench game: N Panel and Text elements, N from the first Arg, in one column of N / 2 cells. One lit cell moves each step. It has no Draws. Run it with `--windowed`, so the UI curve has the render Spans too. |
| `bench/analyse.py` | Turns the runs of one bench game at one N into a summary JSON in `bench/out/results/`, or in the directory you name. |
| `bench/chart.py` | Draws one SVG curve per bench game from the summaries. |
| `bench/machine.py` | Prints the machine, the OS and the power state of a sweep as JSON. `--check` fails unless the machine is ready for a reference run. |
| `bench/realclock.py` | Summarises one real-clock run of an example with the Spans. |
| `bench/reference-run.sh` | Runs the reference run in `docs/guides/benchmarks.md`: every bench game and Odin twin, the real-clock run, the charts and the headline figure. |
| `bench/results/` | The committed summaries of the reference runs, one directory per date and machine. |
| `bench/compare_chart.py` | Draws the `step` Span of several bench games against N on one SVG: `twin`, `tuned` or `colliders`. |
| `bench/check.sh` | Runs `roc check` and `roc test` on every bench game and `odin test` on every Odin twin. |
| `bench/shared/` | The Roc package that every Roc bench game imports: the N Arg, the random generator and the test helpers. |
| `bench/roc-heap/` | The Roc heap micro benchmark: alloc and free pairs and realloc lists through the Roc heap hooks. `odin run bench/roc-heap -o:speed -out:build/roc-heap` runs it. |
| `scripts/build.roc` | The build script. Its `target` command gives the check scripts the Roc target, binary suffix and host library. |
| `scripts/Keys.roc` | The Key generator. `build.roc` imports it to write `platform/Key.roc`. |
| `scripts/HostStamp.roc` | The record of the inputs of a host build. `build.roc` imports it to skip a build that would change nothing. |
| `scripts/FontTable.roc` | The font table generator. `build.roc` imports it to write `packages/ui/Font.roc`. |
| `scripts/Regions.roc` | The region copy. `build.roc` imports it to copy each region into the `guide/` pages. |
| `scripts/DocCheck.roc` | The missing-comment check. `build.roc` imports it to find each API item with no `##` comment. |
| `scripts/RocLint.roc` | `roc scripts/tools.roc roc-lint` checks every `.roc` file for five rules that a check finds more reliably than a reviewer. Pre-push and CI's generated job run it. |
| `scripts/roc-lint-allow.txt` | The roc-lint findings that the code keeps for now, one `<path>: <rule>: <subject>` per line. A line that matches no finding fails roc-lint. New code fixes its findings. |
| `scripts/roc-lint-fixture/` | One finding for each roc-lint rule. CI checks that `roc-lint scripts/roc-lint-fixture` finds each. |
| `guide/` | The docs for game authors. `guide/install.md` is the first page. `guide/tutorial/` holds the tutorial chapters and `guide/images/` their screenshots. See "Docs". |
| `tour/roc-patches/` | The Roc patches that the Tour carries, one `.patch` file per change, each with a header that states its upstream status. |
| `tour/compile-worker/` | The Tour compile worker: `build.zig` embeds the pinned Roc in a wasm32 module, `js/compile-worker.mjs` is its JS API and `test/` lowers Tutorial games with it. |
| `scripts/TourContent.roc` | `roc scripts/tools.roc tour-content check`: checks the Tour markers in the Tutorial pages and the Tour step sources. The `tour` CI job runs it. |
| `scripts/Tour.roc` | `roc scripts/tools.roc tour build` builds the compile worker and the Preview into `build/tour/` with one build id, and writes `manifest.json`. `--only worker` or `--only host` builds one of them. `tour pack` writes `tour.tar.gz` and `tour check` checks it; the release job runs both. |
| `scripts/TourWorker.roc` | Builds the compile worker and writes the source bundle into `build/tour/compile-worker/`. `Tour.roc` runs it. |
| `scripts/TourHost.roc` | Builds the Tour host and writes the Preview folder into `build/tour/preview/`. `Tour.roc` runs it. |
| `scripts/WebData.roc` | Writes a Web page's `index.data.js`, lists the assets, picks the files that go into `index.data`, writes the asset file list and checks itch.io's 1,000 file limit, as `scripts/rocco_web.py` does. The Tour host uses it. |
| `tour/host/` | The Tour host: `tour_glue.c` (the game calls and the output hooks), `host.html`, the Preview loader `preview.js`, and `test/`, which drives the Preview in headless Chrome. |
| `scripts/RocPatches.roc` | `roc scripts/tools.roc roc-patches`: downloads the pinned Roc into `build/roc-src/`, copies it and applies every patch in `tour/roc-patches/`. `check` fails if a patch does not apply or if `platform/main.roc` does not pin `ROC_PIN`. |
| `scripts/tools.roc` | The tools app. `alloc-check` checks the allocations per fixed step. `basisu-check` compares `basis_universal/` with upstream. `ci-wait` waits for CI. `gpu-timing-check` runs the D3D11 timestamp fixture on Windows and checks its CSV. `gpu-timing-summary` summarises a D3D11 GPU timing CSV. `host-check` checks that linking cards, entity-game and pong does not change the host library or the glue. `macos-sysroot-evidence` adds a symbol and its evidence to the macOS catalog. `make-linux-stubs` writes the Linux stubs. `make-macos-sysroot` writes the macOS link stubs. `make-windows-import-libs` writes the Windows import libraries. `page-shot` opens a web build in a Chrome window, prints its console and the state of its AudioContext before and after a key press, and saves a screenshot. `pre-push` runs the checks of the pre-push hook. `project` makes a new game from the Editor's Template or checks the Template. `roc-lint` checks the `.roc` files for five rules. `release` points an app at the bundle URLs, writes the release notes, and packs and checks the docs. `roc-patches` applies the Tour's Roc patches. `run-games` runs each named game for some frames and checks its exit code and its `Frame Count` line. `runner` starts the Editor with a Runner. `runner-check` drives a Runner with a small game. `sdk` bundles the platform and the packages. `serve` serves a folder, such as a web build, on 127.0.0.1. `tour` builds, packs and checks the Tour artifacts. `tour-content` checks the Tour markers and step sources. `test` runs `roc check` and `roc test` on every entry file in `scripts/TestFiles.roc`, then the portable Odin tests. `web-pixel-check` compares a native and a web screenshot of one frame. `worktree` adds a git worktree or sets one up, on macOS. Each tool is a module, such as `scripts/TestAll.roc`. |
| `scripts/WebPixelCheck.roc` | `roc scripts/tools.roc web-pixel-check <native png> <web png> [--tolerance N] [--limit N]` counts the pixels with a colour channel that differs by more than the tolerance, and fails above the limit. The `web-pixels` CI job runs it on the native and web pong frames. |
| `scripts/AllocCheck.roc` | `roc scripts/tools.roc alloc-check`: checks the allocations per fixed step of cards, entity-game, pong and tutorial chapter 10. |
| `scripts/MakeMacosSysroot.roc` | `roc scripts/tools.roc make-macos-sysroot` writes `platform/targets/macos-sysroot/` from `scripts/macos-sysroot/interfaces.json`. `--check` fails if a committed file differs. `--audit` lists the archive references that the catalog does not cover. |
| `scripts/macos-sysroot/` | The reviewed catalog of macOS system symbols and its `PROVENANCE.md`. |
| `scripts/MacosSysrootEvidence.roc` | `roc scripts/tools.roc macos-sysroot-evidence <library> <symbol> <url>` fetches the evidence for one symbol and adds it to the catalog. |
| `scripts/Sdk.roc` | `roc scripts/tools.roc sdk bundle <dir> [--base <url>]` bundles the platform and each package into `<dir>`; the release job runs it. `sdk candidate <dir>` also adds the external authoring fixture, `candidate.json` and `SHA256SUMS`; CI runs it on each PR. `sdk packages` prints the bundled names, one a line, for the CI steps that loop over them. |
| `scripts/MakeLinuxStubs.roc` | `roc scripts/tools.roc make-linux-stubs` writes the CRT objects and stub shared libraries in `platform/targets/x64glibc/` with Zig. `--check` fails if a committed file differs. `--audit` lists the archive references that the catalog does not cover. |
| `scripts/GpuTimingCheck.roc`, `scripts/gpu-timing-check/` | `roc scripts/tools.roc gpu-timing-check [--out <dir>]` builds the fixture with the production D3D11 timestamp hooks, runs it for 120 frames and checks its `gpu.csv`. It writes `gpu.csv`, `native.log` and `evidence.json` to `build/gpu-timing-check/`. Native Windows only. |
| `scripts/GpuTimingSummary.roc` | `roc scripts/tools.roc gpu-timing-summary <csv> --first-frame N --last-frame N [--out <json>]` prints the GPU timing summary of a frame range as JSON. |
| `scripts/lib/` | The package that the tools import as `lib`: `CsvProblem` gives the text of a roc-parser CSV error with its line, and `JsonValue` reads JSON as Python's `json.loads` does and writes it as `json.dumps(indent=2)` does. |
| `scripts/io/` | The package that tools.roc and the check apps import as `io`. It names the platform, so it holds the effects that the pure `scripts/lib/` leaves out: `BridgeIo.io` for `lib.Driver`. |
| `scripts/LinkStubs.roc` | The code that the stub generators share: the Zig version check, the catalog key check and the audit filter. |
| `scripts/linux-stubs/` | The CRT assembly sources, the catalog `stubs.json`, and a `README.md` that says how to change a stub. |
| `scripts/MakeWindowsImportLibs.roc` | `roc scripts/tools.roc make-windows-import-libs` writes the import libraries in `platform/targets/x64win/` from the `.def` files with Zig. `--check` fails if a committed library differs. |
| `scripts/windows-import-libs/` | The `.def` files, one per DLL, and a `README.md` that says how to change one. |
| `scripts/host_fltused.py` | Runs after each x64win host build. It turns the `_fltused` of Odin's `-no-crt` runtime into a weak external, so a Roc `--opt=speed` object, which defines its own, links in either order. A dev backend build falls back to the runtime's. |
| `scripts/windows/build_sokol.cmd` | Builds the sokol D3D11 libraries with no CRT library names. |
| `scripts/miniaudio/rocco_miniaudio.c` | The one C file of the miniaudio archive: its defines, miniaudio and stb_vorbis. |
| `scripts/macos/build-miniaudio.sh`, `scripts/linux/build-miniaudio.sh`, `scripts/windows/build_miniaudio.cmd` | Build the debug and release miniaudio archive for each OS into `build/miniaudio/`. |
| `scripts/basisu/rocco_bc7.cpp` | The one C++ file of the bc7 archive: the `bc7f` encoder of basis_universal behind three C functions. |
| `scripts/macos/build-basisu.sh`, `scripts/linux/build-basisu.sh`, `scripts/windows/build_basisu.cmd` | Build the bc7 archive for each OS into `build/basisu/`. Every host mode takes the same optimised archive. |
| `scripts/BasisuCheck.roc` | `roc scripts/tools.roc basisu-check` compares the files in `basis_universal/` with the upstream commit that its `README.md` names. Pre-push runs it when one changes. |
| `scripts/Project.roc` | `roc scripts/tools.roc project new <folder> [--name <name>] [--engine <path>]` makes a new game from `editor/app/assets/template`. `project check` makes one with the release and one with this engine, then checks, tests, builds and runs each one. CI runs it on macOS, Linux and Windows. |
| `scripts/Target.roc`, `scripts/GameBuild.roc`, `scripts/RocVersion.roc` | What a build is for and the commands that build a game. `scripts/build.roc` and the Runner share them. |
| `scripts/Runner.roc`, `scripts/RunnerState.roc`, `scripts/RunnerLog.roc` | `roc scripts/tools.roc runner [<project> [<prefab>]]` starts the Editor with a Runner, which builds, starts and stops its game. `docs/guides/runner.md` gives the requests. |
| `scripts/RunnerCheck.roc`, `scripts/runner-game/` | `roc scripts/tools.roc runner-check` drives the Runner with a small game: a compiler error, play, pause, step, stop, an end, a crash, a Restart, a wrong token, a client that leaves and a killed Runner. Then it plays the game from a real Editor: a crash, an edit, Play again, pause, step and a close of the window. CI runs it on macOS, Linux and Windows. |
| `scripts/Screenshot.roc` | `roc scripts/tools.roc screenshot [--web [--headless]] <game> <out.png> [steps] [-- <arg>...]` runs a game, or its web page in Chrome, with the Bridge and saves a frame to a PNG. |
| `scripts/WebPage.roc` | Runs a web page in Chrome with the Bridge for `screenshot --web` and `bridge-check --web`. It starts `bridge relay` and `serve` as child processes. |
| `scripts/Bridge.roc`, `scripts/Relay.roc`, `scripts/io/BridgeIo.roc` | `roc scripts/tools.roc bridge`: the Bridge Driver CLI with one command per op, `tell` included, and the Relay for a web page. `step --pointer X,Y` sets the pointer. `--devices` says hello with devices on first, so the real devices reach the game during the op. The package `scripts/io/` gives `lib.Driver` the socket and the clock, for tools.roc and the check apps. |
| `scripts/lib/Driver.roc` | The Bridge Driver library for Roc tools and check apps: one call per op, the PNG readers `png_size` and `png_rgba`, and the pixel counts `changed_pixels` and `png_changed_pixels`. |
| `scripts/lib/Serve.roc` | The static file server for one folder on 127.0.0.1: GET and HEAD, the content types of a web build, and one `poll!` round at a time, so a tool can poll other sockets between rounds. |
| `scripts/ServeFolder.roc`, `scripts/ServeIo.roc` | `roc scripts/tools.roc serve [--port <port>] <dir>` serves a folder with `lib.Serve` until it is stopped. `ServeIo` gives `lib.Serve` its effects on basic-cli. |
| `scripts/lib/Checks.roc` | The shared steps of a Bridge check for Roc tools and check apps: `run_game!` starts a game on a free port and drives it, `run!` does the same for any game binary with arguments, `checker` prints each PASS line, `project` finds a world point's pixel, and `binary_suffix!` and `odin_link_flags!` read `roc scripts/build.roc target`. |
| `scripts/BridgeCheck.roc` | `roc scripts/tools.roc bridge-check [--web [--headless]] [<out.png>]`, the Bridge check. `--web` drives only two pages: the text field of widgets, and glow, which it visits twice to check the textures that the browser keeps. Without it, the check drives tutorial chapter 3, checks Pip's movement and the screenshot size, then drives chapter 8 to a pickup and checks the `Play` in the `step` reply, then walks Pip in chapter 9 with a Bridge pad's stick, then walks Pip in chapter 10 and checks its Pose and that its screenshot differs from the still one, then screenshots attach half a Walk Clip apart and checks that the lantern on Pip's hand moved, then screenshots primitives and checks each cylinder's tint on its axis and the post's height, then screenshots animation mid-fade with Grounding on and checks its `ground.feet` and Pip's shoes, then checks pong's nested Panels in the `scene` reply. It drives bridge-echo first: two tells come back as Tell Commands in the step reply, and a tell on a port nobody listens to is dropped. It then points at bridge-echo's tagged Panels and reads ui.over, ui.scroll and a click Tell. It types and pastes text and copies a message with devices off. With devices on, it injects typed text, a paste and a real click on bridge-echo's button and reads the Tell. A second run of bridge-echo has `ROCCO_STORE` in the temporary folder: it asks about five folders, saves and removes values, restarts with Args that need quotes, and reads the Args, the values and the time of `ROCCO_START_TIME` after the restart. Five more runs of bridge-echo set `ends_with_driver` and must exit with code 0 when the check closes its connection: in Lockstep, while the run plays, in a pause, and during a `step` in a window and in Headless. The Editor then runs with a `ROCCO_STORE` of its own: the first run, a folder with no assets, a copy of `examples/prefabs` by its path, a new name that Save and leave writes, the recent project, a missing folder and a remove. Last it drives widgets with pointer requests: the thumb drag, the wheel, stick to bottom, Tab focus, the accordion, a dropdown item over another button and a press outside the menu, then the menu bar by pointer and by keys, an icon tool, the tree and the tabs, then the checkbox, the slider and the handles of the split Panes. Then it screenshots glow twice, with the circling light left and then right of the ribbed panel. The neon must show teal, and the flank of each rib that faces the light must be brighter than the other. Then it taps T twice and checks that each pair of tone map screenshots changes at least ten times as many pixels as one step of the light does. Last it taps B off and on, and checks that a ring of pixels around the window is brighter with bloom, by at least ten times what one step of the light changes. A lit patch of floor far from every bright surface must not get brighter. Then it starts glow twice with one empty `ROCCO_IMPORT_CACHE`: the second start must read every copy that the first one made, and show the same pixels. Last it drives streaming windowed and then Headless, each with `ROCCO_LOAD_WORKERS=0` and then with 2 workers, and checks that both worker counts give the same Scenes. It checks that the World and the base Pack, then the policy's first four Chunks, fire `loaded` in Load order, each in the step after its Load. The player is held at spawn until its tile arrives, then walks east with D and is held at the pending tile of square (1, 0). A walk south lets the policy unload square (-1, -1), the Chunk of square (1, 0) fires `loaded`, and D then walks into it with no held step. The Raycast hits show only the crates of loaded Chunks. The game keeps only the Heightfield tiles of loaded Chunks, and each tile's marker sits at the height of the tile's sample. In the window, each such crate shows its colour and every other square shows the ground. Pass a path such as `build/bridge-check/bridge-check.png` to keep the screenshots; CI does, and keeps them as artifacts. |
| `scripts/linux/` | The Linux Docker image, the script that runs in it, and `check.sh`, the wrapper that runs the check from any machine with Docker. |
| `sokol-odin/` | Submodule: floooh/sokol-odin. The engine imports its `sokol/` folder. |
| `glue/` | Submodule: the roc-odin-glue spec. |
| `clay/` | Submodule: nicbarker/clay. The engine imports `bindings/odin/clay-odin/`. |
| `miniaudio/` | Submodule: mackron/miniaudio at `0.11.24`. `scripts/miniaudio/rocco_miniaudio.c` compiles it. |
| `basis_universal/` | Copied files of BinomialLLC/basis_universal, unmodified, with its licence. `scripts/basisu/rocco_bc7.cpp` compiles them. |
| `docs/DESIGN.md` | The design. Read first. |
| `docs/ROADMAP.md` | The destination, the order of the arcs and what is out of scope. dex holds the milestones. |
| `docs/guides/benchmarks.md` | How the benchmarks measure, how to repeat a run, and the reference results. |
| `GLOSSARY.md` | The domain glossary: the words rocco uses and the ones it avoids. |
| `docs/CONCEPTS.md` | The general graphics and memory concepts the engine is built from. |

