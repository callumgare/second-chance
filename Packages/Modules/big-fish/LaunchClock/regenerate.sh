#!/usr/bin/env bash
# Rebuilds the big-fish module's assets/launch-clock/shfolder.dll from
# launch_clock.c. Needs a 32-bit MinGW (`brew install mingw-w64`, or
# llvm-mingw: set CC to its i686-w64-mingw32-clang); a normal build doesn't, as
# the DLL is committed. Raise the module's release after committing a new one.
# docs/big-fish.md#the-launch-clock has why.
set -euo pipefail
cd "$(dirname "$0")"
here="$PWD"
dest="$here/../../../../Modules/big-fish/assets/launch-clock/shfolder.dll"
cc="${CC:-i686-w64-mingw32-gcc}"
strip="${STRIP:-$(dirname "$(command -v "$cc")")/i686-w64-mingw32-strip}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

"$cc" -O2 -Wall -Wextra -shared -o "$work/shfolder.dll" "$here/launch_clock.c" "$here/shfolder.def" \
    -Wl,--enable-stdcall-fixup
"$strip" "$work/shfolder.dll"

mkdir -p "$(dirname "$dest")"
cp "$work/shfolder.dll" "$dest"
echo "Wrote $dest ($(wc -c < "$dest" | tr -d ' ') bytes)"
