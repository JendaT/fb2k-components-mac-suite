#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core/Services code.
#
# The code under test needs no foobar2000 SDK, so it compiles standalone
# with clang — no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

# mac_test <program> <test> <source>...: a test of the Mac side, with the bridge to the core
mac_test() {
    local program="$1" test_file="$2"
    shift 2
    core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
        -DJL_OBJC_PREFIX=foo_jl_scrobble "-DJL_FIXTURES=\"$PROJECT_DIR/Tests/fixtures\"" \
        "$PROJECT_DIR/Tests/$test_file" "${@/#/$PROJECT_DIR/src/}" "$CORE_ROOT/shared/mac/MacBridge.mm" \
        -framework AppKit \
        -o "$TEST_BUILD_DIR/$program"
}

echo "==> Compiling unit tests (Models)..."
mac_test model_facade_tests ModelFacadeTests.mm \
    Core/RecentTrack.mm Core/TopAlbum.mm Core/ScrobbleTrack.mm LastFm/LastFmSession.mm

echo "==> Compiling unit tests (Queue + Streak)..."
mac_test queue_streak_tests QueueAndStreakTests.mm Core/ScrobbleQueueModel.mm Core/ScrobbleTrack.mm

echo "==> Compiling unit tests (Track archive)..."
mac_test track_archive_tests ScrobbleTrackArchiveTests.mm Core/ScrobbleTrack.mm

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/model_facade_tests"
"$TEST_BUILD_DIR/queue_streak_tests"
"$TEST_BUILD_DIR/track_archive_tests"

core_tests_build
core_tests_run
