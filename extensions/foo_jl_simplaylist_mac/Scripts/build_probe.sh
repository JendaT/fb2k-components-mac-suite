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
#   --archive     After the build, keep a copy as
#                 ~/Projects/Foobar2000-probe/components/<commit>.component, for
#                 capture_refshots.sh --component and bisect. Refuses if the sources
#                 differ from the commit: the copy has to be what its name says.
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
    head -20 "$0" | tail -18
    exit 0
}

BUILD_OPTS=""
ARCHIVE=false
while [ $# -gt 0 ]; do
    case "$1" in
        --clean|--regenerate) BUILD_OPTS="$BUILD_OPTS $1" ;;
        --archive) ARCHIVE=true ;;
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

# Everything the binary is built from. Docs, scripts and the backlog can differ.
sources_differ_from_commit() {
    [ -n "$(git -C "$PROJECT_DIR" status --porcelain -- src Resources Scripts/probe.xcconfig \
        Scripts/generate_xcode_project.rb "$REPO_ROOT/shared" "$REPO_ROOT/core")" ]
}

archive_build() {
    local commit root="$HOME/Projects/Foobar2000-probe" dest temp
    commit="$(git -C "$PROJECT_DIR" rev-parse HEAD)"
    dest="$root/components/$commit.component"
    if [ -e "$dest" ]; then
        print_info "Already archived: $dest"
        return 0
    fi
    if [ -L "$root" ] || ! mkdir -p "$root/components" || ! chmod 700 "$root"; then
        print_error "Can't use $root/components"
        return 1
    fi
    # A clone where it can be, and whole or not at all under the final name.
    temp="$root/components/$commit.tmp.$$"
    if ! cp -cRp "$COMPONENT_PATH" "$temp" || ! mv "$temp" "$dest"; then
        print_error "Can't archive to $dest"
        return 1
    fi
    print_success "Archived: $dest"
}

if [ "$ARCHIVE" = true ] && sources_differ_from_commit; then
    print_error "--archive: the sources differ from the commit, so a copy named after it would be wrong. Commit first."
    exit 1
fi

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

if [ "$ARCHIVE" = true ] && ! archive_build; then
    exit 1
fi
