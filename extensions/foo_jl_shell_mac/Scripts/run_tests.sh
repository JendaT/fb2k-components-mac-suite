#!/bin/bash
#
# run_tests.sh - Compile and run the unit tests of core/shell and core/common,
# and those in Tests/.
#
# None needs the foobar2000 SDK: Tests/*.mm link the shell's real views with
# Tests/ShellTestHost.mm in place of foobar2000.
# build.sh runs this first and aborts the build on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

FAILED=0
FOUND=0

for test_file in "$PROJECT_DIR"/Tests/*Tests.cpp; do
    [ -f "$test_file" ] || continue
    FOUND=1
    name="$(basename "$test_file" .cpp)"
    echo "==> Compiling $name..."
    core_cxx -std=gnu++20 -O1 -Wall -Wextra \
        "$test_file" \
        -o "$TEST_BUILD_DIR/$name"
    echo "==> Running $name..."
    if ! "$TEST_BUILD_DIR/$name"; then
        FAILED=1
    fi
done

# The views: all but what talks to the SDK itself, and the Preferences page.
VIEW_FLAGS=("$CORE_TARGET" -std=gnu++20 -O1 -Wall -fobjc-arc -include "$PROJECT_DIR/Tests/ViewPrefix.h"
    -DJL_OBJC_PREFIX=foo_jl_shell "-DJL_FIXTURES=\"$PROJECT_DIR/Tests/fixtures\"")
VIEW_DIR="$TEST_BUILD_DIR/views"
rm -rf "$VIEW_DIR"
mkdir -p "$VIEW_DIR"
echo "==> Compiling the views..."
PIDS=()
for source in "$PROJECT_DIR"/src/UI/*.mm "$PROJECT_DIR"/Tests/*.mm \
    "$PROJECT_DIR"/../../shared/mac/{MacBridge,MacExecutor}.mm; do
    case "$(basename "$source")" in
        JLShellHost.mm|JLShellPreferences.mm) continue ;;
    esac
    core_cxx "${VIEW_FLAGS[@]}" -c "$source" -o "$VIEW_DIR/$(basename "$source").o" &
    PIDS+=("$!")
done
for pid in "${PIDS[@]}"; do
    wait "$pid" || { echo "ERROR: the views didn't compile" >&2; exit 1; }
done
for test_file in "$PROJECT_DIR"/Tests/*Tests.mm; do
    [ -f "$test_file" ] || continue
    FOUND=1
    name="$(basename "$test_file" .mm)"
    OBJECTS=("$VIEW_DIR/$(basename "$test_file").o")
    for object in "$VIEW_DIR"/*.o; do
        [[ "$object" == *Tests.mm.o ]] || OBJECTS+=("$object")
    done
    core_cxx "$CORE_TARGET" "${OBJECTS[@]}" -framework Cocoa -framework QuartzCore -o "$TEST_BUILD_DIR/$name"
    echo "==> Running $name..."
    if ! "$TEST_BUILD_DIR/$name"; then
        FAILED=1
    fi
done

core_tests_build
core_tests_run || FAILED=1
if [ "$FOUND" -eq 0 ] && [ "$CORE_OWN_TESTS" -eq 0 ]; then
    echo "ERROR: no tests discovered in $PROJECT_DIR/Tests or $CORE_DIR/tests" >&2
    exit 1
fi

if [ "$FAILED" -ne 0 ]; then
    echo "==> Unit tests FAILED"
    exit 1
fi
echo "==> All unit tests passed"
