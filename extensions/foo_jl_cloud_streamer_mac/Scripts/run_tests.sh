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

echo "==> Compiling unit tests (URLUtils)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/URLUtilsTests.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/url_tests"

echo "==> Compiling unit tests (CueSheet / TrackInfo)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/CueSheetTests.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/cue_tests"

echo "==> Compiling unit tests (TrackTagMapper)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/TrackTagMapperTests.mm" \
    "$PROJECT_DIR/src/Core/TrackTagMapper.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/tagmapper_tests"

echo "==> Compiling unit tests (YtDlpParser)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/YtDlpParserTests.mm" \
    "$PROJECT_DIR/src/Core/YtDlpParser.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/ytdlp_parser_tests"

echo "==> Compiling unit tests (MixcloudParser)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/MixcloudParserTests.mm" \
    "$PROJECT_DIR/src/Core/MixcloudParser.mm" \
    -o "$TEST_BUILD_DIR/mixcloud_parser_tests"

echo "==> Compiling unit tests (CloudSearchDispatcher)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/CloudSearchDispatcherTests.mm" \
    "$PROJECT_DIR/src/Services/CloudSearchDispatcher.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/search_dispatcher_tests"

echo "==> Compiling unit tests (CloudSourcePolicy)..."
core_cxx "${CXXFLAGS[@]}" -I "$PROJECT_DIR/Tests/FakeSDK" \
    "$PROJECT_DIR/Tests/CloudSourcePolicyTests.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/source_policy_tests"

echo "==> Compiling unit tests (YtDlpProcess)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/YtDlpProcessTests.mm" \
    "$PROJECT_DIR/src/Services/YtDlpProcess.mm" \
    -o "$TEST_BUILD_DIR/ytdlp_process_tests"

echo "==> Compiling unit tests (RangeReader)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/RangeReaderTests.mm" \
    "$PROJECT_DIR/src/Core/RangeReader.mm" \
    -o "$TEST_BUILD_DIR/range_reader_tests"

echo "==> Compiling unit tests (WebMIndex)..."
core_cxx "${CXXFLAGS[@]}" \
    "$PROJECT_DIR/Tests/WebMIndexTests.mm" \
    -o "$TEST_BUILD_DIR/webm_index_tests"

echo "==> Compiling unit tests (CloudSourceEngine)..."
core_cxx "${CXXFLAGS[@]}" -I "$PROJECT_DIR/Tests/FakeSDK" \
    "$PROJECT_DIR/Tests/CloudSourceEngineTests.mm" \
    "$PROJECT_DIR/src/Services/CloudSourceEngine.mm" \
    "$PROJECT_DIR/src/Services/CloudSearchDispatcher.mm" \
    "$PROJECT_DIR/src/Core/CloudRowMapper.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/source_engine_tests"

echo "==> Compiling unit tests (recorded addresses)..."
core_cxx "${CXXFLAGS[@]}" "$FIXTURES" \
    "$PROJECT_DIR/Tests/AddressTests.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/address_tests"

echo "==> Compiling unit tests (CloudTrack)..."
core_cxx "${CXXFLAGS[@]}" "$FIXTURES" \
    "$PROJECT_DIR/Tests/CloudTrackTests.mm" \
    "$PROJECT_DIR/src/Core/CloudTrack.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/cloud_track_tests"

echo "==> Compiling unit tests (MetadataCache)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/MetadataCacheTests.mm" \
    "$PROJECT_DIR/src/Core/MetadataCache.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/metadata_cache_tests"

echo "==> Compiling unit tests (ThumbnailCache)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/ThumbnailCacheTests.mm" \
    "$PROJECT_DIR/src/Core/ThumbnailCache.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/thumbnail_cache_tests"

echo "==> Compiling unit tests (StreamResolver and StreamCache)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/StreamResolverTests.mm" \
    "$PROJECT_DIR/src/Services/StreamResolver.mm" \
    "$PROJECT_DIR/src/Core/StreamCache.mm" \
    "$PROJECT_DIR/src/Core/MetadataCache.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/stream_resolver_tests"

echo "==> Compiling unit tests (YtDlpWrapper)..."
core_cxx "${CXXFLAGS[@]}" "${SDK_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/YtDlpWrapperTests.mm" \
    "$PROJECT_DIR/src/Services/YtDlpWrapper.mm" \
    "$PROJECT_DIR/src/Core/YtDlpParser.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/ytdlp_wrapper_tests"

echo "==> Compiling unit tests (URLUtils, old and new)..."
core_cxx "${CXXFLAGS[@]}" "$FIXTURES" \
    "$PROJECT_DIR/Tests/URLUtilsCompareTests.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -o "$TEST_BUILD_DIR/url_compare_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/url_compare_tests"
"$TEST_BUILD_DIR/url_tests"
"$TEST_BUILD_DIR/cue_tests"
"$TEST_BUILD_DIR/tagmapper_tests"
"$TEST_BUILD_DIR/ytdlp_parser_tests"
"$TEST_BUILD_DIR/mixcloud_parser_tests"
"$TEST_BUILD_DIR/search_dispatcher_tests"
"$TEST_BUILD_DIR/source_policy_tests"
"$TEST_BUILD_DIR/ytdlp_process_tests"
"$TEST_BUILD_DIR/range_reader_tests"
"$TEST_BUILD_DIR/webm_index_tests"
"$TEST_BUILD_DIR/source_engine_tests"
"$TEST_BUILD_DIR/address_tests"
"$TEST_BUILD_DIR/cloud_track_tests"
"$TEST_BUILD_DIR/metadata_cache_tests"
"$TEST_BUILD_DIR/thumbnail_cache_tests"
"$TEST_BUILD_DIR/stream_resolver_tests"
"$TEST_BUILD_DIR/ytdlp_wrapper_tests"

core_tests_build
core_tests_run

echo "==> All unit tests passed."
