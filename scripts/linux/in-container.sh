#!/bin/sh
# Stays shell: container entry (scripts/README.md).
# Runs inside the image from scripts/linux/Dockerfile with the repo at /work.
# Builds every game, checks the docs, and runs native rendering and host seams.
# Pass --release to build the release host and inputs.
set -eu
cd /work
# The bench records the git hash. The mounted checkout has another owner, so
# git refuses it without this.
git config --global --add safe.directory /work

FRAMES=1

echo "== toolchain"
odin version
roc version

sh scripts/linux/build-sokol.sh
sh scripts/linux/build-miniaudio.sh
sh scripts/linux/build-basisu.sh

# The timeout turns a hang into a failure instead of a stuck container.
RUN="timeout 600 xvfb-run -a env LIBGL_ALWAYS_SOFTWARE=1"
python3 platform/shader-tools/tests/contract/install.py

# A failed check does not stop the next one, so one run shows every failure.
# Only a step that later ones need, such as the build, ends the script.
failed=""
check() {
	name=$1
	shift
	echo "== $name"
	"$@" || failed="$failed
  $name"
}

check "shader contract" $RUN python3 platform/shader-tools/tests/contract/contract.py --shdc build/shader-tools/sokol-shdc --check --run
check "shader assets" $RUN python3 platform/shader-tools/tests/assets/native.py --shdc build/shader-tools/sokol-shdc
check "shader tools" env ROCCO_SHDC=build/shader-tools/sokol-shdc python3 -m unittest discover -s platform/shader-tools/tests -p test_shader_assets.py

# The CI job fails if the shaders differ from the committed files.
check "engine shaders" env ROCCO_SHDC=build/shader-tools/sokol-shdc roc scripts/build.roc shaders
roc scripts/build.roc all "$@"

check "docs check" roc scripts/build.roc docs --check

check "Roc tests" roc scripts/tools.roc test --packages --roc

check "run games" env RUN_PREFIX="$RUN" roc scripts/tools.roc run-games "$FRAMES" cards entity-game pong bridge-echo glow mask widgets clustered-lights particles inventory farm streaming tutorial/00-start tutorial/01-window tutorial/02-character tutorial/03-moving tutorial/04-lights tutorial/05-pickups tutorial/06-door tutorial/07-hud tutorial/08-sound tutorial/09-gamepad tutorial/10-animation

# CI uploads the screenshots from build/bridge-check.
check "Bridge check" env RUN_PREFIX="$RUN" roc scripts/tools.roc bridge-check build/bridge-check/bridge-check.png

check "Runner check" $RUN roc scripts/tools.roc runner-check

# The web job takes the same frame in Chrome, and the web-pixels job compares them.
check "pong screenshot" $RUN roc scripts/tools.roc screenshot pong build/bridge-check/pong-native.png 60

check "project check" roc scripts/tools.roc project check

check "host check" roc scripts/tools.roc host-check

check "bench games" sh bench/check.sh

if [ -n "$failed" ]; then
	echo "These checks failed:$failed" >&2
	exit 1
fi
