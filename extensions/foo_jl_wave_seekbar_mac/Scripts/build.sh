#!/bin/bash
#
# build.sh - Build foo_jl_wave_seekbar component
#
# Usage:
#   ./Scripts/build.sh [OPTIONS]
#
# Options:
#   --debug       Build Debug configuration (default: Release)
#   --release     Build Release configuration
#   --clean       Clean before building
#   --regenerate  Regenerate Xcode project before building
#   --install     Install to foobar2000 after building
#   --help        Show this help message

set -e

# Component configuration
PROJECT_NAME="foo_jl_wave_seekbar"

# Load shared library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/../../../shared/scripts/lib.sh"

show_help() {
    head -16 "$0" | tail -12
    exit 0
}

# Parse arguments
if ! parse_build_args "$@"; then
    show_help
fi

# The GPU designs are compiled in as text: generate their source first. A project
# file from before they existed lists neither that file nor Metal, so make a new one.
python3 "$SCRIPT_DIR/embed_renderers.py"
PBXPROJ="$PROJECT_DIR/$PROJECT_NAME.xcodeproj/project.pbxproj"
if [ -f "$PBXPROJ" ] &&
   ! { grep -q "GpuRendererSources.cpp" "$PBXPROJ" && grep -q "Metal.framework" "$PBXPROJ"; }; then
    REGENERATE=true
fi

# Build options
BUILD_OPTS=""
[ "$CLEAN_FIRST" = true ] && BUILD_OPTS="$BUILD_OPTS --clean"
[ "$REGENERATE" = true ] && BUILD_OPTS="$BUILD_OPTS --regenerate"

# Unit tests gate the build: pure-logic Core modules must pass before compiling
# the component. Fast (~1s) - SDK-free, no Xcode.
if ! "$SCRIPT_DIR/run_tests.sh"; then
    echo ""
    echo "==> ========================================="
    echo "==>   TESTS FAILED - build aborted"
    echo "==> ========================================="
    exit 1
fi

# Run build
if do_build $BUILD_OPTS; then
    # Install if requested
    if [ "$INSTALL_AFTER" = true ]; then
        do_install
    fi
else
    exit 1
fi
