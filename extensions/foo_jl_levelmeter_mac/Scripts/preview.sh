#!/bin/bash
#
# preview.sh - Render the meter to PNG files without foobar2000.
#
# Builds Tools/MeterPreview.mm against the SDK-free core and the Mac canvas and
# writes a set of panel sizes and styles to the output directory.
#
# Usage: ./Scripts/preview.sh [output-dir]   (default: build/preview)
#        ./Scripts/preview.sh --stack        check the draw layers stack up to the full picture
#        ./Scripts/preview.sh --time         time each draw pass
#        ./Scripts/preview.sh --check        compare every picture with Tests/fixtures/preview, pixel for pixel;
#                                            those that differ are written to build/preview, both as they are
#                                            and as they were
#        ./Scripts/preview.sh --record       write those references anew, after a change that is meant to show

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
MODE="${1:-}"
OUT_DIR="$PROJECT_DIR/build/preview"
[[ -n "$MODE" && "$MODE" != --* ]] && OUT_DIR="$MODE"
BIN="$PROJECT_DIR/build/tests/MeterPreview"

TEST_BUILD_DIR="$(dirname "$BIN")"

mkdir -p "$TEST_BUILD_DIR"
source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"
core_begin -O1

mkdir -p "$OUT_DIR"
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall -DJL_OBJC_PREFIX=foo_jl_levelmeter \
    "$PROJECT_DIR/Tools/MeterPreview.mm" \
    "$CORE_ROOT"/shared/mac/Mac{Bridge,Canvas,Text}.mm \
    -framework Cocoa \
    -o "$BIN"
REFERENCES="$PROJECT_DIR/Tests/fixtures/preview"
case "$MODE" in
    --check) "$BIN" --check "$REFERENCES" "$OUT_DIR" ;;
    --record) mkdir -p "$REFERENCES"; "$BIN" --record "$REFERENCES" ;;
    --*) "$BIN" "$MODE" ;;
    *) "$BIN" "$OUT_DIR" ;;
esac
