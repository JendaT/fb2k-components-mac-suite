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
              -fsanitize=address,undefined -fno-omit-frame-pointer)

echo "==> Compiling unit tests (ManifestParser)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/ManifestParserTests.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/manifest_parser_tests"

echo "==> Compiling unit tests (StreamResolutionPolicy)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/StreamResolutionPolicyTests.mm" \
    "$PROJECT_DIR/src/Core/StreamResolutionPolicy.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/stream_resolution_policy_tests"

echo "==> Compiling unit tests (HTTPResponsePolicy)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/HTTPResponsePolicyTests.mm" \
    "$PROJECT_DIR/src/Core/HTTPResponsePolicy.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/http_response_policy_tests"

echo "==> Compiling unit tests (URLUtils)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/URLUtilsTests.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/url_utils_tests"

echo "==> Compiling unit tests (TidalSession)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/TidalSessionTests.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/tidal_session_tests"

echo "==> Compiling unit tests (ResponseParser)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/ResponseParserTests.mm" \
    "$PROJECT_DIR/src/Core/ResponseParser.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/response_parser_tests"

echo "==> Compiling unit tests (DashCachePolicy)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/DashCachePolicyTests.mm" \
    "$PROJECT_DIR/src/Core/DashCachePolicy.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/dash_cache_policy_tests"

echo "==> Compiling unit tests (BrowserLogic)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/BrowserLogicTests.mm" \
    "$PROJECT_DIR/src/Core/BrowserLogic.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/browser_logic_tests"

echo "==> Compiling unit tests (SyncPlanner)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SyncPlannerTests.mm" \
    "$PROJECT_DIR/src/Core/SyncPlanner.mm" \
    "$PROJECT_DIR/src/Core/SyncMap.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/sync_planner_tests"

echo "==> Compiling unit tests (FolderTreeWalker)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/FolderTreeWalkerTests.mm" \
    "$PROJECT_DIR/src/Core/FolderTreeWalker.mm" \
    "$PROJECT_DIR/src/Core/ResponseParser.mm" \
    "$PROJECT_DIR/src/Core/SyncPlanner.mm" \
    "$PROJECT_DIR/src/Core/SyncMap.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/folder_tree_walker_tests"

echo "==> Compiling unit tests (LibraryLayout)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/LibraryLayoutTests.mm" \
    "$PROJECT_DIR/src/Core/LibraryLayout.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/library_layout_tests"

echo "==> Compiling unit tests (PaginationPolicy)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/PaginationPolicyTests.mm" \
    "$PROJECT_DIR/src/Core/PaginationPolicy.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/pagination_policy_tests"

echo "==> Compiling unit tests (StreamCache)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/StreamCacheTests.mm" \
    "$PROJECT_DIR/src/Core/StreamCache.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/stream_cache_tests"

echo "==> Compiling unit tests (MetadataSeed)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/MetadataSeedTests.mm" \
    "$PROJECT_DIR/src/Core/MetadataSeed.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/metadata_seed_tests"

echo "==> Compiling unit tests (FlacFromFmp4)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/FlacFromFmp4Tests.mm" \
    "$PROJECT_DIR/src/Core/FlacFromFmp4.mm" \
    -o "$TEST_BUILD_DIR/flac_from_fmp4_tests"

echo "==> Compiling unit tests (TrackMatcher)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/TrackMatcherTests.mm" \
    "$PROJECT_DIR/src/Core/TrackMatcher.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/track_matcher_tests"

echo "==> Compiling unit tests (DownloadLink)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/DownloadLinkTests.mm" \
    "$PROJECT_DIR/src/Core/DownloadLink.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/download_link_tests"

echo "==> Compiling unit tests (PKCEAuth)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/PKCEAuthTests.mm" \
    "$PROJECT_DIR/src/Core/PKCEAuth.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/pkce_auth_tests"

# Codec only: the test never calls the Keychain functions linked alongside.
echo "==> Compiling unit tests (KeychainCodec)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/KeychainCodecTests.mm" \
    "$PROJECT_DIR/src/Core/KeychainHelper.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/keychain_codec_tests"

echo "==> Compiling unit tests (SaveCancelState)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SaveCancelStateTests.mm" \
    -o "$TEST_BUILD_DIR/save_cancel_state_tests"

echo "==> Compiling unit tests (RequestHandle)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RequestHandleTests.mm" \
    "$PROJECT_DIR/src/API/TidalRequestHandle.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/request_handle_tests"

echo "==> Compiling unit tests (SearchResults)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SearchResultsTests.mm" \
    "$PROJECT_DIR/src/Core/TidalSearchResults.mm" \
    "$PROJECT_DIR/src/Core/ResponseParser.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/search_results_tests"

# The whole API client, Foundation-only, against an NSURLProtocol stub.
API_CLIENT_SOURCES=(
    "$PROJECT_DIR/src/API/TidalAPI.mm"
    "$PROJECT_DIR/src/API/TidalRequestHandle.mm"
    "$PROJECT_DIR/src/API/RateLimiter.mm"
    "$PROJECT_DIR/src/API/TidalSession.mm"
    "$PROJECT_DIR/src/Core/TidalSearchResults.mm"
    "$PROJECT_DIR/src/Core/ResponseParser.mm"
    "$PROJECT_DIR/src/Core/TidalModels.mm"
    "$PROJECT_DIR/src/Core/ManifestParser.mm"
    "$PROJECT_DIR/src/Core/HTTPResponsePolicy.mm"
    "$PROJECT_DIR/src/Core/PaginationPolicy.mm"
    "$PROJECT_DIR/src/Core/FolderTreeWalker.mm"
    "$PROJECT_DIR/src/Core/PKCEAuth.mm"
    "$PROJECT_DIR/src/Core/TidalErrors.mm"
    "$PROJECT_DIR/src/Core/TidalLog.mm"
)

