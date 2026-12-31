#!/bin/sh
# Stays shell: native build glue (scripts/README.md).
# Builds the bc7 archive from scripts/basisu/rocco_bc7.cpp into build/basisu/.
# It has no debug build: an unoptimised encoder makes a debug host load slowly.
# The -f flags are the ones that basis_universal's CMakeLists.txt sets, and the
# ones that keep the C and C++ runtimes out of the object.
set -eu
cd "$(dirname "$0")/../.."

out=build/basisu
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
o=$tmp/bc7.o

echo "== bc7 archive"
MACOSX_DEPLOYMENT_TARGET=10.13 clang++ -c -std=c++17 -O2 -DNDEBUG -w -arch arm64 \
	-fno-strict-aliasing -ffp-contract=off -fno-math-errno \
	-fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-c++-static-destructors -fno-stack-protector \
	scripts/basisu/rocco_bc7.cpp -o "$o"
rm -f "$out/bc7_macos_arm64.a"
ar rcs "$out/bc7_macos_arm64.a" "$o"
