#!/bin/bash
#
# check_sdk_free.sh - The view, and what it draws and drops with, compile with no foobar2000 SDK, and so do the column
# header bar, the band (W7), the column fitter, the Display Style menu and the controller's four headers.
#
# Each file below is compiled -fsyntax-only with no -I and no prefix header, so an include that reaches
# src/fb2k_sdk.h or the SDK fails it. Twice per file: plain, and with -DSIMPLAYLIST_PROBE=1, because the probe
# build's #if blocks include more.
#
# Negative control first, in both variants: a scratch file in build/tests that includes src/fb2k_sdk.h has to fail
# with the same flags. If it compiles, the SDK is reachable without -I (through CPATH, say), the files' passes
# would prove nothing, and the check fails.
#
# Plain clang++ builds against the Command Line Tools SDK (27.2 when this was written), while the product builds
# against Xcode's (27.0). A difference between Apple SDKs is the product build's to catch: this check is only
# about the foobar2000 SDK.
#
# Run by run_tests.sh as the suite check_sdk_free, so build.sh and build_probe.sh run it on every build.
# Tests/SimPlaylistViewLinkTests.mm is the link half: it links the view with none of src/Integration.
#
# Usage: check_sdk_free.sh
# Exits non-zero if the control compiles or any file fails to.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

if [ $# -gt 0 ]; then
    echo "ERROR: check_sdk_free.sh takes no arguments" >&2
    exit 1
fi

# Project-relative. SimPlaylistView.mm covers SimPlaylistView.h and SimPlaylistView+Styles.h (and through it
# Core/GridLayout.h); SimPlaylistView+Rows.mm, the Rows style's category, covers SimPlaylistView+ListParts.h and
# SimPlaylistViewDrawing.h; SimPlaylistView+Grid.mm is the Grid style's category. SimPlaylistStyleMenu.mm covers
# SimPlaylistStyleMenu.h and Core/DisplayStyleOptions.h. SimPlaylistRoleBand.mm, the band (W7), covers its header. The
# controller's .mm files are the SDK side, so its headers are checked alone, through CONTROLLER_HEADER,
# CONTROLLER_PRIVATE_HEADER (what the probe category reads, Core/RoleBandText.h through it), CONTROLLER_STYLES_HEADER (the
# display style glue's category) and CONTROLLER_BINDING_HEADER (the binding glue's, W7): one line each, written below as
# the control is.
CONTROLLER_HEADER=build/tests/check_sdk_free_controller_header.mm
CONTROLLER_PRIVATE_HEADER=build/tests/check_sdk_free_controller_private_header.mm
CONTROLLER_STYLES_HEADER=build/tests/check_sdk_free_controller_styles_header.mm
CONTROLLER_BINDING_HEADER=build/tests/check_sdk_free_controller_binding_header.mm
FILES=(
    src/UI/SimPlaylistView.mm
    src/UI/SimPlaylistView+Rows.mm
    src/UI/SimPlaylistView+Grid.mm
    src/UI/SimPlaylistDropPayload.mm
    src/UI/SimPlaylistDragItem.mm
    src/UI/AlbumArtPlaceholder.mm
    src/UI/SimPlaylistHeaderBar.mm
    src/UI/SimPlaylistRoleBand.mm
    src/UI/SimPlaylistStyleMenu.mm
    src/Core/ColumnFitter.mm
    src/Core/PlaylistCommands.mm
    "$CONTROLLER_HEADER"
    "$CONTROLLER_PRIVATE_HEADER"
    "$CONTROLLER_STYLES_HEADER"
    "$CONTROLLER_BINDING_HEADER"
)

FLAGS=(-x objective-c++ -std=gnu++20 -mmacosx-version-min=12.0 -fobjc-arc -fsyntax-only -Wall)

# Two lists side by side: bash 3.2 (macOS) has no associative arrays.
VARIANT_NAMES=(plain SIMPLAYLIST_PROBE=1)
VARIANT_DEFINES=("" -DSIMPLAYLIST_PROBE=1)

mkdir -p "$TEST_BUILD_DIR"
CONTROL="$TEST_BUILD_DIR/check_sdk_free_control.mm"
printf '#include "../../src/fb2k_sdk.h"\n' > "$CONTROL"
printf '#import "../../src/UI/SimPlaylistController.h"\n' > "$PROJECT_DIR/$CONTROLLER_HEADER"
printf '#import "../../src/UI/SimPlaylistController+Private.h"\n' > "$PROJECT_DIR/$CONTROLLER_PRIVATE_HEADER"
printf '#import "../../src/UI/SimPlaylistController+Styles.h"\n' > "$PROJECT_DIR/$CONTROLLER_STYLES_HEADER"
printf '#import "../../src/UI/SimPlaylistController+Binding.h"\n' > "$PROJECT_DIR/$CONTROLLER_BINDING_HEADER"

failures=0
compiles=0

# The flags for variant $1, one per line.
variant_flags() {
    printf '%s\n' "${FLAGS[@]}"
    if [ -n "${VARIANT_DEFINES[$1]}" ]; then
        printf '%s\n' "${VARIANT_DEFINES[$1]}"
    fi
}

for v in 0 1; do
    flags=()
    while IFS= read -r flag; do flags+=("$flag"); done < <(variant_flags "$v")
    name="${VARIANT_NAMES[$v]}"

    if output="$(cd "$PROJECT_DIR" && clang++ "${flags[@]}" "$CONTROL" 2>&1)"; then
        echo "    FAIL negative control ($name): a file including src/fb2k_sdk.h compiled, so the SDK is reachable"
        failures=$((failures + 1))
    else
        first_error="$(printf '%s\n' "$output" | grep -m1 'error:' || true)"
        echo "    ok   negative control ($name): refused, ${first_error##*error: }"
    fi

    for file in "${FILES[@]}"; do
        compiles=$((compiles + 1))
        if [ ! -f "$PROJECT_DIR/$file" ]; then
            echo "    FAIL $file ($name): no such file"
            failures=$((failures + 1))
            continue
        fi
        # From the project directory, so diagnostics name the file as listed. Warnings show; only errors fail.
        if output="$(cd "$PROJECT_DIR" && clang++ "${flags[@]}" "$file" 2>&1)"; then
            echo "    ok   $file ($name)"
        else
            echo "    FAIL $file ($name)"
            failures=$((failures + 1))
        fi
        if [ -n "$output" ]; then
            printf '%s\n' "$output"
        fi
    done
done

if [ "$failures" -gt 0 ]; then
    echo "==> check_sdk_free: $failures failed"
    exit 1
fi
echo "==> check_sdk_free: control refused in both variants, $compiles compiles with no SDK"