echo "==> Compiling unit tests (RequestCancel)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RequestCancelTests.mm" \
    "${API_CLIENT_SOURCES[@]}" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/request_cancel_tests"

echo "==> Compiling unit tests (SourceMapping)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SourceMappingTests.mm" \
    "$PROJECT_DIR/src/Core/TidalSourceMapping.mm" \
    "$PROJECT_DIR/src/Core/BrowserLogic.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/source_mapping_tests"

echo "==> Compiling unit tests (Related)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RelatedTests.mm" \
    "$PROJECT_DIR/src/Core/TidalRelated.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/related_tests"

echo "==> Compiling unit tests (SearchService)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SearchServiceTests.mm" \
    "$PROJECT_DIR/src/Services/TidalSearchService.mm" \
    "$PROJECT_DIR/src/Services/TidalResolveService.mm" \
    "$PROJECT_DIR/src/Services/TidalAlbumArtistStore.mm" \
    "$PROJECT_DIR/src/Core/TidalRelated.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "${API_CLIENT_SOURCES[@]}" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/search_service_tests"

echo "==> Compiling unit tests (AlbumArtistStore)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/AlbumArtistStoreTests.mm" \
    "$PROJECT_DIR/src/Services/TidalAlbumArtistStore.mm" \
    "${API_CLIENT_SOURCES[@]}" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/album_artist_store_tests"

echo "==> Compiling unit tests (SourceEngine)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SourceEngineTests.mm" \
    "$PROJECT_DIR/src/Services/TidalSourceEngine.mm" \
    "$PROJECT_DIR/src/Services/TidalSearchService.mm" \
    "$PROJECT_DIR/src/Services/TidalResolveService.mm" \
    "$PROJECT_DIR/src/Core/TidalRelated.mm" \
    "$PROJECT_DIR/src/Core/TidalSourceMapping.mm" \
    "$PROJECT_DIR/src/Core/BrowserLogic.mm" \
    "$PROJECT_DIR/src/Core/MetadataSeed.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    "${API_CLIENT_SOURCES[@]}" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/source_engine_tests"

# Compares with the results recorded in core/tidal/tests/fixtures.
echo "==> Compiling unit tests (RecordedBehaviour)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedBehaviourTests.mm" \
    "$PROJECT_DIR/src/API/RateLimiter.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/BrowserLogic.mm" \
    "$PROJECT_DIR/src/Core/DashCachePolicy.mm" \
    "$PROJECT_DIR/src/Core/DownloadLink.mm" \
    "$PROJECT_DIR/src/Core/HTTPResponsePolicy.mm" \
    "$PROJECT_DIR/src/Core/LibraryLayout.mm" \
    "$PROJECT_DIR/src/Core/ManifestParser.mm" \
    "$PROJECT_DIR/src/Core/PaginationPolicy.mm" \
    "$PROJECT_DIR/src/Core/PKCEAuth.mm" \
    "$PROJECT_DIR/src/Core/StreamResolutionPolicy.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "$PROJECT_DIR/src/Core/TidalLog.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/TrackMatcher.mm" \
    "$PROJECT_DIR/src/Core/URLUtils.mm" \
    -framework Foundation -framework Security \
    -o "$TEST_BUILD_DIR/recorded_behaviour_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/recorded_behaviour_tests"
"$TEST_BUILD_DIR/manifest_parser_tests"
"$TEST_BUILD_DIR/stream_resolution_policy_tests"
"$TEST_BUILD_DIR/http_response_policy_tests"
"$TEST_BUILD_DIR/url_utils_tests"
"$TEST_BUILD_DIR/tidal_session_tests"
"$TEST_BUILD_DIR/response_parser_tests"
"$TEST_BUILD_DIR/sync_planner_tests"
"$TEST_BUILD_DIR/folder_tree_walker_tests"
"$TEST_BUILD_DIR/browser_logic_tests"
"$TEST_BUILD_DIR/dash_cache_policy_tests"
"$TEST_BUILD_DIR/library_layout_tests"
"$TEST_BUILD_DIR/pagination_policy_tests"
"$TEST_BUILD_DIR/stream_cache_tests"
"$TEST_BUILD_DIR/metadata_seed_tests"
"$TEST_BUILD_DIR/flac_from_fmp4_tests"
"$TEST_BUILD_DIR/track_matcher_tests"
"$TEST_BUILD_DIR/download_link_tests"
"$TEST_BUILD_DIR/save_cancel_state_tests"
"$TEST_BUILD_DIR/pkce_auth_tests"
"$TEST_BUILD_DIR/keychain_codec_tests"
"$TEST_BUILD_DIR/request_handle_tests"
"$TEST_BUILD_DIR/search_results_tests"
"$TEST_BUILD_DIR/request_cancel_tests"
"$TEST_BUILD_DIR/source_mapping_tests"
"$TEST_BUILD_DIR/related_tests"
"$TEST_BUILD_DIR/search_service_tests"
"$TEST_BUILD_DIR/album_artist_store_tests"
"$TEST_BUILD_DIR/source_engine_tests"

core_tests_build
core_tests_run
