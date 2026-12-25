#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for the pure-logic Core code.
#
# The code under test is Foundation-only (no foobar2000 SDK), so it compiles
# standalone with clang in a few seconds - no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.
#
# --renders builds and runs only the Hero view's offscreen renders
# (Tests/Render/HeroRenderTests.mm), for review: PNGs in build/tests/renders,
# or in $ALBUMART_RENDER_DIR. They never gate the build, and the Tests/*.mm
# glob below doesn't reach that folder.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SHARED_DIR="$(cd "$PROJECT_DIR/../../shared" && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

CXXFLAGS="-x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall -DJL_OBJC_PREFIX=foo_jl_album_art"
FRAMEWORKS="-framework Foundation -framework AppKit -framework UniformTypeIdentifiers -framework QuartzCore -framework CoreGraphics -framework ImageIO"

# Compiled once for all. To the linker by name: -x objective-c++ would take them for sources.
MAC_OBJECTS=()
for name in MacBridge MacExecutor MacImages MacText; do
    core_cxx $CXXFLAGS -c "$SHARED_DIR/mac/$name.mm" -o "$TEST_BUILD_DIR/$name.o"
    MAC_OBJECTS+=(-Xlinker "$TEST_BUILD_DIR/$name.o")
done

if [ "$1" = "--renders" ]; then
    RENDER_BINARY="$TEST_BUILD_DIR/herorendertests"
    echo "==> Compiling Hero renders..."
    core_cxx $CXXFLAGS \
        "$PROJECT_DIR/Tests/Render/HeroRenderTests.mm" \
        "$PROJECT_DIR/src/UI/AlbumArtHeroView.mm" \
        -framework Foundation -framework AppKit -framework QuartzCore -framework CoreGraphics \
        -framework ImageIO -framework Metal "${MAC_OBJECTS[@]}" \
        -o "$RENDER_BINARY"
    echo "==> Rendering..."
    "$RENDER_BINARY" "$TEST_BUILD_DIR/renders"
    exit $?
fi

# Core sources are globbed so a new file is covered without editing this
# script, matching generate_xcode_project.rb. Files that pull in the
# foobar2000 SDK or AppKit cannot compile standalone and are excluded.
SDK_DEPENDENT_SOURCES=(
    "ArtworkEmbedController.mm"
    "ArtworkSaveController.mm"
    "TrackMetadataFB2K.mm"
)

CORE_SOURCES=()
for src in "$PROJECT_DIR"/src/Core/*.mm; do
    [ -f "$src" ] || continue
    base="$(basename "$src")"
    excluded=0
    for skipped in "${SDK_DEPENDENT_SOURCES[@]}"; do
        if [ "$base" = "$skipped" ]; then
            excluded=1
            break
        fi
    done
    if [ $excluded -eq 0 ]; then
        CORE_SOURCES+=("$src")
    fi
done

# Every Tests/*.mm file is its own binary with its own main(). Tests/FakeSdk
# stands in for the SDK, which AlbumArtControllerTests alone asks for.
TEST_BINARIES=()
for test_src in "$PROJECT_DIR"/Tests/*.mm; do
    [ -f "$test_src" ] || continue
    test_name="$(basename "$test_src" .mm)"
    test_binary="$TEST_BUILD_DIR/$(echo "$test_name" | tr '[:upper:]' '[:lower:]')"

    echo "==> Compiling unit tests ($test_name)..."
    core_cxx $CXXFLAGS \
        -I "$PROJECT_DIR/Tests/FakeSdk" -I "$PROJECT_DIR/Tests/FakeSdk/foobar2000" \
        "$test_src" \
        "${CORE_SOURCES[@]}" \
        $FRAMEWORKS "${MAC_OBJECTS[@]}" \
        -o "$test_binary"

    TEST_BINARIES+=("$test_binary")
done

echo "==> Running unit tests..."
for test_binary in "${TEST_BINARIES[@]}"; do
    "$test_binary"
done

core_tests_build
core_tests_run

echo "==> All unit tests passed"
