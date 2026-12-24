#!/bin/bash
#
# compare_shots.sh - Compare a set of reference shots with another, by name, with Tests/PixelDiff.mm.
#
# Usage:
#   ./Scripts/compare_shots.sh <ref> <new> <diffdir> [--masked] [--subset] [--only <shot,shot>] [--tolerance <n>]
#   ./Scripts/compare_shots.sh --self-test [dir]
#
#   <ref>, <new>   Folders as capture_refshots.sh leaves them: <name>.png, <name>.art.tsv, manifest.tsv.
#   <diffdir>      Gets summary.tsv, and <name>.diff.png for each shot that differs.
#   --masked       Art rects don't count (D7). The two sets' rects have to match, or the layout moved.
#                  Their no_image, art and loading counts have to match too, or it's a retry: a cover
#                  that's gone leaves its rect, and what's drawn instead is inside it.
#   --subset       <new> holds only some of the shots, as under bisect: the rest aren't missing. One
#                  its manifest names is part of it, image or not.
#   --only         Compares these shots alone, comma-separated, and no other either set has: neither missing nor
#                  extra. Each is held to both sets as without it, so one that's in neither is missing. For a set
#                  that has more shots than its reference, as a styles set from Y10 on (Rows and Grid) against one
#                  from before (Rows): the reference's names, from its manifest.
#   --tolerance    Passed to PixelDiff, 0 by default.
#   --self-test    PixelDiff's own test, then this script's on generated images. Starts no foobar2000.
#
# Verdict per shot, in the table and in summary.tsv:
#   same      No pixel differs.
#   differs   A pixel differs, and the capture has nothing to say against it.
#   retry     Not a result (D20): a pixel differs and a shot's no_image count differs between the
#             sets, or either was perturbed; or its status isn't ok in either set, with or without
#             an image; or, under --masked, no pixel differs but its art counts do, or a cover larger
#             than its art_bucket stands in. Capture again.
#   skipped   Listed in <ref>/unstable.txt, because it failed the stability gate.
#   missing   In <ref>, not in <new>.
#   extra     In <new>, not in <ref>.
#   error     PixelDiff couldn't compare them, or --masked has no rects or counts to go by.
#
# Exit codes: 0 all same; 1 at least one differs; 2 an error, a shot missing or extra, or nothing to
# compare; 4 no difference to report, but at least one retry. A higher-ranked one wins, in the order
# 2, 1, 4.
#
# Reads and writes only the folders it is given, and build/tools for PixelDiff.

set -u
set -o pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PIXEL_DIFF="$PROJECT_DIR/build/tools/PixelDiff"
PIXEL_DIFF_SOURCE="$PROJECT_DIR/Tests/PixelDiff.mm"

readonly EXIT_DIFFERS=1
readonly EXIT_ERROR=2
readonly EXIT_RETRY=4

usage() {
    sed -n '3,/^# Reads and writes only/p' "${BASH_SOURCE[0]}" | sed -e 's/^# \{0,1\}//'
    exit "${1:-0}"
}

die() { printf 'compare_shots: %s\n' "$*" >&2; exit "$EXIT_ERROR"; }

build_pixel_diff() {
    [ ! -x "$PIXEL_DIFF" ] || [ "$PIXEL_DIFF_SOURCE" -nt "$PIXEL_DIFF" ] || return 0
    mkdir -p "$(dirname "$PIXEL_DIFF")" || die "can't create $(dirname "$PIXEL_DIFF")"
    clang++ -x objective-c++ -std=gnu++20 -O2 -Wall "$PIXEL_DIFF_SOURCE" \
        -framework CoreGraphics -framework ImageIO -framework CoreFoundation \
        -o "$PIXEL_DIFF" || die "PixelDiff didn't compile"
}

# A column of a shot's line in a manifest, by the header's name. Empty with no manifest or no line.
manifest_field() {
    local file="$1/manifest.tsv" name="$2" column="$3"
    [ -f "$file" ] || return 0
    awk -F'\t' -v name="$name" -v column="$column" '
        NR == 1 { for (i = 1; i <= NF; i++) if ($i == column) wanted = i; next }
        wanted && $1 == name { print $wanted; exit }' "$file"
}

shot_names() {
    find "$1" -maxdepth 1 -type f -name '*.png' | sed -e 's|.*/||' -e 's|\.png$||' | sort
}

