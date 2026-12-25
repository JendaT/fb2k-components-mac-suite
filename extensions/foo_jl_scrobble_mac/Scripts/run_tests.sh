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
        -I "$PROJECT_DIR/Tests/stub/foobar2000" -DJL_OBJC_PREFIX=foo_jl_scrobble "-DJL_FIXTURES=\"${TEST_FIXTURES:-$PROJECT_DIR/Tests/fixtures}\"" \
        "$PROJECT_DIR/Tests/$test_file" "${@/#/$PROJECT_DIR/src/}" "$CORE_ROOT/shared/mac/MacBridge.mm" \
        -framework AppKit -framework QuartzCore -framework CoreText \
        -o "$TEST_BUILD_DIR/$program"
}

echo "==> Compiling unit tests (Models)..."
mac_test model_facade_tests ModelFacadeTests.mm \
    Core/RecentTrack.mm Core/TopAlbum.mm Core/ScrobbleTrack.mm

echo "==> Compiling unit tests (Calendar)..."
mac_test system_calendar_tests SystemCalendarTests.mm ../../../shared/mac/MacCalendar.mm

echo "==> Compiling unit tests (Track archive)..."
mac_test track_archive_tests ScrobbleTrackArchiveTests.mm Core/ScrobbleTrack.mm

echo "==> Compiling unit tests (Queue and its file)..."
mac_test scrobble_cache_tests ScrobbleCacheTests.mm \
    Services/ScrobbleQueueFile.mm Core/ScrobbleTrack.mm

echo "==> Compiling unit tests (Streak cache)..."
mac_test streak_cache_tests StreakCacheFacadeTests.mm Core/ScrobbleStreakCache.mm ../../../shared/mac/MacCalendar.mm

echo "==> Compiling unit tests (Scenarios)..."
TEST_FIXTURES="$CORE_DIR/tests/fixtures" mac_test scenario_tests ScenarioTests.mm \
    Core/{RecentTrack,TopAlbum,ScrobbleTrack,ScrobbleNotifications}.mm \
    LastFm/{LastFmAuth,LastFmClient}.mm \
    Services/{ScrobbleCache,ScrobbleQueueFile,ScrobbleService}.mm Integration/ScrobbleEvents.mm \
    ../../../core/scrobble/fb2k/PlaybackCallbacks.cpp

echo "==> Compiling unit tests (Widget view)..."
TEST_FIXTURES="$CORE_DIR/tests/fixtures" mac_test widget_view_tests WidgetViewTests.mm \
    UI/ScrobbleWidgetView.mm Core/{RecentTrack,TopAlbum,ScrobbleTrack}.mm \
    ../../../shared/mac/{MacText.mm,MacCalendar.mm,MacClock.cpp}

echo "==> Compiling unit tests (Widget controller)..."
TEST_FIXTURES="$CORE_DIR/tests/fixtures" mac_test widget_controller_tests WidgetControllerTests.mm \
    UI/{ScrobbleWidgetController,ScrobbleWidgetView}.mm \
    Core/{RecentTrack,TopAlbum,ScrobbleTrack,ScrobbleNotifications,ScrobbleStreakCache}.mm \
    LastFm/{LastFmAuth,LastFmClient}.mm Services/{ScrobbleCache,ScrobbleService}.mm Integration/ScrobbleEvents.mm \
    ../../../shared/mac/{MacText.mm,MacCalendar.mm,MacClock.cpp}

echo "==> Compiling unit tests (Colours)..."
mac_test color_utils_tests ColorUtilsTests.mm

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/model_facade_tests"
"$TEST_BUILD_DIR/system_calendar_tests"
"$TEST_BUILD_DIR/track_archive_tests"
"$TEST_BUILD_DIR/scrobble_cache_tests"
"$TEST_BUILD_DIR/streak_cache_tests"
"$TEST_BUILD_DIR/scenario_tests"
"$TEST_BUILD_DIR/widget_view_tests"
"$TEST_BUILD_DIR/widget_controller_tests"
"$TEST_BUILD_DIR/color_utils_tests"

core_tests_build
core_tests_run
