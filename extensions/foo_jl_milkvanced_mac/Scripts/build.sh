#!/bin/bash
#
# build.sh - Build foo_jl_milkvanced component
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

PROJECT_NAME="foo_jl_milkvanced"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/../../../shared/scripts/lib.sh"

show_help() {
    head -16 "$0" | tail -12
    exit 0
}

if ! parse_build_args "$@"; then
    show_help
fi

BUILD_OPTS=""
[ "$CLEAN_FIRST" = true ] && BUILD_OPTS="$BUILD_OPTS --clean"
[ "$REGENERATE" = true ] && BUILD_OPTS="$BUILD_OPTS --regenerate"

# Bundled libprojectM: built once into third_party/install (downloads the
# release tarball on first run only; later builds are offline no-ops).
if ! "$SCRIPT_DIR/build_projectm.sh"; then
    echo ""
    echo "==> ========================================="
    echo "==>   projectM BUILD FAILED - build aborted"
    echo "==> ========================================="
    exit 1
fi

# Unit tests gate the build: pure-logic Core models must pass before compiling
# the component. Fast (~1s) — plain C++, no SDK, no Xcode.
if ! "$SCRIPT_DIR/run_tests.sh"; then
    echo ""
    echo "==> ========================================="
    echo "==>   TESTS FAILED - build aborted"
    echo "==> ========================================="
    exit 1
fi

if do_build $BUILD_OPTS; then
    if [ "$INSTALL_AFTER" = true ]; then
        do_install
    fi
else
    exit 1
fi