# Every shot either set has an image of or a manifest line for: a failed capture may leave only the line.
all_shot_names() {
    local folder
    {
        for folder in "$1" "$2"; do
            shot_names "$folder"
            [ ! -f "$folder/manifest.tsv" ] || awk -F'\t' 'NR > 1 { print $1 }' "$folder/manifest.tsv"
        done
    } | sort -u
}

status_not_ok() {
    [ -n "$1" ] && [ "$1" != ok ]
}

# Whatever pixels differ, the capture may say this one proves nothing: art that didn't arrive in one
# set of the two, or a metadb or playlist event in the shot.
capture_says_retry() {
    local ref="$1" new="$2" name="$3" ref_no_image new_no_image
    ref_no_image="$(manifest_field "$ref" "$name" no_image)"
    new_no_image="$(manifest_field "$new" "$name" no_image)"
    [ "$ref_no_image" = "$new_no_image" ] || return 0
    [ "$(manifest_field "$ref" "$name" perturbed)" = "$(manifest_field "$new" "$name" perturbed)" ] || return 0
    [ "$(manifest_field "$new" "$name" perturbed)" = "" ] && return 1
    [ "$(manifest_field "$new" "$name" perturbed)" = "0" ] && return 1
    return 0
}

# The first count --masked goes by that either set doesn't have for this shot.
missing_art_count() {
    local ref="$1" new="$2" name="$3" column
    for column in no_image art loading; do
        if [ -z "$(manifest_field "$ref" "$name" "$column")" ] || [ -z "$(manifest_field "$new" "$name" "$column")" ]; then
            printf '%s\n' "$column"
            return 0
        fi
    done
}

# What says art was lost when its pixels don't count. Prints a line for each thing, or nothing.
# art_px above art_bucket is another size standing in, as a load is at most the size it's for on either
# side. art_bucket is that size, the exact pixels since AF1, and the bucket above them in a set before then.
# Below it says nothing: a small source stays small, and art_px is only the shot's largest. A reference
# from before S26 has neither column, so this goes by the new set alone.
masked_art_notes() {
    local ref="$1" new="$2" name="$3" column ref_count new_count asked pixels
    for column in no_image art loading; do
        ref_count="$(manifest_field "$ref" "$name" "$column")"
        new_count="$(manifest_field "$new" "$name" "$column")"
        [ "$ref_count" = "$new_count" ] || printf '    %s: %s in the reference, %s in the new shot\n' "$column" "$ref_count" "$new_count"
    done
    asked="$(manifest_field "$new" "$name" art_bucket)"
    pixels="$(manifest_field "$new" "$name" art_px)"
    if [ -n "$asked" ] && [ -n "$pixels" ] && [ "$pixels" -gt "$asked" ]; then
        printf '    art_px %s is above art_bucket %s: another size stands in\n' "$pixels" "$asked"
    fi
}

