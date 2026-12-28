#!/bin/bash
#
# run_tests.sh - Compile and run the unit tests of core/playlist_tabs and of
# the panel's view.
#
# No foobar2000 SDK and no Xcode target needed. Invoked as a gating phase by
# build.sh; exits non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

echo "==> Compiling unit tests (PlaylistTabsView)..."
core_later -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    -DJL_OBJC_PREFIX=foo_jl_playlist_tabs_tests -I"$PROJECT_DIR/../../shared/mac" \
    "$PROJECT_DIR/Tests/PlaylistTabsViewTests.mm" \
    "$PROJECT_DIR/src/UI/PlaylistTabsView.mm" \
    "$PROJECT_DIR/src/UI/TabDropReader.mm" \
    "$PROJECT_DIR/../../shared/mac/MacBridge.mm" \
    -framework Cocoa \
    -o "$TEST_BUILD_DIR/view_tests"

core_wait
echo "==> Running unit tests..."
"$TEST_BUILD_DIR/view_tests"

core_tests_build
core_tests_run
