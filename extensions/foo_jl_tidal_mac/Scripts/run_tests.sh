#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core modules.
#
# The modules under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang in ~1s — no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.
#
# Tests run under ASan+UBSan: cheap at this scale and catches lifetime and
# index bugs in the parsing code paths.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1 -fsanitize=address,undefined -fno-omit-frame-pointer

OBJCXX_FLAGS=(-x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall
              -fsanitize=address,undefined -fno-omit-frame-pointer -DJL_OBJC_PREFIX=foo_jl_tidal)

echo "==> Compiling shared/mac..."
for name in MacBridge.mm MacExecutor.mm MacClock.cpp; do
    clang++ "$CORE_TARGET" "${CORE_INCLUDES[@]}" "${OBJCXX_FLAGS[@]}" -c "$CORE_ROOT/shared/mac/$name" \
        -o "$TEST_BUILD_DIR/${name%.*}.o"
done

# Through the linker: after -x objective-c++ clang would compile the object file.
LINK_FLAGS=(-Xlinker "$TEST_BUILD_DIR/MacBridge.o" -framework AppKit -framework Foundation -framework Security)

echo "==> Compiling unit tests (SyncFacade)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SyncFacadeTests.mm" \
    "$PROJECT_DIR/src/Core/TidalSyncPlanner.mm" \
    "$PROJECT_DIR/src/Core/TidalSyncMap.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/sync_facade_tests"

# Codec only: the test never calls the Keychain functions linked alongside.
echo "==> Compiling unit tests (KeychainCodec)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/KeychainCodecTests.mm" \
    "$PROJECT_DIR/src/Core/KeychainHelper.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/keychain_codec_tests"

echo "==> Compiling unit tests (RequestHandle)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RequestHandleTests.mm" \
    "$PROJECT_DIR/src/API/TidalRequestHandle.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/request_handle_tests"

# The whole API client, Foundation-only, against an NSURLProtocol stub.
API_CLIENT_SOURCES=(
    "$PROJECT_DIR/src/API/TidalAPI.mm"
    "$PROJECT_DIR/src/API/TidalHttpClient.mm"
    "$PROJECT_DIR/src/API/TidalRequestHandle.mm"
    "$PROJECT_DIR/src/API/TidalSession.mm"
    "$PROJECT_DIR/src/Core/TidalSearchResults.mm"
    "$PROJECT_DIR/src/Core/TidalModels.mm"
    "$PROJECT_DIR/src/Core/TidalErrors.mm"
)
API_CLIENT_LINK=(-Xlinker "$TEST_BUILD_DIR/MacExecutor.o" -Xlinker "$TEST_BUILD_DIR/MacClock.o")

echo "==> Compiling unit tests (RequestCancel)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RequestCancelTests.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/request_cancel_tests"

# What each call sends, compared with core/tidal/tests/fixtures.
echo "==> Compiling unit tests (RecordedRequests)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedRequestsTests.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/recorded_requests_tests"

echo "==> Compiling unit tests (SearchService)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SearchServiceTests.mm" \
    "$PROJECT_DIR/src/Services/TidalSearchService.mm" \
    "$PROJECT_DIR/src/Services/TidalResolveService.mm" \
    "$PROJECT_DIR/src/Services/TidalAlbumArtistStore.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/search_service_tests"

echo "==> Compiling unit tests (AlbumArtistStore)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/AlbumArtistStoreTests.mm" \
    "$PROJECT_DIR/src/Services/TidalAlbumArtistStore.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/album_artist_store_tests"

echo "==> Compiling unit tests (SourceEngine)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SourceEngineTests.mm" \
    "$PROJECT_DIR/src/Services/TidalSourceEngine.mm" \
    "$PROJECT_DIR/src/Services/TidalSearchService.mm" \
    "$PROJECT_DIR/src/Services/TidalResolveService.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/source_engine_tests"

# The settings behind it are the SDK's; the test stands in for them.
SDK_DIR="${FB2K_SDK_PATH:-$CORE_ROOT/SDK-2026-10-01}"
echo "==> Compiling unit tests (StreamResolver)..."
core_cxx "${OBJCXX_FLAGS[@]}" -isystem "$SDK_DIR" -isystem "$SDK_DIR/foobar2000" \
    "$PROJECT_DIR/Tests/StreamResolverTests.mm" \
    "$PROJECT_DIR/src/Services/TidalStreamResolver.mm" \
    "$PROJECT_DIR/src/Services/TidalAlbumTrackStore.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/stream_resolver_tests"

echo "==> Compiling unit tests (Bridge)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/BridgeTests.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/bridge_tests"

echo "==> Compiling unit tests (DashCache)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/DashCacheTests.mm" \
    "$PROJECT_DIR/src/Integration/SharedDashCache.mm" \
    "$PROJECT_DIR/src/API/TidalHttpClient.mm" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/dash_cache_tests"

# Compares with the results recorded in core/tidal/tests/fixtures.
echo "==> Compiling unit tests (RecordedBehaviour)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedBehaviourTests.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/recorded_behaviour_tests"

echo "==> Compiling unit tests (RecordedAnswers)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedAnswersTests.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/TidalSearchResults.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/recorded_answers_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/recorded_answers_tests"
"$TEST_BUILD_DIR/recorded_behaviour_tests"
"$TEST_BUILD_DIR/bridge_tests"
"$TEST_BUILD_DIR/sync_facade_tests"
"$TEST_BUILD_DIR/keychain_codec_tests"
"$TEST_BUILD_DIR/request_handle_tests"
"$TEST_BUILD_DIR/request_cancel_tests"
"$TEST_BUILD_DIR/recorded_requests_tests"
"$TEST_BUILD_DIR/search_service_tests"
"$TEST_BUILD_DIR/album_artist_store_tests"
"$TEST_BUILD_DIR/source_engine_tests"
"$TEST_BUILD_DIR/dash_cache_tests"
"$TEST_BUILD_DIR/stream_resolver_tests"

core_tests_build
core_tests_run
