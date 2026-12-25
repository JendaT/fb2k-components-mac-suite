#!/bin/bash
#
# check_list_paths.sh - Phase 6's List guard (p6-design D182, correction C1). While the display styles are built beside
# List, List's code stays as it was at c624231:
#   - Zero diff: List's model and the files under it, working tree included. Each file's git blob id
#     (git hash-object) has to equal the one recorded below.
#   - Additions only: the view, the layout derive and the row provider may gain lines, for the styles' one-line guards
#     and their imports, but no line of them is removed or changed. Each file is compared with `diff -U0` against the
#     recorded blob's content.
#
# Why blob ids, not the commit: the branch is rebased onto main before every merge, which rewrites c624231 and every
# commit after it. A blob id is the content's own hash, so it survives the rebase as long as main hasn't changed the
# file. A blob missing from the object store (a shallow clone, say) fails, naming it. Outside a git work tree there is
# nothing to compare with, and the suite prints "skipped" and passes.
#
# The ids were recorded with `git rev-parse c624231:<path>`. Moving the base (re-recording an id) or retiring a file takes
# a logged decision. Y16, phase 6's exit, took this suite out of run_tests.sh, so phases 7-8 and bug fixes can edit
# List's code; the script stays, as the record of phase 6's guard (docs/DISPLAY_STYLES.md, "The L-rule"). The golden
# checksums of Tests/SimPlaylistViewListGoldenTests.mm stay as ordinary tests.
#
# A negative control runs first, every time: the diff parser has to count the removals in a canned diff that has some
# (one of them a line starting "--", which reads like a header), find none in one with additions only, and count the
# removals in what this machine's `diff -U0` writes for two scratch files in build/tests. If it doesn't, the check
# fails.
#
# Run by run_tests.sh as the suite check_list_paths from Y2 to Y15, so build.sh and build_probe.sh ran it on every
# build. Since Y16 it runs by hand only, from the component directory: ./Scripts/check_list_paths.sh. Once a later phase
# edits a guarded file it fails, as it should: List's code is no longer phase 6's.
#
# Usage: check_list_paths.sh
# Exits non-zero if the control fails, a recorded blob is missing, a zero-diff file differs or a file is gone, or an
# additions-only file lost or changed a line.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

