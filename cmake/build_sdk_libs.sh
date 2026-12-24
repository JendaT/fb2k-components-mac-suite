#!/bin/bash
#
# build_sdk_libs.sh - Build the foobar2000 SDK's libraries for Windows x64 once, for every worktree.
#
# Usage: build_sdk_libs.sh [SDK folder]
#   Default: the SDK that cmake/fb2k_sdk.cmake uses.
#   FB2K_WIN_TOOLCHAIN names the toolchain folder if it isn't ~/Projects/fb2k-win-toolchain.
#
# They go to fb2k-sdk-libs/<name of the SDK's folder> in the toolchain folder, where fb2k_sdk.cmake looks for them.
# That folder appears only once all of them are built, so several of these may run at once.

set -euo pipefail

CMAKE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="${1:-$(sed -n 's|^set(FB2K_SDK_PATH "${CMAKE_CURRENT_LIST_DIR}/\([^"]*\)".*|\1|p' "$CMAKE_DIR/fb2k_sdk.cmake")}"
SDK="$(cd "$CMAKE_DIR" && cd "${SDK:?no FB2K_SDK_PATH in fb2k_sdk.cmake}" && pwd -P)"
LIBS="${FB2K_WIN_TOOLCHAIN:-$HOME/Projects/fb2k-win-toolchain}/fb2k-sdk-libs"
OUT="$LIBS/$(basename "$SDK")"

mkdir -p "$LIBS"
# On the disk of the output folder, so that a rename is enough.
WORK="$(mktemp -d "$LIBS/.build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cmake -S "$CMAKE_DIR/sdk_libs" -B "$WORK/tree" -G Ninja -DCMAKE_BUILD_TYPE=Release "-DFB2K_SDK_PATH=$SDK" \
    --toolchain "$CMAKE_DIR/win-x64-clang-cl.cmake"
cmake --build "$WORK/tree"
mkdir "$WORK/new"
cp "$WORK"/tree/fb2k_*.lib "$WORK/new/"

# rename(2) replaces no folder that has files, and unlike mv it doesn't move into one either.
rename_folder() {
    perl -e 'exit(rename($ARGV[0], $ARGV[1]) ? 0 : 1)' "$1" "$2"
}
if ! rename_folder "$WORK/new" "$OUT"; then
    rename_folder "$OUT" "$WORK/old" || true
    if ! rename_folder "$WORK/new" "$OUT"; then
        [ -f "$OUT/fb2k_sdk.lib" ] || { echo "ERROR: can't write $OUT" >&2; exit 1; }
        echo "==> Another build of the same SDK was faster; its libraries stay"
    fi
fi
echo "==> SDK libraries for Windows: $OUT"
ls -l "$OUT"
