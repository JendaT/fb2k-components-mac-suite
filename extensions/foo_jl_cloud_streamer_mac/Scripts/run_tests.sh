#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang in ~1s — no Xcode target or SDK needed.
# Tests of code that includes shared/jl_source_api.h or CloudConfig.h get a small
# stand-in for the SDK header from Tests/FakeSDK.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

CXXFLAGS=(-x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall -framework Foundation)
FIXTURES="-DJL_FIXTURES=\"$PROJECT_DIR/Tests/fixtures\""
# For what includes the SDK: the stand-in from Tests/FakeSDK.
SDK_FLAGS=("$FIXTURES" -I "$PROJECT_DIR/Tests/FakeSDK")
# The caches with what they need from shared/mac.
MAC_DIR="$PROJECT_DIR/../../shared/mac"
CACHES=(-DJL_OBJC_PREFIX=cloud_streamer_test -framework AppKit "$PROJECT_DIR/src/Core/Caches.mm"
    "$MAC_DIR/MacBridge.mm" "$MAC_DIR/MacClock.cpp" "$MAC_DIR/MacExecutor.mm" "$MAC_DIR/MacFiles.cpp" "$MAC_DIR/MacHttp.mm")

echo "==> Compiling unit tests (CloudSearchDispatcher)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/CloudSearchDispatcherTests.mm" \
    "$PROJECT_DIR/src/Services/CloudSearchDispatcher.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    -o "$TEST_BUILD_DIR/search_dispatcher_tests"

echo "==> Compiling unit tests (CloudSourcePolicy)..."
core_cxx "${CXXFLAGS[@]}" -I "$PROJECT_DIR/Tests/FakeSDK" \
    "$PROJECT_DIR/Tests/CloudSourcePolicyTests.mm" \
    -o "$TEST_BUILD_DIR/source_policy_tests"

echo "==> Compiling unit tests (YtDlpProcess)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/YtDlpProcessTests.mm" \
    "$PROJECT_DIR/src/Services/YtDlpProcess.mm" \
    -o "$TEST_BUILD_DIR/ytdlp_process_tests"

echo "==> Compiling unit tests (CloudSourceEngine)..."
core_cxx "${CXXFLAGS[@]}" -I "$PROJECT_DIR/Tests/FakeSDK" \
    "$PROJECT_DIR/Tests/CloudSourceEngineTests.mm" \
    "$PROJECT_DIR/src/Services/CloudSourceEngine.mm" \
    "$PROJECT_DIR/src/Services/CloudSearchDispatcher.mm" \
    "$PROJECT_DIR/src/Core/CloudRowMapper.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    -o "$TEST_BUILD_DIR/source_engine_tests"

echo "==> Compiling unit tests (CloudTrack)..."
core_cxx "${CXXFLAGS[@]}" "$FIXTURES" \
    "$PROJECT_DIR/Tests/CloudTrackTests.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    -o "$TEST_BUILD_DIR/cloud_track_tests"

echo "==> Compiling unit tests (Caches)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" "${CACHES[@]}" \
    "$PROJECT_DIR/Tests/CachesTests.mm" \
    -o "$TEST_BUILD_DIR/caches_tests"

echo "==> Compiling unit tests (StreamResolver)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" "${CACHES[@]}" \
    "$PROJECT_DIR/Tests/StreamResolverTests.mm" \
    "$PROJECT_DIR/src/Services/StreamResolver.mm" \
    -o "$TEST_BUILD_DIR/stream_resolver_tests"

echo "==> Compiling unit tests (YtDlpWrapper)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/YtDlpWrapperTests.mm" \
    "$PROJECT_DIR/src/Services/YtDlpWrapper.mm" \
    -o "$TEST_BUILD_DIR/ytdlp_wrapper_tests"

echo "==> Compiling unit tests (MixcloudAPI)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/MixcloudAPITests.mm" \
    "$PROJECT_DIR/src/Services/MixcloudAPI.mm" \
    -o "$TEST_BUILD_DIR/mixcloud_api_tests"

echo "==> Compiling unit tests (RangeFetch)..."
core_cxx "${CXXFLAGS[@]}" -DJL_OBJC_PREFIX=cloud_streamer_test -framework AppKit \
    "$PROJECT_DIR/Tests/RangeFetchTests.mm" \
    "$PROJECT_DIR/src/Services/RangeFetch.mm" \
    "$MAC_DIR/MacBridge.mm" \
    -o "$TEST_BUILD_DIR/range_fetch_tests"

echo "==> Compiling unit tests (CloudSearchService)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" "${CACHES[@]}" \
    "$PROJECT_DIR/Tests/CloudSearchServiceTests.mm" \
    "$PROJECT_DIR/src/Services/CloudSearchService.mm" \
    "$PROJECT_DIR/src/Services/CloudSearchDispatcher.mm" \
    "$PROJECT_DIR/src/Services/CloudTrackSeeder.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    "$PROJECT_DIR/src/Core/CloudRowMapper.mm" \
    -o "$TEST_BUILD_DIR/search_service_tests"

echo "==> Compiling unit tests (CloudConfig)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/CloudConfigTests.mm" \
    "$PROJECT_DIR/src/Core/CloudConfig.mm" \
    -o "$TEST_BUILD_DIR/cloud_config_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/search_dispatcher_tests"
"$TEST_BUILD_DIR/source_policy_tests"
"$TEST_BUILD_DIR/ytdlp_process_tests"
"$TEST_BUILD_DIR/source_engine_tests"
"$TEST_BUILD_DIR/cloud_track_tests"
"$TEST_BUILD_DIR/caches_tests"
"$TEST_BUILD_DIR/stream_resolver_tests"
"$TEST_BUILD_DIR/ytdlp_wrapper_tests"
"$TEST_BUILD_DIR/mixcloud_api_tests"
"$TEST_BUILD_DIR/range_fetch_tests"
"$TEST_BUILD_DIR/search_service_tests"
"$TEST_BUILD_DIR/cloud_config_tests"

core_tests_build
core_tests_run

echo "==> All unit tests passed."
