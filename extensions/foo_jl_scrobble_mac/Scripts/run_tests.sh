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

echo "==> Compiling unit tests (Last.fm protocol)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/LastFmProtocolTests.mm" \
    "$PROJECT_DIR/src/LastFm/LastFmRequestBuilder.mm" \
    "$PROJECT_DIR/src/LastFm/LastFmResponseParser.mm" \
    "$PROJECT_DIR/src/Core/TopAlbum.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/lastfm_protocol_tests"

echo "==> Compiling unit tests (Protocol, old and new)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/ProtocolSideBySideTests.mm" \
    "$PROJECT_DIR"/src/LastFm/{LastFmRequestBuilder,LastFmResponseParser,LastFmSession}.mm \
    "$PROJECT_DIR"/src/Core/{RecentTrack,TopAlbum,ScrobbleTrack}.mm \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/protocol_side_by_side_tests"

echo "==> Compiling unit tests (Track archive)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "-DJL_FIXTURES=\"$PROJECT_DIR/Tests/fixtures\"" \
    "$PROJECT_DIR/Tests/ScrobbleTrackArchiveTests.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/track_archive_tests"

echo "==> Compiling unit tests (Core bridge)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/CoreBridgeTests.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/core_bridge_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/model_parsing_tests"
"$TEST_BUILD_DIR/queue_streak_tests"
"$TEST_BUILD_DIR/lastfm_protocol_tests"
"$TEST_BUILD_DIR/protocol_side_by_side_tests" 2>/dev/null
"$TEST_BUILD_DIR/track_archive_tests"
"$TEST_BUILD_DIR/core_bridge_tests"

core_tests_build
core_tests_run
