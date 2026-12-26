#!/bin/bash
#
# run_tests.sh - Compile and run the unit tests of src/Core and of
# core/queue_manager.
#
# The code under test is pure C++ or Foundation-only (no foobar2000
# SDK), so it compiles standalone with clang in ~1s — no Xcode target or
# SDK needed. Invoked as a gating phase by build.sh; exits non-zero on
# any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

echo "==> Compiling unit tests (QueueDropParser)..."
core_later -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/QueueDropParserTests.mm" \
    "$PROJECT_DIR/src/Core/QueueDropParser.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/dropparser_tests"

core_wait
echo "==> Running unit tests..."
"$TEST_BUILD_DIR/dropparser_tests"

core_tests_build
core_tests_run
