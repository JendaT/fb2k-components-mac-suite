#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for the pure-logic Core models.
#
# Core models are plain C++ (no foobar2000 SDK), so they compile standalone
# with clang in about a second - no Xcode target or SDK needed. build.sh runs
# this first and aborts the build on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

echo "==> Compiling unit tests (FrameStats)..."
clang++ -std=c++20 -O1 -Wall -Wextra \
    "$PROJECT_DIR/Tests/FrameStatsTests.cpp" \
    "$PROJECT_DIR/src/Core/FrameStats.cpp" \
    -o "$TEST_BUILD_DIR/framestats_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/framestats_tests"
