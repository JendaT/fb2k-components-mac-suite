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

echo "==> Compiling unit tests (ScrobbleRules)..."
clang++ -std=c++17 -O1 -Wall \
    "$PROJECT_DIR/Tests/ScrobbleRulesTests.cpp" \
    -o "$TEST_BUILD_DIR/scrobble_rules_tests"

echo "==> Compiling unit tests (PlaybackTracker)..."
clang++ -std=c++17 -O1 -Wall \
    "$PROJECT_DIR/Tests/PlaybackTrackerTests.cpp" \
    -o "$TEST_BUILD_DIR/playback_tracker_tests"

echo "==> Compiling unit tests (Model parsing)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/ModelParsingTests.mm" \
    "$PROJECT_DIR/src/Core/RecentTrack.mm" \
    "$PROJECT_DIR/src/Core/TopAlbum.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/model_parsing_tests"

echo "==> Compiling unit tests (StreakWalker)..."
clang++ -std=c++17 -O1 -Wall \
    "$PROJECT_DIR/Tests/StreakWalkerTests.cpp" \
    -o "$TEST_BUILD_DIR/streak_walker_tests"

echo "==> Compiling unit tests (Queue + Streak)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/QueueAndStreakTests.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleQueueModel.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/queue_streak_tests"

echo "==> Compiling unit tests (Widget layout)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/WidgetLayoutTests.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/widget_layout_tests"

echo "==> Compiling unit tests (Last.fm protocol)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/LastFmProtocolTests.mm" \
    "$PROJECT_DIR/src/LastFm/LastFmRequestBuilder.mm" \
    "$PROJECT_DIR/src/LastFm/LastFmResponseParser.mm" \
    "$PROJECT_DIR/src/Core/TopAlbum.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/lastfm_protocol_tests"

echo "==> Compiling unit tests (RateLimiter)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/RateLimiterTests.mm" \
    "$PROJECT_DIR/src/Services/RateLimiter.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/rate_limiter_tests"

echo "==> Compiling unit tests (Submitter)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/ScrobbleSubmitterTests.mm" \
    "$PROJECT_DIR/src/Services/ScrobbleSubmitter.mm" \
    "$PROJECT_DIR/src/Services/ScrobbleCache.mm" \
    "$PROJECT_DIR/src/Services/RateLimiter.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleQueueModel.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleNotifications.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/scrobble_submitter_tests"

echo "==> Compiling unit tests (Service protocols)..."
clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/ServiceProtocolTests.mm" \
    "$PROJECT_DIR/src/Services/ListenBrainzProtocol.mm" \
    "$PROJECT_DIR/src/Services/AtProtoProtocol.mm" \
    "$PROJECT_DIR/src/Services/ScrobbleSubmitter.mm" \
    "$PROJECT_DIR/src/Services/ScrobbleCache.mm" \
    "$PROJECT_DIR/src/Services/RateLimiter.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleQueueModel.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleTrack.mm" \
    "$PROJECT_DIR/src/Core/ScrobbleNotifications.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/service_protocol_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/scrobble_rules_tests"
"$TEST_BUILD_DIR/playback_tracker_tests"
"$TEST_BUILD_DIR/streak_walker_tests"
"$TEST_BUILD_DIR/model_parsing_tests"
"$TEST_BUILD_DIR/queue_streak_tests"
"$TEST_BUILD_DIR/widget_layout_tests"
"$TEST_BUILD_DIR/lastfm_protocol_tests"
"$TEST_BUILD_DIR/rate_limiter_tests"
"$TEST_BUILD_DIR/scrobble_submitter_tests"
"$TEST_BUILD_DIR/service_protocol_tests"
