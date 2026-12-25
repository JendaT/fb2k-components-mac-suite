#!/bin/bash
#
# check_sdk_free.sh - The view, and what it draws and drops with, compile with no foobar2000 SDK, and so do the column
# header bar, the band (W7), the column fitter, the Display Style menu, the track menu's own items (W16), the welcome
# sheet (Z5), the Preferences page's card helpers (P9-3), its pages in cards (P9-4), the header menu's sort items (P9-7),
# the status pill and its popover (p9s-design S4), Try JL Shell's drawing (P16), Try JL Shell's install confirmation
# (P17), the File Info element's view (display-profiles design B.5) and the controllers' headers;
# and the shared play router core, shared/JLPlayRouterCore.h (W11), the welcome sheet's rules,
# core/simplaylist/WelcomeSheetPolicy.h (Z3), the status pill's rules, core/simplaylist/StatusLineModel.h (p9s-design S3), the
# search sources' contract checker, shared/jl_source_contract.h (search design U1-1), the playlist kinds contract,
# shared/jl_playlist_kinds.h (display-profiles design A1), and search's pure parts,
# core/simplaylist/LocalQuery.h, TextIndex.h, SearchSession.h and SearchElementPolicy.h (U1-2), Local's corpus rule,
# core/simplaylist/CorpusDedup.h (U3-1), Local's album and artist groups, core/simplaylist/LocalGroups.h (U3-1),
# Local's split into Library and Elsewhere, core/simplaylist/LocalScope.h (U3-1 P6),
# the result rows' verbs, core/simplaylist/SearchRowVerbs.h (U3-1 P4), whether the Browser holds a Show, core/simplaylist/ShowHold.h (S43),
# the tag links' rules, core/simplaylist/BrowserLinks.h, and a navigation's steps, core/simplaylist/SearchNavigation.h (S43, K6),
# the search field's walk through the sources, core/simplaylist/SourceWalk.h (S49),
# in-place tag editing's rules, core/simplaylist/TagEditRules.h (S47),
# how a date, a genre and a BPM are read, core/simplaylist/TagValues.h, and Local's table of them, core/simplaylist/TrackFacets.h (S48),
# where a Rows row's columns go, core/simplaylist/RowsBand.h (S44, K3),
# and the File Info model, core/simplaylist/FileInfoModel.cpp (B.4), compile
# as plain C++: no SDK, no Foundation, no Objective-C; and the shared drag contract, shared/jl_pasteboard.h (W9), compiles with Foundation
# and AppKit alone.
#
# Each file below is compiled -fsyntax-only with no -I but the shared core's and no prefix header, so an include that reaches
# src/fb2k_sdk.h or the SDK fails it. Twice per file: plain, and with -DSIMPLAYLIST_PROBE=1, because the probe
# build's #if blocks include more.
#
# Negative control first, in both variants: a scratch file in build/tests that includes src/fb2k_sdk.h has to fail
# with the same flags. If it compiles, the SDK is reachable without -I (through CPATH, say), the files' passes
# would prove nothing, and the check fails.
#
# The router core, the welcome policy, the status model, the source contract, the kinds contract and search's pure
# parts are compiled through one-line files, CXX_FILES below, as C++ (-x c++) rather than Objective-C++, so an include
# of Foundation fails them too; a second control, a C++ file that includes Foundation, has to fail with those flags, in
# both variants.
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
# core/simplaylist/GridLayout.h), and IconGlyphs.h, the jl_icon glyph table (p9s-design S2); SimPlaylistView+Rows.mm, the Rows style's category, covers SimPlaylistView+ListParts.h and
# SimPlaylistViewDrawing.h, and with SimPlaylistView.mm SimPlaylistRowPainter.h; SimPlaylistView+Grid.mm is the Grid style's category, SimPlaylistView+Links.mm the Artist and
# Album links' (K6), and SimPlaylistView+Edit.mm in-place tag editing's (S47), with SimPlaylistTagEdit.h.
# SimPlaylistStyleMenu.mm covers
# SimPlaylistStyleMenu.h and core/simplaylist/DisplayStyleOptions.h. SimPlaylistRoleBand.mm, the band (W7), covers its header, and
# SimPlaylistTrackMenu.mm, the track menu's own items (W16), its header and Core/PlaylistCommands.h.
# SimPlaylistWelcomeSheet.mm, the welcome sheet (Z5), covers its header and, as Objective-C++, core/simplaylist/WelcomeSheetPolicy.h.
# SimPlaylistPrefsCards.mm, the Preferences page's card helpers (p9-design P9-3), covers its header, and
# SimPlaylistPrefsPage.mm, the pages laid out in cards (P9-4), its header and core/simplaylist/PrefsText.h, PrefsRules.h and, through
# BrowsingPrefs.h, the button title it takes from there, and Core/ShellTrialCard.h with ShellTrial.h and ShellTrialFiles.h,
# the Try JL Shell card's rows (P9-10). SimPlaylistColumnsPage.mm, the Columns and Custom Columns pages (K3), covers its
# header and core/simplaylist/ColumnsPage.h. SimPlaylistShellPreview.mm, the card's drawing of JL Shell's layout (P16), covers
# its header and core/simplaylist/ShellPreviewLayout.h. SimPlaylistShellSetConfirmView.mm, the install confirmation's table (P17),
# covers its header and Core/ShellDependencyRules.h with the shared jl_dependency core it includes.
# SimPlaylistHeaderSortMenu.mm, the header menu's sort items
# (p9-design P9-7), covers its header and core/simplaylist/ColumnSort.h; SimPlaylistHeaderBar.mm draws the sort chevron with them.
# SimPlaylistStatusPill.mm and SimPlaylistStatusPopover.mm, the status pill and its popover (p9s-design S4), cover their
# headers and, as Objective-C++, core/simplaylist/StatusLineModel.h. The
# controller's .mm files are the SDK side, so its headers are checked alone, through CONTROLLER_HEADER,
# CONTROLLER_PRIVATE_HEADER (what the probe category reads, core/simplaylist/RoleBandText.h and core/simplaylist/ColumnSort.h through it),
# CONTROLLER_STYLES_HEADER (the display style glue's category), CONTROLLER_BINDING_HEADER (the binding glue's, W7),
# CONTROLLER_HEADERSORT_HEADER (the header sort's, P9-7) and CONTROLLER_STATUS_HEADER (the status line's, p9s-design S5,
# with the pill's header and core/simplaylist/StatusLineModel.h): one line each, written below as the control is.
# shared/jl_pasteboard.h (W9) is checked the same way, through PASTEBOARD_HEADER, alone: since W10 the view,
# SimPlaylistDropPayload.mm and SimPlaylistDragItem.mm include it too.
# The jl_search element's views (unified-search U2-1), JLSearchBar.mm and JLSearchStripView.mm, and its result sections
# (U3-1 P3), JLSearchResultsView.mm, are checked as the view is; its controller's .mm is the SDK side, so
# JLSearchController.h is checked alone, through SEARCH_CONTROLLER_HEADER.
# Find in the playlist (H4): the find bar, SimPlaylistFindBar.mm, as the view is; core/simplaylist/PlaylistFind.cpp, its matcher and
# model, as plain C++ (CONTROLLER_PRIVATE_HEADER covers its header, which the controller's ivars hold, as Objective-C++).
# The File Info element (display-profiles design B.4, B.5): its view, JLFileInfoView.mm, as the view is; its model,
# core/simplaylist/FileInfoModel.cpp, as plain C++; its controller's .mm is the SDK side, so JLFileInfoController.h is checked alone,
# through FILEINFO_CONTROLLER_HEADER.
CONTROLLER_HEADER=build/tests/check_sdk_free_controller_header.mm
CONTROLLER_PRIVATE_HEADER=build/tests/check_sdk_free_controller_private_header.mm
CONTROLLER_STYLES_HEADER=build/tests/check_sdk_free_controller_styles_header.mm
CONTROLLER_BINDING_HEADER=build/tests/check_sdk_free_controller_binding_header.mm
CONTROLLER_HEADERSORT_HEADER=build/tests/check_sdk_free_controller_headersort_header.mm
CONTROLLER_STATUS_HEADER=build/tests/check_sdk_free_controller_status_header.mm
ROUTER_CORE=build/tests/check_sdk_free_router_core.cpp
WELCOME_POLICY=build/tests/check_sdk_free_welcome_policy.cpp
STATUS_MODEL=build/tests/check_sdk_free_status_model.cpp
SOURCE_CONTRACT=build/tests/check_sdk_free_source_contract.cpp
PLAYLIST_KINDS=build/tests/check_sdk_free_playlist_kinds.cpp
LOCAL_QUERY=build/tests/check_sdk_free_local_query.cpp
TEXT_INDEX=build/tests/check_sdk_free_text_index.cpp
SEARCH_SESSION=build/tests/check_sdk_free_search_session.cpp
SEARCH_ELEMENT=build/tests/check_sdk_free_search_element.cpp
SOURCE_WALK=build/tests/check_sdk_free_source_walk.cpp
CORPUS_DEDUP=build/tests/check_sdk_free_corpus_dedup.cpp
LOCAL_GROUPS=build/tests/check_sdk_free_local_groups.cpp
LOCAL_SCOPE=build/tests/check_sdk_free_local_scope.cpp
ROW_VERBS=build/tests/check_sdk_free_row_verbs.cpp
SHOW_HOLD=build/tests/check_sdk_free_show_hold.cpp
BROWSER_LINKS=build/tests/check_sdk_free_browser_links.cpp
TAG_EDIT_RULES=build/tests/check_sdk_free_tag_edit_rules.cpp
TAG_VALUES=build/tests/check_sdk_free_tag_values.cpp
TRACK_FACETS=build/tests/check_sdk_free_track_facets.cpp
SEARCH_NAVIGATION=build/tests/check_sdk_free_search_navigation.cpp
ROWS_BAND=build/tests/check_sdk_free_rows_band.cpp
PASTEBOARD_HEADER=build/tests/check_sdk_free_pasteboard_header.mm
SEARCH_CONTROLLER_HEADER=build/tests/check_sdk_free_search_controller_header.mm
FILEINFO_CONTROLLER_HEADER=build/tests/check_sdk_free_fileinfo_controller_header.mm
FILES=(
    src/UI/SimPlaylistView.mm
    src/UI/SimPlaylistView+Rows.mm
    src/UI/SimPlaylistView+Grid.mm
    src/UI/SimPlaylistView+Links.mm
    src/UI/SimPlaylistView+Edit.mm
    src/UI/SimPlaylistDropPayload.mm
    src/UI/SimPlaylistDragItem.mm
    src/UI/AlbumArtPlaceholder.mm
    src/UI/SimPlaylistHeaderBar.mm
    src/UI/SimPlaylistRoleBand.mm
    src/UI/SimPlaylistStyleMenu.mm
    src/UI/SimPlaylistTrackMenu.mm
    src/UI/SimPlaylistWelcomeSheet.mm
    src/UI/SimPlaylistPrefsCards.mm
    src/UI/SimPlaylistPrefsPage.mm
    src/UI/SimPlaylistColumnsPage.mm
    src/UI/SimPlaylistShellPreview.mm
    src/UI/SimPlaylistShellSetConfirmView.mm
    src/UI/SimPlaylistHeaderSortMenu.mm
    src/UI/SimPlaylistStatusPill.mm
    src/UI/SimPlaylistStatusPopover.mm
    src/Core/ColumnFitter.mm
    src/Core/PlaylistCommands.mm
    "$CONTROLLER_HEADER"
    "$CONTROLLER_PRIVATE_HEADER"
    "$CONTROLLER_STYLES_HEADER"
    "$CONTROLLER_BINDING_HEADER"
    "$CONTROLLER_HEADERSORT_HEADER"
    "$CONTROLLER_STATUS_HEADER"
    "$PASTEBOARD_HEADER"
    src/UI/JLSearchBar.mm
    src/UI/JLSearchStripView.mm
    src/UI/JLSearchResultsView.mm
    "$SEARCH_CONTROLLER_HEADER"
    src/UI/SimPlaylistFindBar.mm
    src/UI/JLFileInfoView.mm
    "$FILEINFO_CONTROLLER_HEADER"
)

