#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core/Services code.
#
# The code under test is Foundation-only (no foobar2000 SDK), so it
# compiles standalone with clang in ~1s — no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

echo "==> Compiling unit tests (Model parsing)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/ModelParsingTests.mm" \
    "$PROJECT_DIR/src/Core/RecentTrack.mm" \
    "$PROJECT_DIR/src/Core/TopAlbum.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/model_parsing_tests"

echo "==> Compiling unit tests (Queue + Streak)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/QueueAndStreakTests.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleQueueModel.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/queue_streak_tests"

PURE_TESTS="RateLimiter RecordedRules ScrobblePolicy StreakValidity WidgetLayout WidgetSlideshow"
for name in $PURE_TESTS; do
    echo "==> Compiling unit tests ($name)..."
    core_cxx -std=gnu++20 -O1 -Wall "-DJL_FIXTURES=\"$PROJECT_DIR/Tests/fixtures\"" \
        "$PROJECT_DIR/Tests/${name}Tests.cpp" -o "$TEST_BUILD_DIR/$name"
done

echo "==> Compiling unit tests (Last.fm protocol)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/LastFmProtocolTests.mm" \
    "$PROJECT_DIR/src/LastFm/LastFmRequestBuilder.mm" \
    "$PROJECT_DIR/src/LastFm/LastFmResponseParser.mm" \
    "$PROJECT_DIR/src/Core/TopAlbum.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/lastfm_protocol_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/model_parsing_tests"
"$TEST_BUILD_DIR/queue_streak_tests"
"$TEST_BUILD_DIR/lastfm_protocol_tests"
for name in $PURE_TESTS; do
    "$TEST_BUILD_DIR/$name"
done

core_tests_build
core_tests_run
