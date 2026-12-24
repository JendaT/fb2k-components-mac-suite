#!/bin/bash
#
# build_sdk_libs.sh - Build the foobar2000 SDK's libraries for Windows x64 once, for every worktree.
#
# Usage: build_sdk_libs.sh [output folder]
#   Default: fb2k-sdk-libs in the toolchain folder, where cmake/fb2k_sdk.cmake looks for them.
#   FB2K_WIN_TOOLCHAIN names that folder if it isn't ~/Projects/fb2k-win-toolchain.
#
# The libraries appear in the output folder only once all of them are built.

set -euo pipefail

CMAKE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${1:-${FB2K_WIN_TOOLCHAIN:-$HOME/Projects/fb2k-win-toolchain}/fb2k-sdk-libs}"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/fb2k-sdk-libs.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT

cmake -S "$CMAKE_DIR/sdk_libs" -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    --toolchain "$CMAKE_DIR/win-x64-clang-cl.cmake"
cmake --build "$BUILD"

mkdir -p "$OUT"
for lib in "$BUILD"/fb2k_*.lib; do
    cp "$lib" "$OUT/$(basename "$lib").new"
done
for lib in "$OUT"/*.new; do
    mv "$lib" "${lib%.new}"
done
echo "==> SDK libraries for Windows: $OUT"
ls -l "$OUT"