# JL_OBJC_PREFIX as shared/core_sources.rb sets it for the build.
FLAGS=(-x objective-c++ -std=gnu++20 -mmacosx-version-min=12.0 -fobjc-arc -fsyntax-only -Wall -DJL_OBJC_PREFIX=foo_jl_simplaylist -I ../../core -I ../../shared/mac)

# Plain C++, project-relative, the same way.
CXX_FILES=(
    "$ROUTER_CORE"
    "$WELCOME_POLICY"
    "$STATUS_MODEL"
    "$SOURCE_CONTRACT"
    "$PLAYLIST_KINDS"
    "$LOCAL_QUERY"
    "$TEXT_INDEX"
    "$SEARCH_SESSION"
    "$SEARCH_ELEMENT"
    "$SOURCE_WALK"
    "$CORPUS_DEDUP"
    "$LOCAL_GROUPS"
    "$LOCAL_SCOPE"
    "$ROW_VERBS"
    "$SHOW_HOLD"
    "$BROWSER_LINKS"
    "$TAG_EDIT_RULES"
    "$TAG_VALUES"
    "$TRACK_FACETS"
    "$SEARCH_NAVIGATION"
    "$ROWS_BAND"
    ../../core/simplaylist/PlaylistFind.cpp
    ../../core/simplaylist/FileInfoModel.cpp
)
CXX_FLAGS=(-x c++ -std=gnu++20 -mmacosx-version-min=12.0 -fsyntax-only -Wall -I ../../core -I ../../shared/mac)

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
printf '#import "../../src/UI/JLSearchController.h"\n' > "$PROJECT_DIR/$SEARCH_CONTROLLER_HEADER"
printf '#import "../../src/UI/JLFileInfoController.h"\n' > "$PROJECT_DIR/$FILEINFO_CONTROLLER_HEADER"
printf '#import "../../src/UI/SimPlaylistController+HeaderSort.h"\n' > "$PROJECT_DIR/$CONTROLLER_HEADERSORT_HEADER"
printf '#import "../../src/UI/SimPlaylistController+Status.h"\n' > "$PROJECT_DIR/$CONTROLLER_STATUS_HEADER"
printf '#include "../../../../shared/JLPlayRouterCore.h"\n' > "$PROJECT_DIR/$ROUTER_CORE"
printf '#include "simplaylist/WelcomeSheetPolicy.h"\n' > "$PROJECT_DIR/$WELCOME_POLICY"
printf '#include "simplaylist/StatusLineModel.h"\n' > "$PROJECT_DIR/$STATUS_MODEL"
printf '#include "../../../../shared/jl_source_contract.h"\n' > "$PROJECT_DIR/$SOURCE_CONTRACT"
printf '#include "../../../../shared/jl_playlist_kinds.h"\n' > "$PROJECT_DIR/$PLAYLIST_KINDS"
printf '#include "simplaylist/LocalQuery.h"\n' > "$PROJECT_DIR/$LOCAL_QUERY"
printf '#include "simplaylist/TextIndex.h"\n' > "$PROJECT_DIR/$TEXT_INDEX"
printf '#include "simplaylist/SearchSession.h"\n' > "$PROJECT_DIR/$SEARCH_SESSION"
printf '#include "simplaylist/SearchElementPolicy.h"\n' > "$PROJECT_DIR/$SEARCH_ELEMENT"
printf '#include "simplaylist/SourceWalk.h"\n' > "$PROJECT_DIR/$SOURCE_WALK"
printf '#include "simplaylist/CorpusDedup.h"\n' > "$PROJECT_DIR/$CORPUS_DEDUP"
printf '#include "simplaylist/LocalGroups.h"\n' > "$PROJECT_DIR/$LOCAL_GROUPS"
printf '#include "simplaylist/LocalScope.h"\n' > "$PROJECT_DIR/$LOCAL_SCOPE"
printf '#include "simplaylist/SearchRowVerbs.h"\n' > "$PROJECT_DIR/$ROW_VERBS"
printf '#include "simplaylist/ShowHold.h"\n' > "$PROJECT_DIR/$SHOW_HOLD"
printf '#include "simplaylist/BrowserLinks.h"\n' > "$PROJECT_DIR/$BROWSER_LINKS"
printf '#include "simplaylist/TagEditRules.h"\n' > "$PROJECT_DIR/$TAG_EDIT_RULES"
printf '#include "simplaylist/TagValues.h"\n' > "$PROJECT_DIR/$TAG_VALUES"
printf '#include "simplaylist/TrackFacets.h"\n' > "$PROJECT_DIR/$TRACK_FACETS"
printf '#include "simplaylist/SearchNavigation.h"\n' > "$PROJECT_DIR/$SEARCH_NAVIGATION"
printf '#include "simplaylist/RowsBand.h"\n' > "$PROJECT_DIR/$ROWS_BAND"
printf '#include "../../../../shared/jl_pasteboard.h"\n' > "$PROJECT_DIR/$PASTEBOARD_HEADER"
FOUNDATION_CONTROL="$TEST_BUILD_DIR/check_sdk_free_foundation_control.cpp"
printf '#include <Foundation/Foundation.h>\n' > "$FOUNDATION_CONTROL"

