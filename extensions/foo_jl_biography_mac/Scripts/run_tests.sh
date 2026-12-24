#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang in ~1s — no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

echo "==> Compiling unit tests (LastFmParsing)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/LastFmParsingTests.mm" \
    "$PROJECT_DIR/src/Core/LastFmParsing.mm" \
    "$PROJECT_DIR/src/Core/BiographyData.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/lastfm_parsing_tests"

echo "==> Compiling unit tests (ArtistNameMatcher)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/ArtistNameMatcherTests.mm" \
    "$PROJECT_DIR/src/Core/ArtistNameMatcher.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/name_matcher_tests"

echo "==> Compiling unit tests (GalleryImageParsing)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/GalleryImageParsingTests.mm" \
    "$PROJECT_DIR/src/Core/GalleryImageParsing.mm" \
    "$PROJECT_DIR/src/Core/ArtistImage.mm" \
    -framework Foundation -framework CoreGraphics \
    -o "$TEST_BUILD_DIR/image_parsing_tests"

echo "==> Compiling unit tests (ArtistGalleryData)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/ArtistGalleryDataTests.mm" \
    "$PROJECT_DIR/src/Core/ArtistGalleryData.mm" \
    "$PROJECT_DIR/src/Core/ArtistImage.mm" \
    -framework Foundation -framework CoreGraphics \
    -o "$TEST_BUILD_DIR/gallery_data_tests"

echo "==> Compiling unit tests (RateLimiter)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/RateLimiterTests.mm" \
    "$PROJECT_DIR/src/Core/RateLimiter.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/rate_limiter_tests"

echo "==> Compiling unit tests (GalleryFetchState)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/GalleryFetchStateTests.mm" \
    "$PROJECT_DIR/src/Core/GalleryFetchState.mm" \
    "$PROJECT_DIR/src/Core/ArtistGalleryData.mm" \
    "$PROJECT_DIR/src/Core/ArtistImage.mm" \
    -framework Foundation -framework CoreGraphics \
    -o "$TEST_BUILD_DIR/fetch_state_tests"

echo "==> Compiling unit tests (MusicBrainzParsing)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/MusicBrainzParsingTests.mm" \
    "$PROJECT_DIR/src/Core/MusicBrainzParsing.mm" \
    "$PROJECT_DIR/src/Core/ArtistNameMatcher.mm" \
    "$PROJECT_DIR/src/Core/GalleryImageParsing.mm" \
    "$PROJECT_DIR/src/Core/ArtistImage.mm" \
    -framework Foundation -framework CoreGraphics \
    -o "$TEST_BUILD_DIR/musicbrainz_parsing_tests"

echo "==> Compiling unit tests (WikipediaParsing)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/WikipediaParsingTests.mm" \
    "$PROJECT_DIR/src/Core/WikipediaParsing.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/wikipedia_parsing_tests"

echo "==> Compiling unit tests (GalleryCacheKeys)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/GalleryCacheKeysTests.mm" \
    "$PROJECT_DIR/src/Core/GalleryCacheKeys.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/cache_keys_tests"

echo "==> Compiling unit tests (BiographyEmptyMessage)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/BiographyEmptyMessageTests.mm" \
    "$PROJECT_DIR/src/Core/BiographyEmptyMessage.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/empty_message_tests"

# The renamed function keeps the database out of the user's folders; the test defines it.
echo "==> Compiling unit tests (RecordedBehaviour)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    -DNSSearchPathForDirectoriesInDomains=BiographyTestFolders \
    "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedBehaviourTests.mm" \
    "$PROJECT_DIR"/src/API/*.mm \
    "$PROJECT_DIR/src/Core/ArtistImage.mm" \
    "$PROJECT_DIR/src/Core/ArtistNameMatcher.mm" \
    "$PROJECT_DIR/src/Core/BiographyCache.mm" \
    "$PROJECT_DIR/src/Core/BiographyData.mm" \
    "$PROJECT_DIR/src/Core/BiographyRequest.mm" \
    "$PROJECT_DIR/src/Core/GalleryCacheKeys.mm" \
    "$PROJECT_DIR/src/Core/GalleryImageParsing.mm" \
    "$PROJECT_DIR/src/Core/LastFmParsing.mm" \
    "$PROJECT_DIR/src/Core/MusicBrainzParsing.mm" \
    "$PROJECT_DIR/src/Core/RateLimiter.mm" \
    "$PROJECT_DIR/src/Core/WikipediaParsing.mm" \
    -framework Cocoa -lsqlite3 \
    -o "$TEST_BUILD_DIR/recorded_behaviour_tests"

# Without ArtistImageCache: the test has one that downloads nothing.
echo "==> Compiling unit tests (ViewLayout)..."
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/ViewLayoutTests.mm" \
    "$PROJECT_DIR/src/UI/ArtistGalleryView.mm" \
    "$PROJECT_DIR/src/UI/BiographyContentView.mm" \
    "$PROJECT_DIR/src/UI/BiographyEmptyView.mm" \
    "$PROJECT_DIR/src/UI/BiographyErrorView.mm" \
    "$PROJECT_DIR/src/UI/BiographyLoadingView.mm" \
    "$PROJECT_DIR/src/UI/LightboxWindowController.mm" \
    "$PROJECT_DIR/src/Core/ArtistImage.mm" \
    "$PROJECT_DIR/src/Core/BiographyData.mm" \
    -framework Cocoa -framework QuartzCore \
    -o "$TEST_BUILD_DIR/view_layout_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/lastfm_parsing_tests"
"$TEST_BUILD_DIR/name_matcher_tests"
"$TEST_BUILD_DIR/image_parsing_tests"
"$TEST_BUILD_DIR/gallery_data_tests"
"$TEST_BUILD_DIR/rate_limiter_tests"
"$TEST_BUILD_DIR/fetch_state_tests"
"$TEST_BUILD_DIR/musicbrainz_parsing_tests"
"$TEST_BUILD_DIR/wikipedia_parsing_tests"
"$TEST_BUILD_DIR/cache_keys_tests"
"$TEST_BUILD_DIR/empty_message_tests"
"$TEST_BUILD_DIR/recorded_behaviour_tests"
"$TEST_BUILD_DIR/view_layout_tests"

core_tests_build
core_tests_run
