#!/bin/sh
# Stays shell: native build glue (scripts/README.md).
# Builds the bc7 archive from scripts/basisu/rocco_bc7.cpp into build/basisu/,
# with the same flags as scripts/macos/build-basisu.sh. It needs clang, as odin
# does, because gcc cannot leave out the static destructors. -msse4.1 is safe:
# Odin's default x64 target already needs it.
set -eu
cd "$(dirname "$0")/../.."

out=build/basisu
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
o=$tmp/bc7.o

echo "== bc7 archive"
clang++ -c -std=c++17 -O2 -DNDEBUG -w -fPIC -msse4.1 -U_FORTIFY_SOURCE \
	-fno-strict-aliasing -ffp-contract=off -fno-math-errno \
	-fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-c++-static-destructors -fno-stack-protector \
	scripts/basisu/rocco_bc7.cpp -o "$o"
rm -f "$out/bc7_linux_x64.a"
ar rcs "$out/bc7_linux_x64.a" "$o"
