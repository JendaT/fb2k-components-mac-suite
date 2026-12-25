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

FLAGS=()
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
        -DNSSearchPathForDirectoriesInDomains=BiographyTestFolders "-DJL_FIXTURES=\"$fixtures\"" ${FLAGS[@]+"${FLAGS[@]}"} \
        "$PROJECT_DIR/Tests/${name}Tests.mm" "${sources[@]}" "$CORE_ROOT/shared/mac/MacBridge.mm" \
        -framework Cocoa -framework QuartzCore -framework ImageIO -framework CoreServices \
        -o "$TEST_BUILD_DIR/$name"
    TESTS+=("$TEST_BUILD_DIR/$name")
}
CORE_FIXTURES="$CORE_DIR/tests/fixtures"
CORE_MAC=("$CORE_ROOT"/shared/mac/{MacHttp,MacExecutor}.mm "$CORE_ROOT"/shared/mac/{MacClock,MacFiles}.cpp)
GALLERY=(Core/ArtistGalleryData.mm Core/ArtistImage.mm Core/GalleryArchive.mm)
LOOKUP=(API/BiographySources.mm Core/BiographyData.mm Core/BiographyFetcher.mm Core/BiographyServices.mm
    "${GALLERY[@]}" "${CORE_MAC[@]}")

compile ArtistGalleryData "$PROJECT_DIR/Tests/fixtures" "${GALLERY[@]}"
compile RecordedBehaviour "$CORE_FIXTURES" "${LOOKUP[@]}"
compile Lookup "$CORE_FIXTURES" Core/ArtistGalleryCoordinator.mm Core/ArtistImageCache.mm "${LOOKUP[@]}"
# Without ArtistImageCache: the test has one that downloads nothing.
VIEWS=(UI/ArtistGalleryView.mm UI/BiographyContentView.mm UI/BiographyEmptyView.mm UI/BiographyErrorView.mm
    UI/BiographyLoadingView.mm)
compile ViewLayout "$CORE_FIXTURES" "${VIEWS[@]}" UI/LightboxWindowController.mm Core/ArtistImage.mm Core/BiographyData.mm
# The whole panel, with a foobar2000 of its own: Tests/FakeSdk.
FLAGS=(-I "$PROJECT_DIR/Tests/FakeSdk")
compile Panel "$CORE_FIXTURES" Integration/Main.mm UI/BiographyController.mm "${VIEWS[@]}" Core/ArtistGalleryCoordinator.mm \
    Core/BiographyCallbackManager.mm Core/BiographyRequest.mm "${LOOKUP[@]}"

echo "==> Running unit tests..."
for test in "${TESTS[@]}"; do
    echo "    $(basename "$test")"
    "$test"
done

core_tests_build
core_tests_run
