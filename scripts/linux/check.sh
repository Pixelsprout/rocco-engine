#!/bin/sh
# Stays shell: container entry (scripts/README.md).
# Build the Linux image, then build every game for x64glibc inside it, run
# each one, and run the alloc check and the host check.
# Needs Docker. Pass --release to check the release build.
set -eu
cd "$(dirname "$0")/../.."
start=$(date +%s)
docker build --platform linux/amd64 -t rocco-linux scripts/linux
docker run --rm --platform linux/amd64 -v "$PWD":/work rocco-linux sh scripts/linux/in-container.sh "$@"
echo "== check.sh took $(( $(date +%s) - start ))s"
