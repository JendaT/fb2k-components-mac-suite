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

# compile <Name> <fixtures folder> <sources below src, or whole paths>...: Tests/<Name>Tests.mm with those sources
TESTS=()
compile() {
    local name="$1" fixtures="$2" source sources=()
    shift 2
    for source in "$@"; do
        [[ "$source" == /* ]] || source="$PROJECT_DIR/src/$source"
        sources+=("$source")
    done
    echo "==> Compiling unit tests ($name)..."
    # The renamed function keeps the database out of the user's folders; the test that needs it defines it.
    core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall -DJL_OBJC_PREFIX=foo_jl_biography \
        -DNSSearchPathForDirectoriesInDomains=BiographyTestFolders "-DJL_FIXTURES=\"$fixtures\"" \
        "$PROJECT_DIR/Tests/${name}Tests.mm" "${sources[@]}" "$CORE_ROOT/shared/mac/MacBridge.mm" \
        -framework Cocoa -framework QuartzCore -lsqlite3 \
        -o "$TEST_BUILD_DIR/$name"
    TESTS+=("$TEST_BUILD_DIR/$name")
}
MAC_FIXTURES="$PROJECT_DIR/Tests/fixtures"
CORE_FIXTURES="$CORE_DIR/tests/fixtures"

compile LastFmParsing "$MAC_FIXTURES" Core/LastFmParsing.mm Core/BiographyData.mm
compile ArtistNameMatcher "$MAC_FIXTURES" Core/ArtistNameMatcher.mm
compile GalleryImageParsing "$MAC_FIXTURES" Core/GalleryImageParsing.mm Core/ArtistImage.mm
compile ArtistGalleryData "$MAC_FIXTURES" Core/ArtistGalleryData.mm Core/ArtistImage.mm
compile RateLimiter "$MAC_FIXTURES" Core/RateLimiter.mm
compile MusicBrainzParsing "$MAC_FIXTURES" Core/MusicBrainzParsing.mm Core/ArtistNameMatcher.mm \
    Core/GalleryImageParsing.mm Core/ArtistImage.mm
compile WikipediaParsing "$MAC_FIXTURES" Core/WikipediaParsing.mm
compile GalleryCacheKeys "$MAC_FIXTURES" Core/GalleryCacheKeys.mm
compile ParsersSideBySide "$CORE_FIXTURES" Core/ArtistImage.mm Core/ArtistNameMatcher.mm Core/BiographyData.mm Core/GalleryCacheKeys.mm \
    Core/GalleryImageParsing.mm Core/LastFmParsing.mm Core/MusicBrainzParsing.mm Core/WikipediaParsing.mm
compile RecordedBehaviour "$CORE_FIXTURES" "$PROJECT_DIR"/src/API/*.mm Core/ArtistImage.mm \
    Core/ArtistNameMatcher.mm Core/BiographyCache.mm Core/BiographyData.mm Core/BiographyRequest.mm \
    Core/GalleryCacheKeys.mm Core/GalleryImageParsing.mm Core/LastFmParsing.mm Core/MusicBrainzParsing.mm \
    Core/RateLimiter.mm Core/WikipediaParsing.mm
# Without ArtistImageCache: the test has one that downloads nothing.
compile ViewLayout "$CORE_FIXTURES" UI/ArtistGalleryView.mm UI/BiographyContentView.mm UI/BiographyEmptyView.mm \
    UI/BiographyErrorView.mm UI/BiographyLoadingView.mm UI/LightboxWindowController.mm Core/ArtistImage.mm \
    Core/BiographyData.mm

echo "==> Running unit tests..."
for test in "${TESTS[@]}"; do
    echo "    $(basename "$test")"
    "$test"
done

core_tests_build
core_tests_run
