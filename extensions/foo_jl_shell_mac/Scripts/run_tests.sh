#!/bin/bash
#
# run_tests.sh - Compile and run the unit tests of core/shell and core/common,
# and those in Tests/, if any.
#
# They are plain C++ (no foobar2000 SDK), so no Xcode target or SDK is needed.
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