if [ $# -gt 0 ]; then
    echo "ERROR: check_list_paths.sh takes no arguments" >&2
    exit 1
fi

# Project-relative path, then its blob id at c624231, in one string: bash 3.2 (macOS) has no associative arrays.
ZERO_DIFF=(
    "src/Core/PlaylistLayoutModel.h 6f36097f6e06eada4bf1fcbf02263c8dda3987c0"
    "src/Core/PlaylistLayoutModel.mm 6e88f43ad80e0e86e067196f98afac9b89f579fa"
    "src/Core/PlaylistSelectionModel.h 83543842b23a27d574241ee7f304f3672ad88f45"
    "src/Core/PlaylistSelectionModel.mm 13306edb7b5e611495653f0184cc7b5dcb0381ed"
    "../../core/simplaylist/GroupPadding.h eb19d40f217322ad4e436dad01ba6cbedda70c11"
    "../../core/simplaylist/ArtColumnMarks.h d0de7ea2d61c90fea34824b49ea608116b83b664"
    "../../core/simplaylist/ArtSize.h 0870db4d7ffc65c861bb32dd32de36ee31ba7df9"
    "../../core/simplaylist/ArtBudget.h b8edcc91dbc86548d92140365c4e7bacfadbca98"
    "../../core/simplaylist/PlaylistViewportSession.h 5cd97958e03db328b295021bcaa9a8690ff5b86a"
    "../../core/simplaylist/PlaylistViewportSession.cpp 645638e0db12b5ddf7e95db4bfa075b63e0a3e2a"
    "../../core/simplaylist/ScrollAnchorCodec.h 41b9b8fa32ba3ab00ebfeda61085bef7ee662ed2"
    "../../core/simplaylist/ScrollAnchorCodec.cpp 75d82d74a9844d2774c9080d366d48c235fe1ee1"
    "../../core/simplaylist/LayoutFile.h 7bde604444d2025ee60d6764647cf348b8347283"
    "../../core/simplaylist/LayoutFile.cpp 6e6e296f7b0faaed85e88fa358dd1b0c359a7131"
    "src/Core/GroupCacheStore.h ab4d746c2b19e06f7bd544e64892e768a8a27be0"
    "src/Core/GroupCacheStore.mm 6d28a76f6e23b7840f96f03bb6437677f93aa5d0"
    "../../core/simplaylist/DetectionCore.h 8a6e1b5ab61c644443280a32033e35d021a86fca"
    "../../core/simplaylist/DetectionCore.cpp 277f2d2cf51ce90934faeacf765a4e996e027836"
)
ADDITIONS_ONLY=(
    "src/UI/SimPlaylistView.h 106e67a8bf3e8e0b08c848a00fb279659469fdd2"
    "src/UI/SimPlaylistView.mm 76535606acf55612382c77da1673ffa36878e7d1"
    "../../core/simplaylist/GroupLayout.h 8483646804524780f867d40a3d23406158f3a72e"
    "../../core/simplaylist/GroupLayout.cpp 13e866413e2b48884626cfe3d765cdf4330ceed6"
    "src/UI/SimPlaylistRowProvider.mm dab24932aee168c6aff93f2c74c1f105bb404310"
)

# The removed or changed lines in a unified diff on stdin: each "-" line after the first hunk header. The "---" and
# "+++" lines before it name the files; after it, a "-" line is a removal whatever follows the "-".
count_removals() {
    awk '
        /^@@/ { in_hunks = 1; next }
        in_hunks && /^-/ { removed++ }
        END { print removed + 0 }
    '
}

mkdir -p "$TEST_BUILD_DIR"
BASE_COPY="$TEST_BUILD_DIR/check_list_paths_base.txt"
failures=0

# The control.
control_removal="$(printf '%s\n' \
    '--- a/x.mm' \
    '+++ b/x.mm' \
    '@@ -3 +2,0 @@' \
    '-    return 1;' \
    '@@ -9,2 +8,2 @@' \
    '--- a comment line, removed' \
    '-    x = 2;' \
    '+    x = 3;' \
    '+// --- a comment line, added' | count_removals)"
control_additions="$(printf '%s\n' \
    '--- a/x.mm' \
    '+++ b/x.mm' \
    '@@ -3,0 +4,2 @@' \
    '+    if (style) return;' \
    '+--- an added line that starts like a header' \
    '@@ -20,0 +23 @@' \
    '+#import "x.h"' | count_removals)"
CONTROL_BEFORE="$TEST_BUILD_DIR/check_list_paths_control_before.txt"
CONTROL_AFTER="$TEST_BUILD_DIR/check_list_paths_control_after.txt"
printf 'one\n-- two\nthree\nfour\n' > "$CONTROL_BEFORE"
printf 'zero\none\nthree\nfour, changed\nfive\n' > "$CONTROL_AFTER"
control_live="$(diff -U0 "$CONTROL_BEFORE" "$CONTROL_AFTER" | count_removals || true)"
if [ "$control_removal" = "3" ] && [ "$control_additions" = "0" ] && [ "$control_live" = "2" ]; then
    echo "    ok   negative control: removals counted (3 of 3, 2 of 2 live), none in additions only"
else
    echo "    FAIL negative control: got $control_removal of 3 removals, $control_additions in additions only (0)," \
         "$control_live of 2 live"
    failures=$((failures + 1))
fi

if ! command -v git > /dev/null 2>&1 || ! git -C "$PROJECT_DIR" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    if [ "$failures" -gt 0 ]; then
        echo "==> check_list_paths: the negative control failed"
        exit 1
    fi
    echo "==> check_list_paths: skipped, not in a git work tree"
    exit 0
fi

# The recorded blob, or a failure naming it.
blob_present() {
    if git -C "$PROJECT_DIR" cat-file -e "$2^{blob}" 2> /dev/null; then
        return 0
    fi
    echo "    FAIL $1: its recorded blob $2 isn't in the object store"
    return 1
}

for entry in "${ZERO_DIFF[@]}"; do
    path="${entry%% *}"
    blob="${entry##* }"
    if ! blob_present "$path" "$blob"; then
        failures=$((failures + 1))
        continue
    fi
    if [ ! -f "$PROJECT_DIR/$path" ]; then
        echo "    FAIL $path: gone"
        failures=$((failures + 1))
        continue
    fi
    now="$(git -C "$PROJECT_DIR" hash-object "$PROJECT_DIR/$path")"
    if [ "$now" = "$blob" ]; then
        echo "    ok   $path: unchanged"
    else
        echo "    FAIL $path: changed (List's model files stay as at c624231):"
        git -C "$PROJECT_DIR" cat-file blob "$blob" > "$BASE_COPY"
        diff -U0 "$BASE_COPY" "$PROJECT_DIR/$path" | awk '/^@@/ { h = 1 } h' | head -20 || true
        failures=$((failures + 1))
    fi
done

for entry in "${ADDITIONS_ONLY[@]}"; do
    path="${entry%% *}"
    blob="${entry##* }"
    if ! blob_present "$path" "$blob"; then
        failures=$((failures + 1))
        continue
    fi
    if [ ! -f "$PROJECT_DIR/$path" ]; then
        echo "    FAIL $path: gone"
        failures=$((failures + 1))
        continue
    fi
    git -C "$PROJECT_DIR" cat-file blob "$blob" > "$BASE_COPY"
    # diff exits 1 when the files differ, and above 1 when it couldn't compare them.
    status=0
    diff_output="$(diff -U0 "$BASE_COPY" "$PROJECT_DIR/$path")" || status=$?
    if [ "$status" -gt 1 ]; then
        echo "    FAIL $path: diff couldn't compare it with its recorded blob"
        failures=$((failures + 1))
        continue
    fi
    removed="$(printf '%s\n' "$diff_output" | count_removals)"
    added="$(printf '%s\n' "$diff_output" | awk '/^@@/ { h = 1; next } h && /^\+/ { n++ } END { print n + 0 }')"
    if [ "$removed" = "0" ]; then
        echo "    ok   $path: $added lines added, none removed or changed"
    else
        echo "    FAIL $path: lines removed or changed: $removed (List's lines stay as at c624231; additions only)"
        printf '%s\n' "$diff_output" | awk '/^@@/ { h = 1 } h && (/^@@/ || /^-/)' | head -20
        failures=$((failures + 1))
    fi
done

total=$((${#ZERO_DIFF[@]} + ${#ADDITIONS_ONLY[@]}))
if [ "$failures" -gt 0 ]; then
    echo "==> check_list_paths: $failures failed"
    exit 1
fi
echo "==> check_list_paths: control passed, $total files as at c624231 (${#ZERO_DIFF[@]} unchanged, ${#ADDITIONS_ONLY[@]} additions only)"