compare_sets() {
    local ref="" new="" diffdir="" masked=0 subset=0 tolerance=0 only="" only_names=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --masked) masked=1 ;;
            --subset) subset=1 ;;
            --only)
                [ $# -ge 2 ] || die "--only needs shot names"
                only="$2"
                [[ "$only" =~ ^[A-Za-z0-9_-]+(,[A-Za-z0-9_-]+)*$ ]] \
                    || die "--only: shot names, comma-separated: letters, digits, '_' and '-': '$only'"
                shift
                ;;
            --tolerance) [ $# -ge 2 ] || die "--tolerance needs a value"; tolerance="$2"; shift ;;
            --*) die "unknown option: $1" ;;
            *)
                if [ -z "$ref" ]; then ref="$1"
                elif [ -z "$new" ]; then new="$1"
                elif [ -z "$diffdir" ]; then diffdir="$1"
                else die "too many arguments: $1"
                fi
                ;;
        esac
        shift
    done
    [ -n "$diffdir" ] || usage "$EXIT_ERROR"
    [ -d "$ref" ] || die "no such set: $ref"
    [ -d "$new" ] || die "no such set: $new"
    mkdir -p "$diffdir" || die "can't create $diffdir"
    build_pixel_diff
    # --only's names, one a line, each once.
    [ -z "$only" ] || only_names="$(tr ',' '\n' <<< "$only" | sort -u)"

    [ -e "$ref/STABLE" ] || [ ! -f "$ref/manifest.tsv" ] || printf 'NOTE: %s has no STABLE marker: it hasn'"'"'t passed the stability gate.\n' "$ref"

    local summary="$diffdir/summary.tsv" name verdict line status status_ref status_new
    local same=0 differs=0 retry=0 skipped=0 missing=0 extra=0 errors=0 mask_args no_count notes
    printf 'name\tverdict\tdiff_px\ttotal_px\tpct\tbbox\tmax_delta\n' > "$summary"

    # <verdict> <name> [<the rest of PixelDiff's line>]
    report() {
        printf '%s\t%s\t%s\n' "$1" "$2" "${3:--	-	-	-	-}"
        printf '%s\t%s\t%s\n' "$2" "$1" "${3:--	-	-	-	-}" >> "$summary"
    }

    printf 'verdict\tname\tdiff_px\ttotal_px\tpct\tbbox\tmax_delta\n'
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        # Not one of --only's.
        if [ -n "$only" ] && ! grep -Fxq -- "$name" <<< "$only_names"; then continue; fi
        status_ref="$(manifest_field "$ref" "$name" status)"
        status_new="$(manifest_field "$new" "$name" status)"
        # Not asked for. A shot the new manifest names was, whatever became of its image.
        if [ "$subset" = 1 ] && [ ! -f "$new/$name.png" ] && [ -z "$status_new" ]; then continue; fi
        if [ -f "$ref/unstable.txt" ] && grep -Fxq -- "$name" "$ref/unstable.txt"; then
            report skipped "$name"
            skipped=$((skipped + 1))
            continue
        fi
        if status_not_ok "$status_new"; then
            report retry "$name"
            printf '    status of the new shot: %s\n' "$status_new"
            retry=$((retry + 1))
            continue
        fi
        if status_not_ok "$status_ref"; then
            report retry "$name"
            printf '    status of the reference shot: %s\n' "$status_ref"
            retry=$((retry + 1))
            continue
        fi
        if [ ! -f "$new/$name.png" ]; then
            report missing "$name"
            missing=$((missing + 1))
            continue
        fi
        if [ ! -f "$ref/$name.png" ]; then
            report extra "$name"
            extra=$((extra + 1))
            continue
        fi

        mask_args=()
        if [ "$masked" = 1 ]; then
            if [ ! -f "$ref/$name.art.tsv" ] || [ ! -f "$new/$name.art.tsv" ]; then
                report error "$name"
                printf '    --masked with no art rects\n'
                errors=$((errors + 1))
                continue
            fi
            if ! cmp -s "$ref/$name.art.tsv" "$new/$name.art.tsv"; then
                report differs "$name"
                printf '    the art rects moved\n'
                differs=$((differs + 1))
                continue
            fi
            no_count="$(missing_art_count "$ref" "$new" "$name")"
            if [ -n "$no_count" ]; then
                report error "$name"
                printf '    --masked with no %s count\n' "$no_count"
                errors=$((errors + 1))
                continue
            fi
            mask_args=(--mask "$new/$name.art.tsv")
        fi

        line="$("$PIXEL_DIFF" "$ref/$name.png" "$new/$name.png" --name "$name" --tolerance "$tolerance" \
            --diff "$diffdir/$name.diff.png" ${mask_args[@]+"${mask_args[@]}"} 2>&1)"
        status=$?
        notes=""
        case "$status" in
            0)
                [ "$masked" = 0 ] || notes="$(masked_art_notes "$ref" "$new" "$name")"
                if [ -n "$notes" ]; then
                    verdict=retry
                    retry=$((retry + 1))
                else
                    verdict=same
                    same=$((same + 1))
                fi
                ;;
            1)
                if capture_says_retry "$ref" "$new" "$name"; then
                    verdict=retry
                    retry=$((retry + 1))
                else
                    verdict=differs
                    differs=$((differs + 1))
                fi
                ;;
            *)
                report error "$name"
                printf '    %s\n' "$line"
                errors=$((errors + 1))
                continue
                ;;
        esac
        report "$verdict" "$name" "${line#*	}"
        [ -z "$notes" ] || printf '%s\n' "$notes"
    done < <(all_shot_names "$ref" "$new")
    # One of --only's that neither set has: missing, as a shot the reference has and the new set hasn't is.
    if [ -n "$only" ]; then
        while IFS= read -r name; do
            [ -n "$name" ] || continue
            all_shot_names "$ref" "$new" | grep -Fxq -- "$name" && continue
            report missing "$name"
            printf '    in neither set\n'
            missing=$((missing + 1))
        done <<< "$only_names"
    fi

    printf 'COMPARE: same %d, differs %d, retry %d, skipped %d, missing %d, extra %d, errors %d. Table: %s\n' \
        "$same" "$differs" "$retry" "$skipped" "$missing" "$extra" "$errors" "$summary"
    # Nothing compared can't read as a match: bisect would take a broken commit for a good one.
    if [ $((same + differs + retry + missing + extra + errors)) = 0 ]; then
        printf 'compare_shots: nothing to compare\n' >&2
        return "$EXIT_ERROR"
    fi
    [ $((missing + extra + errors)) = 0 ] || return "$EXIT_ERROR"
    [ "$differs" = 0 ] || return "$EXIT_DIFFERS"
    [ "$retry" = 0 ] || return "$EXIT_RETRY"
    return 0
}

