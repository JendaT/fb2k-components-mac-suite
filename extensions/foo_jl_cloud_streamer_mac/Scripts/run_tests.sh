#!/bin/bash
#
# run_tests.sh - Compile and run the component's unit tests: here the parts of
# core/cloud_streamer on the Mac's own services, the panel and the preferences
# page on a stand-in for the SDK, then those of the core itself.
# No Xcode target or SDK needed. Invoked as a gating phase by build.sh; exits
# non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

MAC_DIR="$PROJECT_DIR/../../shared/mac"
CXXFLAGS=(-x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall -framework Foundation -framework AppKit
    -DJL_OBJC_PREFIX=cloud_streamer_test)
MAC=("$MAC_DIR/MacBridge.mm" "$MAC_DIR/MacClock.cpp" "$MAC_DIR/MacDecomposing.mm" "$MAC_DIR/MacExecutor.mm" "$MAC_DIR/MacFiles.cpp"
    "$MAC_DIR/MacHttp.mm" "$MAC_DIR/MacProcesses.cpp" "$MAC_DIR/MacReachability.mm")

echo "==> Compiling unit tests (YtDlpProcess)..."
core_later "${CXXFLAGS[@]}" "${MAC[@]}" \
    "$PROJECT_DIR/Tests/YtDlpProcessTests.mm" \
    -o "$TEST_BUILD_DIR/ytdlp_process_tests"

echo "==> Compiling unit tests (Caches)..."
core_later "${CXXFLAGS[@]}" "${MAC[@]}" \
    "$PROJECT_DIR/Tests/CachesTests.mm" \
    "$PROJECT_DIR/src/Integration/CloudParts.mm" \
    -o "$TEST_BUILD_DIR/caches_tests"

for view in CloudBrowser CloudPreferences; do
    echo "==> Compiling unit tests ($view)..."
    core_later "${CXXFLAGS[@]}" -I "$PROJECT_DIR/Tests/SdkStandIn" "$MAC_DIR/MacBridge.mm" \
        "$PROJECT_DIR/Tests/${view}Tests.mm" \
        "$PROJECT_DIR/src/UI/${view}Controller.mm" \
        "$CORE_DIR/fb2k/AddToPlaylist.cpp" \
        -o "$TEST_BUILD_DIR/${view}_tests"
done

core_wait
echo "==> Running unit tests..."
"$TEST_BUILD_DIR/ytdlp_process_tests"
"$TEST_BUILD_DIR/caches_tests"
"$TEST_BUILD_DIR/CloudBrowser_tests"
"$TEST_BUILD_DIR/CloudPreferences_tests"

core_tests_build
core_tests_run

echo "==> All unit tests passed."
