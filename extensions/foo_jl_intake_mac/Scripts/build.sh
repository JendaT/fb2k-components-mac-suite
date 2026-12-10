#!/bin/bash
#
# build.sh - Build foo_jl_intake component
#
# Usage:
#   ./Scripts/build.sh [OPTIONS]
#
# Needs bun: the component ships the intake CLI (Scripts/build_cli.sh).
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
PROJECT_NAME="foo_jl_intake"

# Load shared library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/../../../shared/scripts/lib.sh"

show_help() {
    head -17 "$0" | tail -13
    exit 0
}

# Parse arguments
if ! parse_build_args "$@"; then
    show_help
fi

# Build options. Not --clean: do_build would delete the compiled CLI with the
# rest of build/ (see below).
BUILD_OPTS=""
[ "$REGENERATE" = true ] && BUILD_OPTS="$BUILD_OPTS --regenerate"

# The component ships the intake CLI, which bun compiles. Without bun this
# fails here, not after the minutes of unit tests.
"$SCRIPT_DIR/build_cli.sh" --check || exit 1

# Unit tests gate the build: pure-logic Core models must pass before compiling
# the component. Fast (~1s) — no SDK, no Xcode.
if ! "$SCRIPT_DIR/run_tests.sh"; then
    echo ""
    echo "==> ========================================="
    echo "==>   TESTS FAILED - build aborted"
    echo "==> ========================================="
    exit 1
fi

# Clean, then the bundled CLI (build/cli), which Xcode copies into the bundle.
if [ "$CLEAN_FIRST" = true ]; then
    print_status "Cleaning build directory..."
    rm -rf "${BUILD_DIR:?}"
fi
"$SCRIPT_DIR/build_cli.sh" || exit 1

# Run build
if do_build $BUILD_OPTS; then
    # Install if requested
    if [ "$INSTALL_AFTER" = true ]; then
        do_install
    fi
else
    exit 1
fi
