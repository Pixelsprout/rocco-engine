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

# The timeout turns a hang into a failure instead of a stuck container.
RUN="timeout 600 xvfb-run -a env LIBGL_ALWAYS_SOFTWARE=1"
python3 platform/shader-tools/tests/contract/install.py
$RUN python3 platform/shader-tools/tests/contract/contract.py --shdc build/shader-tools/sokol-shdc --check --run
$RUN python3 platform/shader-tools/tests/assets/native.py --shdc build/shader-tools/sokol-shdc
ROCCO_SHDC=build/shader-tools/sokol-shdc python3 -m unittest discover -s platform/shader-tools/tests -p test_shader_assets.py

# The CI job fails if the shaders differ from the committed files.
ROCCO_SHDC=build/shader-tools/sokol-shdc roc scripts/build.roc shaders
roc scripts/build.roc all "$@"

echo "== docs check"
roc scripts/build.roc docs --check

roc scripts/tools.roc test --packages --roc

RUN_PREFIX="$RUN" roc scripts/tools.roc run-games "$FRAMES" cards entity-game pong bridge-echo glow mask widgets clustered-lights particles inventory streaming tutorial/00-start tutorial/01-window tutorial/02-character tutorial/03-moving tutorial/04-lights tutorial/05-pickups tutorial/06-door tutorial/07-hud tutorial/08-sound tutorial/09-gamepad tutorial/10-animation

# CI uploads the screenshots from build/bridge-check.
RUN_PREFIX="$RUN" roc scripts/tools.roc bridge-check build/bridge-check/bridge-check.png

# The web job takes the same frame in Chrome, and the web-pixels job compares them.
$RUN roc scripts/tools.roc screenshot pong build/bridge-check/pong-native.png 60

echo "== project check"
roc scripts/tools.roc project check

echo "== host check"
roc scripts/tools.roc host-check

echo "== bench games"
sh bench/check.sh