# ------------------------------------------------------------------------------- self-test

# Writes a solid PNG, with an optional pixel in another colour: <path> <w> <h> <r,g,b,a> [<x,y,r,g,b,a>].
# Python, because this tests the folder logic: PixelDiff's own test covers reading and comparing.
make_png() {
    python3 -I - "$@" <<'PY'
import struct, sys, zlib

path, width, height, colour = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
pixel = bytes(int(c) for c in colour.split(","))
row = pixel * width
rows = [bytearray(row) for _ in range(height)]
if len(sys.argv) > 5:
    x, y, *other = (int(c) for c in sys.argv[5].split(","))
    rows[y][x * 4:x * 4 + 4] = bytes(other)
raw = b"".join(b"\0" + bytes(r) for r in rows)

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

with open(path, "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n")
    f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)))
    f.write(chunk(b"IDAT", zlib.compress(raw)))
    f.write(chunk(b"IEND", b""))
PY
}

TESTS_PASSED=0
TESTS_FAILED=0

# <what> <exit wanted> <arguments>. Leaves the output in TEST_OUTPUT.
expect_exit() {
    local what="$1" want="$2" got
    shift 2
    TEST_OUTPUT="$("${BASH_SOURCE[0]}" "$@" 2>&1)"
    got=$?
    if [ "$got" = "$want" ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf 'FAIL: %s: exit %s, wanted %s\n' "$what" "$got" "$want"
        printf '%s\n' "$TEST_OUTPUT" | sed 's/^/    /'
    fi
}

test_true() {
    local what="$1"
    shift
    if "$@"; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf 'FAIL: %s\n' "$what"
        printf '%s\n' "$TEST_OUTPUT" | sed 's/^/    /'
    fi
}

output_contains() { grep -Fq -- "$1" <<< "$TEST_OUTPUT"; }

# <folder> <name> <status> <no_image> <perturbed>
add_manifest_line() {
    if [ ! -f "$1/manifest.tsv" ]; then
        printf 'name\tstatus\tno_image\tperturbed\n' > "$1/manifest.tsv"
    fi
    printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" >> "$1/manifest.tsv"
}

# A fresh pair of sets, each with a.png and b.png, the same.
fresh_sets() {
    local folder="$1"
    mkdir "$folder" "$folder/ref" "$folder/new" || exit 2
    make_png "$folder/ref/a.png" 6 4 10,20,30,255
    make_png "$folder/ref/b.png" 6 4 200,100,50,255
    make_png "$folder/new/a.png" 6 4 10,20,30,255
    make_png "$folder/new/b.png" 6 4 200,100,50,255
    touch "$folder/ref/STABLE"
}

# fresh_sets, with a.png's pixel (2,1) in an art rect in both sets, and b with no art.
masked_sets() {
    fresh_sets "$1"
    printf '2\t1\t1\t1\n' > "$1/ref/a.art.tsv"; printf '2\t1\t1\t1\n' > "$1/new/a.art.tsv"
    printf '# none\n' > "$1/ref/b.art.tsv"; printf '# none\n' > "$1/new/b.art.tsv"
}

# <folder> <a's no_image> <a's loading> <a's art> [<a's art_bucket> <a's art_px>], and b with no art.
# With no last two the manifest has no such columns, as in a set from before S26.
add_art_counts() {
    if [ $# -gt 4 ]; then
        printf 'name\tstatus\tno_image\tloading\tart\tart_bucket\tart_px\n' > "$1/manifest.tsv"
        printf 'a\tok\t%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" "$6" >> "$1/manifest.tsv"
        printf 'b\tok\t0\t0\t0\t%s\t0\n' "$5" >> "$1/manifest.tsv"
    else
        printf 'name\tstatus\tno_image\tloading\tart\n' > "$1/manifest.tsv"
        printf 'a\tok\t%s\t%s\t%s\n' "$2" "$3" "$4" >> "$1/manifest.tsv"
        printf 'b\tok\t0\t0\t0\n' >> "$1/manifest.tsv"
    fi
}

self_test() {
    local parent="${1:-${TMPDIR:-/tmp}}" tree t=0
    "$PIXEL_DIFF" --self-test || { printf 'FAIL: PixelDiff --self-test\n'; return 2; }
    mkdir -p "$parent" || return 2
    tree="$(mktemp -d "$parent/compare-selftest.XXXXXX")" || return 2

    next() { t=$((t + 1)); DIR="$tree/$t"; }

    next; fresh_sets "$DIR"
    expect_exit "identical sets" 0 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says same" output_contains "COMPARE: same 2, differs 0"
    test_true "no diff image" test ! -e "$DIR/diff/a.diff.png"
    test_true "a table" grep -q "^a	same	0	24	" "$DIR/diff/summary.tsv"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 10,20,30,255 2,1,99,20,30,255
    expect_exit "one pixel" 1 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says differs" output_contains "COMPARE: same 1, differs 1"
    test_true "a diff image" test -s "$DIR/diff/a.diff.png"
    test_true "bounding box" grep -q "^a	differs	1	24	4.1667	2,1,1,1	89$" "$DIR/diff/summary.tsv"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 10,20,30,255 2,1,11,20,30,255
    expect_exit "tolerance lets a small one pass" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --tolerance 1

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 7 4 10,20,30,255
    expect_exit "a size mismatch is an error" 2 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says why" output_contains "different dimensions"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/b.png"
    expect_exit "missing is a failure" 2 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says missing" output_contains "missing 1"
    expect_exit "unless a subset" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset

    next; fresh_sets "$DIR"; make_png "$DIR/new/c.png" 6 4 1,1,1,255
    expect_exit "extra is a failure" 2 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says extra" output_contains "extra 1"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 1 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "art missing in one set: retry, not a diff" 4 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says retry" output_contains "retry 1"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255
    add_manifest_line "$DIR/ref" a ok 1 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 1 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "the same art missing in both: a real diff" 1 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 0 2; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "perturbed: retry" 4 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; fresh_sets "$DIR"
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a blank 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a shot the capture didn't trust: retry, whatever its pixels" 4 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255
    add_manifest_line "$DIR/ref" a art_timeout 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "an untrusted reference with different pixels: retry, not a diff" 4 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says whose status" output_contains "status of the reference shot: art_timeout"
    test_true "no diff image" test ! -e "$DIR/diff/a.diff.png"

    next; fresh_sets "$DIR"
    add_manifest_line "$DIR/ref" a blank 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "an untrusted reference with the same pixels: retry, not a match" 4 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/ref/a.png"
    add_manifest_line "$DIR/ref" a layout_timeout 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a reference capture that failed with no image: retry, not extra" 4 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says retry" output_contains "extra 0"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/a.png"
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a no_saved_anchor 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a subset's failed capture with no image: retry, not skipped" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset
    test_true "says why" output_contains "status of the new shot: no_saved_anchor"
    expect_exit "and the same in a full run" 4 "$DIR/ref" "$DIR/new" "$DIR/diff2"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/a.png"
    add_manifest_line "$DIR/new" a ok 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a subset's ok shot whose image is gone: missing" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset
    test_true "says missing" output_contains "missing 1"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/a.png"
    add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a shot a subset didn't ask for: no line, no image, no verdict" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset
    test_true "says same" output_contains "COMPARE: same 1, differs 0, retry 0"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/ref/a.png" "$DIR/new/a.png"
    add_manifest_line "$DIR/ref" a layout_timeout 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a layout_timeout 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "failed in both, with no image in either: retry" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/a.png"; printf 'a\n' > "$DIR/ref/unstable.txt"
    add_manifest_line "$DIR/new" a layout_timeout 0 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a failed capture of a shot the gate threw out is skipped" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/a.png" "$DIR/new/b.png"
    expect_exit "a subset with nothing to compare is an error" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --subset
    test_true "says so" output_contains "nothing to compare"

    # --only (Y10): a styles set from Y10 on, Rows and Grid, against one from before, Rows alone, by the reference's names.
    next; fresh_sets "$DIR"; make_png "$DIR/new/c.png" 6 4 1,1,1,255
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 0 0; add_manifest_line "$DIR/new" b ok 0 0; add_manifest_line "$DIR/new" c ok 0 0
    expect_exit "a new set with a shot more: extra" 2 "$DIR/ref" "$DIR/new" "$DIR/diff"
    expect_exit "--only the reference's shots: the rest aren't extra" 0 "$DIR/ref" "$DIR/new" "$DIR/diff2" --only a,b
    test_true "says same 2, extra 0" output_contains "COMPARE: same 2, differs 0, retry 0, skipped 0, missing 0, extra 0"
    test_true "no line for the shot it left out" test "$(grep -c '^c	' "$DIR/diff2/summary.tsv")" = 0
    expect_exit "one named twice is compared once" 0 "$DIR/ref" "$DIR/new" "$DIR/diff3" --only b,a,b
    test_true "says same 2" output_contains "COMPARE: same 2,"
    expect_exit "with --subset too" 0 "$DIR/ref" "$DIR/new" "$DIR/diff4" --only a --subset
    test_true "says same 1" output_contains "COMPARE: same 1, differs 0"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 10,20,30,255 2,1,99,20,30,255; make_png "$DIR/new/c.png" 6 4 1,1,1,255
    expect_exit "--only: one of its shots differs" 1 "$DIR/ref" "$DIR/new" "$DIR/diff" --only a,b
    test_true "says differs 1" output_contains "COMPARE: same 1, differs 1"
    expect_exit "--only: the other alone is the same" 0 "$DIR/ref" "$DIR/new" "$DIR/diff2" --only b

    next; fresh_sets "$DIR"; /bin/rm "$DIR/new/b.png"; make_png "$DIR/new/c.png" 6 4 1,1,1,255
    expect_exit "--only: one of its shots the new set hasn't is missing" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --only a,b
    test_true "says missing 1" output_contains "missing 1, extra 0"
    expect_exit "--only: one of its shots the reference hasn't is extra" 2 "$DIR/ref" "$DIR/new" "$DIR/diff2" --only a,c
    test_true "says extra 1" output_contains "missing 0, extra 1"
    expect_exit "--only: a shot neither set has is missing" 2 "$DIR/ref" "$DIR/new" "$DIR/diff3" --only a,nope
    test_true "says so" output_contains "in neither set"
    test_true "in the table" grep -q "^nope	missing	" "$DIR/diff3/summary.tsv"
    expect_exit "--only with no names" 2 "$DIR/ref" "$DIR/new" "$DIR/diff4" --only
    expect_exit "--only with a name that isn't one" 2 "$DIR/ref" "$DIR/new" "$DIR/diff4" --only "a,b c"
    test_true "says so" output_contains "--only: shot names, comma-separated"
    expect_exit "--only with an empty name" 2 "$DIR/ref" "$DIR/new" "$DIR/diff4" --only a,,b

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255; make_png "$DIR/new/b.png" 6 4 1,1,1,255
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_manifest_line "$DIR/new" a ok 1 0; add_manifest_line "$DIR/new" b ok 0 0
    expect_exit "a diff outranks a retry" 1 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255; /bin/rm "$DIR/new/b.png"
    expect_exit "an error outranks a diff" 2 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; fresh_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 1,1,1,255; printf 'a\n' > "$DIR/ref/unstable.txt"
    expect_exit "a shot the stability gate threw out is skipped" 0 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "says skipped" output_contains "skipped 1"

    next; masked_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 10,20,30,255 2,1,99,20,30,255
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 0 1
    expect_exit "masked: the pixel is art" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked
    test_true "says same" output_contains "COMPARE: same 2, differs 0, retry 0"
    expect_exit "not masked: it counts" 1 "$DIR/ref" "$DIR/new" "$DIR/diff2"

    next; masked_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 10,20,30,255 3,1,99,20,30,255
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 0 1
    expect_exit "masked: a pixel outside the art still counts" 1 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    # What the rect hides: the cover is gone, its placeholder is in its rect, and the rects match.
    next; masked_sets "$DIR"; make_png "$DIR/new/a.png" 6 4 10,20,30,255 2,1,99,20,30,255
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 1 0 0
    expect_exit "masked: a cover gone from the new set is a retry" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked
    test_true "says retry" output_contains "COMPARE: same 1, differs 0, retry 1"
    test_true "in the table" grep -q "^a	retry	" "$DIR/diff/summary.tsv"
    test_true "says no_image" output_contains "no_image: 0 in the reference, 1 in the new shot"
    test_true "says art" output_contains "art: 1 in the reference, 0 in the new shot"

    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 1 0 0; add_art_counts "$DIR/new" 0 0 1
    expect_exit "masked: a cover that's new in the new set is a retry too" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 0 0 2; add_art_counts "$DIR/new" 0 0 1
    expect_exit "masked: art alone differs" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 1 1
    expect_exit "masked: loading alone differs" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 1 0 0; add_art_counts "$DIR/new" 1 0 0
    expect_exit "masked: the same album with no art in both is the same" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; fresh_sets "$DIR"
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 1 0 0
    expect_exit "not masked: the same pixels are the same, whatever the counts" 0 "$DIR/ref" "$DIR/new" "$DIR/diff"

    next; masked_sets "$DIR"
    expect_exit "masked with no manifests is an error" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked
    test_true "says which" output_contains "--masked with no no_image count"

    next; masked_sets "$DIR"
    add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    add_art_counts "$DIR/new" 0 0 1
    expect_exit "masked with a count a set doesn't have is an error" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked
    test_true "says which" output_contains "--masked with no art count"

    # A reference from before S26 has no art_bucket or art_px, so this goes by the new set alone.
    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 0 1 128 256
    expect_exit "masked: a larger cover standing in is a retry" 4 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked
    test_true "says so" output_contains "art_px 256 is above art_bucket 128"

    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 0 1 128 128
    expect_exit "masked: a cover at its size is the same" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; masked_sets "$DIR"
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 0 1 128 96
    expect_exit "masked: a small source below its size is the same, by number" 0 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; fresh_sets "$DIR"
    printf '2\t1\t1\t1\n' > "$DIR/ref/a.art.tsv"; printf '3\t1\t1\t1\n' > "$DIR/new/a.art.tsv"
    printf '# none\n' > "$DIR/ref/b.art.tsv"; printf '# none\n' > "$DIR/new/b.art.tsv"
    add_art_counts "$DIR/ref" 0 0 1; add_art_counts "$DIR/new" 0 0 1
    expect_exit "masked: art that moved differs, however alike the pixels" 1 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked
    test_true "says so" output_contains "the art rects moved"

    next; fresh_sets "$DIR"
    expect_exit "masked with no rects is an error" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --masked

    next; fresh_sets "$DIR"
    expect_exit "no such set" 2 "$DIR/nope" "$DIR/new" "$DIR/diff"
    expect_exit "an unknown option" 2 "$DIR/ref" "$DIR/new" "$DIR/diff" --nope
    expect_exit "too few arguments" 2 "$DIR/ref"

    next; fresh_sets "$DIR"; /bin/rm "$DIR/ref/STABLE"; add_manifest_line "$DIR/ref" a ok 0 0; add_manifest_line "$DIR/ref" b ok 0 0
    expect_exit "with no STABLE marker it still compares" 0 "$DIR/ref" "$DIR/new" "$DIR/diff"
    test_true "and says so" output_contains "no STABLE marker"

    printf 'compare_shots self-test: %d passed, %d failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
    if [ "$TESTS_FAILED" != 0 ]; then
        printf 'Test tree kept: %s\n' "$tree"
        return 2
    fi
    /bin/rm -rf "$tree"
    return 0
}

# ------------------------------------------------------------------------------------ main

case "${1:-}" in
    "") usage "$EXIT_ERROR" ;;
    --help|-h|help) usage 0 ;;
    --self-test)
        shift
        build_pixel_diff
        self_test "$@"
        exit $?
        ;;
esac
compare_sets "$@"
