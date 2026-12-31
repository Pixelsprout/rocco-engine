#!/bin/sh
# Stays shell: bootstrap (scripts/README.md).
# Pins the Odin, Roc and emscripten that CI uses on this machine.
# scripts/linux/Dockerfile holds the one copy of the pins.
#
#   sh scripts/toolchain.sh check          Compare odin, roc and emcc on PATH with the pins.
#   sh scripts/toolchain.sh install        Download the pinned Odin and Roc into ~/tools.
#   sh scripts/toolchain.sh install-linux-roc  Prepare the web screenshot image context and print its path.
#   sh scripts/toolchain.sh install-emsdk  Install the pinned emscripten into ~/tools/emsdk.
#   sh scripts/toolchain.sh path           Print the pinned directories, PATH style.
#   sh scripts/toolchain.sh run <cmd...>   Run a command with the pinned compilers first on PATH.
#
# Only the web host build needs emcc, so check reports a missing emcc without failing.
#
# A local source build of Odin can carry the same dev-2026-11 tag and still
# differ from the release archive CI downloads. check compares the commit.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tools=${ROCCO_TOOLS:-$HOME/tools}

pin() {
	sed -n "s/^ARG $1=//p" "$root/scripts/linux/Dockerfile"
}

odin_release=$(pin ODIN_RELEASE)
roc_release=$(pin ROC_RELEASE)
emsdk_version=$(pin EMSDK_VERSION)

download() {
	url=$1
	dir=$2
	tmp=$dir.partial
	rm -rf "$tmp"
	mkdir -p "$tmp"
	echo "== $url"
	curl -fsSL "$url" -o "$tmp/archive.tar.gz"
	tar xzf "$tmp/archive.tar.gz" -C "$tmp" --strip-components=1
	rm "$tmp/archive.tar.gz"
	mv "$tmp" "$dir"
}

# Docker can run the Linux image on hosts without native compiler pins.
if [ "${1:-}" = install-linux-roc ]; then
	asset=roc-linux_x86_64-$roc_release
	dir=$root/build/web-shot/$asset
	[ -x "$dir/roc" ] ||
		download "https://github.com/roc-lang/roc/releases/download/$roc_release/$asset.tar.gz" "$dir" >&2
	echo "$dir"
	exit 0
fi

case "$(uname -s)-$(uname -m)" in
Darwin-arm64)
	odin_asset=odin-macos-arm64-$odin_release
	roc_asset=roc-macos_apple_silicon-$roc_release
	;;
Linux-x86_64)
	odin_asset=odin-linux-amd64-$odin_release
	roc_asset=roc-linux_x86_64-$roc_release
	;;
*)
	echo "toolchain.sh: no pinned download for $(uname -s)-$(uname -m). See CONTRIBUTING.md." >&2
	exit 2
	;;
esac

odin_dir=$tools/$odin_asset
roc_dir=$tools/$roc_asset
# One emsdk folder holds the active emscripten. emsdk tags each release with
# the same version, so the pin also fixes the installer.
emsdk_dir=$tools/emsdk
emcc_dir=$emsdk_dir/upstream/emscripten

# The release archive is the only place the pinned Odin commit is written down.
odin_commit() {
	"$odin_dir/odin" version | sed -n 's/.*:\([0-9a-f]*\)$/\1/p'
}

install() {
	mkdir -p "$tools"
	[ -x "$odin_dir/odin" ] ||
		download "https://github.com/odin-lang/Odin/releases/download/$odin_release/$odin_asset.tar.gz" "$odin_dir"
	[ -x "$roc_dir/roc" ] ||
		download "https://github.com/roc-lang/roc/releases/download/$roc_release/$roc_asset.tar.gz" "$roc_dir"
	"$odin_dir/odin" version
	"$roc_dir/roc" version
}

install_emsdk() {
	if [ ! -x "$emsdk_dir/emsdk" ]; then
		mkdir -p "$emsdk_dir"
		echo "== emsdk"
		curl -fsSL "https://github.com/emscripten-core/emsdk/archive/refs/tags/$emsdk_version.tar.gz" |
			tar xz -C "$emsdk_dir" --strip-components=1
	fi
	"$emsdk_dir/emsdk" install "$emsdk_version"
	"$emsdk_dir/emsdk" activate "$emsdk_version"
	"$emcc_dir/emcc" --version | head -n 1
}

check() {
	status=0
	if [ ! -x "$odin_dir/odin" ] || [ ! -x "$roc_dir/roc" ]; then
		echo "toolchain.sh: the pinned compilers are not installed. Run: sh scripts/toolchain.sh install" >&2
		return 1
	fi
	want_odin=$(odin_commit)
	have_odin=$(odin version 2>/dev/null || echo "odin: not on PATH")
	# A source build prints a longer hash than the release archive.
	case "$have_odin" in
	*":$want_odin"*) echo "odin ok: $have_odin" ;;
	*)
		echo "odin MISMATCH: PATH has '$have_odin', CI uses $odin_release ($want_odin)" >&2
		status=1
		;;
	esac
	have_roc=$(roc version 2>/dev/null || echo "roc: not on PATH")
	case "$have_roc" in
	*"$roc_release"*) echo "roc ok: $have_roc" ;;
	*)
		echo "roc MISMATCH: PATH has '$have_roc', CI uses $roc_release" >&2
		status=1
		;;
	esac
	# emcc prints "emcc (...) 7.0.0 (<commit>)" on its first line.
	have_emcc=$(emcc --version 2>/dev/null | head -n 1 || true)
	case "$have_emcc" in
	"") echo "emcc not on PATH. The web host build needs it: sh scripts/toolchain.sh install-emsdk" ;;
	*" $emsdk_version "*) echo "emcc ok: $have_emcc" ;;
	*)
		echo "emcc MISMATCH: PATH has '$have_emcc', CI uses $emsdk_version" >&2
		status=1
		;;
	esac
	if [ "$status" -ne 0 ]; then
		echo "Prefix commands with: sh scripts/toolchain.sh run" >&2
		echo "Or put these first on PATH: $odin_dir:$roc_dir:$emcc_dir" >&2
	fi
	return "$status"
}

cmd=${1:-check}
[ $# -eq 0 ] || shift
case "$cmd" in
check) check ;;
install) install ;;
install-emsdk) install_emsdk ;;
path) echo "$odin_dir:$roc_dir:$emcc_dir" ;;
run)
	[ $# -gt 0 ] || { echo "usage: sh scripts/toolchain.sh run <command...>" >&2; exit 2; }
	PATH=$odin_dir:$roc_dir:$emcc_dir:$PATH
	export PATH
	exec "$@"
	;;
*)
	echo "usage: sh scripts/toolchain.sh [check|install|install-linux-roc|install-emsdk|path|run <command...>]" >&2
	exit 2
	;;
esac
