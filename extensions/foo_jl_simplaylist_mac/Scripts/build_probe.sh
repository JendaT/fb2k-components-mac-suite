#!/bin/bash
#
# build_probe.sh - Build foo_jl_simplaylist with the open-path probe compiled in
#
# Usage:
#   ./Scripts/build_probe.sh [OPTIONS]
#
# Options:
#   --clean       Clean build/probe before building
#   --regenerate  Regenerate Xcode project before building
#   --help        Show this help message
#
# Output: build/probe/Release/foo_jl_simplaylist.component. Release configuration,
# so optimised and timing-valid. build/Release is never written. There is no
# --install: a probe build belongs in a sandbox profile, never in the daily one.
# See docs/OPEN_PATH_PROBE.md.

set -e

# Component configuration
PROJECT_NAME="foo_jl_simplaylist"

# Load shared library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/../../../shared/scripts/lib.sh"

show_help() {
    head -16 "$0" | tail -14
    exit 0
}

BUILD_OPTS=""
while [ $# -gt 0 ]; do
    case "$1" in
        --clean|--regenerate) BUILD_OPTS="$BUILD_OPTS $1" ;;
        --help|-h) show_help ;;
        *)
            print_error "Unknown option: $1"
            exit 1
            ;;
    esac
    shift
done

# After sourcing lib.sh, which sets these for the normal build.
BUILD_CONFIG="Release"
BUILD_DIR="$PROJECT_DIR/build/probe"
COMPONENT_PATH="$BUILD_DIR/$BUILD_CONFIG/$PROJECT_NAME.component"
export XCODE_XCCONFIG_FILE="$SCRIPT_DIR/probe.xcconfig"

# The same gate as build.sh.
if ! "$SCRIPT_DIR/run_tests.sh"; then
    echo ""
    echo "==> ========================================="
    echo "==>   TESTS FAILED - build aborted"
    echo "==> ========================================="
    exit 1
fi

if ! do_build $BUILD_OPTS; then
    exit 1
fi
