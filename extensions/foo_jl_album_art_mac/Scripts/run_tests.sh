#!/bin/bash
#
# run_tests.sh - Compile and run the component's unit tests and the core's.
#
# Each test includes the sources it needs, and Tests/FakeSdk stands in for the
# foobar2000 SDK, so they compile with clang alone - no Xcode target needed.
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
for name in MacBridge MacCalendar MacDecomposing MacExecutor MacImages MacPrompts MacText; do
    core_later $CXXFLAGS -c "$SHARED_DIR/mac/$name.mm" -o "$TEST_BUILD_DIR/$name.o"
    MAC_OBJECTS+=(-Xlinker "$TEST_BUILD_DIR/$name.o")
done
for name in MacClock MacFiles; do
    core_later -std=gnu++20 -O1 -Wall -c "$SHARED_DIR/mac/$name.cpp" -o "$TEST_BUILD_DIR/$name.o"
    MAC_OBJECTS+=(-Xlinker "$TEST_BUILD_DIR/$name.o")
done

if [ "$1" = "--renders" ]; then
    RENDER_BINARY="$TEST_BUILD_DIR/herorendertests"
    echo "==> Compiling Hero renders..."
    core_later $CXXFLAGS \
        "$PROJECT_DIR/Tests/Render/HeroRenderTests.mm" \
        "$PROJECT_DIR/src/UI/AlbumArtHeroView.mm" \
        -framework Foundation -framework AppKit -framework QuartzCore -framework CoreGraphics \
        -framework ImageIO -framework Metal "${MAC_OBJECTS[@]}" \
        -o "$RENDER_BINARY"
    core_wait
    echo "==> Rendering..."
    "$RENDER_BINARY" "$TEST_BUILD_DIR/renders"
    exit $?
fi

# Every Tests/*.mm file is its own binary with its own main().
TEST_BINARIES=()
for test_src in "$PROJECT_DIR"/Tests/*.mm; do
    [ -f "$test_src" ] || continue
    test_name="$(basename "$test_src" .mm)"
    test_binary="$TEST_BUILD_DIR/$(echo "$test_name" | tr '[:upper:]' '[:lower:]')"

    echo "==> Compiling unit tests ($test_name)..."
    core_later $CXXFLAGS \
        -I "$PROJECT_DIR/Tests/FakeSdk" -I "$PROJECT_DIR/Tests/FakeSdk/foobar2000" \
        "$test_src" \
        $FRAMEWORKS "${MAC_OBJECTS[@]}" \
        -o "$test_binary"

    TEST_BINARIES+=("$test_binary")
done

core_wait
echo "==> Running unit tests..."
for test_binary in "${TEST_BINARIES[@]}"; do
    "$test_binary"
done

core_tests_build
core_tests_run

echo "==> All unit tests passed"