failures=0
compiles=0

# The flags for variant $1, one per line: Objective-C++ by default, C++ with a second argument "cxx".
variant_flags() {
    if [ "${2:-}" = "cxx" ]; then
        printf '%s\n' "${CXX_FLAGS[@]}"
    else
        printf '%s\n' "${FLAGS[@]}"
    fi
    if [ -n "${VARIANT_DEFINES[$1]}" ]; then
        printf '%s\n' "${VARIANT_DEFINES[$1]}"
    fi
}

# Compiles $1, project-relative, with the flags that follow, and counts it.
compile_file() {
    local file="$1" name="$2"
    shift 2
    compiles=$((compiles + 1))
    if [ ! -f "$PROJECT_DIR/$file" ]; then
        echo "    FAIL $file ($name): no such file"
        failures=$((failures + 1))
        return
    fi
    # From the project directory, so diagnostics name the file as listed. Warnings show; only errors fail.
    local output
    if output="$(cd "$PROJECT_DIR" && clang++ "$@" "$file" 2>&1)"; then
        echo "    ok   $file ($name)"
    else
        echo "    FAIL $file ($name)"
        failures=$((failures + 1))
    fi
    if [ -n "$output" ]; then
        printf '%s\n' "$output"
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
        compile_file "$file" "$name" "${flags[@]}"
    done

    cxx_flags=()
    while IFS= read -r flag; do cxx_flags+=("$flag"); done < <(variant_flags "$v" cxx)
    if output="$(cd "$PROJECT_DIR" && clang++ "${cxx_flags[@]}" "$CONTROL" 2>&1)"; then
        echo "    FAIL negative control ($name, C++): a file including src/fb2k_sdk.h compiled, so the SDK is reachable"
        failures=$((failures + 1))
    else
        echo "    ok   negative control ($name, C++): the SDK refused"
    fi
    if output="$(cd "$PROJECT_DIR" && clang++ "${cxx_flags[@]}" "$FOUNDATION_CONTROL" 2>&1)"; then
        echo "    FAIL negative control ($name, C++): a file including Foundation compiled as C++"
        failures=$((failures + 1))
    else
        echo "    ok   negative control ($name, C++): Foundation refused"
    fi
    for file in "${CXX_FILES[@]}"; do
        compile_file "$file" "$name, C++" "${cxx_flags[@]}"
    done
done

if [ "$failures" -gt 0 ]; then
    echo "==> check_sdk_free: $failures failed"
    exit 1
fi
echo "==> check_sdk_free: controls refused in both variants, $compiles compiles with no SDK"
