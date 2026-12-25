#!/bin/bash
#
# render_designs.sh - Render every GPU design through the shipped engine and
# exercise its view. Not part of run_tests.sh: it needs a GPU and a screen,
# opens a small window for half a minute and takes about five minutes.
#
#   check  every design, sizes and extreme shapes, themes, short, long and silent tracks, with
#          Metal API and shader validation: errors, NaN, blank or still pictures
#   settle the passes that "settles" stops against running them all, and every
#          setting changed while running against a start with it
#   view   GpuWaveView: pausing, hiding, resizing, quick switches, going away
#          with frames in flight, and `leaks` at the end
#   time   GPU time a frame, without validation
#   frames FOLDER    write the pictures of a fixed sequence (about 1 GB)
#   compare FOLDER   render the sequence again and hold it against them
#   quality FOLDER   PNGs of every design at high and at reduced quality
#
# Usage: render_designs.sh [--png FOLDER] [--only SLUG] [--build-dir FOLDER] [check|settle|view|time|frames FOLDER|compare FOLDER|quality FOLDER ...]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build/render"
OPTIONS=()
MODES=()

while [ $# -gt 0 ]; do
    case "$1" in
        --png|--only|--build-dir)
            [ $# -ge 2 ] || { echo "ERROR: $1 needs a value" >&2; exit 1; }
            if [ "$1" = "--build-dir" ]; then BUILD_DIR="$2"; else OPTIONS+=("$1" "$2"); fi
            shift ;;
        check|settle|view|time) MODES+=("$1") ;;
        frames|compare|quality)
            [ $# -ge 2 ] || { echo "ERROR: $1 needs a folder" >&2; exit 1; }
            MODES+=("$1:$2"); shift ;;
        *) sed -n 's/^# \(Usage: .*\)/\1/p' "$0" >&2; exit 1 ;;
    esac
    shift
done
[ "${#MODES[@]}" -gt 0 ] || MODES=(check settle view time)

mkdir -p "$BUILD_DIR"
BINARY="$BUILD_DIR/GpuEngineRender"
/usr/bin/python3 "$SCRIPT_DIR/embed_renderers.py"
echo "==> Compiling..."
CORE_DIR="$PROJECT_DIR/../../core"
FLAGS=(-std=gnu++20 -O1 -g -Wall -mmacosx-version-min=12.0 -I"$PROJECT_DIR/src" -I"$CORE_DIR")
CORE_OBJECTS=()
for source in wave_seekbar/{DesignFrame,DesignProgram,DesignTable,DesignViewModel,RenderGate} common/{Json,Numbers,Text,TextTables}; do
    object="$BUILD_DIR/$(basename "$source").o"
    xcrun clang++ "${FLAGS[@]}" -c "$CORE_DIR/$source.cpp" -o "$object"
    CORE_OBJECTS+=("$object")
done
xcrun clang++ -x objective-c++ -fobjc-arc "${FLAGS[@]}" \
    "$PROJECT_DIR/Tests/GpuEngineRender.mm" "$PROJECT_DIR/src/UI/GpuEngine.mm" \
    "$PROJECT_DIR/src/UI/GpuWaveView.mm" "$PROJECT_DIR/src/UI/GpuRendererSources.cpp" \
    -x none "${CORE_OBJECTS[@]}" \
    -framework Cocoa -framework Metal -framework QuartzCore -framework ImageIO \
    -o "$BINARY"

FAILED=0
for mode in "${MODES[@]}"; do
    echo "==> $mode"
    case "$mode" in
        check)
            MTL_DEBUG_LAYER=1 MTL_DEBUG_LAYER_VALIDATE_LOAD_ACTIONS=1 MTL_SHADER_VALIDATION=1 \
                nice "$BINARY" check "${OPTIONS[@]+"${OPTIONS[@]}"}" || FAILED=1 ;;
        view)
            MTL_DEBUG_LAYER=1 "$BINARY" view || FAILED=1
            leaks --quiet --atExit -- "$BINARY" view > "$BUILD_DIR/leaks.txt" 2>&1 || true
            if grep -q " 0 leaks for " "$BUILD_DIR/leaks.txt"; then
                echo "ok   no leaks"
            else
                echo "FAIL leaks, see $BUILD_DIR/leaks.txt"; FAILED=1
            fi ;;
        settle)
            nice "$BINARY" settle "${OPTIONS[@]+"${OPTIONS[@]}"}" || FAILED=1 ;;
        time)
            "$BINARY" time "${OPTIONS[@]+"${OPTIONS[@]}"}" || FAILED=1 ;;
        frames:*|compare:*|quality:*)
            nice "$BINARY" "${mode%%:*}" "${mode#*:}" "${OPTIONS[@]+"${OPTIONS[@]}"}" || FAILED=1 ;;
    esac
done

[ "$FAILED" = 0 ] && echo "==> Passed" || echo "==> FAILED"
exit "$FAILED"
