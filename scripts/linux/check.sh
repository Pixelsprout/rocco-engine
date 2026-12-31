#!/bin/sh
# Stays shell: container entry (scripts/README.md).
# Build the Linux image, then run scripts/linux/in-container.sh inside it:
# the shader tools tests, every game built for x64glibc, the docs check, the
# Roc tests, a run of each game, the Bridge check, the host check and the
# bench games.
# Needs Docker. Pass --release to check the release build instead of the local one.
set -eu
cd "$(dirname "$0")/../.."
start=$(date +%s)
docker build --platform linux/amd64 -t rocco-linux scripts/linux
docker run --rm --platform linux/amd64 -v "$PWD":/work rocco-linux sh scripts/linux/in-container.sh "$@"
echo "== check.sh took $(( $(date +%s) - start ))s"
