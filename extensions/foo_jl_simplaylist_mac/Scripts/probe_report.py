#!/usr/bin/env python3
"""probe_report.py - The open-path timing table, from what the probe wrote.

Usage:
    probe_report.py <out folder> --label <label> [--output <file>] [--compare <label>]
    probe_report.py --inflight-verdict <a launch's folder>
    probe_report.py --estimated-verdict <a launch's folder>
    probe_report.py --knob-verdict <a launch's folder>
    probe_report.py --listops-summary <a launch's folder>
    probe_report.py --panels-summary <a launch's folder>
    probe_report.py --styles-verdict <a launch's folder>
    probe_report.py --menu-preview-verdict <a launch's folder>
    probe_report.py --census-verdict <a launch's folder> [--host-deltas <file>] [--spl-allow <file>]
    probe_report.py --router-verdict <a launch's folder>
    probe_report.py --roles-verdict <part 1's folder> <part 2's folder> <launch 3's folder>
    probe_report.py --role-panels-verdict <a launch's folder>
    probe_report.py --styles-pinned-verdict <a launch's folder>
    probe_report.py --browser-verdict <a launch's folder>
    probe_report.py --group-pattern-verdict <launch 1's folder> <launch 2's folder>
    probe_report.py --sort-verdict <a launch's folder>
    probe_report.py --sort-bound-verdict <a launch's folder>
    probe_report.py --sort-quit-verdict <launch 1's folder> <launch 2's folder>
    probe_report.py --sort-ab <a launch's folder> <a launch's folder>...
    probe_report.py --shell-trial-verdict <launch 1's folder> <launch 2's folder> [<launch 3's folder>]
    probe_report.py --shell-trial-r2 <launch 1's folder> <launch 2's folder> [<launch 3's folder>]
    probe_report.py --decorated-verdict <a launch's folder>
    probe_report.py --fields-verdict <a launch's folder>
    probe_report.py --search-report <a launch's folder>... [--search-offmain <the off-main launch's folder>]
    probe_report.py --search-host-verdict <a launch's folder>
    probe_report.py --search-host-report <a launch's folder>
    probe_report.py --search-flow-verdict <a launch's folder>
    probe_report.py --search-flow-report <a launch's folder>
    probe_report.py --search-flow-recur <run 1's launch folder> <run 2's launch folder>
    probe_report.py --search-stream-verdict <a launch's folder>
    probe_report.py --search-stream-report <a launch's folder>
    probe_report.py --notify-check <a launch's folder>
    probe_report.py --kinds-verdict <the main launch's folder> <the search launch's folder>
    probe_report.py --fileinfo-verdict <a launch's folder>
    probe_report.py --tag-edit-verdict <a launch's folder>
    probe_report.py --tag-links-verdict <a launch's folder>
    probe_report.py --notes-verdict <launch 1's folder> <launch 2's folder>

Reads the launches out/<label>.<row>.r<n>.<phase>.a<attempt>/ that have a measure.done, the
latest attempt of each, and writes <out folder>/<label>.report.md: one table per fixture and
anchor. Cold columns count from loadView (D10), with rows from p_starttime beside them; switch
columns count from switch_req. Every trial counts in its medians, whatever its flags say, and
the flags are listed so a number can be thrown out by a person. The exception is a cold trial
whose first rebuild was on another playlist, which says nothing about its target, and a launch
sampled from loadView on, which is perturbed on purpose.

A cold trial stops at the host's own switch away (D46): nothing from after it counts, and what
that leaves it without shows as n/a.

With --inflight-verdict it prints what one in-flight launch shows instead, for the driver to decide
on another try. --estimated-verdict is the same for the estimated trial's checks.

The list-operations trial (BT3) records state, not time. --compare holds the label's record against
another label's, field for field, adds what differs to the report and prints it, and exits 2 if
anything does: 0 when every field of every step is the same. --listops-summary prints one launch's
steps and checks in a line, for the driver. From W10 each drag start's entity list, read back in process, is a
"# drag_entities" line of its own, which --compare doesn't hold, and a check says n is the tracks dragged.

The panels trial (measure_open_path.sh --panels) records each panel at each of its steps, as a table with
no verdict: what the numbers have to be is the phase's to say. --panels-summary prints one launch's in a
line, for the driver. Its menu_preview (Y14), the live style preview in a real menu after the four steps, has checks:
--menu-preview-verdict prints one launch's, pass or fail and which.

The styles trial (measure_open_path.sh --styles) records each settings step's classes, its opens and detection jobs,
the tracks read, detection's events and its times, and checks them and the switch that opened the list against phase 6's
exit: --styles-verdict prints one launch's verdict, pass or fail and which, for the driver. From Y10 its width steps are
held to Grid's column count changing with the anchor's tile row in place and nothing applied, and its Grid steps' art
(wanted bytes against D175's 48 MiB, covers in view after the switch) is listed. From Y11 its open steps are held to a Grid
group opening beside the anchor with the anchor in place and nothing applied, and to that group still being open, at the
same anchor track, when a later step comes back to Grid from another style. From Y14 its preview steps are held to the
live preview coming back as it was with nothing written, or for a commit to its two keys written once and nothing more
applied.

A "# pin_error", the probe refusing part of the plan's pin_settings (D183), is flagged in whatever launch has it.
A label whose plans pin the display style (measure_open_path.sh --style, Y7) names it in its header, and a label that
mixes styles, or a launch whose probe noted no pin where its plan asked for one, is flagged.

The profile census (W1, probe_sandbox.sh census, and the probe's "# census_pl" and "# census_cfg" at the plan's end) is held
launch by launch: after against before, and the locks and the store's jl.browsing keys at the plan's end against the census
before, apart from the host deltas a control run showed, which census_host_deltas.txt lists (--host-deltas for another file).
The playlist active at launch (W2d) is a class of its own for its markers and playlist file; with it unknown a launch can't be
untouched. A launch is untouched, changed or incomplete, and the report's "Profile census" says which and what; anything but
untouched is flagged. --census-verdict prints one launch's, for the driver. A label with no census, as every label from
before W1, has no such section. From W12 a launch whose probe pinned jl.browsing.enabled to 0 (D230, every run but the router
trial's) is changed if the play router installed a lock or wrote a playlist property in it (router_lock, router_prop: K11),
whatever the files say; each playlist's census line says whether it carries the router's role and origin properties.
From Z1 (census version 4) the census also holds SimPlaylist's own config keys, each fixed name by its value's hash and the
per-playlist families by counts and hashes only, and the jl.browsing keys by name: a delta there is spl:<name>,
spl:<family> or jl:<suffix>. SimPlaylist's own writes a control run showed are in census_spl_allow.txt (--spl-allow for
another file), which may name only spl: codes; no file may allow a jl: one. The table adds SimPlaylist's key count before,
at the plan's end (the probe's "# census_cfg" spl_keys) and after.

The router trial (W12, measure_open_path.sh --router) checks the play router's steps with no playback: --router-verdict prints
one launch's, pass or fail and which, for the driver; the report's "Router" section holds its steps. From W13 its Finder step
is gated (the Finder-open policy keeps off the role playlists); on W12's archive it fails, the negative control. From W15 a
second launch runs with role-trio.txt (trial_begin's panels=1; role-pair.txt before S21) and its own steps: Return and Space
in the Browser panel play through SimPlaylist's own fork into Now Playing, Cmd+Z goes back in each panel, and Q queues by
handle, with the queue column's map naming the rows (queue_map). From W16 a key_show step sends Option+Return through a panel
showing the fixture; its record also holds the count of main-menu items bound to Option+Return ("# menu_keys"), which must be
0. Since S21 (U2-2) it runs in both launches: in the first, with no Browser panel in view (browser_panel=0), the track menu has
no Show in Browser and the key is taken and shows nothing; in the second, from role-trio.txt's plain panel (browser_panel=1),
Show in Browser fills the Browser with the selection, labelled, with one undo point and the Browser not made active. From
S43's K1 a key_delete step in both launches: Backspace in a plain playlist's panel still removes, with Cmd+Z; and browser_drop in
the second: no key removes a track from the Browser, and a drop between it and the plain panel copies either way. "# menu_keys"
then also names the host's menu items that could remove one, printed under the steps and not gated.

The roles trial (W13, measure_open_path.sh --roles) checks the role playlists across a restart, two launches on one run copy:
--roles-verdict prints the pair's, pass or fail and which, for the driver, with the census between them; the report's "Roles"
section holds its steps. From W14 part 2 runs with role-pair.txt, its scan holds the role panels to what it found, and a third
launch on a fresh copy with Browsing off holds them to "Browsing is off" and the census to untouched.

Role panels (W14, measure_open_path.sh --panels --layout role-pair.txt [--role-steps]): --role-panels-verdict prints one
launch's, pass or fail and which: with Browsing off both panels say so over an empty list at every step and the census reads
untouched; with the role steps, the mode pinned to 1, 0 and 1 again (K4), the panels make and show Browser and Now Playing
(two new GUIDs, one lock, ours, on the Browser), say "Browsing is off" again, and show the same two. The report's "Role
panels" section holds the checks.

A pinned style (W8, measure_open_path.sh --panels --layout styles-pinned.txt): jl_style=grid beside a plain panel, and a fifth
panels step, global_rows, that writes display_style 1 through the overlay. --styles-pinned-verdict prints one launch's, pass or
fail and which: the pinned panel shows Grid, its column header hidden, at every step; the plain one List with its header (the
run-wide pin, D183) until global_rows and Rows from it. The report's "Pinned style" section holds the checks.

The Browser's replace and the 200k Browser (W18, measure_open_path.sh --browser): the edits trial's browser variant makes its
Shows through the play router into the Browser, which a role:browser panel shows, each timed as X1's full replace (edit_b's
a 10-14), then a flick on the 200k Browser and the fork at 200k. --browser-verdict prints one launch's, pass or fail and
which: X1's rule on the two judged Shows, the 200k Show's longest block of the panel's work on main under 16 ms, the
flick's longest draw under 16.7 ms, and the Shows, the panel, the fork and the cleanup as they must be. The report's "Browser
replace and the 200k Browser" section holds the checks and p7-design section 6's targets over the label's launches, the
same-count Show's old groups, the cold-tags Show and the fork's time reported there and not gated.

The shell trial (P9-9, measure_open_path.sh --shell-trial): a run's two or three launches on one copy with JL Shell added,
one shell_trial action each. --shell-trial-verdict prints the run's, pass or fail and which: the files from the census (from
version 5 it holds the copy's UI-Layout.txt and the trial's simplaylist_shell/ files by hash, so a launch that changes them
reads changed, but in a shell_trial launch, where they are the trial's own files), the trial's line, its panels census and
the fault runs' table; skip_restore is the negative control, which must fail. --shell-trial-r2 prints what the same launches
say of R2 (the stop condition): held, rewritten (launch 1's switch is shown to have written the line and the layout launch 2
found isn't it), not measured with the reason, or not taken (a run whose launch 1 stops at its fault). The report's "Shell
trial" section holds the checks and notes (the window after the outside write, Mac.UI.layoutID, the shell's version).

The status line host (p9s-design S6, measure_open_path.sh --status): one launch whose status trial drives the probe's own
provider. --status-verdict prints its verdict, pass or fail and which, and exits 2 on a fail: one provider enumerated after the
first draw and asked nothing before it, the pill shown with nothing moved, the storm's reads, draws and list draws in their
bounds (C8), the hit tests (the wheel's reaching the list always, its scroll only with the display on: P9S-G), the popover,
the images or the panel rule's steps, the stop with the run loop running (C4), one unregister at exit, a clean quit; or with
no provider, nothing read, made or queued (D3, C7). A negative control (the plan's status_fault) must fail exactly its own
checks (STATUS_FAULT_FAILS): then it prints "control ok, failed as expected: " and them, and exits 0; any other set prints
"fail: control wrong: " and the difference, and exits 2. The report's "Status line" section holds the checks, and flags a
control only when its set is wrong.

Decorated rows (p9s-design S7 G1, S8 G2, C9; measure_open_path.sh --decorated): one launch with the probe's own decorator
registered, whose decorated trial sets List (the control), Rows and List with header style 3 through the config overlay and
reads each track row in view from a render. --decorated-verdict prints its verdict, pass or fail and which, and exits 2 on a
fail: the provider registered and its 16 pt gutter taken, the launch settled, every planned step in its style and header style
and settled, in each step every track row wholly in view with its icon place in view, an icon, and ink there, and no ink in a
place with no icon; in a step the plan marks "groups" (header style 3), the render's draw asking for exactly the detected
groups the rows in view and 32 rows each way meet, none outside them, and each group in view with its badge; a clean quit, no
guard stop. The report's "Decorated rows" section holds the checks.

Fields refresh (P9S-F; measure_open_path.sh --fields): one launch with the probe's own title-formatting field provider
registered, whose fields trial puts its field in the group header and refreshes K rows at a time as Intake refreshes its
fields (dispatch_refresh for the changed tracks alone, on main, at most once a second), a storm of rounds, then C10's switch
back to a list refreshed while another was on screen. --fields-verdict prints its verdict, correctness only, pass or fail and
which, and exits 2 on a fail: the provider registered, every planned round ran, every round's and the storm's headers showed
the new value within the cap, the switch back's too, nothing of SimPlaylist's main-thread work marked off main, a clean quit,
no guard stop. The numbers (main-thread time by piece, the lookup off main, what was read again and how many tracks, the
latency to the headers) are in the report's "Fields refresh" section and never judged.

Search (U1-0; measure_open_path.sh --search): the search census and what a keystroke costs, over an OS-cold and an app-cold
launch. --search-report prints the whole of it as markdown: the census and Shape U's snapshot on main, each corpus's build
(every custom index on main: Shape U's in one go and in slices of 4096 a run-loop turn), the first search on each, p50/p95/max
of parse and search by corpus and query length (an aborted keystroke infinite), narrowing against the full pass in each
typing order, the 100k figure as a linear fit over the custom indexes only (the 10k and 50k fixtures' and the union's,
stated as a fit), flag_sort, the bare word, quoting, the tag edit, the aborts, what the off-main launch came to
(--search-offmain: add_tracks off main, ok or the step it crashed in), and the exit's verdicts by the design's rules
(section 6). Shape U needs a main-safe build path. It exits 2 if a search launch didn't settle before its search trial or the
trial didn't end ok; the off-main launch's outcome is an answer, never a failure. A label's report only says how each search
launch ended.

configStore notify check (A0; probe_sandbox.sh launch <name> --trials notify_check): whether a configStore write made in the
process fires a notify that addNotify registered for its key, for a first set, a changed value, an empty-string set and a
delete, and on which thread. --notify-check prints the answers as markdown, a table of each write's callbacks within two
main-queue hops, inside the call and late, and what it means for A.6's change signal; it exits 2 if the check didn't finish
clean (no line, an error, a read back other than written, the key left or the notify kept). The answers are findings, not a
pass or a fail.

Kinds (A2a; measure_open_path.sh --kinds): the display style by the kind of the playlist shown (docs/design/
2026-12-18-display-profiles-and-file-info.md, A.9). --kinds-verdict holds the main launch to K1-K8 and the search
launch to K11, K9 and K10, from their "# kinds_step" and "# kinds_first_draw" lines, and exits 2 on a fail; a label's report
has the checks with their evidence under "Kinds". Every launch with no kinds trial whose "# kinds_idle" says no mark was read,
Browsing was never on and no search view resolved is flagged if it read a kind style key or an owner key (A.8).

File Info (B1; measure_open_path.sh --fileinfo): the jl_fileinfo panel beside a panel that follows the active playlist
(docs/design/2026-12-18-display-profiles-and-file-info.md, B.2-B.5). --fileinfo-verdict holds the launch's "# fileinfo_step"
lines to the track B.2 picks, the metadb's own counts, a selection left as set, one render per change and none for a
display hook's refresh, and exits 2 on a fail; a label's report has the checks with their evidence under "File Info".

Tag editing (S47; measure_open_path.sh --tag-edit): in-place tag edits on generated files. --tag-edit-verdict reads the
launch's "# tag_edit" lines, then the files themselves with its own FLAC and ID3v2 readers, and exits 2 on a fail; a label's
report has the checks and every case under "Tag editing".

Tag links (S48; measure_open_path.sh --tag-links): the year, genre and BPM links, typed genre: and bpm:, and what Local's table
costs. --tag-links-verdict reads the launch's "# tag_links_*" lines, then its files, and exits 2 on a fail; a label's report has
the checks and the numbers under "Tag links".

Notes (measure_open_path.sh --notes): note rows on the host's edits, undo, recycler, locks and quit, in two launches on one run
copy. --notes-verdict reads both and exits 2 on a fail; a label's report has every check under "Notes".

Every pass-or-fail verdict (estimated, knob, menu preview, bound, mixed, bound edits, styles, router, roles, role panels, pinned
style, browser) fails a launch with a
"# guard" line, whatever its own checks say: K2's guard_stops == 0, in every trial (D233). measure_open_path.sh fails any
launch with one before its verdict, and the report flags it.

The output holds labels and counts only, never a playlist name, a GUID or a path, so it can be
pasted into docs/DEVLOG.md. Tests/probe_report_check.py runs it on fixtures. Python 3.9: this is
what the Command Line Tools have.
"""

import argparse
import bisect
import hashlib
import json
import math
import os
import re
import statistics
import sys
from collections import Counter, defaultdict
from urllib.parse import unquote

# draw_r3's b. OpenPathTimers.h, DrawFlags.
DRAW_FULL_VISIBLE = 1
DRAW_WINDOW_VISIBLE = 2
DRAW_NOT_OCCLUDED = 4
DRAW_ESTIMATED_IN_VIEW = 8

# groups_complete's a. OpenPathTimers.h, CompletionPath.
COMPLETION_PATHS = {
    1: "sync merge",
    2: "async",
    3: "validate",
    4: "sync full",
    5: "ungrouped",
    6: "empty",
    7: "clean",
}

# cache_e's b, from S21: how the store's entry for the spec and count stood. GroupCacheStore::Freshness.
# 0, as in every label from before, is no entry, or no word.
CACHE_FRESHNESS = {
    1: "clean",
    2: "file",
    3: "marked",
    4: "metadb moved",
}

# An edits trial's steps, edit_b's a: OpenPathTimers.h, EditStep.
EDIT_STEPS = {
    1: "add at the end",
    2: "remove it",
    3: "add in the middle",
    4: "remove it",
    5: "tag update, no write",
    6: "replace the whole list",
    7: "put it back",
    8: "replace through playlist_update_content",
    9: "replace with as many tracks",
    10: "show, cold tags",
    11: "show the 10k over the 50k",
    12: "show as many tracks",
    13: "show the 50k over a 10k",
    14: "show the 200k",
}
# The full replace and its put back (X1), from W2 the bound edits' two other replaces (--edits --bound), and from W18 the
# Browser's Shows (--browser): each reads the whole list by design, so that's never flagged for them. The full replace is
# judged, and the two Shows that go between the fixtures, as X1's two directions.
EDIT_REPLACE, EDIT_PUT_BACK, EDIT_UPDATE_CONTENT, EDIT_SAME_COUNT = 6, 7, 8, 9
EDIT_SHOW_COLD, EDIT_SHOW_10K, EDIT_SHOW_SAME, EDIT_SHOW_50K, EDIT_SHOW_200K = 10, 11, 12, 13, 14
BROWSER_SHOWS = (EDIT_SHOW_COLD, EDIT_SHOW_10K, EDIT_SHOW_SAME, EDIT_SHOW_50K, EDIT_SHOW_200K)
FULL_REPLACE_STEPS = (EDIT_REPLACE, EDIT_PUT_BACK, EDIT_UPDATE_CONTENT, EDIT_SAME_COUNT) + BROWSER_SHOWS
REPLACES = (EDIT_REPLACE, EDIT_UPDATE_CONTENT, EDIT_SAME_COUNT)
JUDGED_REPLACES = (EDIT_REPLACE, EDIT_SHOW_10K, EDIT_SHOW_50K)
# D11: the visible region replaced and regrouped in under this, from the edit; the whole list follows with no movement.
REPLACE_TARGET_MS = 50

# The Finder-open policy's marks (BT1), in FinderOpenPolicy.cpp. finder_exit's a: OpenPathTimers.h, FinderExit; its b the mode.
FINDER_MARKS = ("finder_arm", "finder_detect", "finder_exit")
FINDER_EXITS = {
    1: "acted",
    2: "refused: the playlist changed",
    3: "refused: no undo point",
    4: "refused: locked",
    5: "refused: undo failed",
    6: "refused: no target playlist",
    7: "acted: cleared, with no undo point",
    8: "failed: it threw",
}
FINDER_LOCKED = 4
# Those that change a list: in a trial, under it.
FINDER_ACTED = (1, 7)
FINDER_MODES = {1: "append", 2: "send to a playlist"}
# From W13 (D217): a clear of the active role playlist, kept from the Finder-open detector with Browsing on. a: the role.
FINDER_ROLE_SKIP = "finder_role_skip"

# delta_plan's a: PlaylistDelta.h, RefreshPlan::Kind.
PLAN_KINDS = {0: "Redetect", 1: "Unchanged", 2: "ShiftWindow", 3: "Span"}

# delta's a: OpenPathTimers.h, DeltaPath.
DELTA_PATHS = {
    1: "opened again",
    2: "nothing to do",
    3: "window moved",
    4: "span on main",
    5: "span off main",
    6: "span after its lookup",
    7: "flat rows",
}

# The background builder's (N1): bld_skip's b, BuildSkip in BackgroundBuildPolicy.h.
BUILD_SKIPS = {
    1: "gone",
    2: "the active one",
    3: "held by the store",
    4: "a file there",
    5: "512 tracks or fewer",
    6: "over 100,000 tracks",
    7: "tries used up",
}
# bld_hop's a: BuildOutcome.
BUILD_OUTCOMES = {
    1: "queued",
    2: "cancelled",
    3: "opened meanwhile",
    4: "spec changed",
    5: "gone",
    6: "budget",
    7: "quit",
    8: "refused",
    9: "failed",
}
BUILD_QUEUED = 1
# bld_write's b: GroupCacheStore::BuiltWrite.
BUILT_WRITES = {1: "written", 2: "a file there by then", 3: "over the budget", 4: "too big", 5: "failed"}
BUILT_WRITTEN = 1
# bld_done's c: BuildStop.
BUILD_STOPS = {1: "every playlist looked at", 2: "the folder reached its budget", 3: "the disk refused a write", 4: "quit"}
BUILD_DONE = 1
# How much later a first paint with a build running may come than without one, in the median, before it's flagged.
BUILDER_SWITCH_TOLERANCE_MS = 2.0
# query_called's b for the builder's reads.
QUERY_BUILDER = 2
# delta_handles's a: PlaylistHost.h, PatchOutcome. 0 a whole copy.
HANDLES_PATCHED = 1
HANDLES_MISMATCH = 2
# anchor_drift's b: OpenPathTimers.h, CorrectionKind. Its a is in 1/100 px, this when the track had no row after (D21).
CORRECTION_KINDS = {1: "a window's", 2: "a validation's", 3: "a span's", 4: "an inline span's"}
ANCHOR_DRIFT_NO_ROW = -2147483648
# draw_r5's a for an anchor track with no item (INT32_MIN).
GRID_NO_ITEM = -2147483648
# What the design asks of a correction's drift on both fixtures, in px.
ANCHOR_DRIFT_EXIT = 0.0

# What a flush marks once it has the panels' changes in hand. b_edits from W4: the bound callback's item events, a
# playlist a bound panel shows while another is active (D207), which no h_* mark counts.
FLUSH_MARKS = ("h_metadb", "h_modified", "h_added", "h_removed", "h_reordered", "b_edits")
# What a probe build writes down where playback would start (K2, D230): the play router's start hook in every probe build,
# SdkPlaylistHost's default action and play/pause in an armed one.
RECORDERS = ("router_start", "default_action", "play_pause")
# The play router's marks that every mode-0 run gates at 0 (K11, W12): its lock's install or uninstall, a property written.
ROUTER_WRITE_MARKS = ("router_lock", "router_prop")

# The once-a-session sweep, 30 s after the first open: the anchor rows and layout files of gone playlists, then from Z8
# 1.6.x's group cache rows, in one config transaction, right after (v1_cache_sweep: a listed, b erased, c us).
SWEEPS = ("orphan_sweep", "v1_cache_sweep")

# Anything here in a trial's window marks it perturbed (design, Points).
PERTURBING = ("h_metadb", "h_modified", "h_added", "h_removed", "h_reordered", "b_edits") + SWEEPS

# What redraws the whole view, and in a return's window would pass for a return's draw. The sweeps aren't: they can
# move a timed row's numbers, and mark no view.
REDRAWS_WHOLE_VIEW = tuple(name for name in PERTURBING if name not in SWEEPS) + ("rebuild_b",)

# A cache span may return early, and then it ends where cache ends.
ENDS_AT_CACHE_E = ("cache_get", "cache_parse", "cache_valid", "cache_apply")

# Runs on several threads at once, so a begin pairs with an end on its own thread. Every other
# span runs one at a time, and may end on another thread than it began on. art_host from G1: the host's part of a load
# or a recheck, inside it on its thread.
PER_THREAD_SPANS = ("art_mgr", "art_mgr_over", "art_host")

# A frame callback's refit can set off another, so these pair by depth, and the outermost is the span.
NESTING_SPANS = ("frame_cb",)

# What the gap before the first draw adds (N3). They wrap the host's and AppKit's work, or in frame_cb's
# case ours, that was in Unaccounted in every label before them. They stay out of it, so that row still
# compares, and the table of the gap says what they found.
GAP_SPANS = ("frame_cb", "win_order", "win_layout", "win_display")

# What P9S-F adds for the fields trial: SimPlaylist's metadb callback, a flush of the callbacks' notes, and a job's answer
# landing on main. They wrap work other spans held in part (delta and the h_* marks inside a flush, cont_merge or val_main's
# commit inside a landing) and work no span held, so they stay out of the sums of every measured span on main, as the gap's
# do, and the rows from those sums still compare with labels from before them. The fields trial reads them itself.
FIELDS_SPANS = ("metadb_cb", "cb_flush", "job_land")
GAP_MARKS = ("rl", "win_note") + tuple(name + end for name in GAP_SPANS for end in ("_b", "_e"))

# rl's a, a CFRunLoopActivity, and its b: OpenPathTimers.h, RunLoopObserver.
RL_BEFORE_WAITING, RL_AFTER_WAITING, RL_EXIT = 32, 64, 128
RL_FIRST, RL_LAST = 0, 1

# win_note's a: OpenPathTimers.h, WindowNote.
WINDOW_OCCLUSION, WINDOW_SCREEN, WINDOW_BACKING = 1, 2, 3

# Every part of the gap, each instant in the first that covers it. See gap_parts.
GAP_ROWS = (
    ("Our loadView", "load_view"),
    ("Our draws", "draw"),
    ("Our frame callbacks", "frame_cb"),
    ("Our other spans", "ours"),
    ("Window display calls", "win_display"),
    ("Window layout calls", "win_layout"),
    ("Window order calls", "win_order"),
    ("Rest of the display pass", "display_pass"),
    ("Main thread asleep", "asleep"),
    ("No mark", "no_mark"),
)

SAMPLE_FILE = "sample-load-view.txt"

ANCHOR_TOLERANCE_PX = 1.0

# What a miss's first paint and positioned paint are held to, on a first visit (plan, "Measure miss path").
MISS_TARGET_MS = 100

# --matrix cold-hit (X2): a saved layout opened OS-cold and then app-cold, on a fresh clone of a copy whose first visit saved
# it, for N2's condition. Its rows, OS-cold against app-cold. The three to the first paint add up to it with Unaccounted.
COLD_HIT_MATRIX = "cold-hit"
COLD_HIT_ROWS = (
    ("First paint", "first_paint"),
    ("Positioned paint", "positioned_paint"),
    ("Grouped paint", "grouped_paint"),
    ("Launch to loadView (p_starttime)", "launch_to_load_view"),
    ("Unaccounted before first paint", "unaccounted"),
    ("Rebuild, to the first paint", "pre_rebuild"),
    ("Cache read", "cache_read"),
    ("Cache: file read", "cache_get"),
    ("Cache: parse", "cache_parse"),
    ("Cache: validate", "cache_valid"),
    ("Cache: apply", "cache_apply"),
    ("Sync detection", "sync_build"),
    ("Draws, to the first paint", "pre_draws"),
    ("Other spans, to the first paint", "pre_other"),
)

# What a trial says if its art never gets to the screen.
NEVER_ALL_ART = "never all art in view on screen"

# What art_store_e's a says, for a key in view when its b is 0.
STORE_MISS, STORE_IMAGE, STORE_NO_ART, STORE_CORRUPT = 0, 1, 2, 3
STORE_NAMES = ((STORE_IMAGE, "image"), (STORE_NO_ART, "no art"), (STORE_MISS, "miss"), (STORE_CORRUPT, "corrupt"))
# What art_recheck_e's and art_mgr_e's a say.
ANSWER_NOT_FOUND, ANSWER_IMAGE, ANSWER_FAILED, ANSWER_ABORTED = 0, 1, 2, 3

# What a cold trial would have, but for the host's switch or a first rebuild elsewhere: n/a.
CUT_OFF_METRICS = ("first_paint", "positioned_paint", "grouped_paint", "art_complete", "art_answered",
                   "detection_complete", "first_paint_launch", "grouped_paint_launch", "art_complete_launch",
                   "detection_complete_launch", "unaccounted", "durations")

COLUMNS = ("cold OS", "cold app", "first visit", "revisit")
COLD_COLUMNS = ("cold OS", "cold app")
TARGET_ORDER = ("10k", "50k", "p4", "p2", "cached")
ESTIMATED_CLICK_ORDER = ("band", "art_band", "art_padding", "art_track", "track", "control_band", "control_art")
ANCHOR_ORDER = ("none", "mid", "deep", "saved")

# (row title, metric). Milestones first, then where the time went.
TIME_ROWS = (
    ("First paint", "first_paint"),
    ("Positioned paint", "positioned_paint"),
    ("Grouped paint (target under 100)", "grouped_paint"),
    ("Visible art (target under 300)", "art_complete"),
    ("Last art answer", "art_answered"),
    ("Full detection", "detection_complete"),
    ("Host's switch away, from loadView", "host_switch_at"),
    ("Launch to loadView (p_starttime)", "launch_to_load_view"),
    ("First paint from p_starttime", "first_paint_launch"),
    ("Grouped paint from p_starttime", "grouped_paint_launch"),
    ("Visible art from p_starttime", "art_complete_launch"),
    ("Full detection from p_starttime", "detection_complete_launch"),
    ("Unaccounted before first paint", "unaccounted"),
    ("Host callbacks in the switch", "host_switch"),
    ("Rebuild, whole", "rebuild"),
    ("Outgoing save", "out_save"),
    ("Anchor read", "anchor_read"),
    ("Handle copy", "handle_copy"),
    ("Cache read", "cache_read"),
    ("Cache: file read", "cache_get"),
    ("Cache: parse", "cache_parse"),
    ("Cache: validate", "cache_valid"),
    ("Cache: apply", "cache_apply"),
    ("Sync detection", "sync_build"),
    ("Sync path, whole", "sync_whole"),
    ("Sync: restore", "sync_restore"),
    ("Restore before the first draw", "open_restore"),
    ("Durations", "durations"),
    ("Group apply", "apply"),
    ("Apply: filter", "apply_filter"),
    ("Apply: padding", "apply_pad"),
    ("Apply: cache", "apply_cache"),
    ("Rest of the rebuild", "rebuild_rest"),
    ("Deferred restore", "restore_deferred"),
    ("First draw", "first_draw"),
    ("Background wait", "background_wait"),
    ("Background detection", "background_build"),
    ("Hop back to main", "hop_back"),
    ("Merge on main", "merge"),
    ("After the merge", "after_merge"),
    ("Art fetched, summed", "art_manager"),
    ("Overscan art fetched, summed", "art_manager_over"),
    ("Art store, read and decode, summed", "art_store"),
)

COUNT_ROWS = (
    ("Groups", "groups"),
    ("Anchor shift, rows", "anchor_shift_rows"),
    ("Anchor shift, px", "anchor_shift_px"),
    ("Art requests", "art_requests"),
)

# The largest of a cell's samples, as a median would hide the one that moved.
MOST_ROWS = (
    ("Moved after the first draw, rows, most", "moved_rows"),
    ("Moved after the first draw, px at the same top, most", "moved_px"),
)

# Counts that say nothing where they're zero, so a label from before overscan keeps its table.
COUNT_ROWS_IF_ANY = (
    ("Overscan art requests", "art_requests_over"),
    ("Art loads aborted", "art_aborts"),
    ("Sync detection: tracks read", "sync_reads"),
    ("Sync detection: queries", "sync_queries"),
)


class Event:
    __slots__ = ("t", "name", "thread", "a", "b", "c")

    def __init__(self, t, name, thread, a, b, c):
        self.t, self.name, self.thread, self.a, self.b, self.c = t, name, thread, a, b, c


class Trial:
    def __init__(self, index):
        self.index = index
        self.begin_t = None
        self.end_t = None
        self.fields = {}
        self.end_fields = {}
        self.loadavg = None
        self.metrics = {}
        self.flags = []
        self.perturbed = False
        self.first_at_anchor = None  # None where there's no anchor to be at, or no paint
        self.grid_anchor = False     # a draw had its Grid anchor's item (draw_r5), which its anchor rows go by
        self.first_at_landing = None  # The same with no anchor, where the probe says where the focus is
        self.after_end = []      # from trial_end to what comes next: see past_end_draw
        self.cache = None
        self.freshness = None   # CACHE_FRESHNESS's word for the entry the cache span found, from S21
        self.store = Counter()  # art_store outcomes for keys in view
        self.completion = None
        self.gap = None          # what's in the gap before the first draw: see gap_parts
        self.host_cut = False    # a cold trial that ends at the host's switch away
        self.off_target = False  # a cold trial whose first rebuild was on another playlist
        self.mark_us = []        # a flick trial's art_mark spans
        self.edit_steps = []     # an edits trial's steps: see analyse_edits
        self.put_back = None     # an edits trial's "# edits_put_back", after its full replace (X1): the last one
        self.put_backs = []      # each of them, in order: the bound edits have one after each replace (W2)
        self.edits_bound = []    # the bound edits' "# edits_bound", in order (W2)
        self.builder_at_switch = None  # a switch during a build: the fields of "# builder_at_switch"
        self.screen = None       # its launch's screen, short: see screen_short (X1)


# The status trial's one-of-a-kind lines (p9s-design S6), kept by tag.
STATUS_TAGS = ("status_query", "status_show", "status_storm", "status_hit", "status_popover", "status_popover_hide",
               "status_popover_close", "status_hide", "status_hooks", "status_quit")


class Launch:
    def __init__(self, name, row, rep, phase, attempt, folder):
        self.name, self.row, self.rep, self.phase, self.attempt = name, row, rep, phase, attempt
        self.folder = folder
        self.done = {}
        self.plan = {}
        self.events = []
        self.main_thread = None
        self.trials = []
        self.dropped = 0
        self.ring_wrapped = False
        self.guard_stops = 0
        self.errors = []
        self.mark_ns = None
        self.first_draw = {}     # the fields of "# first_draw"
        self.screen_notes = {}   # the fields of each "# screen", by its when: start, first_draw (X1)
        self.gap_watch = {}      # the fields of "# gap_watch"
        self.sample_lines = []   # the fields of each "# sample"
        self.prepared = {}       # the fields of "# prepared_content"
        self.return_pngs = []    # the fields of each "# return_png"
        self.sampled = False     # perturbed on purpose: in no number
        self.shadow = []         # the fields of each "# shadow"
        self.estimated_landed = {}    # the fields of "# estimated_landed"
        self.estimated_places = []    # of each "# estimated_place"
        self.estimated_clicks = []    # of each "# estimated_click"
        self.estimated_straddle = {}  # of "# estimated_straddle"
        self.estimated_pngs = []      # of each "# estimated_png"
        self.builder_on = False       # the plan turned the background builder on: "# background_builder"
        self.knob_landed = {}         # the fields of "# knob_landed"
        self.knob_held_t = None       # when the knob trial held the knob: "# knob_held"
        self.knob_released_t = None   # and let go of it, just before: "# knob_released"
        self.knob_looks = {}          # each "# knob_look", by its when: held, released, settled
        self.listops_steps = []       # the fields of each "# listops_step", in order (BT3)
        self.listops_drags = []       # of each "# listops_drag"
        self.listops_entities = []    # of each "# drag_entities": the drag's entity list read back (W10)
        self.listops_console = []     # each "# listops_console" as (step, its text)
        self.panel_lines = []         # the fields of each "# panel", in order
        self.panels_steps = []        # of each "# panels_step"
        self.panels_resize = {}       # of "# panels_resize"
        self.panels_pngs = []         # each "# panels_png" as (the step it came after, its fields)
        self.panels_hold = {}         # the fields of "# panels_hold"
        self.bound_steps = []         # of each "# bound_step", in order (W2)
        self.styles_open = {}         # the fields of "# styles_open"
        self.styles_steps = []        # of each "# styles_step", in order
        self.menu_preview = {}        # the fields of "# menu_preview" (Y14)
        self.styles_pngs = []         # each "# styles_png" as (the step it came after, its fields)
        self.pin_note = None          # the fields of "# pin_settings": the style pin the probe set (D183), None with none
        self.census_pl = []           # the fields of each "# census_pl", the probe's census at the plan's end (W1)
        self.census_cfg = None        # of "# census_cfg", None with none: a probe build from before W1
        self.census_errors = []       # the text of each "# census_error"
        self.art_slots = None         # the fields of "# art_slots", the plan's (G1), None for the build's own
        self.router_steps = []        # the fields of each "# router_step", in order (W12)
        self.menu_keys = None         # the fields of "# menu_keys" (W16; S43's K1 adds to them), None with none
        self.roles_steps = []         # of each "# roles_step", in order (W13)
        self.roles_lines = []         # of each "# roles", in order (W13)
        self.role_steps = []          # of each "# role_step", in order (W14)
        self.first_state = None       # of the first "# state", written at on_init: the playlists the host had loaded then
        self.recorded = []            # each recorder's line, (tag, its fields): router_start, default_action, play_pause (K2)
        self.browser_shows = []       # the fields of each "# browser_show", in order, step 0 first (W18)
        self.browser_fork = None      # of "# browser_fork", None with none (W18)
        self.browser_cleanup = None   # of "# browser_cleanup", None with none (W18)
        self.browser_band = None      # of "# browser_band", None with none (W18b)
        self.welcome_lines = []       # each "# welcome_*" line as (tag, t_ns, its fields, with its text as _text) (Z5, Z6;
                                      # welcome_return, D292, D303)
        self.browsing_hidden = None   # of "# browsing_hidden", None with none (P9-1)
        self.prefs_open = None        # of "# prefs_open", None with none (P9-4)
        self.prefs_settle = None      # of "# prefs_settle", None with none (D309, P9-PQ)
        self.prefs_layouts = {}       # each "# prefs_layout" by its page: main, columns
        self.prefs_pngs = []          # of each "# prefs_png"
        self.prefs_controls = []      # of each "# prefs_control", in order
        self.prefs_rules = []         # of each "# prefs_rule", in order
        self.prefs_search_rows = None  # of "# prefs_search_rows", None with none (S43)
        self.prefs_clicks = []        # of each "# prefs_click", in order (P9-6)
        self.prefs_drive = None       # of "# prefs_drive", None with none
        self.prefs_shells = {}        # each "# prefs_shell" by its case: open, back and each of kPrefsShellCases (P9-10)
        self.prefs_columns = {}       # each "# prefs_columns" by its at: 3, 4, 3down, 2 and end (P10-2)
        self.prefs_dep = None         # of "# prefs_dep", None with none (P9-10)
        self.group_fixture = None     # of "# group_fixture", None with none (P9-5)
        self.group_patterns = []      # of each "# group_pattern", in order
        self.group_invariants = []    # of each "# group_invariant", in order
        self.group_b_opens = []       # of each "# group_b_open", in order
        self.group_preset = None      # of "# group_preset", None with none
        self.sort_targets = []        # of each "# sort_target", in order (P9-7)
        self.sort_steps = []          # of each "# sort_step", in order, each with its time as _t
        self.sort_quit = None         # of "# sort_quit", None with none
        self.sort_quit_check = None   # of "# sort_quit_check", None with none
        self.smoke = {}               # every "# smoke" line's fields, merged: what the smoke trial read
        self.shell_trial = None       # of "# shell_trial", None with none (P9-9)
        self.shell_trial_panels = []  # of each "# shell_trial_panel", in order
        self.fault_exit = None        # of "# fault_exit", None with none: the shell trial's step faults
        self.status_lines = {}        # each "# status_<step>" line of STATUS_TAGS by its tag (p9s-design S6)
        self.status_settles = []      # of each "# status_settle", in order
        self.status_pngs = []         # of each "# status_png"
        self.status_captures = []     # of each "# status_capture": a window capture not taken (display_off) or failed
        self.status_rules = []        # of each "# status_rule", in order
        self.status_exit = None       # of "# status_exit", None with none: written at exit, after the real quit's stop
        self.status_fault = None      # the plan's status_fault as "# status_fault" says it, None with none
        self.decorated_settle = None  # of "# decorated_settle", None with none (p9s-design S7, C9)
        self.decorated_steps = []     # of each "# decorated_step", in order
        self.fields_settle = None     # of "# fields_settle", None with none (P9S-F)
        self.fields_ready = None      # of "# fields_ready", None with none
        self.fields_rounds = []       # of each "# fields_round", in order, the storm's after the rounds'
        self.fields_away = None       # of "# fields_away", C10's settle on the 50k fixture
        self.fields_c10 = {}          # each "# fields_c10" by its step: away, refresh, back
        self.fields_put_back = None   # of "# fields_put_back", None with none
        self.fields_errors = []       # of each "# fields_error", in order
        self.search_lines = []        # each "# search_*" line as (tag, its fields), in order (U1-0)
        self.notify_check = None      # of "# notify_check", None with none (A0)
        self.kinds_steps = []         # of each "# kinds_step", in order (A2a)
        self.kinds_first_draws = []   # of each "# kinds_first_draw", in order
        self.kinds_idle = None        # of "# kinds_idle", None with none (A.8)
        self.fileinfo_steps = []      # of each "# fileinfo_step", in order (B1)
        self.tag_fixture = None       # of "# tag_fixture", None with none (S47)
        self.tag_edits = []           # of each "# tag_edit", in order
        self.tag_links = []           # each "# tag_links_*" line as (tag, its fields), in order (S48)
        self.notes = []               # the fields of each "# notes_check", in order

    def describe(self):
        return "%s r%s %s" % (self.row, self.rep, self.phase)


def key_values(text):
    out = {}
    for part in text.split():
        if "=" in part:
            key, value = part.split("=", 1)
            out[key] = value
    return out


def to_int(text, default=None):
    try:
        return int(text)
    except (TypeError, ValueError):
        return default


def to_float(text, default=None):
    try:
        return float(text)
    except (TypeError, ValueError):
        return default


def events_path(folder):
    pid_path = os.path.join(folder, "launch.pid")
    if os.path.exists(pid_path):
        with open(pid_path, encoding="utf-8") as f:
            candidate = os.path.join(folder, "events-%s.tsv" % f.read().strip())
        if os.path.exists(candidate):
            return candidate
    found = sorted(n for n in os.listdir(folder) if re.fullmatch(r"events-\d+\.tsv", n))
    return os.path.join(folder, found[-1]) if found else None


def read_events(launch):
    path = events_path(launch.folder)
    if not path:
        launch.errors.append("no events file")
        return
    trials = {}

    def trial_at(index):
        if index not in trials:
            trials[index] = Trial(index)
        return trials[index]

    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("t_ns\t"):
                continue
            parts = line.split("\t")
            if line.startswith("# "):
                tag = parts[0][2:]
                if tag == "main_thread" and len(parts) > 1:
                    launch.main_thread = to_int(parts[1])
                elif tag == "dropped" and len(parts) > 1:
                    launch.dropped += to_int(parts[1], 0)
                elif tag == "ring_wrapped":
                    launch.ring_wrapped = True
                elif tag == "guard":
                    launch.guard_stops += 1
                elif tag == "trial_begin" and len(parts) > 2:
                    fields = key_values(parts[2])
                    trial = trial_at(to_int(fields.get("index"), -1))
                    trial.begin_t = to_int(parts[1])
                    trial.fields = fields
                    if len(parts) > 3 and parts[3].startswith("loadavg="):
                        trial.loadavg = to_float(parts[3][len("loadavg="):].split(" ")[0])
                elif tag == "trial_end" and len(parts) > 2:
                    fields = key_values(parts[2])
                    trial = trial_at(to_int(fields.get("index"), -1))
                    trial.end_t = to_int(parts[1])
                    trial.end_fields = fields
                elif tag in ("trial_error", "trial_skipped") and len(parts) > 2:
                    if tag == "trial_error":
                        launch.errors.append("trial error: " + key_values(parts[2]).get("reason", "unknown"))
                elif tag == "pin_settings" and len(parts) > 2:
                    launch.pin_note = key_values(parts[2])
                elif tag == "census_pl" and len(parts) > 2:
                    launch.census_pl.append(key_values(parts[2]))
                elif tag == "census_cfg" and len(parts) > 2:
                    launch.census_cfg = key_values(parts[2])
                elif tag == "census_error":
                    launch.census_errors.append(parts[2] if len(parts) > 2 else "")
                elif tag == "art_slots" and len(parts) > 2:
                    launch.art_slots = key_values(parts[2])
                elif tag == "router_step" and len(parts) > 2:
                    launch.router_steps.append(key_values(parts[2]))
                elif tag == "menu_keys" and len(parts) > 2:
                    launch.menu_keys = key_values(parts[2])
                elif tag == "roles_step" and len(parts) > 2:
                    launch.roles_steps.append(key_values(parts[2]))
                elif tag == "roles" and len(parts) > 2:
                    launch.roles_lines.append(key_values(parts[2]))
                elif tag == "state" and len(parts) > 2:
                    if launch.first_state is None:
                        launch.first_state = key_values(" ".join(parts[2:]))
                elif tag in RECORDERS and len(parts) > 2:
                    launch.recorded.append((tag, key_values(parts[2])))
                elif tag == "art_slots_error" and len(parts) > 2:
                    launch.errors.append("the probe refused the plan's art_slots, %s: the build's own slots ran" % parts[2])
                elif tag == "rows_columns" and len(parts) > 2:
                    if key_values(parts[2]).get("status") != "pinned":
                        launch.errors.append("the probe refused the plan's rows_columns: Rows drew Duration alone")
                elif tag == "pin_error" and len(parts) > 2:
                    # D183: that key kept List's value, not what the plan asked, whatever the launch's trials.
                    launch.errors.append("the probe refused the plan's pin_settings, %s: that key kept List's value" % parts[2])
                elif tag == "quiet_timeout":
                    launch.errors.append("the panel didn't go quiet after the host's switch")
                elif tag == "loads_wait" and len(parts) > 2:
                    if key_values(parts[2]).get("status") == "timeout":
                        launch.errors.append("art loads were still out 60 s after the plan's end, so it quit with them running")
                elif tag == "recheck_wait" and len(parts) > 2:
                    if key_values(parts[2]).get("status") == "timeout":
                        launch.errors.append("a recheck was still out 3 s after its abort at the plan's end, so it quit with one in the host")
                elif tag == "first_draw" and len(parts) > 2:
                    launch.first_draw = key_values(parts[2])
                elif tag == "screen" and len(parts) > 2:
                    fields = key_values(parts[2])
                    launch.screen_notes[fields.get("when", "-")] = fields
                elif tag == "sample" and len(parts) > 2:
                    launch.sample_lines.append(key_values(parts[2]))
                elif tag == "prepared_content" and len(parts) > 2:
                    launch.prepared = key_values(parts[2])
                elif tag == "return_png" and len(parts) > 2:
                    launch.return_pngs.append(key_values(parts[2]))
                elif tag == "shadow" and len(parts) > 2:
                    launch.shadow.append(key_values(parts[2]))
                elif tag == "estimated_landed" and len(parts) > 2:
                    launch.estimated_landed = key_values(parts[2])
                elif tag == "estimated_place" and len(parts) > 2:
                    launch.estimated_places.append(key_values(parts[2]))
                elif tag == "estimated_click" and len(parts) > 2:
                    launch.estimated_clicks.append(key_values(parts[2]))
                elif tag == "estimated_straddle" and len(parts) > 2:
                    launch.estimated_straddle = key_values(parts[2])
                elif tag == "estimated_png" and len(parts) > 2:
                    launch.estimated_pngs.append(key_values(parts[2]))
                elif tag == "edits_put_back" and len(parts) > 2:
                    fields = key_values(parts[2])
                    trial_at(to_int(fields.get("index"), -1)).put_back = fields
                    trial_at(to_int(fields.get("index"), -1)).put_backs.append(fields)
                elif tag == "edits_bound" and len(parts) > 2:
                    fields = key_values(parts[2])
                    trial_at(to_int(fields.get("index"), -1)).edits_bound.append(fields)
                elif tag == "bound_step" and len(parts) > 2:
                    launch.bound_steps.append(key_values(parts[2]))
                elif tag == "role_step" and len(parts) > 2:
                    launch.role_steps.append(key_values(parts[2]))
                elif tag == "browser_show" and len(parts) > 2:
                    launch.browser_shows.append(key_values(parts[2]))
                elif tag == "browser_fork" and len(parts) > 2:
                    launch.browser_fork = key_values(parts[2])
                elif tag == "browser_cleanup" and len(parts) > 2:
                    launch.browser_cleanup = key_values(parts[2])
                elif tag == "browser_band" and len(parts) > 2:
                    launch.browser_band = key_values(parts[2])
                elif tag == "browsing_hidden" and len(parts) > 2:
                    launch.browsing_hidden = key_values(parts[2])
                elif tag == "prefs_open" and len(parts) > 2:
                    launch.prefs_open = key_values(parts[2])
                elif tag == "prefs_settle" and len(parts) > 2:
                    launch.prefs_settle = key_values(parts[2])
                elif tag == "prefs_layout" and len(parts) > 2:
                    fields = key_values(parts[2])
                    launch.prefs_layouts[fields.get("page", "-")] = fields
                elif tag == "prefs_png" and len(parts) > 2:
                    launch.prefs_pngs.append(key_values(parts[2]))
                elif tag == "prefs_control" and len(parts) > 2:
                    launch.prefs_controls.append(key_values(parts[2]))
                elif tag == "prefs_rule" and len(parts) > 2:
                    launch.prefs_rules.append(key_values(parts[2]))
                elif tag == "prefs_search_rows" and len(parts) > 2:
                    launch.prefs_search_rows = key_values(parts[2])
                elif tag == "prefs_click" and len(parts) > 2:
                    launch.prefs_clicks.append(key_values(parts[2]))
                elif tag == "prefs_drive" and len(parts) > 2:
                    launch.prefs_drive = key_values(parts[2])
                elif tag == "prefs_shell" and len(parts) > 2:
                    fields = key_values(parts[2])
                    launch.prefs_shells[fields.get("case", "-")] = fields
                elif tag == "prefs_columns" and len(parts) > 2:
                    fields = key_values(parts[2])
                    launch.prefs_columns[fields.get("at", "-")] = fields
                elif tag == "prefs_dep" and len(parts) > 2:
                    launch.prefs_dep = key_values(parts[2])
                elif tag == "group_fixture" and len(parts) > 2:
                    launch.group_fixture = key_values(parts[2])
                elif tag == "group_pattern" and len(parts) > 2:
                    launch.group_patterns.append(key_values(parts[2]))
                elif tag == "group_invariant" and len(parts) > 2:
                    launch.group_invariants.append(key_values(parts[2]))
                elif tag == "group_b_open" and len(parts) > 2:
                    launch.group_b_opens.append(key_values(parts[2]))
                elif tag == "group_preset" and len(parts) > 2:
                    launch.group_preset = key_values(parts[2])
                elif tag == "sort_target" and len(parts) > 2:
                    launch.sort_targets.append(key_values(parts[2]))
                elif tag == "sort_step" and len(parts) > 2:
                    fields = key_values(parts[2])
                    fields["_t"] = to_int(parts[1], 0)
                    launch.sort_steps.append(fields)
                elif tag == "sort_quit" and len(parts) > 2:
                    launch.sort_quit = key_values(parts[2])
                elif tag == "sort_quit_check" and len(parts) > 2:
                    launch.sort_quit_check = key_values(parts[2])
                elif tag == "smoke" and len(parts) > 2:
                    launch.smoke.update(key_values(parts[2]))
                elif tag == "shell_trial" and len(parts) > 2:
                    launch.shell_trial = key_values(parts[2])
                elif tag == "shell_trial_panel" and len(parts) > 2:
                    launch.shell_trial_panels.append(key_values(parts[2]))
                elif tag == "fault_exit" and len(parts) > 2:
                    launch.fault_exit = key_values(parts[2])
                elif tag in STATUS_TAGS and len(parts) > 2:
                    launch.status_lines[tag] = key_values(parts[2])
                elif tag == "status_settle" and len(parts) > 2:
                    launch.status_settles.append(key_values(parts[2]))
                elif tag == "status_png" and len(parts) > 2:
                    launch.status_pngs.append(key_values(parts[2]))
                elif tag == "status_capture" and len(parts) > 2:
                    launch.status_captures.append(key_values(parts[2]))
                elif tag == "status_rule" and len(parts) > 2:
                    launch.status_rules.append(key_values(parts[2]))
                elif tag == "status_exit" and len(parts) > 2:
                    launch.status_exit = key_values(parts[2])
                elif tag == "status_fault" and len(parts) > 2:
                    launch.status_fault = parts[2].strip()
                elif tag == "decorated_settle" and len(parts) > 2:
                    launch.decorated_settle = key_values(parts[2])
                elif tag == "decorated_step" and len(parts) > 2:
                    launch.decorated_steps.append(key_values(parts[2]))
                elif tag == "fields_settle" and len(parts) > 2:
                    launch.fields_settle = key_values(parts[2])
                elif tag == "fields_ready" and len(parts) > 2:
                    launch.fields_ready = key_values(parts[2])
                elif tag == "fields_round" and len(parts) > 2:
                    launch.fields_rounds.append(key_values(parts[2]))
                elif tag == "fields_away" and len(parts) > 2:
                    launch.fields_away = key_values(parts[2])
                elif tag == "fields_c10" and len(parts) > 2:
                    fields = key_values(parts[2])
                    launch.fields_c10[fields.get("step", "-")] = fields
                elif tag == "fields_put_back" and len(parts) > 2:
                    launch.fields_put_back = key_values(parts[2])
                elif tag == "fields_error" and len(parts) > 2:
                    launch.fields_errors.append(key_values(parts[2]))
                elif tag == "notify_check" and len(parts) > 2:
                    launch.notify_check = key_values(parts[2])
                elif tag == "kinds_step" and len(parts) > 2:
                    launch.kinds_steps.append(key_values(parts[2]))
                elif tag == "kinds_first_draw" and len(parts) > 2:
                    launch.kinds_first_draws.append(key_values(parts[2]))
                elif tag == "kinds_idle" and len(parts) > 2:
                    launch.kinds_idle = key_values(parts[2])
                elif tag == "fileinfo_step" and len(parts) > 2:
                    launch.fileinfo_steps.append(key_values(parts[2]))
                elif tag == "tag_fixture" and len(parts) > 2:
                    launch.tag_fixture = key_values(parts[2])
                elif tag == "tag_edit" and len(parts) > 2:
                    launch.tag_edits.append(key_values(parts[2]))
                elif tag.startswith("tag_links_") and len(parts) > 2:
                    launch.tag_links.append((tag[len("tag_links_"):], key_values(parts[2])))
                elif tag == "notes_check" and len(parts) > 2:
                    launch.notes.append(key_values(parts[2]))
                elif tag == "kinds_owner_error" and len(parts) > 2:
                    launch.errors.append("the probe refused the plan's browser_owner, %s: no Browser was named" % parts[2])
                elif tag == "status_fault_error" and len(parts) > 2:
                    launch.errors.append("the probe refused the plan's status_fault, %s: no fault ran" % parts[2])
                elif tag == "browsing_offered_error" and len(parts) > 2:
                    launch.errors.append("the probe refused the plan's browsing_offered, %s: it read the build's own" % parts[2])
                elif tag == "own_window_error" and len(parts) > 2:
                    launch.errors.append("the probe refused the plan's own_window, %s: the build's own was used" % parts[2])
                elif tag == "welcome_fault_error" and len(parts) > 2:
                    launch.errors.append("the probe refused the plan's welcome_fault, %s: no fault ran" % parts[2])
                elif tag.startswith("search_") and len(parts) > 2:
                    fields = key_values(parts[2])
                    if tag in ("search_flow_return", "search_flow_settle"):
                        # The Return, or a settle's Show call (S43), on the events' clock: the draw or the flush after it is
                        # timed from it.
                        fields["t"] = parts[1]
                    launch.search_lines.append((tag, fields))
                elif tag.startswith("welcome_") and len(parts) > 2:
                    fields = key_values(parts[2])
                    fields["_text"] = parts[2]
                    launch.welcome_lines.append((tag, to_int(parts[1]), fields))
                elif tag == "builder_at_switch" and len(parts) > 2:
                    fields = key_values(parts[2])
                    trial_at(to_int(fields.get("index"), -1)).builder_at_switch = fields
                elif tag == "background_builder":
                    launch.builder_on = True
                elif tag == "knob_landed" and len(parts) > 2:
                    launch.knob_landed = key_values(parts[2])
                elif tag == "knob_held" and len(parts) > 1:
                    launch.knob_held_t = to_int(parts[1])
                elif tag == "knob_released" and len(parts) > 1:
                    launch.knob_released_t = to_int(parts[1])
                elif tag == "knob_look" and len(parts) > 2:
                    fields = key_values(parts[2])
                    launch.knob_looks[fields.get("when", "-")] = fields
                elif tag == "listops_step" and len(parts) > 2:
                    launch.listops_steps.append(key_values(parts[2]))
                elif tag == "listops_drag" and len(parts) > 2:
                    launch.listops_drags.append(key_values(parts[2]))
                elif tag == "drag_entities" and len(parts) > 2:
                    launch.listops_entities.append(key_values(parts[2]))
                elif tag == "listops_console" and len(parts) > 2:
                    head, _, text = parts[2].partition(" text=")
                    launch.listops_console.append((to_int(key_values(head).get("step"), -1), text))
                elif tag == "panel" and len(parts) > 2:
                    launch.panel_lines.append(key_values(parts[2]))
                elif tag == "panels_step" and len(parts) > 2:
                    launch.panels_steps.append(key_values(parts[2]))
                elif tag == "panels_resize" and len(parts) > 2:
                    launch.panels_resize = key_values(parts[2])
                elif tag == "panels_png" and len(parts) > 2:
                    step = launch.panels_steps[-1].get("step", "-") if launch.panels_steps else "-"
                    launch.panels_pngs.append((step, key_values(parts[2])))
                elif tag == "panels_hold" and len(parts) > 2:
                    launch.panels_hold = key_values(parts[2])
                elif tag == "styles_open" and len(parts) > 2:
                    launch.styles_open = key_values(parts[2])
                elif tag == "menu_preview" and len(parts) > 2:
                    launch.menu_preview = key_values(parts[2])
                elif tag == "styles_step" and len(parts) > 2:
                    launch.styles_steps.append(key_values(parts[2]))
                elif tag == "styles_png" and len(parts) > 2:
                    step = launch.styles_steps[-1].get("step", "-") if launch.styles_steps else "-"
                    launch.styles_pngs.append((step, key_values(parts[2])))
                elif tag == "gap_watch" and len(parts) > 2:
                    launch.gap_watch = key_values(parts[2])
                    if not parts[2].startswith("installed"):
                        launch.errors.append("the watch on the gap before the first draw didn't install whole: " + parts[2])
                continue
            if len(parts) < 6:
                continue
            t = to_int(parts[0])
            if t is None:
                continue
            launch.events.append(Event(t, parts[1], to_int(parts[2], 0), to_int(parts[3], 0),
                                       to_int(parts[4], 0), to_int(parts[5], 0)))
    launch.events.sort(key=lambda e: e.t)
    launch.trials = [trials[i] for i in sorted(trials) if i >= 0]
    if launch.main_thread is None:
        for event in launch.events:
            if event.name in ("load_view_b", "draw_b", "rebuild_b"):
                launch.main_thread = event.thread
                break
    for event in launch.events:
        if event.name == "mark_ns":
            launch.mark_ns = event.a / 100.0
            break
    for event in launch.events:
        if event.name == "quit_wait_e" and event.a > 0:
            launch.errors.append("%d tasks were still in the host when the wait at quit ended, so it quit with them running" % event.a)


def load_launches(out, label):
    """The launches of this label to use, and how many folders were left out."""
    pattern = re.compile(r"%s\.([^.]+)\.r(\d+)\.([a-z]+)\.a(\d+)" % re.escape(label))
    latest = {}
    left_out = 0
    for name in sorted(os.listdir(out)):
        match = pattern.fullmatch(name)
        folder = os.path.join(out, name)
        if not match or not os.path.isdir(folder):
            continue
        if not os.path.exists(os.path.join(folder, "measure.done")):
            left_out += 1
            continue
        launch = Launch(name, match.group(1), int(match.group(2)), match.group(3), int(match.group(4)), folder)
        key = (launch.row, launch.rep, launch.phase)
        if key in latest:
            left_out += 1
            if latest[key].attempt > launch.attempt:
                continue
        latest[key] = launch
    launches = [latest[key] for key in sorted(latest)]
    for launch in launches:
        with open(os.path.join(launch.folder, "measure.done"), encoding="utf-8") as f:
            launch.done = dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)
        plan_path = os.path.join(launch.folder, "plan.json")
        if os.path.exists(plan_path):
            with open(plan_path, encoding="utf-8") as f:
                launch.plan = json.load(f)
        read_events(launch)
        launch.sampled = launch.plan.get("sample_load_view") is True or bool(launch.sample_lines)
    return launches, left_out


def outermost_spans(events, name):
    """(begin, end) event pairs of a span that can nest, the outermost of each."""
    begin_name, end_name = name + "_b", name + "_e"
    pairs = []
    depth = 0
    begin = None
    for event in events:
        if event.name == begin_name:
            if depth == 0:
                begin = event
            depth += 1
        elif event.name == end_name and depth > 0:
            depth -= 1
            if depth == 0:
                pairs.append((begin, event))
    return pairs


def spans_of(events, name):
    """(begin, end) event pairs of a span. A begin with no end is left out, except that a
    cache span that returned early ends where cache ends."""
    if name in NESTING_SPANS:
        return outermost_spans(events, name)
    begin_name, end_name = name + "_b", name + "_e"
    closes_at = "cache_e" if name in ENDS_AT_CACHE_E else None
    per_thread = name in PER_THREAD_SPANS
    pairs = []
    open_begins = {}
    for event in events:
        key = event.thread if per_thread else None
        if event.name == begin_name:
            open_begins[key] = event
        elif key in open_begins and (event.name == end_name or event.name == closes_at):
            pairs.append((open_begins.pop(key), event))
    return pairs


def span_ms(events, *names):
    """The summed length of these spans, or None if none of them ran."""
    total = None
    for name in names:
        for begin, end in spans_of(events, name):
            total = (total or 0) + (end.t - begin.t) / 1e6
    return total


def span_names(events):
    return sorted({e.name[:-2] for e in events if e.name.endswith("_b")})


def main_thread_covered_ms(events, main_thread, low, high):
    """How much of [low, high] the main thread spent inside measured spans, nesting counted once."""
    intervals = []
    for name in span_names(events):
        if name in GAP_SPANS or name in FIELDS_SPANS:
            continue
        for begin, end in spans_of(events, name):
            if begin.thread != main_thread or end.thread != main_thread:
                continue
            start, stop = max(begin.t, low), min(end.t, high)
            if start < stop:
                intervals.append((start, stop))
    covered = 0
    position = low
    for start, stop in sorted(intervals):
        start = max(start, position)
        if start < stop:
            covered += stop - start
            position = stop
    return covered / 1e6


def draw_records(events, main_thread):
    records = []
    begin_t = None
    current = None
    for event in events:
        if event.thread != main_thread:
            continue
        if event.name == "draw_b":
            begin_t = event.t
        elif event.name == "draw_e":
            current = {"t": event.t, "begin": begin_t if begin_t is not None else event.t, "complete": False}
            records.append(current)
        elif current is not None and event.name == "draw_r1":
            current.update(first_row=event.a, last_row=event.b, groups=event.c)
        elif current is not None and event.name == "draw_r2":
            current.update(top=event.a, offset=event.b / 100.0, detected_upto=event.c)
        elif current is not None and event.name == "draw_r3":
            current.update(placeholders=event.a, flags=event.b, occlusion=event.c, complete=True)
        elif current is not None and event.name == "draw_r4":
            current.update(art_rects=event.a, art_shown=event.b, art_images=event.c)
        elif current is not None and event.name == "draw_r5":
            current.update(anchor_y=None if event.a == GRID_NO_ITEM else event.a / 100.0, anchor_h=event.b / 100.0,
                           anchor_of=event.c)
    return [r for r in records if r["complete"]]


def merged_intervals(intervals, low, high):
    """These, clipped to [low, high], sorted and with no two overlapping."""
    merged = []
    for start, stop in sorted(intervals):
        start, stop = max(start, low), min(stop, high)
        if start >= stop:
            continue
        if merged and start <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], stop)
        else:
            merged.append([start, stop])
    return merged


def take_intervals(left, intervals):
    """How much of left these cover, and what of left they leave. Both sorted, with no overlaps."""
    taken = 0
    rest = []
    for start, stop in left:
        position = start
        for low, high in intervals:
            if high <= position or low >= stop:
                continue
            if low > position:
                rest.append([position, low])
            end = min(high, stop)
            taken += end - max(low, position)
            position = end
        if position < stop:
            rest.append([position, stop])
    return taken, rest


def runloop_intervals(events, end):
    """What the two runloop observers show: (display passes, sleeps). A display pass is what lies between the
    first observer's and the last one's BeforeWaiting or Exit, which is where the observers that commit and
    display run. It can have no end, as the first draw takes the observers away. A sleep is from the last
    observer's BeforeWaiting to the next AfterWaiting."""
    passes, sleeps = [], []
    pass_at = sleep_at = None
    for event in events:
        if event.name != "rl":
            continue
        if event.a in (RL_BEFORE_WAITING, RL_EXIT):
            if event.b == RL_FIRST:
                pass_at = event.t
            elif pass_at is not None:
                passes.append((pass_at, event.t))
                pass_at = None
            if event.b == RL_LAST and event.a == RL_BEFORE_WAITING:
                sleep_at = event.t
        elif event.a == RL_AFTER_WAITING and sleep_at is not None:
            sleeps.append((sleep_at, event.t))
            sleep_at = None
    if pass_at is not None:
        passes.append((pass_at, end))
    return passes, sleeps


def gap_parts(launch, events, origin, first):
    """What the main thread did from loadView to the end of the first draw, or None for a label from before
    the marks. Each instant goes in the first of GAP_ROWS that covers it, so the parts add up to the whole."""
    if not any(event.name == "rl" for event in events):
        return None
    main_thread = launch.main_thread
    low, high = origin, first["t"]

    def spans(*names):
        found = []
        for name in names:
            found.extend((begin.t, end.t) for begin, end in spans_of(events, name)
                         if begin.thread == main_thread and end.thread == main_thread)
        return found

    passes, sleeps = runloop_intervals(events, high)
    not_other = ("load_view", "draw") + GAP_SPANS + FIELDS_SPANS
    sources = {
        "load_view": spans("load_view"),
        "draw": spans("draw"),
        "frame_cb": spans("frame_cb"),
        "ours": spans(*[name for name in span_names(events) if name not in not_other]),
        "win_display": spans("win_display"),
        "win_layout": spans("win_layout"),
        "win_order": spans("win_order"),
        "display_pass": passes,
        "asleep": sleeps,
    }
    parts = {"whole": (high - low) / 1e6}
    left = [[low, high]]
    for _, part in GAP_ROWS[:-1]:
        taken, left = take_intervals(left, merged_intervals(sources[part], low, high))
        parts[part] = taken / 1e6
    parts["no_mark"] = sum(stop - start for start, stop in left) / 1e6

    marks = [event for event in events if event.name == "rl" and low <= event.t <= high]
    parts["passes"] = sum(1 for event in marks if event.a == RL_AFTER_WAITING)
    # The longest one callout can be, sleeps left out.
    longest = 0
    previous_t, previous = low, None
    for event in marks + [None]:
        t = high if event is None else event.t
        asleep = previous is not None and previous.a == RL_BEFORE_WAITING and previous.b == RL_LAST
        if not asleep:
            longest = max(longest, t - previous_t)
        previous_t, previous = t, event
    parts["longest_awake"] = longest / 1e6
    parts["marks"] = sum(1 for event in events if event.name in GAP_MARKS and event.t <= high)
    notes = [event.a for event in events if event.name == "win_note" and low <= event.t <= high]
    parts["occlusion_changes"] = sum(1 for what in notes if what == WINDOW_OCCLUSION)
    parts["screen_changes"] = sum(1 for what in notes if what in (WINDOW_SCREEN, WINDOW_BACKING))
    return parts


def shows_all_art(record):
    """Whether, after this draw, every art rect in view shows its answer, whatever draw put it there.
    With no draw_r4, as in a label from before it, all a draw can say is what it drew itself: all of the
    view, with no placeholder."""
    if "art_rects" in record:
        return record["art_shown"] == record["art_rects"]
    return bool(record["flags"] & DRAW_FULL_VISIBLE) and record["placeholders"] == 0


def shows_all_art_given(record, volume_cut):
    """Visible art's rule for a draw. With the volume cut every load comes back empty, so a draw with nothing
    left to answer says the answers are in, and has no art to show. So it takes a cover in view as well."""
    return shows_all_art(record) and (not volume_cut or record.get("art_images", 1) > 0)


def drew_a_cover(records, events):
    """Whether these draws had a cover in view, wherever it came from, for a label with the volume cut. With
    no draw_r4 the store's reads are all that can say so."""
    if any("art_rects" in r for r in records):
        return any(r.get("art_images", 0) > 0 for r in records)
    return any(e.name == "art_store_e" and e.a == STORE_IMAGE and e.b == 0 for e in events)


def past_end_draw(launch, trial):
    """The first draw after trial_end, as a list. Settled didn't always wait for it (OpenPathProbeCore.h,
    artRedrawPending), so a label from before that can end between its last answer and that answer's draw."""
    records = [r for r in draw_records(trial.after_end, launch.main_thread) if r["flags"] & DRAW_WINDOW_VISIBLE]
    return records[:1]


def first_where(records, test):
    for record in records:
        if test(record):
            return record
    return None


def at_anchor(top, offset, anchor_index, anchor_offset):
    """The rule a view seeded with an anchor is held to: the anchor's track at the top, its offset within
    ANCHOR_TOLERANCE_PX. A timed trial's paint is "never at the anchor" without one that meets it, and a styles trial's open
    has to meet it once settled. A Grid draw with its anchor's item goes by paint_at_anchor instead."""
    return top == anchor_index and abs(offset - anchor_offset) <= ANCHOR_TOLERANCE_PX


def grid_item(record, anchor_index):
    """A Grid draw's anchor item (draw_r5, from Y10's fix): (its top from the viewport's top, its height) in points, or
    None for a draw without one for this anchor: List and Rows, a probe from before it, a draw that followed another track
    or one whose track had no item. In Grid the top track a draw names (draw_r2, -anchorIndex:offset:) is the hint while it
    holds, and then the first track of the top tile row's leftmost open tile (p6-design 2.4), which needn't be the anchor's
    though its tile row is at the top, and changes with no move when real groups take the place of estimated ones."""
    if anchor_index < 0 or record.get("anchor_of") != anchor_index or record.get("anchor_y") is None:
        return None
    return record["anchor_y"], record["anchor_h"]


def paint_at_anchor(record, anchor_index, anchor_offset):
    """at_anchor for a draw, and in Grid for its anchor's item: that item's top where the anchor's offset puts it, within
    ANCHOR_TOLERANCE_PX. An offset is the viewport's top less the item's, so the item is at minus the offset: at the top for
    the offset 0 every seeded anchor has."""
    item = grid_item(record, anchor_index)
    if item is not None:
        return abs(item[0] + anchor_offset) <= ANCHOR_TOLERANCE_PX
    return at_anchor(record["top"], record["offset"], anchor_index, anchor_offset)


def grid_rows_moved(points, height):
    """Whole tile rows (or open tracks' rows) in a Grid anchor item's move of this many points, by its height."""
    return int(math.floor(points / height + 1e-9)) if height > 0 else 0


def open_cache(events, origin_t):
    """The first open from origin_t on and what it found in the cache: its rebuild_b and the first cache_e after that, each
    None if there's none. A timed trial's cache column and a styles trial's cache check both go by it."""
    rebuild = next((e for e in events if e.name == "rebuild_b" and e.t >= origin_t), None)
    if rebuild is None:
        return None, None
    return rebuild, next((e for e in events if e.name == "cache_e" and e.t >= rebuild.t), None)


def cache_result(cache_event):
    return "hit" if cache_event.a == 1 else "miss"


def analyse_trial(launch, trial, window_events):
    fields, end_fields, metrics = trial.fields, trial.end_fields, trial.metrics
    kind = fields.get("kind")
    main_thread = launch.main_thread
    events = window_events

    trial.off_target = kind == "cold" and end_fields.get("first_rebuild_ok") == "0"
    switch_at = to_float(end_fields.get("host_switch_ms"))
    trial.host_cut = (kind == "cold" and not trial.off_target and end_fields.get("host_switched") == "1"
                      and switch_at is not None)

    status = end_fields.get("status")
    if status is None:
        trial.flags.append("unfinished")
    elif status != "settled":
        trial.flags.append(status)
    if trial.off_target:
        trial.flags.append("the first rebuild wasn't on the target, %s" %
                           ("the host's switch came first" if end_fields.get("switch_first") == "1"
                            else "with no switch from the host before it"))
    elif end_fields.get("active_ok") == "0" and not trial.host_cut:
        trial.flags.append("another playlist was active")
    if end_fields.get("anchor_ok") == "0":
        trial.flags.append("the seeded anchor wasn't what the panel had")
    if end_fields.get("ordered_front") == "1":
        trial.flags.append("the window was ordered front")
    if trial.off_target:
        return

    origin_name = "load_view_b" if kind == "cold" else "switch_req"
    origin_event = next((e for e in events if e.name == origin_name), None)
    if origin_event is None:
        trial.flags.append("no " + origin_name)
        return
    origin = origin_event.t
    if trial.host_cut:
        # The switch event is at exactly this time, and it and all after it aren't this row's.
        cut_t = origin + round(switch_at * 1e6)
        events = [e for e in events if e.t < cut_t]
        metrics["host_switch_at"] = switch_at
    rebuild_event, cache_event = open_cache(events, origin)
    if rebuild_event is None:
        trial.flags.append("no rebuild")
        return
    rebuild_t = rebuild_event.t

    # What this row is about: the first rebuild's cache span and completion. A completion doesn't
    # count even if it beat the switch: samples that happened to would make a number biased low.
    if cache_event is not None:
        trial.cache = cache_result(cache_event)
        trial.freshness = CACHE_FRESHNESS.get(cache_event.b)
    complete_event = None
    if not trial.host_cut:
        complete_event = next((e for e in events if e.name == "groups_complete" and e.t >= rebuild_t), None)
    if complete_event is not None:
        trial.completion = COMPLETION_PATHS.get(complete_event.a, "path %d" % complete_event.a)

    expected = fields.get("expect")
    if trial.cache and expected in ("hit", "miss") and trial.cache != expected:
        trial.flags.append("cache %s, label %s" % (trial.cache, expected))

    # Perturbed: anything else that rebuilds or walks the list in the window, from the origin on. A switch during a build
    # writes trial_begin before it waits for the builder's chunk (FX4), and what comes in that wait isn't the switch's.
    reasons = Counter(e.name for e in events if e.name in PERTURBING and e.t >= origin)
    rebuild_count = sum(1 for e in events if e.name == "rebuild_b")
    if rebuild_count > 1:
        reasons["rebuilds"] = rebuild_count
    if reasons:
        trial.perturbed = True
        trial.flags.append("perturbed: " + ", ".join("%s %d" % item for item in sorted(reasons.items())))

    def since_origin(event_t):
        return (event_t - origin) / 1e6

    records = [r for r in draw_records(events, main_thread) if r["t"] >= rebuild_t]
    visible = [r for r in records if r["flags"] & DRAW_WINDOW_VISIBLE]
    anchor_index = to_int(end_fields.get("anchor_index"), -2)
    anchor_offset = to_float(end_fields.get("anchor_offset"), 0.0)
    trial.grid_anchor = any(grid_item(r, anchor_index) is not None for r in visible)

    first = visible[0] if visible else None
    if first is None:
        trial.flags.append("no paint on the target before the host's switch" if trial.host_cut else "no visible paint")
    positioned = None
    grouped = None
    art = None
    if first is not None:
        if anchor_index >= 0:
            positioned = first_where(visible, lambda r: paint_at_anchor(r, anchor_index, anchor_offset))
            if positioned is None and not trial.host_cut:
                trial.flags.append("never at the anchor")
        elif anchor_index == -1:
            positioned = first  # nothing to reach
        else:
            trial.flags.append("anchor not known")
    if first is not None and anchor_index >= 0:
        trial.first_at_anchor = positioned is first
    if first is not None and anchor_index == -1 and "focus_index" in end_fields:
        trial.first_at_landing = lands_at(first, to_int(end_fields.get("focus_index"), -1))
        if not trial.first_at_landing:
            trial.flags.append("no anchor, and the first paint isn't where that lands: it may be at the outgoing playlist's offset")
    if positioned is not None:
        after = [r for r in visible if r["t"] >= positioned["t"]]
        grouped = first_where(after, lambda r: r["groups"] > 0 and 0 <= r["top"] < r["detected_upto"]
                              and not r["flags"] & DRAW_ESTIMATED_IN_VIEW)
        if grouped is None and not trial.host_cut:
            trial.flags.append("never a grouped paint")
        if not trial.host_cut:  # up to a switch, it hasn't seen the merge a shift would come from
            held = grid_item(positioned, anchor_index)
            if held is not None:
                # Grid: the anchor's own item, how far it went in points and in whole tile rows of its height.
                moves = [abs(item[0] - held[0]) for item in (grid_item(r, anchor_index) for r in after) if item is not None]
                shift_px = max(moves, default=0.0)
                shift_rows = grid_rows_moved(shift_px, held[1])
            else:
                shift_rows = max((abs(r["top"] - positioned["top"]) for r in after), default=0)
                shift_px = max((abs(r["offset"] - positioned["offset"]) for r in after if r["top"] == positioned["top"]),
                               default=0.0)
            metrics["anchor_shift_rows"] = shift_rows
            metrics["anchor_shift_px"] = shift_px
    # With no anchor, positioned_paint is the first paint by definition and lands_at only asks whether the focus is in its
    # rows, so a list that moves after that shows nowhere else. A host's cut ends what this sees, as it does the rest, and
    # one draw before it has nothing to compare: no number, as a 0 would read as measured. The second run comes after the
    # cut (openNeedsSecondRun), so that's nearly every cold trial, and a move there stays out of sight.
    if first is not None and (len(visible) > 1 or not trial.host_cut):
        last = visible[-1]
        first_item, last_item = grid_item(first, anchor_index), grid_item(last, anchor_index)
        if first_item is not None and last_item is not None:
            # Grid: the anchor's item, as for the shift: the points it went, and the whole tile rows in them.
            moved_px = abs(last_item[0] - first_item[0])
            moved_rows = grid_rows_moved(moved_px, first_item[1])
            metrics["moved_rows"] = moved_rows
            metrics["moved_px"] = moved_px
            if moved_rows or moved_px > ANCHOR_TOLERANCE_PX:
                trial.flags.append("the anchor's item moved after the first draw, in Grid: %d tile rows, %.2f pt" % (moved_rows, moved_px))
        elif first["top"] >= 0 and last["top"] >= 0:
            moved_rows = abs(last["top"] - first["top"])
            moved_px = 0.0 if moved_rows else abs(last["offset"] - first["offset"])
            metrics["moved_rows"] = moved_rows
            metrics["moved_px"] = moved_px
            if anchor_index >= 0 and (moved_rows or moved_px > ANCHOR_TOLERANCE_PX):
                trial.flags.append("the view moved after its first draw, on a list with an anchor: %d rows, %.2f px" % (moved_rows, moved_px))
    # With the volume cut and no cover in view there's no number, and art_answered compares.
    volume_cut = launch.done.get("volume_bookmarks") == "0"
    if grouped is not None and not trial.host_cut:
        later = [r for r in visible if r["t"] >= grouped["t"]]
        if not volume_cut or drew_a_cover(later, events):
            art = first_where(later + past_end_draw(launch, trial), lambda r: shows_all_art_given(r, volume_cut))
            if art is None:
                trial.flags.append(NEVER_ALL_ART)

    if first is not None:
        metrics["first_paint"] = since_origin(first["t"])
        metrics["first_draw"] = (first["t"] - first["begin"]) / 1e6
        trial.metrics["occluded"] = 0 if first["flags"] & DRAW_NOT_OCCLUDED else 1
        # Clipped at the first paint, which comes before any cut. So the window never reaches the
        # host's switch, and a span still open across the cut would count for its part before it.
        window_ms = since_origin(first["t"])
        covered = main_thread_covered_ms(window_events, main_thread, origin, first["t"])
        metrics["unaccounted"] = window_ms - covered
        if kind == "cold" and launch.plan.get("matrix") == COLD_HIT_MATRIX:
            metrics.update(first_paint_parts(launch, window_events, origin, first["t"]))
        if kind == "cold":
            trial.gap = gap_parts(launch, window_events, origin, first)
    if positioned is not None:
        metrics["positioned_paint"] = since_origin(positioned["t"])
    if grouped is not None:
        metrics["grouped_paint"] = since_origin(grouped["t"])
    if art is not None:
        metrics["art_complete"] = since_origin(art["t"])
    if complete_event is not None:
        metrics["detection_complete"] = since_origin(complete_event.t)
    if records and not trial.host_cut:
        metrics["groups"] = records[-1]["groups"]

    if kind == "cold":
        start_event = next((e for e in events if e.name == "proc_start"), None)
        if start_event is not None:
            to_load_view = (origin - start_event.t) / 1e6
            metrics["launch_to_load_view"] = to_load_view
            for name in ("first_paint", "grouped_paint", "art_complete", "detection_complete"):
                if name in metrics:
                    metrics[name + "_launch"] = metrics[name] + to_load_view
    else:
        return_event = next((e for e in events if e.name == "switch_ret"), None)
        if return_event is not None:
            metrics["host_switch"] = (return_event.t - origin) / 1e6

    def put(metric, value):
        if value is not None:
            metrics[metric] = value

    from_rebuild = [e for e in events if e.t >= rebuild_t]
    put("rebuild", span_ms(from_rebuild, "rebuild"))
    put("out_save", span_ms(from_rebuild, "out_save"))
    put("anchor_read", span_ms(from_rebuild, "anchor_load"))
    put("handle_copy", span_ms(from_rebuild, "sync_handles", "async_handles", "val_handles", "dur_handles"))
    put("cache_read", span_ms(from_rebuild, "cache"))
    for name in ENDS_AT_CACHE_E:
        put(name, span_ms(from_rebuild, name))
    put("sync_build", span_ms(from_rebuild, "sync_build"))
    reads = sync_reads(from_rebuild, main_thread)
    if reads:
        metrics["sync_reads"] = sum(reads)
        metrics["sync_queries"] = len(reads)
    put("sync_whole", span_ms(from_rebuild, "sync"))
    put("sync_restore", span_ms(from_rebuild, "sync_restore"))
    put("open_restore", span_ms(from_rebuild, "open_restore"))
    put("durations", span_ms(from_rebuild, "dur_walk"))
    put("apply", span_ms(from_rebuild, "apply"))
    put("apply_filter", span_ms(from_rebuild, "apply_filter"))
    put("apply_pad", span_ms(from_rebuild, "apply_pad"))
    put("apply_cache", span_ms(from_rebuild, "apply_cache"))
    put("rebuild_rest", span_ms(from_rebuild, "sel_sync", "playing", "reload"))
    note_anchor_drift(trial, from_rebuild)
    trial.store = Counter(e.a for e in from_rebuild if e.name == "art_store_e" and e.b == 0)
    put("art_store", span_ms(from_rebuild, "art_store"))
    expected_art = fields.get("expect_art")
    misses = trial.store[STORE_MISS]
    hits = trial.store[STORE_IMAGE] + trial.store[STORE_NO_ART]
    if expected_art == "hit" and misses:
        trial.flags.append("art store: %d misses in view, label hit" % misses)
    if expected_art == "miss" and hits:
        trial.flags.append("art store: %d hits in view, label miss" % hits)
    if trial.store[STORE_CORRUPT]:
        trial.flags.append("art store: %d corrupt files in view" % trial.store[STORE_CORRUPT])
    if trial.host_cut:
        return  # all of the first rebuild is in; what follows is cut off wherever the switch fell
    put("restore_deferred", span_ms(from_rebuild, "restore_deferred"))
    put("background_wait", span_ms(from_rebuild, "cont_wait", "async_wait"))
    put("background_build", span_ms(from_rebuild, "cont_build", "async_build", "val_build"))
    # A clean hit (S21) takes no list and starts no validation, so both are 0 there, not no number. Only on
    # that completion, which no label from before has.
    if trial.completion == "clean":
        for metric in ("handle_copy", "background_build"):
            metrics.setdefault(metric, 0.0)
    put("hop_back", span_ms(from_rebuild, "cont_hop", "async_hop", "val_main"))
    put("merge", span_ms(from_rebuild, "cont_merge", "async_apply"))
    put("after_merge", span_ms(from_rebuild, "cont_anchor", "cont_save", "cont_dur", "cont_reload",
                               "async_dur", "async_reload"))
    put("art_manager", span_ms(from_rebuild, "art_mgr"))
    put("art_manager_over", span_ms(from_rebuild, "art_mgr_over"))
    metrics["art_requests"] = sum(1 for e in events if e.name == "art_req")
    metrics["art_requests_over"] = sum(1 for e in events if e.name == "art_req_over")
    metrics["art_aborts"] = sum(1 for e in events if e.name == "art_abort")
    answers = [e.t for e in from_rebuild if e.name == "art_done"]
    if answers:
        metrics["art_answered"] = since_origin(max(answers))


def first_paint_parts(launch, events, origin, first_t):
    """Where a cold trial's first paint went on main, from loadView to the end of its draw (X2): the rebuild, the draws
    outside it, and the other measured spans outside both, each instant once. Unaccounted is what no measured span covers,
    so the three and it add up to the first paint."""
    main_thread = launch.main_thread

    def on_main(names):
        return [(begin.t, end.t) for name in names for begin, end in spans_of(events, name)
                if begin.thread == main_thread and end.thread == main_thread]

    measured = [name for name in span_names(events) if name not in GAP_SPANS and name not in FIELDS_SPANS]
    left = [[origin, first_t]]
    parts = {}
    for metric, names in (("pre_rebuild", ["rebuild"]), ("pre_draws", ["draw"]), ("pre_other", measured)):
        taken, left = take_intervals(left, merged_intervals(on_main(names), origin, first_t))
        parts[metric] = taken / 1e6
    return parts


def note_anchor_drift(trial, events):
    """The trial's largest anchor drift at a correction, signed, in px (D21), and a flag for anything but the exit's 0.00.
    A label from before has no anchor_drift, and no number."""
    drifts = [e for e in events if e.name == "anchor_drift"]
    if not drifts:
        return
    measured = [e for e in drifts if e.a != ANCHOR_DRIFT_NO_ROW]
    if len(measured) < len(drifts):
        trial.flags.append("a correction's anchor track had no row after it: %d of %d" % (len(drifts) - len(measured), len(drifts)))
    if not measured:
        return
    worst = max(measured, key=lambda e: abs(e.a))
    trial.metrics["anchor_drift"] = worst.a / 100.0
    if abs(worst.a / 100.0) > ANCHOR_DRIFT_EXIT:
        trial.flags.append("the anchor moved %.2f px at %s correction%s, where the exit is %.2f" % (
            worst.a / 100.0, CORRECTION_KINDS.get(worst.b, "a"), ", one that waited for the knob" if worst.c == 1 else "",
            ANCHOR_DRIFT_EXIT))


def fmt_drift(values):
    """The largest by size, with its sign, and FLAG on anything but the exit's."""
    if not values:
        return "-"
    worst = max(values, key=abs)
    return "%.2f%s" % (worst + 0.0, "" if abs(worst) <= ANCHOR_DRIFT_EXIT else " FLAG")


def sync_reads(events, main_thread):
    """The tracks each query on main read inside the first sync_build: a window's, and before S18 a prefix's. A label
    from before query_called (S16's lows) has none, and no row."""
    begin = next((e for e in events if e.name == "sync_build_b"), None)
    if begin is None:
        return []
    end = next((e for e in events if e.name == "sync_build_e" and e.t >= begin.t), None)
    if end is None:
        return []
    return [e.c for e in events if e.name == "query_called" and e.thread == main_thread and begin.t <= e.t <= end.t]


def lands_at(first, focus):
    """Whether a first paint is where a list with no anchor lands: the focus in view, or the top with no focus. By
    rows, as a track is at most one, and centered it has that many on either side of it. So not whether it stays there:
    that's the moved rows, where a trial has a second draw."""
    if focus < 0:
        return first["top"] == 0
    return first["top"] <= focus <= first["top"] + first["last_row"] - first["first_row"] + 1


def same_place(record, other):
    return record.get("top") == other.get("top") and record.get("offset") == other.get("offset")


def last_step_to_art(trial, events, records, past_end, end, shows):
    """From the last step until the screen shows all its art, or None if it never does. It can be done
    already: the last step's draw comes before flick_e, and a screen that's all in memory has nothing more
    to come. A scroll only draws the strip it brings in, so no draw need ever be of the whole view. With
    draw_r4, a draw past the trial's end only counts where the trial's own leave it open, as it can be of
    anything by then. With none, a full draw with no placeholder past the end counts first."""
    before = [r for r in records if r["t"] < end.t]
    after = [r for r in records if r["t"] >= end.t]
    if before and "art_rects" in before[-1] and shows(before[-1]):
        # The final screen, unless a draw after it is at another place: that's the last step's own strip.
        if not after or (same_place(before[-1], after[0]) and shows(after[0])):
            return 0.0
    art = first_where(after + past_end, shows)
    if art is not None:
        return (art["t"] - end.t) / 1e6
    if records and "art_rects" in records[-1]:
        return None
    # With no draw_r4 this goes by what the old build did: a placeholder on the final screen is a key in
    # view, and that key's answer is an art_done and then a full draw. No such draw came, so if nothing
    # was left waiting at the end and no answer came after the last step, none was on the final screen.
    if (trial.end_fields.get("status") == "settled" and trial.end_fields.get("art_pending") == "0"
            and all(r["placeholders"] == 0 for r in after)
            and not any(e.name == "art_done" and e.t >= end.t for e in events)):
        return (after[-1]["t"] - end.t) / 1e6 if after else 0.0
    return None


def analyse_flick(launch, trial, events):
    """What art did while the list moved. Times from the last step, counts over the whole trial."""
    metrics = trial.metrics
    status = trial.end_fields.get("status")
    if status is None:
        trial.flags.append("unfinished")
    elif status != "settled":
        trial.flags.append(status)
    if trial.end_fields.get("active_ok") == "0":
        trial.flags.append("another playlist was active")
    begin = next((e for e in events if e.name == "flick_b"), None)
    end = next((e for e in events if e.name == "flick_e"), None)
    if begin is None or end is None:
        trial.flags.append("no flick_b or flick_e")
        return
    metrics["flick_ms"] = (end.t - begin.t) / 1e6
    records = draw_records(events, launch.main_thread)
    if records:
        metrics["flick_draw_longest"] = max(r["t"] - r["begin"] for r in records) / 1e6
    # Visible art's rule, cut label and all, on the screen it ends at: it went past others on its way there.
    volume_cut = launch.done.get("volume_bookmarks") == "0"
    final_screen = [r for r in records if same_place(r, records[-1])]
    if not volume_cut or drew_a_cover(final_screen, events):
        flick_art = last_step_to_art(trial, events, records, past_end_draw(launch, trial), end,
                                     lambda r: shows_all_art_given(r, volume_cut))
        if flick_art is None:
            trial.flags.append(NEVER_ALL_ART)
        else:
            metrics["flick_art"] = flick_art
    metrics["art_requests"] = sum(1 for e in events if e.name == "art_req")
    metrics["art_requests_over"] = sum(1 for e in events if e.name == "art_req_over")
    metrics["art_aborts"] = sum(1 for e in events if e.name == "art_abort")
    draws = to_int(trial.end_fields.get("draws"))
    if draws is not None:
        metrics["flick_draws"] = draws
    trial.mark_us = [(end_e.t - begin_e.t) / 1e3 for begin_e, end_e in spans_of(events, "art_mark")]


def analyse_edits(launch, trial, events):
    """Each step of an edits trial: from its edit to the first draw that comes after the flush taking it, the main
    thread's part of that (the flush's delta, a lookup's answer), what its spans read, and whether the whole list was
    read, by a rebuild or by as many tracks as the list has. Nothing in the timing tables."""
    status = trial.end_fields.get("status")
    if status is None:
        trial.flags.append("unfinished")
    elif status != "settled":
        trial.flags.append("a step timed out")
    if trial.end_fields.get("active_ok") == "0":
        trial.flags.append("another playlist was active")
    skipped = to_int(trial.end_fields.get("skipped"), 0)
    if skipped:
        trial.flags.append("%d steps skipped" % skipped)
    begins = [e for e in events if e.name == "edit_b"]
    if not begins:
        trial.flags.append("no edit_b")
    for position, begin in enumerate(begins):
        later = begins[position + 1].t if position + 1 < len(begins) else (trial.end_t or float("inf"))
        end = next((e for e in events if e.name == "edit_e" and begin.t < e.t <= later and e.a == begin.a), None)
        high = end.t if end else later
        window = [e for e in events if begin.t <= e.t <= high]
        step = {"step": begin.a, "count": begin.c, "settled": end is not None and end.b == 1}
        flush = next((e for e in window if e.name in FLUSH_MARKS), None)
        if flush is not None:
            step["to_flush"] = (flush.t - begin.t) / 1e6
            draws = [r for r in draw_records(window, launch.main_thread) if r["begin"] >= flush.t]
            if draws:
                step["to_draw"] = (draws[0]["t"] - begin.t) / 1e6
        main_ms = span_ms(window, "delta", "find_hop")
        if main_ms is not None:
            step["main"] = main_ms
            step["parts"] = edit_parts(window, main_ms)
            handles = [e for e in window if e.name == "delta_handles_e"]
            step["patched"] = (sum(1 for e in handles if e.a == HANDLES_PATCHED), len(handles))
            # FX4: a whole copy because the list held wasn't the playlist's where the host looked: an edit no flush brought.
            step["mismatched"] = sum(1 for e in handles if e.a == HANDLES_MISMATCH)
        paths = [e.a for e in window if e.name == "delta_e"]
        if paths:
            step["path"] = DELTA_PATHS.get(paths[-1], "path %d" % paths[-1])
        drifts = [e for e in window if e.name == "anchor_drift"]
        if drifts:
            # A tag update's span is a correction, inline or off main, and marks its drift (D21, FX4).
            worst = max(drifts, key=lambda e: float("inf") if e.a == ANCHOR_DRIFT_NO_ROW else abs(e.a))
            step["drift"] = None if worst.a == ANCHOR_DRIFT_NO_ROW else worst.a / 100.0
            step["drift_kind"] = worst.b
        step["reads"] = sum(e.c for e in window if e.name == "query_called")
        step["queries"] = sum(1 for e in window if e.name == "query_called")
        step["rebuilds"] = sum(1 for e in window if e.name == "rebuild_b")
        step["whole"] = step["rebuilds"] > 0 or (begin.c > 0 and step["reads"] >= begin.c)
        finder = [e for e in window if e.name in FINDER_MARKS]
        if finder:
            step["finder"] = finder_words(finder)
        name = EDIT_STEPS.get(begin.a, "step %d" % begin.a)
        if any(e.name == "finder_exit" and e.a in FINDER_ACTED for e in finder):
            trial.flags.append("%s: the Finder-open override acted on the list under the trial" % name)
        if begin.a in FULL_REPLACE_STEPS:
            step["count_after"] = end.c if end is not None else None
            if flush is not None:
                analyse_replace(launch, step, window, begin, flush)
            if begin.a in JUDGED_REPLACES:
                trial.flags.extend("%s: %s" % (name, problem) for problem in replace_problems(step))
        if begin.a in BROWSER_SHOWS:
            step.update(main_blocks(launch, window, begin.t))
            step.update(band_reads(launch, window))
            split = flush_parts(launch, window, begin.t)
            if split is not None:
                step["flush_parts"] = split
        if not step["settled"]:
            trial.flags.append("%s: %s" % (name, "timed out" if end is not None else "no edit_e"))
        if flush is None:
            trial.flags.append("%s: no flush took it" % name)
        elif "to_draw" not in step:
            trial.flags.append("%s: no draw after its flush" % name)
        if step["whole"] and begin.a not in FULL_REPLACE_STEPS:
            trial.flags.append("%s: the whole list was read (%d tracks, %d rebuilds)" % (name, step["reads"], step["rebuilds"]))
        if step.get("mismatched"):
            trial.flags.append("%s: the list held wasn't the playlist's where it was checked, %d of %d times: an edit no flush "
                               "brought" % (name, step["mismatched"], step["patched"][1]))
        if "drift" in step and step["drift"] != ANCHOR_DRIFT_EXIT:
            moved = "had no row after it" if step["drift"] is None else "moved %.2f px" % step["drift"]
            trial.flags.append("%s: the anchor %s at %s correction, where the exit is %.2f" % (
                name, moved, CORRECTION_KINDS.get(step["drift_kind"], "a"), ANCHOR_DRIFT_EXIT))
        trial.edit_steps.append(step)
    trial.flags.extend(put_back_problems(launch, trial, begins))


def finder_words(marks):
    """What the Finder-open policy did, in words, from its marks in order (BT1): each clear that reached the detector, armed
    or not, each add that used one up, a Finder open's replace or not, and how the override ended."""
    words = []
    for e in marks:
        if e.name == "finder_arm":
            words.append("armed" if e.a == 1 else "not armed")
        elif e.name == "finder_detect":
            words.append("detected" if e.a == 1 else "not a Finder open")
        else:
            exit_words = FINDER_EXITS.get(e.a, "exit %d" % e.a)
            if e.a == FINDER_LOCKED and e.c == 1:
                exit_words = "refused: the target is locked"
            words.append("%s (%s)" % (exit_words, FINDER_MODES.get(e.b, "mode %d" % e.b)))
    return ", ".join(words)


def analyse_replace(launch, step, window, begin, flush):
    """A full replace's readings (X1), from its flush on: the first draw whose rows in view are grouped, by the timing
    tables' rule, the whole list's groups_complete, where it landed, whether a row in view moved after that draw, and the
    path it took."""
    records = [r for r in draw_records(window, launch.main_thread) if r["begin"] >= flush.t and r["flags"] & DRAW_WINDOW_VISIBLE]
    grouped = first_where(records, lambda r: r["groups"] > 0 and 0 <= r["top"] < r["detected_upto"]
                          and not r["flags"] & DRAW_ESTIMATED_IN_VIEW)
    if grouped is not None:
        step["to_grouped"] = (grouped["t"] - begin.t) / 1e6
        step["landed"] = grouped["top"]
        after = [r for r in records if r["t"] > grouped["t"]]
        step["moved_rows"] = max((abs(r["top"] - grouped["top"]) for r in after), default=0)
        step["moved_px"] = max((abs(r["offset"] - grouped["offset"]) for r in after if r["top"] == grouped["top"]), default=0.0)
    complete = next((e for e in window if e.name == "groups_complete" and e.t >= flush.t), None)
    if complete is not None:
        step["to_whole"] = (complete.t - begin.t) / 1e6
        step["completion"] = COMPLETION_PATHS.get(complete.a, "path %d" % complete.a)
    step["replace_path"] = replace_path(window, flush, step)


def replace_path(window, flush, step):
    """What the panel did with a full replace, in words: planRefresh's kind, what the flush did, what the open that
    followed put up, and what finished the whole list."""
    parts = []
    plans = [e.a for e in window if e.name == "delta_plan_e" and e.t >= flush.t]
    if plans:
        parts.append(PLAN_KINDS.get(plans[0], "plan %d" % plans[0]))
    paths = [e.a for e in window if e.name == "delta_e" and e.t >= flush.t]
    if paths:
        parts.append(DELTA_PATHS.get(paths[0], "path %d" % paths[0]))
    sync = next((e for e in window if e.name == "sync_e" and e.t >= flush.t), None)
    validated = any(e.name in ("val_handles_b", "val_bg_b", "val_main_b") for e in window if e.t >= flush.t)
    if sync is not None:
        parts.append("a window to track %d of %d" % (sync.a, sync.c) +
                     (", at row %d" % step["landed"] if "landed" in step else ""))
    elif validated:
        parts.append("the old layout kept and checked")
    if "completion" in step:
        parts.append("then the whole list (%s)" % step["completion"])
    return ", ".join(parts) if parts else "-"


# What the panel does on main for a Show (W18), span by span: the flush's delta and the open inside it, and each later hop's
# answer and its commit, merged where they nest or overlap, each merged run a block. p7-design section 6 item 3 holds every
# such block of the 200k Show to 16 ms. The Show itself (the router's undo point, clear, add and origin, with the host's
# callbacks) is "# browser_show"'s show_us, and the draws are the flick's (item 4): neither is in them. From W18b the role
# band's read (band) is in them too: the open's nests inside the delta, and the flush's own after it is a block of its own.
MAIN_WORK_SPANS = ("delta", "rebuild", "sync", "cont_hop", "val_main", "span_hop", "find_hop", "async_hop", "bld_hop",
                   "job_compile", "restore_deferred", "apply", "reload", "dur_walk", "out_save", "frame_cb", "band")
BROWSER_MAIN_TARGET_MS = 16.0
FLICK_DRAW_TARGET_MS = 16.7
FORK_TARGET_MS = 50.0


def main_blocks(launch, window, low):
    """The panel's work on main from low on, as merged blocks of MAIN_WORK_SPANS: the longest in ms, how many, their sum."""
    intervals = []
    for name in MAIN_WORK_SPANS:
        for begin, end in spans_of(window, name):
            if begin.thread == launch.main_thread and end.thread == launch.main_thread and begin.t >= low:
                intervals.append((begin.t, end.t))
    blocks = merged_intervals(intervals, low, float("inf"))
    if not blocks:
        return {}
    lengths = [stop - start for start, stop in blocks]
    return {"main_longest": max(lengths) / 1e6, "main_blocks": len(blocks), "main_sum": sum(lengths) / 1e6}


def band_reads(launch, window):
    """A Show's role band reads on main (W18b): how many, the order hashes over the list in them (band_hash), and their ms."""
    bands = [(b, e) for b, e in spans_of(window, "band") if b.thread == launch.main_thread]
    hashes = [(b, e) for b, e in spans_of(window, "band_hash") if b.thread == launch.main_thread]
    return {"band_checks": len(bands), "band_hashes": len(hashes),
            "band_ms": sum(e.t - b.t for b, e in bands) / 1e6, "band_hash_ms": sum(e.t - b.t for b, e in hashes) / 1e6}


def flush_parts(launch, window, low):
    """The first flush on main from low on (cb_flush), in parts (W18b): its delta, its draws outside the delta, its band
    reads outside the delta, and the rest. Each part outside the delta is counted once: the open's band read nests inside
    the delta, and taking it off again would count it twice. None with no flush."""
    flushes = [(b, e) for b, e in spans_of(window, "cb_flush") if b.thread == launch.main_thread and b.t >= low]
    if not flushes:
        return None
    start, stop = flushes[0][0].t, flushes[0][1].t

    def within(name):
        return [(b.t, e.t) for b, e in spans_of(window, name) if b.thread == launch.main_thread]

    deltas = merged_intervals(within("delta"), start, stop)
    draws = [(r["begin"], r["t"]) for r in draw_records(window, launch.main_thread)]

    def outside_delta(intervals):
        kept = []
        for a, b in merged_intervals(intervals, start, stop):
            pieces = [(a, b)]
            for d0, d1 in deltas:
                pieces = [piece for p0, p1 in pieces for piece in ((p0, min(p1, d0)), (max(p0, d1), p1)) if piece[0] < piece[1]]
            kept.extend(pieces)
        return kept

    draw_out = outside_delta(draws)
    band_out = outside_delta(within("band"))
    covered = merged_intervals([tuple(i) for i in deltas] + draw_out + band_out, start, stop)

    def total(intervals):
        return sum(b - a for a, b in intervals) / 1e6

    return {"flush": (stop - start) / 1e6, "delta": total(deltas), "draws": total(draw_out), "band": total(band_out),
            "rest": (stop - start) / 1e6 - total(covered)}


def replace_problems(step):
    """What D11's target says of a full replace: grouped in view in under 50 ms, and nothing in view moving after."""
    problems = []
    if "to_grouped" not in step:
        problems.append("no draw after its flush with the rows in view grouped")
    elif step["to_grouped"] >= REPLACE_TARGET_MS:
        problems.append("the rows in view were grouped %.1f ms after the edit, over D11's %d ms" % (step["to_grouped"], REPLACE_TARGET_MS))
    if step.get("moved_rows") or step.get("moved_px", 0.0) > ANCHOR_TOLERANCE_PX:
        problems.append("rows in view moved after the first grouped draw: %d rows, %.2f px" % (step["moved_rows"], step["moved_px"]))
    if "to_whole" not in step:
        problems.append("the whole list never signalled grouped")
    return problems


def plan_trial(launch, trial):
    """The plan's own spec for a trial, by its index, or an empty one."""
    trials = launch.plan.get("trials") if isinstance(launch.plan, dict) else None
    if isinstance(trials, list) and 0 <= trial.index < len(trials) and isinstance(trials[trial.index], dict):
        return trials[trial.index]
    return {}


def put_back_problems(launch, trial, begins):
    """Whether an edits trial put its list back as it was after the full replace (X1), and asked for one if its plan did.
    The bound edits (W2) put back after each of their three replaces, and each put back is held the same way."""
    replaces = sum(1 for b in begins if b.a in REPLACES)
    if not replaces:
        # A probe from X1 on counts the replace and its put back among its steps, made or skipped; one from before has 5.
        if "replace_with" in plan_trial(launch, trial) and 0 < to_int(trial.end_fields.get("steps"), 0) <= 5:
            return ["the plan asked for a full replace, and the probe has no such step: a build from before X1"]
        return []
    put_backs = trial.put_backs or ([trial.put_back] if trial.put_back else [])
    if len(put_backs) < replaces:
        return ["no word that the list was put back after the full replace" +
                ("" if replaces == 1 else " (%d of %d replaces)" % (replaces - len(put_backs), replaces))]
    problems = []
    for number, fields in enumerate(put_backs, 1):
        which = "" if len(put_backs) == 1 else " (put back %d of %d)" % (number, len(put_backs))
        if fields.get("same") != "1":
            problems.append("the list wasn't put back as it was after the full replace%s%s" % (
                ": " + fields["error"] if fields.get("error") else "", which))
        if fields.get("timed") == "0":
            problems.append("the list was put back on the way out, not as a step" + which)
        if "at_start" in fields and fields.get("at_start") != "1":
            problems.append("the view wasn't back where the full replace found it: top %s at %s px, from %s at %s%s" % (
                fields.get("top", "?"), fields.get("offset", "?"), fields.get("top_before", "?"),
                fields.get("offset_before", "?"), which))
        if "focus_same" in fields and fields.get("focus_same") != "1":
            problems.append("the focus wasn't put back after the full replace" + which)
    return problems


# The parts of a flush on main that edit_parts splits it into, in the order the split table shows them (E1).
EDIT_PARTS = ("plan", "list", "compile", "read", "splice", "print", "push", "model", "store", "finish", "rest")


def edit_parts(window, main_ms):
    """What an edits step's time on main went on, in ms, from the spans inside its delta and find_hop (E1). plan is
    planRefresh, list the list taken again, compile, read and print an inline span's patterns, its queries and its
    fingerprint, splice the rest of that span: what it makes of what it read. push is the layout to the view, model the
    part of it that rebuilds the model's caches, store the layout and position put in the store, finish the edit's
    refresh after its layout. rest is the flush's time outside all of those but model, which is inside push. A label
    from before E1 has no plan, compile, print, store or finish, so its rest holds them."""
    outer = spans_of(window, "delta") + spans_of(window, "find_hop")

    def inside(name):
        return [(b, e) for b, e in spans_of(window, name) if any(ob.t <= b.t and e.t <= oe.t for ob, oe in outer)]

    def total(pairs):
        return sum((e.t - b.t) / 1e6 for b, e in pairs)

    parts = {"plan": total(inside("delta_plan")), "list": total(inside("delta_handles")),
             "push": total(inside("apply")), "model": total(inside("apply_cache")),
             "store": total(inside("delta_store")), "finish": total(inside("delta_finish"))}
    compile_ms = read_ms = print_ms = splice_ms = 0.0
    for begin, end in inside("span_sync"):
        within = [e for e in window if begin.t <= e.t <= end.t]
        span_compile = total(spans_of(within, "span_compile"))
        span_print = total(spans_of(within, "span_print"))
        calls = [e for e in within if e.name == "query_called"]
        span_read = sum((next((r.t for r in within if r.name == "query_returned" and r.a == c.a and r.t >= c.t), c.t) - c.t)
                        / 1e6 for c in calls)
        compile_ms += span_compile
        print_ms += span_print
        read_ms += span_read
        splice_ms += max(0.0, (end.t - begin.t) / 1e6 - span_compile - span_print - span_read)
    parts.update({"compile": compile_ms, "read": read_ms, "print": print_ms, "splice": splice_ms})
    shown = sum(parts[name] for name in EDIT_PARTS if name not in ("model", "rest"))
    parts["rest"] = max(0.0, main_ms - shown)
    return parts


def analyse_return(launch, trial, events):
    """What's on the layer after the list has come back to rows it left. A trial with no draw after the
    return is the point of it, so what the art rects show comes from the end line, which reads what the
    draws so far have painted. Everything else about the return comes from the events after ret_back."""
    metrics, fields = trial.metrics, trial.end_fields
    status = fields.get("status")
    if status is None:
        trial.flags.append("unfinished")
    elif status != "settled":
        trial.flags.append(status)
    if fields.get("away_status") not in (None, "settled"):
        trial.flags.append("the loads out while it was away never came back, so it returned with them out")
    if fields.get("active_ok") == "0":
        trial.flags.append("another playlist was active")
    if fields.get("back_ok") == "0":
        trial.flags.append("it didn't land back on R exactly")
    begin = next((e for e in events if e.name == "ret_b"), None)
    left = next((e for e in events if e.name == "ret_left"), None)
    back = next((e for e in events if e.name == "ret_back"), None)
    if begin is None or left is None or back is None:
        trial.flags.append("no ret_b, ret_left or ret_back")
        return

    reasons = Counter(e.name for e in events if e.t >= begin.t and e.name in REDRAWS_WHOLE_VIEW)
    if reasons:
        trial.perturbed = True
        trial.flags.append("perturbed, so its draws say nothing about a return: " +
                           ", ".join("%s %d" % item for item in sorted(reasons.items())))

    for metric in ("rects", "covers", "no_art", "stale", "unanswered", "rects_at_r", "held_at_r", "landed",
                   "landed_no_art", "no_answer"):
        value = to_int(fields.get(metric))
        if value is not None:
            metrics["return_" + metric] = value
    if metrics.get("return_rects_at_r", 0) == 0:
        trial.flags.append("no art rect in view at R, so this says nothing")
    if metrics.get("return_held_at_r", 0) > 0:
        trial.flags.append("%d of R's covers were in memory when it left, so R wasn't new" % metrics["return_held_at_r"])
    hits = sum(1 for e in events if begin.t <= e.t <= left.t and e.name == "art_store_e" and e.a == STORE_IMAGE and e.b == 0)
    if hits:
        trial.flags.append("%d of R's covers came from the store before it left, so R wasn't new: this label needs --no-art-store" % hits)
    if metrics.get("return_stale", 0) > 0:
        trial.flags.append("%d art rects left on a placeholder with a cover in memory" % metrics["return_stale"])
    if metrics.get("return_unanswered", 0) > 0:
        trial.flags.append("%d art rects left on a placeholder that nothing has asked a cover for" % metrics["return_unanswered"])

    # A plan is what asks, so one after the return is what shows that what was withdrawn is asked for again. Its
    # counts are keys with no answer, which takes in R's overscan, withdrawn whatever became of the covers in view.
    plans = [e for e in events if e.t >= back.t and e.name == "art_plan_e"]
    metrics["return_plans"] = len(plans)
    if not plans:
        trial.flags.append("no plan after the return, so nothing withdrawn was asked for again")
    else:
        metrics["return_asked_view"], metrics["return_asked_over"] = plans[0].a, plans[0].b
        if plans[0].a + plans[0].b == 0:
            trial.flags.append("the plan after the return had nothing to ask for, so this says nothing about what was withdrawn")

    records = [r for r in draw_records(events, launch.main_thread) if r["t"] >= back.t]
    metrics["return_draws"] = len(records)
    metrics["return_full_draws"] = sum(1 for r in records if r["flags"] & DRAW_FULL_VISIBLE)
    if records:
        metrics["return_draw_longest"] = max(r["t"] - r["begin"] for r in records) / 1e6
    art = first_where(records, shows_all_art)
    if art is not None:
        metrics["return_art"] = (art["t"] - back.t) / 1e6
    metrics["art_requests"] = sum(1 for e in events if e.t >= back.t and e.name == "art_req")
    for png in launch.return_pngs:
        if png.get("status") != "ok":
            trial.flags.append("no picture of the window: " + png.get("reason", "unknown"))


def is_settle_wait(trial):
    """A flick that goes nowhere, which is how a --return waits for overscan before it starts. No measure of anything."""
    return trial.fields.get("kind") == "flick" and trial.fields.get("visit") == "settle"


def analyse_launch(launch):
    for trial in launch.trials:
        trial.screen = screen_short(launch)
    if launch.sampled:
        return  # in no number, so nothing to work out
    trials = launch.trials
    for position, trial in enumerate(trials):
        kind = trial.fields.get("kind")
        if kind not in ("cold", "switch", "flick", "return", "edits") or is_settle_wait(trial):
            continue
        if kind == "cold":
            low = 0
        else:
            low = trial.begin_t if trial.begin_t is not None else 0
        later = [t.begin_t for t in trials[position + 1:] if t.begin_t is not None]
        next_begin = later[0] if later else float("inf")
        high = trial.end_t if trial.end_t is not None else next_begin
        window = [e for e in launch.events if low <= e.t <= high]
        if trial.end_t is not None:
            for event in launch.events:
                if event.t > trial.end_t:
                    if event.t >= next_begin or event.name == "rebuild_b":
                        break
                    trial.after_end.append(event)
        if kind == "flick":
            analyse_flick(launch, trial, window)
        elif kind == "edits":
            analyse_edits(launch, trial, window)
        elif kind == "return":
            analyse_return(launch, trial, window)
        else:
            analyse_trial(launch, trial, window)


def column_of(launch, trial):
    kind = trial.fields.get("kind")
    if kind == "cold":
        return "cold OS" if launch.phase == "os" else "cold app"
    if kind == "switch":
        return "first visit" if trial.fields.get("visit") == "first" else "revisit"
    return None


def order_key(value, order):
    return (order.index(value) if value in order else len(order), value)


def fmt_ms(values):
    if not values:
        return "-"
    return "%.1f / %.1f" % (statistics.median(values), min(values))


def fmt_count(values):
    if not values:
        return "-"
    median = statistics.median(values)
    return ("%d" % median) if float(median).is_integer() else ("%.1f" % median)


def fmt_most(values):
    return "%g" % max(values) if values else "-"


def fmt_tally(values):
    if not values:
        return "-"
    return ", ".join("%s %d" % item for item in sorted(Counter(values).items()))


def cache_cell(trials):
    """Hit and miss counts against the cell's labels, with FLAG on a mismatch. The label any is never flagged."""
    if not trials:
        return "-"
    tally = fmt_tally([t.cache or "none" for t in trials])
    labels = sorted({t.fields.get("expect", "-") for t in trials})
    mismatch = any(t.cache and t.fields.get("expect") in ("hit", "miss") and t.cache != t.fields.get("expect")
                   for t in trials)
    return "%s (label %s)%s" % (tally, "/".join(labels), " FLAG" if mismatch else "")


def screen_cell(trials):
    """Which screens a cell's samples were on, with how many each (X1)."""
    if not trials:
        return "-"
    tally = Counter(t.screen or "not recorded" for t in trials)
    return "; ".join("%s (%d)" % (name, tally[name]) for name in sorted(tally, key=lambda name: (-tally[name], name)))


def table_rows(cells, screens=False):
    """cells: column name -> list of Trial. Returns the table's lines. screens: a Screen row, for a label that mixed them."""

    def by_column(render):
        return [render(cells.get(column, [])) for column in COLUMNS]

    def metric_values(trials, metric):
        return [t.metrics[metric] for t in trials if metric in t.metrics]

    def cut_off(trials, metric):
        return [t for t in trials if (t.host_cut or t.off_target) and metric not in t.metrics]

    def time_cell(trials, metric):
        values = metric_values(trials, metric)
        missing = cut_off(trials, metric) if metric in CUT_OFF_METRICS else []
        if missing and not values:
            return "n/a"
        # A trial that asked for no art has no answer, and that's most revisits.
        if missing or (metric == "art_answered" and values and len(values) < len(trials)):
            return "%s (%d of %d)" % (fmt_ms(values), len(values), len(trials))
        return fmt_ms(values)

    def most_cell(trials, metric):
        values = metric_values(trials, metric)
        missing = cut_off(trials, metric)
        if missing and not values:
            return "n/a"
        if missing:
            return "%s (%d of %d)" % (fmt_most(values), len(values), len(trials))
        return fmt_most(values)

    def completion_cell(trials):
        completions = [t.completion for t in trials if t.completion]
        if not completions and any(t.host_cut or t.off_target for t in trials):
            return "n/a"
        return fmt_tally(completions)

    def cold_only(test):
        def render(trials):
            cold = [t for t in trials if t.fields.get("kind") == "cold"]
            return "%d of %d" % (sum(1 for t in cold if test(t)), len(cold)) if cold else "-"
        return render

    def freshness_cell(trials):
        return fmt_tally([t.freshness for t in trials if t.freshness])

    def store_cell(trials):
        total = Counter()
        for t in trials:
            total.update(t.store)
        if not total:
            return "-"
        tally = ", ".join("%s %d" % (name, total[code]) for code, name in STORE_NAMES if total[code])
        labels = sorted({t.fields.get("expect_art", "-") for t in trials})
        mismatch = any(flag.startswith("art store:") for t in trials for flag in t.flags)
        return "%s (label %s)%s" % (tally, "/".join(labels), " FLAG" if mismatch else "")

    def of_total(test):
        def render(trials):
            return "%d of %d" % (sum(1 for t in trials if test(t)), len(trials)) if trials else "-"
        return render

    def first_at_anchor_cell(trials):
        known = [t.first_at_anchor for t in trials if t.first_at_anchor is not None]
        if not known:
            return "-"
        return "%d of %d%s" % (sum(known), len(known), "" if all(known) else " FLAG")

    def first_at_landing_cell(trials):
        known = [t.first_at_landing for t in trials if t.first_at_landing is not None]
        if not known:
            return "-"
        return "%d of %d%s" % (sum(known), len(known), "" if all(known) else " FLAG")

    lines = ["| Row | " + " | ".join(COLUMNS) + " |", "|---|" + "---|" * len(COLUMNS)]

    def add(title, values):
        lines.append("| %s | %s |" % (title, " | ".join(values)))

    add("Samples", by_column(lambda trials: str(len(trials)) if trials else "-"))
    if screens:
        add("Screen", by_column(screen_cell))
    if any(t.fields.get("kind") == "cold" for trials in cells.values() for t in trials):
        add("Host switched away", by_column(cold_only(lambda t: t.host_cut)))
        add("First rebuild elsewhere", by_column(cold_only(lambda t: t.off_target)))
    add("Cache", by_column(cache_cell))
    if any(t.freshness for trials in cells.values() for t in trials):
        add("Cache entry", by_column(freshness_cell))
    if any(t.store for trials in cells.values() for t in trials):
        add("Art store, in view", by_column(store_cell))
    add("Completion", by_column(completion_cell))
    if any(t.first_at_anchor is not None for trials in cells.values() for t in trials):
        add("First paint at the anchor", by_column(first_at_anchor_cell))
    if any(t.first_at_landing is not None for trials in cells.values() for t in trials):
        add("First paint where it lands", by_column(first_at_landing_cell))
    for title, metric in COUNT_ROWS:
        add(title, by_column(lambda trials: fmt_count(metric_values(trials, metric))))
    for title, metric in MOST_ROWS:
        add(title, by_column(lambda trials: most_cell(trials, metric)))
    if any("anchor_drift" in t.metrics for trials in cells.values() for t in trials):
        add("Anchor drift at a correction, px, largest (exit 0.00)",
            by_column(lambda trials: fmt_drift(metric_values(trials, "anchor_drift"))))
    for title, metric in COUNT_ROWS_IF_ANY:
        if any(t.metrics.get(metric) for trials in cells.values() for t in trials):
            add(title, by_column(lambda trials: fmt_count(metric_values(trials, metric))))
    for title, metric in TIME_ROWS:
        rendered = by_column(lambda trials: time_cell(trials, metric))
        if any(cell != "-" for cell in rendered):
            add(title, rendered)
    add("Perturbed", by_column(of_total(lambda t: t.perturbed)))
    add("Timed out or unfinished", by_column(of_total(lambda t: t.end_fields.get("status") != "settled")))
    add("Load average, 1 min, highest",
        by_column(lambda trials: "%.1f" % max(v for v in (t.loadavg for t in trials) if v is not None)
                  if any(t.loadavg is not None for t in trials) else "-"))
    return lines


def grid_anchor_note(cells):
    """The line under a table whose samples had a Grid anchor's item on their draws (draw_r5), or None."""
    trials = [t for column in COLUMNS for t in cells.get(column, [])]
    gridded = sum(1 for t in trials if t.grid_anchor)
    if not gridded:
        return None
    return ("In Grid, %d of %d samples: First paint at the anchor, Positioned paint, Anchor shift and Moved after the first "
            "draw go by the anchor track's own item (draw_r5), not the top track. At the anchor is that item's top where the "
            "anchor's offset puts it, within %.1f pt; a shift or move is how far the item went, in pt, with the whole tile "
            "rows of its height in it as rows. Grid's top track is the first of the top tile row's leftmost tile once the "
            "hint has lapsed (p6-design 2.4), and a new layout changes it with nothing moving." % (
                gridded, len(trials), ANCHOR_TOLERANCE_PX))


def cut_note(cells, volume_cut=False):
    """The line under a table with a cold sample the host's switch ended, or None."""
    cold = [t for column in COLD_COLUMNS for t in cells.get(column, [])]
    if not any(t.host_cut or t.off_target for t in cold):
        return None
    note = "n/a in a cold column: the host's switch or a first rebuild elsewhere left that sample without it (D46). "
    art = "the last art answer" if volume_cut else "visible art"
    if cells.get("first visit"):
        return note + "Full detection and %s for this target and anchor are in the first visit column." % art
    return note + ("Full detection and %s come from a first visit, and this table has no first visit "
                   "samples, so there is no number for them here." % art)


def heading(target, anchor, trials):
    items = sorted({t.fields.get("items") for t in trials if to_int(t.fields.get("items"), -1) >= 0}, key=int)
    indices = sorted({to_int(t.end_fields.get("anchor_index"), -2) for t in trials
                      if t.fields.get("kind") == "cold" or t.fields.get("visit") == "first"})
    indices = [i for i in indices if i >= 0]
    parts = ["## %s, anchor %s" % (target, anchor)]
    details = []
    if len(items) == 1:
        details.append("%s tracks" % items[0])
    if len(indices) == 1:
        details.append("position %d" % indices[0])
    elif indices:
        details.append("positions %d to %d" % (indices[0], indices[-1]))
    if details:
        parts.append(" (" + ", ".join(details) + ")")
    return "".join(parts)


def volume_cut_lines(launches):
    """What the report says about launches whose run copy had no volume bookmarks."""
    cut = [l for l in launches if l.done.get("volume_bookmarks") == "0"]
    if not cut:
        return []
    lines = ["Volume cut: the run copy had no volume bookmarks in %d of %d launches, so the second process "
             "couldn't reach the music volume. Set against a normal label on the same commit, the difference is "
             "the remote share. Every load here comes back with no image, so with no cover from the art store or "
             "memory a draw has no art to show, and Visible art has no number. Last art answer is what compares, "
             "and its difference holds the decode and the not-found's check of the track as well. A trial that "
             "draws covers has its Visible art as usual, which is what a cut on a primed copy is for."
             % (len(cut), len(launches))]
    trials = [t for l in cut for t in l.trials if column_of(l, t)]
    requests = sum(t.metrics.get("art_requests", 0) for t in trials)
    spent = sum(t.metrics.get("art_manager", 0) for t in trials)
    if requests:
        lines.append("Art fetched in those launches: %.1f ms over %d requests, %.2f ms each. A cover "
                     "that takes the network costs far more: if this doesn't look like failing at once, the cut "
                     "didn't hold." % (spent, requests, spent / requests))
    return lines


def store_sweep_lines(launches):
    """The art store's sweep, if a launch lasted the 30 s it takes to come. Its time on the lane: its bulk deletes aren't."""
    spans = [ms for ms in (span_ms(l.events, "art_sweep") for l in launches) if ms is not None]
    if not spans:
        return []
    return ["Art store sweep, on its lane: %d launches, %.1f ms median, %.1f ms longest." % (len(spans), statistics.median(spans), max(spans))]


def art_fetch_lines(launches):
    """What art_mgr holds, which changed at the store commit, wherever the report has a row of it."""
    if not any(span_ms(l.events, "art_mgr", "art_mgr_over") is not None for l in launches):
        return []
    return ["Art fetched is all of a load on its worker: the cover file beside the track, the host's manager, the encode for "
            "the store, the decode and, after a not-found, the check that the track is there. Before S28 (608fe26) it was "
            "the manager and the decode alone, so a row from a label before that doesn't compare with one after."]


def host_calls_out(intervals):
    """How much host-call time [low, high] holds, every interval's overlap with it summed: from a step function of how many
    are out, so a label's thousands of loads cost a sort and not a pair each."""
    points = sorted({t for interval in intervals for t in interval})
    change = Counter()
    for low, high in intervals:
        change[low] += 1
        change[high] -= 1
    levels, area_at = [], [0]
    level = 0
    for i in range(len(points) - 1):
        level += change[points[i]]
        levels.append(level)
        area_at.append(area_at[-1] + level * (points[i + 1] - points[i]))

    def area(t):
        i = bisect.bisect_right(points, t) - 1
        if i < 0:
            return 0
        if i >= len(levels):
            return area_at[-1]
        return area_at[i] + levels[i] * (t - points[i])

    return lambda low, high: area(high) - area(low)


def art_host_parts(events):
    """Each load's host part against the rest (G1), as (in flight, host ms, rest ms), for every art_mgr or art_mgr_over span
    with an art_host inside it on its thread; and how many art_host spans were a recheck's. In flight is how many host calls
    were out over the load's host part, on average and itself included: every art_host, a load's or a recheck's."""
    hosts = spans_of(events, "art_host")
    if not hosts:
        return [], 0
    by_thread = defaultdict(list)
    for begin, end in hosts:
        by_thread[begin.thread].append((begin.t, end.t))
    for intervals in by_thread.values():
        intervals.sort()
    out_over = host_calls_out([(begin.t, end.t) for begin, end in hosts])

    def inside(begin, end):
        intervals = by_thread.get(begin.thread, [])
        first = bisect.bisect_left(intervals, (begin.t,))
        return [(low, high) for low, high in intervals[first:bisect.bisect_right(intervals, (end.t, end.t))] if high <= end.t]

    rows = []
    for begin, end in spans_of(events, "art_mgr") + spans_of(events, "art_mgr_over"):
        mine = inside(begin, end)
        if not mine:
            continue
        host_ns = sum(high - low for low, high in mine)
        overlap = sum(out_over(low, high) for low, high in mine)
        rows.append((int(overlap / max(host_ns, 1) + 0.5), host_ns / 1e6, (end.t - begin.t - host_ns) / 1e6))
    rechecks = sum(len(inside(begin, end)) for begin, end in spans_of(events, "art_recheck"))
    return rows, rechecks


def art_host_lines(launches):
    """The host's part of a load against the rest, by host calls in flight (G1's art_host), over every launch of the label.
    Nothing for a label from before it."""
    rows, rechecks = [], 0
    for launch in launches:
        launch_rows, launch_rechecks = art_host_parts(launch.events)
        rows.extend(launch_rows)
        rechecks += launch_rechecks
    if not rows:
        return []
    by_count = defaultdict(list)
    for count, host_ms, rest_ms in rows:
        by_count[count].append((host_ms, rest_ms))
    parts = ["%d in flight (n=%d): host %.1f, rest %.1f" % (count, len(by_count[count]),
                                                            statistics.median(h for h, _ in by_count[count]),
                                                            statistics.median(r for _, r in by_count[count]))
             for count in sorted(by_count)]
    return ["Art loads, the host's part (art_host: the cover file and the manager, and after a not-found the check of the track) "
            "against the rest (the hash, the render and encode for the store, the decode), medians in ms by host calls in "
            "flight: %s. Rechecks' host parts left out: %d." % ("; ".join(parts), rechecks)]


def art_slots_lines(launches):
    """Which load slots ran (G1): a plan's art_slots, or the build's own."""
    given = [l.art_slots for l in launches if l.art_slots is not None]
    if not given:
        return []
    kinds = sorted({"%s at once, %s background" % (f.get("loads", "?"), f.get("background", "?")) for f in given})
    return ["Art load slots from the plans (art_slots): %s, in %d of %d launches; the rest ran the build's own."
            % (" and ".join(kinds), len(given), len(launches))]


def mount_lines(launches):
    """The mount census (K19): the music share's smbfs mounts after each launch against before it."""
    noted = [l.done.get("mounts") for l in launches if l.done.get("mounts")]
    if not noted:
        return []
    new = sum(1 for status in noted if status.startswith("new:"))
    unknown = sum(1 for status in noted if status == "unknown")
    return ["Mount census: the music share's smbfs mounts were the same after as before in %d of %d launches; a new one "
            "after %d, unknown for %d." % (noted.count("same"), len(noted), new, unknown)]


def mount_flags(launches):
    """A launch that left a mount of the music share it didn't find (K19). Nothing unmounts it."""
    return ["%s: mounts=%s, a mount of the music share that wasn't there before the launch" % (l.describe(), l.done["mounts"])
            for l in launches if l.done.get("mounts", "").startswith("new:")]


def left_out_mount_flags(out, label, launches):
    """The same for the attempts the report leaves out (BC-F): one that failed, one check_trials rejected (no measure.done),
    or one a later attempt replaced, from the mounts.status wait wrote in its folder whatever happened to it."""
    pattern = re.compile(r"%s\.([^.]+)\.r(\d+)\.([a-z]+)\.a(\d+)" % re.escape(label))
    used = {os.path.basename(l.folder) for l in launches}
    flags = []
    for name in sorted(os.listdir(out)) if out and os.path.isdir(out) else []:
        match = pattern.fullmatch(name)
        if not match or name in used:
            continue
        try:
            with open(os.path.join(out, name, "mounts.status"), encoding="utf-8") as f:
                status = f.read().strip()
        except OSError:
            continue
        if status.startswith("new:"):
            flags.append("%s r%s %s, attempt %s (left out): mounts=%s, a mount of the music share that wasn't there before "
                         "the launch" % (match.group(1), match.group(2), match.group(3), match.group(4), status))
    return flags


def quit_wait_lines(launches):
    """on_quit's wait for workers, which ends when the last one is out. Who was left is a flag."""
    waits = [ms for ms in (span_ms(l.events, "quit_wait") for l in launches) if ms is not None]
    if not waits:
        return []
    return ["The wait at quit: %d launches, %.1f ms median, %.1f ms longest." % (len(waits), statistics.median(waits), max(waits))]


def recheck_lines(launches):
    """What the background rechecks found, over every launch of the label."""
    events = [e for l in launches for e in l.events]
    rechecks = [e for e in events if e.name == "art_recheck_e"]
    if not rechecks:
        return store_sweep_lines(launches)
    same = sum(1 for e in rechecks if e.a == ANSWER_IMAGE and e.b == 1)
    other = sum(1 for e in rechecks if e.a == ANSWER_IMAGE and e.b != 1)
    spent = sum(span_ms(l.events, "art_recheck") or 0 for l in launches)
    return store_sweep_lines(launches) + ["Rechecks in these launches: %d, %.1f ms each. An image with the bytes stored %d, with other bytes %d, "
            "not found %d, failed %d, aborted %d. Other bytes on a library nobody touched mean the host's bytes "
            "aren't stable, and every recheck then rewrites its cover."
            % (len(rechecks), spent / len(rechecks), same, other,
               sum(1 for e in rechecks if e.a == ANSWER_NOT_FOUND),
               sum(1 for e in rechecks if e.a == ANSWER_FAILED),
               sum(1 for e in rechecks if e.a == ANSWER_ABORTED))]


def fmt_us(values):
    if not values:
        return "-"
    return "%.1f / %.1f" % (statistics.median(values), max(values))


# K3 (unified-search S44): what a Rows flick's longest draw stays under, with its default set and with five columns: a
# frame at 120 Hz.
ROWS_FLICK_DRAW_MS = 8.3


def rows_columns_asked(launch):
    """How many columns the launch's plan names for Rows (measure_open_path.sh --rows-columns), None for none named."""
    try:
        return len(json.loads(launch.plan["rows_columns"])["columns"])
    except (KeyError, TypeError, ValueError):
        return None


def rows_flick_lines(launches):
    """What the flicks of the launches pinned to Rows say of S44's bound, a line per target and set of columns."""
    groups = defaultdict(list)
    for launch in launches:
        pin = launch.plan.get("pin_settings")
        if not isinstance(pin, dict) or pin.get("display_style") != 1:
            continue
        for trial in launch.trials:
            if trial.fields.get("kind") != "flick" or is_settle_wait(trial) or "flick_draw_longest" not in trial.metrics:
                continue
            drawn = to_int(trial.end_fields.get("rows_columns"))
            groups[(trial.fields.get("label", "-"), rows_columns_asked(launch), drawn)].append(
                trial.metrics["flick_draw_longest"])
    lines = []
    for (target, asked, drawn), draws in sorted(groups.items(), key=lambda item: (
            order_key(item[0][0], TARGET_ORDER), item[0][1] or 0, item[0][2] or 0)):
        columns = "columns not noted" if drawn is None else "%d column%s drawn" % (drawn, "" if drawn == 1 else "s")
        if asked is not None and drawn is not None and drawn != asked:
            columns += " of %d, so this says nothing of %d" % (asked, asked)
        over = max(draws) >= ROWS_FLICK_DRAW_MS
        lines.append("- Rows, %s, %s: longest draw %.1f ms in %s, %s %g ms (S44)%s" % (
            target, columns, max(draws), "1 sample" if len(draws) == 1 else "%d samples" % len(draws),
            "NOT under" if over else "under", ROWS_FLICK_DRAW_MS,
            ": the number goes to the user" if over else ""))
    return lines + [""] if lines else []


def flick_lines(launches):
    """The flick trials' table, one row per target, or nothing if there were none."""
    targets = defaultdict(list)
    for launch in launches:
        for trial in launch.trials:
            if trial.fields.get("kind") == "flick" and not is_settle_wait(trial):
                targets[trial.fields.get("label", "-")].append(trial)
    if not targets:
        return []
    columns = (("Scrolling", "flick_ms", fmt_ms), ("Last step to all art", "flick_art", fmt_ms),
               ("Longest draw", "flick_draw_longest", fmt_ms), ("Draws", "flick_draws", fmt_count),
               ("Requests in view", "art_requests", fmt_count), ("Overscan", "art_requests_over", fmt_count),
               ("Aborted", "art_aborts", fmt_count))
    lines = ["## Flick", "",
             "The list scrolls by steps with no rebuild. Times in ms, median / min. Counts are medians, over "
             "the whole trial. Column mark is what marking the art column outside the view takes each time, in us, "
             "median / highest over all the marks in the trials.", "",
             "| Target | Samples | " + " | ".join(c[0] for c in columns) + " | Column mark |",
             "|---|---|" + "---|" * len(columns) + "---|"]
    for target in sorted(targets, key=lambda name: order_key(name, TARGET_ORDER)):
        trials = targets[target]
        cells = [render([t.metrics[metric] for t in trials if metric in t.metrics]) for _, metric, render in columns]
        marks = [us for t in trials for us in t.mark_us]
        lines.append("| %s | %d | %s | %s |" % (target, len(trials), " | ".join(cells), fmt_us(marks)))
    lines.append("")
    return lines + rows_flick_lines(launches)


def edits_lines(launches):
    """The edits trials' table, one row per target and step, or nothing if there were none."""
    rows = defaultdict(list)
    for launch in launches:
        for trial in launch.trials:
            if trial.fields.get("kind") != "edits":
                continue
            for step in trial.edit_steps:
                rows[(trial.fields.get("label", "-"), step["step"])].append(step)
    if not rows:
        return []
    lines = ["## Edits on a large list", "",
             "Each step's edit, made on main in the run copy, to the first draw after the flush that takes it, median / min in "
             "ms. On main is the flush's part on the main thread: its delta and, for a tag update, the lookup's answer. Read is "
             "the tracks its queries read, median / highest. Whole list: in how many samples a rebuild or as many tracks as "
             "the list has were read, which S20 is there to stop. Path is what the flush did, most often.", "",
             "| Target | Step | Samples | Edit to draw | Edit to flush | On main | Read | Whole list | Path |",
             "|---|---|---|---|---|---|---|---|---|"]
    for target, step in sorted(rows, key=lambda k: (order_key(k[0], TARGET_ORDER), k[1])):
        steps = rows[(target, step)]

        def times(metric):
            return fmt_ms([s[metric] for s in steps if metric in s])

        reads = [s["reads"] for s in steps]
        read_cell = "%d / %d" % (statistics.median(reads), max(reads)) if reads else "-"
        whole = sum(1 for s in steps if s["whole"])
        if step in FULL_REPLACE_STEPS:
            whole_cell = "%d of %d, as it must" % (whole, len(steps))
        else:
            whole_cell = ("FLAG %d of %d" % (whole, len(steps))) if whole else "0 of %d" % len(steps)
        paths = Counter(s["path"] for s in steps if "path" in s)
        path_cell = paths.most_common(1)[0][0] if paths else "-"
        lines.append("| %s | %s | %d | %s | %s | %s | %s | %s | %s |" % (
            target, EDIT_STEPS.get(step, "step %d" % step), len(steps), times("to_draw"), times("to_flush"), times("main"),
            read_cell, whole_cell, path_cell))
    lines.append("")
    lines.extend(edit_parts_lines(rows))
    lines.extend(replace_lines(rows, launches))
    lines.extend(finder_lines(rows))
    return lines


def finder_lines(rows):
    """The Finder-open policy's marks in each step (BT1), a row per target, step and what it did, or nothing with no full
    replace. The Browser's Shows (W18) don't count: the Browser is never the active playlist (K12), so their clear never
    reaches the detector, which only a clear of the active playlist does."""
    if not any(step in FULL_REPLACE_STEPS and step not in BROWSER_SHOWS for _, step in rows):
        return []
    keys = sorted((k for k in rows if any("finder" in s for s in rows[k])), key=lambda k: (order_key(k[0], TARGET_ORDER), k[1]))
    if not keys:
        return ["Finder-open policy (BT1): no marks in any step, so a probe from before BT1.", ""]
    lines = ["Finder-open policy (BT1), from its marks in each step. A clear of the active playlist reaches the detector, which "
             "arms if the override is on and redo was off; the add that follows is a Finder open's replace if it's at the top "
             "with redo still off; the override then ends a hop later, by the mode in the run copy. The full replace and its "
             "put back have that shape, and the trial makes no undo point, so append refuses (D125). An override that acts "
             "changes the list under the trial, and is flagged. Steps with no marks aren't listed.", "",
             "| Target | Step | What the policy did | Samples |", "|---|---|---|---|"]
    for target, step in keys:
        steps = rows[(target, step)]
        seen = Counter(s.get("finder", "no marks") for s in steps)
        for words, n in sorted(seen.items(), key=lambda item: (-item[1], item[0])):
            lines.append("| %s | %s | %s | %d of %d |" % (target, EDIT_STEPS.get(step, "step %d" % step), words, n, len(steps)))
    lines.append("")
    return lines


def replace_lines(rows, launches):
    """The full replace's table (X1), a row per target for it and for its put back, or nothing with none."""
    keys = sorted((k for k in rows if k[1] in FULL_REPLACE_STEPS), key=lambda k: (order_key(k[0], TARGET_ORDER), k[1]))
    if not keys:
        return []
    lines = ["Full replace (X1), D11's target: the visible region replaced and regrouped in under %d ms, and the whole list "
             "following with no movement. The whole list for the other fixture's tracks, then put back as it was, each as "
             "playlist_clear and playlist_add_items in one block on main, so one flush that empties and fills the list, as the "
             "host's own content swaps do. From the edit, median / min in ms: the first draw after its flush, the first whose "
             "rows in view are grouped (groups up to them and no estimated group in view, the timing tables' rule), and the "
             "whole list's groups_complete. Landed: the top row of that grouped draw; a list emptied and filled lands at its "
             "top. Moved: how far the top row went after it, in rows, and in px at the same row, the most of the samples. The "
             "put back is a full replace too, from the top of the other list, and is shown, not judged." % REPLACE_TARGET_MS, "",
             "| Target | Step | Samples | Tracks, before to after | Edit to draw | Edit to grouped draw | Edit to whole list grouped | "
             "Landed at row | Moved after it, rows / px | Path | Grouped under %d |" % REPLACE_TARGET_MS,
             "|---|---|---|---|---|---|---|---|---|---|---|"]
    for target, step in keys:
        steps = rows[(target, step)]

        def times(metric):
            return fmt_ms([s[metric] for s in steps if metric in s])

        counts = sorted({"%s to %s" % (s.get("count"), s.get("count_after") if s.get("count_after") is not None else "?")
                         for s in steps})
        landed = sorted({s["landed"] for s in steps if "landed" in s})
        moved = [s for s in steps if "moved_rows" in s]
        moved_cell = "%d / %.2f" % (max(s["moved_rows"] for s in moved), max(s["moved_px"] for s in moved)) if moved else "-"
        if moved and any(s["moved_rows"] or s["moved_px"] > ANCHOR_TOLERANCE_PX for s in moved) and step in JUDGED_REPLACES:
            moved_cell += " FLAG"
        paths = Counter(s.get("replace_path", "-") for s in steps)
        if step in JUDGED_REPLACES:
            under = sum(1 for s in steps if s.get("to_grouped", float("inf")) < REPLACE_TARGET_MS)
            verdict = "%d of %d%s" % (under, len(steps), "" if under == len(steps) else " FLAG")
        else:
            verdict = "not judged"
        lines.append("| %s | %s | %d | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            target, EDIT_STEPS[step], len(steps), ", ".join(counts), times("to_draw"), times("to_grouped"), times("to_whole"),
            ", ".join(str(row) for row in landed) or "-", moved_cell, paths.most_common(1)[0][0], verdict))
    trials = [t for l in launches for t in l.trials if t.fields.get("kind") == "edits" and
              any(s["step"] == EDIT_REPLACE for s in t.edit_steps)]
    if any(k[1] in (EDIT_UPDATE_CONTENT, EDIT_SAME_COUNT) for k in keys):
        lines.extend(["", "The bound edits (W2, --edits --bound) add two replaces on the playlist a bound panel shows while "
                      "another is active, each put back: through playlist_update_content, the host's own diff, and with as "
                      "many of the other list's tracks as it has, the count kept. Shown, not judged."])
    if any(k[1] in BROWSER_SHOWS for k in keys):
        lines.extend(["", "The Browser's Shows (W18, --browser) are the play router's Show into the Browser, which a role:browser "
                      "panel shows: its undo point, clear, add and origin in one block on main. The 10k over the 50k and the "
                      "50k over a 10k are X1's two directions and judged; the cold-tags Show, the same-count one and the 200k "
                      "are shown, and \"Browser replace and the 200k Browser\" holds them to p7-design section 6."])
    if trials:
        def all_put_back(t, field):
            put_backs = t.put_backs or ([t.put_back] if t.put_back else [])
            return bool(put_backs) and all(p.get(field) == "1" for p in put_backs)

        back = sum(1 for t in trials if all_put_back(t, "same"))
        at_start = sum(1 for t in trials if all_put_back(t, "at_start"))
        lines.extend(["", "Put back as it was, track for track: %d of %d trials%s. The view back where the replace found it: %d of %d%s." % (
            back, len(trials), "" if back == len(trials) else " FLAG", at_start, len(trials), "" if at_start == len(trials) else " FLAG")])
    lines.append("")
    return lines


def edit_parts_lines(rows):
    """The edits table's On main, split by part (E1): edit_parts' medians, a row per target and step."""
    if not any("parts" in s for steps in rows.values() for s in steps):
        return []
    lines = ["On main, by part, median ms (E1). Plan: planRefresh. List: the list taken again, and in how many samples it "
             "was patched from the one before rather than copied from the host, and how many were copied because the list "
             "held wasn't the playlist's where it was checked, flagged. Compile, Read and Print: an inline span's "
             "patterns, its queries and its fingerprint; Splice: the rest of that span. Push: the layout to the view, and of "
             "it Model, the model's caches. Store: put in the store. Finish: the edit's refresh after its layout. Rest: the "
             "flush outside all of those. A label from before E1 has its plan, compile, print, store and finish in Rest.", "",
             "| Target | Step | Plan | List | Patched | Compile | Read | Splice | Print | Push | Model | Store | Finish | Rest |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for target, step in sorted(rows, key=lambda k: (order_key(k[0], TARGET_ORDER), k[1])):
        steps = [s for s in rows[(target, step)] if "parts" in s]
        if not steps:
            continue

        def part(name):
            return "%.2f" % statistics.median([s["parts"][name] for s in steps])

        patched = sum(s["patched"][0] for s in steps)
        taken = sum(s["patched"][1] for s in steps)
        mismatched = sum(s.get("mismatched", 0) for s in steps)
        cells = [part(name) for name in EDIT_PARTS]
        cells.insert(2, "%d of %d" % (patched, taken) + (", FLAG %d mismatched" % mismatched if mismatched else ""))
        lines.append("| %s | %s | %s |" % (target, EDIT_STEPS.get(step, "step %d" % step), " | ".join(cells)))
    lines.append("")
    return lines


def return_flagged(trial):
    metrics = trial.metrics
    return metrics.get("return_stale", 0) + metrics.get("return_unanswered", 0) > 0 or metrics.get("return_plans", 0) == 0


def return_lines(launches):
    """The return trials' table, one row per target, or nothing if there were none."""
    targets = defaultdict(list)
    for launch in launches:
        for trial in launch.trials:
            if trial.fields.get("kind") == "return":
                targets[trial.fields.get("label", "-")].append(trial)
    if not targets:
        return []
    columns = (("Draws after the return", "return_draws", fmt_count), ("Of the whole view", "return_full_draws", fmt_count),
               ("Art rects in view", "return_rects", fmt_count), ("Last painted with a cover", "return_covers", fmt_count),
               ("No art", "return_no_art", fmt_count), ("Placeholder, cover in memory", "return_stale", fmt_count),
               ("Placeholder, nothing asked", "return_unanswered", fmt_count), ("Landed while away", "return_landed", fmt_count),
               ("Withdrawn", "return_no_answer", fmt_count), ("Asked again, in view", "return_asked_view", fmt_count),
               ("Asked again, overscan", "return_asked_over", fmt_count), ("Return to all art", "return_art", fmt_ms),
               ("Longest draw", "return_draw_longest", fmt_ms))
    lines = ["## Art after a return", "",
             "The list goes to rows whose covers nothing has asked for, one draw lands, it leaves for rows more than two "
             "screens on, what's out comes back, and it scrolls back. What the art rects show is what the draws so far "
             "painted, cover by cover. Withdrawn is R's covers with no answer at the turn, Landed the ones with an "
             "image. Asked again is what the first plan after the return wanted, and with no such plan it's a flag. "
             "Counts are medians, times in ms, median / min, over the trials that have one.", "",
             "| Target | Samples | " + " | ".join(c[0] for c in columns) + " | Art after a return |",
             "|---|---|" + "---|" * len(columns) + "---|"]
    for target in sorted(targets, key=lambda name: order_key(name, TARGET_ORDER)):
        trials = targets[target]
        cells = [render([t.metrics[metric] for t in trials if metric in t.metrics]) for _, metric, render in columns]
        flagged = sum(1 for t in trials if return_flagged(t))
        verdict = "FLAG, %d of %d" % (flagged, len(trials)) if flagged else "all shown"
        lines.append("| %s | %d | %s | %s |" % (target, len(trials), " | ".join(cells), verdict))
    lines.append("")
    samples = [t for trials in targets.values() for t in trials]
    none_withdrawn = sum(1 for t in samples if t.metrics.get("return_no_answer") == 0)
    if none_withdrawn:
        lines.extend(["In %d of %d samples no cover in view was withdrawn, as each got a load slot. There only overscan "
                      "shows what a return asks for again." % (none_withdrawn, len(samples)), ""])
    return lines


def detection_read_lines(launches):
    """What the rows about detection hold since S16, wherever a launch shows it read that way."""
    if not any(e.name == "query_returned" for l in launches for e in l.events):
        return []
    return ["Detection reads through GroupDetectionService here, as from S16 on: metadb_v2, or the plain loop with "
            "kBatchedMetadbReads off. Against a label before that: Background detection on the "
            "sync path covers the whole list, where it used to start at the prefix's end, and it holds the lengths. Sync "
            "detection holds its lengths too. Durations is the setting of what the layout has, where it was a walk "
            "over get_length on main."]


def miss_trials(launches):
    """What --matrix miss is for, by target and column: its cold trials and first visits, each one a miss."""
    trials = defaultdict(list)
    for launch in launches:
        if launch.plan.get("matrix") != "miss":
            continue
        for trial in launch.trials:
            column = column_of(launch, trial)
            if column in ("cold app", "first visit"):
                trials[(trial.fields.get("label", "-"), column)].append(trial)
    return trials


def miss_over_target(trial):
    """Whether its first paint or positioned paint came after the target, or never did."""
    return any(trial.metrics.get(metric, float("inf")) >= MISS_TARGET_MS for metric in ("first_paint", "positioned_paint"))


def miss_lines(launches):
    """A miss against its target, from S18 on, or nothing with no such launch."""
    trials = miss_trials(launches)
    if not trials:
        return []
    columns = (("First paint", "first_paint"), ("Positioned paint", "positioned_paint"), ("Grouped paint", "grouped_paint"),
               ("Sync detection", "sync_build"), ("First draw", "first_draw"), ("Unaccounted", "unaccounted"))
    mixed = screens_mixed(launches)
    lines = ["## A miss against its target", "",
             "App-cold, at the deep anchor: the OS cache warm from the launch before, and the run copy's layout files taken "
             "out with the process down. The target is first paint and positioned paint under %d ms, from switch_req, so a "
             "first visit over it is a flag, with Sync detection, First draw and Unaccounted saying where that went. A cold "
             "trial counts from loadView, and has what's before the first draw that isn't ours (N3) in Unaccounted, so it's "
             "shown and not judged. Times in ms, median / min. A sample over the target can't hide in a median: the last "
             "column counts them." % MISS_TARGET_MS, "",
             "| Target | Column | Samples | " + " | ".join(c[0] for c in columns) + " | Tracks read | Queries | Under %d |%s" % (
                 MISS_TARGET_MS, " Screen |" if mixed else ""),
             "|---|---|---|" + "---|" * len(columns) + "---|---|---|" + ("---|" if mixed else "")]
    for key in sorted(trials, key=lambda k: (order_key(k[0], TARGET_ORDER), order_key(k[1], COLUMNS))):
        cell = trials[key]
        cells = [fmt_ms([t.metrics[metric] for t in cell if metric in t.metrics]) for _, metric in columns]
        over = sum(1 for t in cell if miss_over_target(t))
        verdict = "%d of %d" % (len(cell) - over, len(cell))
        if key[1] == "first visit" and over:
            verdict += " FLAG"
        lines.append("| %s | %s | %d | %s | %s | %s | %s |%s" % (
            key[0], key[1], len(cell), " | ".join(cells),
            fmt_count([t.metrics["sync_reads"] for t in cell if "sync_reads" in t.metrics]),
            fmt_count([t.metrics["sync_queries"] for t in cell if "sync_queries" in t.metrics]), verdict,
            " %s |" % screen_cell(cell) if mixed else ""))
    lines.append("")
    return lines


def miss_flags(launches):
    flags = []
    for (target, column), cell in miss_trials(launches).items():
        over = sum(1 for t in cell if miss_over_target(t))
        if column == "first visit" and over:
            flags.append("a miss on %s, first visit: %d of %d samples at or over the %d ms target, a gap to explain"
                         % (target, over, len(cell), MISS_TARGET_MS))
    return flags


def cold_hit_trials(launches):
    """--matrix cold-hit's cold trials: (target, anchor) -> column -> {sample: trial}. A sample's two launches ran on one
    copy, one after the other, so they pair."""
    found = defaultdict(lambda: defaultdict(dict))
    for launch in launches:
        if launch.plan.get("matrix") != COLD_HIT_MATRIX:
            continue
        for trial in launch.trials:
            column = column_of(launch, trial)
            if column in COLD_COLUMNS:
                found[(trial.fields.get("label", "-"), trial.fields.get("anchor", "-"))][column][launch.rep] = trial
    return found


def cold_hit_under(trial):
    """Whether its first paint came under the target and where the list lands: at the anchor, or with none where the
    focus puts it. One with no first paint didn't."""
    first = trial.metrics.get("first_paint")
    return (first is not None and first < MISS_TARGET_MS and trial.first_at_anchor is not False
            and trial.first_at_landing is not False)


def paired_diffs(os_by_rep, app_by_rep, metric):
    """Each sample's OS-cold value less its app-cold one, where both have it."""
    return [os_by_rep[rep].metrics[metric] - app_by_rep[rep].metrics[metric] for rep in sorted(os_by_rep)
            if rep in app_by_rep and metric in os_by_rep[rep].metrics and metric in app_by_rep[rep].metrics]


def cold_hit_cell(trials, metric):
    values = [t.metrics[metric] for t in trials if metric in t.metrics]
    if not values:
        return "n/a" if metric in CUT_OFF_METRICS and any(t.host_cut or t.off_target for t in trials) else "-"
    if len(values) < len(trials):
        return "%s (%d of %d)" % (fmt_ms(values), len(values), len(trials))
    return fmt_ms(values)


def cold_hit_where(target, os_by_rep, app_by_rep):
    """The line under a target's table: where OS-cold's first paint went beyond app-cold's, and what of that N2 touches."""

    def part(metric):
        values = paired_diffs(os_by_rep, app_by_rep, metric)
        return "%+.1f" % statistics.median(values) if values else "-"

    if not paired_diffs(os_by_rep, app_by_rep, "first_paint"):
        return "%s: no sample has a first paint in both launches, so there's nothing to set one against the other." % target
    return ("%s, OS-cold beyond app-cold, the median of each sample's difference: first paint %s ms. Draws %s: the draw "
            "formats the visible rows' text from the metadata database, and that read is what N2 would take out of it. "
            "Rebuild %s, of which the cache read %s: the layout file, which N2 reads too. Unaccounted %s: the host and "
            "other panels. Other spans %s. Before loadView, Launch to loadView %s: the host's." % (
                target, part("first_paint"), part("pre_draws"), part("pre_rebuild"), part("cache_read"),
                part("unaccounted"), part("pre_other"), part("launch_to_load_view")))


def cold_hit_lines(launches):
    """OS-cold hit, N2's condition (X2), or nothing with no cold-hit launch."""
    groups = cold_hit_trials(launches)
    if not groups:
        return []
    mixed = screens_mixed(launches)
    lines = ["## OS-cold hit, N2's condition", "",
             "Each sample: a fresh run copy and a launch that visits the target at its anchor until its layout is saved. "
             "Then, with the process down, the run copy replaced by a fresh clone of itself, every file in it new to the OS "
             "cache as in a fresh clone of base (D28), and on that clone an OS-cold launch and an app-cold one, each the "
             "cold trial alone, expecting a hit and counted from loadView (D10). N2 (V2_PLAN.md) is built only if OS-cold "
             "hit paint misses %d ms. Times in ms, median / min. The last column is the median of each sample's OS-cold "
             "value less its app-cold one: were the clone not cold, the two would read alike, Launch to loadView, Cache: "
             "file read and Draws most of all." % MISS_TARGET_MS, ""]
    for key in sorted(groups, key=lambda k: (order_key(k[0], TARGET_ORDER), order_key(k[1], ANCHOR_ORDER))):
        os_by_rep, app_by_rep = groups[key].get("cold OS", {}), groups[key].get("cold app", {})
        os_trials = [os_by_rep[rep] for rep in sorted(os_by_rep)]
        app_trials = [app_by_rep[rep] for rep in sorted(app_by_rep)]
        lines.extend(["### Cold hit: %s, anchor %s" % key, "",
                      "| Row | OS-cold | app-cold | OS-cold less app-cold |", "|---|---|---|---|"])

        def add(title, os_cell, app_cell, diff=""):
            lines.append("| %s | %s | %s | %s |" % (title, os_cell, app_cell, diff))

        def under(trials):
            return "%d of %d" % (sum(1 for t in trials if cold_hit_under(t)), len(trials)) if trials else "-"

        def reads(trials):
            return fmt_count([t.metrics["sync_reads"] for t in trials if "sync_reads" in t.metrics])

        add("Samples", str(len(os_trials)), str(len(app_trials)),
            "%d paired" % sum(1 for rep in os_by_rep if rep in app_by_rep))
        if mixed:
            add("Screen", screen_cell(os_trials), screen_cell(app_trials))
        add("Cache", cache_cell(os_trials), cache_cell(app_trials))
        add("First paint at the anchor, under %d" % MISS_TARGET_MS, under(os_trials), under(app_trials))
        for title, metric in COLD_HIT_ROWS:
            add(title, cold_hit_cell(os_trials, metric), cold_hit_cell(app_trials, metric),
                "%+.1f" % statistics.median(paired_diffs(os_by_rep, app_by_rep, metric))
                if paired_diffs(os_by_rep, app_by_rep, metric) else "-")
            if metric == "sync_build":
                add("Sync detection: tracks read", reads(os_trials), reads(app_trials))
        lines.extend(["", cold_hit_where(key[0], os_by_rep, app_by_rep), ""])
    hits = [(key[0], t) for key in groups for t in groups[key].get("cold OS", {}).values() if t.cache == "hit"]
    others = sum(1 for key in groups for t in groups[key].get("cold OS", {}).values() if t.cache != "hit")
    medians = []
    for target in sorted({target for target, _ in hits}, key=lambda name: order_key(name, TARGET_ORDER)):
        firsts = [t.metrics["first_paint"] for name, t in hits if name == target and "first_paint" in t.metrics]
        if firsts:
            medians.append("%s %.1f" % (target, statistics.median(firsts)))
    line = ("N2's condition, OS-cold hit paint: a first paint under %d ms where the list lands in %d of %d OS-cold samples "
            "that hit, first paint median %s." % (MISS_TARGET_MS, sum(1 for _, t in hits if cold_hit_under(t)), len(hits),
                                                  ", ".join(medians) or "none"))
    if others:
        line += (" %d that didn't hit %s left out of this line and flagged: that sample's first visit left no layout to "
                 "open, so it needs a rerun." % (others, "is" if others == 1 else "are"))
    line += (" The plan's rule: OS-cold hit paint over %d ms means N2 is built; under it, the number is reported and N2 "
             "skipped." % MISS_TARGET_MS)
    lines.extend([line, ""])
    return lines


def cold_hit_flags(launches):
    """An OS-cold hit with no first paint under the target where the list lands: N2's condition, for a person to judge."""
    flags = []
    groups = cold_hit_trials(launches)
    for key in sorted(groups, key=lambda k: (order_key(k[0], TARGET_ORDER), order_key(k[1], ANCHOR_ORDER))):
        hits = [t for t in groups[key].get("cold OS", {}).values() if t.cache == "hit"]
        over = sum(1 for t in hits if not cold_hit_under(t))
        if over:
            flags.append("N2's condition on %s: %d of %d OS-cold hits had no first paint under %d ms where the list lands, "
                         "and V2_PLAN.md builds N2 if OS-cold hit paint misses %d ms" % (
                             key[0], over, len(hits), MISS_TARGET_MS, MISS_TARGET_MS))
    return flags


def window_lines(launches):
    """What a miss is from S18 on, wherever a launch shows it: focus_index came in with it."""
    if not any("focus_index" in t.end_fields for l in launches for t in l.trials):
        return []
    return ["A miss opens anchor-first here, as from S18 on. Against a label before that: Sync detection is a window around "
            "where the list lands, with no flat rows and no cap, where it was a prefix from the top of up to 5,000 tracks, "
            "or nothing with no anchor. Grouped paint comes before the rest of the list does, unless an estimated group "
            "is in view. Full detection is that rest. Sync detection: tracks read says what the window read, and queries "
            "how many goes that took, which is one unless a group ran past its margin."]


def shadow_problems(row):
    """What's wrong with one shadow line, for the flags."""
    problems = []
    if to_int(row.get("compared"), 0) == 0:
        problems.append("no tracks compared")
    if to_int(row.get("mismatches"), 0) > 0:
        problems.append("%s mismatches, the first at %s" % (row.get("mismatches"), row.get("first")))
    if to_int(row.get("no_info"), 0) == 0:
        problems.append("no track with no info came through it")
    return problems


def shadow_flags(launches):
    return ["shadow check, %s, %s patterns: %s" % (row.get("label", "-"), row.get("patterns", "-"), problem)
            for launch in launches for row in launch.shadow for problem in shadow_problems(row)]


def shadow_lines(launches):
    """S18's gate: what detection reads against format_title, or nothing with no such launch."""
    rows = [row for launch in launches for row in launch.shadow]
    if not rows:
        return []
    columns = (("Tracks compared", "compared"), ("With no info", "no_info"), ("Mismatches", "mismatches"),
               ("Header", "header"), ("Subgroup", "subgroup"), ("Key", "key"), ("Length", "length"), ("queryMulti", "batch"),
               ("No answer", "unanswered"), ("First at", "first"))
    lines = ["## Shadow check", "",
             "Every track of each playlist, and %s more the host has no info for, through detection's own reads and through "
             "format_title and get_length on one thread. Header, Subgroup and Length are queryMultiParallel with "
             "formatTitle_v2 against those, queryMulti is the same in any field, and First at is by index, as no string "
             "from the library is written. Panel is the panel's own patterns, wide a pattern with every kind of field. Key "
             "is the group pattern's text under a preset with one in effect (P9-5), 0 without one, - from a probe before it."
             % rows[0].get("added_no_info", "some"), "",
             "| Target | Patterns | " + " | ".join(c[0] for c in columns) + " |",
             "|---|---|" + "---|" * len(columns)]
    for row in sorted(rows, key=lambda r: order_key(r.get("label"), TARGET_ORDER)):
        lines.append("| %s | %s | %s |" % (row.get("label", "-"), row.get("patterns", "-"),
                                           " | ".join(row.get(key, "-") for _, key in columns)))
    lines.append("")
    panel = [row for row in rows if row.get("patterns") == "panel"]
    compared = sum(to_int(row.get("compared"), 0) for row in panel)
    mismatches = sum(to_int(row.get("mismatches"), 0) for row in panel)
    if compared > 0 and mismatches == 0:
        lines.append("Panel's patterns: %d tracks compared, 0 mismatches. S18 can read through metadb_v2." % compared)
    else:
        lines.append("FLAG: panel's patterns: %d tracks compared, %d mismatches. S18 goes on only with the plain loop: "
                     "kBatchedMetadbReads in GroupDetectionService.mm." % (compared, mismatches))
    wide = sum(to_int(row.get("mismatches"), 0) for row in rows if row.get("patterns") == "wide")
    if wide:
        lines.append("FLAG: the wide pattern has %d mismatches, in a field the panel's patterns don't reach today, and a "
                     "user's could." % wide)
    lines.append("")
    return lines


def inflight_result(events):
    """What an in-flight launch shows, or None if it never asked to quit."""
    asked = next((e for e in events if e.name == "quit_requested"), None)
    if asked is None:
        return None
    closed = next((e for e in events if e.name == "gate_closed"), None)
    # What it quit in: a detection worker's queryMultiParallel, or from N1 on the background builder's queryMulti. A folder
    # from before has no kind on the mark.
    kind = asked.b or 1
    result = {"overlap": not any(e.name == "query_returned" and e.a == asked.a and e.t < asked.t for e in events),
              "kind": kind}
    if closed is not None:
        between = [e for e in events if e.name == "query_returned" and asked.t <= e.t < closed.t]
        # A query's first answer comes some way into it, so it's the call that says it's in one. A folder from before
        # query_called has only the answer, and says no for the part before it.
        start = "query_called" if any(e.name == "query_called" for e in events) else "query_entered"
        started = sum(1 for e in events if e.name == start and e.b == kind and e.t < closed.t)
        returned = sum(1 for e in events if e.name == "query_returned" and e.b == kind and e.t < closed.t)
        result["to_gate"] = (closed.t - asked.t) / 1e6
        result["back_on_the_way"] = len(between)
        result["in_query_at_gate"] = started > returned
        # The builder holds its place in the gate for the whole of a build's read, the sleep after each chunk in it, and
        # looks at the flag only between chunks. So for it what counts is its own read, bld_read, whether or not one of
        # its queries is out at the gate. A folder without those marks goes by its queries, as before.
        if kind == QUERY_BUILDER and any(e.name == "bld_read_b" for e in events):
            begun = sum(1 for e in events if e.name == "bld_read_b" and e.t < closed.t)
            ended = sum(1 for e in events if e.name == "bld_read_e" and e.t < closed.t)
            result["in_query_at_gate"] = begun > ended
    wait = next((e for e in events if e.name == "quit_wait_e"), None)
    if wait is not None:
        result["left"] = wait.a
    wait_ms = span_ms(events, "quit_wait")
    if wait_ms is not None:
        result["wait"] = wait_ms
    return result


def inflight_verdict(folder):
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    read_events(launch)
    result = inflight_result(launch.events)
    if result is None:
        return "no_quit"
    return "overlap" if result["overlap"] else "no_overlap"


def inflight_lines(launches):
    """S18's other gate: a quit with a worker inside queryMultiParallel, or nothing with no such launch."""
    tries = [(l, inflight_result(l.events)) for l in sorted(launches, key=lambda l: l.rep)
             if any(t.fields.get("kind") == "inflight" for t in l.trials)]
    if not tries:
        return []

    def flag(value):
        return "yes" if value else "no"

    builder = any(t.fields.get("kind") == "inflight" and t.fields.get("anchor") == "builder" for l, _ in tries for t in l.trials)
    if builder:
        intro = ("The background builder (N1) runs on a run copy with no layout file, and main asks to quit at the first answer from "
                 "inside one of its queries, a queryMulti on its own thread. A try overlaps if that query hasn't come back by then. "
                 "In a read at the gate goes by the build's own marks, bld_read, from its first chunk to its end with the sleeps "
                 "between chunks in it, as it holds its place in the gate for all of that. A launch only counts if its on_quit ran "
                 "and no crash report has its pid.")
    else:
        intro = ("The 50k fixture opens with no layout file, and main asks to quit at the first answer from inside a "
                 "queryMultiParallel, or the plain loop with kBatchedMetadbReads off. A try overlaps if that query hasn't come back by then. A launch only counts if its on_quit "
                 "ran and no crash report has its pid.")
    at_gate = "a read" if builder else "a query"
    lines = ["## In-flight shutdown%s" % (", the background builder" if builder else ""), "", intro, "",
             "| Try | Overlap | Request to gate, ms | Queries back on the way | In %s at the gate | Wait at quit, ms | "
             "Tasks left | Exit |" % at_gate,
             "|---|---|---|---|---|---|---|---|"]
    for launch, result in tries:
        if result is None:
            lines.append("| %d | no quit asked for | - | - | - | - | - | - |" % launch.rep)
            continue
        lines.append("| %d | %s | %s | %s | %s | %s | %s | %s |" % (
            launch.rep, flag(result["overlap"]),
            "%.1f" % result["to_gate"] if "to_gate" in result else "-",
            result.get("back_on_the_way", "-"),
            flag(result["in_query_at_gate"]) if "in_query_at_gate" in result else "-",
            "%.1f" % result["wait"] if "wait" in result else "-",
            result.get("left", "-"), launch.done.get("quit", "-")))
    lines.append("")
    passed = [launch.rep for launch, result in tries if result and result["overlap"] and launch.done.get("quit") == "clean"]
    if passed:
        lines.append("Pass on try %d: the quit overlapped a query, and it exited clean with no crash report." % passed[0])
        passing = next(result for launch, result in tries if launch.rep == passed[0])
        if not passing.get("in_query_at_gate"):
            lines.append("Its worker wasn't in %s when on_quit closed the gate, so that part of the quit isn't shown by this try." %
                         at_gate)
    else:
        lines.append("FLAG: no try showed an overlap and a clean exit. That's a test failure%s." %
                     (": a quit during a build isn't shown clean" if builder else ", and S18 waits on a pass"))
    lines.append("")
    return lines


def builder_builds(launch):
    """Each build the background builder started in a launch, in order: from its turn on main to its answer there."""
    events = launch.events
    begins = [e for e in events if e.name == "bld_handles_b"]
    builds = []
    for position, begin in enumerate(begins):
        limit = begins[position + 1].t if position + 1 < len(begins) else float("inf")
        window = [e for e in events if begin.t <= e.t < limit]
        handles = next((e for e in window if e.name == "bld_handles_e"), None)
        hop = next((e for e in window if e.name == "bld_hop_e"), None)
        read_begin = next((e for e in window if e.name == "bld_read_b"), None)
        read_end = next((e for e in window if e.name == "bld_read_e"), None)
        build = {
            "index": handles.a if handles else -1,
            "count": handles.b if handles else 0,
            "main": (span_ms(window, "bld_handles") or 0.0) + (span_ms(window, "bld_hop") or 0.0),
            "outcome": hop.a if hop else None,
            "tracks": read_end.a if read_end else 0,
            "waits": read_end.b if read_end else 0,
            "cpu": read_end.c / 1000.0 if read_end else 0.0,
            "read": (read_end.t - read_begin.t) / 1e6 if read_begin and read_end else 0.0,
            "paused": float(sum(e.a for e in window if e.name == "bld_resume")),
            "bytes": None,
        }
        builds.append(build)
    # The store writes them in the order they were queued, each with one bld_write.
    writes = [e for e in events if e.name == "bld_write"]
    for build, write in zip([b for b in builds if b["outcome"] == BUILD_QUEUED], writes):
        build["write"] = write.b
        build["bytes"] = write.a if write.b == BUILT_WRITTEN else 0
    return builds


def builder_summary(launch):
    """What one launch's pass came to, or None if the builder never began one."""
    events = launch.events
    started = next((e for e in events if e.name == "bld_pass"), None)
    if started is None:
        return None
    done = next((e for e in events if e.name == "bld_done"), None)
    load_view = next((e for e in events if e.name == "load_view_b"), None)
    builds = builder_builds(launch)
    writes = [e for e in events if e.name == "bld_write"]
    largest = max(builds, key=lambda b: b["tracks"]) if any(b["tracks"] for b in builds) else None
    tracks = sum(b["tracks"] for b in builds)
    read = sum(b["read"] for b in builds)
    cpu = sum(b["cpu"] for b in builds)
    return {
        "start": (started.t - load_view.t) / 1e9 if load_view else None,
        "playlists": started.a,
        "length": (done.t - started.t) / 1e9 if done else None,
        "stop": done.c if done else None,
        "builds": builds,
        "written": sum(1 for e in writes if e.b == BUILT_WRITTEN),
        "bytes": sum(e.a for e in writes if e.b == BUILT_WRITTEN),
        "writes": Counter(BUILT_WRITES.get(e.b, "code %d" % e.b) for e in writes),
        "skips": Counter(BUILD_SKIPS.get(e.b, "code %d" % e.b) for e in events if e.name == "bld_skip"),
        "outcomes": Counter(BUILD_OUTCOMES.get(b["outcome"], "none") if b["outcome"] is not None else "no answer" for b in builds),
        "tracks": tracks,
        "read": read,
        "cpu": cpu,
        "waits": sum(b["waits"] for b in builds),
        "paused": sum(b["paused"] for b in builds),
        "main": sum(b["main"] for b in builds),
        "largest": largest,
        "per_track": (read * 1000.0 / tracks, cpu * 1000.0 / tracks) if tracks else None,
    }


def builder_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "builder"), None)


def fmt_tally_or_none(counter):
    return ", ".join("%s %d" % item for item in sorted(counter.items())) if counter else "none"


def builder_lines(launches):
    """N1's cost: what each launch's background builder pass read, took and wrote, or nothing with no builder trial."""
    runs = [l for l in sorted(launches, key=lambda l: (l.rep, l.phase)) if builder_trial_of(l)]
    if not runs:
        return []
    summaries = [(l, builder_summary(l)) for l in runs]
    names = ["r%d %s" % (l.rep, l.phase) for l in runs]
    lines = ["## Background builder", "",
             "N1's pass over the whole profile, on a run copy with its layout files taken out, waited out to its end: the first "
             "launch on a fresh copy, so its reads are first reads, the second with the OS cache warm. Reading is each build "
             "from its first chunk to its last, summed, pauses and the sleeps between chunks included; CPU is the builder's own "
             "thread. Main thread is the list taken, the patterns compiled and each answer's checks and queued write. Labels "
             "and counts only.", "",
             "| Row | " + " | ".join(names) + " |", "|---|" + "---|" * len(names)]

    def row(title, render):
        lines.append("| %s | %s |" % (title, " | ".join(render(s) if s else "-" for _, s in summaries)))

    row("Pass began, s after loadView", lambda s: "%.1f" % s["start"] if s["start"] is not None else "-")
    row("Pass, s", lambda s: "%.1f" % s["length"] if s["length"] is not None else "not over")
    row("Playlists in it", lambda s: str(s["playlists"]))
    row("Files written", lambda s: str(s["written"]))
    row("Bytes written", lambda s: str(s["bytes"]))
    row("Skipped", lambda s: fmt_tally_or_none(s["skips"]))
    row("Builds, by outcome", lambda s: fmt_tally_or_none(s["outcomes"]))
    row("Writes, by outcome", lambda s: fmt_tally_or_none(s["writes"]))
    row("Tracks read", lambda s: str(s["tracks"]))
    row("Reading, s", lambda s: "%.2f" % (s["read"] / 1000.0))
    row("Builder thread CPU, s", lambda s: "%.2f" % (s["cpu"] / 1000.0))
    row("Per track, us: reading / CPU", lambda s: "%.1f / %.1f" % s["per_track"] if s["per_track"] else "-")
    row("Waits between chunks", lambda s: str(s["waits"]))
    row("Paused, s", lambda s: "%.2f" % (s["paused"] / 1000.0))
    row("Main thread, ms", lambda s: "%.1f" % s["main"])
    row("Largest build: tracks, reading s, CPU s",
        lambda s: "%d, %.2f, %.2f" % (s["largest"]["tracks"], s["largest"]["read"] / 1000.0, s["largest"]["cpu"] / 1000.0)
        if s["largest"] else "-")
    row("Ended because", lambda s: BUILD_STOPS.get(s["stop"], "code %d" % s["stop"]) if s["stop"] is not None else "not over")
    lines.append("| Trial | %s |" % " | ".join(builder_trial_of(l).end_fields.get("status", "unfinished") for l in runs))
    lines.append("")
    for (launch, summary), name in zip(summaries, names):
        if not summary or not summary["builds"]:
            continue
        lines.append("### Builds, %s" % name)
        lines.append("")
        lines.append("| Playlist | Tracks | Reading, ms | CPU, ms | Waits | Paused, ms | Main, ms | Outcome | Bytes |")
        lines.append("|---|---|---|---|---|---|---|---|---|")
        for build in sorted(summary["builds"], key=lambda b: -b["count"]):
            lines.append("| %d | %d | %.1f | %.1f | %d | %.0f | %.2f | %s | %s |" % (
                build["index"], build["count"], build["read"], build["cpu"], build["waits"], build["paused"], build["main"],
                BUILD_OUTCOMES.get(build["outcome"], "no answer") if build["outcome"] is not None else "no answer",
                build["bytes"] if build["bytes"] is not None else "-"))
        lines.append("")
    return lines


def builder_flags(launches):
    flags = []
    for launch in launches:
        trial = builder_trial_of(launch)
        if not trial:
            continue
        where = launch.describe()
        status = trial.end_fields.get("status")
        if status != "done":
            flags.append("%s: the builder trial ended %s" % (where, status or "unfinished"))
        summary = builder_summary(launch)
        if summary is None:
            flags.append("%s: the builder never began a pass" % where)
            continue
        if summary["stop"] is None:
            flags.append("%s: the builder's pass didn't end" % where)
        elif summary["stop"] != BUILD_DONE:
            flags.append("%s: the builder's pass ended early: %s" % (where, BUILD_STOPS.get(summary["stop"], "code %d" % summary["stop"])))
        if summary["outcomes"].get("failed"):
            flags.append("%s: %d builds failed, the host threw" % (where, summary["outcomes"]["failed"]))
        if summary["writes"].get("failed"):
            flags.append("%s: %d built files failed to write" % (where, summary["writes"]["failed"]))
        # Read in full and then not written, so read again at the next launch: nothing but a file says it was done.
        if summary["writes"].get("too big"):
            flags.append("%s: %d built files over the decode cap, not written, so read again at every launch" %
                         (where, summary["writes"]["too big"]))
        if summary["writes"].get("over the budget"):
            flags.append("%s: %d built files read, then refused for the budget" % (where, summary["writes"]["over the budget"]))
    return flags


def builder_switch_trials(launches):
    """--builder-switch's switches: during a build, and the same with no builder, by target."""
    trials = defaultdict(lambda: {"build": [], "none": []})
    for launch in launches:
        if launch.plan.get("matrix") != "builder-switch":
            continue
        for trial in launch.trials:
            if trial.fields.get("kind") != "switch":
                continue
            side = "build" if trial.fields.get("anchor") == "deep-build" else "none"
            trials[trial.fields.get("label", "-")][side].append((launch, trial))
    return trials


def window_of(launch, trial):
    high = trial.end_t if trial.end_t is not None else float("inf")
    low = trial.begin_t if trial.begin_t is not None else 0
    return [e for e in launch.events if low <= e.t <= high]


def builder_reads_overlap(launch, trial):
    """Whether one of the builder's reads was out while the switch's window was read on main. A read can have begun
    before the trial did."""
    sync = next(((b, e) for b, e in spans_of(window_of(launch, trial), "sync_build")), None)
    if sync is None:
        return False
    begin, end = sync[0].t, sync[1].t
    called = {e.a: e.t for e in launch.events if e.name == "query_called" and e.b == QUERY_BUILDER}
    back = {e.a: e.t for e in launch.events if e.name == "query_returned" and e.b == QUERY_BUILDER}
    return any(t < end and back.get(query, float("inf")) > begin for query, t in called.items())


def builder_yielded(events):
    switched = next((e for e in events if e.name == "switch_req"), None)
    return switched is not None and any(e.name == "bld_yield" and e.t >= switched.t for e in events)


def builder_switch_lines(launches):
    """An open during a build against the same open with no builder, or nothing with no such launch."""
    by_target = builder_switch_trials(launches)
    if not by_target:
        return []
    metrics = (("First paint", "first_paint"), ("Positioned paint", "positioned_paint"), ("Grouped paint", "grouped_paint"),
               ("Sync detection", "sync_build"), ("Unaccounted", "unaccounted"), ("Full detection", "detection_complete"))
    lines = ["## An open during a build", "",
             "A miss at the deep anchor, from switch_req, on the same warm run copy with no layout file: in one launch of a pair "
             "the background builder has just begun reading a chunk of another fixture as the switch is asked for, in the other "
             "there's no builder. The open should be no worse with the build: it pauses at its next chunk, so the open can find "
             "at most the chunk it had begun. First paint is held to the open with no build, and flagged %.0f ms or more later in "
             "the median. An open with no build reading, or no chunk of it out, at the switch shows no open beside a chunk, and "
             "is flagged. Whether one of the builder's reads was out during the window's read is counted, not flagged: a short "
             "chunk's read can be back before the window's begins, and then the open shows what it costs to begin beside a "
             "chunk, not whether the two reads wait on each other. Times in ms, median / min." % BUILDER_SWITCH_TOLERANCE_MS, "",
             "| Target | Row | During a build | No builder |", "|---|---|---|---|"]
    verdicts = []
    for target in sorted(by_target, key=lambda t: order_key(t, TARGET_ORDER)):
        sides = by_target[target]
        build = [t for _, t in sides["build"]]
        none = [t for _, t in sides["none"]]
        lines.append("| %s | Samples | %d | %d |" % (target, len(build), len(none)))
        for title, metric in metrics:
            lines.append("| %s | %s | %s | %s |" % (target, title, fmt_ms([t.metrics[metric] for t in build if metric in t.metrics]),
                                                  fmt_ms([t.metrics[metric] for t in none if metric in t.metrics])))
        lines.append("| %s | Sync detection: tracks read | %s | %s |" % (
            target, fmt_count([t.metrics["sync_reads"] for t in build if "sync_reads" in t.metrics]),
            fmt_count([t.metrics["sync_reads"] for t in none if "sync_reads" in t.metrics])))
        reading = sum(1 for t in build if t.builder_at_switch and t.builder_at_switch.get("reading") == "1")
        chunk_out = sum(1 for t in build if t.builder_at_switch and t.builder_at_switch.get("chunk_out") == "1")
        overlap = sum(1 for l, t in sides["build"] if builder_reads_overlap(l, t))
        yielded = sum(1 for l, t in sides["build"] if builder_yielded(window_of(l, t)))
        lines.append("| %s | A build reading at the switch | %d of %d | - |" % (target, reading, len(build)))
        lines.append("| %s | A chunk of it out at the switch | %d of %d | - |" % (target, chunk_out, len(build)))
        lines.append("| %s | One of its reads out during the window's read | %d of %d | - |" % (target, overlap, len(build)))
        lines.append("| %s | It paused after the switch | %d of %d | - |" % (target, yielded, len(build)))
        with_paint = [t.metrics["first_paint"] for t in build if "first_paint" in t.metrics]
        without_paint = [t.metrics["first_paint"] for t in none if "first_paint" in t.metrics]
        if with_paint and without_paint:
            gap = statistics.median(with_paint) - statistics.median(without_paint)
            text = "%s: first paint %.1f ms with a build running, %.1f ms without, %+.1f ms" % (
                target, statistics.median(with_paint), statistics.median(without_paint), gap)
            verdicts.append(("FLAG: " if gap >= BUILDER_SWITCH_TOLERANCE_MS else "") + text + ".")
        else:
            verdicts.append("FLAG: %s: no first paint on one side to compare." % target)
        if reading < len(build):
            verdicts.append("FLAG: %s: %d of %d opens came with no build reading, so they don't show what this is for." %
                            (target, len(build) - reading, len(build)))
        if chunk_out < len(build):
            verdicts.append("FLAG: %s: %d of %d opens came with no chunk of the build out at the switch, so they don't show "
                            "an open beside a chunk." % (target, len(build) - chunk_out, len(build)))
        if overlap < len(build):
            # Not a flag since N1F: a 64-track chunk's read may be back before the window's begins (OPEN_PATH_PROBE.md).
            verdicts.append("%s: %d of %d opens had none of the builder's reads out during the window's read, so they "
                            "don't show whether the two wait on each other." % (target, len(build) - overlap, len(build)))
    lines.append("")
    lines.extend(verdicts)
    lines.append("")
    return lines


def builder_switch_flags(launches):
    flags = []
    for line in builder_switch_lines(launches):
        if line.startswith("FLAG: "):
            flags.append("an open during a build, " + line[len("FLAG: "):].rstrip("."))
    return flags


def estimated_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "estimated"), None)


def estimated_total(places, field):
    return sum(to_int(place.get(field), 0) for place in places)


def click_selects_what_it_should(click):
    """Whether a click's selection is what it was to be: nothing, or just the tracks it names."""
    selected = to_int(click.get("selected"), -1)
    first, last = to_int(click.get("expect_first"), -1), to_int(click.get("expect_last"), -1)
    if first < 0:
        return selected == 0
    return (selected == last - first + 1 and to_int(click.get("first"), -1) == first and to_int(click.get("last"), -1) == last)


def estimated_checks(launch):
    """Each check of the trial, in the words of the hand checks it stands for: (what, passed, what it rests on)."""
    trial = estimated_trial_of(launch)
    if trial is None:
        return []
    end = trial.end_fields

    def count(field):
        return to_int(end.get(field), 0)

    if end.get("status") == "quit_requested":
        closed = next((e for e in launch.events if e.name == "gate_closed"), None)
        released = next((e for e in launch.events if e.name == "worker_released"), None)
        wait = next((e for e in launch.events if e.name == "quit_wait_e"), None)
        wait_ms = span_ms(launch.events, "quit_wait")
        held = end.get("held") == "1" and any(e.name == "worker_held" for e in launch.events)
        passed = (held and closed is not None and released is not None and released.a == 0 and released.t >= closed.t
                  and wait is not None and wait.a == 0 and launch.done.get("quit") == "clean")
        return [("A quit with the worker held goes through: the hold ends at the gate", passed,
                 "worker held when it asked: %s; let go at the gate: %s; tasks left at the end of the wait: %s; wait at quit %s ms; exit %s" % (
                     "yes" if held else "no",
                     "yes" if released is not None and released.a == 0 and closed is not None and released.t >= closed.t else "no",
                     wait.a if wait is not None else "-", "%.1f" % wait_ms if wait_ms is not None else "-", launch.done.get("quit", "-")))]

    places = [p for p in launch.estimated_places if p.get("place") in ("above", "below")]
    every_look = launch.estimated_places
    clicks = launch.estimated_clicks
    in_view = sum(1 for p in places if p.get("in_view") == "1" and p.get("estimated_in_view") == "1")
    sides = {p.get("place") for p in places if p.get("in_view") == "1"}
    styles = sorted({p.get("style", "-") for p in places})
    checks = [("Estimated rows were in view above and below the window", in_view == len(places) and sides == {"above", "below"},
               "%d of %d places, in styles %s" % (in_view, len(places), ", ".join(styles) or "none"))]

    headers, blank = estimated_total(places, "headers"), estimated_total(places, "headers_blank")
    padding, padding_blank = estimated_total(places, "padding"), estimated_total(places, "padding_blank")
    real, real_marked = estimated_total(every_look, "real_headers"), estimated_total(every_look, "real_headers_marked")
    checks.append(("An estimated header draws as a blank band with no text, time, badge, line or art",
                   headers > 0 and blank == headers and padding == padding_blank and real_marked > 0,
                   "%d of %d bands one colour, and %d of %d padding rows. %d of %d real headers aren't, which is what says this can see" % (
                       blank, headers, padding_blank, padding, real_marked, real)))

    columns, columns_blank = estimated_total(places, "art_columns"), estimated_total(places, "art_columns_blank")
    real_art, real_art_marked = estimated_total(every_look, "real_art"), estimated_total(every_look, "real_art_marked")
    style_three = estimated_total([p for p in places if p.get("style") == "3"], "art_columns")
    checks.append(("No cover, placeholder or style 3 text in an estimated group",
                   columns > 0 and columns_blank == columns and count("art_estimated") == 0 and style_three > 0 and real_art_marked > 0,
                   "%d of %d art columns one colour, %d of them in style 3. %d art look-ups for an estimated group, against %d for real ones, and %d of %d real art columns aren't one colour" % (
                       columns_blank, columns, style_three, count("art_estimated"), count("art_real"), real_art_marked, real_art)))

    no_track = [c for c in clicks if c.get("what") in ("band", "art_band", "art_padding")]
    no_group = [c for c in no_track if click_selects_what_it_should(c) and c.get("group_selected") == "0" and c.get("scrolled") == "0"]
    checks.append(("A click, cmd-click or shift-click on a band or an estimated group's art column selects no group",
                   len(no_track) > 0 and len(no_group) == len(no_track),
                   "%d of %d clicks selected nothing and moved nothing" % (len(no_group), len(no_track))))

    on_track = [c for c in clicks if c.get("what") in ("art_track", "track")]
    right = [c for c in on_track if click_selects_what_it_should(c) and c.get("scrolled") == "0"]
    checks.append(("A track row in an estimated group selects that track, in its art column too",
                   len(on_track) > 0 and len(right) == len(on_track),
                   "%d of %d clicks selected that track, or with shift from the anchor to it, and moved nothing" % (len(right), len(on_track))))

    control = [c for c in clicks if c.get("what", "").startswith("control_")]
    control_ok = [c for c in control if c.get("group_selected") == "1" and click_selects_what_it_should(c) and c.get("scrolled") == "0"]
    checks.append(("A click on a real group's band or art column does select it, which is what says this can see one",
                   len(control) > 0 and len(control_ok) == len(control), "%d of %d" % (len(control_ok), len(control))))

    straddle = launch.estimated_straddle
    pushed = clicks + ([straddle] if straddle else [])
    recorded = [c for c in pushed if "host_same" in c]
    host_same = sum(1 for c in recorded if c.get("host_same") == "1")
    if not recorded:
        host_evidence = "not recorded: a probe from before host_same"
    else:
        host_evidence = "%d of %d clicks%s" % (host_same, len(pushed), ", the one across the correction among them" if straddle else "")
        if len(recorded) < len(pushed):
            host_evidence += ", %d not recorded" % (len(pushed) - len(recorded))
    checks.append(("The host's selection is the view's after every click",
                   len(pushed) > 0 and host_same == len(pushed), host_evidence))

    decorated = end.get("decorated") == "1"
    real_badges = estimated_total(every_look, "real_badges")
    checks.append(("With a decorator provider: no group badge on an estimated header, and no prepareGroup for one",
                   decorated and count("badge_estimated") == 0 and count("prepare_estimated") == 0 and count("prepare_real") > 0 and real_badges > 0,
                   ("%d badge look-ups and %d prepareGroup for estimated groups, against %d and %d for real ones, %d decorate_group calls, and %d real headers with their badge" % (
                       count("badge_estimated"), count("prepare_estimated"), count("badge_real"), count("prepare_real"),
                       count("decorate_group_calls"), real_badges)) if decorated else "no provider in this launch"))

    track_rows, track_decorated = estimated_total(places, "track_rows"), estimated_total(places, "track_rows_decorated")
    drawn = estimated_total(places, "track_rows_drawn")
    checks.append(("Track decorations on its rows still show", decorated and track_rows > 0 and track_decorated == track_rows and drawn > 0,
                   ("%d of %d track rows have theirs, and %d drew something" % (track_decorated, track_rows, drawn)) if decorated else "no provider in this launch"))

    held = next((e for e in launch.events if e.name == "worker_held"), None)
    released = next((e for e in launch.events if e.name == "worker_released"), None)
    early = []
    if held is not None and released is not None:
        early = [e for e in launch.events if held.t <= e.t < released.t and (e.name == "groups_complete" or (e.name == "query_called" and e.b == 1))]
    checks.append(("The window stayed up: no query off main and no correction until the hold let go",
                   held is not None and released is not None and released.a == 1 and not early and count("rebuilds") == 1,
                   "%d of those while held, %d rebuilds" % (len(early), count("rebuilds"))))

    top_before, top_after = to_int(end.get("top_before"), -1), to_int(end.get("top_after"), -2)
    offset_before, offset_after = to_float(end.get("offset_before"), 0.0), to_float(end.get("offset_after"), 0.0)
    shift_rows, shift_px = abs(top_after - top_before), abs(offset_after - offset_before)
    landed_ok = str(top_before) == launch.estimated_landed.get("top")
    checks.append(("The anchor track held across the correction: shift 0 rows, 0 px",
                   end.get("status") == "ok" and top_before >= 0 and shift_rows == 0 and shift_px < 0.01 and landed_ok,
                   "shift %d rows, %.2f px, from where it landed: %s" % (shift_rows, shift_px, "yes" if landed_ok else "no")))
    checks.append(("The window's rows didn't move", end.get("status") == "ok" and count("window_tracks") > 0 and count("window_moved") == 0,
                   "%d of %d tracks moved on screen" % (count("window_moved"), count("window_tracks"))))

    track = to_int(straddle.get("track"), -1)
    renumbered = straddle.get("row_at_press") != straddle.get("row_at_release")
    checks.append(("A click across the correction acts on the track that was under the mouse",
                   track >= 0 and straddle.get("selected") == "1" and to_int(straddle.get("first"), -1) == track and to_int(straddle.get("last"), -1) == track,
                   "row %s at the press, %s after the correction%s" % (
                       straddle.get("row_at_press", "-"), straddle.get("row_at_release", "-"),
                       "" if renumbered else ", so this didn't renumber it and shows nothing")))
    return checks


def estimated_verdict(folder):
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    done_path = os.path.join(folder, "measure.done")
    if os.path.exists(done_path):
        with open(done_path, encoding="utf-8") as f:
            launch.done = dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)
    read_events(launch)
    checks = estimated_checks(launch)
    if not checks:
        return "fail: no estimated trial in this launch"
    failed = [what for what, passed, _ in checks if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def estimated_lines(launches):
    """What the view does with an estimated group, or nothing with no such launch."""
    held = [l for l in sorted(launches, key=lambda l: l.rep) if estimated_trial_of(l) is not None]
    if not held:
        return []
    lines = ["## Estimated groups, held", "",
             "The 50k fixture opens at its deep anchor with no layout file and detection's worker held before its first query, so "
             "its window stays up with estimated groups around it. Above and below the window, in each style, a look at what a "
             "draw puts there and real NSEvents through the view's own mouseDown: and mouseUp:, and after each the host's selection "
             "against the view's. Then it lets go, and reads what the correction held. A second launch quits with the worker still "
             "held. Pixels are from a draw of what's in view, and a band is blank if it's all one colour. Not a timing trial.", "",
             "| Check | Result | What it rests on |", "|---|---|---|"]
    for launch in held:
        for what, passed, evidence in estimated_checks(launch):
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
    lines.append("")
    for launch in held:
        if not launch.estimated_clicks:
            continue
        lines.extend(["Each click, across the styles and places. Selected is how many tracks, and what each cell holds is what came of it. "
                      "Host same: in how many the host's selection was the view's once the click's hops were done.", "",
                      "| Where | Modifier | Clicks | Selected | Group selected | As it should be | Host same |", "|---|---|---|---|---|---|---|"])
        rows = defaultdict(list)
        for click in launch.estimated_clicks:
            rows[(click.get("what", "-"), click.get("mod", "-"))].append(click)
        for (what, mod), clicks in sorted(rows.items(), key=lambda item: (order_key(item[0][0], ESTIMATED_CLICK_ORDER), order_key(item[0][1], ("plain", "cmd", "shift")))):
            selected = sorted({to_int(c.get("selected"), -1) for c in clicks})
            group_selected = sum(1 for c in clicks if c.get("group_selected") == "1")
            right = sum(1 for c in clicks if click_selects_what_it_should(c))
            same = sum(1 for c in clicks if c.get("host_same") == "1")
            if not any("host_same" in c for c in clicks):
                same_cell = "-"
            else:
                same_cell = "%d of %d%s" % (same, len(clicks), "" if same == len(clicks) else " FLAG")
            lines.append("| %s | %s | %d | %s | %d | %d of %d%s | %s |" % (
                what, mod, len(clicks), ", ".join(str(n) for n in selected), group_selected, right, len(clicks),
                "" if right == len(clicks) else " FLAG", same_cell))
        lines.append("")
        written = [p.get("file", "-") for p in launch.estimated_pngs if p.get("status") == "ok"]
        missed = sum(1 for p in launch.estimated_pngs if p.get("status") != "ok")
        lines.append("Reference shots of the real window, in %s's folder, as they show the library: %s.%s" % (
            launch.name, ", ".join(written) or "none", " FLAG: %d couldn't be written." % missed if missed else ""))
        timeouts = to_int(estimated_trial_of(launch).end_fields.get("step_timeouts"), 0)
        if timeouts:
            lines.append("%d steps went on at the end of the wait for their art or decorations, so a shot may show a placeholder in a real group." % timeouts)
        lines.append("")
    return lines


def estimated_flags(launches):
    return ["the estimated state, %s: %s" % (launch.describe(), what)
            for launch in launches for what, passed, _ in estimated_checks(launch) if not passed]


def knob_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "knob"), None)


def knob_checks(launch):
    """Each check of the knob trial (S23): (what, passed, what it rests on)."""
    trial = knob_trial_of(launch)
    if trial is None:
        return []
    end = trial.end_fields
    ok = end.get("status") == "ok"
    landed = launch.knob_landed
    held_t, released_t = launch.knob_held_t, launch.knob_released_t
    end_t = trial.end_t + 1 if trial.end_t is not None else None
    held = launch.knob_looks.get("held", {})
    released = launch.knob_looks.get("released", {})
    settled = launch.knob_looks.get("settled", {})

    def between(name, low, high):
        if low is None:
            return []
        return [e for e in launch.events if e.name == name and e.t >= low and (high is None or e.t < high)]

    def at_the_top(look):
        return (look.get("top") is not None and look.get("top") == end.get("top_before")
                and abs(to_float(look.get("offset"), 1e9) - to_float(end.get("offset_before"), 0.0)) < 0.01)

    def yes(test):
        return "yes" if test else "no"

    groups = to_int(landed.get("groups"), 0)
    first, last = to_int(landed.get("detected_first"), 0), to_int(landed.get("detected_end"), 0)
    checks = [("The window was up with estimated groups around it when the knob was held",
               held_t is not None and groups > 0 and (first > 0 or last < groups),
               "groups %s to %s of %s detected, at track %s" % (landed.get("detected_first", "-"), landed.get("detected_end", "-"),
                                                               landed.get("groups", "-"), landed.get("top", "-")))]

    waits = [e for e in between("knob_wait", held_t, released_t) if e.a == 1]
    let_go = [e for e in between("worker_released", held_t, released_t) if e.a == 1]
    checks.append(("The correction came back while the knob was held, and waited",
                   ok and bool(let_go) and bool(waits) and held.get("waiting") == "1",
                   "worker let go with the knob held: %s; a job's answer waiting (knob_wait): %d; still waiting %s ms on: %s" % (
                       yes(let_go), len(waits), end.get("waited_ms", "-"), yes(held.get("waiting") == "1"))))

    completed = between("groups_complete", held_t, released_t)
    corrected = between("anchor_drift", held_t, released_t)
    checks.append(("Nothing committed while it was held",
                   ok and not completed and not corrected and held.get("completions") == "0" and held.get("window_up") == "1",
                   "%d groups_complete and %d corrections while held; the window's groups still up: %s" % (
                       len(completed), len(corrected), yes(held.get("window_up") == "1"))))
    checks.append(("No row moved while it was held",
                   ok and to_int(end.get("window_tracks"), 0) > 0 and held.get("moved") == "0" and at_the_top(held),
                   "%s of %s window tracks moved on screen; top track %s at %s px, from %s at %s" % (
                       held.get("moved", "-"), end.get("window_tracks", "-"), held.get("top", "-"), held.get("offset", "-"),
                       end.get("top_before", "-"), end.get("offset_before", "-"))))

    completed_after = between("groups_complete", released_t, end_t)
    corrected_after = between("anchor_drift", released_t, end_t)
    deferred = [e for e in corrected_after if e.c == 1 and e.b == 1]
    checks.append(("One commit at the release, the answer that waited, with the viewport captured then",
                   ok and len(completed_after) == 1 and len(corrected_after) == 1 and len(deferred) == 1
                   and released.get("completions") == "1" and released.get("waiting") == "0" and settled.get("completions") == "1",
                   "%d groups_complete and %d corrections from the release to the end, %d a window's that waited; in the release's own turn: %s" % (
                       len(completed_after), len(corrected_after), len(deferred), yes(released.get("completions") == "1"))))
    drift = deferred[0].a if len(deferred) == 1 else None
    checks.append(("Anchor drift at that commit is 0.00",
                   drift == 0,
                   "%.2f px" % (drift / 100.0) if drift is not None and drift != ANCHOR_DRIFT_NO_ROW else
                   ("no row after it" if drift is not None else "no one drift mark to read")))
    checks.append(("The window's rows didn't move at the release",
                   ok and released.get("moved") == "0" and at_the_top(released) and settled.get("moved") == "0" and at_the_top(settled),
                   "%s at the release and %s once settled, of %s tracks; top track %s at %s px" % (
                       released.get("moved", "-"), settled.get("moved", "-"), end.get("window_tracks", "-"), settled.get("top", "-"),
                       settled.get("offset", "-"))))
    checks.append(("The whole list's groups are up after it",
                   ok and settled.get("window_up") == "0" and settled.get("estimated_in_view") == "0",
                   "an estimated group in view: %s; the window's groups only: %s" % (
                       yes(settled.get("estimated_in_view") == "1"), yes(settled.get("window_up") == "1"))))
    return checks


def knob_failures(launch):
    """What failed in a launch's knob trial: how it ended, if not ok, then each check that failed."""
    trial = knob_trial_of(launch)
    status = trial.end_fields.get("status") if trial is not None else None
    failed = ["the trial ended %s" % (status or "unfinished")] if trial is not None and status != "ok" else []
    return failed + [what for what, passed, _ in knob_checks(launch) if not passed]


def knob_verdict(folder):
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    read_events(launch)
    if knob_trial_of(launch) is None:
        return "fail: no knob trial in this launch"
    failed = knob_failures(launch) + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def knob_lines(launches):
    """What a correction did while the knob was held, or nothing with no such launch."""
    held = [l for l in sorted(launches, key=lambda l: l.rep) if knob_trial_of(l) is not None]
    if not held:
        return []
    lines = ["## Knob held", "",
             "The 50k fixture opens at its deep anchor with no layout file and detection's worker held, so its window stays up. "
             "Then the knob is held, through the probe's stand-in for a scroller drag, and the worker let go, so the correction "
             "comes back while it's held. A look at what's on screen while held, the knob let go as a live scroll's end lets go of "
             "it, and a look again. What's tried is the session's half: a real drag of the knob isn't made. Not a timing trial.", "",
             "| Check | Result | What it rests on |", "|---|---|---|"]
    for launch in held:
        status = knob_trial_of(launch).end_fields.get("status")
        if status != "ok":
            lines.append("| The trial ran to its end | FAIL | it ended %s |" % (status or "unfinished"))
        for what, passed, evidence in knob_checks(launch):
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        timeouts = to_int(knob_trial_of(launch).end_fields.get("step_timeouts"), 0)
        if timeouts:
            lines.extend(["", "%d steps went on at the end of the wait for their art, which these checks don't need." % timeouts])
    lines.append("")
    return lines


def knob_flags(launches):
    return ["the knob held, %s: %s" % (launch.describe(), what)
            for launch in launches if knob_trial_of(launch) is not None for what in knob_failures(launch)]


# The panels trial's steps, in order (OpenPathProbe.mm, kPanelsSteps), and its record's fields, as the table's columns. The
# fifth, global_rows (W8), runs only where the plan asks for it (styles-pinned.txt); its trial_begin says global_rows=1.
PANELS_STEPS = ("glass0", "glass1", "header", "resize")
PANELS_GLOBAL_ROWS = "global_rows"
PANELS_ORDER = PANELS_STEPS + (PANELS_GLOBAL_ROWS,)
PANELS_COLUMNS = ("step", "i", "host", "slot", "chrome", "bind", "hidden", "frame_px", "fill", "blur", "header_hidden",
                  "header_accent", "scroll_top", "scroll_h", "clip_w", "content_w", "band_pt", "fill_index", "stored_fill_w",
                  "alpha0_pct", "bg_rgb", "art_in_view", "art_held", "art_noart", "art_unanswered", "art_held_placeholder",
                  "draws", "style", "style_pin")


def panels_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "panels"), None)


def panels_steps_of(launch):
    """The panels steps a launch's trial runs: the four, and global_rows where its trial_begin says the plan asked for it."""
    trial = panels_trial_of(launch)
    if trial is not None and trial.fields.get("global_rows") == "1":
        return PANELS_ORDER
    return PANELS_STEPS


def panels_step_order(fields):
    step = fields.get("step")
    return (PANELS_ORDER.index(step) if step in PANELS_ORDER else len(PANELS_ORDER), to_int(fields.get("i"), 0))


def panels_settle_text(launch):
    """How each step ended: settled, after how long, or not."""
    parts = []
    for step in launch.panels_steps:
        waited = "{:,}".format(to_int(step.get("waited_ms"), 0))
        if step.get("settle") == "ok":
            parts.append("%s settled in %s ms" % (step.get("step", "-"), waited))
        else:
            parts.append("%s didn't settle, %s ms" % (step.get("step", "-"), waited))
    return ", ".join(parts)


def panels_resize_text(launch):
    resize = launch.panels_resize
    if not resize:
        return None
    if to_int(resize.get("column"), -1) < 0:
        return "panel %s had no column to drag" % resize.get("i", "-")
    before, after = to_float(resize.get("stored_before")), to_float(resize.get("stored_after"))
    moved = " (%+.2f)" % (after - before) if before is not None and after is not None and before >= 0 and after >= 0 else ""
    return "panel %s, column %s, shown %s to %s pt, stored %s to %s%s" % (
        resize.get("i", "-"), resize.get("column", "-"), resize.get("width_before", "-"), resize.get("width_after", "-"),
        resize.get("stored_before", "-"), resize.get("stored_after", "-"), moved)


def panels_failures(launch):
    """What went wrong in a launch's panels trial: how it ended, steps that didn't settle or have no lines, captures."""
    trial = panels_trial_of(launch)
    if trial is None:
        return []
    failed = []
    status = trial.end_fields.get("status")
    if status not in ("ok", "timeout"):
        failed.append("the trial ended %s" % (status or "unfinished"))
    seen = [step.get("step") for step in launch.panels_steps]
    for name in panels_steps_of(launch):
        if name not in seen:
            failed.append("no step %s" % name)
    for step in launch.panels_steps:
        if step.get("settle") != "ok":
            failed.append("step %s didn't settle in 30 s" % step.get("step", "-"))
        if not any(line.get("step") == step.get("step") for line in launch.panel_lines):
            failed.append("step %s has no panel lines" % step.get("step", "-"))
    for step, fields in launch.panels_pngs:
        if fields.get("status") != "ok":
            failed.append("the window capture at step %s failed: %s" % (step, fields.get("reason", "-")))
    return failed


def panels_summary(folder):
    """One launch's panels trial in a line, for the driver."""
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    read_events(launch)
    trial = panels_trial_of(launch)
    if trial is None:
        return "no panels trial in this launch"
    panels = sorted({to_int(line.get("i"), -1) for line in launch.panel_lines})
    hosts = ", ".join("%d host=%s" % (i, next(line.get("host", "-") for line in launch.panel_lines if to_int(line.get("i"), -1) == i))
                      for i in panels)
    steps = panels_steps_of(launch)
    settled = sum(1 for step in launch.panels_steps if step.get("settle") == "ok" and step.get("step") in steps)
    captured = sum(1 for step, fields in launch.panels_pngs if fields.get("status") == "ok" and step in steps)
    text = "%d panels (%s); %d of %d steps settled; %d window captures; resize: %s; ended %s" % (
        len(panels), hosts or "none", settled, len(steps), captured, panels_resize_text(launch) or "none",
        trial.end_fields.get("status") or "unfinished")
    if launch.bound_steps:
        text += "; bound steps: %d of %d settled" % (sum(1 for step in launch.bound_steps if step.get("settle") == "ok"),
                                                    len(BOUND_STEPS))
    if menu_preview_asked(launch):
        text += "; menu preview: " + menu_preview_verdict(folder)
    binds = panels_binds_text(launch)
    if binds:
        text += "; binds: " + binds
    failed = panels_failures(launch)
    return text if not failed else text + "; failed: " + "; ".join(failed)


def panels_binds_text(launch):
    """Each panel's jl_bind as it parsed it, and from W2 the text's form and what it names, from its first line: whether the
    host keeps a layout line's braces (bind=guid, bind_form=braces) or not (bind=unknown, bind_form=bare). Empty when every
    panel is plainly active."""
    first = {}
    for line in launch.panel_lines:
        first.setdefault(to_int(line.get("i"), -1), line)
    # A W2 probe's lines all have bind_form; the first such line for each panel, where there is one.
    for line in launch.panel_lines:
        i = to_int(line.get("i"), -1)
        if "bind_form" in line and "bind_form" not in first[i]:
            first[i] = line
    if all(line.get("bind", "active") == "active" and line.get("bind_form", "-") in ("-", "active") for line in first.values()):
        return ""
    return ", ".join("%d %s" % (i, "/".join(v for v in (line.get("bind", "-"), line.get("bind_form"), line.get("bind_ref"))
                                            if v is not None)) for i, line in sorted(first.items()))


def panels_lines(launches):
    """Each panel at each step of a panels trial, or nothing with no such launch."""
    runs = [l for l in sorted(launches, key=lambda l: l.rep) if panels_trial_of(l) is not None]
    if not runs:
        return []
    lines = ["## Panels", "",
             "Every panel in the real window, from the layout the run copy was given, through four steps: glass0, glass1 and "
             "header set settings through the probe's config overlay, and resize drags a column of the first visible panel "
             "the shell's parameters reached, else the first visible one, 40 pt in 4 ticks. A line per panel once its step "
             "has settled: its settings applied in every panel, every cover in view answered and drawn, then a second with "
             "no draw, or 30 s. scroll_top and scroll_h are the scroll view's top and height, in points from the panel's "
             "top. band_pt is clip_w less content_w. alpha0_pct is from a render of the panel offscreen, bg_rgb "
             "from the window capture under what that render has most of. style is the display style the panel's view "
             "took (0 List, 1 Rows, 2 Grid; - from a probe before Y4), and header_hidden follows it; style_pin the one its "
             "jl_style fixes (W8; - for none or from an older probe). With the plan's global_rows (styles-pinned.txt) a "
             "fifth step writes display_style 1, and \"Pinned style\" below holds its checks. Not a timing trial, and no "
             "verdict here.", ""]
    for launch in runs:
        if len(runs) > 1:
            lines.extend(["### %s" % launch.describe(), ""])
        lines.append("Steps: %s." % (panels_settle_text(launch) or "none"))
        resize = panels_resize_text(launch)
        if resize:
            lines.append("Resize: %s." % resize)
        captured = [fields.get("file") for _, fields in launch.panels_pngs if fields.get("status") == "ok"]
        lines.append("Window captures: %d of %d steps, %s in the launch's folder: they show the library." % (
            len(captured), len(launch.panels_steps), ", ".join(captured) if captured else "none"))
        if launch.panels_hold:
            lines.append("Held %s s after the last step, window %s." % (launch.panels_hold.get("s", "-"),
                                                                       launch.panels_hold.get("window", "-")))
        lines.extend(["", "| %s |" % " | ".join(PANELS_COLUMNS), "|%s" % ("---|" * len(PANELS_COLUMNS))])
        for record in sorted(launch.panel_lines, key=panels_step_order):
            lines.append("| %s |" % " | ".join(record.get(column, "-") for column in PANELS_COLUMNS))
        lines.append("")
        lines.extend(menu_preview_lines(launch))
    return lines


def panels_flags(launches):
    return ["the panels trial, %s: %s" % (launch.describe(), what)
            for launch in launches if panels_trial_of(launch) is not None for what in panels_failures(launch)] + \
        ["the menu preview, %s: %s" % (launch.describe(), what)
         for launch in launches if menu_preview_asked(launch) for what in menu_preview_failures(launch)]


def menu_preview_asked(launch):
    """The panels trial's plan asked for the menu preview (Y14): its trial_begin says menu_preview=1."""
    trial = panels_trial_of(launch)
    return trial is not None and trial.fields.get("menu_preview") == "1"


def menu_preview_checks(launch):
    """The menu preview's checks (Y14): (what, passed, what it rests on). Nothing with no line."""
    menu = launch.menu_preview
    if not menu:
        return [("The menu preview ran", False, "no menu_preview line")]
    if menu.get("status") != "ok":
        return [("The menu preview ran", False, "status %s" % menu.get("status", "-"))]
    others = menu.get("others_unchanged", "-")
    return [
        ("The menu tracked", menu.get("tracking") == "1",
         "the highlight %s ms after the pop, the cancel at %s ms, the pop returned at %s ms; the safety cancel %s; the "
         "highlight found %s" % (menu.get("highlight_ms", "-"), menu.get("cancel_ms", "-"), menu.get("returned_ms", "-"),
                                 "fired" if menu.get("safety") == "1" else "not needed",
                                 {"1": "the menu", "3": "the menu, opened through its delegate",
                                  "0": "no menu"}.get(menu.get("highlight", "-"), menu.get("highlight", "-")))),
        ("The panel drew while the menu was open", to_int(menu.get("draws_tracking"), 0) >= 1,
         "%s draws between the highlight and the cancel (C2: with none, choosing applies and resting previews nothing)" %
         menu.get("draws_tracking", "-")),
        ("The preview showed in the panel while the menu was open", menu.get("preview_shown") == "1",
         "its render then %s px apart from before the menu outside the scrollers; a session under way: %s" % (
             menu.get("preview_diff_px", "-"), "yes" if menu.get("active_during") == "1" else "no")),
        ("The panel came back as it was", menu.get("final_equal") == "1" and menu.get("settle") == "ok",
         "settled %s; %s px apart from before the menu outside the scrollers" % (menu.get("settle", "-"),
                                                                                 menu.get("final_diff_px", "-"))),
        ("The other panels didn't change", others in ("1", "-"),
         "%s other panels; %s px apart at most, while it tracked and after" % (menu.get("others", "-"),
                                                                               menu.get("others_diff_px", "-"))
         if others != "-" else "no other visible panel"),
        ("Nothing was stored", to_int(menu.get("config_writes")) == 0,
         "%s config writes (%s)" % (menu.get("config_writes", "-"), menu.get("keys_written", "-"))),
        ("No preview session was left", menu.get("active_after") == "0", "a session after it: %s" % (
            "yes" if menu.get("active_after") == "1" else "no")),
    ]


def menu_preview_failures(launch):
    return [what for what, passed, _ in menu_preview_checks(launch) if not passed]


def menu_preview_verdict(folder):
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    read_events(launch)
    if not menu_preview_asked(launch):
        return "fail: no menu preview in this launch"
    failed = menu_preview_failures(launch) + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def menu_preview_lines(launch):
    """The menu preview's checks and what the menu did, in order, or nothing when the plan didn't ask for it."""
    if not menu_preview_asked(launch):
        return []
    lines = ["Menu preview (Y14): the track menu popped on the right-click path of panel %s, Grid medium highlighted in "
             "its Display Style menu, the tracking cancelled; menu_preview-first, -tracking and -final.png in the launch's "
             "folder." % launch.menu_preview.get("i", "-"), "",
             "| Check | Result | What it rests on |", "|---|---|---|"]
    for what, passed, evidence in menu_preview_checks(launch):
        lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
    lines.extend(["", "In order: %s." % launch.menu_preview.get("order", "-"), ""])
    return lines


# The pinned style (W8, D221, "Pinned style" in docs/OPEN_PATH_PROBE.md): styles-pinned.txt's jl_style=grid beside a plain
# panel, through the four panels steps and global_rows, which writes display_style 1 over the run-wide pin's List (D183).
PINNED_STYLE = "grid"
PINNED_STYLE_VALUE = "2"
PINNED_CHECK_RAN = "The plan asked for global_rows, and the trial ran to its end with all five steps settled"
PINNED_CHECK_LAYOUT = "Two visible panels: one with jl_style=grid, one with none"
PINNED_CHECK_PINNED = "The pinned panel shows Grid with no column header at every step, global_rows included (D221)"
PINNED_CHECK_PLAIN = "The plain panel shows List with its header until global_rows, and Rows with none from it"


def styles_pinned_asked(launch):
    """The panels trial's plan asked for global_rows (W8)."""
    trial = panels_trial_of(launch)
    return trial is not None and plan_trial(launch, trial).get("global_rows") == 1


def styles_pinned_panels(launch):
    """The panel indices with jl_style=grid and with none, from every line of the launch."""
    pinned = sorted({to_int(l.get("i"), -1) for l in launch.panel_lines if l.get("style_pin") == PINNED_STYLE})
    plain = sorted({to_int(l.get("i"), -1) for l in launch.panel_lines if l.get("style_pin") == "-"})
    return pinned, plain


def styles_pinned_problems(launch, panel, wanted):
    """What one panel showed against wanted, {step: (style, header_hidden)}, at each step."""
    problems = []
    for step, (style, hidden) in wanted.items():
        line = next((l for l in launch.panel_lines if l.get("step") == step and to_int(l.get("i"), -1) == panel), None)
        if line is None:
            problems.append("%s: no line" % step)
        elif (line.get("style"), line.get("header_hidden")) != (style, hidden):
            problems.append("%s: style=%s header_hidden=%s" % (step, line.get("style", "-"), line.get("header_hidden", "-")))
    return problems


def styles_pinned_checks(launch):
    """The pinned style's checks (W8): (what, passed, what it rests on)."""
    trial = panels_trial_of(launch)
    if trial is None:
        return [(PINNED_CHECK_RAN, False, "no panels trial in this launch")]
    steps = {fields.get("step"): fields for fields in launch.panels_steps}
    unsettled = [step for step in PANELS_ORDER if (steps.get(step) or {}).get("settle") != "ok"]
    status = trial.end_fields.get("status")
    asked = styles_pinned_asked(launch)
    noted = trial.fields.get("global_rows") == "1"
    checks = [(PINNED_CHECK_RAN, asked and noted and status == "ok" and not unsettled,
               "the plan %s, the probe %s; ended %s%s" % (
                   "asked" if asked else "didn't ask", "noted it" if noted else "didn't note it", status or "unfinished",
                   "; not settled: %s" % ", ".join(unsettled) if unsettled else ""))]
    pinned, plain = styles_pinned_panels(launch)
    hidden = sorted({to_int(l.get("i"), -1) for l in launch.panel_lines if l.get("hidden") != "0"})
    panels = sorted({to_int(l.get("i"), -1) for l in launch.panel_lines})
    checks.append((PINNED_CHECK_LAYOUT, len(panels) == 2 and len(pinned) == 1 and len(plain) == 1 and not hidden,
                   "%d panels; jl_style=grid: %s; none: %s; hidden: %s" % (
                       len(panels), ", ".join(map(str, pinned)) or "none", ", ".join(map(str, plain)) or "none",
                       ", ".join(map(str, hidden)) or "none")))
    if len(pinned) == 1:
        problems = styles_pinned_problems(launch, pinned[0], {step: (PINNED_STYLE_VALUE, "1") for step in PANELS_ORDER})
        checks.append((PINNED_CHECK_PINNED, not problems,
                       "; ".join(problems[:4]) if problems else "panel %d: style=2 header_hidden=1 at %d steps" % (
                           pinned[0], len(PANELS_ORDER))))
    else:
        checks.append((PINNED_CHECK_PINNED, False, "no one panel with jl_style=grid"))
    if len(plain) == 1:
        wanted = {step: ("0", "0") for step in PANELS_STEPS}
        wanted[PANELS_GLOBAL_ROWS] = ("1", "1")
        problems = styles_pinned_problems(launch, plain[0], wanted)
        checks.append((PINNED_CHECK_PLAIN, not problems,
                       "; ".join(problems[:4]) if problems else
                       "panel %d: style=0 header_hidden=0 at the four steps, style=1 header_hidden=1 at global_rows" % plain[0]))
    else:
        checks.append((PINNED_CHECK_PLAIN, False, "no one panel with no jl_style"))
    return checks


def styles_pinned_failures(launch):
    return [what for what, passed, _ in styles_pinned_checks(launch) if not passed] + guard_failures(launch)


def styles_pinned_verdict(folder):
    """One styles-pinned launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if panels_trial_of(launch) is None:
        return "fail: no panels trial in this launch"
    failed = styles_pinned_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def styles_pinned_lines(launches):
    """The pinned style's checks, launch by launch, or nothing for a label with none."""
    taken = [l for l in launches if styles_pinned_asked(l)]
    if not taken:
        return []
    lines = ["## Pinned style", "",
             "jl_style=grid beside a plain panel (W8, \"Pinned style\" in docs/OPEN_PATH_PROBE.md), through the four panels "
             "steps, then global_rows, which writes display_style 1 through the probe's config overlay over the run-wide "
             "pin's List (D183).", ""]
    for launch in taken:
        checks = styles_pinned_checks(launch)
        failed = styles_pinned_failures(launch)
        lines.extend(["%s: %s." % (launch.describe(), "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


def styles_pinned_flags(launches):
    return ["the pinned style, %s: %s" % (launch.describe(), what)
            for launch in launches if styles_pinned_asked(launch)
            for what, passed, _ in styles_pinned_checks(launch) if not passed]


# The panels trial's bound steps (W2, "Bound panels"): bound panels against the active playlist. The verdicts are the
# phase 7 exit's (p7-design.md section 4, W2): bound for bound-pair.txt, mixed for bound-mixed.txt. A panel plays its part
# by what its jl_bind names (bind_ref), which the probe reads from the text the host passed, so a build that doesn't act on
# jl_bind yet fails them on what its panels show, not on missing fields.
BOUND_STEPS = ("bound_start", "switch", "edit_active", "edit_bound", "select_active", "select_bound", "undo_bound",
               "queue_bound", "focus_bound", "focus_active", "drag_bound", "drag_bound_active", "put_back")
# select_bound's rows 0-4, and what Q queues from them; also what B holds at focus_bound (in bound-mixed, where B is A,
# focus_bound selects them again through the host, as undo_bound took them back).
BOUND_SELECTED = 5
BOUND_QUEUED = 5
# select_active's rows 0-2 of S, through the host: what the Active panel holds then.
BOUND_SELECT_ACTIVE = 3
# What drag_bound and drag_bound_active drag: a panel's rows 0-4 (W5, K6).
BOUND_DRAGGED = 5
# A bound step's record, as the steps table's columns.
BOUND_STEP_COLUMNS = ("step", "settle", "driven", "why", "via", "active", "s_count", "f10k_count", "f50k_count", "f10k_order",
                      "f50k_order", "f10k_undo", "queue", "queue_f10k", "queue_f50k", "queue_s", "selection", "restored",
                      "pre_sel", "pre_selection", "drag_indices", "drag_source", "drag_ref", "drag_paths", "drag_active")
# Checks a verdict shows and doesn't gate yet, as the step that makes them pass comes later. The report marks a failing
# one "fail, not gated yet"; the verdict, the driver's exit and the flags leave it out. None now: mixed's Properties half
# (K6) was the one, and W6 gates it.
UNGATED_CHECKS = ()


def guard_failures(launch):
    """K2's gate, in every verdict (D233): a launch with any "# guard" line fails, whatever its own checks say. The probe
    writes one for each stop of playback, at arming or a later start, and for a guard that couldn't check or stop."""
    return ["the playback guard stopped playback %d times (K2)" % launch.guard_stops] if launch.guard_stops else []


def gated_failures(checks):
    """The checks a verdict fails on: those not passed, but for UNGATED_CHECKS."""
    return [what for what, passed, _ in checks if not passed and what not in UNGATED_CHECKS]


def check_result(what, passed):
    """A check's Result cell: pass, FAIL, or for an ungated one that fails, what says it isn't gated."""
    if passed:
        return "pass"
    return "fail, not gated yet" if what in UNGATED_CHECKS else "FAIL"


# What each panel shows, as the bound panels table's columns.
BOUND_PANEL_COLUMNS = ("step", "i", "bind", "bind_form", "bind_ref", "ref", "count", "top_index", "active", "sel", "focus",
                       "opens", "rows_hash", "text_ok", "s_differs", "draws", "band", "band_h", "header_h", "scroll_top")
BOUND_CHECK_STEPS = ("ref", "count", "top_index", "rows_hash", "opens")


def bound_layout_of(launch):
    """The plan's bound_layout for the panels trial: pair, mixed, one, or None with no bound steps asked for."""
    trial = panels_trial_of(launch)
    spec = plan_trial(launch, trial) if trial is not None else {}
    if spec.get("bound_steps") != 1:
        return None
    return spec.get("bound_layout") or "-"


def bound_panel_lines(launch):
    """The panel lines of the bound steps, as {step: {i: fields}}."""
    lines = defaultdict(dict)
    for line in launch.panel_lines:
        if line.get("step") in BOUND_STEPS:
            lines[line["step"]][to_int(line.get("i"), -1)] = line
    return lines


def bound_step_record(launch, name):
    return next((step for step in launch.bound_steps if step.get("step") == name), {})


def bound_parts(launch):
    """Which panel plays which part, from bound_start's lines: the visible ones, the one bound to the 10k fixture, the one
    bound to the 50k fixture, and the first with no GUID in its jl_bind (the Active one)."""
    start = bound_panel_lines(launch).get("bound_start", {})
    visible = [i for i, line in sorted(start.items()) if line.get("hidden") == "0"]
    a = next((i for i in visible if start[i].get("bind_ref") == "f10k"), None)
    b = next((i for i in visible if start[i].get("bind_ref") == "f50k"), None)
    active = next((i for i in visible if start[i].get("bind_ref") == "-"), None)
    return visible, a, b, active


def frame_x(line):
    return (line.get("frame_px") or "-").split(",")[0]


def bound_steps_ran(launch, optional=()):
    """Every bound step has its record and settled, and was driven but for those in optional, which may say no_panel."""
    problems = []
    for name in BOUND_STEPS:
        record = bound_step_record(launch, name)
        if not record:
            problems.append("no step %s" % name)
            continue
        if record.get("settle") != "ok":
            problems.append("%s didn't settle" % name)
        if record.get("driven") != "1" and not (name in optional and record.get("why") == "no_panel"):
            problems.append("%s wasn't driven: %s" % (name, record.get("why", "-")))
    return problems


def bound_field(lines, step, i, field):
    return lines.get(step, {}).get(i, {}).get(field)


def bound_layout_check(launch, want):
    """Two visible panels side by side, with the binds the layout gives them: (passed, evidence)."""
    lines = bound_panel_lines(launch)
    start = lines.get("bound_start", {})
    visible, a, b, active = bound_parts(launch)
    said = "; ".join("panel %d at x %s, bind=%s, its jl_bind %s, naming %s" % (
        i, frame_x(start[i]), start[i].get("bind", "-"), start[i].get("bind_form", "-"), start[i].get("bind_ref", "-"))
        for i in visible) or "no visible panel at bound_start"
    side_by_side = len(visible) == 2 and frame_x(start[visible[0]]) != frame_x(start[visible[1]])
    if want == "pair":
        return side_by_side and a is not None and b is not None, said
    return side_by_side and a is not None and active is not None, said


def bound_shown_check(launch, expect):
    """Each panel shows what expect says at every bound step, with text_ok 1: (passed, evidence). expect: [(i, ref or
    None for the active playlist's class)]."""
    lines = bound_panel_lines(launch)
    problems = []
    for name in BOUND_STEPS:
        active = bound_step_record(launch, name).get("active")
        for i, ref in expect:
            line = lines.get(name, {}).get(i)
            if line is None:
                problems.append("panel %d has no line at %s" % (i, name))
                continue
            wanted = ref if ref is not None else active
            if line.get("ref") != wanted:
                problems.append("panel %d showed %s at %s, not %s" % (i, line.get("ref", "-"), name, wanted))
            if line.get("text_ok") != "1":
                problems.append("panel %d's text_ok %s at %s" % (i, line.get("text_ok", "-"), name))
    return not problems, "; ".join(problems[:4]) + (" and %d more" % (len(problems) - 4) if len(problems) > 4 else "") \
        if problems else "every bound step, each panel its own playlist, text_ok 1"


def bound_band_check(launch, bound, plain=()):
    """W7's band (D224) at every bound step: each panel in bound has its band naming its playlist (band=name, band_h above
    0) with the list under band and column header (scroll_top is band_h plus header_h, header_h 0 where the header is
    hidden); each in plain, an Active panel, has none (band=-, band_h 0) and its list under the header alone, as before
    the band. A step with no line for a panel is the shown check's to name; no line at all fails. (passed, evidence)."""
    lines = bound_panel_lines(launch)
    problems = []
    seen = 0
    for name in BOUND_STEPS:
        for i in tuple(bound) + tuple(plain):
            line = lines.get(name, {}).get(i)
            if line is None:
                continue
            seen += 1
            band, top = line.get("band", "-"), to_float(line.get("scroll_top"))
            band_h, header_h = to_float(line.get("band_h")), to_float(line.get("header_h"))
            if band_h is None or header_h is None or top is None:
                problems.append("panel %d at %s: band_h %s, header_h %s, scroll_top %s (a probe from before W7?)" % (
                    i, name, line.get("band_h", "-"), line.get("header_h", "-"), line.get("scroll_top", "-")))
                continue
            if i in bound and (band != "name" or band_h <= 0):
                problems.append("panel %d at %s: band=%s band_h %.2f, not its playlist's name" % (i, name, band, band_h))
            if i in plain and (band != "-" or band_h != 0):
                problems.append("panel %d (Active) at %s: band=%s band_h %.2f, where it has none" % (i, name, band, band_h))
            if abs(top - (band_h + header_h)) > 0.011:
                problems.append("panel %d at %s: scroll_top %.2f, band_h %.2f plus header_h %.2f is %.2f" % (
                    i, name, top, band_h, header_h, band_h + header_h))
    if not seen:
        return False, "no panel line at any bound step"
    if problems:
        return False, "; ".join(problems[:4]) + (" and %d more" % (len(problems) - 4) if len(problems) > 4 else "")
    start = lines.get("bound_start", {})
    said = ", ".join("panel %d band=%s, scroll_top %s = band_h %s + header_h %s" % (
        i, start[i].get("band", "-"), start[i].get("scroll_top", "-"), start[i].get("band_h", "-"), start[i].get("header_h", "-"))
        for i in tuple(bound) + tuple(plain) if i in start)
    return True, "at every bound step; at bound_start " + (said or "no line")


def bound_checks(launch):
    """The bound verdict, the phase 7 exit (W2): (what, passed, what it rests on), for bound-pair.txt. W7 adds the band."""
    if not launch.bound_steps:
        return [("The bound steps ran", False, "no bound_step line: a probe build from before W2, or no bound_steps in "
                                               "the plan")]
    lines = bound_panel_lines(launch)
    _, a, b, _ = bound_parts(launch)
    checks = []
    passed, said = bound_layout_check(launch, "pair")
    checks.append(("Two visible panels side by side, bound to the 10k and the 50k fixture", passed, said))
    ran = bound_steps_ran(launch, optional=("focus_active",))
    checks.append(("Every bound step ran and settled", not ran, "; ".join(ran) or "all %d" % len(BOUND_STEPS)))
    if a is None or b is None:
        checks.append(("Each panel shows the playlist its jl_bind names", False, "no panel bound to each fixture"))
        return checks
    passed, said = bound_shown_check(launch, [(a, "f10k"), (b, "f50k")])
    checks.append(("Each panel shows the playlist its jl_bind names, with text_ok 1, at every bound step", passed, said))
    passed, said = bound_band_check(launch, (a, b))
    checks.append(("Each panel's band names its playlist above the column header: scroll_top is band_h plus header_h (W7)",
                   passed, said))

    def field(step, i, name):
        return bound_field(lines, step, i, name)

    def num(step, i, name):
        return to_int(field(step, i, name))

    moved = ["panel %d's %s at %s: %s, at bound_start %s" % (i, name, step, field(step, i, name), field("bound_start", i, name))
             for step in ("switch", "edit_active") for i in (a, b) for name in BOUND_CHECK_STEPS
             if field(step, i, name) != field("bound_start", i, name)]
    switched = bound_step_record(launch, "switch").get("active") == "scratch"
    checks.append(("The switch and an edit of the active playlist leave both panels as they were",
                   switched and not moved, ("S wasn't made active; " if not switched else "") +
                   ("; ".join(moved) if moved else "ref, count, top_index, rows_hash and opens as at bound_start")))
    rose = num("edit_bound", a, "count") is not None and num("edit_active", a, "count") is not None and \
        num("edit_bound", a, "count") == num("edit_active", a, "count") + 1
    others = field("edit_bound", b, "count") == field("edit_active", b, "count")
    as_edit = field("edit_bound", a, "opens") == field("edit_active", a, "opens")
    drew = (num("edit_bound", a, "draws") or 0) >= 1
    checks.append(("An edit of the 10k fixture reaches only its panel, as an edit", rose and others and as_edit and drew,
                   "panel %d's count %s to %s, opens %s to %s, %s draws; panel %d's count %s to %s" % (
                       a, field("edit_active", a, "count"), field("edit_bound", a, "count"), field("edit_active", a, "opens"),
                       field("edit_bound", a, "opens"), field("edit_bound", a, "draws"), b,
                       field("edit_active", b, "count"), field("edit_bound", b, "count"))))
    active_kept = all(field("select_active", i, "sel") == field("edit_bound", i, "sel") for i in (a, b))
    bound_sel = num("select_bound", b, "sel") == BOUND_SELECTED and \
        field("select_bound", a, "sel") == field("select_active", a, "sel")
    checks.append(("A selection in the active playlist changes neither panel's; one through the 50k fixture's panel only "
                   "its own", active_kept and bound_sel,
                   "select_active: panel %d sel %s to %s, panel %d %s to %s; select_bound: panel %d sel %s (%d wanted), "
                   "panel %d %s to %s" % (
                       a, field("edit_bound", a, "sel"), field("select_active", a, "sel"), b, field("edit_bound", b, "sel"),
                       field("select_active", b, "sel"), b, field("select_bound", b, "sel"), BOUND_SELECTED, a,
                       field("select_active", a, "sel"), field("select_bound", a, "sel"))))
    undo = bound_step_record(launch, "undo_bound")
    before = bound_step_record(launch, "select_bound")
    back = num("undo_bound", a, "count") is not None and num("undo_bound", a, "count") == num("bound_start", a, "count")
    s_kept = undo.get("s_count") is not None and undo.get("s_count") == before.get("s_count")
    checks.append(("Cmd+Z in the 10k fixture's panel undoes its edit, and not the active playlist's", back and s_kept,
                   "panel %d's count %s, at bound_start %s; S's count %s, before it %s" % (
                       a, field("undo_bound", a, "count"), field("bound_start", a, "count"), undo.get("s_count", "-"),
                       before.get("s_count", "-"))))
    queued = bound_step_record(launch, "queue_bound")
    added = (to_int(queued.get("queue"), 0) - to_int(undo.get("queue"), 0),
             to_int(queued.get("queue_f50k"), 0) - to_int(undo.get("queue_f50k"), 0))
    checks.append(("Q in the 50k fixture's panel queues its own tracks", added == (BOUND_QUEUED, BOUND_QUEUED),
                   "%d entries added, %d naming the 50k fixture (%d wanted)" % (added[0], added[1], BOUND_QUEUED)))
    differs = [i for i in (a, b) if field("switch", i, "s_differs") != "1"]
    checks.append(("S differs from each bound panel's rows in view, so text_ok can fail (K7)", not differs,
                   "s_differs at switch: %s" % ", ".join("panel %d %s" % (i, field("switch", i, "s_differs")) for i in (a, b))))
    # K6: D220's writer side. drag_bound reads B's drag back with S active, drag_bound_active A's once its playlist is.
    first, then = bound_step_record(launch, "drag_bound"), bound_step_record(launch, "drag_bound_active")
    dragged = str(BOUND_DRAGGED)

    def drag_text(name, record):
        return "%s with %s active: %s indices, sourcePlaylist %s, sourceRef %s, %s paths" % (
            name, record.get("drag_active", "-"), record.get("drag_indices", "-"), record.get("drag_source", "-"),
            record.get("drag_ref", "-"), record.get("drag_paths", "-"))
    off_active = first.get("drag_active") == "scratch" and first.get("drag_indices") == "0" and \
        first.get("drag_source") == "f50k" and first.get("drag_ref") == "f50k" and first.get("drag_paths") == dragged
    on_active = then.get("drag_active") == "f10k" and then.get("drag_indices") == dragged and \
        then.get("drag_source") == "f10k" and then.get("drag_ref") == "f10k" and then.get("drag_paths") == dragged
    checks.append(("A drag from the 50k fixture's panel, S active, archives no indices but its source and ref; one from the "
                   "10k fixture's, its playlist active, its indices (D220)", off_active and on_active,
                   "%s; %s" % (drag_text("drag_bound", first), drag_text("drag_bound_active", then))))
    start, end = bound_step_record(launch, "bound_start"), bound_step_record(launch, "put_back")
    orders = all(end.get(k) is not None and end.get(k) == start.get(k) for k in ("f10k_order", "f50k_order"))
    png = any(step == "put_back" and fields.get("status") == "ok" for step, fields in launch.panels_pngs)
    checks.append(("Put back: the fixtures as they were, S gone, the window's image kept",
                   orders and end.get("s_count") == "gone" and png,
                   "order hashes %s; S %s; panels-put_back.png %s%s" % (
                       "as at bound_start" if orders else "changed", end.get("s_count", "-"), "kept" if png else "missing",
                       "; the 10k fixture's track was taken out by put_back, as no undo had" if end.get("restored") == "1"
                       else "")))
    return checks


def mixed_checks(launch):
    """The mixed verdict (W2), for bound-mixed.txt: the Active panel never reopens on bound edits, and Properties follow
    first responder. The second half is W6's (K6), which gates it. It holds the bound panel's selection at focus_bound
    to the 5 rows the probe selected before it, so a bound panel that sets an empty selection can't pass on an empty one,
    and (A1) holds the step's line to those 5 having reached the bound panel a poll before the focus change (pre_sel) with
    Properties not showing them yet (pre_selection), so it's the first responder change that moved Properties, not the
    selection's arrival. D209's other half, the bound panel's own selection changing while its view is first responder:
    select_bound's click, made after the panel became first responder as in the app (Properties then in pre_selection),
    undo_bound's Cmd+Z, which puts back the undo point's selection, and (W6f) edit_bound's track added selected with the
    panel first responder, an edit the session builds on (editFinished). And (the W6f review) the other side of it:
    select_active's selection in the active playlist, with the bound panel still first responder from edit_bound, leaves
    Properties the bound panel's, as the Active panel let go of tracking at its set."""
    if not launch.bound_steps:
        return [("The bound steps ran", False, "no bound_step line: a probe build from before W2, or no bound_steps in "
                                               "the plan")]
    lines = bound_panel_lines(launch)
    _, a, _, active = bound_parts(launch)
    checks = []
    passed, said = bound_layout_check(launch, "mixed")
    checks.append(("Two visible panels side by side, one Active and one bound to the 10k fixture", passed, said))
    ran = bound_steps_ran(launch)
    checks.append(("Every bound step ran and settled", not ran, "; ".join(ran) or "all %d" % len(BOUND_STEPS)))
    if a is None or active is None:
        checks.append(("Each panel shows its own playlist", False, "no Active panel and one bound to the 10k fixture"))
        return checks
    passed, said = bound_shown_check(launch, [(a, "f10k"), (active, None)])
    checks.append(("Each panel shows its own playlist, with text_ok 1, at every bound step", passed, said))
    passed, said = bound_band_check(launch, (a,), (active,))
    checks.append(("The bound panel's band names its playlist above the column header, and the Active panel has none (W7)",
                   passed, said))

    def field(step, i, name):
        return bound_field(lines, step, i, name)

    pairs = (("edit_active", "edit_bound"), ("select_active", "select_bound"), ("select_bound", "undo_bound"),
             ("undo_bound", "queue_bound"))
    reopened = ["%s %s to %s" % (after, field(before, active, "opens"), field(after, active, "opens"))
                for before, after in pairs if field(after, active, "opens") != field(before, active, "opens")]
    edited = bound_step_record(launch, "edit_bound")
    previous = bound_step_record(launch, "edit_active")
    really = edited.get("driven") == "1" and to_int(edited.get("f10k_count")) is not None and \
        to_int(edited.get("f10k_count")) == (to_int(previous.get("f10k_count"), -2) + 1)
    checks.append(("The Active panel never reopens on bound edits", really and not reopened,
                   ("the 10k fixture wasn't edited; " if not really else "") +
                   ("panel %d's opens moved at %s" % (active, ", ".join(reopened)) if reopened else
                    "panel %d's opens %s from edit_active to queue_bound" % (active, field("queue_bound", active, "opens")))))
    bound_focus, active_focus = bound_step_record(launch, "focus_bound"), bound_step_record(launch, "focus_active")
    bound_sel, active_sel = field("focus_bound", a, "sel"), field("focus_active", active, "sel")
    known = bound_sel == str(BOUND_SELECTED)
    pre_sel, pre_selection = bound_focus.get("pre_sel", "-"), bound_focus.get("pre_selection", "-")
    heard = pre_sel == str(BOUND_SELECTED)
    moved = pre_selection.isdigit() and pre_selection != bound_sel
    follows = bound_focus.get("driven") == "1" and active_focus.get("driven") == "1" and known and heard and moved and \
        bound_focus.get("selection") == bound_sel and active_focus.get("selection") == active_sel and bound_sel != active_sel
    if not known:
        caveat = "; the bound panel's selection isn't the %d rows focus_bound selects, so this tells nothing" % BOUND_SELECTED
    elif not heard:
        caveat = ("; the %d rows hadn't reached the bound panel before the focus change, so this can't tell the focus change "
                  "from their arrival" % BOUND_SELECTED)
    elif not moved:
        caveat = ("; Properties already showed %s before the focus change, so the focus change didn't move it" % pre_selection
                  if pre_selection.isdigit() else "; Properties before the focus change wasn't read")
    elif bound_sel == active_sel:
        caveat = "; the two selections are the same size, so this tells nothing"
    else:
        caveat = ""
    checks.append(("Properties follow first responder (W6)", follows,
                   "before the focus change, the bound panel's selection %s and Properties %s; with the bound panel first "
                   "responder, Properties %s and its selection %s; with the Active one, %s and %s%s" % (
                       pre_sel, pre_selection, bound_focus.get("selection", "-"), bound_sel,
                       active_focus.get("selection", "-"), active_sel, caveat)))
    # D209's other half: a bound panel whose view is first responder sets its tracks again as its selection changes.
    # select_bound makes the panel first responder before its click, as -[NSWindow sendEvent:] does, so the set at
    # becoming first responder has what it held before (Properties then: pre_selection), and the clicked 5 reach
    # Properties only through the selection change that follows. B is A here, still first responder at undo_bound, whose
    # Cmd+Z puts back the undo point's selection (edit_bound's, from before the click), which reaches Properties through
    # the list's reopen. That one tells something only with Properties showing the 5 before it: with the click's set
    # missing too, Properties would still show the undo point's count from becoming first responder.
    clicked, undone = bound_step_record(launch, "select_bound"), bound_step_record(launch, "undo_bound")
    click_sel, undo_sel = field("select_bound", a, "sel"), field("undo_bound", a, "sel")
    before_click = clicked.get("pre_selection", "-")
    known_click = click_sel == str(BOUND_SELECTED)
    moved_click = before_click.isdigit() and before_click != click_sel
    follows_click = clicked.get("driven") == "1" and known_click and moved_click and clicked.get("selection") == click_sel
    if not known_click:
        caveat = "; the bound panel's selection isn't the %d rows select_bound clicks, so this tells nothing" % BOUND_SELECTED
    elif not moved_click:
        caveat = ("; Properties already showed %s before the click, so the click didn't move it" % before_click
                  if before_click.isdigit() else "; Properties before the click wasn't read")
    else:
        caveat = ""
    checks.append(("Properties follow a click in the bound panel, its view first responder (W6)", follows_click,
                   "with the bound panel first responder, before the click its selection %s and Properties %s; after it, "
                   "its selection %s and Properties %s%s" % (clicked.get("pre_sel", "-"), before_click, click_sel,
                                                            clicked.get("selection", "-"), caveat)))
    shown_before = clicked.get("selection") == click_sel
    moved_undo = undo_sel is not None and undo_sel.isdigit() and undo_sel != click_sel
    follows_undo = undone.get("driven") == "1" and known_click and shown_before and moved_undo and \
        undone.get("selection") == undo_sel
    if not known_click:
        caveat = "; the bound panel's selection before it isn't the %d rows select_bound clicked, so this tells nothing" % (
            BOUND_SELECTED)
    elif not shown_before:
        caveat = "; Properties didn't show the clicked %s before Cmd+Z, so this tells nothing" % click_sel
    elif not moved_undo:
        caveat = "; Cmd+Z left the bound panel's selection at %s, so this tells nothing" % (undo_sel or "-")
    else:
        caveat = ""
    checks.append(("Properties follow the selection Cmd+Z puts back in the bound panel (W6)", follows_undo,
                   "before Cmd+Z, the bound panel's selection %s and Properties %s; after it, %s and %s%s" % (
                       click_sel or "-", clicked.get("selection", "-"), undo_sel or "-", undone.get("selection", "-"),
                       caveat)))
    # W6f: an edit of the bound panel's own playlist while its view is first responder. edit_bound makes the panel first
    # responder (pre_sel and pre_selection then), then adds a track at the top, selected: the panel's selection grows by
    # one through an edit the session builds on, and its set after the edit (PanelSide::editFinished) is what
    # moves Properties from pre_selection to it. Whether the host also sends a selection change for a track added selected
    # isn't measured; either way it's the panel's set after the edit that Properties shows.
    edit = bound_step_record(launch, "edit_bound")
    before_edit, shown_before_edit = edit.get("pre_sel", "-"), edit.get("pre_selection", "-")
    edit_sel = field("edit_bound", a, "sel") or "-"
    grew = before_edit.isdigit() and edit_sel.isdigit() and int(edit_sel) == int(before_edit) + 1
    moved_edit = shown_before_edit.isdigit() and shown_before_edit != edit_sel
    follows_edit = edit.get("driven") == "1" and grew and moved_edit and edit.get("selection") == edit_sel
    if not before_edit.isdigit():
        caveat = "; the bound panel's selection before the edit wasn't read (a probe from before W6f), so this tells nothing"
    elif not grew:
        caveat = "; the bound panel's selection didn't grow by the one track edit_bound adds selected, so this tells nothing"
    elif not moved_edit:
        caveat = ("; Properties already showed %s before the edit, so the edit didn't move it" % shown_before_edit
                  if shown_before_edit.isdigit() else "; Properties before the edit wasn't read")
    else:
        caveat = ""
    checks.append(("Properties follow an edit of the bound panel's own playlist, its view first responder (W6)", follows_edit,
                   "with the bound panel first responder, before the edit its selection %s and Properties %s; after it, its "
                   "selection %s and Properties %s%s" % (before_edit, shown_before_edit, edit_sel, edit.get("selection", "-"),
                                                        caveat)))
    # The W6f review: the bound panel is first responder from edit_bound on, and select_active selects S's rows 0-2 through
    # the host. While any holder tracks, the core stores the active playlist's selection again after a change there, which
    # the bound panel never hears, so the Active panel lets go of tracking at the bound panel's set
    # (PanelSelection::letGoOfTracking), and Properties keeps the bound panel's count, not S's 3. It rests on
    # edit_bound having made the bound panel first responder (driven, with its pre_sel): a probe from before W6f didn't.
    picked = bound_step_record(launch, "select_active")
    kept_sel = field("select_active", a, "sel") or "-"
    active_picked = field("select_active", active, "sel") or "-"
    focused = edit.get("driven") == "1" and before_edit.isdigit()
    selected = active_picked == str(BOUND_SELECT_ACTIVE)
    differs = kept_sel.isdigit() and kept_sel != active_picked
    keeps = focused and picked.get("driven") == "1" and selected and differs and picked.get("selection") == kept_sel
    if not focused:
        caveat = ("; edit_bound didn't make the bound panel first responder (not driven, or a probe from before W6f), so "
                  "this tells nothing")
    elif not selected:
        caveat = "; the Active panel's selection isn't the %d rows select_active selects, so this tells nothing" % (
            BOUND_SELECT_ACTIVE)
    elif not differs:
        caveat = ("; the bound panel's selection is the same size, so this tells nothing" if kept_sel.isdigit() else
                  "; the bound panel's selection wasn't read")
    else:
        caveat = ""
    checks.append(("Properties keep the bound panel's tracks through a selection in the active playlist, its view first "
                   "responder (W6)", keeps,
                   "with the bound panel first responder, after the selection in the active playlist the Active panel's "
                   "selection %s, the bound panel's %s and Properties %s%s" % (active_picked, kept_sel,
                                                                               picked.get("selection", "-"), caveat)))
    return checks


def bound_failures(launch, kind):
    checks = bound_checks(launch) if kind == "bound" else mixed_checks(launch)
    return gated_failures(checks)


def verdict_launch(folder):
    """A launch read from its folder with its plan, for the verdicts that need both."""
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    plan_path = os.path.join(folder, "plan.json")
    if os.path.exists(plan_path):
        try:
            with open(plan_path, encoding="utf-8") as f:
                launch.plan = json.load(f)
        except ValueError:
            launch.plan = {}
    read_events(launch)
    return launch


def bound_verdict(folder, kind):
    """bound or mixed: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if panels_trial_of(launch) is None:
        return "fail: no panels trial in this launch"
    failed = bound_failures(launch, kind) + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def bound_edits_trial_of(launch):
    """The bound edits' trial (--edits --bound): the edits trial whose plan says bound."""
    return next((t for t in launch.trials if t.fields.get("kind") == "edits" and plan_trial(launch, t).get("bound") == 1), None)


def bound_edits_checks(launch, trial=None):
    """The bound edits' checks (W2): (what, passed, what it rests on). X1's rule on the full replace is the gate; the other
    two replaces are reported in "Edits on a large list"."""
    trial = trial or bound_edits_trial_of(launch)
    if trial is None:
        return [("The bound edits ran", False, "no edits trial with bound in its plan")]
    checks = []
    status = trial.end_fields.get("status")
    skipped = to_int(trial.end_fields.get("skipped"), 0)
    checks.append(("The trial ran to its end, every step settled", status == "settled" and not skipped,
                   "ended %s, %s steps, %d skipped" % (status or "unfinished", trial.end_fields.get("steps", "-"), skipped)))
    wrong = ["step %s: the panel showed %s with %s active, %s tracks against the playlist's %s" % (
        line.get("step", "-"), line.get("panel_ref", "-"), line.get("active", "-"), line.get("panel_count", "-"),
        line.get("target_count", "-")) for line in trial.edits_bound
        if line.get("panel_ref") != "f10k" or line.get("active") != "f50k" or line.get("panel_count") != line.get("target_count")]
    checks.append(("The panel showed the 10k fixture, and all of it, with the 50k fixture active throughout",
                   bool(trial.edits_bound) and not wrong,
                   "; ".join(wrong[:3]) if wrong else "%d records" % len(trial.edits_bound) if trial.edits_bound else
                   "no edits_bound line: a probe build from before W2"))
    replace = next((step for step in trial.edit_steps if step["step"] == EDIT_REPLACE), None)
    if replace is None:
        checks.append(("The full replace held X1's rule (D11)", False, "no full replace"))
    else:
        problems = replace_problems(replace)
        if "to_flush" not in replace:
            problems.insert(0, "no flush took it")
        checks.append(("The full replace held X1's rule (D11)", not problems, "; ".join(problems) or
                       "grouped %.1f ms after the edit, nothing in view moved, the whole list grouped" % replace["to_grouped"]))
    put_backs = trial.put_backs
    bad = [number for number, fields in enumerate(put_backs, 1) if fields.get("same") != "1"]
    checks.append(("Each put back left the list as it was", len(put_backs) == 3 and not bad,
                   "%d of 3 put backs%s" % (len(put_backs), "; not as it was: %s" % ", ".join(map(str, bad)) if bad else "")))
    return checks


def bound_edits_verdict(folder):
    launch = verdict_launch(folder)
    analyse_launch(launch)
    failed = [what for what, passed, _ in bound_edits_checks(launch) if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def bound_lines(launches):
    """The bound steps and the bound edits (W2), launch by launch, or nothing with neither."""
    panels = [l for l in launches if bound_layout_of(l) or l.bound_steps]
    edits = [l for l in launches if bound_edits_trial_of(l) is not None]
    if not panels and not edits:
        return []
    lines = ["## Bound panels", "",
             "Panels bound to a playlist by jl_bind=guid against the active playlist (W2, \"Bound panels\" in "
             "docs/OPEN_PATH_PROBE.md). A panel plays its part by what its jl_bind names (bind_ref), read from the text the "
             "host passed (bind_form: braces kept, or bare). ref is the playlist it shows, by class; text_ok its columns' "
             "text (each title format with something in its pattern) against the title format on its own playlist, - with "
             "no text compared; s_differs whether S has other tracks than its own at the rows in view both have (K7), - "
             "with none. pre_sel and pre_selection are what a panel and Properties held before the step acted: at "
             "edit_bound (both layouts) with the 10k fixture's panel first responder, before the edit (W6f); at select_bound "
             "(both layouts) with the clicked panel first responder, before the click; and at bound-mixed's focus_bound "
             "before the focus change. drag_* are drag_bound's and drag_bound_active's: what the drag's archived "
             "payload read back as (D220, K6). band, band_h and header_h are W7's: the band's state by name (- with "
             "none), its height and the shown column header's, so scroll_top reads as band_h plus header_h. A check "
             "marked \"fail, not gated yet\" is "
             "shown and left out of the verdict until the step it waits for (none now: W6 gates K6's Properties half).", ""]
    for launch in panels:
        layout = bound_layout_of(launch) or "-"
        lines.extend(["### %s, layout %s" % (launch.describe(), layout), ""])
        binds = panels_binds_text(launch)
        if binds:
            lines.extend(["Binds, as each panel parsed its jl_bind, its form and what it names: %s." % binds, ""])
        kind = {"pair": "bound", "mixed": "mixed"}.get(layout)
        if kind:
            checks = bound_checks(launch) if kind == "bound" else mixed_checks(launch)
            lines.extend(["The %s verdict: %s." % (kind, "FAIL" if gated_failures(checks) else "pass"), "",
                          "| Check | Result | What it rests on |", "|---|---|---|"])
            for what, passed, evidence in checks:
                lines.append("| %s | %s | %s |" % (what, check_result(what, passed), evidence))
            lines.append("")
        if launch.bound_steps:
            lines.extend(["| %s |" % " | ".join(BOUND_STEP_COLUMNS), "|%s" % ("---|" * len(BOUND_STEP_COLUMNS))])
            for record in launch.bound_steps:
                lines.append("| %s |" % " | ".join(record.get(column, "-") for column in BOUND_STEP_COLUMNS))
            lines.append("")
        shown = [line for line in launch.panel_lines if "ref" in line]
        if shown:
            order = PANELS_STEPS + BOUND_STEPS
            lines.extend(["| %s |" % " | ".join(BOUND_PANEL_COLUMNS), "|%s" % ("---|" * len(BOUND_PANEL_COLUMNS))])
            for line in sorted(shown, key=lambda l: (order.index(l.get("step")) if l.get("step") in order else len(order),
                                                     to_int(l.get("i"), 0))):
                lines.append("| %s |" % " | ".join(line.get(column, "-") for column in BOUND_PANEL_COLUMNS))
            lines.append("")
    for launch in edits:
        trial = bound_edits_trial_of(launch)
        checks = bound_edits_checks(launch, trial)
        lines.extend(["### %s, the bound edits" % launch.describe(), "",
                      "X1's full replace and its put back on the 10k fixture, which one panel bound to it shows while the 50k "
                      "fixture is active, then through playlist_update_content and with as many tracks, each put back. Each "
                      "step's times are in \"Edits on a large list\", under %s." % trial.fields.get("label", "-"), "",
                      "The bound edits verdict: %s." % ("pass" if all(p for _, p, _ in checks) else "FAIL"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.extend(["", "| step | panel_ref | panel_count | panel_opens | active | target_count |", "|---|---|---|---|---|---|"])
        for line in trial.edits_bound:
            lines.append("| %s |" % " | ".join(line.get(column, "-") for column in
                                               ("step", "panel_ref", "panel_count", "panel_opens", "active", "target_count")))
        lines.append("")
    return lines


def bound_flags(launches):
    flags = []
    for launch in launches:
        kind = {"pair": "bound", "mixed": "mixed"}.get(bound_layout_of(launch))
        if kind:
            flags.extend("the %s verdict, %s: %s" % (kind, launch.describe(), what) for what in bound_failures(launch, kind))
        if bound_edits_trial_of(launch) is not None:
            flags.extend("the bound edits, %s: %s" % (launch.describe(), what)
                         for what, passed, _ in bound_edits_checks(launch) if not passed)
    return flags


# The styles trial (measure_open_path.sh --styles). A settings change's classes, as settings_applied gives them
# (SimPlaylistSettings.h): kLayout alone is what phase 6's exit allows a style switch.
STYLES_LAYOUT = 2
# How far apart, in points, the first and last steps' document heights (doc_h) may be: the two are List with the same
# settings, so the same rows, and anything a row or a header apart is another document.
STYLES_HEIGHT_TOLERANCE_PT = 0.5
# A step's record, as the table's columns: the field, and its heading.
STYLES_COLUMNS = (("step", "step"), ("name", "name"), ("settle", "settle"), ("classes", "classes"), ("rebuilds", "rebuilds"),
                  ("query_called", "query_called"), ("jobs", "jobs"), ("sync", "sync"), ("dur_walk", "dur_walk"),
                  ("apply_ms", "apply ms"), ("first_draw_ms", "post to first draw ms"),
                  ("art_settled_ms", "post to art settled ms"), ("draws", "draws"), ("top_index", "top"),
                  ("top_offset", "offset"), ("art_bucket", "art_bucket"), ("style", "style"))


# A width step's anchor (Y10): how far, in points, the top of its track's item may move from the viewport's top across the
# step. Grid scrolls it back to its screen y when the column count changes, and only the spacing across changes when it
# doesn't.
STYLES_WIDTH_ANCHOR_PT = 1.0
# D175: the most a Grid panel's planned covers may take, tiles x pixels^2 x 4 (GridLayout.h's kGridArtMaxBytes).
GRID_ART_MAX_BYTES = 48 * 1024 * 1024
# The display style a step's view took (style=), as DisplayStyle.h numbers them.
STYLE_GRID = 2


def styles_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "styles"), None)


def is_width_step(step):
    """A width step's line (Y10): the panel's scroll view wider or narrower, and no settings. A line from before Y10 has no
    kind, and is a settings step's."""
    return step.get("kind") == "width"


def is_open_step(step):
    """An open step's line (Y11): a click on a Grid tile beside the anchor's, and no settings."""
    return step.get("kind") == "open"


def is_preview_step(step):
    """A preview step's line (Y14): the live style preview driven as the menu drives it, with no settings posted, but for a
    commit's own."""
    return step.get("kind") == "preview"


def posts_no_settings(step):
    """A width, open or preview step: the view changes inside itself, with no settings_applied of its own to show. A
    preview's commit has one, which its own check holds to classes 0."""
    return is_width_step(step) or is_open_step(step) or is_preview_step(step)


# What a commit stores (Core/DisplayStyleOptions.h, choiceKeyWrites): the style, then its own option, by choice index.
STYLE_CHOICE_KEYS = {0: "header_display_style", 1: "header_display_style", 2: "header_display_style", 3: "header_display_style",
                     4: "rows_group_headers", 5: "rows_group_headers", 6: "grid_tile_size", 7: "grid_tile_size",
                     8: "grid_tile_size"}


def styles_preview_checks(steps):
    """The preview steps' checks (Y14), or none with no preview step: (what, passed, what it rests on). A revert's session
    leaves the panel as it found it (its render before the session and after the end the same outside the scrollers), with
    a style_preview for each choice and the revert, and nothing written to the config, applied as settings, opened, read or
    left under way. A commit's stores the choice's two keys once each, its own SettingsChanged finds nothing to apply in this
    panel (one settings_applied, classes 0), and nothing is opened, read or left under way."""
    previews = [step for step in steps if is_preview_step(step)]
    if not previews:
        return []

    def named(step):
        return "%s (%s)" % (step.get("step", "-"), step.get("name", "-"))

    def quiet(step):
        return all(to_int(step.get(field)) == 0 for field in ("rebuilds", "query_called", "jobs", "sync", "dur_walk",
                                                              "previewing_after"))

    def parts_ok(step):
        return (to_int(step.get("previews"), -1) == to_int(step.get("parts"), -2) and
                to_int(step.get("parts_settled"), -1) == to_int(step.get("parts"), -2) and step.get("settle") == "ok")

    checks = []
    reverts = [step for step in previews if to_int(step.get("commit"), -1) < 0]
    if reverts:
        texts = []
        ok = True
        for step in reverts:
            back = step.get("preview_equal") == "1" and step.get("preview_diff_px") == "0"
            passed = (back and parts_ok(step) and quiet(step) and to_int(step.get("config_writes")) == 0 and
                      to_int(step.get("applied")) == 0 and to_int(step.get("classes")) == 0)
            ok = ok and passed
            texts.append("%s: choices %s, %s style_preview of %s parts, %s settled; the panel %s (%s px apart outside the "
                         "scrollers, %s inside); %s config writes; settings_applied %s; rebuilds %s, query_called %s; a "
                         "session after it: %s" % (
                             named(step), step.get("preview_choices", "-"), step.get("previews", "-"),
                             step.get("parts", "-"), step.get("parts_settled", "-"),
                             "back as it was" if back else "not as it was", step.get("preview_diff_px", "-"),
                             step.get("preview_scroller_diff_px", "-"), step.get("config_writes", "-"),
                             step.get("applied", "-"), step.get("rebuilds", "-"), step.get("query_called", "-"),
                             "yes" if step.get("previewing_after") == "1" else "no"))
        checks.append(("Each preview step came back as it was, with nothing stored", ok, "; ".join(texts)))
    commits = [step for step in previews if to_int(step.get("commit"), -1) >= 0]
    if commits:
        texts = []
        ok = True
        for step in commits:
            choice = to_int(step.get("commit"), -1)
            written = [key for key in step.get("keys_written", "-").split(",") if key and key != "-"]
            expected = sorted(["display_style", STYLE_CHOICE_KEYS.get(choice, "?")])
            once = sorted(written) == expected and to_int(step.get("config_writes")) == 2
            passed = (once and parts_ok(step) and quiet(step) and to_int(step.get("applied")) == 1 and
                      to_int(step.get("classes")) == 0)
            ok = ok and passed
            texts.append("%s: choices %s then %d chosen; keys written %s (%s writes), %s expected once each; "
                         "settings_applied %s with classes %s; %s style_preview of %s parts, %s settled; rebuilds %s, "
                         "query_called %s; a session after it: %s" % (
                             named(step), step.get("preview_choices", "-"), choice, step.get("keys_written", "-"),
                             step.get("config_writes", "-"), ", ".join(expected), step.get("applied", "-"),
                             step.get("classes", "-"), step.get("previews", "-"), step.get("parts", "-"),
                             step.get("parts_settled", "-"), step.get("rebuilds", "-"), step.get("query_called", "-"),
                             "yes" if step.get("previewing_after") == "1" else "no"))
        checks.append(("Each committed preview stored its choice once and applied nothing more", ok, "; ".join(texts)))
    return checks


def styles_width_checks(steps):
    """The width steps' checks (Y10), or none with no width step: (what, passed, what it rests on)."""
    widths = [step for step in steps if is_width_step(step)]
    if not widths:
        return []

    def named(step):
        return "%s (%s pt)" % (step.get("name", "-"), step.get("width_pt", "-"))

    columns_text = []
    columns_ok = True
    for step in widths:
        before, after = to_int(step.get("columns_before"), 0), to_int(step.get("columns"), 0)
        columns_ok = columns_ok and before > 0 and after > 0 and before != after
        columns_text.append("%s: %s to %s columns, the clip %s to %s pt" % (
            named(step), step.get("columns_before", "-"), step.get("columns", "-"), step.get("clip_w_before", "-"),
            step.get("clip_w", "-")))
    anchor_text = []
    anchor_ok = True
    for step in widths:
        before, after = to_float(step.get("anchor_y_before")), to_float(step.get("anchor_y_after"))
        held = to_int(step.get("anchor_index"), -1) >= 0 and None not in (before, after) and \
            abs(after - before) <= STYLES_WIDTH_ANCHOR_PT
        anchor_ok = anchor_ok and held
        anchor_text.append("%s: track %s's item %s pt from the top before, %s after" % (
            named(step), step.get("anchor_index", "-"), step.get("anchor_y_before", "-"), step.get("anchor_y_after", "-")))

    def listed(field):
        return ", ".join(step.get(field, "-") for step in widths)

    quiet = all(to_int(step.get(field)) == 0 for step in widths for field in ("classes", "applied", "applies", "rebuilds"))
    return [
        ("Each width step changed Grid's column count", columns_ok,
         "; ".join(columns_text) + ": a width across a column threshold is what moves the tile rows"),
        ("Each width step kept its anchor's tile row where it was", anchor_ok,
         "; ".join(anchor_text) + "; %.1f pt allowed" % STYLES_WIDTH_ANCHOR_PT),
        ("No width step applied settings, derived the rows or opened the list", quiet,
         "classes %s; settings_applied %s; apply spans %s; rebuilds %s: Grid takes a width inside the view (D176)" % (
             listed("classes"), listed("applied"), listed("applies"), listed("rebuilds"))),
    ]


def styles_open_checks(steps):
    """The open steps' checks (Y11), or none with no open step: (what, passed, what it rests on). Each opened the Grid group
    beside its anchor's (the view took the click, the group open after it and none before, the document taller), kept the
    anchor's track and its item's place (within STYLES_WIDTH_ANCHOR_PT), and applied, derived and opened nothing. The first
    later step back in Grid after a step in another style finds that group still open, at the open step's anchor track."""
    opens = [(number, step) for number, step in enumerate(steps) if is_open_step(step)]
    if not opens:
        return []

    def named(step):
        return "%s (%s)" % (step.get("step", "-"), step.get("name", "-"))

    opened_text = []
    opened_ok = True
    anchor_text = []
    anchor_ok = True
    kept_text = []
    kept_ok = True
    for number, step in opens:
        target, before, after = (to_int(step.get(field), -2) for field in ("open_target", "grid_open_before", "grid_open"))
        heights = (to_float(step.get("doc_h_before")), to_float(step.get("doc_h")))
        opened = (step.get("toggled") == "1" and to_int(step.get("style"), -1) == STYLE_GRID and target >= 0 and before == -1
                  and after == target and None not in heights and heights[1] > heights[0])
        opened_ok = opened_ok and opened
        opened_text.append("%s: the group at %s %s, open group %s to %s, the document %s to %s pt" % (
            named(step), step.get("open_target", "-"), "clicked" if step.get("toggled") == "1" else "not clicked",
            step.get("grid_open_before", "-"), step.get("grid_open", "-"), step.get("doc_h_before", "-"),
            step.get("doc_h", "-")))
        ys = (to_float(step.get("anchor_y_before")), to_float(step.get("anchor_y_after")))
        held = (to_int(step.get("anchor_index"), -1) >= 0 and step.get("top_index") == step.get("anchor_index") and
                None not in ys and abs(ys[1] - ys[0]) <= STYLES_WIDTH_ANCHOR_PT)
        anchor_ok = anchor_ok and held
        anchor_text.append("%s: track %s's item %s pt from the top before, %s after; the top track after it %s" % (
            named(step), step.get("anchor_index", "-"), step.get("anchor_y_before", "-"), step.get("anchor_y_after", "-"),
            step.get("top_index", "-")))
        away = False
        back = None
        for later in steps[number + 1:]:
            if to_int(later.get("style"), -1) != STYLE_GRID:
                away = True
            elif away:
                back = later
                break
        if back is None:
            kept_ok = False
            kept_text.append("%s: no later step came back to Grid from another style" % named(step))
            continue
        kept = (after >= 0 and to_int(back.get("grid_open"), -2) == after and step.get("top_index") is not None and
                back.get("top_index") == step.get("top_index"))
        kept_ok = kept_ok and kept
        kept_text.append("%s: open group %s, top track %s; back in Grid at %s: open group %s, top track %s" % (
            named(step), step.get("grid_open", "-"), step.get("top_index", "-"), named(back), back.get("grid_open", "-"),
            back.get("top_index", "-")))

    def listed(field):
        return ", ".join(step.get(field, "-") for _, step in opens)

    quiet = all(to_int(step.get(field)) == 0 for _, step in opens for field in ("classes", "applied", "applies", "rebuilds"))
    return [
        ("Each open step opened a group in Grid", opened_ok,
         "; ".join(opened_text) + ": a tile beside the anchor's, whose block the document grows by"),
        ("Each open step kept its anchor where it was", anchor_ok,
         "; ".join(anchor_text) + "; %.1f pt allowed" % STYLES_WIDTH_ANCHOR_PT),
        ("No open step applied settings, derived the rows or opened the list", quiet,
         "classes %s; settings_applied %s; apply spans %s; rebuilds %s: Grid opens a group inside the view, with no push "
         "(D176)" % (listed("classes"), listed("applied"), listed("applies"), listed("rebuilds"))),
        ("The open group stayed open across another style and back to Grid, at the same anchor track", kept_ok,
         "; ".join(kept_text)),
    ]


def styles_style_check(steps):
    """Each step's view in the style the plan's settings so far asked for (Y10): (passed, what it rests on). A probe from
    before Y10 says nothing of what was asked, and passes."""
    asked = [step for step in steps if "asked_style" in step]
    if not asked:
        return True, "no asked_style on the steps' lines: a probe from before Y10"
    wrong = [step for step in asked if to_int(step.get("asked_style"), -1) >= 0 and
             to_int(step.get("style"), -1) != to_int(step.get("asked_style"), -1)]
    text = "asked %s; drew %s" % (", ".join(step.get("asked_style", "-") for step in steps),
                                  ", ".join(step.get("style", "-") for step in steps))
    if wrong:
        text += "; not as asked: " + ", ".join("%s %s" % (step.get("step", "-"), step.get("name", "-")) for step in wrong)
    return not wrong, text


# What every step's line has from Y10 on, beside its kind, and what each kind's adds (Y10, Y11). A field a line lacks was cut
# short: until Y10's fix the probe built a width or open step's fields, and Grid's art window, in 64 bytes (formatted).
STYLES_LINE_FIELDS = ("kind", "applies", "asked_style", "clip_w", "columns", "grid_tiles_wanted", "grid_tiles_visible",
                      "grid_wanted_bytes")
STYLES_KIND_FIELDS = {
    "width": ("width_pt", "clip_w_before", "columns_before", "anchor_index", "anchor_y_before", "anchor_y_after"),
    "open": ("open_target", "toggled", "grid_open_before", "doc_h_before", "anchor_index", "anchor_y_before",
             "anchor_y_after"),
    "preview": ("preview_choices", "commit", "pin_index", "previews", "preview_classes", "parts_settled", "parts",
                "config_writes", "keys_written", "preview_equal", "preview_diff_px", "previewing_after"),
}


def styles_line_check(steps):
    """Every step's line whole (Y10's fix): (passed, what it rests on). From Y10 a line has STYLES_LINE_FIELDS and its kind's
    STYLES_KIND_FIELDS, and in Grid with tiles in view its wanted bytes are at least those tiles x art_bucket^2 x 4, as the
    wanted tiles hold the visible ones (D175): a count cut to its first digits is under that. A probe from before Y10 has
    no kind and passes."""
    lined = [step for step in steps if "kind" in step]
    if not lined:
        return True, "no kind on the steps' lines: a probe from before Y10"
    short = []
    for step in lined:
        problems = []
        missing = [field for field in STYLES_LINE_FIELDS + STYLES_KIND_FIELDS.get(step.get("kind"), ()) if field not in step]
        if missing:
            problems.append("no " + ", ".join(missing))
        visible, pixels = to_int(step.get("grid_tiles_visible"), 0), to_int(step.get("art_bucket"), 0)
        if to_int(step.get("style"), -1) == STYLE_GRID and visible > 0 and pixels > 0:
            least = visible * pixels * pixels * 4
            wanted = to_int(step.get("grid_wanted_bytes"))
            if wanted is None or wanted < least:
                problems.append("grid_wanted_bytes %s, under its %d tiles in view x %d px^2 x 4, %d" % (
                    step.get("grid_wanted_bytes", "-"), visible, pixels, least))
        if problems:
            short.append("%s (%s, %s): %s" % (step.get("step", "-"), step.get("name", "-"), step.get("kind"),
                                              "; ".join(problems)))
    if short:
        return False, "; ".join(short) + ": cut short, as the probe built these fields in 64 bytes until Y10's fix"
    return True, "%d lines with a kind, each with its kind's fields, and Grid's wanted bytes at least its tiles in view x " \
                 "art_bucket^2 x 4" % len(lined)


def styles_first_visit(trial):
    """A --first-visit launch's: its switch opened a list with no layout file."""
    return trial.fields.get("visit") == "first"


def is_refresh_mark(name):
    """What a refresh of the list on screen marks when it doesn't open the list (S20, E1, FX4), a begin each: applyEdits'
    delta span and the spans in it, on every flush with an edit to the list, whatever its path (delta_e's a, DeltaPath: a
    window moved, a span on main or off it, a span after its lookup, flat rows), and delta_handles, the list taken again for
    an edit or a lookup; and a span of the groups read again, on main (span_sync, detectSpanNow) or off it (span_bg), for an
    edit or a lookup of changed tracks. None of them is a rebuild_b, and the span on main isn't a job_compile_b either, so a
    step's rebuilds miss them: the styles trial counts them from the events."""
    return name.endswith("_b") and (name.startswith("delta") or name in ("span_sync_b", "span_bg_b"))


def styles_heights(end, steps):
    """The first and last steps' document heights held to each other, within STYLES_HEIGHT_TOLERANCE_PT: (passed, what it
    rests on). The round trip leaves the scrollers' pixels out (D187), and with them the renders' only sign of the
    document's height and scroll extent, so each step's line has doc_h and clip_h from Y4's fix on. A probe from before Y4
    has neither and compared every byte, the scrollers' too; one from Y4 until its fix left the scrollers out with no doc_h,
    so nothing held the height."""
    first = steps[0] if steps else {}
    last = steps[-1] if steps else {}
    if "doc_h" not in first and "doc_h" not in last:
        if "round_trip_diff_px" not in end:
            return True, ("no doc_h on the steps' lines: a probe from before Y4, whose round trip compared every byte, the "
                          "scrollers' too")
        if not steps:
            return False, "no step's line"
        return False, "no doc_h on the steps' lines, and the round trip left the scrollers out: nothing held the document's height"
    text = "the view's document %s pt tall at the first step, %s at the last; the clip %s and %s" % (
        first.get("doc_h", "-"), last.get("doc_h", "-"), first.get("clip_h", "-"), last.get("clip_h", "-"))
    planned = to_int(end.get("planned"), 0)
    if len(steps) < 2 or len(steps) != planned:
        return False, text + ": %d of %d steps ran, so the last isn't there to compare" % (len(steps), planned)
    heights = (to_float(first.get("doc_h")), to_float(last.get("doc_h")))
    if None in heights:
        return False, text + ": a height not recorded"
    apart = abs(heights[0] - heights[1])
    return apart <= STYLES_HEIGHT_TOLERANCE_PT, text + ": %.2f pt apart, %.1f allowed" % (apart, STYLES_HEIGHT_TOLERANCE_PT)


def styles_checks(launch):
    """Each check of a styles launch (phase 6's exit): (what, passed, what it rests on)."""
    trial = styles_trial_of(launch)
    if trial is None:
        return []
    end = trial.end_fields
    steps = launch.styles_steps
    opened = launch.styles_open
    planned = to_int(end.get("planned"), 0)
    high = trial.end_t if trial.end_t is not None else float("inf")
    window = [e for e in launch.events if (trial.begin_t or 0) <= e.t <= high]
    switch = next((e for e in window if e.name == "switch_req"), None)
    since_switch = [e for e in window if e.t >= switch.t] if switch is not None else []

    def listed(field):
        return ", ".join(step.get(field, "-") for step in steps) or "none"

    def all_zero(field):
        return bool(steps) and all(to_int(step.get(field)) == 0 for step in steps)

    def yes(test):
        return "yes" if test else "no"

    if not opened:
        open_text = "no line for the open"
    else:
        open_text = "%s in %s ms; %s rebuilds, %s jobs, %s tracks read" % (
            "settled" if opened.get("settle") == "ok" else "didn't settle", opened.get("waited_ms", "-"),
            opened.get("rebuilds", "-"), opened.get("jobs", "-"), opened.get("query_called", "-"))
    checks = [("The list opened and settled before the first step", opened.get("settle") == "ok", open_text)]

    # The switch, held to what a switch trial is: its list active (active_ok), the seeded anchor the panel's (anchor_ok),
    # the view at that anchor by at_anchor, and the cache case its plan says.
    checks.append(("The plan's list was the active one at the end", end.get("active_ok") == "1",
                   "active_ok %s" % end.get("active_ok", "-")))
    anchor_index = to_int(end.get("anchor_index"), -2)
    landed = (end.get("anchor_ok") == "1" and anchor_index >= 0 and
              at_anchor(to_int(opened.get("top_index"), -1), to_float(opened.get("top_offset"), 0.0), anchor_index,
                        to_float(end.get("anchor_offset"), 0.0)))
    checks.append(("The open landed at the seeded anchor", landed,
                   "track %s at %s px once it settled; the anchor track %s at %s px, the plan's seed: %s; at_anchor allows "
                   "%.1f px" % (opened.get("top_index", "-"), opened.get("top_offset", "-"), end.get("anchor_index", "-"),
                                end.get("anchor_offset", "-"), yes(end.get("anchor_ok") == "1"), ANCHOR_TOLERANCE_PX)))
    rebuild, cache = open_cache(since_switch, switch.t) if switch is not None else (None, None)
    expected = trial.fields.get("expect")
    if switch is None:
        cache_text = "no switch_req"
    elif rebuild is None:
        cache_text = "no rebuild_b after the switch"
    elif cache is None:
        cache_text = "no cache_e after the switch's rebuild_b"
    else:
        cache_text = "cache %s" % cache_result(cache)
    checks.append(("The switch's open was the cache case its plan says",
                   cache is not None and expected in ("hit", "miss") and cache_result(cache) == expected,
                   "%s, label %s: %s" % (cache_text, expected or "-",
                                         "a first visit, with no layout file" if styles_first_visit(trial) else "a layout file")))

    settled = sum(1 for step in steps if step.get("settle") == "ok")
    # A width step (Y10) or an open step (Y11) posts no settings, so it has no settings_applied to show: their own checks
    # hold them to none.
    widths = sum(1 for step in steps if is_width_step(step))
    opens = sum(1 for step in steps if is_open_step(step))
    previews = sum(1 for step in steps if is_preview_step(step))
    applied = sum(1 for step in steps if not posts_no_settings(step) and to_int(step.get("applied"), 0) > 0)
    width_words = "; %d width steps, which post no settings" % widths if widths else ""
    if opens:
        width_words += "; %d open step%s, which post%s no settings" % (opens, "" if opens == 1 else "s", "s" if opens == 1 else "")
    if previews:
        width_words += "; %d preview step%s, held by %s own check" % (previews, "" if previews == 1 else "s",
                                                                      "its" if previews == 1 else "their")
    checks.append(("Every step applied its settings and settled",
                   end.get("status") == "ok" and planned > 0 and len(steps) == planned and settled == planned and
                   applied + widths + opens + previews == planned,
                   "%d of %d steps settled, %d with their settings_applied%s; the trial ended %s" % (
                       settled, planned, applied, width_words, end.get("status") or "unfinished")))

    classes = [to_int(step.get("classes")) for step in steps]
    changed = [to_int(step.get("classes")) for step in steps[1:] if not posts_no_settings(step)]
    checks.append(("No step's change is outside kLayout",
                   bool(steps) and all(c is not None and c & ~STYLES_LAYOUT == 0 for c in classes),
                   "classes %s" % listed("classes")))
    checks.append(("Every step after the first changed the layout",
                   len(steps) > 1 and all(c == STYLES_LAYOUT for c in changed),
                   "classes %s: a step that changes nothing proves nothing about a switch; the first may find its settings "
                   "already there%s%s" % (listed("classes"), "; a width step changes no setting, and its own check holds it "
                                                             "to no class" if widths else "",
                                          "; an open step changes no setting, and its own check holds it to no class"
                                          if opens else "") +
                   ("; a preview step changes the panel with no setting stored, and its own check holds it" if previews else "")))
    checks.append(("No step opened the list again or started a detection job", all_zero("rebuilds"),
                   "rebuilds %s (rebuild_b and job_compile_b marks)" % listed("rebuilds")))
    checks.append(("No step read a track", all_zero("query_called"), "query_called %s" % listed("query_called")))
    checks.append(("No step had a job, sync or dur_walk event",
                   all_zero("jobs") and all_zero("sync") and all_zero("dur_walk"),
                   "jobs %s; sync %s; dur_walk %s" % (listed("jobs"), listed("sync"), listed("dur_walk"))))
    refreshes = Counter(e.name for e in since_switch if is_refresh_mark(e.name))
    paths = [DELTA_PATHS.get(e.a, "path %d" % e.a) for e in since_switch if e.name == "delta_e"]
    if switch is None:
        refresh_text = "no switch_req"
    elif not refreshes:
        refresh_text = "no delta, delta_handles, span_sync or span_bg mark from the switch to the end"
    else:
        refresh_text = ", ".join("%s %d" % item for item in sorted(refreshes.items()))
        if paths:
            refresh_text += "; delta's paths: " + ", ".join(paths)
    checks.append(("No edit or span read reached the list from the switch to the end", switch is not None and not refreshes,
                   refresh_text))
    rendered = sum(1 for _, fields in launch.styles_pngs if fields.get("status") == "ok")
    # A probe from before Y4 has no counts; one from Y4 on is held to its own: no pixel outside the scrollers.
    same = end.get("round_trip_equal") == "1" and end.get("round_trip_diff_px", "0") == "0"
    checks.append(("The first and last steps' renders are the same", same,
                   "byte for byte outside the scrollers: %s; %s px differ outside them, %s inside; %d of %d steps rendered" % (
                       yes(same), end.get("round_trip_diff_px", "-"), end.get("round_trip_scroller_diff_px", "-"), rendered,
                       len(steps))))
    # What the scrollers' pixels showed, which the renders no longer compare: the document's height.
    held, height_text = styles_heights(end, steps)
    checks.append(("The first and last steps' documents are the same height", held, height_text))
    checks.append(("The view came back to the same track and offset", end.get("anchor_back") == "1",
                   "track %s at %s px at the first step, %s at %s px at the last" % (
                       end.get("first_top", "-"), end.get("first_offset", "-"), end.get("last_top", "-"),
                       end.get("last_offset", "-"))))
    drew, drew_text = styles_style_check(steps)
    checks.append(("Every step drew in the style its settings asked for", drew, drew_text))
    whole, whole_text = styles_line_check(steps)
    checks.append(("Every step's line has the fields its kind needs", whole, whole_text))
    checks.extend(styles_width_checks(steps))
    checks.extend(styles_open_checks(steps))
    checks.extend(styles_preview_checks(steps))
    if styles_first_visit(trial):
        checks.append(("One detection job in the whole trial, the first visit's", to_int(end.get("jobs")) == 1,
                       "%s job_compile marks from the switch to the end" % end.get("jobs", "-")))
    return checks


def styles_failures(launch):
    """What failed in a launch's styles trial: how it ended, if not ok, then each check that failed."""
    trial = styles_trial_of(launch)
    status = trial.end_fields.get("status") if trial is not None else None
    failed = ["the trial ended %s" % (status or "unfinished")] if trial is not None and status != "ok" else []
    return failed + [what for what, passed, _ in styles_checks(launch) if not passed]


def styles_verdict(folder):
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    read_events(launch)
    if styles_trial_of(launch) is None:
        return "fail: no styles trial in this launch"
    failed = styles_failures(launch) + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def styles_lines(launches):
    """Each styles launch's checks and steps, or nothing with no such launch."""
    runs = [l for l in sorted(launches, key=lambda l: (l.row, l.rep)) if styles_trial_of(l) is not None]
    if not runs:
        return []
    lines = ["## Styles", "",
             "Phase 6's exit, styles switch without re-detection. Each launch switches to its fixture at the deep anchor, a "
             "hit on a layout file a first visiting launch saved or, with --first-visit, a first visit, then runs each "
             "settings step through the probe's config overlay and waits for its settings_applied, a draw, nothing out, "
             "every cover in view in and the usual quiet. classes are settings_applied's (kLayout is 2). rebuilds are "
             "rebuild_b and job_compile_b marks, an open of the list (PlaylistViewportSession::open) and a detection job's "
             "start (detectAsync); an edit's refresh without an open, and a span read on main, are neither, so the delta and "
             "span marks from the switch on are a check of their own. jobs, sync and dur_walk count detection's own events; "
             "apply ms is the apply span, the derive. Times run from the step's post. A 2x render follows each step, "
             "styles-<step>-<name>.png in the launch's folder: it shows the library. The first and last steps are List, "
             "and their renders are compared outside the scroll view's scrollers, whose overlay knob fades as AppKit "
             "has it (scroller_v_px and scroller_h_px on each step's line; a probe before Y4 compared every byte). In "
             "the knob's place, the view's document height (doc_h on each step's line, beside the clip's clip_h) is held "
             "from the first step to the last, within %.1f pt. From Y10 a width step changes the panel's scroll view's "
             "width and posts nothing: Grid's column count changes, its anchor's tile row stays within %.1f pt of where it "
             "was, and nothing applies, derives or opens the list. From Y11 an open step clicks the Grid tile beside the "
             "anchor's and posts nothing: its group opens, the anchor stays where it was, nothing applies, derives or "
             "opens the list, and the group is still open, at the same anchor track, when a later step comes back to Grid "
             "from another style. From Y14 a preview step drives the live style preview with no menu: its revert leaves the "
             "panel as it found it with nothing stored, and its commit stores the choice's two keys once with nothing more "
             "applied. Each step's view is held to the style its settings asked for. Not a timing trial." % (
                 STYLES_HEIGHT_TOLERANCE_PT, STYLES_WIDTH_ANCHOR_PT),
             ""]
    for launch in runs:
        trial = styles_trial_of(launch)
        lines.extend(["### %s: %s, %s" % (launch.describe(), trial.fields.get("label", "-"),
                                          "first visit" if styles_first_visit(trial) else "with a layout file"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        status = trial.end_fields.get("status")
        if status != "ok":
            lines.append("| The trial ran to its end | FAIL | it ended %s |" % (status or "unfinished"))
        for what, passed, evidence in styles_checks(launch):
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        rendered = [fields.get("file") for _, fields in launch.styles_pngs if fields.get("status") == "ok"]
        lines.extend(["", "Renders: %d of %d steps, %s." % (len(rendered), len(launch.styles_steps),
                                                            ", ".join(rendered) if rendered else "none"), ""])
        if launch.styles_steps:
            lines.append("| %s |" % " | ".join(heading for _, heading in STYLES_COLUMNS))
            lines.append("|%s" % ("---|" * len(STYLES_COLUMNS)))
            for step in launch.styles_steps:
                lines.append("| %s |" % " | ".join(step.get(field, "-") for field, _ in STYLES_COLUMNS))
            lines.append("")
        lines.extend(styles_grid_lines(launch.styles_steps))
        lines.extend(styles_width_lines(launch.styles_steps))
        lines.extend(styles_open_lines(launch.styles_steps))
        lines.extend(styles_preview_lines(launch.styles_steps))
    return lines


def mib(value):
    return "%.1f" % (value / (1024.0 * 1024.0))


def styles_grid_lines(steps):
    """The Grid steps' art (Y10): what each plans and how long the covers in view took to land, or nothing with no Grid
    step. A step's wanted bytes are its wanted tiles x the art bucket's pixels^2 x 4 (D175), against the 48 MiB cap; post to
    art settled is the step's post to the draw it settled on, which put the last cover in view on screen."""
    grid = [step for step in steps if to_int(step.get("style")) == STYLE_GRID]
    if not grid:
        return []
    lines = ["Grid (Y10): the art each Grid step plans, wanted tiles x pixels^2 x 4 against D175's %s MiB cap, and the "
             "covers in view after it, post to art settled (a style or tile size switch decodes at the new size, after "
             "the 150 ms size hold)." % mib(GRID_ART_MAX_BYTES), "",
             "| step | name | columns | tiles in view | tiles wanted | art px | wanted MiB | post to art settled ms |",
             "|---|---|---|---|---|---|---|---|"]
    planned = []
    for step in grid:
        wanted = to_int(step.get("grid_wanted_bytes"))
        if wanted is not None:
            planned.append(wanted)
        lines.append("| %s |" % " | ".join([
            step.get("step", "-"), step.get("name", "-"), step.get("columns", "-"), step.get("grid_tiles_visible", "-"),
            step.get("grid_tiles_wanted", "-"), step.get("art_bucket", "-"), mib(wanted) if wanted is not None else "-",
            step.get("art_settled_ms", "-")]))
    lines.append("")
    if planned:
        most = max(planned)
        lines.append("Wanted bytes: at most %s MiB, %s the %s MiB cap." % (
            mib(most), "within" if most <= GRID_ART_MAX_BYTES else "over", mib(GRID_ART_MAX_BYTES)))
    else:
        lines.append("Wanted bytes: none recorded (a probe from before Y10, or no groups in view).")
    times = [to_float(step.get("art_settled_ms")) for step in grid if not posts_no_settings(step)]
    times = [t for t in times if t is not None]
    if times:
        lines.append("Covers in view after a switch to or within Grid: %s ms, post to art settled." %
                     ", ".join("%.2f" % t for t in times))
    lines.append("")
    return lines


def styles_width_lines(steps):
    """The width steps (Y10), one row each, or nothing with none."""
    widths = [step for step in steps if is_width_step(step)]
    if not widths:
        return []
    lines = ["Width steps (Y10): the panel's scroll view this many points wider or narrower, and what Grid made of it.", "",
             "| step | name | width pt | clip pt | columns | anchor | item y before | item y after | settings_applied | apply spans | rebuilds |",
             "|---|---|---|---|---|---|---|---|---|---|---|"]
    for step in widths:
        lines.append("| %s |" % " | ".join([
            step.get("step", "-"), step.get("name", "-"), step.get("width_pt", "-"),
            "%s to %s" % (step.get("clip_w_before", "-"), step.get("clip_w", "-")),
            "%s to %s" % (step.get("columns_before", "-"), step.get("columns", "-")), step.get("anchor_index", "-"),
            step.get("anchor_y_before", "-"), step.get("anchor_y_after", "-"), step.get("applied", "-"),
            step.get("applies", "-"), step.get("rebuilds", "-")]))
    lines.append("")
    return lines


def styles_open_lines(steps):
    """The open steps (Y11), one row each, or nothing with none."""
    opens = [step for step in steps if is_open_step(step)]
    if not opens:
        return []
    lines = ["Open steps (Y11): a click on the Grid tile beside the anchor's, and what the view made of it.", "",
             "| step | name | group clicked | open group | document pt | anchor | item y before | item y after | settings_applied | apply spans | rebuilds |",
             "|---|---|---|---|---|---|---|---|---|---|---|"]
    for step in opens:
        lines.append("| %s |" % " | ".join([
            step.get("step", "-"), step.get("name", "-"), step.get("open_target", "-"),
            "%s to %s" % (step.get("grid_open_before", "-"), step.get("grid_open", "-")),
            "%s to %s" % (step.get("doc_h_before", "-"), step.get("doc_h", "-")), step.get("anchor_index", "-"),
            step.get("anchor_y_before", "-"), step.get("anchor_y_after", "-"), step.get("applied", "-"),
            step.get("applies", "-"), step.get("rebuilds", "-")]))
    lines.append("")
    return lines


def styles_preview_lines(steps):
    """The preview steps (Y14), one row each, or nothing with none."""
    previews = [step for step in steps if is_preview_step(step)]
    if not previews:
        return []
    lines = ["Preview steps (Y14): the live style preview as the Display Style menu drives it, with no menu and no delay, "
             "pinned at a track in the middle of the view; each choice, then a revert or a commit. styles-<step>-<name>-c<choice>.png "
             "is each choice's render.", "",
             "| step | name | choices | commit | pin | style_preview | classes | parts settled | config writes | keys | settings_applied | back as it was | px apart | rebuilds | query_called |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for step in previews:
        lines.append("| %s |" % " | ".join([
            step.get("step", "-"), step.get("name", "-"), step.get("preview_choices", "-"), step.get("commit", "-"),
            step.get("pin_index", "-"), step.get("previews", "-"), step.get("preview_classes", "-"),
            "%s of %s" % (step.get("parts_settled", "-"), step.get("parts", "-")), step.get("config_writes", "-"),
            step.get("keys_written", "-"), step.get("applied", "-"), step.get("preview_equal", "-"),
            step.get("preview_diff_px", "-"), step.get("rebuilds", "-"), step.get("query_called", "-")]))
    lines.append("")
    return lines


def styles_flags(launches):
    return ["the styles trial, %s: %s" % (launch.describe(), what)
            for launch in launches if styles_trial_of(launch) is not None for what in styles_failures(launch)]


LISTOPS_LISTS = (("a", "A"), ("b", "B"), ("c", "C"))
# What two labels' records don't compare by: which trial of its plan it was.
LISTOPS_NOT_COMPARED = ("index",)
LISTOPS_DRAG_NOT_COMPARED = ("index", "step", "name")
LISTOPS_END_COMPARED = ("status", "steps", "driven", "not_driven", "left", "active_ok")
# The controller's words for M5's copy fallback. An insert it couldn't read back has its own line, but the
# answer goes by move_readback's mark, which says the read-back ran either way.
LISTOPS_COPIED = "source changed during the drag; tracks copied, not moved"


def listops_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "listops"), None)


def listops_launch_of(launches):
    """The label's launch with a list-operations trial, the last if there's more than one."""
    found = [l for l in launches if listops_trial_of(l) is not None]
    return found[-1] if found else None


def listops_records(launch):
    """Each step's record in order: its number, name, fields, what its drag start built (or None), its console lines and
    its drag's entity list as read back (or None; W10, on a line of its own, so --compare doesn't hold it)."""
    drags = {to_int(d.get("step"), -1): d for d in launch.listops_drags}
    entities = {to_int(e.get("step"), -1): e for e in launch.listops_entities}
    console = defaultdict(list)
    for step, text in launch.listops_console:
        console[step].append(text)
    records = []
    for fields in launch.listops_steps:
        step = to_int(fields.get("step"), -1)
        records.append({"step": step, "name": fields.get("name", "-"), "fields": fields, "drag": drags.get(step),
                        "console": console.get(step, []), "entities": entities.get(step)})
    return records


def listops_entities_check(launch, records):
    """W10: every drag start's one item carried the JL entity list, read back as another component's drop reads it: n
    locations, one per track dragged, each the capture's location and subsong at its place. (what, result, rests on)."""
    what = "Each drag start carried the JL entity list: a track each, in order (W10)"
    dragged = [r for r in records if r["drag"]]
    if not launch.listops_entities:
        return (what, "FAIL", "no drag_entities line: a probe build from before W10")

    def good(record):
        entities = record["entities"] or {}
        n = to_int(entities.get("n"), -1)
        return (n == to_int(record["drag"].get("tracks"), -2) and to_int(entities.get("captured"), -2) == n
                and to_int(entities.get("same"), -2) == n)
    off = [r for r in dragged if not good(r)]
    rests = "%d of %d drag starts with n the tracks dragged, each the capture's in order" % (len(dragged) - len(off), len(dragged))
    if off:
        entities = off[0]["entities"] or {}
        rests += "; first off: step %d %s, n %s of %s tracks, %s the same" % (
            off[0]["step"], off[0]["name"], entities.get("n", "-"), off[0]["drag"].get("tracks", "-"), entities.get("same", "-"))
    return (what, "pass" if dragged and not off else "FAIL", rests)


def listops_by_name(records):
    return {r["name"]: r for r in records}


def listops_count(record, prefix):
    """A scratch playlist's tracks at that step, or None where it's gone or there's no such step."""
    return to_int(record["fields"].get(prefix + "_count")) if record else None


def listops_delta(before, after, prefix):
    counts = (listops_count(before, prefix), listops_count(after, prefix))
    return None if None in counts else counts[1] - counts[0]


def listops_drag_tracks(record):
    return to_int(record["drag"].get("tracks")) if record and record.get("drag") else None


def listops_driven(record):
    return record is not None and record["fields"].get("driven") == "1"


def fmt_delta(value):
    return "-" if value is None else "%+d" % value


def listops_said(record, words):
    return record is not None and any(words in line for line in record["console"])


def listops_readback(record):
    """What a step's record says of the read-backs of its cross-playlist Moves (move_readback, BT3f): yes if one found
    the tracks where the insert said, no if one didn't, None with no read-back in the step or a record from before."""
    fields = record["fields"] if record else {}
    found, missing = to_int(fields.get("readback_found"), 0), to_int(fields.get("readback_missing"), 0)
    return "no" if missing > 0 else "yes" if found > 0 else None


def listops_checks(launch):
    """What the design expects of the steps that test M5 (BT3): (what, result, what it rests on). result is pass or FAIL,
    or for M5's open question yes, no or not shown, which no check fails on."""
    records = listops_by_name(listops_records(launch))

    def step(name):
        return records.get(name)

    def same_list(before, after, prefix):
        if not before or not after:
            return False
        keys = [prefix + "_" + key for key in ("count", "order")]
        return all(before["fields"].get(k) is not None and before["fields"].get(k) == after["fields"].get(k) for k in keys)

    checks = []
    capture, move = step("edited_capture"), step("edited_move")
    tracks, grew = listops_drag_tracks(capture), listops_delta(capture, move, "a")
    said = listops_said(move, LISTOPS_COPIED)
    checks.append(("The source changed during the drag, so the Move into it copied, and said so (M5)",
                   "pass" if listops_driven(move) and tracks is not None and grew == tracks and said else "FAIL",
                   "%s tracks dragged; A %s; the copy line: %s" % (tracks if tracks is not None else "-", fmt_delta(grew),
                                                                 "yes" if said else "no")))
    capture, move = step("cross_capture"), step("cross_move")
    tracks = listops_drag_tracks(capture)
    a, b = listops_delta(capture, move, "a"), listops_delta(capture, move, "b")
    checks.append(("A Move to another playlist took the tracks out of A, into B",
                   "pass" if listops_driven(move) and tracks is not None and a == -tracks and b == tracks else "FAIL",
                   "%s tracks dragged; A %s, B %s" % (tracks if tracks is not None else "-", fmt_delta(a), fmt_delta(b))))
    # Only the read-back's own mark answers it: the Move counting as driven says only that the drop was taken.
    answer = listops_readback(move)
    if answer == "yes":
        rests = "the read-back of the insert (move_readback) found the tracks where it said"
    elif answer == "no":
        rests = "the read-back of the insert (move_readback) didn't find them there: copied, not moved"
    elif move is None or not listops_driven(move):
        rests = "the cross-playlist Move wasn't driven"
    elif "readback_found" not in move["fields"]:
        rests = "no read-back in the record: a build from before BT3f"
    else:
        rests = "no read-back of the insert ran in cross_move"
    checks.append(("playlist_insert_items gave the first index it inserted at (M5's open question)", answer or "not shown",
                   rests))

    def holds_a(record):
        """C held A's tracks, in their order, in this record: the identical tracks the tabs step is for."""
        fields = record["fields"] if record else {}
        return (fields.get("c_count") not in (None, "gone") and fields.get("c_count") == fields.get("a_count")
                and fields.get("c_order") is not None and fields.get("c_order") == fields.get("a_order"))
    select, capture, move = step("tabs_select"), step("tabs_capture"), step("tabs_move")
    tracks = listops_drag_tracks(capture)
    a, b = listops_delta(capture, move, "a"), listops_delta(capture, move, "b")
    c_same = same_list(capture, move, "c")
    # tabs_select's record is what the drag captured from, and tabs_capture's is after the tab move, before the drop.
    held = holds_a(select) and holds_a(capture)
    checks.append(("Tabs moved mid-drag with C holding A's tracks: only A lost tracks",
                   "pass" if held and listops_driven(move) and tracks is not None and a == -tracks and b == tracks and c_same
                   else "FAIL",
                   "C held A's tracks at the capture: %s; %s tracks dragged; A %s, B %s, C %s" % (
                       "yes" if held else "no", tracks if tracks is not None else "-", fmt_delta(a), fmt_delta(b),
                       "the same" if c_same else "changed")))
    capture, move = step("removed_capture"), step("removed_move")
    tracks, b = listops_drag_tracks(capture), listops_delta(capture, move, "b")
    said = listops_said(move, LISTOPS_COPIED)
    c_gone = move is not None and move["fields"].get("c_count") == "gone"
    checks.append(("The source removed mid-drag: the Move only copied",
                   "pass" if listops_driven(move) and tracks is not None and b == tracks and said and c_gone else "FAIL",
                   "%s tracks dragged; B %s; C gone: %s; the copy line: %s" % (tracks if tracks is not None else "-", fmt_delta(b),
                                                                            "yes" if c_gone else "no", "yes" if said else "no")))
    cleanup = step("cleanup")
    fields = cleanup["fields"] if cleanup else {}
    back = (cleanup is not None and all(fields.get(p + "_count") == "gone" for p, _ in LISTOPS_LISTS)
            and fields.get("queue") == "0" and fields.get("active") == "start")
    checks.append(("Back as it was: the three gone, the queue empty, the playlist from before active",
                   "pass" if back else "FAIL",
                   "A %s, B %s, C %s; queue %s; active %s" % (fields.get("a_count", "-"), fields.get("b_count", "-"),
                                                            fields.get("c_count", "-"), fields.get("queue", "-"),
                                                            fields.get("active", "-"))))
    checks.append(listops_entities_check(launch, listops_records(launch)))
    return checks


def listops_failures(launch):
    """What failed: how the trial ended, if not ok, then each check that failed."""
    trial = listops_trial_of(launch)
    status = trial.end_fields.get("status") if trial is not None else None
    failed = ["the trial ended %s" % (status or "unfinished")] if trial is not None and status != "ok" else []
    return failed + [what for what, result, _ in listops_checks(launch) if result == "FAIL"]


def listops_not_driven(launch):
    return ["%s: %s" % (r["name"], r["fields"].get("why", "-")) for r in listops_records(launch) if not listops_driven(r)]


def listops_summary(folder):
    """One launch's list operations in a line, for the driver."""
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    read_events(launch)
    trial = listops_trial_of(launch)
    if trial is None:
        return "no list-operations trial in this launch"
    records = listops_records(launch)
    not_driven = listops_not_driven(launch)
    checks = listops_checks(launch)
    passed = sum(1 for _, result, _ in checks if result == "pass")
    judged = sum(1 for _, result, _ in checks if result in ("pass", "FAIL"))
    answer = next((result for what, result, _ in checks if "open question" in what), "-")
    text = "%d steps, %d driven, %d not driven%s; checks %d of %d pass; playlist_insert_items gave the first index: %s; ended %s" % (
        len(records), len(records) - len(not_driven), len(not_driven), " (%s)" % ", ".join(not_driven) if not_driven else "",
        passed, judged, answer, trial.end_fields.get("status") or "unfinished")
    failed = listops_failures(launch)
    return text if not failed else text + "; failed: " + "; ".join(failed)


def listops_cell(fields, prefix):
    count = fields.get(prefix + "_count")
    if count is None:
        return "-"
    if count == "gone":
        return "gone"
    return "%s, %s, sel %s, focus %s, undo %s, redo %s" % (
        count, fields.get(prefix + "_order", "-")[:8], fields.get(prefix + "_sel", "-")[:8], fields.get(prefix + "_focus", "-"),
        fields.get(prefix + "_undo", "-"), fields.get(prefix + "_redo", "-"))


def listops_lines(launches, compared=None):
    """The list operations' steps and checks, and what differs from another label, or nothing with no such launch."""
    launch = listops_launch_of(launches)
    if launch is None:
        return []
    trial = listops_trial_of(launch)
    records = listops_records(launch)
    lines = ["## List operations", "",
             "Three scratch playlists in the run copy, from the 10k fixture's first tracks: A (40), B (the 20 after them) and C "
             "(A's tracks again, and A's as they are by then just before the tabs step). Each step goes through the panel's "
             "own entry points: clicks and keys as real events to the "
             "view, drags begun as a drag begins them, with no session, and dropped through the view's drop methods. A host "
             "call stands for a tab clicked or moved, an edit from elsewhere and a playlist removed. Each row is what the host "
             "and the view held once the step had settled. Per playlist: tracks, order hash, selection hash, focus, undo and "
             "redo; hashes cut to 8 digits here. Nothing in it is a time: --compare holds a label against another, field for "
             "field. Not a timing trial.", ""]
    status = trial.end_fields.get("status")
    if status != "ok":
        lines.extend(["The trial ended %s, after %d steps." % (status or "unfinished", len(records)), ""])
    lines.extend(["| # | Step | Driven | Drop | Active | A | B | C | Queue | View | Console |",
                  "|---|---|---|---|---|---|---|---|---|---|---|"])
    for r in records:
        f = r["fields"]
        driven = "yes" if listops_driven(r) else "not driven: %s" % f.get("why", "-")
        view = "%s, sel %s, focus %s" % (f.get("view_count", "-"), f.get("view_sel", "-")[:8], f.get("view_focus", "-"))
        lines.append("| %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            r["step"], r["name"], driven, f.get("op", "-"), f.get("active", "-"), listops_cell(f, "a"), listops_cell(f, "b"),
            listops_cell(f, "c"), f.get("queue", "-"), view, len(r["console"])))
    lines.append("")
    dragged = [r for r in records if r["drag"]]
    if dragged:
        lines.extend(["Each drag start: what it built for the pasteboard, with no path. Promises are files only promised, "
                      "URLs files written as they are.", "",
                      "| # | Step | Tracks | Writers | URLs | Promises | First item | Promised | Internal data | Reads back | "
                      "Capture | Source the playlist on screen | Indices as given | Paths |",
                      "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"])
        for r in dragged:
            d = r["drag"]

            def yes(key):
                return "yes" if d.get(key) == "1" else "no"
            lines.append("| %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                r["step"], r["name"], d.get("tracks", "-"), d.get("writers", "-"), d.get("urls", "-"), d.get("promises", "-"),
                d.get("first", "-"), yes("promised"), d.get("internal", "-"), yes("internal_same"), yes("snapshot"),
                yes("source_same"), yes("indices_same"), d.get("paths", "-")))
        lines.append("")
    said = [(r, text) for r in records for text in r["console"]]
    if said:
        lines.extend(["SimPlaylist's console lines, by step:", ""])
        lines.extend("- %d %s: %s" % (r["step"], r["name"], text) for r, text in said)
        lines.append("")
    lines.extend(["| Check | Result | What it rests on |", "|---|---|---|"])
    lines.extend("| %s | %s | %s |" % check for check in listops_checks(launch))
    lines.append("")
    if compared is not None:
        lines.extend(["### Compared with %s" % compared["base"], ""])
        if compared["differences"]:
            lines.append("%d fields differ, each with this label's value first:" % len(compared["differences"]))
            lines.append("")
            lines.extend("- " + line for line in compared["differences"])
        else:
            lines.append("Every field of every step is the same as in %s: %d steps, %d drag starts, %d console lines. Times "
                         "aren't compared." % (compared["base"], len(records), len(dragged), len(said)))
        lines.append("")
    return lines


def listops_flags(launches, compared=None):
    launch = listops_launch_of(launches)
    if launch is None:
        return []
    flags = ["list operations, %s: %s" % (launch.describe(), what) for what in listops_failures(launch)]
    flags.extend("list operations, %s: not driven: %s" % (launch.describe(), what) for what in listops_not_driven(launch))
    if compared is not None and compared["differences"]:
        flags.append("list operations: %d fields differ from %s, under \"Compared with %s\"" % (
            len(compared["differences"]), compared["base"], compared["base"]))
    return flags


def listops_value(value):
    return "none" if value is None else value


def listops_compare(here, there, there_label):
    """Every field that differs between two launches' list-operations records, one line each, this one's value first.
    Empty when they're the same. Times aren't fields here, and aren't compared."""
    out = []
    mine = {r["step"]: r for r in listops_records(here)}
    theirs = {r["step"]: r for r in listops_records(there)}

    def fields_of(record, key, skip):
        values = record[key] or {}
        return {k: v for k, v in values.items() if k not in skip}

    for step in sorted(set(mine) | set(theirs)):
        a, b = mine.get(step), theirs.get(step)
        where = "step %d %s" % (step, (a or b)["name"])
        if a is None or b is None:
            out.append("%s: %s" % (where, "only in " + there_label if a is None else "not in " + there_label))
            continue
        if a["name"] != b["name"]:
            out.append("%s: %s in %s" % (where, b["name"], there_label))
            continue
        for key, skip, label in (("fields", LISTOPS_NOT_COMPARED, ""), ("drag", LISTOPS_DRAG_NOT_COMPARED, "drag ")):
            fa, fb = fields_of(a, key, skip), fields_of(b, key, skip)
            if key == "drag" and (a["drag"] is None) != (b["drag"] is None):
                out.append("%s: %s" % (where, "a drag start only here" if b["drag"] is None else "a drag start only in " + there_label))
                continue
            for field in sorted(set(fa) | set(fb)):
                if fa.get(field) != fb.get(field):
                    out.append("%s: %s%s %s, %s in %s" % (where, label, field, listops_value(fa.get(field)),
                                                         listops_value(fb.get(field)), there_label))
        if a["console"] != b["console"]:
            out.append("%s: console %s, %s in %s" % (where, " / ".join(a["console"]) or "none",
                                                     " / ".join(b["console"]) or "none", there_label))
    end_a = listops_trial_of(here).end_fields
    end_b = listops_trial_of(there).end_fields
    for field in LISTOPS_END_COMPARED:
        if end_a.get(field) != end_b.get(field):
            out.append("the trial's end: %s %s, %s in %s" % (field, listops_value(end_a.get(field)),
                                                             listops_value(end_b.get(field)), there_label))
    return out


def listops_comparison(launches, out, base_label):
    """What --compare needs: the base label, and the differences, or None with why there's nothing to compare."""
    here = listops_launch_of(launches)
    base_launches, _ = load_launches(out, base_label)
    there = listops_launch_of(base_launches)
    for launch, label in ((here, "this label"), (there, "the label '%s'" % base_label)):
        if launch is None:
            return {"base": base_label, "differences": None, "why": "no list-operations trial under %s" % label}
    return {"base": base_label, "differences": listops_compare(here, there, base_label), "why": ""}


def prepared_lines(launches):
    """How far past the view AppKit had painted at each launch's first scroll, or nothing with no such note."""
    above, below = [], []
    for launch in launches:
        fields = launch.prepared
        prepared_h = to_float(fields.get("prepared_h"))
        visible_h = to_float(fields.get("visible_h"))
        if prepared_h is None or visible_h is None:
            continue
        prepared_y = to_float(fields.get("prepared_y"), 0.0)
        visible_y = to_float(fields.get("visible_y"), 0.0)
        above.append(max(0.0, visible_y - prepared_y) if prepared_h > 0 else 0.0)
        below.append(max(0.0, prepared_y + prepared_h - visible_y - visible_h) if prepared_h > 0 else 0.0)
    if not above:
        return []
    return ["AppKit's prepared content at the first scroll: %.1f pt above the view and %.1f pt below it (median, highest "
            "%.1f and %.1f). More than none means it paints past the view." %
            (statistics.median(above), statistics.median(below), max(above), max(below))]


def screen_of(launch):
    """The screen a launch's panel window was on at its first draw, as fields with a "source", or None if nothing says
    (X1). Its "# screen" from then, with a name; else what "# first_draw" says, from N3 on, with no name; else the menu
    bar's screen at the plan's start, from a launch with no first draw. NO_SCREEN: the window was on none."""
    fields = launch.screen_notes.get("first_draw")
    if fields:
        return NO_SCREEN if fields.get("name") == "none" else dict(fields, source="first draw")
    old = launch.first_draw.get("screen")
    if old == "none":
        return NO_SCREEN
    if old and "x" in old:
        width, height = old.split("x", 1)
        return {"w": width, "h": height, "scale": launch.first_draw.get("scale"), "fps": launch.first_draw.get("fps"),
                "builtin": launch.first_draw.get("builtin"), "source": "first draw"}
    start = launch.screen_notes.get("start")
    if start and start.get("name") != "none":
        return dict(start, source="start")
    return None


NO_SCREEN = {"source": "none"}


def screen_name(screen):
    """A screen's name as the probe wrote it, with its spaces back, or None from a label before X1."""
    name = screen.get("name")
    return name.replace("_", " ") if name else None


def screen_fps(launch):
    """The top refresh rate of a launch's screen, a whole number of frames a second, or None if not recorded."""
    screen = screen_of(launch)
    if not screen or screen is NO_SCREEN:
        return None
    return to_int(screen.get("fps"))


def screen_label(launch, source=True):
    """The screen a launch's first draw was on, as a heading. source=False leaves out that it came from the start's
    note, for telling one screen from another: a launch with no first draw on the same screen isn't another one."""
    screen = screen_of(launch)
    if screen is None:
        return "Screen not recorded"
    if screen is NO_SCREEN:
        return "No screen"
    text = "%s x %s pt, %gx, %s fps, %s" % (screen.get("w", "?"), screen.get("h", "?"), to_float(screen.get("scale"), 0.0),
                                           screen.get("fps", "?"), "built-in" if screen.get("builtin") == "1" else "external")
    name = screen_name(screen)
    if name:
        text = "%s, %s" % (name, text)
    if source and screen["source"] == "start":
        text += ", the menu bar's at the plan's start, with no first draw"
    return text


def screen_short(launch):
    """The same, short, for a table's cell: the screen's name, or built-in or external, and its refresh rate."""
    screen = screen_of(launch)
    if screen is None:
        return "not recorded"
    if screen is NO_SCREEN:
        return "no screen"
    return "%s %s fps" % (screen_name(screen) or ("built-in" if screen.get("builtin") == "1" else "external"),
                          screen.get("fps", "?"))


def screens_mixed(launches):
    """Whether the launches that recorded a screen were on more than one, or at more than one refresh rate."""
    recorded = [l for l in launches if screen_of(l) is not None]
    return len({screen_label(l, source=False) for l in recorded}) > 1 or len({screen_fps(l) for l in recorded}) > 1


def fmt_launches(count):
    return "%d launch%s" % (count, "" if count == 1 else "es")


def refresh_text(launches):
    """The refresh rates of the launches' screens, for beside the load average (X1)."""
    rates = Counter(screen_fps(l) for l in launches)
    known = sorted(rate for rate in rates if rate is not None)
    if not known:
        return "Refresh rate: not recorded."
    parts = ["%d fps in %s" % (rate, fmt_launches(rates[rate])) for rate in known]
    if rates[None]:
        parts.append("not recorded in %s" % fmt_launches(rates[None]))
    return "Refresh rate: %s." % ", ".join(parts)


def screen_lines(launches):
    """The screens the label's launches were on, each with how many launches (X1)."""
    labels = Counter(screen_label(l) for l in launches)
    if not labels:
        return []
    recorded = [label for label in labels if label != "Screen not recorded"]
    if not recorded:
        return ["Screens: not recorded in %s, by a probe from before the screen notes." % fmt_launches(len(launches))]
    order = sorted(labels, key=lambda label: (label == "Screen not recorded", -labels[label], label))
    return ["Screens, at each launch's first draw: %s." % "; ".join(
        "%s in %s" % ("not recorded" if label == "Screen not recorded" else label, fmt_launches(labels[label])) for label in order)]


def screen_flags(launches):
    """A label whose launches mixed screens or refresh rates, as a 60 fps screen adds up to a frame to every first paint."""
    recorded = [l for l in launches if screen_of(l) is not None]
    flags = []
    rates = Counter(screen_fps(l) for l in recorded if screen_fps(l) is not None)
    labels = Counter(screen_label(l, source=False) for l in recorded)
    if len(rates) > 1:
        flags.append("this label's launches were at %d refresh rates (%s): a draw waits for its screen's next refresh, so a "
                     "60 fps screen adds up to a frame, 16.7 ms, to every first paint, and the medians mix them. The tables' "
                     "Screen row says which samples were where" % (
                         len(rates), ", ".join("%d fps in %s" % (rate, fmt_launches(rates[rate])) for rate in sorted(rates))))
    elif len(labels) > 1:
        flags.append("this label's launches were on %d screens, and what comes before the first draw depends on the screen, "
                     "so the medians mix them. The tables' Screen row says which samples were where" % len(labels))
    missing = len(launches) - len(recorded)
    if recorded and missing:
        flags.append("%d of %s recorded no screen, so whether this label mixed screens isn't known" % (
            missing, fmt_launches(len(launches))))
    return flags


def gap_lines(launches):
    """The table of what's between loadView and the first draw, one per screen, or nothing with no such marks."""
    screens = defaultdict(lambda: defaultdict(list))
    for launch in launches:
        for trial in launch.trials:
            if trial.gap is not None:
                screens[screen_label(launch)][column_of(launch, trial)].append(trial)
    if not screens:
        return []

    def render(trials, metric, fmt):
        return fmt([t.gap[metric] for t in trials])

    lines = ["## loadView to first draw", "",
             "What the main thread did from load_view_b to the end of the first draw, on the cold trials, by the screen "
             "that draw was on, as the whole depends on it. Each instant is in the first part that covers it, so a trial's "
             "parts add up to its whole, which is its First paint. Medians don't have to. Window calls hold what the host and "
             "AppKit do inside them. The display pass is the runloop's observers, where a commit and its layout and "
             "display run. No mark is the rest: the host, other panels and AppKit on the main thread outside all of these. "
             "Times in ms, median / min.", ""]
    for screen in sorted(screens, key=lambda name: (-sum(len(t) for t in screens[name].values()), name)):
        columns = screens[screen]
        lines.extend(["### " + screen, "", "| Part | " + " | ".join(COLD_COLUMNS) + " |", "|---|" + "---|" * len(COLD_COLUMNS)])

        def add(title, metric, fmt):
            cells = [render(columns.get(column, []), metric, fmt) for column in COLD_COLUMNS]
            lines.append("| %s | %s |" % (title, " | ".join(cells)))

        lines.append("| Samples | %s |" % " | ".join(str(len(columns.get(column, []))) if columns.get(column) else "-"
                                                     for column in COLD_COLUMNS))
        add("loadView to first draw", "whole", fmt_ms)
        for title, metric in GAP_ROWS:
            add(title, metric, fmt_ms)
        add("Runloop passes", "passes", fmt_count)
        add("Longest stretch between runloop marks, awake", "longest_awake", fmt_ms)
        add("Screen or backing changes", "screen_changes", fmt_count)
        add("Occlusion changes", "occlusion_changes", fmt_count)
        lines.append("")

    costs = []
    counts = [t.gap["marks"] for l in launches for t in l.trials if t.gap is not None]
    mark_times = [l.mark_ns for l in launches if l.mark_ns is not None]
    if mark_times:
        each = statistics.median(mark_times)
        costs.append("These marks: %s in a launch up to its first draw, about %.1f us at %.1f ns a mark." %
                     (fmt_count(counts), statistics.median(counts) * each / 1e3, each))
    else:
        costs.append("These marks: %s in a launch up to its first draw." % fmt_count(counts))
    captures = [v for v in (to_int(l.first_draw.get("capture_ns")) for l in launches) if v is not None]
    if captures:
        costs.append("The first draw's note took %.1f us, after that draw's end." % (statistics.median(captures) / 1e3))
    installs = [v for v in (to_int(l.gap_watch.get("install_us")) for l in launches) if v is not None]
    if installs:
        costs.append("Installing the watch took %.1f ms, before loadView." % (statistics.median(installs) / 1e3))
    lines.extend([" ".join(costs), ""])
    return lines


def sample_problems(launch):
    """What's wrong with a sampled launch's sample, if anything."""
    if not launch.sample_lines:
        return ["the plan asked for a sample and no sample started"]
    started = launch.sample_lines[0]
    if started.get("status") == "failed":
        return ["the sample couldn't start, error %s" % started.get("error", "?")]
    problems = []
    if started.get("attached") != "1":
        problems.append("the sample didn't say it had started in time, so the gap may not be in it")
    ended = launch.sample_lines[-1]
    if ended.get("status") == "timeout":
        problems.append("the sample was still running 30 s after the plan's end")
    elif ended.get("status") == "back":
        if ended.get("exit") != "0":
            problems.append("the sample exited with %s" % ended.get("exit", "?"))
        if to_int(ended.get("file_bytes"), 0) <= 0:
            problems.append("the sample left no file")
    return problems


def build_name(launch):
    """Which probe build a launch ran: an archived one by its file's name, the tree's, one a reused copy had from a
    reset before resets noted theirs, or None from a driver before --component."""
    name = launch.done.get("component")
    if not name:
        return None
    if name == "unknown":
        return "an unknown build (a reused copy whose reset noted none)"
    return "the tree's build/probe" if name == "build" else "archived %s" % name


def build_lines(launches):
    """Which probe build the label ran, with how many launches each, from the driver's --component on."""
    names = Counter(build_name(l) for l in launches if build_name(l))
    if not names:
        return []
    return ["Probe build: %s." % "; ".join("%s in %s" % (name, fmt_launches(names[name]))
                                          for name in sorted(names, key=lambda name: (-names[name], name)))]


def build_flags(launches):
    """A label that ran more than one probe build: its medians mix them."""
    names = {build_name(l) for l in launches if build_name(l)}
    if len(names) > 1:
        return ["this label ran %d probe builds, so its medians mix them: rerun it under one --component, or none" % len(names)]
    return []


STYLE_NAMES = {0: "list", 1: "rows", 2: "grid"}
# What the probe pins a plan with no pin_settings to (D183, pinStyleSettings' defaults): List, with Rows' group headers
# light and Grid's tiles medium. --style list's pin draws the same.
UNPINNED_PIN = {"display_style": 0, "rows_group_headers": 1, "grid_tile_size": 1}


GRID_TILE_SIZES = {0: "small", 1: "medium", 2: "large"}


def style_name(pin):
    """A pin_settings dictionary's display style in words. A null unpins it (Z5): the run copy's own."""
    style = pin.get("display_style", 0)
    if style is None:
        return "the run copy's own (unpinned)"
    name = STYLE_NAMES.get(style, "display_style %s" % style)
    if style == 1:
        name += ", light group headers" if pin.get("rows_group_headers", 1) == 1 else ", no group headers"
    elif style == 2:
        size = pin.get("grid_tile_size", 1)
        name += ", %s tiles" % GRID_TILE_SIZES.get(size, "grid_tile_size %s" % size)
    return name


# The style keys of a plan's pin_settings (D183). From W12 a pin may hold jl.browsing.enabled alone (--router), which pins no
# style.
STYLE_PIN_KEYS = ("display_style", "rows_group_headers", "grid_tile_size")


def pinned_style(launch):
    """The display style the launch's plan pinned (measure_open_path.sh --style, D183) in words, or None for a plan with no
    pin_settings, or one that pins none of the style keys, which the probe pins to List."""
    pin = launch.plan.get("pin_settings")
    if not isinstance(pin, dict) or not any(key in pin for key in STYLE_PIN_KEYS):
        return None
    return style_name(pin)


def drawn_style(launch):
    """The display style the launch drew in, in words: its plan's pin, or with none what the probe pins (UNPINNED_PIN), so
    a plan with no pin_settings and one with --style list are the same style."""
    return pinned_style(launch) or style_name(UNPINNED_PIN)


def style_lines(launches):
    """The display style the label's plans pinned, with how many launches each: nothing where none pinned one, as every
    label from before --style, whose launches the probe pinned to List."""
    if not any(pinned_style(l) for l in launches):
        return []
    names = Counter(pinned_style(l) or "list (no pin_settings)" for l in launches)
    return ["Display style, pinned by the plans (--style): %s." % "; ".join(
        "%s in %s" % (name, fmt_launches(names[name])) for name in sorted(names, key=lambda name: (-names[name], name)))]


def style_flags(launches):
    """A label whose launches drew in more than one style, and a launch whose plan pinned a style its probe noted no pin
    of, or another, as a build from before Y3 runs in the run copy's own style. A plan with no pin_settings drew in List,
    as --style list's does (drawn_style), so a label of the two isn't flagged; style_lines still names which had no pin."""
    flags = []
    # A welcome run (Z6) times nothing, and its style run unpins the style on purpose: no medians to mix.
    if any(pinned_style(l) for l in launches) and not all(l.plan.get("matrix") == "welcome" for l in launches):
        names = {drawn_style(l) for l in launches}
        if len(names) > 1:
            flags.append("this label's launches drew in %d display styles, so its medians mix them: give each --style its "
                         "own label" % len(names))
    for launch in launches:
        pin = launch.plan.get("pin_settings")
        if not isinstance(pin, dict) or not any(key in pin for key in STYLE_PIN_KEYS):
            continue
        if launch.pin_note is None:
            flags.append("%s: the plan pinned the display style and the probe noted no pin: a build from before Y3, which "
                         "drew in the run copy's own style" % launch.describe())
        elif to_int(launch.pin_note.get("display_style")) != pin.get("display_style", 0):
            flags.append("%s: the plan pinned display_style %s and the probe pinned %s" % (
                launch.describe(), pin.get("display_style", 0), launch.pin_note.get("display_style")))
    return flags


# The router trial (W12, measure_open_path.sh --router, "Router" in docs/OPEN_PATH_PROBE.md): the play router's lock, fork,
# Show, undo and queue verbs in mode 1, with no playback. Each step's record says ok=0|1 and what it rests on; the checks
# below are those, plus what the whole launch shows. ROUTER_UNGATED would be shown and left out of the verdict until the
# step they wait for: none since W13, whose skip gates the Finder step (on W12's archive it fails, the negative control).
ROUTER_STEPS = ("start", "census", "ensure", "show1", "fork1", "start_only", "fork2", "browser_undo", "key_show", "key_delete",
                "finder", "queue", "mode_off", "cleanup")
ROUTER_STEP_CHECKS = {
    "start": "The router started at its hop with Browsing on, and said so (K4)",
    "census": "Before: no playlist carried the role or origin property, nor the router's lock",
    "ensure": "ensure made Browser and Now Playing at the end, tagged, owner keys written; the lock on the Browser only "
              "(mask 0x40, router 1); the writes marked (installs, prop_writes: BC-F)",
    "show1": "show filled the Browser with the 10k fixture, with a generation and an undo point (K18)",
    "fork1": "The lock's default action forked a hop later: recorder at (nowplaying, 37), Now Playing the Browser's list "
             "via the Browser, undo there, the Browser and the fixture unchanged (K2)",
    "start_only": "The same call again started only: one undo empties Now Playing, redo puts the list back",
    "fork2": "A second Show and a fork at 7: Now Playing's undo gives the first list, redo the second (phase A's undo)",
    "browser_undo": "Cmd+Z in a panel showing the Browser gave the first Show's list, the band plain or the first Show's label, "
                    "never the second's; Cmd+Shift+Z the second (K18)",
    "key_show": "Option+Return in a panel showing the fixture, with no Browser panel in view (S21): no Show in Browser in "
                "the track menu, and the key taken: no Show, no Play, the Browser and its origin as they were; no main-menu "
                "item bound to Option+Return (W16, K14)",
    "key_delete": "Backspace in a panel showing the fixture, Browsing on, removed its 3 selected tracks and Cmd+Z gave them "
                  "back, the Browser as it was; Remove in that panel's track menu (S43, K1)",
    "finder": "The Finder-open policy left the role playlists alone: a role skip in each part, no list changed (W13, D217)",
    "queue": "addToQueue queued 3 by handle; playNext put the new one first and the 3 after",
    "mode_off": "Mode 0 and browsingChanged: an event with on=0, the lock off, the playlists and tags as they were, and no "
                "panel kept an echo (BC-F)",
    "cleanup": "Cleanup removed the trial's playlists and made the playlist active at the start active again",
}
ROUTER_UNGATED = ()
# A step record's fields that aren't what it rests on.
ROUTER_RECORD_KEYS = ("index", "step", "ok", "why")
# W15: the second launch, with role-trio.txt's role panels (trial_begin's panels=1), and its own steps. Its keys go through the
# panels: Return, Space and Q through the view's keyDown:, Cmd+Z and Cmd+Shift+Z through performKeyEquivalent:; from S21
# Option+Return in the plain panel (key_show), the Browser panel in view.
ROUTER_PANEL_STEPS = ("start", "panels", "show1", "key_return", "key_space", "key_return2", "np_undo", "browser_undo",
                      "key_queue", "key_show", "key_delete", "browser_drop", "no_links", "cleanup")
ROUTER_PANEL_STEP_CHECKS = {
    "start": ROUTER_STEP_CHECKS["start"],
    "panels": "The role panels made Browser and Now Playing at their open, each shown by its panel: the two last playlists, "
              "the only tagged ones; the lock on the Browser only (mask 0x40, router 1)",
    "show1": ROUTER_STEP_CHECKS["show1"],
    "key_return": "Return in the Browser panel: SimPlaylist's own Play, recorded at (nowplaying, 3) as the key returned and not "
                  "through the lock; Now Playing the Browser's list via the Browser, with an undo point (W15, D216)",
    "key_space": "Space in the Browser panel, stopped: the same Play again, which only started; Now Playing as it was (D222)",
    "key_return2": "A second Show, then Return on row 7: Now Playing holds the 50k list at the new generation",
    "np_undo": "Cmd+Z in the Now Playing panel gave the first Show's list back, Cmd+Shift+Z the second's",
    "browser_undo": "Cmd+Z in the Browser panel gave the first Show's list, the band plain or the first Show's label, never "
                    "the second's; Cmd+Shift+Z the second (K18); the panel's band showing each after its flush (W18b)",
    "key_queue": "Q in the Browser panel queued rows 0-4 by handle, the queue column's map naming them 1-5 (queue_map); Q in "
                 "the Now Playing panel 2 more by handle (D223)",
    "key_show": "Option+Return in the plain panel showing the fixture, the Browser panel in view (S21): Show in Browser in "
                "the track menu, and SimPlaylist's own Show put the 3 selected tracks in the Browser, labelled with the "
                "fixture's name, with one undo point, the Browser not made active; no main-menu item bound to Option+Return "
                "(W16, K12, K14, K18)",
    "key_delete": ROUTER_STEP_CHECKS["key_delete"],
    "browser_drop": "No track leaves the Browser (S43, K1): Backspace, Forward Delete and Cmd+Backspace in its panel removed "
                    "nothing, its track menu has no Remove, and a drop with no Option held copied each way between it and the "
                    "plain panel; Cmd+Z gave each list back",
    "no_links": "No artist or album links without a jl_search (S43, K6): in the plain panel and the Browser's no hover, no "
                "hand and no Go to item in the track menu; a click on an artist or album text selected its row and brought no "
                "Show",
    "cleanup": ROUTER_STEP_CHECKS["cleanup"],
}
# key_queue's queue_map mark: the Browser's 5 tracks queued by handle, each found on a row.
ROUTER_QUEUE_MAP_TRACKS = 5
# browser_undo's band after Cmd+Z that K18 allows (BC-F): plain "Browser", or the first Show's label; never the second's.
ROUTER_UNDO_BANDS = ("plain", "first")
# The check that the router's writes were marked in mode 1, which the mode-0 census gate (census_router_marks) rests on.
ROUTER_MARKS_CHECK = ("The router's writes were marked in mode 1: its lock's install (router_lock) and a property write "
                      "(router_prop), which every mode-0 launch's census holds to none (K11, BC-F)")


def router_write_marks_of(launch):
    """The launch's router_lock marks of an install (a = 1) and its router_prop marks."""
    installs = sum(1 for e in launch.events if e.name == "router_lock" and e.a == 1)
    props = sum(1 for e in launch.events if e.name == "router_prop")
    return installs, props


def router_trial_of(launch):
    """The router trial (W12), or None."""
    return next((t for t in launch.trials if t.fields.get("kind") == "router"), None)


def router_panels_of(trial):
    """Whether a router trial is W15's second launch, with role-trio.txt's role panels (trial_begin's panels=1)."""
    return trial is not None and trial.fields.get("panels") == "1"


def queue_map_marks_of(launch):
    """The launch's queue_map marks that took the Browser panel's queued tracks: a >= 5 tracks by handle, each on a row."""
    return sum(1 for e in launch.events if e.name == "queue_map" and e.a >= ROUTER_QUEUE_MAP_TRACKS and e.b >= e.a)


def router_records(launch):
    """Each step's record by its name, the last of a name kept."""
    return {record.get("step"): record for record in launch.router_steps}


def router_evidence(record):
    """What a step rests on, from its record: why when it says one, then its fields, which are counts and 0 or 1."""
    if record is None:
        return "no record"
    fields = " ".join("%s=%s" % (k, v) for k, v in record.items() if k not in ROUTER_RECORD_KEYS)
    why = record.get("why", "-")
    return ("why=%s; " % why if why != "-" else "") + fields


def router_checks(launch):
    """The router trial's checks: (what, passed, what it rests on)."""
    trial = router_trial_of(launch)
    if trial is None:
        return [("The router trial ran", False, "no router trial in this launch")]
    checks = []
    mode = census_mode(launch)
    checks.append(("The plan pinned Browsing on (jl.browsing.enabled 1)", mode == "1",
                   "the probe pinned %s" % (mode if mode is not None else "no jl.browsing.enabled: a probe build from before W12")))
    records = router_records(launch)
    panels = router_panels_of(trial)
    steps, texts = (ROUTER_PANEL_STEPS, ROUTER_PANEL_STEP_CHECKS) if panels else (ROUTER_STEPS, ROUTER_STEP_CHECKS)
    missing = [step for step in steps if step not in records]
    status = trial.end_fields.get("status")
    checks.append(("The trial ran each of its steps", status == "done" and not missing,
                   "ended %s, %d of %d steps%s" % (status or "unfinished", len(steps) - len(missing), len(steps),
                                                   "; no %s" % ", ".join(missing) if missing else "")))
    skips, acted = finder_marks_of(launch)
    for step in steps:
        record = records.get(step)
        passed = record is not None and record.get("ok") == "1"
        evidence = router_evidence(record)
        if step == "finder":
            # W13: the step's own record, and the marks under it: a role skip in each of its 4 parts, and no act.
            passed = passed and skips >= ROUTER_FINDER_PARTS and acted == 0
            evidence += "; marks: %d %s, %d finder_exit acted or cleared" % (skips, FINDER_ROLE_SKIP, acted)
        elif step == "key_queue":
            # W15: the step's record, and the queue column's map under it, which took the tracks by handle (D223).
            mapped = queue_map_marks_of(launch)
            passed = passed and mapped > 0
            evidence += "; marks: %d queue_map with the %d tracks" % (mapped, ROUTER_QUEUE_MAP_TRACKS)
        elif step == "key_show":
            # W16: the step's record, which must also say no main-menu item is bound to Option+Return (K14), and S21: whether
            # a Browser panel was in view, none in launch 1, one in the panels' launch (a record with no browser_panel is
            # from before S21).
            passed = passed and record.get("menu_keys") == "0" and record.get("browser_panel") == ("1" if panels else "0")
        elif step == "browser_undo":
            # K18 (BC-F): the record's band after the undo, plain or the first Show's label, whatever its ok says. W18b: the
            # panel's band against the probe's own read after each key's flush, 1 in the panels' launch, "-" in launch 1's,
            # whose panel follows the active playlist and has no band.
            shown = "1" if panels else "-"
            fields = (record or {}).get("band_undo_ok"), (record or {}).get("band_redo_ok")
            passed = passed and record.get("band") in ROUTER_UNDO_BANDS and fields == (shown, shown)
            if record is not None and None in fields:
                evidence += "; no band_undo_ok or band_redo_ok: " + BEFORE_W18B
        elif step == "mode_off":
            # BC-F: the record must also say every panel let go of its echo at the event; one with no echoes= is from
            # before the echo was cleared there.
            passed = passed and record.get("echoes") == "0"
        checks.append((texts[step], passed, evidence))
    installs, props = router_write_marks_of(launch)
    checks.append((ROUTER_MARKS_CHECK, installs >= 1 and props >= 1,
                   "%d router_lock installs, %d router_prop" % (installs, props)))
    playing = [r.get("step", "-") for r in launch.router_steps if r.get("playing") != "0" or r.get("guard_stops") != "0"]
    checks.append(("Nothing played: no guard stop, nothing playing at any step (K2)",
                   launch.guard_stops == 0 and not playing and trial.end_fields.get("guard_stops") == "0",
                   "%d guard stops%s" % (launch.guard_stops, "; playing or stopped at %s" % ", ".join(playing) if playing else "")))
    starts = [fields for tag, fields in launch.recorded if tag == "router_start"]
    elsewhere = [fields.get("playlist", "-") for fields in starts if fields.get("playlist") != "nowplaying"]
    checks.append(("Every Play the router made was recorded, never started, and at Now Playing", len(starts) >= 3 and not elsewhere,
                   "%d router_start lines%s" % (len(starts), "; at %s" % ", ".join(elsewhere) if elsewhere else "")))
    host = [tag for tag, _ in launch.recorded if tag != "router_start"]
    checks.append(("No default action or play/pause of SimPlaylist's own reached the host", not host,
                   "%d recorded" % len(host) if host else "none recorded"))
    return checks


# The router trial's Finder step has four parts (append and send, each with Now Playing and the Browser active).
ROUTER_FINDER_PARTS = 4


def finder_marks_of(launch):
    """The launch's finder_role_skip marks, and its finder_exit marks that changed a list (acted or cleared)."""
    skips = sum(1 for e in launch.events if e.name == FINDER_ROLE_SKIP)
    acted = sum(1 for e in launch.events if e.name == "finder_exit" and e.a in FINDER_ACTED)
    return skips, acted


def router_forks(launch):
    """Each router_fork span's time on main, in ms, with its result and item, in order."""
    forks, began = [], None
    for event in launch.events:
        if event.name == "router_fork_b":
            began = event.t
        elif event.name == "router_fork_e" and began is not None:
            forks.append(((event.t - began) / 1e6, event.a, event.b))
            began = None
    return forks


def router_verdict(folder):
    """One router launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    failed = gated_failures_of(router_checks(launch), ROUTER_UNGATED)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def gated_failures_of(checks, ungated):
    """The checks a verdict fails on: those not passed, but for the ungated ones."""
    return [what for what, passed, _ in checks if not passed and what not in ungated]


def router_menu_line(launch):
    """What S43's K1 asks of the host's menus ("# menu_keys"), reported and not gated; "" for a launch from before it."""
    keys = launch.menu_keys or {}
    if "delete_keys" not in keys:
        return ""

    def listed(field):
        value = keys.get(field, "-")
        return "none" if value == "-" else "not read, no panel shows the Browser" if value == "none" else value.replace(",", ", ")

    return ("The host's menus, not gated (menu_keys, S43): main-menu items on Backspace or Forward Delete: %s. With the Browser "
            "active and its panel focused, Remove, Cut and Crop in the main menu (1 enabled): %s; the host's items in its track "
            "menu: %s." % (listed("delete_keys"), listed("edit_enabled"), listed("ctx_items")))


def router_lines(launches):
    """The router trial, launch by launch, or nothing for a label with none."""
    routed = [l for l in launches if router_trial_of(l) is not None]
    if not routed:
        return []
    lines = ["## Router", "",
             "The play router in mode 1 with no playback (W12, \"Router\" in docs/OPEN_PATH_PROBE.md): the lock's default action "
             "called through the router's own pointer (K2), the recorder in place of a start, Show's undo point (K18), and "
             "from W13 the Finder-open policy kept off the role playlists (D217). From W15 a second launch with role-trio.txt: "
             "Return and Space in the Browser panel play through SimPlaylist's own fork, Cmd+Z in each panel, Q by handle "
             "(D216, D222, D223). From W16 Option+Return, and no main-menu item on its key (K14); since S21 it shows "
             "nothing with no Browser panel in view (the first launch) and shows in the Browser with one (the second).", ""]
    for launch in routed:
        checks = router_checks(launch)
        failed = gated_failures_of(checks, ROUTER_UNGATED)
        kind = " (with role-trio.txt's panels)" if router_panels_of(router_trial_of(launch)) else ""
        lines.extend(["### %s%s" % (launch.describe(), kind), "", "The router verdict: %s." % ("FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            result = "pass" if passed else "fail, not gated yet" if what in ROUTER_UNGATED else "FAIL"
            lines.append("| %s | %s | %s |" % (what, result, evidence))
        lines.append("")
        forks = router_forks(launch)
        if forks:
            lines.append("Forks on main (router_fork): %s." % ", ".join(
                "%.1f ms (result %d, item %d)" % fork for fork in forks))
            lines.append("")
        menus = router_menu_line(launch)
        if menus:
            lines.extend([menus, ""])
    return lines


def router_flags(launches):
    """A router launch whose verdict fails."""
    flags = []
    for launch in launches:
        if router_trial_of(launch) is None:
            continue
        failed = gated_failures_of(router_checks(launch), ROUTER_UNGATED)
        if failed:
            flags.append("%s: the router verdict fails: %s" % (launch.describe(), "; ".join(failed)))
    return flags


# The roles trial (W13, measure_open_path.sh --roles, "Roles" in docs/OPEN_PATH_PROBE.md): the router's role playlists
# across a restart, two launches on one run copy, each in mode 1, with no playback. Part 1 makes Browser and Now Playing,
# a copy of the Browser made as a user's duplicate is, removes the Browser and restores it from the recycler (K3's
# re-link), and quits with all of it in the copy; part 2 checks the router's startup scan, K3's copy made with Browsing
# off, K15's Finder rule, and removes what the trial made. Each step's record says ok=0|1 and what it rests on; the checks
# below are those, plus what the two launches and the census between them show.
ROLES_STEPS = {
    1: ("start", "census", "ensure", "show1", "duplicate", "show2", "remove", "restore", "roles"),
    2: ("start", "scan", "k3_off", "k3_on", "k3_show", "copy_finder", "cleanup"),
}
ROLES_STEP_CHECKS = {
    (1, "start"): "Part 1: the router started at its hop with Browsing on; both fixtures found",
    (1, "census"): "Part 1: before, no playlist carried the role or origin property, nor the router's lock",
    (1, "ensure"): "Part 1: ensure made Browser and Now Playing at the end, tagged, owner keys written; the lock on the Browser "
                   "only (mask 0x40)",
    (1, "show1"): "Part 1: show filled the Browser with the 10k fixture",
    (1, "duplicate"): "Part 1: a duplicate of the Browser made with its side info carries the tag, is recorded as a copy, has "
                      "no role (K15) and no lock, with no router write",
    (1, "show2"): "Part 1: the next show filled the Browser and left the copy's count and properties as they were",
    (1, "remove"): "Part 1: the Browser removed took its lock with it; no Browser found, the owner key not rewritten",
    (1, "restore"): "Part 1: the Browser restored from the recycler kept its tag and was re-linked, the owner key updated and "
                    "the lock back on it (K3)",
    (1, "roles"): "Part 1: the roles line: the Browser, Now Playing and one copy, the copy's properties as made",
    (2, "start"): "Part 2: the router started at its hop with Browsing on; both fixtures found",
    (2, "scan"): "Part 2: the startup scan found a tagged Browser and Now Playing, one copy that is still a copy, and the start "
                 "hop put the lock (0x40) on the Browser; role-pair's panels show the two it found (W14)",
    (2, "k3_off"): "Part 2: with Browsing off, a duplicate of the Browser made and the Browser removed, with no router write "
                   "and no key written (K3)",
    (2, "k3_on"): "Part 2: Browsing on again re-linked nothing: no Browser found, the owner key unchanged, both copies "
                  "recorded, no lock (K3)",
    (2, "k3_show"): "Part 2: the next show made a fresh Browser at the end with the lock; both copies' counts and properties "
                    "unchanged (K3)",
    (2, "copy_finder"): "Part 2: the Finder-open policy read the tagged copy and skipped the Browser, changing neither (K15, "
                        "D217)",
    (2, "cleanup"): "Part 2: cleanup removed the trial's 4 playlists and made the playlist active at the start active again",
}
ROLES_RECORD_KEYS = ("index", "part", "step", "ok", "why")
# The fields of a roles line the startup scan must find as part 1 left them.
ROLES_KEPT = ("browser", "nowplaying", "copy", "copies", "playlists", "browser_count", "copy_props")


def roles_trial_of(launch):
    """The roles trial (W13), or None."""
    return next((t for t in launch.trials if t.fields.get("kind") == "roles"), None)


def roles_part_of(launch):
    trial = roles_trial_of(launch)
    return to_int(trial.fields.get("part")) if trial is not None else None


def roles_records(launch):
    """Each step's record by its name, the last of a name kept."""
    return {record.get("step"): record for record in launch.roles_steps}


def roles_evidence(record):
    if record is None:
        return "no record"
    fields = " ".join("%s=%s" % (k, v) for k, v in record.items() if k not in ROLES_RECORD_KEYS)
    why = record.get("why", "-")
    return ("why=%s; " % why if why != "-" else "") + fields


def roles_line(launch):
    """The launch's roles line (part 1's last step, part 2's scan), or {}."""
    return launch.roles_lines[-1] if launch.roles_lines else {}


def roles_launch_checks(launch, part):
    """One launch's own checks: its pin, its steps, nothing played, nothing recorded."""
    checks = []
    trial = roles_trial_of(launch)
    if trial is None or roles_part_of(launch) != part:
        return [("Part %d: the roles trial ran" % part, False,
                 "no roles trial in this launch" if trial is None else "the launch ran part %s" % trial.fields.get("part", "-"))]
    mode = census_mode(launch)
    checks.append(("Part %d: the plan pinned Browsing on (jl.browsing.enabled 1)" % part, mode == "1",
                   "the probe pinned %s" % (mode if mode is not None else "no jl.browsing.enabled")))
    records = roles_records(launch)
    missing = [step for step in ROLES_STEPS[part] if step not in records]
    status = trial.end_fields.get("status")
    checks.append(("Part %d: the trial ran each of its steps" % part, status == "done" and not missing,
                   "ended %s, %d of %d steps%s" % (status or "unfinished", len(ROLES_STEPS[part]) - len(missing),
                                                   len(ROLES_STEPS[part]), "; no %s" % ", ".join(missing) if missing else "")))
    skips, acted = finder_marks_of(launch)
    detects = sum(1 for e in launch.events if e.name == "finder_detect" and e.a == 1)
    for step in ROLES_STEPS[part]:
        record = records.get(step)
        passed = record is not None and record.get("ok") == "1"
        evidence = roles_evidence(record)
        if step == "copy_finder":
            # K15: the marks under it too: the copy's replace detected, the Browser's skipped, no list changed.
            passed = passed and skips >= 1 and detects >= 1 and acted == 0
            evidence += "; marks: %d %s, %d finder_detect, %d finder_exit acted or cleared" % (skips, FINDER_ROLE_SKIP, detects,
                                                                                               acted)
        checks.append((ROLES_STEP_CHECKS[(part, step)], passed, evidence))
    playing = [r.get("step", "-") for r in launch.roles_steps if r.get("playing") != "0" or r.get("guard_stops") != "0"]
    checks.append(("Part %d: nothing played: no guard stop, nothing playing at any step (K2)" % part,
                   launch.guard_stops == 0 and not playing and trial.end_fields.get("guard_stops") == "0",
                   "%d guard stops%s" % (launch.guard_stops, "; playing or stopped at %s" % ", ".join(playing) if playing else "")))
    checks.append(("Part %d: no Play recorded, and no default action or play/pause of SimPlaylist's own reached the host" % part,
                   not launch.recorded, "%d recorded" % len(launch.recorded) if launch.recorded else "none recorded"))
    return checks


def roles_census_between(first, second):
    """Between the launches, from the census: (index.txt has 3 new GUIDs, the roles line's, each with a props file), and
    (the copy's props file as part 1 left it), each as (passed, what it rests on)."""
    line = roles_line(first)
    named = [line.get(key, "-") for key in ("browser", "nowplaying", "copy")]
    before = read_census(os.path.join(first.folder, CENSUS_BEFORE))
    after = read_census(os.path.join(first.folder, CENSUS_AFTER))
    if before is None or after is None:
        new = (False, "no census %s part 1" % ("before" if before is None else "after"))
    else:
        added = [gh for gh in after["order"] if gh not in before["playlists"]]
        count = (to_int(after["index"].get("guids"), 0) or 0) - (to_int(before["index"].get("guids"), 0) or 0)
        files = [gh for gh in added if after["playlists"][gh].get("dump") not in ("none",) + CENSUS_UNREAD]
        passed = count == 3 and sorted(added) == sorted(named) and len(files) == 3
        new = (passed, "index.txt %+d GUIDs; %d new, %d of them the roles line's, %d with a props file" % (
            count, len(added), len([gh for gh in added if gh in named]), len(files)))
    copy = line.get("copy", "-")
    left = read_census(os.path.join(second.folder, CENSUS_BEFORE))
    if after is None or left is None:
        kept = (False, "no census %s" % ("after part 1" if after is None else "before part 2"))
    else:
        dump_after = after["playlists"].get(copy, {}).get("dump", "none")
        dump_left = left["playlists"].get(copy, {}).get("dump", "none")
        kept = (dump_after not in ("none",) + CENSUS_UNREAD and dump_after == dump_left,
                "the copy's props dump %s after part 1, %s before part 2" % (dump_after[:12], dump_left[:12]))
    return new, kept


ROLES_SCAN_PANELS = ("Part 2: role-pair's panels show what the startup scan found: the role:browser panel the Browser, the "
                     "role:nowplaying panel Now Playing (W14)")


def roles_scan_panels(second):
    """Part 2's role panels against its scan (W14): (passed, what it rests on). A scan record from before W14 has no panel
    fields, and fails."""
    scan = roles_records(second).get("scan")
    if scan is None:
        return False, "no scan record"
    browser, nowplaying = scan.get("browser", "-"), scan.get("nowplaying", "-")
    shown = scan.get("panel_browser"), scan.get("panel_nowplaying")
    if shown == (None, None):
        return False, "the scan record has no panel fields: a probe build from before W14, or no role-pair.txt"
    passed = (scan.get("role_panels") == "2" and browser != "-" and nowplaying != "-" and shown == (browser, nowplaying))
    return passed, "%s role panels; browser panel %s, scan %s; nowplaying panel %s, scan %s" % (
        scan.get("role_panels", "-"), shown[0] or "-", browser, shown[1] or "-", nowplaying)


def roles_checks(first, second, third=None):
    """The roles trial's checks over its launches, the pair and launch 3: (what, passed, what it rests on)."""
    checks = roles_launch_checks(first, 1) + roles_launch_checks(second, 2)
    scan_panels = roles_scan_panels(second)
    checks.append((ROLES_SCAN_PANELS, scan_panels[0], scan_panels[1]))
    new, kept = roles_census_between(first, second)
    checks.append(("Between the launches: index.txt has 3 new GUIDs, the Browser's, Now Playing's and the copy's, each with "
                   "its props file", new[0], new[1]))
    checks.append(("Between the launches: the copy's props file as part 1 left it", kept[0], kept[1]))
    left, found = roles_line(first), roles_line(second)
    differ = [key for key in ROLES_KEPT if left.get(key) is None or left.get(key) != found.get(key)]
    checks.append(("Part 2's startup scan found what part 1 left: the same Browser, Now Playing and copy, the copy's "
                   "properties, the Browser's count and the playlist count", bool(left) and bool(found) and not differ,
                   "no roles line in part %d" % (1 if not left else 2) if not left or not found else
                   "differ: %s" % ", ".join("%s %s/%s" % (k, left.get(k, "-"), found.get(k, "-")) for k in differ) if differ
                   else "browser %s, nowplaying %s, copy %s, %s playlists" % (found.get("browser"), found.get("nowplaying"),
                                                                              found.get("copy"), found.get("playlists"))))
    trial1, cleanup = roles_trial_of(first), roles_records(second).get("cleanup") or {}
    start_count = trial1.fields.get("playlists") if trial1 is not None else None
    checks.append(("Part 2's cleanup left the playlist count part 1 started with",
                   start_count is not None and cleanup.get("count") == start_count,
                   "%s at part 1's start, %s after the cleanup" % (start_count or "-", cleanup.get("count", "-"))))
    if third is None:
        checks.append((ROLES_THIRD_RAN, False, "no launch 3"))
    else:
        checks.extend(("Launch 3: " + what, passed, evidence) for what, passed, evidence in role_panels_checks(third))
    return checks


def roles_notes(first, second):
    """What the trial measures and doesn't gate: whether the recycler kept the role tag (p7-design 11 item 7), and whether
    the host had loaded the playlists at on_init (item 5)."""
    notes = []
    restore = roles_records(first).get("restore") or {}
    if restore:
        notes.append("The recycler kept the role tag on the restored Browser (p7-design 11 item 7): %s." % (
            "yes" if restore.get("restored_tag") == "1" else "no"))
    state, line = second.first_state or {}, roles_line(second)
    at_init, scanned = to_int(state.get("playlists")), to_int(line.get("playlists"))
    if at_init is not None and scanned is not None:
        notes.append("Playlists loaded at on_init in part 2 (p7-design 11 item 5): %s, %d at on_init, %d at the scan." % (
            "yes" if at_init == scanned else "no", at_init, scanned))
    return notes


ROLES_THIRD_RAN = "Launch 3 ran: a fresh copy with role-pair.txt and Browsing off (W14)"


def roles_pair(launches):
    """The label's two roles launches, part 1's and part 2's, each None when missing."""
    parts = {}
    for launch in launches:
        part = roles_part_of(launch)
        if part in (1, 2):
            parts[part] = launch
    return parts.get(1), parts.get(2)


def roles_third(launches):
    """The label's launch 3 (W14): the roles row's third launch, the panels trial; None when missing."""
    return next((l for l in launches if l.row == "roles" and l.rep == 3 and panels_trial_of(l) is not None), None)


def roles_failures(first, second, third=None):
    if first is None or second is None:
        return ["The roles trial ran in both launches"]
    return [what for what, passed, _ in roles_checks(first, second, third) if not passed]


def roles_verdict(first_folder, second_folder, third_folder=None):
    """The roles launches, the pair and launch 3: pass, or fail and which checks."""
    third = verdict_launch(third_folder) if third_folder else None
    failed = roles_failures(verdict_launch(first_folder), verdict_launch(second_folder), third)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def roles_lines(launches):
    """The roles trial, or nothing for a label with none."""
    first, second = roles_pair(launches)
    third = roles_third(launches)
    if first is None and second is None:
        return []
    lines = ["## Roles", "",
             "The router's role playlists across a restart (W13, \"Roles\" in docs/OPEN_PATH_PROBE.md), two launches on one "
             "run copy in mode 1 with no playback: a copy of the Browser made as a user's duplicate is, the Browser removed "
             "and restored from the recycler (K3's re-link), the startup scan, a copy made with Browsing off (K3), and the "
             "Finder-open policy on a tagged copy and on the Browser (K15).", ""]
    if first is None or second is None:
        lines.extend(["Only part %d ran, so there's no verdict." % (1 if second is None else 2), ""])
        return lines
    checks = roles_checks(first, second, third)
    failed = [what for what, passed, _ in checks if not passed]
    lines.extend(["The roles verdict: %s." % ("FAIL" if failed else "pass"), "",
                  "| Check | Result | What it rests on |", "|---|---|---|"])
    for what, passed, evidence in checks:
        lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
    lines.append("")
    notes = roles_notes(first, second)
    if notes:
        lines.extend(notes + [""])
    return lines


def roles_flags(launches):
    """A label whose roles verdict fails."""
    first, second = roles_pair(launches)
    if first is None and second is None:
        return []
    failed = roles_failures(first, second, roles_third(launches))
    return ["the roles verdict fails: %s" % "; ".join(failed)] if failed else []


# Role panels (W14, measure_open_path.sh --panels --layout role-pair.txt [--role-steps], and the roles trial's launch 3):
# role:browser beside role:nowplaying. With Browsing off, as every run is pinned unless its plan says otherwise (D230), both
# say "Browsing is off" over an empty list (D226) and the census reads untouched. The role steps pin the mode to 1, 0 and 1
# again with browsingChanged (K4), and hold the panels, the router's two playlists and its lock to each.
ROLE_STEPS = ("role_on", "role_off", "role_on_again")
ROLE_PANEL_BINDS = ("browser", "nowplaying")
ROLE_STEP_CHECKS = {
    "role_on": "role_on (mode 1): the panels made Browser and Now Playing at the end (2 new playlists, tagged), show them "
               "under their names, and our lock is on the Browser alone",
    "role_off": "role_off (mode 0): both panels say Browsing is off over an empty list, our lock is off, the two playlists stay",
    "role_on_again": "role_on_again (mode 1): the same two playlists again, none made, our lock back on the Browser alone",
}


def role_panels_plan(launch):
    trial = panels_trial_of(launch)
    return plan_trial(launch, trial) if trial is not None else {}


def role_panel_lines(launch, step):
    """The role panels' "# panel" lines at a step, by their bind."""
    return {line.get("bind"): line for line in launch.panel_lines
            if line.get("step") == step and line.get("bind") in ROLE_PANEL_BINDS}


def role_off_problems(lines):
    """What isn't the placeholder at a step with Browsing off: each role panel band=browsing_off, ref=none, count=0."""
    problems = []
    for bind in ROLE_PANEL_BINDS:
        line = lines.get(bind)
        if line is None:
            problems.append("no %s panel" % bind)
        elif (line.get("band"), line.get("ref"), line.get("count")) != ("browsing_off", "none", "0"):
            problems.append("the %s panel band=%s ref=%s count=%s" % (bind, line.get("band", "-"), line.get("ref", "-"),
                                                                       line.get("count", "-")))
    return problems


def role_on_problems(lines):
    """What isn't the role's playlist at a step with Browsing on: each role panel band and ref its role's."""
    problems = []
    for bind in ROLE_PANEL_BINDS:
        line = lines.get(bind)
        if line is None:
            problems.append("no %s panel" % bind)
        elif (line.get("band"), line.get("ref")) != (bind, bind):
            problems.append("the %s panel band=%s ref=%s" % (bind, line.get("band", "-"), line.get("ref", "-")))
    return problems


def role_step_problems(step, record, first):
    """A role step's record against what its mode gives; first is role_on's record, for the steps after it."""
    if record is None:
        return ["no record"]
    want = {"event": "1", "added": "2", "tagged_browser": "1", "tagged_np": "1", "playing": "0", "guard_stops": "0",
            "settle_ok": "1"}
    if step == "role_off":
        want.update({"browsing_on": "0", "lock": "0", "lock_browser": "0", "lock_np": "0", "panel_browser": "-",
                     "panel_nowplaying": "-", "role_panels": "2"})
    else:
        want.update({"browsing_on": "1", "lock": "1", "lock_browser": "1", "lock_np": "0", "role_panels": "2"})
    problems = ["%s=%s" % (key, record.get(key, "-")) for key, value in want.items() if record.get(key) != value]
    browser, nowplaying = record.get("browser", "-"), record.get("nowplaying", "-")
    if browser == "-" or nowplaying == "-":
        problems.append("no tagged Browser or Now Playing")
    if step != "role_off" and (record.get("panel_browser"), record.get("panel_nowplaying")) != (browser, nowplaying):
        problems.append("the panels show %s and %s, not the two playlists" % (record.get("panel_browser", "-"),
                                                                            record.get("panel_nowplaying", "-")))
    if step != "role_on" and first is not None and (browser, nowplaying) != (first.get("browser"), first.get("nowplaying")):
        problems.append("not role_on's two playlists")
    return problems


def role_panels_checks(launch):
    """A role layout's checks (W14): (what, passed, what it rests on)."""
    trial = panels_trial_of(launch)
    if trial is None:
        return [("The panels trial ran", False, "no panels trial in this launch")]
    plan = plan_trial(launch, trial)
    with_steps = plan.get("role_steps") == 1
    checks = []
    mode = census_mode(launch)
    checks.append(("The probe pinned Browsing off at launch (jl.browsing.enabled 0)", mode == "0",
                   "the probe pinned %s" % (mode if mode is not None else "no jl.browsing.enabled")))
    steps = {fields.get("step"): fields for fields in launch.panels_steps}
    wanted = list(PANELS_STEPS) + (list(ROLE_STEPS) if with_steps else [])
    unsettled = [step for step in wanted if (steps.get(step) or {}).get("settle") != "ok"]
    status = trial.end_fields.get("status")
    checks.append(("The trial ran to its end, every step settled", status == "ok" and not unsettled,
                   "ended %s%s" % (status or "unfinished", "; not settled: %s" % ", ".join(unsettled) if unsettled else "")))
    off = []
    for step in PANELS_STEPS:
        off.extend("%s: %s" % (step, problem) for problem in role_off_problems(role_panel_lines(launch, step)))
    checks.append(("At each of the four steps both role panels say Browsing is off over an empty list (D226)", not off,
                   "; ".join(off[:4]) if off else "%d lines" % (2 * len(PANELS_STEPS))))
    if not with_steps:
        census = census_verdict_of(launch, read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW))
        checks.append(("The census: profile untouched, so nothing made, no property, no lock, no jl.browsing key (3.12)",
                       census["word"] == "untouched", census["text"]))
    else:
        records = {record.get("step"): dict(record) for record in launch.role_steps}
        for step, record in records.items():
            record["settle_ok"] = "1" if (steps.get(step) or {}).get("settle") == "ok" else "0"
        first = records.get("role_on")
        for step in ROLE_STEPS:
            problems = role_step_problems(step, records.get(step), first)
            lines = role_panel_lines(launch, step)
            problems += role_off_problems(lines) if step == "role_off" else role_on_problems(lines)
            checks.append((ROLE_STEP_CHECKS[step], not problems, "; ".join(problems[:4]) if problems else
                           "browser %s, nowplaying %s" % ((records.get(step) or {}).get("browser", "-"),
                                                          (records.get(step) or {}).get("nowplaying", "-"))))
        made = [(first or {}).get("browser", "-"), (first or {}).get("nowplaying", "-")]
        before = read_census(os.path.join(launch.folder, CENSUS_BEFORE))
        after = read_census(os.path.join(launch.folder, CENSUS_AFTER))
        if before is None or after is None:
            new = (False, "no census %s" % ("before" if before is None else "after"))
        else:
            added = [gh for gh in after["order"] if gh not in before["playlists"]]
            removed = [gh for gh in before["order"] if gh not in after["playlists"]]
            count = (to_int(after["index"].get("guids"), 0) or 0) - (to_int(before["index"].get("guids"), 0) or 0)
            new = (count == 2 and not removed and sorted(added) == sorted(made) and "-" not in made,
                   "index.txt %+d GUIDs; %d new, %d of them role_on's, %d gone" % (
                       count, len(added), len([gh for gh in added if gh in made]), len(removed)))
        checks.append(("The census: exactly 2 new GUIDs, the Browser and Now Playing role_on made, none gone", new[0], new[1]))
        locked = [line for line in launch.census_pl if line.get("lock") == "1"]
        browser = made[0]
        checks.append(("At the plan's end exactly 1 lock, ours, on the Browser",
                       len(locked) == 1 and locked[0].get("gh") == browser and locked[0].get("mask") == "0x40",
                       "no in-process census" if launch.census_cfg is None and not launch.census_pl else
                       "%d locks%s" % (len(locked), ": " + ", ".join("%s %s" % (l.get("gh", "-"), l.get("mask", "-"))
                                                                     for l in locked[:3]) if locked else "")))
    playing = [r.get("step", "-") for r in launch.role_steps if r.get("playing") != "0" or r.get("guard_stops") != "0"]
    checks.append(("Nothing played: no guard stop, nothing playing at a role step (K2)", launch.guard_stops == 0 and not playing,
                   "%d guard stops%s" % (launch.guard_stops, "; playing at %s" % ", ".join(playing) if playing else "")))
    return checks


def role_panels_failures(launch):
    return [what for what, passed, _ in role_panels_checks(launch) if not passed]


def role_panels_verdict(folder):
    """One role layout's launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if panels_trial_of(launch) is None:
        return "fail: no panels trial in this launch"
    # K2's gate is its own last check, as the router's is: the roles trial's launch 3 is held to it the same way.
    failed = role_panels_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def role_panels_launches(launches):
    """The label's role layout launches, but the roles trial's launch 3, which "Roles" holds."""
    return [l for l in launches if role_panels_plan(l).get("role_panels") == 1 and l.row != "roles"]


def role_panels_lines(launches):
    """The role panels, launch by launch, or nothing for a label with none."""
    taken = role_panels_launches(launches)
    if not taken:
        return []
    lines = ["## Role panels", "",
             "role:browser beside role:nowplaying (W14, \"Role panels\" in docs/OPEN_PATH_PROBE.md): with Browsing off both "
             "say so over an empty list and the census reads untouched; the role steps pin the mode to 1, 0 and 1 again "
             "(K4).", ""]
    for launch in taken:
        checks = role_panels_checks(launch)
        failed = [what for what, passed, _ in checks if not passed]
        lines.extend(["%s, %s: %s." % (launch.describe(), "with the role steps" if role_panels_plan(launch).get("role_steps") == 1
                                       else "Browsing off", "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


def role_panels_flags(launches):
    flags = []
    for launch in role_panels_launches(launches):
        flags.extend("the role panels, %s: %s" % (launch.describe(), what) for what in role_panels_failures(launch))
    return flags


# The Browser's replace and the 200k Browser (W18, measure_open_path.sh --browser, "Browser replace and the 200k Browser" in
# docs/OPEN_PATH_PROBE.md): each launch on a fresh copy with roles-browser.txt and Browsing pinned on. The edits trial's
# browser variant makes five Shows into the Browser, each timed as X1's replace and recorded in "# browser_show"; then the
# flick trial on the 200k Browser ("browser": 1 in its plan), and the browser trial: the fork at 200k through the router's
# lock and the cleanup. p7-design section 6's targets: X1's 50 ms on the two Shows between the fixtures (item 1, gated), the
# same-count Show's old groups up until validation (item 2, reported), each block of the panel's work on main at 200k
# under 16 ms (item 3, gated: W18b on a miss), the 200k flick's longest draw under 16.7 ms (item 4, gated), the fork at 200k
# under 50 ms (item 5, reported: a phase C item).
BROWSER_REPEATS = 4
BROWSER_STEP_TEXT = {
    EDIT_SHOW_COLD: "the 50k fixture, tags unread (cold)",
    EDIT_SHOW_10K: "the 10k fixture over the 50k",
    EDIT_SHOW_SAME: "as many of the 50k fixture's tracks (same count)",
    EDIT_SHOW_50K: "the 50k fixture over a 10k",
    EDIT_SHOW_200K: "the 50k fixture four times over (200k)",
}
BROWSER_SHOW_COLUMNS = ("step", "result", "show_us", "count", "expected", "same", "holds", "undo", "panel_ref", "panel_count",
                        "panel_opens", "active", "active_same", "browser_active", "distinct", "repeats", "band_ok", "hash_us")
# W18b: what "# browser_band" must say: the undo after the same-count Show put the step before's list back at the same
# count with the origin kept, so the band reads plain, and the redo put the Show's list back with its label.
BROWSER_BAND_WANTED = (("undo", "1"), ("undo_settled", "1"), ("undo_changed", "1"), ("undo_count_kept", "1"),
                       ("undo_holds", "0"), ("undo_band_ok", "1"), ("redo", "1"), ("redo_settled", "1"), ("redo_same", "1"),
                       ("redo_holds", "1"), ("redo_band_ok", "1"))
# The wording for a record or a field a probe build doesn't write yet.
BEFORE_W18B = "a probe build from before W18b"
# The old layout kept and checked, as replace_path says it: what a same-count Show does until validation has read the list.
OLD_LAYOUT_KEPT = "the old layout kept and checked"


def browser_trial_of(launch):
    """The edits trial whose plan says browser (W18), or None."""
    return next((t for t in launch.trials if t.fields.get("kind") == "edits" and plan_trial(launch, t).get("browser") == 1), None)


def browser_flick_of(launch):
    """The flick trial on the panel's Browser (W18), or None."""
    return next((t for t in launch.trials if t.fields.get("kind") == "flick" and plan_trial(launch, t).get("browser") == 1), None)


def browser_end_of(launch):
    """The browser trial: the fork at 200k and the cleanup (W18), or None."""
    return next((t for t in launch.trials if t.fields.get("kind") == "browser"), None)


def browser_step(trial, number):
    """An edits step of the browser trial by its EditStep, or None."""
    if trial is None:
        return None
    return next((step for step in trial.edit_steps if step["step"] == number), None)


def browser_record(launch, number):
    """The "# browser_show" record of a step, the last of a number kept, or None."""
    found = None
    for record in launch.browser_shows:
        if to_int(record.get("step")) == number:
            found = record
    return found


def browser_stale_ms(step):
    """How long a Show kept the old groups up (p7-design section 6 item 2): to the whole list's groups_complete when the panel
    kept the old layout and checked it, 0.0 when it put up a window instead, None with no word of either."""
    if step is None or "replace_path" not in step:
        return None
    if OLD_LAYOUT_KEPT in step["replace_path"]:
        return step.get("to_whole")
    return 0.0


def browser_fork_ms(launch):
    """The fork at 200k on main, in ms: its router_fork span, else the record's fork_us, else None."""
    trial = browser_end_of(launch)
    if trial is not None and trial.begin_t is not None:
        high = trial.end_t if trial.end_t is not None else float("inf")
        within = [e for e in launch.events if trial.begin_t <= e.t <= high]
        spans = spans_of(within, "router_fork")
        if spans:
            return (spans[-1][1].t - spans[-1][0].t) / 1e6
    fork_us = to_int((launch.browser_fork or {}).get("fork_us"))
    return fork_us / 1e3 if fork_us is not None else None


def browser_x1_check(trial, number, what):
    step = browser_step(trial, number)
    if step is None:
        return (what, False, "no such step")
    problems = replace_problems(step)
    if "to_flush" not in step:
        problems.insert(0, "no flush took it")
    return (what, not problems, "; ".join(problems) or
            "grouped %.1f ms after the Show, nothing in view moved, the whole list grouped at %.1f ms" % (
                step["to_grouped"], step["to_whole"]))


def browser_checks(launch):
    """One --browser launch's checks: (what, passed, what it rests on)."""
    trial = browser_trial_of(launch)
    if trial is None:
        return [("The browser trial ran", False, "no edits trial with browser in its plan")]
    checks = []
    mode = census_mode(launch)
    checks.append(("The plan pinned Browsing on (jl.browsing.enabled 1)", mode == "1",
                   "the probe pinned %s" % (mode if mode is not None else "no jl.browsing.enabled: a probe build from before W12")))
    status = trial.end_fields.get("status")
    skipped = to_int(trial.end_fields.get("skipped"), 0)
    missing = [EDIT_STEPS[n] for n in BROWSER_SHOWS if browser_step(trial, n) is None]
    unsettled = [EDIT_STEPS[n] for n in BROWSER_SHOWS if browser_step(trial, n) is not None and not browser_step(trial, n)["settled"]]
    checks.append(("The Shows ran to their end, every step settled", status == "settled" and not skipped and not missing
                   and not unsettled,
                   "ended %s, %s steps, %d skipped%s%s" % (status or "unfinished", trial.end_fields.get("steps", "-"), skipped,
                                                         "; no %s" % ", ".join(missing) if missing else "",
                                                         "; not settled: %s" % ", ".join(unsettled) if unsettled else "")))
    wrong = []
    for number in BROWSER_SHOWS:
        record = browser_record(launch, number)
        if record is None:
            wrong.append("%s: no record" % EDIT_STEPS[number])
        elif not (record.get("result") == "0" and record.get("same") == "1" and record.get("holds") == "1" and
                  record.get("undo") == "1" and record.get("count") == record.get("expected")):
            wrong.append("%s: result=%s count=%s expected=%s same=%s holds=%s undo=%s" % (
                EDIT_STEPS[number], record.get("result", "-"), record.get("count", "-"), record.get("expected", "-"),
                record.get("same", "-"), record.get("holds", "-"), record.get("undo", "-")))
    checks.append(("Each Show put its list in the Browser: Done, the count and order shown, its origin holding it, an undo "
                   "point (K18)", not wrong, "; ".join(wrong[:3]) if wrong else "%d Shows" % len(BROWSER_SHOWS)))
    off = ["step %s: the panel showed %s, %s rows of %s; active %s, the one at the start %s, the Browser active %s" % (
        r.get("step", "-"), r.get("panel_ref", "-"), r.get("panel_count", "-"), r.get("count", "-"), r.get("active", "-"),
        r.get("active_same", "-"), r.get("browser_active", "-")) for r in launch.browser_shows
        if r.get("panel_ref") != "browser" or r.get("panel_count") != r.get("count") or r.get("active_same") != "1"
        or r.get("browser_active") != "0"]
    checks.append(("The role:browser panel showed the Browser, all of it, at every step, the playlist active at the start "
                   "still active and the Browser never (K12)", bool(launch.browser_shows) and not off,
                   "; ".join(off[:3]) if off else "%d records" % len(launch.browser_shows) if launch.browser_shows else
                   "no browser_show line: a probe build from before W18"))
    checks.append(browser_x1_check(trial, EDIT_SHOW_10K, "Show 50k to 10k held X1's rule (D11)"))
    checks.append(browser_x1_check(trial, EDIT_SHOW_50K, "Show 10k to 50k held X1's rule (D11)"))
    # Against the 50k Show's own record, step 13's or else step 10's, both the 50k fixture as it is: the fixture may hold a
    # track twice (a source listing it in two ranges), so its distinct can be under its count, and the 200k's is that.
    record = browser_record(launch, EDIT_SHOW_200K)
    base = browser_record(launch, EDIT_SHOW_50K) or browser_record(launch, EDIT_SHOW_COLD)
    count, distinct = to_int((record or {}).get("count")), to_int((record or {}).get("distinct"))
    base_count, base_distinct = to_int((base or {}).get("expected")), to_int((base or {}).get("distinct"))
    scratch = (record is not None and base is not None and record.get("repeats") == str(BROWSER_REPEATS) and count is not None
               and distinct is not None and base_count is not None and distinct > 0 and count == BROWSER_REPEATS * base_count
               and distinct == base_distinct and record.get("count") == record.get("expected"))
    checks.append(("The scratch 200k Browser: the 50k fixture's tracks four times over, duplicates stated", scratch,
                   "no record" if record is None else "count=%s distinct=%s repeats=%s; the 50k Show's %s: %s duplicates" % (
                       record.get("count", "-"), record.get("distinct", "-"), record.get("repeats", "-"),
                       "no record" if base is None else "expected=%s distinct=%s" % (base.get("expected", "-"),
                                                                                     base.get("distinct", "-")),
                       count - distinct if count is not None and distinct is not None else "-")))
    checks.extend(browser_band_checks(launch, trial))
    step = browser_step(trial, EDIT_SHOW_200K)
    longest = step.get("main_longest") if step else None
    checks.append(("200k: each block of the panel's work on main under %g ms (p7-design section 6 item 3)" % BROWSER_MAIN_TARGET_MS,
                   longest is not None and longest < BROWSER_MAIN_TARGET_MS,
                   "no step" if step is None else "no span on main after the Show" if longest is None else
                   "longest block %.1f ms, of %d blocks, %.1f ms in all" % (longest, step["main_blocks"], step["main_sum"])))
    flick = browser_flick_of(launch)
    if flick is None:
        checks.append(("The flick on the 200k Browser: settled on it, longest draw under %g ms (section 6 item 4)" % FLICK_DRAW_TARGET_MS,
                       False, "no flick trial with browser in its plan"))
    else:
        draw = flick.metrics.get("flick_draw_longest")
        settled = flick.end_fields.get("status") == "settled" and flick.end_fields.get("active_ok") == "1"
        checks.append(("The flick on the 200k Browser: settled on it, longest draw under %g ms (section 6 item 4)" % FLICK_DRAW_TARGET_MS,
                       settled and draw is not None and draw < FLICK_DRAW_TARGET_MS,
                       "ended %s, on the Browser %s, longest draw %s, items %s" % (
                           flick.end_fields.get("status", "unfinished"), flick.end_fields.get("active_ok", "-"),
                           "%.1f ms" % draw if draw is not None else "none", flick.fields.get("items", "-"))))
    fork = launch.browser_fork
    checks.append(("The fork at 200k: the lock forked once, recorded at Now Playing, which holds the Browser's list",
                   fork is not None and fork.get("ok") == "1" and fork.get("np_count") == fork.get("browser_count"),
                   "no browser_fork line" if fork is None else " ".join("%s=%s" % (k, fork.get(k, "-")) for k in (
                       "why", "took", "came", "lock_reached", "result", "start", "browser_count", "np_count", "np_same",
                       "browser_same"))))
    cleanup = launch.browser_cleanup
    checks.append(("Cleanup removed the Browser and Now Playing and made the playlist active at the start active again",
                   cleanup is not None and cleanup.get("ok") == "1",
                   "no browser_cleanup line" if cleanup is None else " ".join("%s=%s" % (k, cleanup.get(k, "-")) for k in (
                       "why", "removed", "browser_gone", "np_gone", "active_back"))))
    end = browser_end_of(launch)
    playing = (fork or {}).get("playing", "0") != "0" or (fork or {}).get("guard_stops", "0") != "0"
    checks.append(("Nothing played: no guard stop, nothing playing (K2)",
                   launch.guard_stops == 0 and not playing and end is not None and end.end_fields.get("guard_stops") == "0",
                   "%d guard stops%s%s" % (launch.guard_stops, "; playing at the fork" if playing else "",
                                           "" if end is not None else "; no browser trial")))
    starts = [fields for tag, fields in launch.recorded if tag == "router_start"]
    host = [tag for tag, _ in launch.recorded if tag != "router_start"]
    elsewhere = [fields.get("playlist", "-") for fields in starts if fields.get("playlist") != "nowplaying"]
    checks.append(("The one Play, the fork's, recorded at Now Playing; no default action or play/pause reached the host",
                   len(starts) == 1 and not elsewhere and not host,
                   "%d router_start lines%s; %s" % (len(starts), "; at %s" % ", ".join(elsewhere) if elsewhere else "",
                                                     "%d recorded besides" % len(host) if host else "nothing else recorded")))
    return checks


B_BAND_OK_TEXT = ("Each Show's band showed what the probe reads: the Show's label while its origin holds the list, plain "
                  "\"Browser\" otherwise (W18b)")
B_NO_HASH_TEXT = "Each Show's band read its label with no order hash over the list (W18b)"
B_UNDO_TEXT = ("The Browser's undo after the same-count Show made the band plain, the redo brought the label back, each "
               "read after its flush (W18b)")


def browser_band_checks(launch, trial):
    """W18b's three checks of the role band: what it showed at each Show, that no Show's band hashed the list, and the
    undo and redo after the same-count Show. A record or a field a probe build doesn't write yet fails, BEFORE_W18B."""
    checks = []
    wrong = []
    for number in BROWSER_SHOWS:
        record = browser_record(launch, number)
        value = None if record is None else record.get("band_ok")
        if value != "1":
            wrong.append("%s: %s" % (EDIT_STEPS[number], "no record" if record is None else
                                     "no band_ok, " + BEFORE_W18B if value is None else "band_ok=" + value))
    checks.append((B_BAND_OK_TEXT, not wrong, "; ".join(wrong[:3]) if wrong else "%d Shows" % len(BROWSER_SHOWS)))
    wrong = []
    reads = []
    for number in BROWSER_SHOWS:
        step = browser_step(trial, number)
        if step is None:
            wrong.append("%s: no step" % EDIT_STEPS[number])
            continue
        checks_made, hashes = step.get("band_checks", 0), step.get("band_hashes", 0)
        reads.append("%d/%d" % (checks_made, hashes))
        if not checks_made:
            wrong.append("%s: no band span, %s" % (EDIT_STEPS[number], BEFORE_W18B))
        elif hashes:
            wrong.append("%s: %d of %d reads hashed (%.1f ms)" % (EDIT_STEPS[number], hashes, checks_made,
                                                                  step.get("band_hash_ms", 0.0)))
    checks.append((B_NO_HASH_TEXT, not wrong, "; ".join(wrong[:3]) if wrong else
                   "reads/hashes by Show: %s" % ", ".join(reads)))
    band = launch.browser_band
    if band is None:
        checks.append((B_UNDO_TEXT, False, "no browser_band line: " + BEFORE_W18B))
    else:
        off = ["%s=%s" % (field, band.get(field, "-")) for field, wanted in BROWSER_BAND_WANTED if band.get(field) != wanted]
        checks.append((B_UNDO_TEXT, not off, ", ".join(off) if off else
                       "undo: plain, %s hashes; redo: the label, %s hashes" % (band.get("undo_hashes", "-"),
                                                                             band.get("redo_hashes", "-"))))
    return checks


def browser_verdict(folder):
    """One --browser launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    analyse_launch(launch)
    failed = [what for what, passed, _ in browser_checks(launch) if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def fmt_high(values):
    """Median / highest, in ms, or -."""
    if not values:
        return "-"
    return "%.1f / %.1f" % (statistics.median(values), max(values))


def browser_target_rows(launches):
    """p7-design section 6's targets over the label's --browser launches: (item, what, measured, target, result)."""
    trials = [(l, browser_trial_of(l)) for l in launches]
    rows = []
    for number, direction in ((EDIT_SHOW_10K, "50k to 10k"), (EDIT_SHOW_50K, "10k to 50k")):
        steps = [browser_step(t, number) for _, t in trials]
        steps = [s for s in steps if s is not None]
        grouped = [s["to_grouped"] for s in steps if "to_grouped" in s]
        good = sum(1 for s in steps if not replace_problems(s))
        rows.append(("1", "Show %s: edit to grouped draw, nothing moving after, the whole list grouped" % direction,
                     "%s; %d of %d held X1's rule" % (fmt_high(grouped), good, len(steps)), "under %d ms in each launch" % REPLACE_TARGET_MS,
                     "met" if steps and good == len(steps) else "MISSED: section 6 item 1"))
    stale = [browser_stale_ms(browser_step(t, EDIT_SHOW_SAME)) for _, t in trials]
    stale = [v for v in stale if v is not None]
    rows.append(("2", "Same-count Show: the old groups up until validation", fmt_high(stale),
                 "under %d ms (reported)" % REPLACE_TARGET_MS,
                 "-" if not stale else "met" if max(stale) < REPLACE_TARGET_MS else "over: section 6 item 2"))
    blocks = [browser_step(t, EDIT_SHOW_200K) for _, t in trials]
    blocks = [s["main_longest"] for s in blocks if s is not None and "main_longest" in s]
    rows.append(("3", "200k Show: the longest block of the panel's work on main", fmt_high(blocks),
                 "under %g ms" % BROWSER_MAIN_TARGET_MS,
                 "-" if not blocks else "met" if max(blocks) < BROWSER_MAIN_TARGET_MS else "MISSED: section 6 item 3 (W18b)"))
    draws = [f.metrics["flick_draw_longest"] for f in (browser_flick_of(l) for l in launches)
             if f is not None and "flick_draw_longest" in f.metrics]
    rows.append(("4", "200k flick: the longest draw", fmt_high(draws), "under %g ms" % FLICK_DRAW_TARGET_MS,
                 "-" if not draws else "met" if max(draws) < FLICK_DRAW_TARGET_MS else "MISSED: section 6 item 4"))
    forks = [v for v in (browser_fork_ms(l) for l in launches) if v is not None]
    rows.append(("5", "Fork at 200k on main (router_fork)", fmt_high(forks), "under %g ms (reported)" % FORK_TARGET_MS,
                 "-" if not forks else "met" if max(forks) < FORK_TARGET_MS else "over: section 6 item 5, a phase C item"))
    cold = [browser_step(t, EDIT_SHOW_COLD) for _, t in trials]
    cold = [s for s in cold if s is not None]
    rows.append(("-", "Cold-tags Show: edit to grouped draw; to the whole list grouped",
                 "%s; %s" % (fmt_high([s["to_grouped"] for s in cold if "to_grouped" in s]),
                             fmt_high([s["to_whole"] for s in cold if "to_whole" in s])), "reported", "-"))
    calls = []
    for launch in launches:
        record = browser_record(launch, EDIT_SHOW_200K)
        value = to_int((record or {}).get("show_us"))
        if value is not None:
            calls.append(value / 1e3)
    rows.append(("-", "200k Show call on main: the router's undo point, clear, add and origin, the host's callbacks in it",
                 fmt_high(calls), "reported", "-"))
    hashes = []
    for launch in launches:
        value = to_int((browser_record(launch, EDIT_SHOW_200K) or {}).get("hash_us"))
        if value:
            hashes.append(value / 1e3)
    rows.append(("-", "200k: the router's order hash of the list alone (hash_us, W18b), a part of that call",
                 fmt_high(hashes), "reported", "-"))
    return rows


def browser_lines(launches):
    """The --browser launches (W18): section 6's targets over them, then each launch's checks and records."""
    browsed = [l for l in launches if browser_trial_of(l) is not None]
    if not browsed:
        return []
    lines = ["## Browser replace and the 200k Browser", "",
             "The play router's Show into the Browser, which roles-browser.txt's one role:browser panel shows, with Browsing "
             "pinned on and no playback (W18, \"Browser replace and the 200k Browser\" in docs/OPEN_PATH_PROBE.md). Five Shows a "
             "launch, each timed as X1's full replace (\"Edits on a large list\", under browser): the 50k fixture with its tags "
             "unread in the process (cold), the 10k over it, as many of the 50k fixture's tracks as the Browser holds (the "
             "count kept), the 50k over that 10k, and the 50k fixture's tracks four times over, the scratch 200k Browser, "
             "whose duplicates the checks state. Then the flick on the 200k Browser (\"Flick\", under browser-200k) and the "
             "fork at 200k through the router's lock, the start a recorder (K2).", "",
             "p7-design section 6's targets over the label's %d launches, median / highest in ms. Items 2 and 5 and the last "
             "two rows are reported and not gated; a miss of 1, 3 or 4 fails the launch's verdict, and item 3's is W18b." % len(browsed), "",
             "| Item | What | Measured | Target | Result |", "|---|---|---|---|---|"]
    for row in browser_target_rows(browsed):
        lines.append("| %s |" % " | ".join(row))
    lines.append("")
    for launch in browsed:
        checks = browser_checks(launch)
        failed = [what for what, passed, _ in checks if not passed] + guard_failures(launch)
        lines.extend(["### %s" % launch.describe(), "", "The browser verdict: %s." % ("FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.extend(["", "| %s |" % " | ".join(BROWSER_SHOW_COLUMNS), "|%s" % ("---|" * len(BROWSER_SHOW_COLUMNS))])
        for record in launch.browser_shows:
            lines.append("| %s |" % " | ".join(record.get(column, "-") for column in BROWSER_SHOW_COLUMNS))
        lines.append("")
        trial = browser_trial_of(launch)
        parts = []
        for number in BROWSER_SHOWS:
            step = browser_step(trial, number)
            if step is not None and "main_longest" in step:
                parts.append("%s %.1f ms (%d blocks, %.1f in all)" % (EDIT_STEPS[number], step["main_longest"],
                                                                       step["main_blocks"], step["main_sum"]))
        if parts:
            lines.extend(["The panel's work on main, the longest block: %s." % "; ".join(parts), ""])
        bands = []
        for number in BROWSER_SHOWS:
            step = browser_step(trial, number)
            if step is not None and "band_checks" in step:
                bands.append("%s %d (%d hashed, %.1f ms)" % (EDIT_STEPS[number], step["band_checks"], step["band_hashes"],
                                                             step["band_ms"]))
        if bands:
            lines.extend(["The band's reads on main (W18b): %s." % "; ".join(bands), ""])
        split = (browser_step(trial, EDIT_SHOW_200K) or {}).get("flush_parts")
        if split is not None:
            lines.extend(["The 200k Show's flush on main (cb_flush): %.1f ms; its delta %.1f, draws outside it %.1f, band "
                          "reads outside it %.1f, the rest %.1f." % (split["flush"], split["delta"], split["draws"],
                                                                     split["band"], split["rest"]), ""])
        band = launch.browser_band
        if band is not None:
            lines.extend(["The undo and redo after the same-count Show (browser_band): %s." % " ".join(
                "%s=%s" % (k, v) for k, v in band.items() if k != "index"), ""])
        fork = browser_fork_ms(launch)
        if fork is not None:
            lines.extend(["The fork at 200k on main: %.1f ms." % fork, ""])
    return lines


def browser_flags(launches):
    """A --browser launch whose verdict fails."""
    flags = []
    for launch in launches:
        if browser_trial_of(launch) is None:
            continue
        failed = [what for what, passed, _ in browser_checks(launch) if not passed]
        if failed:
            flags.append("%s: the browser verdict fails: %s" % (launch.describe(), "; ".join(failed)))
    return flags


# The welcome sheet driven in the sandbox (Z6, measure_open_path.sh --welcome, "Welcome trial" in docs/OPEN_PATH_PROBE.md;
# p8-design section 6 with L1-L5 and L8; p9-design P9-2, the look only). Three launches on one copy: launch 0 primes it with
# the sheet pinned answered (L3), launch 1 has the welcome trial with welcome_seen unpinned on a copy prepare-run
# --unanswered made, launch 2 reads the answer back. The verdict holds launch 1 to its plan's expect: one sheet, what its
# controls preselected, its end and how it came, the writes the coordinator names (welcome_end writes=) and the writes the
# hooks saw from the sheet's show to its end (welcome_writes, L5) each equal to expect.writes, the real store after it, and
# the census judged exactly, with no migration allowance (L3): the deltas those writes make and nothing else beside the *
# allowances. In every run Browsing's switch stays as the store held it and no jl: census delta comes (P9-2). Then what the
# run adds: Done by Return's # welcome_return (D292), the live preview (D310: after the choice and before the answer every
# shown panel previews it with nothing written; a run that changes nothing previews nothing), what the answer leaves (Done
# keeps the preview with nothing applied or drawn again, Skip reverts it, the quit reverts it before the sheet closes; the
# style applied with no detection job where nothing previewed), Browsing off with none of the router's marks, the sheet
# again after a quit; launch 2 with no sheet and its census untouched; and nothing played.
# A key the sheet writes: the census codes a write of it must make, and those it may make beside them. Never a jl.browsing
# key: the sheet has none (P9-2).
WELCOME_KEY_CODES = {
    "welcome_seen": (("spl:welcome_seen",), ()),
    "display_style": (("spl:display_style",), ()),
    "display_size": (("spl:display_size",), ()),
    "grid_tile_size": (("spl:grid_tile_size",), ()),
}
# How # welcome_keys names each key, beside trial_begin's field for what the store held at the start.
WELCOME_KEYS_FIELDS = (("welcome_seen", "welcome_seen", "real_seen"), ("jl.browsing.enabled", "jl_browsing_mode", "real_mode"),
                       ("display_style", "display_style", "real_style"), ("display_size", "display_size", "real_size"),
                       ("grid_tile_size", "grid_tile_size", "real_tile"))
# Events that mean a detection job or an open of the list (the styles verdict's): none may come between the style run's
# answer and the panel drawing it.
WELCOME_DETECTION_EVENTS = ("job_compile_b", "rebuild_b")
# The settings classes (SimPlaylistSettings.h, settings_applied's a) a written key's change brings to a panel that applies
# it: the style and the tile size are kLayout (2); the row size is kAppearance (1, displaySize) and kLayout (its row
# height). So a style run whose classes lack 1 never applied the size it wrote (D306).
WELCOME_WRITE_CLASSES = {"display_style": 2, "grid_tile_size": 2, "display_size": 3}
# # welcome_return's fields after index, in the probe's order (D292; key_window and unparked, D303).
WELCOME_RETURN_FIELDS = ("key_window", "unparked", "event", "default_before", "default_after", "key_before", "key_after",
                         "enabled", "pressed", "ended")
WELCOME_RETURN_CHECK = "Return reached Done: the sheet ended (D292)"
# The live preview (D310): style_preview's c (Core/StylePreview.h's StylePreviewKind) for the welcome sheet's look, the
# revert, and Done's keep.
STYLE_PREVIEW_LOOK, STYLE_PREVIEW_REVERT, STYLE_PREVIEW_COMMIT = 4, 2, 3
WELCOME_PREVIEW_CHECK = "The panels previewed the choice before the answer, with nothing written (D310)"
WELCOME_NO_PREVIEW_CHECK = "Nothing changed, nothing previewed (D310)"
WELCOME_KEPT_CHECK = ("The panels kept the preview after Done's writes: nothing applied or drawn again, no revert, no "
                      "detection job (D310)")
WELCOME_REVERTED_CHECK = ("The panels drew what the sheet preselected again: the preview reverted, nothing applied as "
                          "settings, no detection job (D310)")
WELCOME_QUIT_REVERT_CHECK = "The quit reverted the preview before the sheet closed (D310)"
# # welcome_preview's and # welcome_applied's look fields, in the probe's order.
WELCOME_LOOK_FIELDS = ("settle", "style", "want_style", "size", "want_size", "panels", "previewing", "matching")


def welcome_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "welcome"), None)


def welcome_spec(launch):
    """The plan's spec of the launch's welcome trial, or an empty one."""
    trial = welcome_trial_of(launch)
    return plan_trial(launch, trial) if trial is not None else {}


def welcome_plan_has_trial(launch):
    trials = launch.plan.get("trials") if isinstance(launch.plan, dict) else None
    return any(isinstance(t, dict) and t.get("kind") == "welcome" for t in trials or [])


def welcome_notes(launch, tag):
    """A welcome line's fields, each time it came, in time order: the coordinator's lines come at the next flush, so their
    place in the file says nothing (Z5 review)."""
    return [fields for _, fields in sorted(((t or 0, f) for name, t, f in launch.welcome_lines if name == tag),
                                           key=lambda pair: pair[0])]


def welcome_times(launch, tag):
    return sorted(t or 0 for name, t, _ in launch.welcome_lines if name == tag)


def welcome_list(text):
    """welcome_end's writes= and welcome_writes' keys= as a list: "-" is none."""
    return [] if text in (None, "", "-") else text.split(",")


def welcome_real_pre(begin, style=None):
    """What the controls preselect from trial_begin's real values, as welcomePreselection does: a style outside 0-2 as List,
    the size of the key that style shows (a tile size clamped to 0-2, a row size outside 0-2 as Normal). A missing key ("-")
    is its default. style: the style the size goes by, when the plan's isn't the real one."""
    def value(key, default):
        number = to_int(begin.get(key))
        return default if number is None else number
    real_style = value("real_style", 0)
    real_style = real_style if real_style in (0, 1, 2) else 0
    shown_style = real_style if style is None else style
    tile = min(max(value("real_tile", 1), 0), 2)
    row = value("real_size", 1)
    return {"pre_style": real_style, "pre_size": tile if shown_style == 2 else (row if row in (0, 1, 2) else 1)}


def welcome_expected_pre(expect, begin):
    """expect's pre_style and pre_size as numbers, "real" read from trial_begin."""
    wanted = {}
    style = expect.get("pre_style")
    real = welcome_real_pre(begin, None if style == "real" else to_int(style))
    for key in ("pre_style", "pre_size"):
        given = expect.get(key)
        wanted[key] = real[key] if given == "real" else to_int(given)
    return wanted


def welcome_census_codes(writes):
    """The census codes expect.writes must make, and those they may make beside them."""
    required, permitted = [], []
    for key in writes:
        must, may = WELCOME_KEY_CODES.get(key, (("spl:" + key,), ()))
        required.extend(must)
        permitted.extend(may)
    return required, permitted


def welcome_census(launch, required, permitted=()):
    """A launch's census judged exactly (L3): no migration allowance, only the host's and SimPlaylist's * lines and those
    of the plan's trial kinds. (passed, what it rests on, the deltas by code with their counts). required must each be
    there; permitted may be."""
    before = read_census(os.path.join(launch.folder, CENSUS_BEFORE))
    after = read_census(os.path.join(launch.folder, CENSUS_AFTER))
    kinds = census_kinds(launch.plan, before) - {"migrating"}
    out_deltas, unread, _ = census_out_of_process(before, after, census_named(launch.plan))
    in_deltas, in_unread, _ = census_in_process(launch, before, kinds)
    entries, problems = read_host_deltas(DEFAULT_HOST_DELTAS)
    spl_entries, spl_problems = read_spl_allow(DEFAULT_SPL_ALLOW)
    unread += in_unread + ["the host deltas file's " + p for p in problems] + ["the SimPlaylist allowances file's " + p
                                                                             for p in spl_problems]
    if before is not None and before["spl"].get("spl:schema", {}).get("vh") == "none":
        unread.append("the census before has no schema key, so the first-launch migrations come in this launch (L3)")
    counts = Counter(code for code, _ in out_deltas + in_deltas)
    allowed = [kind_delta for kind_delta in entries + spl_entries if kind_delta[0] == "*" or kind_delta[0] in kinds]
    unexpected = []
    for code in counts:
        if code in required or code in permitted or any(code == delta for _, delta in allowed):
            continue
        unexpected.append(code)
    missing = [code for code in required if code not in counts]
    deltas = ", ".join("%s%s" % (code, "" if counts[code] == 1 else " x%d" % counts[code]) for code in counts) or "none"
    parts = ["deltas: " + deltas]
    if unexpected:
        parts.append("not expected: " + ", ".join(unexpected))
    if missing:
        parts.append("missing: " + ", ".join(missing))
    if unread:
        parts.append("not read: " + "; ".join(unread))
    return not unexpected and not missing and not unread, "; ".join(parts), counts


def welcome_keys_problems(launch, writes, begin, choice):
    """What # welcome_keys holds against what the answer wrote: welcome_seen 1 if written; each other written key the value
    the trial chose; every key not written what the real store held at the start."""
    keys = (welcome_notes(launch, "welcome_keys") or [None])[0]
    if keys is None:
        return ["no welcome_keys line"]
    chosen_size_key = "grid_tile_size" if to_int((choice or {}).get("style")) == 2 else "display_size"
    chosen = {"welcome_seen": "1", "display_style": (choice or {}).get("style", "-"),
              chosen_size_key: (choice or {}).get("size", "-")}
    problems = []
    for key, field, real in WELCOME_KEYS_FIELDS:
        want = chosen.get(key, "-") if key in writes else begin.get(real, "-")
        if keys.get(field, "-") != want:
            problems.append("%s=%s, not %s" % (field, keys.get(field, "-"), want))
    return problems


def welcome_return_check(launch):
    """Done by Return (D292): the probe sends Return through the sheet's window and, when that didn't end the sheet and
    Done was what Return presses before it (its key equivalent Return, the window's default button) and enabled, clicks Done
    itself as a key. Before that, on a window that isn't key (the sandbox's host runs in the background), it takes the step
    AppKit takes for the default button when the window becomes key, which gives back the Return AppKit parks while the
    window isn't (D303): a user's sheet is key. It passes when its one # welcome_return says the sheet ended. What it rests
    on is the note as written, whether that step gave Done's Return back, and which way it ended, or why the probe didn't
    press: from that the orchestrator's sandbox run decides whether Return fails for users too (Done with no Return once
    its window is key would be a product fix)."""
    notes = welcome_notes(launch, "welcome_return")
    if len(notes) != 1:
        return WELCOME_RETURN_CHECK, False, "%d welcome_return lines" % len(notes)
    note = notes[0]
    words = " ".join("%s=%s" % (field, note.get(field, "-")) for field in WELCOME_RETURN_FIELDS)
    ended = note.get("ended") == "1"
    if note.get("event") == "1":
        how = "the key event ended it"
    elif note.get("pressed") == "1":
        how = "the key event didn't end it; the probe clicked Done" + ("" if ended else ", and that didn't end it either")
    elif note.get("key_before") != "return" or note.get("default_before") != "done":
        how = ("the key event didn't end it, and before it Done wasn't what Return presses (key equivalent %s, default "
               "button %s%s), so the probe didn't click it"
               % (note.get("key_before", "-"), note.get("default_before", "-"),
                  "; the window not key, and AppKit's key step gave nothing back" if note.get("key_window") == "0" else ""))
    elif note.get("enabled") != "1":
        how = "the key event didn't end it, and Done was disabled, so the probe didn't click it"
    else:
        how = "the key event didn't end it, and the probe didn't click Done"
    if note.get("unparked") == "1":
        how = "the window wasn't key, and AppKit's key step gave back Done's Return, parked while it isn't (D303); " + how
    return WELCOME_RETURN_CHECK, ended, "%s: %s" % (words, how)


def welcome_change_classes(choice):
    """The settings classes the choice's change brings to a panel that shows it (D310), from # welcome_choice: the style
    kLayout (2); the size of the chosen style's size pop-up, a row size kAppearance and kLayout (3), a tile size kLayout."""
    if not choice:
        return 0
    style, size = to_int(choice.get("style")), to_int(choice.get("size"))
    pre_style, pre_row, pre_tile = (to_int(choice.get(key)) for key in ("pre_style", "pre_row", "pre_tile"))
    want = 0
    if style != pre_style:
        want |= 2
    if size != (pre_tile if style == 2 else pre_row):
        want |= 2 if style == 2 else 3
    return want


def welcome_look_words(note):
    return " ".join("%s=%s" % (field, note.get(field, "-")) for field in WELCOME_LOOK_FIELDS)


def welcome_look_ok(note, panels_wanted=None, previewing="all"):
    """A # welcome_preview or # welcome_applied line that settled with every shown panel drawing what it wanted: at least
    one panel (panels_wanted where the plan says), and previewing all of them or none."""
    panels = to_int(note.get("panels")) or 0
    wanted = panels if previewing == "all" else 0
    return (note.get("settle") == "ok" and note.get("style") == note.get("want_style") and
            note.get("size") == note.get("want_size") and panels >= max(1, panels_wanted or 0) and
            to_int(note.get("matching")) == panels and to_int(note.get("previewing")) == wanted)


def welcome_window(launch, start, end):
    """The launch's events from start to end, both t_ns; none when either is missing."""
    if start is None or end is None:
        return []
    return [e for e in launch.events if start <= e.t <= end]


def welcome_preview_check(launch, expect):
    """The live preview (D310), as the plan's expect.preview says: 1, one # welcome_preview that settled with every shown
    panel previewing and drawing the choice, no write since the sheet showed, and from the sheet's image (noted right
    before the controls were set) to it, the look's style_preview steps holding the classes the change brings, no settings
    applied and no detection job; 0, no # welcome_preview and no style_preview step from the show to the end. None when the
    plan says neither."""
    wanted = to_int(expect.get("preview"))
    if wanted is None:
        return None
    previews = welcome_notes(launch, "welcome_preview")
    if wanted == 0:
        shown_t = (welcome_times(launch, "welcome_shown") or [None])[0]
        end_t = (welcome_times(launch, "welcome_end") or [None])[0]
        steps = [e for e in launch.events if e.name == "style_preview" and shown_t is not None and e.t >= shown_t and
                 (end_t is None or e.t <= end_t)]
        return (WELCOME_NO_PREVIEW_CHECK, not previews and not steps,
                "%d welcome_preview lines; %d style_preview from the show to the end" % (len(previews), len(steps)))
    if len(previews) != 1:
        return WELCOME_PREVIEW_CHECK, False, "%d welcome_preview lines" % len(previews)
    note = previews[0]
    choice = (welcome_notes(launch, "welcome_choice") or [None])[0]
    want = welcome_change_classes(choice)
    window = welcome_window(launch, (welcome_times(launch, "welcome_png") or [None])[0],
                            welcome_times(launch, "welcome_preview")[0])
    looks = [e.a for e in window if e.name == "style_preview" and e.c == STYLE_PREVIEW_LOOK and e.a != 0]
    classes = 0
    for mark in looks:
        classes |= mark
    applied = [e.a for e in window if e.name == "settings_applied" and e.a != 0]
    jobs = Counter(e.name for e in window if e.name in WELCOME_DETECTION_EVENTS)
    good = (welcome_look_ok(note, to_int(expect.get("panels"))) and note.get("writes") == "-" and want != 0 and
            (classes & want) == want and not applied and not jobs)
    return (WELCOME_PREVIEW_CHECK, good,
            "%s writes=%s; from the choice: %d look steps, classes %s, the change wants %d; %d settings_applied with "
            "classes; %s" % (welcome_look_words(note), note.get("writes", "-"), len(looks),
                             ",".join(str(mark) for mark in looks) or "-", want, len(applied),
                             ", ".join("%d %s" % (jobs[name], name) for name in WELCOME_DETECTION_EVENTS)))


def welcome_answer_t(launch):
    """When the answer came: # welcome_answer, noted right before it, else # welcome_choice for a launch from before D310,
    which noted the choice right before the answer."""
    return (welcome_times(launch, "welcome_answer") or welcome_times(launch, "welcome_choice") or [None])[0]


def welcome_after_preview_check(launch, spec, expect):
    """What the answer left where the panels previewed (D310), from the answer to # welcome_applied: Done, every shown
    panel drawing the choice with no session left, no settings applied and no preview step with classes (nothing drawn
    again, no revert), and the keep's step; Skip, every shown panel drawing what the sheet preselected with no session
    left, a revert step holding the classes the change brought, and no settings applied. No detection job either way."""
    done = spec.get("action") == "done"
    what = WELCOME_KEPT_CHECK if done else WELCOME_REVERTED_CHECK
    applied = (welcome_notes(launch, "welcome_applied") or [None])[0]
    if applied is None:
        return what, False, "no welcome_applied line"
    window = welcome_window(launch, welcome_answer_t(launch), (welcome_times(launch, "welcome_applied") or [None])[0])
    jobs = Counter(e.name for e in window if e.name in WELCOME_DETECTION_EVENTS)
    settings = [e.a for e in window if e.name == "settings_applied" and e.a != 0]
    steps = [(e.c, e.a) for e in window if e.name == "style_preview"]
    keeps = [a for c, a in steps if c == STYLE_PREVIEW_COMMIT]
    reverts = [a for c, a in steps if c == STYLE_PREVIEW_REVERT and a != 0]
    drawn = [a for _, a in steps if a != 0]
    want = welcome_change_classes((welcome_notes(launch, "welcome_choice") or [None])[0])
    look = welcome_look_ok(applied, to_int(expect.get("panels")), previewing="none")
    if done:
        good = look and keeps and not drawn and not settings and not jobs
    else:
        reverted = 0
        for mark in reverts:
            reverted |= mark
        good = look and reverts and (reverted & want) == want and not settings and not jobs
    return (what, bool(good),
            "%s; from the answer: %d keep steps, %d revert steps with classes %s (the change brought %d), %d other steps "
            "with classes, %d settings_applied with classes; %s" % (
                welcome_look_words(applied), len(keeps), len(reverts), ",".join(str(mark) for mark in reverts) or "-",
                want, len(drawn) - len(reverts), len(settings),
                ", ".join("%d %s" % (jobs[name], name) for name in WELCOME_DETECTION_EVENTS)))


def welcome_quit_revert_check(launch):
    """A quit with the preview up (D310): from # welcome_preview to the quit's # welcome_end, a revert step with classes."""
    window = welcome_window(launch, (welcome_times(launch, "welcome_preview") or [None])[0],
                            (welcome_times(launch, "welcome_end") or [None])[0])
    reverts = [e.a for e in window if e.name == "style_preview" and e.c == STYLE_PREVIEW_REVERT and e.a != 0]
    return (WELCOME_QUIT_REVERT_CHECK, bool(reverts),
            "%d revert steps with classes %s between the preview and the end" % (
                len(reverts), ",".join(str(mark) for mark in reverts) or "-"))


def welcome_checks(l0, l1, l2):
    """The three launches of a welcome run: (what, passed, what it rests on)."""
    checks = []
    spec = welcome_spec(l1)
    expect = spec.get("expect") if isinstance(spec.get("expect"), dict) else {}
    writes = [w for w in expect.get("writes", []) if isinstance(w, str)] if isinstance(expect.get("writes"), list) else []
    closed = expect.get("outcome") == "closed"
    trial = welcome_trial_of(l1)
    begin = trial.fields if trial is not None else {}

    reasons0 = [f.get("reason", "-") for f in welcome_notes(l0, "welcome_check")]
    pin0 = (l0.pin_note or {}).get("welcome_seen", "-")
    checks.append(("Launch 0 primed the copy with the sheet pinned answered: no sheet (L3)",
                   pin0 == "1" and reasons0 and set(reasons0) == {"answered"} and not welcome_notes(l0, "welcome_shown"),
                   "pinned welcome_seen=%s; checks %s; %d sheets" % (pin0, ",".join(reasons0) or "none",
                                                                     len(welcome_notes(l0, "welcome_shown")))))
    pin1 = (l1.pin_note or {}).get("welcome_seen", "-")
    checks.append(("Launch 1 read the real store for welcome_seen, on a copy with none (L4)",
                   pin1 == "real" and begin.get("real_seen") == "-",
                   "pinned welcome_seen=%s; the store held %s at the trial's start%s" % (
                       pin1, begin.get("real_seen", "no trial_begin"),
                       "; the probe's welcome_fault " + ",".join(f.get("_text", "") for f in welcome_notes(l1, "welcome_fault"))
                       if welcome_notes(l1, "welcome_fault") else "")))
    status = trial.end_fields.get("status") if trial is not None else None
    checks.append(("The welcome trial ran to its end", status == "ok",
                   "no welcome trial in launch 1" if trial is None else "ended %s" % (status or "unfinished")))
    shown = welcome_notes(l1, "welcome_shown")
    first = shown[0] if shown else {}
    panels_wanted = to_int(expect.get("panels"))
    panels_ok = panels_wanted is None or (to_int(first.get("panels")) or 0) >= panels_wanted
    reasons1 = [f.get("reason", "-") for f in welcome_notes(l1, "welcome_check")]
    checks.append(("Exactly one sheet, kind auto%s" % (" on a window with %d panels" % panels_wanted if panels_wanted else ""),
                   len(shown) == 1 and first.get("kind") == "auto" and panels_ok,
                   "%d sheets%s; checks %s" % (len(shown), "; kind=%s panels=%s chosen=%s host=%s" % (
                       first.get("kind", "-"), first.get("panels", "-"), first.get("chosen", "-"), first.get("host", "-"))
                       if shown else "", ",".join(reasons1) or "none")))
    wanted = welcome_expected_pre(expect, begin)
    got = {key: to_int(first.get(key)) for key in wanted}
    checks.append(("The controls preselected what the plan expects", bool(shown) and got == wanted,
                   "shown %s, expected %s" % (" ".join("%s=%s" % (k, first.get(k, "-")) for k in wanted),
                                              " ".join("%s=%s" % (k, v) for k, v in wanted.items()))))
    ends = welcome_notes(l1, "welcome_end")
    end = ends[0] if ends else {}
    readback = "-" if closed else "ok"
    checks.append(("It ended %s via %s" % (expect.get("outcome", "-"), expect.get("via", "-")),
                   len(ends) == 1 and end.get("outcome") == expect.get("outcome") and end.get("via") == expect.get("via") and
                   end.get("readback") == readback,
                   "%d ends%s" % (len(ends), "; outcome=%s via=%s readback=%s" % (end.get("outcome", "-"), end.get("via", "-"),
                                                                              end.get("readback", "-")) if ends else "")))
    if spec.get("action") == "done" and spec.get("via") == "key":
        checks.append(welcome_return_check(l1))
    preview = welcome_preview_check(l1, expect)
    if preview is not None:
        checks.append(preview)
    named = welcome_list(end.get("writes"))
    checks.append(("Its writes, as the coordinator names them, are %s" % (", ".join(writes) or "none"),
                   bool(ends) and named == writes, "writes=%s" % (end.get("writes", "-") if ends else "no welcome_end")))
    seen_lines = welcome_notes(l1, "welcome_writes")
    seen = welcome_list(seen_lines[0].get("keys")) if seen_lines else None
    checks.append(("The writes the hooks saw from the show to the end are the same (L5)", seen == writes,
                   "keys=%s" % (seen_lines[0].get("keys", "-") if seen_lines else "no welcome_writes line")))
    choice = (welcome_notes(l1, "welcome_choice") or [None])[0]
    if closed:
        keys_lines = welcome_notes(l1, "welcome_keys")
        checks.append(("No answer to read back: the sheet stayed up for the quit", not keys_lines,
                       "%d welcome_keys lines" % len(keys_lines)))
    else:
        problems = welcome_keys_problems(l1, writes, begin, choice)
        checks.append(("The real store after the answer holds what it wrote and nothing else changed", not problems,
                       "; ".join(problems) if problems else "as chosen: style=%s size=%s" % (
                           (choice or {}).get("style", "-"), (choice or {}).get("size", "-"))))
    required, permitted = welcome_census_codes(writes)
    passed, evidence, counts = welcome_census(l1, required, permitted)
    checks.append(("Launch 1's census: exactly those writes' deltas, with no migration allowance (L3)", passed, evidence))

    # P9-2: the sheet has no Browsing choice. Its switch reads after the answer as the store held it at the trial's start
    # (a quit's sheet stays up, so there the census alone says), and no jl: census delta in launch 1 or 2.
    keys = (welcome_notes(l1, "welcome_keys") or [None])[0]
    start_mode = begin.get("real_mode", "-")
    before2 = read_census(os.path.join(l2.folder, CENSUS_BEFORE))
    after2 = read_census(os.path.join(l2.folder, CENSUS_AFTER))
    deltas2, unread2, _ = census_out_of_process(before2, after2, census_named(l2.plan))
    jl_codes = sorted({code for code in list(counts) + [code for code, _ in deltas2] if code.startswith(("jl:", "jl_"))})
    kept = (keys is None and closed) or (keys is not None and keys.get("jl_browsing_mode", "-") == start_mode)
    checks.append(("Browsing's switch as the store held it, and no jl: census delta (P9-2)",
                   trial is not None and kept and not jl_codes and not unread2,
                   "jl.browsing.enabled %s at the start, %s after the answer; jl deltas: %s%s" % (
                       start_mode, keys.get("jl_browsing_mode", "-") if keys is not None else "no answer (the sheet stayed up)",
                       ", ".join(jl_codes) or "none", "; launch 2 not read: " + "; ".join(unread2) if unread2 else "")))
    if expect.get("real_mode") is not None:
        checks.append(("The store held jl.browsing.enabled=%s at the trial's start (the run's seed)" % expect.get("real_mode"),
                       start_mode == str(expect.get("real_mode")), "real_mode=%s" % start_mode))

    if to_int(expect.get("router_marks")) == 0:
        marks = Counter(e.name for e in l1.events if e.name in ROUTER_WRITE_MARKS)
        mode = census_mode(l1)
        router_on = (keys or {}).get("router_on", "-")
        off = mode == "0" or (mode == "real" and router_on == "0")
        checks.append(("Browsing off (pinned to 0, or unpinned and read as off), and none of the router's lock or property "
                       "marks (K11, L2)", off and not marks,
                       "pinned jl.browsing.enabled=%s; router_on=%s; %d router_lock, %d router_prop" % (
                           mode if mode is not None else "-", router_on, marks["router_lock"], marks["router_prop"])))
    if to_int(spec.get("applied")) == 1 and (to_int(expect.get("preview")) == 1 or welcome_notes(l1, "welcome_preview")):
        # The panels previewed the choice, or the plan says they must have (D310): what the answer left, kept or reverted.
        checks.append(welcome_after_preview_check(l1, spec, expect))
    elif to_int(spec.get("applied")) == 1:
        # From the answer (# welcome_answer, noted right before it; # welcome_choice before D310) to welcome_applied. Not
        # from welcome_end: the coordinator posts SettingsChanged inside its writes, so each panel applies them and marks
        # settings_applied before the coordinator notes welcome_end after them (D306). One mark must hold every class the
        # writes bring: a panel that applied the style and the size.
        applied = (welcome_notes(l1, "welcome_applied") or [None])[0]
        answer_t = welcome_answer_t(l1)
        applied_t = (welcome_times(l1, "welcome_applied") or [None])[0]
        window = [e for e in l1.events if answer_t is not None and applied_t is not None and answer_t <= e.t <= applied_t]
        jobs = Counter(e.name for e in window if e.name in WELCOME_DETECTION_EVENTS)
        marks = [e.a for e in window if e.name == "settings_applied" and e.a != 0]
        want = 0
        for key in writes:
            want |= WELCOME_WRITE_CLASSES.get(key, 0)
        good = (applied is not None and applied.get("settle") == "ok" and applied.get("style") == applied.get("want_style")
                and not jobs and any((mark & want) == want for mark in marks))
        checks.append(("The panel drew the chosen style, its settings applied, with no detection job or open", good,
                       "no welcome_applied line" if applied is None else
                       "settle=%s style=%s want_style=%s; from the answer: %d settings_applied, classes %s, the writes "
                       "want %d; %s" % (
                           applied.get("settle", "-"), applied.get("style", "-"), applied.get("want_style", "-"), len(marks),
                           ",".join(str(mark) for mark in marks) or "-", want,
                           ", ".join("%d %s" % (jobs[name], name) for name in WELCOME_DETECTION_EVENTS))))

    if closed and to_int(expect.get("preview")) == 1:
        checks.append(welcome_quit_revert_check(l1))

    shown2 = welcome_notes(l2, "welcome_shown")
    reasons2 = [f.get("reason", "-") for f in welcome_notes(l2, "welcome_check")]
    pin2 = (l2.pin_note or {}).get("welcome_seen", "-")
    if to_int(expect.get("sheet_again")) == 1:
        ends2 = welcome_notes(l2, "welcome_end")
        end2 = ends2[0] if ends2 else {}
        checks.append(("Launch 2 showed the sheet again, and its quit closed it with nothing written",
                       pin2 == "real" and len(shown2) == 1 and len(ends2) == 1 and end2.get("outcome") == "closed" and
                       end2.get("via") == "quit" and end2.get("writes") == "-",
                       "pinned welcome_seen=%s; %d sheets, %d ends%s" % (pin2, len(shown2), len(ends2), "; outcome=%s via=%s writes=%s" % (
                           end2.get("outcome", "-"), end2.get("via", "-"), end2.get("writes", "-")) if ends2 else "")))
    else:
        checks.append(("Launch 2 read the answer from the store: no sheet",
                       pin2 == "real" and reasons2 and set(reasons2) == {"answered"} and not shown2,
                       "pinned welcome_seen=%s; checks %s; %d sheets" % (pin2, ",".join(reasons2) or "none", len(shown2))))
    census2 = census_verdict_of(l2, read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW))
    checks.append(("Launch 2's census: profile untouched", census2["word"] == "untouched", census2["text"]))
    played = [l for l in (l0, l1, l2) if l.guard_stops or l.recorded]
    trial_stops = [t.end_fields.get("guard_stops") for l in (l1, l2) for t in l.trials if t.fields.get("kind") == "welcome"]
    checks.append(("Nothing played: no guard stop, no Play recorded (K2)", not played and all(s == "0" for s in trial_stops),
                   "%d guard stops, %d recorded" % (sum(l.guard_stops for l in (l0, l1, l2)),
                                                   sum(len(l.recorded) for l in (l0, l1, l2)))))
    return checks


def welcome_failures(l0, l1, l2):
    return [what for what, passed, _ in welcome_checks(l0, l1, l2) if not passed]


def welcome_verdict(first_folder, second_folder, third_folder):
    """A welcome run's three launches, 0, 1 and 2: pass, or fail and which checks."""
    l0, l1, l2 = (verdict_launch(folder) for folder in (first_folder, second_folder, third_folder))
    if welcome_trial_of(l1) is None and not welcome_plan_has_trial(l1):
        return "fail: no welcome trial in launch 1"
    failed = welcome_failures(l0, l1, l2)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def welcome_sets(launches):
    """The label's welcome runs as (launch 0, 1, 2), each the newest finished attempt (load_launches keeps those)."""
    by_rep = {l.rep: l for l in launches if l.row == "welcome"}
    return [(by_rep[0], by_rep[1], by_rep[2])] if all(rep in by_rep for rep in (0, 1, 2)) else []


def welcome_lines(launches):
    """The welcome run's checks, or nothing for a label with none."""
    sets = welcome_sets(launches)
    if not sets:
        return []
    l0, l1, l2 = sets[0]
    spec = welcome_spec(l1)
    checks = welcome_checks(l0, l1, l2)
    failed = [what for what, passed, _ in checks if not passed]
    lines = ["## Welcome sheet", "",
             "The welcome trial (Z6, \"Welcome trial\" in docs/OPEN_PATH_PROBE.md): launch 0 primes the copy with the sheet "
             "pinned answered, launch 1 answers the sheet on a copy with welcome_seen taken out, launch 2 reads the answer "
             "back. Run %s: %s." % (spec.get("run", "-"), "FAIL" if failed else "pass"), "",
             "| Check | Result | What it rests on |", "|---|---|---|"]
    for what, passed, evidence in checks:
        lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
    lines.append("")
    return lines


def welcome_flags(launches):
    """A failing welcome run's checks, and in every other launch (a plan with no welcome trial) a sheet, or a check that
    didn't find the sheet answered: with the default pin, every launch with a panel notes one welcome_check, answered."""
    flags = []
    for l0, l1, l2 in welcome_sets(launches):
        flags.extend("the welcome run: %s" % what for what in welcome_failures(l0, l1, l2))
    for launch in launches:
        if welcome_plan_has_trial(launch):
            continue
        shown = welcome_notes(launch, "welcome_shown")
        if shown:
            flags.append("%s: the welcome sheet showed %d times in a launch with no welcome trial" % (launch.describe(),
                                                                                                     len(shown)))
        others = [f.get("reason", "-") for f in welcome_notes(launch, "welcome_check") if f.get("reason") != "answered"]
        if others:
            flags.append("%s: a welcome check found the sheet not answered: %s" % (launch.describe(), ", ".join(others)))
    return flags


# Browsing hidden (P9-1, D250, N11, N16; measure_open_path.sh --browsing-hidden, "Browsing hidden" in
# docs/OPEN_PATH_PROBE.md): one launch on a copy prepare-run seeded with Browsing's switch (jl.browsing.enabled) or its old
# key (jl.browsing.mode), with browsing-hidden.txt's plain panel beside two role panels and the switch unpinned. The
# browsing_hidden trial's line against the plan's seed: read 0, Browsing off, both bands browsing_off with no button, no
# Show in Browser item, Option+Return played (recorded, K2), nothing made, locked or marked, the census untouched, nothing
# played. offered-new (the plan's browsing_offered, the switch at 1) is the negative control: it must fail. Since U2-2 the
# build offers Browsing (trial_begin build_offered=1): both bands then show [Turn On…], and new is a negative control too.
BROWSING_HIDDEN_BANDS = "browsing_off,browsing_off"


def browsing_hidden_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "browsing_hidden"), None)


def browsing_hidden_seed_problems(spec, record):
    """What the store held against the plan's seed: the switch at its value, or its old key at its value with the switch
    absent."""
    seeded, value = spec.get("seeded"), spec.get("value")
    if seeded not in ("new", "legacy") or not isinstance(value, int) or isinstance(value, bool):
        return ["the plan names no seed (seeded=%s value=%s)" % (seeded, value)]
    stored, legacy = record.get("stored", "-"), record.get("legacy", "-")
    if seeded == "new":
        return [] if stored == str(value) else ["stored=%s, not %d" % (stored, value)]
    problems = [] if stored == "-" else ["stored=%s, not absent" % stored]
    if legacy != str(value):
        problems.append("legacy=%s, not %d" % (legacy, value))
    return problems


def browsing_hidden_checks(launch):
    """The browsing_hidden launch's checks: (what, passed, what it rests on)."""
    trial = browsing_hidden_trial_of(launch)
    if trial is None:
        return [("The browsing_hidden trial ran", False, "no browsing_hidden trial in this launch")]
    spec = plan_trial(launch, trial)
    record = launch.browsing_hidden
    if record is None:
        return [("The browsing_hidden trial ran", False, "no browsing_hidden line; ended %s" %
                 (trial.end_fields.get("status") or "unfinished"))]
    def got(*keys):
        return " ".join("%s=%s" % (key, record.get(key, "-")) for key in keys)
    checks = []
    status = trial.end_fields.get("status")
    checks.append(("The trial ran to its end and settled", status == "ok" and record.get("settle") == "ok",
                   "ended %s, settle=%s" % (status or "unfinished", record.get("settle", "-"))))
    pin = (launch.pin_note or {}).get("jl.browsing.enabled")
    checks.append(("No pin held the switch (pin_settings jl.browsing.enabled=real)", pin == "real",
                   "the probe pinned %s" % (pin if pin is not None else "nothing: a probe build from before P9-1")))
    seed = browsing_hidden_seed_problems(spec, record)
    checks.append(("The store held the plan's seed (%s at %s)" % ("the old key" if spec.get("seeded") == "legacy" else
                                                                   "the switch", spec.get("value", "-")),
                   not seed, "; ".join(seed) if seed else got("stored", "legacy")))
    checks.append(("Browsing reads off: read 0, the router off, its start hop run (D250)",
                   record.get("read") == "0" and record.get("on") == "0" and record.get("applied") == "1",
                   got("read", "on", "applied")))
    if trial.fields.get("build_offered") == "1":
        checks.append(("Both role panels say Browsing is off, with [Turn On…] (U2-2)",
                       record.get("role_panels") == "2" and record.get("bands") == BROWSING_HIDDEN_BANDS and
                       record.get("band_buttons") == "2", got("role_panels", "bands", "band_buttons")))
    else:
        checks.append(("Both role panels say Browsing isn't available, with no button (P9-D4)",
                       record.get("role_panels") == "2" and record.get("bands") == BROWSING_HIDDEN_BANDS and
                       record.get("band_buttons") == "0", got("role_panels", "bands", "band_buttons")))
    checks.append(("The track menu has no Show in Browser", record.get("show_item") == "0", got("show_item")))
    defaults = sum(1 for tag, _ in launch.recorded if tag == "default_action")
    checks.append(("Option+Return played the focus, recorded (K2), and showed nothing",
                   record.get("opt_return") == "played" and record.get("shows") == "0" and defaults >= 1,
                   "%s, %s recorded" % (got("opt_return", "shows"), plural(defaults, "default action"))))
    marks = Counter(e.name for e in launch.events if e.name in ROUTER_WRITE_MARKS)
    made = record.get("playlists_before") != record.get("playlists_after")
    checks.append(("Nothing made, locked or marked: the playlist count kept, no lock, no router lock or property write",
                   not made and record.get("locks") == "0" and record.get("lock_installs") == "0" and
                   record.get("props") == "0" and not marks,
                   "%s; %d router_lock, %d router_prop marks" % (got("playlists_before", "playlists_after", "locks",
                                                                     "lock_installs", "props"),
                                                                 marks["router_lock"], marks["router_prop"])))
    census = census_verdict_of(launch, read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW))
    checks.append(("The census: profile untouched, so no playlist, property, lock or jl.browsing key (3.12)",
                   census["word"] == "untouched", census["text"]))
    starts = sum(1 for tag, _ in launch.recorded if tag == "router_start")
    checks.append(("Nothing played: no guard stop, nothing playing, no router start (K2)",
                   launch.guard_stops == 0 and record.get("playing") == "0" and record.get("guard_stops") == "0" and
                   not starts, "%d guard stops, %s, %d router starts" % (launch.guard_stops, got("playing"), starts)))
    return checks


def browsing_hidden_failures(launch):
    return [what for what, passed, _ in browsing_hidden_checks(launch) if not passed]


def browsing_hidden_verdict(folder):
    """One browsing_hidden launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if browsing_hidden_trial_of(launch) is None:
        return "fail: no browsing_hidden trial in this launch"
    failed = browsing_hidden_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def browsing_hidden_launches(launches):
    return [l for l in launches if browsing_hidden_trial_of(l) is not None]


def browsing_hidden_lines(launches):
    """The browsing_hidden launches' checks, or nothing for a label with none."""
    taken = browsing_hidden_launches(launches)
    if not taken:
        return []
    lines = ["## Browsing hidden", "",
             "Browsing can't be turned on (P9-1, D250, \"Browsing hidden\" in docs/OPEN_PATH_PROBE.md): the switch, "
             "jl.browsing.enabled, counts only when a probe sets it, and its old key not at all. The run offered-new "
             "(browsing_offered with the switch at 1) is the negative control, which must fail.", ""]
    for launch in taken:
        trial = browsing_hidden_trial_of(launch)
        spec = plan_trial(launch, trial)
        checks = browsing_hidden_checks(launch)
        failed = [what for what, passed, _ in checks if not passed]
        lines.extend(["%s, run %s%s: %s." % (launch.describe(), spec.get("run", "-"),
                                             ", browsing_offered" if launch.plan.get("browsing_offered") is True else "",
                                             "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


def browsing_hidden_flags(launches):
    """A failing browsing_hidden launch's checks, but the negative control's, whose failure is what it shows."""
    flags = []
    for launch in browsing_hidden_launches(launches):
        if launch.plan.get("browsing_offered") is True:
            continue
        flags.extend("browsing hidden, %s: %s" % (launch.describe(), what) for what in browsing_hidden_failures(launch))
    return flags


# Preferences (P9-4, P9-D7, P9-D8, N14; measure_open_path.sh --prefs, "Preferences" in docs/OPEN_PATH_PROBE.md): one
# launch whose prefs trial opens SimPlaylist's, the Behavior, the Custom Columns and the Columns page offscreen, focuses
# and lets go the header pattern field and Behavior's library sort field, renders the pages, then drives every control
# through the overlay. Opening writes nothing and the census reads untouched; the four pages lay out with no overlap,
# nothing outside a card or the page and no text cut, by a check that asks a label limited to its lines too (P9-Q: the
# layout line carries preview_cut, a preview longer than its pattern line, cut on purpose and only shown); the renders
# are there; each driven control wrote exactly its key; "Use different pattern for the group" (P9-6) ticked stores the
# option on with a pattern and the panels detect again, unticked stores it off with the pattern kept; Inline shows Album
# spacing in the slot and back (another item, the first other one when the profile stores Inline) Group header spacing;
# nothing played. Try JL Shell (P9-10's Sandbox part): the card on the page as its own inputs give it when the page
# opens; laid out, before the controllers go and so inside the open's count, from each of the probe's cases
# (OpenPathProbeCore.h's kPrefsShellCases: every mode of the trial and every note this page's own switch or restore
# leaves), each clean by the same layout check, its row and gate as its inputs give, and rendered light and dark; back
# on its own inputs afterwards as it opened; and jl_dependency's own keys and install folder, which neither the hooks
# nor the census see, the same after the open as before it: each key by name and value, each entry of the folder by
# path, kind and size (P9-L; the counts alone could hide a change). The columns (P10-2, step 1c, inside the count too):
# the page at 2 columns when it opens and in every Try JL Shell case; widened to 3 and 4 columns and back to 2 with the
# header pattern field being edited, each step showing the columns its width gives, as wide as they are, clean by the
# same check, with the same views, the field's editor kept, a shorter page shown from its top, 3 and 4 rendered, and
# back at 2 every view where it was.
PREFS_PNGS = ("prefs-main-light.png", "prefs-main-dark.png", "prefs-behavior-light.png", "prefs-behavior-dark.png",
              "prefs-columns-light.png", "prefs-columns-page-light.png", "prefs-columns-page-dark.png")
# The notes this page's own action leaves on the card (OpenPathProbeCore.h's prefsShellNoticeName, but none), each of which
# the cases must show, as they must show every mode (SHELL_TRIAL_MODES). probe_report_check.py holds both to the source.
PREFS_SHELL_NOTICES = ("switched_restart_failed", "restored_restart_failed", "record_not_removed")
# The prefs_shell cases that aren't one of the probe's: the card as the page opened, and again with the override off.
PREFS_SHELL_OWN = ("open", "back")
# The controls the drive leaves alone, as it says why: they act beyond their key.
PREFS_NOT_DRIVEN = ("sort_library_selection",)


def prefs_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "prefs"), None)


def prefs_layout_problems(record, cards, width="660", columns=None):
    """What a page's layout line says is wrong: as wide as asked (660 but in 1c), no overlap, nothing outside, nothing cut,
    the cards, a text for every (?) button, and with columns given, those columns when the line says (a line from before
    P10-2 has no columns). A line with no preview_cut comes from a build whose cut check didn't ask a label limited to its
    lines (before P9-Q: it passed a library sort note cut at its second line), so its cut=0 shows nothing. preview_cut
    itself fails nothing: a preview is the focused track's text, cut at its line's end on purpose."""
    if record is None:
        return ["no layout line"]
    problems = []
    if record.get("page_w") != width:
        problems.append("page_w=%s" % record.get("page_w", "-"))
    if columns is not None and "columns" in record and record.get("columns") != columns:
        problems.append("columns=%s, not %s" % (record.get("columns", "-"), columns))
    for key in ("overlaps", "outside", "cut"):
        if record.get(key) != "0":
            problems.append("%s=%s" % (key, record.get(key, "-")))
    if to_int(record.get("preview_cut"), -1) < 0:
        problems.append("no preview_cut: a cut check from before P9-Q, blind to a label cut at its last line")
    if cards is not None and record.get("cards") != str(cards):
        problems.append("cards=%s, not %d" % (record.get("cards", "-"), cards))
    if cards is None and to_int(record.get("cards"), 0) < 1:
        problems.append("cards=%s" % record.get("cards", "-"))
    if record.get("help") != record.get("help_texts"):
        problems.append("help=%s help_texts=%s" % (record.get("help", "-"), record.get("help_texts", "-")))
    return problems


def prefs_drive_problems(launch):
    """What the drive's lines say is wrong: every row driven but the ones that act beyond their key, each found and writing
    exactly its key (ok=1), the counts adding up."""
    drive = launch.prefs_drive
    if drive is None:
        return ["no prefs_drive line"]
    rows, driven, skipped, ok = (to_int(drive.get(key), -1) for key in ("rows", "driven", "skipped", "ok"))
    problems = []
    if rows < 1 or driven + skipped != rows or len(launch.prefs_controls) != rows:
        problems.append("rows=%s driven=%s skipped=%s, %d control lines" % (drive.get("rows", "-"), drive.get("driven", "-"),
                                                                           drive.get("skipped", "-"),
                                                                           len(launch.prefs_controls)))
    if ok != driven:
        problems.append("ok=%s of driven=%s" % (drive.get("ok", "-"), drive.get("driven", "-")))
    for record in launch.prefs_controls:
        if "skipped" in record:
            if record.get("id") not in PREFS_NOT_DRIVEN:
                problems.append("%s skipped" % record.get("id", "-"))
        elif record.get("found") != "1" or record.get("ok") != "1":
            problems.append("%s wrote %s, not %s" % (record.get("id", "-"), record.get("keys", "-"), record.get("expect", "-"))
                            if record.get("found") == "1" else "%s not found" % record.get("id", "-"))
    return problems


def prefs_click_problems(launch):
    """What the group pattern box's clicks say is wrong (P9-6): one tick and one untick, each writing only group_presets.
    The tick stores grouping_pattern_enabled true with a pattern, the field shows it and takes input, and the panels detect
    again (a groups_complete, settled). The untick stores the flag false with the pattern kept, and the field takes none."""
    clicks = launch.prefs_clicks
    if not clicks:
        return ["no prefs_click line"]
    problems = []
    for record in clicks:
        if record.get("found") != "1":
            problems.append("the box not found")
        elif record.get("enabled") != "1":
            problems.append("the box couldn't be ticked (no header pattern in the active preset)")
    if problems:
        return problems
    ticks = [r for r in clicks if r.get("on") == "1"]
    unticks = [r for r in clicks if r.get("on") == "0"]
    if len(clicks) != 2 or len(ticks) != 1 or len(unticks) != 1:
        return ["%d clicks, %d ticks and %d unticks, not one of each" % (len(clicks), len(ticks), len(unticks))]
    for name, record in (("tick", ticks[0]), ("untick", unticks[0])):
        if record.get("keys") != "group_presets":
            problems.append("the %s wrote %s, not group_presets" % (name, record.get("keys", "-")))
        if record.get("in_overlay") != "1":
            problems.append("the %s's group_presets not in the overlay" % name)
        if record.get("pattern_set") != "1" or record.get("field_same") != "1":
            problems.append("the %s left pattern_set=%s field_same=%s" % (name, record.get("pattern_set", "-"),
                                                                         record.get("field_same", "-")))
    tick, untick = ticks[0], unticks[0]
    if tick.get("flag") != "1":
        problems.append("the tick stored flag=%s" % tick.get("flag", "-"))
    if tick.get("field_enabled") != "1":
        problems.append("the field takes no input after the tick")
    if to_int(tick.get("completions"), 0) < 1 or tick.get("settle") != "ok":
        problems.append("no detection after the tick: completions=%s settle=%s" % (tick.get("completions", "-"),
                                                                                 tick.get("settle", "-")))
    if untick.get("flag") != "0":
        problems.append("the untick stored flag=%s" % untick.get("flag", "-"))
    if untick.get("kept") != "1":
        problems.append("the untick didn't keep the pattern")
    if untick.get("field_enabled") != "0":
        problems.append("the field takes input after the untick")
    return problems


def prefs_shell_row_problems(record):
    """What a prefs_shell line says is wrong with the card as laid out: not on the page, its row's lines or their texts or
    its buttons not the row Core/ShellTrialCard.h gives its inputs, or the install gate not as the inputs ask."""
    problems = []
    if record.get("card") != "1":
        problems.append("not on the page")
    if record.get("lines", "-") != record.get("want_lines", "-") or record.get("texts") != "1":
        problems.append("lines=%s of want_lines=%s texts=%s" % (record.get("lines", "-"), record.get("want_lines", "-"),
                                                                record.get("texts", "-")))
    if record.get("buttons", "?") != record.get("want_buttons", "-"):
        problems.append("buttons=%s, not %s" % (record.get("buttons", "-"), record.get("want_buttons", "-")))
    if record.get("gate", "?") != record.get("want_gate", "-"):
        problems.append("gate=%s want_gate=%s" % (record.get("gate", "-"), record.get("want_gate", "-")))
    return problems


def prefs_shell_cases(launch):
    """The prefs_shell lines of the probe's cases, in the order they came: every one but the card as it opened and went
    back."""
    return [(case, record) for case, record in launch.prefs_shells.items() if case not in PREFS_SHELL_OWN]


def prefs_shell_case_problems(launch):
    """What the cases say is wrong (P9-10): none at all (a build from before P9-10b); a mode or a note no case shows; a case
    whose layout line (page=shell_<case>) isn't clean by the main page's check with the main page's cards, whose row or gate
    isn't as its inputs give, or with a render missing."""
    cases = prefs_shell_cases(launch)
    if not cases:
        return ["no case's prefs_shell line: a build from before P9-10b"]
    problems = []
    modes = {record.get("mode") for _, record in cases}
    notices = {record.get("notice") for _, record in cases}
    missing = [mode for mode in SHELL_TRIAL_MODES if mode not in modes]
    if missing:
        problems.append("no case in mode %s" % ", ".join(missing))
    missing = [notice for notice in PREFS_SHELL_NOTICES if notice not in notices]
    if missing:
        problems.append("no case with the note %s" % ", ".join(missing))
    main_cards = to_int((launch.prefs_layouts.get("main") or {}).get("cards"), 0)
    written = {r.get("file") for r in launch.prefs_pngs if r.get("status") == "ok"}
    for case, record in cases:
        found = prefs_layout_problems(launch.prefs_layouts.get("shell_" + case), main_cards or None, columns="2")
        found += prefs_shell_row_problems(record)
        found += ["no %s render" % look for look in ("light", "dark")
                  if "prefs-shell-%s-%s.png" % (case, look) not in written]
        if found:
            problems.append("%s: %s" % (case, ", ".join(found)))
    return problems


def prefs_shell_back_problems(launch):
    """What the card back on its own inputs after the cases says is wrong: no line, its row or gate not as its inputs give,
    or not as it opened (another mode, row, gate or height)."""
    opened, back = launch.prefs_shells.get("open"), launch.prefs_shells.get("back")
    if opened is None or back is None:
        return ["no prefs_shell line case=%s" % ("open" if opened is None else "back")]
    problems = prefs_shell_row_problems(back)
    keys = ("mode", "notice", "resolves", "version", "gate", "lines", "texts", "buttons", "card_h")
    changed = [key for key in keys if opened.get(key) != back.get(key)]
    if changed:
        problems.append("not as it opened: " + " ".join("%s=%s, opened %s" % (key, back.get(key, "-"), opened.get(key, "-"))
                                                         for key in changed))
    return problems


# 1c's steps (P10-2): each at, and the columns it must show. The report holds these itself, not the line's want.
PREFS_COLUMN_STEPS = (("3", 3), ("4", 4), ("3down", 3), ("2", 2))


def prefs_page_width(columns):
    """SimPlaylistPrefsCards.h's pageWidth: 40 + 302 n + 16 (n - 1)."""
    return 40 + 302 * columns + 16 * (columns - 1)


def prefs_columns_problems(launch):
    """What 1c's lines say is wrong (P10-2): none at all (a build from before P10-2); for each step, its line missing, other
    columns than the step's, a page not as wide as they are, its layout line (page=cols_<at>) not clean by the main page's
    check with the main page's cards at that width and those columns, other views than before, the field's editor lost or
    an end of editing, a page shorter than the window not shown from its top (3 and 4 columns), the render missing (3 and
    4), and back at 2 a view not where it was; at the end, no field, no first responder, or no end of editing once let
    go."""
    steps = launch.prefs_columns
    if not steps:
        return ["no prefs_columns line: a build from before P10-2"]
    problems = []
    main_cards = to_int((launch.prefs_layouts.get("main") or {}).get("cards"), 0)
    written = {r.get("file") for r in launch.prefs_pngs if r.get("status") == "ok"}
    for at, columns in PREFS_COLUMN_STEPS:
        record = steps.get(at)
        if record is None:
            problems.append("at=%s: no line" % at)
            continue
        width = str(prefs_page_width(columns))
        found = []
        if record.get("columns") != str(columns):
            found.append("columns=%s, not %d" % (record.get("columns", "-"), columns))
        if record.get("page_w") != width:
            found.append("page_w=%s, not %s" % (record.get("page_w", "-"), width))
        found += prefs_layout_problems(launch.prefs_layouts.get("cols_" + at), main_cards or None, width, str(columns))
        for key, want in (("views", "1"), ("editor", "1"), ("ended", "0")):
            if record.get(key) != want:
                found.append("%s=%s" % (key, record.get(key, "-")))
        if columns > 2 and record.get("top") != "1":
            found.append("top=%s" % record.get("top", "-"))
        if at in ("3", "4") and "prefs-cols%s-light.png" % at not in written:
            found.append("no prefs-cols%s-light.png" % at)
        if at == "2" and record.get("back") != "1":
            found.append("back=%s" % record.get("back", "-"))
        if found:
            problems.append("at=%s: %s" % (at, ", ".join(found)))
    end = steps.get("end")
    if end is None:
        problems.append("at=end: no line")
    elif end.get("field") != "1" or end.get("took") != "1" or to_int(end.get("ended"), 0) < 1:
        problems.append("at=end: field=%s took=%s ended=%s" % (end.get("field", "-"), end.get("took", "-"),
                                                               end.get("ended", "-")))
    return problems


def prefs_checks(launch):
    """The prefs launch's checks: (what, passed, what it rests on)."""
    trial = prefs_trial_of(launch)
    if trial is None:
        return [("The prefs trial ran", False, "no prefs trial in this launch")]
    spec = plan_trial(launch, trial)
    status = trial.end_fields.get("status")
    checks = [("The trial ran to its end", status == "ok", "ended %s" % (status or "unfinished"))]
    opened = launch.prefs_open or {}
    def got(record, *keys):
        return " ".join("%s=%s" % (key, (record or {}).get(key, "-")) for key in keys)
    settle = launch.prefs_settle
    checks.append((PREFS_SETTLE, settle is not None and settle.get("status") == "ok",
                   got(settle, "status", "waited_ms", "panels", "work", "changes", "quiet") if settle is not None
                   else "no prefs_settle line: a build from before P9-PQ"))
    checks.append(("Opening the four pages writes nothing, the header field's and the library sort field's end of editing "
                   "included (P9-D8)",
                   launch.prefs_open is not None and opened.get("writes") == "0" and opened.get("keys") == "-" and
                   opened.get("field") == "1" and opened.get("editor") == "1" and to_int(opened.get("ended"), 0) >= 1 and
                   opened.get("behavior") == "1" and to_int(opened.get("sort_ended"), 0) >= 1 and
                   opened.get("columns") == "1" and opened.get("columns_page") == "1",
                   got(opened, "writes", "keys", "field", "editor", "ended", "behavior", "sort_ended", "columns",
                       "columns_page") if launch.prefs_open is not None
                   else "no prefs_open line"))
    census = census_verdict_of(launch, read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW))
    checks.append(("The census: profile untouched", census["word"] == "untouched", census["text"]))
    main = launch.prefs_layouts.get("main")
    problems = prefs_layout_problems(main, None, columns="2")
    checks.append(("SimPlaylist's page: 660 wide, no overlap, nothing outside a card or the page, no text cut, every (?) "
                   "with its text", not problems,
                   "; ".join(problems) if problems else got(main, "page_h", "cards", "help", "preview_cut")))
    behavior = launch.prefs_layouts.get("behavior")
    problems = prefs_layout_problems(behavior, 2, columns="2")
    checks.append(("Behavior: 660 wide, two cards, no overlap, nothing outside a card or the page, no text cut, every (?) "
                   "with its text (S47)", not problems,
                   "; ".join(problems) if problems else got(behavior, "page_h", "cards", "help")))
    columns = launch.prefs_layouts.get("columns")
    problems = prefs_layout_problems(columns, 1)
    checks.append(("Custom Columns: the same frame, one card, no overlap, nothing outside, no text cut", not problems,
                   "; ".join(problems) if problems else got(columns, "page_h", "cards")))
    page = launch.prefs_layouts.get("columns_page")
    problems = prefs_layout_problems(page, 3)
    checks.append(("Columns: the same frame, three cards, no overlap, nothing outside, no text cut (K3)", not problems,
                   "; ".join(problems) if problems else got(page, "page_h", "cards")))
    written = [r.get("file") for r in launch.prefs_pngs if r.get("status") == "ok"]
    missing = [name for name in PREFS_PNGS if name not in written]
    checks.append(("The renders: %s" % ", ".join(PREFS_PNGS), not missing,
                   "missing " + ", ".join(missing) if missing else
                   "%d written" % len([name for name in written if name in PREFS_PNGS])))
    opened = launch.prefs_shells.get("open")
    problems = prefs_shell_row_problems(opened) if opened is not None else [
        "no prefs_shell line case=open: a build from before P9-10b"]
    checks.append((PREFS_SHELL_OPEN, not problems,
                   "; ".join(problems) if problems else got(opened, "mode", "resolves", "gate", "lines", "buttons")))
    problems = prefs_shell_case_problems(launch)
    cases = prefs_shell_cases(launch)
    checks.append((PREFS_SHELL_MODES, not problems,
                   "; ".join(problems[:4]) + ("; and %d more" % (len(problems) - 4) if len(problems) > 4 else "")
                   if problems else "%d cases, %d renders: modes %s; notes %s" % (
                       len(cases), 2 * len(cases), " ".join(sorted({r.get("mode", "-") for _, r in cases})),
                       " ".join(sorted({r.get("notice", "-") for _, r in cases} - {"none"})))))
    problems = prefs_shell_back_problems(launch)
    checks.append((PREFS_SHELL_BACK, not problems,
                   "; ".join(problems) if problems else got(launch.prefs_shells.get("back"), "mode", "gate", "buttons",
                                                           "card_h")))
    problems = prefs_columns_problems(launch)
    checks.append((PREFS_COLUMNS, not problems,
                   "; ".join(problems[:4]) + ("; and %d more" % (len(problems) - 4) if len(problems) > 4 else "")
                   if problems else "; ".join(
                       "%s: %s" % (at, got(launch.prefs_columns.get(at), "window_w", "columns", "page_w", "page_h"))
                       for at, _ in PREFS_COLUMN_STEPS)))
    dep = launch.prefs_dep
    problems = prefs_dep_problems(dep)
    checks.append((PREFS_DEP, not problems,
                   "; ".join(problems) if problems else
                   got(dep, "keys_before", "keys_after", "folder_before", "folder_after") +
                   "; values and entries the same"))
    if spec.get("drive") is True:
        problems = prefs_drive_problems(launch)
        checks.append(("Each control driven wrote exactly its key, through the overlay (P9-D7)", not problems,
                       "; ".join(problems[:4]) + ("; and %d more" % (len(problems) - 4) if len(problems) > 4 else "")
                       if problems else got(launch.prefs_drive, "rows", "driven", "skipped", "ok")))
        problems = prefs_click_problems(launch)
        checks.append(("Use different pattern for the group: ticked, stored on with a pattern and the panels detect again; "
                       "unticked, stored off with the pattern kept (P9-6)", not problems,
                       "; ".join(problems) if problems else "; ".join(
                           got(r, "on", "flag", "kept", "prefilled", "completions", "settle") for r in launch.prefs_clicks)))
        # Back is another item than Inline even when the profile stores Inline: the trial then sets the first other one.
        rules = [r.get("spacing", "-") for r in launch.prefs_rules]
        styles = [r.get("header_display", "-") for r in launch.prefs_rules]
        checks.append(("Inline enables Album spacing and a separate heading enables both spacing controls",
                       rules == ["album", "both"] and styles[0] == "2" and styles[1] in ("0", "1"),
                       "; ".join("header_display=%s spacing=%s" % (r.get("header_display", "-"), r.get("spacing", "-"))
                                 for r in launch.prefs_rules) or "no prefs_rule line"))
        rows = launch.prefs_search_rows
        checks.append((PREFS_SEARCH_ROWS,
                       rows is not None and all(rows.get(k) == "1" for k in ("found", "order", "shown", "follows", "back")),
                       got(rows, "found", "order", "shown", "follows", "back") if rows is not None else
                       "no prefs_search_rows line: a build from before S43's K5"))
    checks.append(("Nothing played: no guard stop (K2)",
                   launch.guard_stops == 0 and trial.end_fields.get("guard_stops") == "0",
                   "%d guard stops, the trial's guard_stops=%s" % (launch.guard_stops,
                                                                  trial.end_fields.get("guard_stops", "-"))))
    return checks


PREFS_SEARCH_ROWS = ("The search mode and Local's split: under the engine's pop-up, shown as it is, and following their keys "
                     "while the page is open (S43)")
PREFS_SETTLE = ("The launch settled before the count began: no panel's work out, no host note waiting, the panel quiet; "
                "nothing is left out of the count after it (D309)")
PREFS_SHELL_OPEN = ("Try JL Shell on the page as it opens: its row's lines, texts and buttons and the gate as its inputs give "
                    "(P9-10)")
PREFS_SHELL_MODES = ("Try JL Shell in every mode and after each of the page's own actions: no overlap, nothing outside, no text "
                     "cut, its row and gate as its inputs give, rendered light and dark (P9-10)")
PREFS_SHELL_BACK = "Try JL Shell back on its own inputs after the cases, as it opened (P9-10)"
PREFS_COLUMNS = ("SimPlaylist's page in 3 and 4 columns as the pane widens, and back to 2: the columns its width gives, as "
                 "wide as they are, no overlap, nothing outside its own card or the page, no text cut, every (?) with its "
                 "text; the same views moved, never rebuilt, back where they were; the field being edited keeps its "
                 "editor; a page shorter than the window shows from its top; rendered (P10-2)")
PREFS_DEP = ("Opening writes or changes no jl_dependency key, by name and value, and makes or changes no install folder, "
             "by its entries' names and sizes, which the hooks and the census don't see (P9-D8)")


def prefs_dep_problems(dep):
    """What the prefs_dep line says is wrong (P9-10b; values and entries since P9-L): no line; the store or the folder
    unread; a count-only line (before P9-L its check compared the number of jl.dependency values and of .jl-install's
    entries, so a value that changed with its count passed); the values or the folder not the same after the open as
    before it. keys_h hashes each value's name with its value, folder_h each entry's path, kind and size: "-" only for a
    folder that isn't there."""
    if dep is None:
        return ["no prefs_dep line: a build from before P9-10b"]
    if "keys_h_before" not in dep:
        return ["no keys_h_before: a count-only line from a build before P9-L, which can't show a value that changed"]
    problems = []
    if "-" in (dep.get("keys_before", "-"), dep.get("keys_h_before", "-")):
        problems.append("jl_dependency's keys unread: " + " ".join(
            "%s=%s" % (key, dep.get(key, "-")) for key in ("keys_before", "keys_h_before")))
    elif dep.get("keys_before") != dep.get("keys_after"):
        problems.append("jl_dependency's keys changed: keys_before=%s keys_after=%s" % (dep.get("keys_before", "-"),
                                                                                        dep.get("keys_after", "-")))
    elif dep.get("keys_h_before") != dep.get("keys_h_after"):
        problems.append("jl_dependency's values changed: keys_h_before=%s keys_h_after=%s" % (
            dep.get("keys_h_before", "-"), dep.get("keys_h_after", "-")))
    folder = dep.get("folder_before", "error")
    present = folder.startswith("present:")
    if folder not in ("none",) and not present:
        problems.append("the install folder unread: folder_before=%s" % folder)
    elif folder != dep.get("folder_after"):
        problems.append("the install folder changed: folder_before=%s folder_after=%s" % (folder,
                                                                                          dep.get("folder_after", "-")))
    elif present and dep.get("folder_h_before", "-") == "-":
        problems.append("the install folder there with no entries' hash: folder_h_before=-")
    elif dep.get("folder_h_before", "-") != dep.get("folder_h_after", "?"):
        problems.append("the install folder's entries changed: folder_h_before=%s folder_h_after=%s" % (
            dep.get("folder_h_before", "-"), dep.get("folder_h_after", "-")))
    return problems


def prefs_failures(launch):
    return [what for what, passed, _ in prefs_checks(launch) if not passed]


def prefs_verdict(folder):
    """One prefs launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if prefs_trial_of(launch) is None:
        return "fail: no prefs trial in this launch"
    spec = plan_trial(launch, prefs_trial_of(launch))
    if spec.get("drive") is not True:
        return "fail: the plan's prefs trial doesn't drive the controls"
    failed = prefs_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def prefs_launches(launches):
    return [l for l in launches if prefs_trial_of(l) is not None]


def prefs_lines(launches):
    """The prefs launches' checks, or nothing for a label with none."""
    taken = prefs_launches(launches)
    if not taken:
        return []
    lines = ["## Preferences", "",
             "The Preferences pages in cards (P9-4, \"Preferences\" in docs/OPEN_PATH_PROBE.md): opened offscreen, they write "
             "nothing; laid out with no overlap, nothing outside, no text cut; Try JL Shell (P9-10) laid out in every mode, "
             "light and dark; the page widened to 3 and 4 columns and back with a field being edited (P10-2); each control "
             "writes exactly its key; the group pattern's box (P9-6) stores the option on and "
             "off. The renders are in each launch's folder and show the clone's playlist names and the profile's path: "
             "look, don't publish.", ""]
    for launch in taken:
        checks = prefs_checks(launch)
        failed = [what for what, passed, _ in checks if not passed]
        lines.extend(["%s: %s." % (launch.describe(), "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


def prefs_flags(launches):
    """A failing prefs launch's checks."""
    flags = []
    for launch in prefs_launches(launches):
        flags.extend("preferences, %s: %s" % (launch.describe(), what) for what in prefs_failures(launch))
    return flags


# The status line host (p9s-design S6, with C4, C5 and C8; measure_open_path.sh --status, "Status line" in
# docs/OPEN_PATH_PROBE.md): one launch whose status trial drives the probe's own provider (probe_status, registered with
# SPL_PROBE_STATUS=1). One provider, enumerated once a hop after the first draw and asked nothing before it (D2); the line
# shown in a pill 20 pt high at the bottom right with nothing under it moved (D3, D11); a 50 Hz storm read at most once per
# 250 ms and once more (D4), the pill drawn at most once a read and once more (D5), no list draw under the pill once the
# panel has settled (C8), no provider call off main; the hit tests, the wheel (its reaching the list's scroll handling
# always, the scroll only with the display on, P9S-G) and the drag types (D11); the popover's rows read again while open,
# the line kept stale on a hide and the pill gone on close (D9); the images; the hooks' hops queued; and last the stop with
# the run loop running (C4): no provider call and no pill draw after it, and at exit one unregister in all and the real
# quit's own stop one more than the trial's. With "rule": "panels" (status-panels.txt) or "mixed" (bound-mixed.txt) the
# rule steps take the storm's place (D6, C3). With "provider": false (--no-provider) nothing is read, no pill made and no
# panel hop queued (D3, C7). The plan's status_fault (nocoalesce, noguard) is a negative control, which must fail exactly
# its checks in STATUS_FAULT_FAILS.
STATUS_PNGS = ("status-aqua.png", "status-dark.png", "status-glass.png", "status-popover.png")
STATUS_READ_MS = 250       # Core/StatusLineModel.h's Coalescer::kIntervalMs
STATUS_STORM_FIRES = 150   # OpenPathProbe.mm's kStatusStormFires: 50 Hz for 3 s
STATUS_POPOVER_ROWS = 3    # the popover step's items
STATUS_LATE_FIRES = 20     # C4: the saved callback's late fires
STATUS_PILL_H = 20         # Core/StatusLineModel.h's pillFrame: 20 pt high, 6 pt from the clip's right and bottom
STATUS_MARGIN = 6
STATUS_RULE_STEPS = {
    # The step, the classes its pill may be on (the panel rule, D6).
    "panels": (("scratch", ("f10k", "f50k")), ("f50k", ("f50k",)), ("f10k", ("f10k",))),
    "mixed": (("mixed_f10k", ("plain",)), ("gone", ("f10k",)), ("unhidden", ("plain",))),
}
STATUS_SHOW_PANEL = {"none": "plain", "panels": "f10k", "mixed": "plain"}

STATUS_ENUM = "One status_enum, after the first draw, finding the providers the plan asked for (D2)"
STATUS_BEFORE_DRAW = "No provider call before the first draw (D2)"
STATUS_SETTLE = "The launch settled before the show and before the storm (C8)"
STATUS_SHOW = ("The line shows in one pill, 20 pt high at the clip's bottom right above the scroll view, on the panel the rule "
               "picks, with the scroll view, the clip and the document unmoved (D3, D6, D11)")
STATUS_STORM = ("The storm: reads at most one per 250 ms and one more, pill draws at most the reads and one more, no list draw "
                "under the pill, no provider call off main (D4, D5, C8)")
STATUS_HIT = ("The pill takes the click, its frame's corner is the list's, the wheel reaches the list's own scroll handling "
              "and, with the display on, scrolls it, the list's drag types (D11)")
STATUS_POPOVER = ("The popover opens on a press with its 3 rows, read again on the ticks; a hide while open keeps the line, stale; "
                  "a close takes the pill away (D9, D10)")
STATUS_HIDE = "A hidden line takes the pill away"
STATUS_IMAGES = "The images: " + ", ".join(STATUS_PNGS)
STATUS_HOOKS = "A switch away and back queues the host's panel hop (C7's counter counts)"
STATUS_RULE = "The panel rule: one pill at a time, on the panel D6 picks, never the chrome-none panel, nothing moved"
STATUS_MIXED = ("The panel rule with a plain and a bound panel: following wins; the popover's panel hidden closes it and moves the "
                "pill within one hop, and shown again takes it back (D6, C3)")
STATUS_QUIT = ("The stop while the run loop runs (C4): unregistered once, the 20 late callbacks reach no provider call, no read "
               "and no pill draw")
STATUS_EXIT = "At exit, after the real quit: one unregister in all, no call after it, none off main"
STATUS_REAL_QUIT = ("The real quit stopped the host too (C4): one stop at exit more than after the trial's, and after a noguard "
                    "stop, which kept the providers, its own unregister")
STATUS_NONE = ("No provider: nothing read, no pill made, no panel hop queued, one first-draw hop, the pill nowhere (D3, C7)")
STATUS_QUIT_CLEAN = "The launch quit clean: on_quit reached, its wait ended, no crash (quit-check)"
STATUS_PLAYED = "Nothing played: no guard stop (K2)"

# Each negative control's exact failure set (D324), the one place it is kept: measure_open_path.sh --status-fault prints the
# verdict and exits by it. A control whose failed checks are exactly these is a pass of the control; one that misses one, or
# fails one more, failed for a reason it wasn't built to show. nocoalesce breaks the storm's read bound and nothing else.
# noguard fails the stop while the run loop runs and the at-exit check (the late callbacks reach the provider; the real
# quit's stop unregisters the kept providers a second time), never STATUS_REAL_QUIT: that one more unregister at exit is
# the only check that the real quit's stop unregisters at all.
STATUS_FAULT_FAILS = {
    "nocoalesce": (STATUS_STORM,),
    "noguard": (STATUS_QUIT, STATUS_EXIT),
}
STATUS_CONTROL_OK = "control ok"


def status_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "status"), None)


def status_got(record, *keys):
    return " ".join("%s=%s" % (key, (record or {}).get(key, "-")) for key in keys)


def status_storm_bound(ms):
    """The most reads a storm of ms may take: one at its start and one per 250 ms after (D4)."""
    return -(-max(ms, 0) // STATUS_READ_MS) + 1


def status_spec(launch, trial):
    """What the plan asked of the trial: whether a provider is registered, and the rule."""
    spec = plan_trial(launch, trial)
    return spec.get("provider", True) is not False, spec.get("rule") or "none"


def status_fault_of(launch):
    """The negative control a launch is: its plan's status_fault, or with none there the probe's "# status_fault" line;
    None for a plain status launch."""
    asked = launch.plan.get("status_fault") if isinstance(launch.plan, dict) else None
    return asked or launch.status_fault or None


def status_enum_problems(launch, provider):
    query = launch.status_lines.get("status_query")
    if query is None:
        return ["no status_query line"]
    problems = []
    want = 1 if provider else 0
    if query.get("enumerated") != "1" or query.get("providers") != str(want):
        problems.append(status_got(query, "enumerated", "providers") + ", wanted providers=%d" % want)
    enums = [e for e in launch.events if e.name == "status_enum"]
    first = next((e.t for e in launch.events if e.name == "draw_r1"), None)
    if len(enums) != 1:
        problems.append("%d status_enum marks" % len(enums))
    elif enums[0].a != want:
        problems.append("status_enum found %d" % enums[0].a)
    elif first is None or enums[0].t <= first:
        problems.append("status_enum before the first draw" if first is not None else "no draw")
    return problems


def status_show_problems(launch, rule):
    show = launch.status_lines.get("status_show")
    if show is None:
        return ["no status_show line"]
    problems = []
    if show.get("shown") != "1" or show.get("panel") != STATUS_SHOW_PANEL[rule] or show.get("pill_views") != "1":
        problems.append(status_got(show, "shown", "panel", "pill_views") + ", wanted the %s panel's" % STATUS_SHOW_PANEL[rule])
    if to_float(show.get("pill_h")) != STATUS_PILL_H or (to_float(show.get("pill_w"), 0) or 0) <= 0:
        problems.append(status_got(show, "pill_w", "pill_h"))
    if (to_float(show.get("right_margin"), 0) or 0) < STATUS_MARGIN or (to_float(show.get("bottom_margin"), 0) or 0) < STATUS_MARGIN:
        problems.append(status_got(show, "right_margin", "bottom_margin"))
    if show.get("above") != "1":
        problems.append("above=%s" % show.get("above", "-"))
    moved = [key for key in ("scroll_same", "clip_same", "doc_same") if show.get(key) != "1"]
    if moved:
        problems.append(" ".join("%s=%s" % (key, show.get(key, "-")) for key in moved))
    return problems


def status_storm_problems(launch):
    storm = launch.status_lines.get("status_storm")
    if storm is None:
        return ["no status_storm line"]
    problems = []
    fires, ms, reads, draws = (to_int(storm.get(key), -1) for key in ("fires", "ms", "reads", "draws"))
    if fires != STATUS_STORM_FIRES:
        problems.append("fires=%s, wanted %d" % (storm.get("fires", "-"), STATUS_STORM_FIRES))
    if reads < 1 or reads > status_storm_bound(ms):
        problems.append("reads=%s over %s ms, at most %d" % (storm.get("reads", "-"), storm.get("ms", "-"),
                                                             status_storm_bound(ms)))
    if draws < 0 or draws > reads + 1:
        problems.append("draws=%s for reads=%s" % (storm.get("draws", "-"), storm.get("reads", "-")))
    if storm.get("list_draws") != "0":
        problems.append("list_draws=%s under the pill" % storm.get("list_draws", "-"))
    if storm.get("off_main") != "0":
        problems.append("off_main=%s" % storm.get("off_main", "-"))
    return problems


def status_display_off(record):
    """Whether a line says the panel window's display was off (P9S-G). A line with no display= is from a build before it,
    which judged everything as with the display on."""
    return (record or {}).get("display") == "off"


def status_hit_problems(launch):
    """D11's hit step. The hit tests, the drag types and the wheel's reaching the list's own scroll handling (the view's
    count) hold with the display off; the scroll itself is display-linked, so it's judged only with the display on."""
    hit = launch.status_lines.get("status_hit")
    if hit is None:
        return ["no status_hit line"]
    keys = ["inside", "corner", "wheel_reached", "drag_types_same"]
    if not status_display_off(hit):
        keys.insert(3, "scroll_moved")
    want = {"inside": "pill", "corner": "list"}
    wrong = [key for key in keys if hit.get(key) != want.get(key, "1")]
    return [status_got(hit, *wrong)] if wrong else []


def status_hit_evidence(launch):
    hit = launch.status_lines.get("status_hit")
    if status_display_off(hit):
        return "inside=pill corner=list wheel_reached=1; display off: scroll not judged (scroll_moved=%s)" % (
            hit.get("scroll_moved", "-"))
    return "inside=pill corner=list wheel_reached=1 scroll_moved=1"


def status_images_evidence(launch):
    """How the images were taken: from the window's own image, or drawn again from the root (the display off, or no
    capture), which shows what each view draws now and not what its layer holds."""
    written = [r for r in launch.status_pngs if r.get("status") == "ok"]
    redrawn = [r.get("file", "-") for r in written if r.get("capture") == "root" and r.get("file") != "status-popover.png"]
    off = sum(1 for r in launch.status_captures if r.get("reason") == "display_off")
    text = "%d written" % len(written)
    if redrawn:
        text += "; drawn again from the root%s: %s" % (", display off" if off else "", ", ".join(redrawn))
    return text


def status_popover_problems(launch):
    lines = launch.status_lines
    opened, hidden, closed = lines.get("status_popover"), lines.get("status_popover_hide"), lines.get("status_popover_close")
    problems = []
    if opened is None:
        problems.append("no status_popover line")
    elif (opened.get("pressed") != "1" or opened.get("open") != "1" or opened.get("rows") != str(STATUS_POPOVER_ROWS) or
          opened.get("refreshed") != "1"):
        problems.append(status_got(opened, "pressed", "open", "rows", "progress", "refreshed", "items_calls"))
    if hidden is None:
        problems.append("no status_popover_hide line")
    elif hidden.get("open") != "1" or hidden.get("stale") != "1" or hidden.get("shown") != "1":
        problems.append("hidden while open: " + status_got(hidden, "open", "stale", "shown"))
    if closed is None:
        problems.append("no status_popover_close line")
    elif closed.get("open") != "0" or closed.get("shown") != "0":
        problems.append("closed: " + status_got(closed, "open", "shown"))
    return problems


def status_rule_problems(launch, rule):
    """The rule steps' lines against STATUS_RULE_STEPS, and the put back after the panels steps."""
    by_step = {}
    for record in launch.status_rules:
        by_step.setdefault(record.get("step", "-"), record)
    problems = []
    for step, classes in STATUS_RULE_STEPS[rule]:
        record = by_step.get(step)
        if record is None:
            problems.append("no %s step" % step)
            continue
        if (record.get("pill_on") not in classes or record.get("pills") != "1" or record.get("chrome_none_pill") != "0" or
                record.get("scroll_same") != "1" or record.get("settle", "-") not in ("ok", "-")):
            problems.append("%s: %s, wanted on %s" % (step, status_got(record, "active", "pill_on", "pills",
                                                                       "chrome_none_pill", "scroll_same", "settle"),
                                                      " or ".join(classes)))
    if rule == "mixed":
        gone = by_step.get("gone") or {}
        if gone and (gone.get("opened") != "1" or gone.get("popover") != "0"):
            problems.append("gone: " + status_got(gone, "opened", "popover") + ", wanted the popover open, then closed")
    if rule == "panels":
        back = by_step.get("back")
        if back is None or back.get("active") != "f10k" or back.get("scratch_gone") != "1":
            problems.append("back: " + status_got(back, "active", "scratch_gone") + ", wanted f10k active and S gone")
    return problems


def status_quit_problems(launch):
    quit = launch.status_lines.get("status_quit")
    if quit is None:
        return ["no status_quit line"]
    if (quit.get("unregistered") != "1" or quit.get("calls_after_stop") != "0" or
            quit.get("late_fires") != str(STATUS_LATE_FIRES) or quit.get("pill_draws") != "0" or quit.get("reads") != "0"):
        return [status_got(quit, "stop", "unregistered", "calls_after_stop", "late_fires", "pill_draws", "reads")]
    return []


def status_exit_problems(launch, provider):
    ended = launch.status_exit
    if ended is None:
        return ["no status_exit line"]
    want = "1" if provider else "0"
    if (ended.get("provider") != want or ended.get("unregistered") != want or ended.get("calls_after_stop") != "0" or
            ended.get("off_main") != "0"):
        return [status_got(ended, "provider", "unregistered", "calls_after_stop", "off_main") +
                ", wanted unregistered=%s" % want]
    return []


def status_real_quit_problems(launch):
    """The real quit's own stop (C4). After the trial's guarded stop it has nothing left to unregister, so only the host's
    stop count shows it ran: one more at exit than in status_quit. After a noguard stop the providers were kept, and its
    unregister is the one more at exit."""
    quit, ended = launch.status_lines.get("status_quit"), launch.status_exit
    if quit is None or ended is None:
        return ["no status_quit line" if quit is None else "no status_exit line"]
    problems = []
    stops, stops_at_exit = to_int(quit.get("stops")), to_int(ended.get("stops"))
    if stops is None or stops_at_exit != stops + 1:
        problems.append("stops=%s after the trial's stop, stops=%s at exit, wanted one more" % (quit.get("stops", "-"),
                                                                                            ended.get("stops", "-")))
    if quit.get("stop") == "noguard" and quit.get("provider") == "1":
        unregistered = to_int(quit.get("unregistered"))
        if unregistered is None or to_int(ended.get("unregistered")) != unregistered + 1:
            problems.append("unregistered=%s after the noguard stop, unregistered=%s at exit, wanted one more" % (
                quit.get("unregistered", "-"), ended.get("unregistered", "-")))
    return problems


def status_none_problems(launch):
    """No provider (D3, C7): nothing read, no pill made, no panel hop queued, one first-draw hop, shown=0 everywhere."""
    lines = launch.status_lines
    problems = []
    show, hooks, quit = lines.get("status_show"), lines.get("status_hooks"), lines.get("status_quit")
    if show is None or show.get("shown") != "0" or show.get("pill_views") != "0" or show.get("reads") != "0":
        problems.append("show: " + status_got(show, "shown", "pill_views", "reads"))
    if (hooks is None or hooks.get("switched") != "1" or hooks.get("panel_hops") != "0" or
            hooks.get("first_draw_hops") != "1" or hooks.get("reads") != "0" or hooks.get("pill_views") != "0"):
        problems.append("hooks: " + status_got(hooks, "switched", "panel_hops", "first_draw_hops", "reads", "pill_views"))
    if quit is None or quit.get("reads") != "0" or quit.get("shown") != "0":
        problems.append("quit: " + status_got(quit, "reads", "shown"))
    shown = sorted(tag for tag, record in lines.items() if record.get("shown") not in (None, "0"))
    if shown:
        problems.append("shown in " + ", ".join(shown))
    marks = [e.name for e in launch.events if e.name in ("status_read", "status_pill")]
    if marks:
        problems.append("%d status_read and status_pill marks" % len(marks))
    return problems


def status_checks(launch):
    """The status launch's checks: (what, passed, what it rests on)."""
    trial = status_trial_of(launch)
    if trial is None:
        return [("The status trial ran", False, "no status trial in this launch")]
    provider, rule = status_spec(launch, trial)
    lines = launch.status_lines
    status = trial.end_fields.get("status")
    checks = [("The trial ran to its end", status == "ok", "ended %s" % (status or "unfinished"))]
    begin = trial.fields
    fault = status_fault_of(launch)
    # The fault as the trial began: a plan's status_fault the probe didn't run is no control at all.
    checks.append(("The trial as the plan asked: %s, rule %s%s" % ("a provider" if provider else "no provider", rule,
                                                                  ", fault %s" % fault if fault else ""),
                   begin.get("provider") == ("1" if provider else "0") and begin.get("rule") == rule and
                   begin.get("fault", "none") == (fault or "none"),
                   status_got(begin, "provider", "rule", "fault")))

    def check(what, problems, evidence):
        checks.append((what, not problems, "; ".join(problems) if problems else evidence))

    query = lines.get("status_query")
    check(STATUS_ENUM, status_enum_problems(launch, provider), status_got(query, "providers", "waited_ms"))
    check(STATUS_BEFORE_DRAW, [] if query is not None and query.get("calls_before_first_draw") == "0" else
          [status_got(query, "calls_before_first_draw")], status_got(query, "calls", "registers"))
    settles = launch.status_settles
    check(STATUS_SETTLE, [] if settles and all(s.get("status") == "ok" for s in settles) else
          ["; ".join(status_got(s, "status", "waited_ms", "work", "changes", "quiet") for s in settles) or "no status_settle line"],
          "%d settled" % len(settles))
    if not provider:
        check(STATUS_NONE, status_none_problems(launch), status_got(lines.get("status_hooks"), "panel_hops", "first_draw_hops"))
    else:
        check(STATUS_SHOW, status_show_problems(launch, rule),
              status_got(lines.get("status_show"), "panel", "pill_w", "pill_h", "right_margin", "bottom_margin"))
        if rule == "none":
            check(STATUS_STORM, status_storm_problems(launch),
                  status_got(lines.get("status_storm"), "fires", "ms", "reads", "draws", "list_draws", "off_main"))
            check(STATUS_HIT, status_hit_problems(launch), status_hit_evidence(launch))
            check(STATUS_POPOVER, status_popover_problems(launch),
                  status_got(lines.get("status_popover"), "rows", "progress", "items_calls"))
            hidden = lines.get("status_hide")
            check(STATUS_HIDE, [] if hidden is not None and hidden.get("shown_before") == "1" and hidden.get("shown") == "0"
                  else [status_got(hidden, "shown_before", "shown")], "shown=0")
            written = [r.get("file") for r in launch.status_pngs if r.get("status") == "ok"]
            missing = [name for name in STATUS_PNGS if name not in written]
            check(STATUS_IMAGES, ["missing " + ", ".join(missing)] if missing else [], status_images_evidence(launch))
            hooks = lines.get("status_hooks")
            check(STATUS_HOOKS, [] if hooks is not None and hooks.get("switched") == "1" and
                  (to_int(hooks.get("panel_hops"), 0) or 0) >= 1 else [status_got(hooks, "switched", "panel_hops")],
                  status_got(hooks, "panel_hops", "reads"))
        else:
            check(STATUS_RULE if rule == "panels" else STATUS_MIXED, status_rule_problems(launch, rule),
                  "; ".join("%s: %s" % (r.get("step", "-"), r.get("pill_on", r.get("active", "-"))) for r in launch.status_rules))
            hidden = lines.get("status_hide")
            check(STATUS_HIDE, [] if hidden is not None and hidden.get("shown") == "0" else
                  [status_got(hidden, "shown_before", "shown")], "shown=0")
        check(STATUS_QUIT, status_quit_problems(launch), status_got(lines.get("status_quit"), "unregistered", "late_fires"))
    check(STATUS_EXIT, status_exit_problems(launch, provider), status_got(launch.status_exit, "unregistered", "calls"))
    check(STATUS_REAL_QUIT, status_real_quit_problems(launch),
          "stops=%s, then %s at exit" % ((lines.get("status_quit") or {}).get("stops", "-"),
                                         (launch.status_exit or {}).get("stops", "-")))
    checks.append((STATUS_QUIT_CLEAN, launch.done.get("quit") == "clean", "quit=%s" % launch.done.get("quit", "-")))
    checks.append((STATUS_PLAYED, launch.guard_stops == 0 and trial.end_fields.get("guard_stops") == "0",
                   "%d guard stops, the trial's guard_stops=%s" % (launch.guard_stops,
                                                                  trial.end_fields.get("guard_stops", "-"))))
    return checks


def status_failures(launch):
    return [what for what, passed, _ in status_checks(launch) if not passed]


def status_verdict_of(launch, checks=None):
    """A status launch's verdict from its checks: pass, or fail and which; for a negative control, "control ok, failed as
    expected: " and its checks when exactly its STATUS_FAULT_FAILS failed, else "fail: control wrong: " and the difference."""
    failed = [what for what, passed, _ in (status_checks(launch) if checks is None else checks) if not passed]
    fault = status_fault_of(launch)
    if fault is None:
        return "pass" if not failed else "fail: " + "; ".join(failed)
    expected = STATUS_FAULT_FAILS.get(fault)
    if expected is None:
        return "fail: status_fault %s is no negative control this report knows (%s)" % (fault,
                                                                                       ", ".join(sorted(STATUS_FAULT_FAILS)))
    extra = [what for what in failed if what not in expected]
    missing = [what for what in expected if what not in failed]
    if not extra and not missing:
        return "%s, failed as expected: %s" % (STATUS_CONTROL_OK, "; ".join(expected))
    return "fail: control wrong: " + " | ".join((["also failed: " + "; ".join(extra)] if extra else []) +
                                                (["expected to fail but passed: " + "; ".join(missing)] if missing else []))


def status_passed(verdict):
    """Whether a status verdict passes: a plain launch's pass, or a negative control that failed as expected."""
    return verdict == "pass" or verdict.startswith(STATUS_CONTROL_OK + ", ")


def status_verdict(folder):
    """One status launch: pass, or fail and which checks; a negative control, whether it failed exactly as expected."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    if status_trial_of(launch) is None:
        return "fail: no status trial in this launch"
    return status_verdict_of(launch)


def status_launches(launches):
    return [l for l in launches if status_trial_of(l) is not None]


def status_lines_of(launches):
    """The status launches' checks, or nothing for a label with none."""
    taken = status_launches(launches)
    if not taken:
        return []
    lines = ["## Status line", "",
             "The status line host (p9s-design S6, \"Status line\" in docs/OPEN_PATH_PROBE.md): the probe's own provider's line "
             "in the pill, the storm read and drawn within its bounds, the popover, the panel rule, the stop with the run loop "
             "running (C4); with no provider, nothing at all (D3, C7). The images are in each launch's folder and show the "
             "list: look, don't publish.", ""]
    for launch in taken:
        checks = status_checks(launch)
        verdict = status_verdict_of(launch, checks)
        fault = status_fault_of(launch)
        expected = STATUS_FAULT_FAILS.get(fault, ()) if fault else ()
        if fault:
            head = "%s, status_fault %s (a negative control: it must fail exactly the checks marked expected): %s." % (
                launch.describe(), fault, verdict)
        else:
            head = "%s: %s." % (launch.describe(), "pass" if status_passed(verdict) else "FAIL")
        lines.extend([head, "", "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            if what in expected:
                result = "pass, expected to FAIL" if passed else "FAIL, expected"
            else:
                result = "pass" if passed else "FAIL"
            lines.append("| %s | %s | %s |" % (what, result, evidence))
        lines.append("")
    return lines


def status_flags(launches):
    """A failing status launch's checks; for a negative control, whose failure is what it shows, only a wrong set."""
    flags = []
    for launch in status_launches(launches):
        fault = status_fault_of(launch)
        if fault:
            verdict = status_verdict_of(launch)
            if not status_passed(verdict):
                flags.append("status line, %s: the %s control, %s" % (launch.describe(), fault, verdict[len("fail: "):]))
            continue
        flags.extend("status line, %s: %s" % (launch.describe(), what) for what in status_failures(launch))
    return flags


# Decorated rows (p9s-design S7 G1, C9; measure_open_path.sh --decorated, "Decorated rows" in docs/OPEN_PATH_PROBE.md): one
# launch with the probe's own decorator registered (SPL_PROBE_DECORATOR=1), which marks every track it's asked about with an
# icon. Each of the plan's steps sets a style through the config overlay, and its "# decorated_step" line counts, among the
# track rows wholly in view: rows; slots, those whose icon place (List's gutter column, Rows' slot left of the length's gap)
# is in view; decorated, those with an icon; inked, those whose place isn't one colour in the render; stray, places with ink
# and no icon. Every track row in view must have its place, its icon and ink there, in every step, and no place stray ink:
# list is the control (List's gutter, from before 2.0), rows is G1. S8 (G2): the same line counts the groups the render's draw
# asked to be prepared (group_asks), the detected groups the rows in view meet (groups) and those the rows in view and 32 each
# way meet (reach), asks outside that reach, groups in reach not asked, and groups in view with a badge (badged). A step the
# plan marks "groups" (list3, header style 3, which has no header rows) must ask for exactly its reach and each group in view
# must have its badge: groups asked for only where visible.
DECORATED_GUTTER = "16"  # the controller's gutter with a provider
DECORATED_STEP_WHAT = {
    "list": "List, the control: every track row in view has its icon in the gutter column",
    "rows": "Rows: every track row in view draws the decorator's icon in its slot left of the length (G1)",
    "list3": "List, header style 3: every track row in view has its icon in the gutter column",
}
DECORATED_GROUPS_WHAT = {
    "list3": "List, header style 3: groups asked for only where visible, every one in reach, each badge in view answered (G2)",
}
DECORATED_PROVIDER = "The probe's decorator was registered and the panel took its 16 pt gutter (SPL_PROBE_DECORATOR=1)"
DECORATED_SETTLE = "The launch settled before the first step"
DECORATED_STEPS = "Every step of the plan ran, drew in its style and settled with its decorations in view answered"
DECORATED_QUIT_CLEAN = "The launch quit clean"
DECORATED_PLAYED = "Nothing played: no guard stop"


def decorated_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "decorated"), None)


def decorated_plan_steps(launch, trial):
    """The plan's steps, each a dict with a name and its settings."""
    steps = plan_trial(launch, trial).get("steps")
    return [step for step in steps if isinstance(step, dict)] if isinstance(steps, list) else []


def decorated_got(record, *keys):
    if record is None:
        return "no line"
    return " ".join("%s=%s" % (key, record.get(key, "-")) for key in keys)


def decorated_step_what(name):
    return DECORATED_STEP_WHAT.get(name, "%s: every track row in view has its icon where the style draws it" % name)


def decorated_groups_what(name):
    return DECORATED_GROUPS_WHAT.get(
        name, "%s: groups asked for only where visible, every one in reach, each badge in view answered" % name)


def decorated_group_problems(step):
    """What a "groups" step's line says is wrong: no group in view, the draw asking for other than exactly the groups the rows
    in view and the overscan meet, or a group in view with no badge."""
    if step is None:
        return ["no decorated_step line"]
    if "group_asks" not in step:
        return ["no group counts on the line (a build from before S8)"]
    problems = []
    if (to_int(step.get("groups"), 0) or 0) <= 0:
        problems.append("groups=%s: no group in view" % step.get("groups", "-"))
    if (to_int(step.get("reach"), 0) or 0) <= 0 or step.get("group_asks") != step.get("reach"):
        problems.append("group_asks=%s of reach=%s" % (step.get("group_asks", "-"), step.get("reach", "-")))
    for key in ("asks_outside", "asks_missing"):
        if step.get(key) != "0":
            problems.append("%s=%s" % (key, step.get(key, "-")))
    if step.get("badged") != step.get("groups"):
        problems.append("badged=%s of groups=%s" % (step.get("badged", "-"), step.get("groups", "-")))
    return problems


def decorated_icon_problems(step):
    """What a step's line says is missing: a track row in view, or for each of them its place, its icon or ink there; or
    stray ink."""
    if step is None:
        return ["no decorated_step line"]
    problems = []
    if (to_int(step.get("rows"), 0) or 0) <= 0:
        problems.append("rows=%s: no track row wholly in view" % step.get("rows", "-"))
    for key in ("slots", "decorated", "inked"):
        if step.get(key) != step.get("rows"):
            problems.append("%s=%s of rows=%s" % (key, step.get(key, "-"), step.get("rows", "-")))
    if step.get("stray") != "0":
        problems.append("stray=%s" % step.get("stray", "-"))
    return problems


def decorated_checks(launch):
    """The decorated launch's checks: (what, passed, what it rests on)."""
    trial = decorated_trial_of(launch)
    if trial is None:
        return [("The decorated trial ran", False, "no decorated trial in this launch")]
    status = trial.end_fields.get("status")
    checks = [("The trial ran to its end", status == "ok", "ended %s" % (status or "unfinished"))]
    steps = launch.decorated_steps
    planned = decorated_plan_steps(launch, trial)
    begin = trial.fields
    gutters = sorted(set(step.get("gutter", "-") for step in steps))
    checks.append((DECORATED_PROVIDER,
                   begin.get("provider") == "1" and bool(steps) and
                   all(step.get("gutter") == DECORATED_GUTTER and step.get("decorations") == "1" for step in steps),
                   "provider=%s, gutter %s" % (begin.get("provider", "-"), ", ".join(gutters) or "none")))
    settle = launch.decorated_settle
    checks.append((DECORATED_SETTLE, settle is not None and settle.get("status") == "ok",
                   decorated_got(settle, "status", "waited_ms")))
    problems = []
    if not planned:
        problems.append("the plan's trial has no steps")
    if len(steps) != len(planned):
        problems.append("%d of %d steps" % (len(steps), len(planned)))
    for spec, step in zip(planned, steps):
        name = spec.get("name", "-")
        settings = spec.get("settings") if isinstance(spec.get("settings"), dict) else {}
        asked = settings.get("display_style")
        header = settings.get("header_display_style")
        if step.get("step") != name:
            problems.append("step=%s where the plan has %s" % (step.get("step", "-"), name))
        if asked is not None and step.get("style") != str(asked):
            problems.append("%s: style=%s, asked %s" % (name, step.get("style", "-"), asked))
        if header is not None and step.get("header") != str(header):
            problems.append("%s: header=%s, asked %s" % (name, step.get("header", "-"), header))
        if step.get("settle") != "ok":
            problems.append("%s: settle=%s after %s ms" % (name, step.get("settle", "-"), step.get("waited_ms", "-")))
    checks.append((DECORATED_STEPS, not problems, "; ".join(problems) if problems else "%d steps" % len(steps)))
    for spec in planned:
        name = spec.get("name", "-")
        step = next((s for s in steps if s.get("step") == name), None)
        found = decorated_icon_problems(step)
        checks.append((decorated_step_what(name), not found,
                       "; ".join(found) if found else decorated_got(step, "rows", "inked", "stray")))
        if spec.get("groups"):
            found = decorated_group_problems(step)
            checks.append((decorated_groups_what(name), not found,
                           "; ".join(found) if found else decorated_got(step, "groups", "reach", "group_asks",
                                                                        "asks_outside", "asks_missing", "badged")))
    checks.append((DECORATED_QUIT_CLEAN, launch.done.get("quit") == "clean", "quit=%s" % launch.done.get("quit", "-")))
    checks.append((DECORATED_PLAYED, launch.guard_stops == 0, "%d guard stops" % launch.guard_stops))
    return checks


def decorated_failures(launch):
    return [what for what, passed, _ in decorated_checks(launch) if not passed]


def decorated_verdict(folder):
    """One decorated launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    if decorated_trial_of(launch) is None:
        return "fail: no decorated trial in this launch"
    failed = decorated_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def decorated_launches(launches):
    return [l for l in launches if decorated_trial_of(l) is not None]


def decorated_lines(launches):
    """The decorated launches' checks, or nothing for a label with none."""
    taken = decorated_launches(launches)
    if not taken:
        return []
    lines = ["## Decorated rows", "",
             "A decorator provider's row icons and group badges where each style draws them (p9s-design S7 G1, S8 G2, C9, "
             "\"Decorated rows\" in docs/OPEN_PATH_PROBE.md): the probe's own decorator, then List (the control), Rows and "
             "List with header style 3 through the config overlay, each track row and group in view read from a render. "
             "The renders are in each launch's folder and show the list: look, don't publish.", ""]
    for launch in taken:
        checks = decorated_checks(launch)
        failed = [what for what, passed, _ in checks if not passed]
        lines.extend(["%s: %s." % (launch.describe(), "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


def decorated_flags(launches):
    """A failing decorated launch's checks."""
    flags = []
    for launch in decorated_launches(launches):
        flags.extend("decorated rows, %s: %s" % (launch.describe(), what) for what in decorated_failures(launch))
    return flags


# Fields refresh (P9S-F; measure_open_path.sh --fields, "Fields refresh" in docs/OPEN_PATH_PROBE.md): one launch with the
# probe's own field provider registered (SPL_PROBE_FIELDS=1), whose fields trial puts %spl_probe_field% in the group header
# and refreshes rows as Intake does. Each "# fields_round" holds a round's numbers and whether the headers of its watched rows,
# read from the view's model, showed the round's value within the cap (updated); "# fields_c10" step=back the same for C10's
# switch back. The verdict judges correctness only; the numbers go in the section's tables and are never judged.
FIELDS_RAN = "The trial ran to its end"
FIELDS_PROVIDER = "The probe's field provider was registered (SPL_PROBE_FIELDS=1)"
FIELDS_PLANNED = "Every round and storm round of the plan ran"
FIELDS_ROUNDS = "Every round's headers showed its new value within the cap"
FIELDS_STORM = "Every storm round's headers showed its new value within the cap"
FIELDS_C10 = "C10: refreshed while another list was on screen, the switch back's headers showed the new value"
FIELDS_MAIN = "Nothing of SimPlaylist's main-thread work was marked off main"
FIELDS_QUIT_CLEAN = "The launch quit clean"
FIELDS_PLAYED = "Nothing played: no guard stop"


def fields_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "fields"), None)


def fields_plan_counts(launch, trial):
    """How many rounds and storm rounds the plan asks for."""
    spec = plan_trial(launch, trial)
    rounds = spec.get("rounds")
    storm = spec.get("storm")
    planned = len(rounds) if isinstance(rounds, list) else 0
    storm_rounds = storm.get("rounds") if isinstance(storm, dict) else 0
    return planned, storm_rounds if isinstance(storm_rounds, int) and storm_rounds > 0 else 0


def fields_phase(launch, phase):
    return [r for r in launch.fields_rounds if r.get("phase") == phase]


def fields_round_name(record):
    return "%s %s (k=%s %s)" % ("storm round" if record.get("phase") == "storm" else "round", record.get("round", "-"),
                                record.get("k", "-"), record.get("layout", "-"))


def fields_updated_check(records, what):
    """Whether every one of these rounds showed its value: (passed, what it rests on)."""
    if not records:
        return False, "no %s" % what
    stale = [r for r in records if r.get("updated") != "1"]
    if not stale:
        return True, "%d of %d updated" % (len(records), len(records))
    return False, "; ".join("%s: updated=%s quiet=%s" % (fields_round_name(r), r.get("updated", "-"), r.get("quiet", "-"))
                            for r in stale)


def fields_checks(launch):
    """The fields launch's checks: (what, passed, what it rests on)."""
    trial = fields_trial_of(launch)
    if trial is None:
        return [("The fields trial ran", False, "no fields trial in this launch")]
    status = trial.end_fields.get("status")
    checks = [(FIELDS_RAN, status == "ok", "ended %s" % (status or "unfinished"))]
    checks.append((FIELDS_PROVIDER, trial.fields.get("provider") == "1", "provider=%s" % trial.fields.get("provider", "-")))
    planned, storm = fields_plan_counts(launch, trial)
    rounds, storms = fields_phase(launch, "round"), fields_phase(launch, "storm")
    problems = []
    if planned == 0:
        problems.append("the plan has no rounds")
    if len(rounds) != planned:
        problems.append("%d of %d rounds" % (len(rounds), planned))
    if len(storms) != storm:
        problems.append("%d of %d storm rounds" % (len(storms), storm))
    problems.extend("the probe left out: %s" % " ".join("%s=%s" % kv for kv in sorted(e.items())) for e in launch.fields_errors)
    checks.append((FIELDS_PLANNED, not problems,
                   "; ".join(problems) if problems else "%d rounds, %d storm rounds" % (len(rounds), len(storms))))
    passed, evidence = fields_updated_check(rounds, "round")
    checks.append((FIELDS_ROUNDS, passed, evidence))
    if storm or storms:
        passed, evidence = fields_updated_check(storms, "storm round")
        checks.append((FIELDS_STORM, passed, evidence))
    back = launch.fields_c10.get("back")
    if back is None:
        away = launch.fields_c10.get("away") or {}
        checks.append((FIELDS_C10, False, "no switch back%s" % (": skipped=" + away["skipped"] if "skipped" in away else "")))
    else:
        checks.append((FIELDS_C10, back.get("updated") == "1",
                       " ".join("%s=%s" % (key, back.get(key, "-"))
                                for key in ("updated", "latency_ms", "freshness", "completion", "validated", "quiet"))))
    marked = [(fields_round_name(r), r.get("off_main")) for r in launch.fields_rounds]
    marked += [("C10 " + step, launch.fields_c10[step].get("off_main")) for step in ("refresh", "back")
               if step in launch.fields_c10]
    off = [(name, value) for name, value in marked if value != "0"]
    checks.append((FIELDS_MAIN, bool(marked) and not off,
                   "; ".join("%s: off_main=%s" % (name, value or "-") for name, value in off) if off
                   else "off_main=0 in %d lines" % len(marked)))
    checks.append((FIELDS_QUIT_CLEAN, launch.done.get("quit") == "clean", "quit=%s" % launch.done.get("quit", "-")))
    checks.append((FIELDS_PLAYED, launch.guard_stops == 0, "%d guard stops" % launch.guard_stops))
    return checks


def fields_failures(launch):
    return [what for what, passed, _ in fields_checks(launch) if not passed]


def fields_verdict(folder):
    """One fields launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    if fields_trial_of(launch) is None:
        return "fail: no fields trial in this launch"
    failed = fields_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def fields_launches(launches):
    return [l for l in launches if fields_trial_of(l) is not None]


def fields_cell(record, key):
    value = record.get(key, "-")
    return value if value not in ("", None) else "-"


def fields_reread_ms(record):
    """The re-read's time: the inline span's on main when that's all it read, span_bg and val_bg's off main otherwise."""
    if record.get("reread") == "inline":
        return fields_cell(record, "inline_ms")
    if record.get("reread") in ("none", None):
        return "-"
    return fields_cell(record, "reread_ms")


def fields_tracks(record):
    main, bg = to_int(record.get("main_tracks"), 0) or 0, to_int(record.get("bg_tracks"), 0) or 0
    if main and bg:
        return "%d + %d off main" % (main, bg)
    if bg:
        return "%d off main" % bg
    return "%d" % main


FIELDS_TABLE_HEAD = ["| Round | K | Layout | Up | Main ms | Callback | Flush | Lookup answer | Landing | Lookup ms (found) | "
                     "Re-read | Tracks | Re-read ms | Refresh ms | Latency ms | Updated |",
                     "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]


def fields_table_row(record):
    return "| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s (%s) | %s | %s | %s | %s | %s | %s |" % (
        fields_cell(record, "round"), fields_cell(record, "k"), fields_cell(record, "layout"), fields_cell(record, "up"),
        fields_cell(record, "main_ms"), fields_cell(record, "cb_ms"), fields_cell(record, "flush_ms"),
        fields_cell(record, "find_hop_ms"), fields_cell(record, "land_ms"), fields_cell(record, "lookup_ms"),
        fields_cell(record, "found"), fields_cell(record, "reread"), fields_tracks(record), fields_reread_ms(record),
        fields_cell(record, "refresh_ms"), fields_cell(record, "latency_ms"),
        "yes" if record.get("updated") == "1" else "FAIL")


def fields_p50_max(records, key):
    values = [v for v in (to_float(r.get(key)) for r in records) if v is not None]
    if not values:
        return "-"
    return "p50 %.2f, max %.2f" % (statistics.median(values), max(values))


def fields_storm_line(storms):
    """The storm's p50 and max of each number, over its rounds."""
    updated = sum(1 for r in storms if r.get("updated") == "1")
    reread = [dict(r, _reread_ms=fields_reread_ms(r)) for r in storms]
    return ("Storm over %d rounds: main ms %s; lookup ms %s; re-read ms %s; latency ms %s; updated %d of %d."
            % (len(storms), fields_p50_max(storms, "main_ms"), fields_p50_max(storms, "lookup_ms"),
               fields_p50_max(reread, "_reread_ms"), fields_p50_max(storms, "latency_ms"), updated, len(storms)))


def fields_c10_line(launch):
    away, refresh, back = (launch.fields_c10.get(step) for step in ("away", "refresh", "back"))
    if back is None:
        return "C10: no switch back%s." % (" (skipped=%s)" % away["skipped"] if away and "skipped" in away else "")
    parts = ["C10: %s rows of the 10k fixture, %s of them in the 50k fixture too"
             % (fields_cell(away or {}, "rows"), fields_cell(away or {}, "shared"))]
    if refresh:
        parts.append("refreshed with the 50k fixture on screen (lookups %s, found %s, main ms %s)"
                     % (fields_cell(refresh, "lookups"), fields_cell(refresh, "found"), fields_cell(refresh, "main_ms")))
    parts.append("then the 10k fixture again: cache hit %s, entry %s, completed by %s, a validation %s"
                 % (fields_cell(back, "hit"), fields_cell(back, "freshness"), fields_cell(back, "completion"),
                    "ran" if back.get("validated") == "1" else "didn't run"))
    parts.append("headers %s after %s ms (main ms %s, re-read %s, %s tracks off main)"
                 % ("showed the new value" if back.get("updated") == "1" else "did NOT show the new value",
                    fields_cell(back, "latency_ms"), fields_cell(back, "main_ms"), fields_cell(back, "reread"),
                    fields_cell(back, "bg_tracks")))
    return "; ".join(parts) + "."


def fields_lines(launches):
    """The fields launches' checks and numbers, or nothing for a label with none."""
    taken = fields_launches(launches)
    if not taken:
        return []
    lines = ["## Fields refresh", "",
             "What a component's title-formatting field refresh costs SimPlaylist (P9S-F, \"Fields refresh\" in "
             "docs/OPEN_PATH_PROBE.md): the probe's own field provider, %spl_probe_field% in the group header, and "
             "dispatch_refresh for the changed tracks alone, on main, at most once a second, as Intake does. The verdict "
             "judges correctness only: the numbers are reported, not judged.", ""]
    for launch in taken:
        checks = fields_checks(launch)
        failed = [what for what, passed, _ in checks if not passed]
        lines.extend(["%s: %s." % (launch.describe(), "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
        ready = launch.fields_ready or {}
        settle = launch.fields_settle or {}
        lines.extend(["Before the rounds: the panel on %s with %s up, %s tracks in %s groups, settled %s after %s ms."
                      % (fields_cell(ready, "shown"), fields_cell(ready, "up"), fields_cell(ready, "count"),
                         fields_cell(ready, "groups"), fields_cell(settle, "status"), fields_cell(settle, "waited_ms")), ""])
        rounds, storms = fields_phase(launch, "round"), fields_phase(launch, "storm")
        if rounds:
            lines.extend(["Rounds, in ms. Main: SimPlaylist's main-thread pieces together, each instant once (its callback, "
                          "the flush, the lookup's answer with an inline span inside it, a job's landing, an open). Lookup: "
                          "off main, with the tracks it found. Re-read ms: the inline span's on main, otherwise the span or "
                          "validation off main, queued to read. Refresh: the host's dispatch_refresh call, every component's "
                          "callbacks in it. Latency: from the refresh to the watched headers in the view's model showing the "
                          "value.", ""])
            lines.extend(FIELDS_TABLE_HEAD)
            lines.extend(fields_table_row(r) for r in rounds)
            lines.append("")
        if storms:
            lines.extend(["Storm, one round a second of scattered rows:", ""])
            lines.extend(FIELDS_TABLE_HEAD)
            lines.extend(fields_table_row(r) for r in storms)
            lines.extend(["", fields_storm_line(storms), ""])
        lines.extend([fields_c10_line(launch), ""])
        put_back = launch.fields_put_back
        if put_back:
            lines.extend(["Put back: %s tracks refreshed with the provider off, the first playlist active again: %s, quiet %s."
                          % (fields_cell(put_back, "handles"), "yes" if put_back.get("active_back") == "1" else "no",
                             fields_cell(put_back, "quiet")), ""])
    return lines


def fields_flags(launches):
    """A failing fields launch's checks."""
    flags = []
    for launch in fields_launches(launches):
        flags.extend("fields refresh, %s: %s" % (launch.describe(), what) for what in fields_failures(launch))
    return flags


# The search census and what a keystroke costs (U1-0; measure_open_path.sh --search, "Search trial" in
# docs/OPEN_PATH_PROBE.md, sections 5.2, 5.5, 6 and 7 of docs/design/2026-11-17-unified-search.md). Each corpus by its name
# in the probe's lines; the thresholds the design's exit and section 7 name.
SEARCH_CORPORA = ("union", "union_sliced", "u10k", "u50k", "f10k", "f50k", "library", "perpl", "planb", "own")
SEARCH_CORPUS_TEXT = {
    "union": "Shape U: a custom index over the snapshot, every playlist's tracks and the library's, deduplicated, built on main "
             "in one go",
    "union_sliced": "Shape U built on main in slices: create_index over no tracks, then add_tracks 4096 tracks a run-loop turn",
    "u10k": "a custom index over the 10k fixture's tracks, Shape U's kind at 10k",
    "u50k": "a custom index over the 50k fixture's tracks, Shape U's kind at 50k",
    "f10k": "the 10k fixture's playlist index",
    "f50k": "the 50k fixture's playlist index",
    "library": "the library index (get_library_index)",
    "perpl": "Shape P: every playlist's index searched in turn, the hits merged",
    "planb": "plan B: test_multi over the snapshot, 4096 tracks a chunk",
    "own": "the own engine (U1-3, S30): SimPlaylist's TextIndex over the snapshot, each track's eight fields folded, built "
           "on the worker",
}
SEARCH_FIT_CORPORA = ("u10k", "u50k", "union")  # the fit's points: custom indexes only, Shape U's kind
SEARCH_ORDERS = ("full_first", "narrow_first")
SEARCH_FIT_N = 100000        # the size the design's targets are at
SEARCH_KEY_MS = 30.0         # section 7: a keystroke's parse and search, p95 at N and at the fit
SEARCH_TOPUP_MS = 25.0       # section 6: a fitted p95 over this designs a top-up trial
SEARCH_BUILD_MS = 1000.0     # the shape rule: the main-safe build path's wall time, with the first search after it
SEARCH_MAIN_MS = 16.0        # a main-safe build: in one go on main, or each slice of a sliced one, within one frame
SEARCH_SNAP_MS = 16.0        # 5.5: Shape U's snapshot on main, at the largest corpus
SEARCH_FLAGSORT_MS = 5.0     # flag_sort on only if it costs less than this at 100k
SEARCH_ABORT_MS = 10.0       # section 7: an abort's latency, p95
SEARCH_SLICE_MS = 16.0       # S30: Local's snapshot, the longest playlist slice a run-loop turn (snap_slice_ms)
SEARCH_OWN_MS = 30.0         # S30: the own engine's keystroke, p95 at N and scaled to 100k
SEARCH_CORE_MS = 600.0       # S30: the core engine, the last key's p95 at N with the debounce, within this
SEARCH_CORE_DEBOUNCE_MS = 150.0  # S30: Local's debounce on the core
SEARCH_MAX_QLEN = 12
SEARCH_INF = float("inf")    # an aborted keystroke's time: past any gate, as its user waited past it


def search_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "search"), None)


def search_records(launch, tag):
    return [fields for name, fields in launch.search_lines if name == tag]


def search_cold(launch):
    trial = search_trial_of(launch)
    return trial.fields.get("cold", "-") if trial else "-"


def search_order(launch):
    """The launch's typing order: full_first or narrow_first, as its trial_begin says."""
    trial = search_trial_of(launch)
    return trial.fields.get("order", "-") if trial else "-"


def search_name(launch):
    return "%s (%s-cold)" % (os.path.basename(launch.folder), search_cold(launch))


def search_status(launch):
    trial = search_trial_of(launch)
    if trial is None:
        return "no search trial"
    return trial.end_fields.get("status") or "unfinished"


def search_settle(launch):
    """How the wait for the launch's own work ended before the trial: ok, timeout, error, or none."""
    records = search_records(launch, "search_settle")
    return records[0].get("status", "-") if records else "none"


def search_percentile(values, share):
    """Nearest rank: the smallest value with at least share of the values at or below it."""
    if not values:
        return None
    ordered = sorted(values)
    return ordered[max(1, int(math.ceil(share * len(ordered)))) - 1]


def search_completed(record):
    return record.get("aborted") == "0" and record.get("err") == "0"


def search_key_ms(record):
    """A search's parse and search together, in ms. Infinite for one aborted, by the next keystroke or before it started,
    as its user waited past it; None for one in error."""
    if record.get("err") != "0":
        return None
    if record.get("aborted") != "0":
        return SEARCH_INF
    parse, search = to_float(record.get("parse_us")), to_float(record.get("search_us"))
    if parse is None or search is None:
        return None
    return (parse + search) / 1000.0


def search_keys(launches, corpus=None, kind="typed", passes=("full",)):
    return [r for launch in launches for r in search_records(launch, "search_key")
            if r.get("kind") == kind and r.get("pass") in passes and (corpus is None or r.get("corpus") == corpus)]


def search_ms_values(records, min_qlen=1):
    values = []
    for record in records:
        if to_int(record.get("qlen"), 0) < min_qlen:
            continue
        ms = search_key_ms(record)
        if ms is not None:
            values.append(ms)
    return values


def search_ms_text(value):
    if value is None:
        return "-"
    return "inf" if value == SEARCH_INF else "%.2f" % value


def search_cell(values):
    """p50 / p95 / max, and how many of the values are aborted keystrokes."""
    if not values:
        return "-"
    aborted = sum(1 for v in values if v == SEARCH_INF)
    return "%s / %s / %s%s" % (search_ms_text(search_percentile(values, 0.5)), search_ms_text(search_percentile(values, 0.95)),
                               search_ms_text(max(values)), " (%d aborted)" % aborted if aborted else "")


def search_corpus_n(launches, corpus):
    """A corpus's size: the largest its builds or keystrokes say."""
    sizes = [to_int(r.get("n")) for launch in launches for tag in ("search_build", "search_key")
             for r in search_records(launch, tag) if r.get("corpus") == corpus]
    sizes = [n for n in sizes if n is not None]
    return max(sizes) if sizes else None


def search_fit(points):
    """Least squares y = a + b n over (n, y) points: (a, b), or None with fewer than two sizes or an infinite y."""
    points = [(n, y) for n, y in points if n is not None and y is not None]
    if any(y == SEARCH_INF for _, y in points) or len(set(n for n, _ in points)) < 2:
        return None
    mean_n = sum(n for n, _ in points) / float(len(points))
    mean_y = sum(y for _, y in points) / float(len(points))
    spread = sum((n - mean_n) ** 2 for n, _ in points)
    slope = sum((n - mean_n) * (y - mean_y) for n, y in points) / spread
    return mean_y - slope * mean_n, slope


def search_fit_at(points, at=SEARCH_FIT_N):
    """The fit's value at a size: infinite when a point is (more of its keystrokes aborted than a p95 allows), None with too
    few points."""
    if any(y == SEARCH_INF for _, y in points):
        return SEARCH_INF
    fit = search_fit(points)
    return None if fit is None else fit[0] + fit[1] * at


def search_key_points(launches):
    """The fit's points: each custom index's size and its full pass's p95, aborted keystrokes infinite."""
    points = []
    for corpus in SEARCH_FIT_CORPORA:
        values = search_ms_values(search_keys(launches, corpus))
        if values:
            points.append((corpus, search_corpus_n(launches, corpus), search_percentile(values, 0.95)))
    return points


def search_narrow(launches, corpus):
    """A corpus's narrowing pass against its full pass, each launch's keystrokes matched by pick and length: how many
    narrowed searches that ran to their end were held against a full one that did, and how many of those found another
    count."""
    compared = differ = 0
    for launch in launches:
        full = {}
        for r in search_records(launch, "search_key"):
            if r.get("corpus") == corpus and r.get("kind") == "typed" and r.get("pass") == "full" and search_completed(r):
                full[(r.get("pick"), r.get("qlen"))] = r.get("hits")
        for r in search_records(launch, "search_key"):
            if (r.get("corpus") != corpus or r.get("kind") != "typed" or r.get("pass") != "narrow" or r.get("subset") != "1" or
                    not search_completed(r)):
                continue
            key = (r.get("pick"), r.get("qlen"))
            if key in full:
                compared += 1
                differ += full[key] != r.get("hits")
    return compared, differ


def search_narrow_order(launches, corpus, order):
    """One typing order's launches, for a corpus: (full p95, narrowed p95, narrowed searches, compared, differ), from the
    second character on, aborted keystrokes infinite. None with no launch in that order."""
    taken = [l for l in launches if search_order(l) == order]
    if not taken:
        return None
    full = search_ms_values(search_keys(taken, corpus), min_qlen=2)
    narrow_records = search_keys(taken, corpus, passes=("narrow",))
    narrowed = search_ms_values(narrow_records, min_qlen=2)
    compared, differ = search_narrow(taken, corpus)
    return (search_percentile(full, 0.95), search_percentile(narrowed, 0.95),
            sum(1 for r in narrow_records if r.get("subset") == "1"), compared, differ)


def search_union_builds(launches):
    """Shape U's cold one-shot builds on main that made an index: (launch, its record), the warm ones and those that failed
    left out."""
    return [(launch, r) for launch in launches for r in search_records(launch, "search_build")
            if r.get("corpus") == "union" and r.get("cold") in ("os", "app") and r.get("ok") == "1" and "build_ms" in r]


def search_warm_builds(launches):
    """Shape U's warm one-shot builds that made an index: (launch, its record)."""
    return [(launch, r) for launch in launches for r in search_records(launch, "search_build")
            if r.get("corpus") == "union" and r.get("cold") == "warm" and r.get("ok") == "1" and "build_ms" in r]


def search_sliced_builds(launches):
    """Shape U's sliced builds that made an index: (launch, its record)."""
    return [(launch, r) for launch in launches for r in search_records(launch, "search_build")
            if r.get("corpus") == "union_sliced" and r.get("ok") == "1"]


def search_slice_longest(record):
    """A sliced build's longest main-thread slice: its longest add_tracks chunk, or the empty create if that took longer;
    None with neither."""
    values = [to_float(record.get(k)) for k in ("chunk_max_ms", "create_ms")]
    values = [v for v in values if v is not None]
    return max(values) if values else None


def search_first_ms(launch, corpus="union"):
    """The launch's first search on a build just made (union, the launch's first; union_sliced, its sliced build's), in ms;
    None for none, or one aborted or in error."""
    for r in search_records(launch, "search_first"):
        if r.get("corpus", "union") == corpus and r.get("aborted") == "0" and r.get("err") == "0":
            return to_float(r.get("ms"))
    return None


def search_cold_figures(launches):
    """Each cold one-shot build with the launch's first search: (cold, build ms, first ms, n); first ms None with no first
    search."""
    return [(r.get("cold"), to_float(r.get("build_ms"), 0.0), search_first_ms(launch), to_int(r.get("n")))
            for launch, r in search_union_builds(launches)]


def search_sliced_figures(launches):
    """Each sliced build: (cold of its launch, longest slice ms, chunk p95 ms, chunks, n, wall ms, first ms on it, record)."""
    return [(search_cold(launch), search_slice_longest(r), to_float(r.get("chunk_p95_ms")), r.get("chunks", "-"),
             to_int(r.get("n")), to_float(r.get("wall_ms")), search_first_ms(launch, "union_sliced"), r)
            for launch, r in search_sliced_builds(launches)]


def search_offmain_where(record):
    """Where an off-main line says the launch was: its step, its chunk, and whether it ended."""
    chunk = record.get("chunk")
    where = "step %s%s" % (record.get("step", "-"), ", chunk %s of %s" % (chunk, record.get("chunks", "-")) if chunk else "")
    return where + (", begun and never ended" if record.get("phase") == "begin" else ", " + record.get("phase", "-"))


def search_offmain_result(folder):
    """The off-main launch's answer, from its folder: state (ok, crashed, unfinished, threw, or the trial's other status; not
    run with no folder), where (its last step), report (the crash report's path, from crashed.txt), its summary line's
    fields (step=all) or None, and its search_offmain records."""
    out = {"state": "not run", "where": "-", "report": "-", "summary": None, "records": [], "folder": folder}
    if not folder:
        return out
    launch = verdict_launch(folder)
    records = search_records(launch, "search_offmain")
    out["records"] = records
    crashed = {}
    path = os.path.join(folder, "crashed.txt")
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            crashed = dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)
    out["summary"] = next((r for r in records if r.get("step") == "all" and r.get("phase") == "done"), None)
    trial = next((t for t in launch.trials if t.fields.get("kind") == "search_offmain"), None)
    status = trial.end_fields.get("status") if trial is not None else None
    out["where"] = search_offmain_where(records[-1]) if records else "no step begun"
    out["report"] = crashed.get("report", "none") if crashed else "-"
    if crashed:
        out["state"] = "crashed"
    elif status == "ok" and out["summary"] is not None and out["summary"].get("search_ok") == "1":
        out["state"] = "ok"
    elif status == "ok":
        out["state"] = "search failed"
    else:
        out["state"] = status or "unfinished"
    return out


def search_offmain_text(result):
    """The off-main row's evidence."""
    state, summary = result["state"], result["summary"]
    if state == "not run":
        return "no off-main launch given (--search-offmain)"
    if state == "ok":
        return "%s chunks of %s tracks at n=%s added off main: chunk max %s ms, p95 %s ms; the empty create on main %s ms; " \
            "the search off main %s ms; wall %s ms from the create to the last chunk" % (
                summary.get("chunks", "-"), summary.get("chunk", "-"), summary.get("n", "-"), summary.get("chunk_max_ms", "-"),
                summary.get("chunk_p95_ms", "-"), summary.get("create_ms", "-"), summary.get("search_ms", "-"),
                summary.get("wall_ms", "-"))
    if state == "crashed":
        return "crashed in %s; crash report: %s. A bugcheck spells its message in the crashing frames (knowledge_base/" \
            "07_DEBUGGING.md, 4.5)" % (result["where"], result["report"])
    return "ended %s, last %s" % (state, result["where"])


def search_flagsort_points(launches):
    """flag_sort's cost against the plain search, by hits: (n, flag_sort's median ms less the plain search's)."""
    points = []
    for launch in launches:
        for r in search_records(launch, "search_sort"):
            n, flagged, plain = to_int(r.get("n")), to_float(r.get("flagsort_ms")), to_float(r.get("plain_ms"))
            if n and flagged is not None and plain is not None and flagged >= 0 and plain >= 0:
                points.append((n, flagged - plain))
    return points


def search_census_all(launches, key):
    """A census field over the launches: the one value they agree on, else None."""
    values = set(r.get(key) for launch in launches for r in search_records(launch, "search_census"))
    return values.pop() if len(values) == 1 else None


def search_per_10k(ms, n):
    """ms per 10k tracks, for projecting to another library's count."""
    return None if ms is None or not n else ms * 10000.0 / n


def search_perpl_build_ms(launches):
    """Shape P's builds, every playlist's index made on main: the longest over the launches, or None with none."""
    builds = [to_float(r.get("build_ms")) for launch in launches for r in search_records(launch, "search_build")
              if r.get("corpus") == "perpl"]
    builds = [ms for ms in builds if ms is not None]
    return max(builds) if builds else None


def search_last_keys(launches, corpus):
    """Each pick's last keystroke in the full pass, per launch: the one with the longest text, never cut off by a next."""
    last = {}
    for at, launch in enumerate(launches):
        for r in search_records(launch, "search_key"):
            if r.get("corpus") != corpus or r.get("kind") != "typed" or r.get("pass") != "full":
                continue
            key = (at, r.get("pick"))
            if key not in last or to_int(r.get("qlen"), 0) > to_int(last[key].get("qlen"), 0):
                last[key] = r
    return list(last.values())


def search_engine_rows(launches):
    """S30's rows: Local's snapshot in slices, each engine against its target, and the default they give."""
    out = []
    slices = [r for launch in launches for r in search_records(launch, "search_snapslice")
              if to_float(r.get("snap_slice_ms")) is not None]
    if not slices:
        out.append(("Local's snapshot in slices", "-", "no search_snapslice line"))
    else:
        worst = max(slices, key=lambda r: to_float(r.get("snap_slice_ms")))
        longest = to_float(worst.get("snap_slice_ms"))
        out.append(("Local's snapshot in slices", "within" if longest <= SEARCH_SLICE_MS else "over",
                    "the longest slice %s ms over %d launch%s, %s turns of up to %s tracks for %s tracks, p95 %s ms; the "
                    "library's get_all_items %s ms for %s tracks, in its own turn (gate %.0f ms a slice)" % (
                        search_ms_text(longest), len(slices), "" if len(slices) == 1 else "es", worst.get("turns", "-"),
                        worst.get("slice", "-"),
                        worst.get("n", "-"), worst.get("slice_p95_ms", "-"), worst.get("lib_items_ms", "-"),
                        worst.get("lib_n", "-"), SEARCH_SLICE_MS)))

    own_values = search_ms_values(search_keys(launches, "own"))
    own_n = search_corpus_n(launches, "own")
    own_p95 = search_percentile(own_values, 0.95)
    own_scaled = None
    if own_p95 is not None and own_n:
        own_scaled = own_p95 if own_p95 == SEARCH_INF else own_p95 * max(1.0, SEARCH_FIT_N / float(own_n))
    builds = [(search_cold(launch), r) for launch in launches for r in search_records(launch, "search_build")
              if r.get("corpus") == "own"]
    built = "; ".join("%s: %s ms, %s bytes" % (cold, r.get("build_ms", "-"), r.get("bytes", "-")) for cold, r in builds) \
        or "none"
    own_meets = own_scaled is not None and own_p95 < SEARCH_OWN_MS and own_scaled < SEARCH_OWN_MS
    if own_p95 is None:
        out.append(("Engine own", "-", "no keystroke on the own corpus; its builds: %s" % built))
    else:
        out.append(("Engine own", "meets" if own_meets else "over",
                    "p95 %s ms at N=%s and %s ms at 100k, scaled by N as a scan is (target < %.0f ms at both); built on "
                    "the worker: %s" % (search_ms_text(own_p95), own_n, search_ms_text(own_scaled), SEARCH_OWN_MS, built)))

    core_corpus = "union" if search_keys(launches, "union") else "union_sliced"
    last = search_last_keys(launches, core_corpus)
    core_p95 = search_percentile(search_ms_values(last), 0.95)
    core_meets = core_p95 is not None and core_p95 + SEARCH_CORE_DEBOUNCE_MS <= SEARCH_CORE_MS
    if core_p95 is None:
        out.append(("Engine core", "-", "no full pass on %s" % core_corpus))
    else:
        out.append(("Engine core", "meets" if core_meets else "over",
                    "the last key's p95 %s ms on %s at N=%s over %d picks, with the %.0f ms debounce %s ms (target within "
                    "%.0f ms)" % (search_ms_text(core_p95), core_corpus, search_corpus_n(launches, core_corpus), len(last),
                                  SEARCH_CORE_DEBOUNCE_MS, search_ms_text(core_p95 + SEARCH_CORE_DEBOUNCE_MS),
                                  SEARCH_CORE_MS)))

    if own_p95 is None:
        default, why = "core", "the own engine wasn't measured"
    elif own_meets and core_meets:
        default, why = "the user decides", "both engines meet their targets"
    elif own_meets:
        default, why = "own", "only the own engine meets its target"
    elif core_meets:
        default, why = "core", "only the core meets its target"
    else:
        default, why = "core", "neither engine meets its target, so the default stays"
    out.append(("Default engine (search_engine)", default, why))
    return out


def search_exit(launches, offmain=None):
    """The exit's verdicts (section 6's U1-0 exit), each (what, verdict, what it rests on). offmain: the off-main launch's
    folder, or None."""
    out = []
    settles = [(l, search_settle(l)) for l in launches]
    out.append(("Settled before the trial", "yes" if settles and all(s == "ok" for _, s in settles) else
                "no: the launch's own work may be in the times", ", ".join("%s: %s" % (os.path.basename(l.folder), s)
                                                                         for l, s in settles)))

    sim, sfm2, libidx = (search_census_all(launches, k) for k in ("sim", "sfm2", "libidx"))
    q1 = sim == "1" and sfm2 == "1" and libidx == "1"
    out.append(("Q1: does the Mac core have the index?", "yes" if q1 else "no" if sim == "0" else "partly or mixed",
                "sim=%s sfm2=%s libidx=%s in every launch" % (sim or "mixed", sfm2 or "mixed", libidx or "mixed")))

    # The build paths (5.5): Shape U is main-safe built in one go on main within a frame, in slices each within one, or
    # with add_tracks off main. On the Mac core 2.26 create_index bugchecks off main, so there's no off-main build at all.
    oneshot = search_cold_figures(launches)
    warm = search_warm_builds(launches)
    oneshot_max = max(build for _, build, _, _ in oneshot) if oneshot else None
    if not oneshot:
        out.append(("Shape U's one-shot build on main", "-", "no cold build that made an index (ok=1)"))
    else:
        longest = max(oneshot, key=lambda f: f[1])
        out.append(("Shape U's one-shot build on main", "within" if oneshot_max <= SEARCH_MAIN_MS else "over",
                    "cold %s at n=%s, %s ms per 10k tracks at the longest; warm %s (gate %.0f ms)" % (
                        ", ".join("%s %.2f ms" % (cold, build) for cold, build, _, _ in oneshot), longest[3],
                        search_ms_text(search_per_10k(longest[1], longest[3])),
                        ", ".join("%s ms" % r.get("build_ms", "-") for _, r in warm) or "none", SEARCH_MAIN_MS)))
    sliced = search_sliced_figures(launches)
    sliced_max = None if not sliced or any(f[1] is None for f in sliced) else max(f[1] for f in sliced)
    if not sliced:
        out.append(("Shape U's sliced build on main", "-", "no sliced build that made an index (ok=1)"))
    else:
        out.append(("Shape U's sliced build on main", "-" if sliced_max is None else "within" if sliced_max <= SEARCH_MAIN_MS
                    else "over", "; ".join(
                        "%s: the longest slice %s ms, chunk p95 %s ms over %s chunks at n=%s, the empty create %s ms; wall %s ms "
                        "and its first search %s ms" % (
                            cold, search_ms_text(longest_slice), search_ms_text(p95), chunks, n, record.get("create_ms", "-"),
                            search_ms_text(wall), search_ms_text(first))
                        for cold, longest_slice, p95, chunks, n, wall, first, record in sliced) +
                    " (gate: the longest slice <= %.0f ms)" % SEARCH_MAIN_MS))
    offmain_result = search_offmain_result(offmain)
    out.append(("add_tracks off main", offmain_result["state"], search_offmain_text(offmain_result)))

    paths = []  # (name, main-safe, its wall time with the first search after it, or None)
    if oneshot:
        paths.append(("the one-shot build on main", oneshot_max <= SEARCH_MAIN_MS,
                      None if any(first is None for _, _, first, _ in oneshot) else
                      max(build + first for _, build, first, _ in oneshot)))
    if sliced:
        paths.append(("the sliced build on main", sliced_max is not None and sliced_max <= SEARCH_MAIN_MS,
                      None if any(f[5] is None or f[6] is None for f in sliced) else max(f[5] + f[6] for f in sliced)))
    if offmain_result["state"] == "ok":
        summary = offmain_result["summary"]
        wall, first = to_float(summary.get("wall_ms")), to_float(summary.get("search_ms"))
        paths.append(("add_tracks off main", True, None if wall is None or first is None else wall + first))
    safe = [p for p in paths if p[1]]
    timed = [p for p in safe if p[2] is not None]

    points = search_key_points(launches)
    fitted = search_fit_at([(n, p95) for _, n, p95 in points])
    shape_corpus = "union" if search_keys(launches, "union") else "union_sliced"
    union_keys = search_ms_values(search_keys(launches, shape_corpus))
    union_p95 = search_percentile(union_keys, 0.95)
    union_n = search_corpus_n(launches, shape_corpus)
    judged = None if union_p95 is None or fitted is None else max(union_p95, fitted)
    perpl_p95 = search_percentile(search_ms_values(search_keys(launches, "perpl")), 0.95)
    best = min(timed, key=lambda p: p[2]) if timed else None
    if sim != "1":
        shape, why = "plan B", "sim=%s: no search_index_manager" % (sim or "mixed")
    elif not union_keys:
        shape, why = "undecided", "no Shape U measured: it takes keystrokes on Shape U's index"
    elif judged is None:
        shape, why = "undecided", "too few custom-index points to fit"
    elif not safe:
        shape, why = "Shape U not main-safe", "no main-safe build path: the one-shot build on main %s ms, the sliced build's " \
            "longest slice %s ms (gate %.0f ms each), add_tracks off main %s; Shape P's p95 %s ms at its N" % (
                search_ms_text(oneshot_max), search_ms_text(sliced_max), SEARCH_MAIN_MS, offmain_result["state"],
                search_ms_text(perpl_p95))
    elif best is None:
        shape, why = "undecided", "a main-safe build path (%s), but no first search after it" % ", ".join(p[0] for p in safe)
    elif best[2] <= SEARCH_BUILD_MS and judged < SEARCH_KEY_MS:
        shape, why = "Shape U", "main-safe by %s: its wall time and the first search %.0f ms at N=%s (<= %.0f ms); p95 %s ms, " \
            "the larger of %s ms measured at N and %s ms at 100k by the fit (< %.0f ms)" % (
                best[0], best[2], union_n, SEARCH_BUILD_MS, search_ms_text(judged), search_ms_text(union_p95),
                search_ms_text(fitted), SEARCH_KEY_MS)
    else:
        # S30: section 6's exit rule ended "else P" without checking P. P now has to meet the same two targets: its builds
        # within SEARCH_BUILD_MS (warm: they ran after the union's, so there is no cold figure) and its p95 under
        # SEARCH_KEY_MS at its N; else the shape is undecided.
        perpl_build = search_perpl_build_ms(launches)
        not_u = "Shape U's best main-safe path, %s: its wall time and the first search %.0f ms at N=%s, and p95 %s ms (%s ms " \
            "at N, %s ms at 100k by the fit): not both within %.0f ms and %.0f ms" % (
                best[0], best[2], union_n, search_ms_text(judged), search_ms_text(union_p95), search_ms_text(fitted),
                SEARCH_BUILD_MS, SEARCH_KEY_MS)
        p_figures = "its p95 %s ms at its N and its builds %s ms, with no cold figure, as they ran after the union's" % (
            search_ms_text(perpl_p95), search_ms_text(perpl_build))
        if perpl_p95 is not None and perpl_p95 < SEARCH_KEY_MS and perpl_build is not None and \
                perpl_build <= SEARCH_BUILD_MS:
            shape, why = "Shape P", "%s; Shape P meets both: %s" % (not_u, p_figures)
        else:
            shape, why = "undecided", "%s; nor does Shape P: %s" % (not_u, p_figures)
    out.append(("Corpus shape", shape, why))

    census = [r for launch in launches for r in search_records(launch, "search_census") if to_float(r.get("snap_ms")) is not None]
    worst = max(census, key=lambda r: to_float(r.get("snap_ms"))) if census else None
    if worst is None:
        out.append(("Shape U's snapshot on main", "-", "no census line with snap_ms"))
    else:
        snap_ms, union_ms = to_float(worst.get("snap_ms")), to_float(worst.get("pl_union_ms"))
        out.append(("Shape U's snapshot on main", "within" if snap_ms <= SEARCH_SNAP_MS else
                    "over: slice the snapshot across run-loop turns, or keep the index with add_tracks / remove_tracks (5.5)",
                    "the longest %s ms over %d launches for %s tracks, %s ms per 10k tracks; of it the playlists' union %s ms "
                    "for %s tracks, %s ms per 10k (gate %.0f ms)" % (
                        search_ms_text(snap_ms), len(census), worst.get("snap", "-"),
                        search_ms_text(search_per_10k(snap_ms, to_int(worst.get("snap")))), search_ms_text(union_ms),
                        worst.get("pl_union", "-"), search_ms_text(search_per_10k(union_ms, to_int(worst.get("pl_union")))),
                        SEARCH_SNAP_MS)))

    flag_points = search_flagsort_points(launches)
    flag_cost = search_fit_at(flag_points)
    sorts = [r for launch in launches for r in search_records(launch, "search_sort") if "n" in r]
    keys_same = sum(1 for r in sorts if r.get("same_keys") == "1")
    order_same = sum(1 for r in sorts if r.get("same_order") == "1")
    cheap = flag_cost is not None and flag_cost < SEARCH_FLAGSORT_MS
    ordered = bool(sorts) and keys_same == len(sorts)
    out.append(("flag_sort's cost", "-" if flag_cost is None else "under %.0f ms" % SEARCH_FLAGSORT_MS if cheap else "over",
                "too few sort points to fit" if flag_cost is None else
                "%.2f ms over the plain search at 100k by the fit, each point a median of %d after a warm-up search" % (
                    flag_cost, max([to_int(r.get("reps"), 1) for r in sorts] or [1]))))
    out.append(("flag_sort's order", "the pattern's" if ordered else "-" if not sorts else "not the pattern's",
                "same keys in %d of %d records, track for track in %d" % (keys_same, len(sorts), order_same)))
    out.append(("flag_sort", "on" if cheap and ordered else "off", "on when its cost is under %.0f ms and its order is the "
                "pattern's" % SEARCH_FLAGSORT_MS))

    corpus = "perpl" if shape == "Shape P" else "planb" if shape == "plan B" else "union"
    full_p95 = search_percentile(search_ms_values(search_keys(launches, corpus), min_qlen=2), 0.95)
    slow = judged if corpus == "union" else full_p95
    orders = [(order, search_narrow_order(launches, corpus, order)) for order in SEARCH_ORDERS]
    orders = [(order, figures) for order, figures in orders if figures is not None]
    gains = [(order, f[1] is not None and f[0] is not None and f[1] < f[0] and f[4] == 0) for order, f in orders]
    measured = "; ".join("%s: full %s ms, narrowed %s ms, %d of %d counts differ" % (
        order, search_ms_text(f[0]), search_ms_text(f[1]), f[4], f[3]) for order, f in orders) or "no launch"
    if corpus == "perpl":
        narrowing, why = "off", "Shape P has no narrowing pass"
    elif slow is None or full_p95 is None:
        narrowing, why = "off", "no full pass to judge"
    elif slow <= SEARCH_KEY_MS:
        narrowing, why = "off", "the full search's p95 %s ms is within %.0f ms" % (search_ms_text(slow), SEARCH_KEY_MS)
    elif len(orders) < len(SEARCH_ORDERS):
        narrowing, why = "off", "a gain counts only when both typing orders show it; measured in %s" % measured
    elif all(gain for _, gain in gains):
        narrowing, why = "on", "the full search's p95 %s ms is over %.0f ms, and both orders gain: %s" % (
            search_ms_text(slow), SEARCH_KEY_MS, measured)
    else:
        narrowing, why = "off", "the orders don't both gain: %s" % measured
    out.append(("Narrowing (%s)" % corpus, narrowing, why))

    if shape == "Shape U":
        debounce_ms, at = judged, "the larger of N's and the fit's at 100k"
    elif shape == "Shape P":
        debounce_ms, at = perpl_p95, "at its N"
    elif shape == "plan B":
        debounce_ms, at = search_percentile(search_ms_values(search_keys(launches, "planb")), 0.95), "at its N"
    else:
        debounce_ms, at = None, ""
    out.append(("Debounce", "-" if debounce_ms is None else ("0" if debounce_ms <= SEARCH_KEY_MS else "100-150 ms"),
                "the shape is undecided" if shape == "undecided" else "no shape picked: Shape U isn't main-safe"
                if shape == "Shape U not main-safe" else "the picked shape's p95 %s ms, %s" % (search_ms_text(debounce_ms), at)))

    out.extend(search_engine_rows(launches))

    bare = [r for launch in launches for r in search_records(launch, "search_bare") if "same" in r]
    same = sum(1 for r in bare if r.get("same") == "1")
    wider = sum(1 for r in bare if r.get("same") == "0" and to_int(r.get("word_hits"), 0) > to_int(r.get("fields_hits"), 0))
    narrower = sum(1 for r in bare if r.get("same") == "0" and to_int(r.get("word_hits"), 0) < to_int(r.get("fields_hits"), 0))
    unread = sum(1 for r in bare if r.get("same") not in ("0", "1"))
    out.append(("Bare words (single words only)", "-" if not bare else "same as the three fields' HAS" if same == len(bare) else
                "not the three fields' HAS", "%d words: the same tracks in %d, more in %d, fewer in %d, unparsed in %d" % (
                    len(bare), same, wider, narrower, unread)))

    quotes = [r for launch in launches for r in search_records(launch, "search_quote") if "rule" in r]
    control = [r for r in quotes if r.get("rule") == "control"]
    quoted = [r for r in quotes if r.get("rule") == "quoted_plain"]
    rules = sorted(set(r.get("rule") for r in quotes if r.get("rule") not in ("control", "quoted_plain")))
    passing = [rule for rule in rules if all(r.get("ok") == "1" for r in quotes if r.get("rule") == rule)]
    if not control or not all(r.get("ok") == "1" for r in control):
        quote, why = "unanswered", "the unquoted control didn't match its own album alone, so the test didn't see the info given"
    elif not quoted or not all(r.get("ok") == "1" for r in quoted):
        quote, why = "none", "the plain album in quotes missed while the unquoted control matched: a quoted value isn't taken"
    else:
        quote, why = ", ".join(passing) if passing else "none", "rules passing in every launch, of %s; artistQuery takes the " \
            "same rule, untested" % ", ".join(rules)
    out.append(("Quoting through an album query", quote, why))

    edits = [r for launch in launches for r in search_records(launch, "search_tagedit") if r.get("status") == "ok"]
    if not edits:
        tag, why = "unanswered", "no tag-edit check ended ok"
    else:
        seen = all(r.get("seen") == "1" and r.get("stale") == "0" for r in edits)
        live = all(r.get("live") == "1" and r.get("fresh") == "1" for r in edits)
        tag = "a custom index sees a tag edit" if seen else "a custom index keeps the old info"
        why = "%d launches: seen %s, stale %s; the metadb and a fresh index had the edit: %s" % (
            len(edits), ",".join(r.get("seen", "-") for r in edits), ",".join(r.get("stale", "-") for r in edits),
            "yes" if live else "no, so the check says little")
    out.append(("Tag edit", tag, why))

    latencies = [to_float(r.get("latency_us")) / 1000.0 for launch in launches for r in search_records(launch, "search_abort")
                 if r.get("ended") == "aborted" and to_float(r.get("latency_us")) is not None]
    abort_p95 = search_percentile(latencies, 0.95)
    out.append(("Abort latency", "-" if abort_p95 is None else "within" if abort_p95 < SEARCH_ABORT_MS else "over",
                "p95 %s ms over %d aborted searches (target < %.0f ms)" % (search_ms_text(abort_p95), len(latencies),
                                                                           SEARCH_ABORT_MS)))

    census_states = [launch.done.get("census", "unknown") for launch in launches]
    out.append(("Census", "untouched" if census_states and all(c == "untouched" for c in census_states) else "see the launches",
                ", ".join("%s: %s" % (os.path.basename(l.folder), l.done.get("census", "unknown")) for l in launches)))
    return out


def search_report(folders, offmain=None):
    """The search launches' report, markdown, and whether every search launch settled and its trial ended ok. offmain: the
    off-main launch's folder, or None; what it came to is an answer either way, never a failure."""
    launches = []
    for folder in folders:
        launch = verdict_launch(folder)
        launch.done = read_done(folder)
        launches.append(launch)
    lines = ["# Search census and keystroke cost (U1-0)", "",
             "Launches: %s. Times in ms. Only the lengths of the text typed and the picks' numbers are in the events: no text, "
             "and no hash of it." % ", ".join(search_name(l) for l in launches), ""]
    ended = [(l, search_status(l)) for l in launches]
    settled = [(l, search_settle(l)) for l in launches]
    lines.extend(["Trials: %s. Settled before the trial: %s." % (
        ", ".join("%s %s" % (os.path.basename(l.folder), status) for l, status in ended),
        ", ".join("%s %s" % (os.path.basename(l.folder), status) for l, status in settled)), ""])
    lines.extend(["The off-main launch: %s." % (os.path.basename(offmain) if offmain else "none given"), ""])

    lines.extend(["## Census", "", "| Launch | sim | sfm2 | sfm3 | lm4 | lib enabled | lib init | lib count | apm2 | mdb2 | "
                  "libidx | libidx ms | playlists |", "|---|" + "---|" * 12])
    for launch in launches:
        for r in search_records(launch, "search_census"):
            lines.append("| %s | %s |" % (search_name(launch), " | ".join(r.get(k, "-") for k in (
                "sim", "sfm2", "sfm3", "lm4", "lib_enabled", "lib_init", "lib_count", "apm2", "mdb2", "libidx", "libidx_ms",
                "playlists"))))
    lines.extend(["", "The library is the sandbox's, %s tracks: it can't speak for scale (S28). The snapshot's ms per 10k "
                  "tracks below project it to the daily library's count." % (search_census_all(launches, "lib_count") or
                                                                             "a mixed count of"), ""])
    lines.extend(["Shape U's snapshot on main, timed whole (5.5): the library's items, the playlists' union, the two merged.",
                  "", "| Launch | Library items ms | pl_union | pl_union ms | Per 10k | Merge ms | Snapshot | Snapshot ms | "
                  "Per 10k | Library added |", "|---|" + "---|" * 9])
    for launch in launches:
        for r in search_records(launch, "search_census"):
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                search_name(launch), r.get("lib_items_ms", "-"), r.get("pl_union", "-"), r.get("pl_union_ms", "-"),
                search_ms_text(search_per_10k(to_float(r.get("pl_union_ms")), to_int(r.get("pl_union")))),
                r.get("merge_ms", "-"), r.get("snap", "-"), r.get("snap_ms", "-"),
                search_ms_text(search_per_10k(to_float(r.get("snap_ms")), to_int(r.get("snap")))), r.get("lib_added", "-")))
    lines.append("")

    lines.extend(["## Builds", "",
                  "Every custom index is built on main (where=main), its build a main-thread stall: on the Mac core 2.26 "
                  "create_index bugchecks off main. Shape U's first build is the launch's cold one (os or app), in one go; "
                  "then a warm one, and the sliced build (union_sliced): create_index over no tracks, then add_tracks 4096 "
                  "tracks a run-loop turn. Its chunk_max_ms and chunk_p95_ms are over the add_tracks slices, create_ms is the "
                  "empty create, and wall_ms runs from the create to the last slice, the turns between included. Every build "
                  "after the cold one comes after the union has touched its tracks (after_union), the sliced build too. The "
                  "active 10k fixture is warm before even the cold build, from the panel's own work at the launch. The own "
                  "engine's TextIndex (own) is no custom index: it is built on the worker (where=worker), as Local builds it.",
                  "", "| Launch | Corpus | n | Build ms | Cold | Where | Also |", "|---|---|---|---|---|---|---|"])
    for launch in launches:
        for r in search_records(launch, "search_build"):
            also = " ".join("%s=%s" % (k, v) for k, v in r.items()
                            if k not in ("index", "corpus", "n", "build_ms", "cold", "where"))
            lines.append("| %s | %s | %s | %s | %s | %s | %s |" % (search_name(launch), r.get("corpus", "-"), r.get("n", "-"),
                                                                 r.get("build_ms", "-"), r.get("cold", "-"),
                                                                 r.get("where", "-"), also or "-"))
    lines.extend(["", "Corpora: " + "; ".join("%s, %s" % (c, SEARCH_CORPUS_TEXT[c]) for c in SEARCH_CORPORA) + ".", ""])

    lines.extend(["## First search", "", "The first search on each of Shape U's builds, its first pick's first character: on "
                  "the one-shot build (union), the launch's first, and on the sliced build (union_sliced).", "",
                  "| Launch | Corpus | app_cold | os_cold | ms | parse us | search us | hits |",
                  "|---|---|---|---|---|---|---|---|"])
    for launch in launches:
        for r in search_records(launch, "search_first"):
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s |" % (
                search_name(launch), r.get("corpus", "union"), r.get("app_cold", "-"), r.get("os_cold", "-"),
                r.get("ms", "-"), r.get("parse_us", "-"), r.get("search_us", "-"), r.get("hits", "-")))
    lines.append("")

    offmain_result = search_offmain_result(offmain)
    lines.extend(["## add_tracks off main", "",
                  "The off-main launch, the run's last, on the same copy: create_index over no tracks on main, add_tracks "
                  "off main 4096 tracks at a time, one search off main, the release on main. Each step's begin line is "
                  "written before it runs, so a launch that crashed says which step it was in.", "",
                  "Outcome: %s. %s." % (offmain_result["state"], search_offmain_text(offmain_result)), ""])
    if offmain_result["records"]:
        lines.extend(["| Step | Phase | Chunk | n | ms |", "|---|---|---|---|---|"])
        for r in offmain_result["records"]:
            if r.get("step") == "all":
                continue
            lines.append("| %s | %s | %s | %s | %s |" % (
                r.get("step", "-"), r.get("phase", "-"),
                "%s of %s" % (r.get("chunk"), r.get("chunks", "-")) if r.get("chunk") else "-", r.get("n", "-"),
                r.get("ms", "-")))
        lines.append("")

    present = [c for c in SEARCH_CORPORA if search_keys(launches, c)]
    lines.extend(["## Keystrokes", "",
                  "The full pass: parse (create_ex) and search together, p50 / p95 / max, by query length in characters, "
                  "the launches pooled. A keystroke aborted, by the next one or before it started, counts as infinite: its "
                  "user waited past it. So a p95 is inf once more than 5% of its keystrokes were aborted.",
                  "", "| qlen | " + " | ".join(present) + " |", "|---|" + "---|" * len(present)])
    for qlen in range(1, SEARCH_MAX_QLEN + 1):
        cells = [search_cell(search_ms_values([r for r in search_keys(launches, c) if to_int(r.get("qlen")) == qlen]))
                 for c in present]
        if any(cell != "-" for cell in cells):
            lines.append("| %d | %s |" % (qlen, " | ".join(cells)))
    lines.append("| all | %s |" % " | ".join(search_cell(search_ms_values(search_keys(launches, c))) for c in present))
    lines.extend(["", "| Corpus | n | Keys | Ran to the end | Aborted, started | Aborted, never started | Errors | p95 | "
                  "p95 queued to done, of those that ran to the end | Fixed queries p95 |", "|---|" + "---|" * 9])
    for corpus in present:
        records = search_keys(launches, corpus)
        values = search_ms_values(records)
        totals = [to_float(r.get("total_us"), 0.0) / 1000.0 for r in records if search_completed(r)]
        syntax = search_ms_values(search_keys(launches, corpus, kind="syntax"))
        lines.append("| %s | %s | %d | %d | %d | %d | %d | %s | %s | %s |" % (
            corpus, search_corpus_n(launches, corpus), len(records), sum(1 for r in records if search_completed(r)),
            sum(1 for r in records if r.get("aborted") == "1" and r.get("started") == "1"),
            sum(1 for r in records if r.get("aborted") == "1" and r.get("started") != "1"),
            sum(1 for r in records if r.get("err") == "1"), search_ms_text(search_percentile(values, 0.95)),
            search_ms_text(search_percentile(totals, 0.95)), search_ms_text(search_percentile(syntax, 0.95))))
    lines.append("")

    lines.extend(["## Narrowing", "",
                  "The narrowing pass searches only the last hits while the text only grows, from the second character on; "
                  "its counts are held against the full pass's for the same pick and length. The OS-cold launch types the "
                  "full pass first and the app-cold one the narrowing pass first: a gain counts only when both orders show "
                  "it. p95s from the second character on, aborted keystrokes infinite.", "",
                  "| Corpus | Order | Full p95 | Narrowed p95 | Narrowed searches | Held against the full pass | Counts differ |",
                  "|---|---|---|---|---|---|---|"])
    for corpus in present:
        if corpus == "perpl":
            continue
        for order in SEARCH_ORDERS:
            figures = search_narrow_order(launches, corpus, order)
            if figures is None:
                continue
            lines.append("| %s | %s | %s | %s | %d | %d | %d |" % (corpus, order, search_ms_text(figures[0]),
                                                                search_ms_text(figures[1]), figures[2], figures[3],
                                                                figures[4]))
    lines.append("")

    points = search_key_points(launches)
    lines.extend(["## The 100k figure", ""])
    fit = search_fit([(n, p95) for _, n, p95 in points])
    if any(p95 == SEARCH_INF for _, _, p95 in points):
        lines.extend(["No fit: a point's p95 is inf, more than 5%% of its keystrokes aborted, so Shape U's kind is over the "
                      "gate at 100k: %s." % ", ".join("%s n=%s p95 %s" % (c, n, search_ms_text(p)) for c, n, p in points), ""])
    elif fit is None:
        lines.extend(["Too few points to fit: %s." % (", ".join("%s n=%s p95 %s" % (c, n, search_ms_text(p))
                                                                for c, n, p in points) or "none"), ""])
    else:
        at = fit[0] + fit[1] * SEARCH_FIT_N
        lines.extend(["A linear fit, not a measurement, and no synthetic metadb top-up, over the custom indexes only "
                      "(Shape U's kind): p95 = %.3f + %.6f n over %s. At 100k: %.2f ms%s." % (
                          fit[0], fit[1], ", ".join("%s (n=%s, %.2f ms)" % p for p in points), at,
                          "; over %.0f ms, so a top-up trial is designed now (section 6)" % SEARCH_TOPUP_MS
                          if at > SEARCH_TOPUP_MS else ""), ""])
    figures = search_cold_figures(launches)
    if figures:
        lines.extend(["Shape U's cold one-shot builds on main, with the launch's first search: %s. Scaled to 100k in "
                      "proportion, for scale only: %s." % (
                          ", ".join("%s %.2f + %s ms at n=%s" % (cold, build, search_ms_text(first), n)
                                    for cold, build, first, n in figures),
                          ", ".join("%.0f ms" % ((build + (first or 0.0)) * SEARCH_FIT_N / max(1, n or 1))
                                    for _, build, first, n in figures)), ""])

    lines.extend(["## flag_sort", "",
                  "Every track of each fixture's custom index (the kind the provider would sort on), after one untimed "
                  "warm-up search: ALL plain and ALL SORT BY the library selection pattern with flag_sort, each run %s times, "
                  "alternating which goes first, their medians; then once each, ALL with flag_sort and no SORT BY, and the "
                  "plain hits sorted by the pattern (sort_by_format_v2). Same order: flag_sort's against the pattern sort's, "
                  "track for track; same keys: by the pattern's text, ties aside. No SORT BY: what order flag_sort gives a "
                  "query with none." % (max([to_int(r.get("reps"), 1) for l in launches for r in search_records(l, "search_sort")]
                                            or [1])), "",
                  "| Launch | Corpus | n | Plain | flag_sort, SORT BY | Plain runs | flag_sort runs | flag_sort, none | "
                  "Pattern sort | Same order | Same keys | Explicit | No SORT BY's order | Error |", "|---|" + "---|" * 13])
    for launch in launches:
        for r in search_records(launch, "search_sort"):
            lines.append("| %s | %s |" % (search_name(launch), " | ".join(r.get(k, "-") for k in (
                "corpus", "n", "plain_ms", "flagsort_ms", "plain_runs", "flagsort_runs", "implicit_ms", "pattern_ms",
                "same_order", "same_keys", "explicit", "implicit", "err"))))
    flag_points = search_flagsort_points(launches)
    if flag_points:
        lines.extend(["", "flag_sort's cost over the plain search: %s; at 100k by a linear fit: %s ms." % (
            ", ".join("%.2f ms at n=%d" % (cost, n) for n, cost in flag_points),
            search_ms_text(search_fit_at(flag_points)))])
    lines.append("")

    lines.extend(["## Bare words", "",
                  "Each pick's first word alone, against \"%artist% %album% %title%\" HAS it, by the tracks each finds. "
                  "Single words only: what a bare text of two words does isn't tested. No pick's first word is a query "
                  "keyword: the picks pass those over.", "",
                  "| Launch | Corpus | Pick | qlen | Word's hits | The fields' hits | Same |", "|---|---|---|---|---|---|---|"])
    for launch in launches:
        for r in search_records(launch, "search_bare"):
            lines.append("| %s | %s |" % (search_name(launch), " | ".join(r.get(k, "-") for k in (
                "corpus", "pick", "qlen", "word_hits", "fields_hits", "same"))))
    lines.extend(["", "## Quoting", "",
                  "The album query's form (album artist IS a AND album IS b), each value with an AND and a double quote, "
                  "tested on three tracks' info the probe gives: the album's, a decoy's and a plain album's, one word. A "
                  "rule passes when it matches the album's alone. The control, the plain album's query unquoted, shows the "
                  "test sees the info given; quoted_plain, the same in quotes, shows a quoted value is taken at all. "
                  "LocalQuery::artistQuery takes the rule albumQuery does, untested here.", "",
                  "| Launch | Rule | ok | Parsed | Tested | Album | Decoy | Plain |", "|---|---|---|---|---|---|---|---|"])
    for launch in launches:
        for r in search_records(launch, "search_quote"):
            lines.append("| %s | %s |" % (search_name(launch), " | ".join(r.get(k, "-") for k in (
                "rule", "ok", "parsed", "tested", "album", "decoy", "plain"))))
    lines.extend(["", "## Tag edit", "",
                  "A location nowhere hinted with one title, a custom index over it and 100 real tracks, the title hinted "
                  "again: whether the same index finds the new title (seen) or still the old (stale), a fresh index the new "
                  "(fresh), and the metadb has it (live).", "",
                  "| Launch | Status | Before | Seen | Stale | Fresh | Live |", "|---|---|---|---|---|---|---|"])
    for launch in launches:
        for r in search_records(launch, "search_tagedit"):
            lines.append("| %s | %s |" % (search_name(launch), " | ".join(r.get(k, "-") for k in (
                "status", "before", "seen", "stale", "fresh", "live"))))
    lines.extend(["", "## Aborts", "",
                  "A search of one character aborted 1 to 5 ms after it was queued, by a timer on main, from the abort to "
                  "the search's end. Where the abort landed: from the queueing, and from the worker's start (below 0 when "
                  "the worker took the search up after it).", "",
                  "| Corpus | Samples | Aborted | Done first | Started when aborted | Abort from queued, p50 / max us | "
                  "Abort from the worker's start, min / max us | Latency p50 / p95 / max |", "|---|---|---|---|---|---|---|---|"])
    for corpus in SEARCH_CORPORA:
        records = [r for l in launches for r in search_records(l, "search_abort") if r.get("corpus") == corpus]
        if not records:
            continue
        latencies = [to_float(r.get("latency_us")) / 1000.0 for r in records
                     if r.get("ended") == "aborted" and to_float(r.get("latency_us")) is not None]
        offsets = [to_float(r.get("offset_us")) for r in records if to_float(r.get("offset_us")) is not None]
        at_worker = [to_float(r.get("abort_at_us")) for r in records if to_float(r.get("abort_at_us")) is not None]
        lines.append("| %s | %d | %d | %d | %d | %s | %s | %s |" % (
            corpus, len(records), sum(1 for r in records if r.get("ended") == "aborted"),
            sum(1 for r in records if r.get("ended") == "done"), sum(1 for r in records if r.get("started") == "1"),
            "-" if not offsets else "%.0f / %.0f" % (search_percentile(offsets, 0.5), max(offsets)),
            "-" if not at_worker else "%.0f / %.0f" % (min(at_worker), max(at_worker)), search_cell(latencies)))
    lines.extend(["", "## Exit", "", "| What | Verdict | What it rests on |", "|---|---|---|"])
    for what, verdict, evidence in search_exit(launches, offmain):
        lines.append("| %s | %s | %s |" % (what, verdict, evidence))
    lines.extend(["", "Section 9 item 2 is the user's, with N, the daily library's count and these timings in hand (S29)."])
    ok = bool(launches) and all(status == "ok" for _, status in ended) and all(status == "ok" for _, status in settled)
    return "\n".join(lines) + "\n", ok


def search_launches(launches):
    return [l for l in launches if search_trial_of(l) is not None]


def search_offmain_launches(launches):
    return [l for l in launches if any(t.fields.get("kind") == "search_offmain" for t in l.trials)]


# --- The search host trial (U1-4) ---
#
# One --search-host launch: the real source host driven through Local (the engine its plan pinned) and the probe's three
# fake sources. Its checks are U1's exit rows the trial answers (docs/design/2026-11-17-unified-search.md, section 6, U1-4):
# a cancel storm leaves no late page and one on_done per task; a hang reads "isn't answering" at 15 s with no main-thread
# pass over 16 ms; a throw is isolated and logged once; a flood is capped at the limit; Local through the host, under the
# own engine, is under 30 ms at p95, at N and scaled to 100k, and under the core engine (U3-1 P0) each pick's last key is
# under 600 ms at p95 at N, its 150 ms debounce included (S30). Local's abort latency is reported against its proposed
# 10 ms, not judged. With search_split_local pinned 1 (--split-local, U3-1 P6) Local is two sources, Library (source 0)
# and Elsewhere (source 1): the trial ran with the split read as pinned and two Local sources, and each one's keys are
# judged by the engine's rule.

SEARCH_HOST_TARGET_MS = 30.0      # Local through the host, the own engine (S30)
SEARCH_HOST_CORE_MS = SEARCH_CORE_MS  # the core engine: each pick's last key, the debounce included (S30)
SEARCH_HOST_SCALE_N = 100000
SEARCH_HOST_RAN = "The trial ran: Local first, three fakes, the pinned engine"
SEARCH_HOST_LOCAL_OWN = "Local through the host: p95 < 30 ms at N and at 100k (own)"
SEARCH_HOST_LOCAL_CORE = "Local through the host: each pick's last key p95 < 600 ms at N (core)"
SEARCH_HOST_SPLIT_SOURCES = (("0", "Library"), ("1", "Elsewhere"))  # Local's sources with the split on (U3-1 P6)
SEARCH_HOST_BUSY_MS = 16.0        # the hang step's longest main-thread pass
SEARCH_HOST_LATE_MS = 500.0       # "isn't answering" no later than this past the deadline
SEARCH_HOST_ABORT_MS = 10.0       # Local's cancelled searches end within this (target, proposed; not judged)
SEARCH_HOST_FAKES = ("Fake_A", "Fake_B", "Fake_C")
SEARCH_HOST_STEPS = ("warm", "local", "storm", "flood", "hang", "throw")


def search_host_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "search_host"), None)


def search_host_one(launch, tag):
    records = search_records(launch, tag)
    return records[-1] if records else None


def search_host_unstarted(record):
    """A key whose search hadn't started when the next key came (started=0, U3-1 P0): Local's debounce swallowed it. A
    line from before P0 has no started field and reads as started."""
    return record.get("same") != "1" and record.get("started") == "0"


def search_host_key_ms(record):
    """A key's time from setText to Local's first track page (track_ms), or to its on_done (ms) on a line with no track
    page or from before U3-1 P0; infinite for one aborted, as its user waited past it. None for a key that left the
    normalized query as it was (same=1, a space after a word), or whose search hadn't started when the next key came
    (started=0, the debounce): the host started no search for it."""
    if record.get("same") == "1" or search_host_unstarted(record):
        return None
    if record.get("aborted") != "0":
        return SEARCH_INF
    track = to_float(record.get("track_ms"))
    if track is not None and track >= 0:
        return track
    return to_float(record.get("ms"))


def search_host_keys(launch, source=None):
    """Every typed key's time, each pick's last key's, and how many keys the debounce swallowed. A pick's last key with no
    search started is infinite in both lists, not swallowed: no key came after it, so its search was owed. With a source
    (U3-1 P6's split), that source's key lines alone."""
    keys = [r for r in search_records(launch, "search_host_key") if source is None or r.get("source") == source]
    last = {}
    for index, r in enumerate(keys):
        pick, qlen = r.get("pick"), to_int(r.get("qlen"), 0) or 0
        if pick is not None and (pick not in last or qlen >= last[pick][0]):
            last[pick] = (qlen, index)
    lasts = set(index for _, index in last.values())
    values, last_values, debounced = [], [], 0
    for index, r in enumerate(keys):
        ms = SEARCH_INF if index in lasts and search_host_unstarted(r) else search_host_key_ms(r)
        if search_host_unstarted(r) and index not in lasts:
            debounced += 1
        if ms is None:
            continue
        values.append(ms)
        if index in lasts:
            last_values.append(ms)
    return values, last_values, debounced


def search_host_engine(trial):
    """The engine the launch's plan pinned, as trial_begin echoes it (engine_pinned, U3-1 P0): "1" own, "0" core. Own when
    the line has none, or "-" (a probe from before P0, or a plan that names none)."""
    pinned = trial.fields.get("engine_pinned") if trial is not None else None
    return "1" if pinned in (None, "", "-") else pinned


def search_host_engine_name(engine):
    return {"1": "own", "0": "core"}.get(engine, engine or "-")


def search_plan_split(launch, trial):
    """Whether the launch's plan pinned Local's split (U3-1 P6): its trial's "split_local": 1 in plan.json, or the probe's
    echo of it (the host's split_pinned=1, the flow's split_plan=1). The plan's word counts when the probe says nothing,
    as a build from before P6 doesn't: it refuses the pin (pin_error unknown_key) and runs Local as one source, which
    fails the launch rather than passing as an unsplit one (U3-1 P6 review)."""
    if trial is None:
        return False
    return (plan_trial(launch, trial).get("split_local") == 1 or trial.fields.get("split_pinned") == "1" or
            trial.fields.get("split_plan") == "1")


def search_split_pin_refused(launch):
    """The probe's refusal of search_split_local, as the launch's flags give it; "" for none."""
    return next((e for e in launch.errors if "search_split_local" in e and "refused" in e), "")


def search_host_split(launch, trial):
    return search_plan_split(launch, trial)


def search_host_storm(launch):
    return {r.get("source"): r for r in search_records(launch, "search_host_storm")}


def search_host_busy(launch):
    return {r.get("step"): r for r in search_records(launch, "search_host_busy")}


def search_host_violations(record):
    """A line's violations field as {rule: count}; {} for none."""
    text = (record or {}).get("violations", "none")
    if text in ("none", "", None):
        return {}
    out = {}
    for item in text.split(","):
        rule, _, count = item.partition(":")
        out[rule] = to_int(count, 0) or 0
    return out


def search_host_check_ran(launch, trial):
    begin, end = trial.fields, trial.end_fields
    enum = search_host_one(launch, "search_host_enum") or {}
    engine = search_host_engine(trial)
    problems = []
    if end.get("status") != "ok":
        problems.append("ended %s" % (end.get("status") or "unfinished"))
    if begin.get("fake") != "1":
        problems.append("no fake sources (fake=%s)" % begin.get("fake", "-"))
    if enum.get("local_first") != "1" or enum.get("fakes") != "1":
        problems.append("sources %s" % enum.get("order", "-"))
    if engine not in ("0", "1"):
        problems.append("pinned engine %s, neither own nor core" % engine)
    elif begin.get("engine") != engine:
        problems.append("engine %s, not %s as pinned" % (begin.get("engine", "-"), search_host_engine_name(engine)))
    # U3-1 P6: the split as pinned, read by the host as such: two Local sources with it, one without (a line from before
    # P6 has no split or locals field and reads as not split; with the plan pinning it, that fails).
    split = search_host_split(launch, trial)
    if split and search_split_pin_refused(launch):
        problems.append("the probe refused the split's pin")
    if split and (begin.get("split") != "1" or enum.get("locals") != "2"):
        problems.append("split pinned, but read %s with %s Local sources" % (begin.get("split", "-"), enum.get("locals", "-")))
    if not split and (begin.get("split") not in (None, "0") or enum.get("locals") not in (None, "1")):
        problems.append("not split, but read %s with %s Local sources" % (begin.get("split", "-"), enum.get("locals", "-")))
    evidence = "; ".join(problems) if problems else "ended ok; sources %s; engine %s%s" % (
        enum.get("order", "-"), search_host_engine_name(engine), "; Local split into Library and Elsewhere" if split else "")
    return (SEARCH_HOST_RAN, not problems, evidence)


def search_host_check_storm(launch):
    storm = search_host_storm(launch)
    problems = []
    tasks = 0
    for source, r in sorted(storm.items()):
        tasks += to_int(r.get("tasks"), 0) or 0
        if r.get("late_taken") != "0":
            problems.append("%s took %s late pages" % (source, r.get("late_taken")))
        if r.get("done_missing") != "0" or r.get("done_extra") != "0":
            problems.append("%s: %s with no on_done, %s with two" % (source, r.get("done_missing"), r.get("done_extra")))
        rules = search_host_violations(r)
        allowed = {"page_after_cancel"} if source == "Fake_B" else set()
        wrong = sorted(set(rules) - allowed)
        if wrong:
            problems.append("%s broke %s" % (source, ", ".join(wrong)))
    racy = storm.get("Fake_B") or {}
    if (to_int(racy.get("late_offered"), 0) or 0) == 0:
        problems.append("Fake B sent no late page, so the drop wasn't exercised")
    if "Local" not in storm or len(storm) < 4:
        problems.append("%d of 4 sources reported" % len(storm))
    elif (to_int(storm["Local"].get("tasks"), 0) or 0) == 0:
        # Under the core engine Local's 150 ms debounce swallows every storm key but the last: one task, still a run.
        problems.append("Local ran no search")
    evidence = "; ".join(problems) if problems else "%d tasks; each ended once; Fake B sent %s late pages, none taken" % (
        tasks, racy.get("late_offered"))
    return ("Cancel storm: 0 late pages, one on_done per task", not problems, evidence)


def search_host_check_hang(launch):
    hang = search_host_one(launch, "search_host_hang")
    busy = search_host_busy(launch).get("hang") or {}
    if hang is None:
        return ("Hang: \"isn't answering\" at 15 s, no main pass over 16 ms", False, "no hang line")
    deadline = to_float(hang.get("deadline_ms")) or 15000.0
    answering = to_float(hang.get("answering_ms"))
    busy_ms = to_float(busy.get("busy_max_ms"))
    problems = []
    if answering is None or answering < 0:
        problems.append("the line never read \"isn't answering\"")
    elif answering < deadline:
        # The probe's mark is taken before the text goes in, so it can only add to the host's time: an answer before the
        # deadline is the host's. Its clock is whole milliseconds, floored, so it expires a search past the deadline,
        # not at it (U3-1 P2, SearchSession::expire); before that, 14999.77 ms was seen.
        problems.append("at %.2f ms, before the %.0f ms deadline" % (answering, deadline))
    elif answering > deadline + SEARCH_HOST_LATE_MS:
        problems.append("at %.2f ms, over %.0f ms past the deadline" % (answering, SEARCH_HOST_LATE_MS))
    if busy_ms is None or busy_ms >= SEARCH_HOST_BUSY_MS:
        problems.append("main pass %s ms" % busy.get("busy_max_ms", "-"))
    if hang.get("dones") != "1" or hang.get("done_taken") != "0":
        problems.append("its on_done: %s, taken %s" % (hang.get("dones"), hang.get("done_taken")))
    if search_host_violations(hang):
        problems.append("broke %s" % hang.get("violations"))
    evidence = "; ".join(problems) if problems else "at %.0f ms (deadline %.0f), cancelled at %s ms; longest main pass %.2f ms" % (
        answering, deadline, hang.get("cancel_ms"), busy_ms)
    return ("Hang: \"isn't answering\" at 15 s, no main pass over 16 ms", not problems, evidence)


def search_host_check_throw(launch):
    throws = search_records(launch, "search_host_throw")
    isolated = search_host_one(launch, "search_host_isolated") or {}
    problems = []
    if len(throws) != 2:
        problems.append("%d of 2 throws reported" % len(throws))
    for r in throws:
        if r.get("hidden") != "1" or r.get("searches") != "1" or r.get("logs") != "1" or r.get("line_visible") != "0":
            problems.append("%s (%s): hidden %s, asked %s times, logged %s times, line shown %s" % (
                r.get("source"), r.get("kind"), r.get("hidden"), r.get("searches"), r.get("logs"), r.get("line_visible")))
    if isolated.get("local") != "1" or isolated.get("fake_a") != "1" or isolated.get("fake_a_line_ok") != "1":
        problems.append("the others after the throws: Local %s, Fake A %s, its line %s" % (
            isolated.get("local", "-"), isolated.get("fake_a", "-"), isolated.get("fake_a_line_ok", "-")))
    if isolated.get("second_fakes") != "1":
        problems.append("a second session lists %s fakes" % isolated.get("second_fakes", "-"))
    evidence = "; ".join(problems) if problems else ("C++ and Objective-C: each hidden, asked once, logged once; Local and "
                                                     "Fake A answered after; a second session lists Fake A only")
    return ("Throw: isolated, logged once", not problems, evidence)


def search_host_check_flood(launch):
    flood = search_host_one(launch, "search_host_flood")
    if flood is None:
        return ("Flood: capped at the limit", False, "no flood line")
    problems = []
    if flood.get("changed") != "1":
        problems.append("%s pages changed the line" % flood.get("changed"))
    if flood.get("line_ok") != "1":
        problems.append("the line doesn't read %s+ tracks" % flood.get("limit"))
    if set(search_host_violations(flood)) != {"rows_over_the_limit"}:
        problems.append("violations %s, not rows_over_the_limit alone" % flood.get("violations"))
    if flood.get("timed_out") != "0":
        problems.append("the flood didn't end")
    evidence = "; ".join(problems) if problems else "%s pages, %s rows sent; 1 page changed the line, which reads %s+" % (
        flood.get("pages"), flood.get("rows"), flood.get("limit"))
    return ("Flood: capped at the limit", not problems, evidence)


def search_host_check_local(launch, engine="1", source=None):
    """Local through the host by the pinned engine's rule (S30). Own: every key's p95 under 30 ms at N and scaled to 100k.
    Core: each pick's last key's p95 under 600 ms at N, the debounce included; the keys before it are reported. With a
    source, (source, name) of the split's (U3-1 P6), that source's keys, its name in the check's."""
    warm = search_host_one(launch, "search_host_warm") or {}
    values, last, debounced = search_host_keys(launch, source[0] if source else None)
    n = to_int(warm.get("tracks"), 0) or 0
    core = engine == "0"
    what = SEARCH_HOST_LOCAL_CORE if core else SEARCH_HOST_LOCAL_OWN
    if source:
        what = "%s, %s (source %s)" % (what, source[1], source[0])
    judged = last if core else values
    if not judged or n <= 0:
        return (what, False, "no keys" if not judged else "no corpus (tracks=%s)" % warm.get("tracks", "-"))
    p95 = search_percentile(values, 0.95)
    last_p95 = search_percentile(last, 0.95)
    aborted = sum(1 for v in values if v == SEARCH_INF)
    if core:
        passed = last_p95 < SEARCH_HOST_CORE_MS
        evidence = ("last keys' p95 %s ms over %d picks at %d tracks, the debounce included; every key's p95 %s ms over %d "
                    "keys (%d aborted, %d debounced)" % (search_ms_text(last_p95), len(last), n, search_ms_text(p95),
                                                         len(values), aborted, debounced))
        return (what, passed, evidence)
    scale = max(1.0, SEARCH_HOST_SCALE_N / float(n))
    scaled = p95 * scale if p95 != SEARCH_INF else SEARCH_INF
    passed = p95 < SEARCH_HOST_TARGET_MS and scaled < SEARCH_HOST_TARGET_MS
    evidence = "p95 %s ms over %d keys (%d aborted, %d debounced) at %d tracks, %s ms scaled to 100k; last keys' p95 %s ms" % (
        search_ms_text(p95), len(values), aborted, debounced, n, search_ms_text(scaled), search_ms_text(last_p95))
    return (what, passed, evidence)


def search_host_checks(launch):
    trial = search_host_trial_of(launch)
    if trial is None:
        return [("The trial ran", False, "no search_host trial in this launch")]
    engine = search_host_engine(trial)
    if search_host_split(launch, trial):
        local = [search_host_check_local(launch, engine, source) for source in SEARCH_HOST_SPLIT_SOURCES]
    else:
        local = [search_host_check_local(launch, engine)]
    return [search_host_check_ran(launch, trial), search_host_check_storm(launch), search_host_check_hang(launch),
            search_host_check_throw(launch), search_host_check_flood(launch)] + local


def search_host_abort_text(launch):
    abort = search_host_one(launch, "search_host_abort")
    if abort is None or (to_int(abort.get("n"), 0) or 0) == 0:
        return "no cancelled Local search ended in the storm"
    p95 = to_float(abort.get("p95_ms"))
    word = "within" if p95 is not None and p95 < SEARCH_HOST_ABORT_MS else "over"
    return "%s cancelled searches: p50 %s, p95 %s, max %s ms, %s the proposed %.0f ms" % (
        abort.get("n"), abort.get("p50_ms"), abort.get("p95_ms"), abort.get("max_ms"), word, SEARCH_HOST_ABORT_MS)


def search_host_group_text(launch):
    """Local's albums and artists (U3-1 P2), reported, not judged: its grouping on the search queue (group_us) over the
    keys that recorded one, and on_done (ms), which now comes after it, against the track page (track_ms)."""
    keys = [r for r in search_records(launch, "search_host_key") if r.get("same") != "1" and r.get("aborted") == "0"]

    def values(field):
        return [v for v in (to_float(r.get(field)) for r in keys) if v is not None and v >= 0]

    group, done, track = values("group_us"), values("ms"), values("track_ms")
    if not group:
        return "no grouping recorded (a probe from before U3-1 P2, or no key with hits)"
    return ("grouped in p50 %.0f, p95 %.0f, max %.0f us over %d keys; on_done p95 %s ms against the track page's %s ms "
            "(reported, not judged)" % (search_percentile(group, 0.5), search_percentile(group, 0.95), max(group),
                                        len(group), search_ms_text(search_percentile(done, 0.95)),
                                        search_ms_text(search_percentile(track, 0.95))))


def search_host_verdict(folder):
    """One --search-host launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    failed = [what for what, passed, _ in search_host_checks(launch) if not passed]
    return "pass" if not failed else "fail: " + "; ".join(failed)


def search_host_report(folder):
    """The launch's checks, Local's typing, abort latency and each step's longest main-thread pass, as markdown."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    lines = ["## Search host (U1-4)", "", "Launch %s. \"Search host trial\" in docs/OPEN_PATH_PROBE.md." % launch.name, "",
             "| Check | Result | Evidence |", "|---|---|---|"]
    for what, passed, evidence in search_host_checks(launch):
        lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
    warm = search_host_one(launch, "search_host_warm") or {}
    trial = search_host_trial_of(launch)
    lines += ["", "The engine pinned: %s%s." % (search_host_engine_name(search_host_engine(trial)),
                                                ", Local split into Library and Elsewhere" if search_host_split(launch, trial) else ""),
              "", "Local's corpus: %s tracks, first search %s ms (snapshot %s ms on main, longest slice %s ms, own build %s "
              "ms, core build %s ms)." % (warm.get("tracks", "-"), warm.get("ms", "-"), warm.get("snap_ms", "-"),
                                          warm.get("slice_max_ms", "-"), warm.get("own_build_ms", "-"),
                                          warm.get("core_build_ms", "-")),
              "", "Abort latency (Local, the storm): %s." % search_host_abort_text(launch), "",
              "Local's albums and artists: %s." % search_host_group_text(launch), "",
              "| Step | Longest main pass ms | It began at ms | Passes | Local's longest delivery us | It began at ms | Hop |",
              "|---|---|---|---|---|---|---|"]
    busy = search_host_busy(launch)
    for step in SEARCH_HOST_STEPS:
        # busy_at_ms and local_deliver_* since U3-1 P2: from the step's start; a delivery inside the longest pass is part
        # of it.
        r = busy.get(step) or {}
        lines.append("| %s | %s | %s | %s | %s | %s | %s |" % (step, r.get("busy_max_ms", "-"), r.get("busy_at_ms", "-"),
                                                               r.get("passes", "-"), r.get("local_deliver_max_us", "-"),
                                                               r.get("local_deliver_at_ms", "-"),
                                                               r.get("local_deliver_hop", "-")))
    # U3-2 P1: what else ran in each step's longest pass, reported (the Hang step keeps its wall rule, D561).
    if any((busy.get(step) or {}).get("busy_probe_ms") is not None for step in SEARCH_HOST_STEPS):
        lines += ["", "| Step | CPU ms | Blocked ms | Samples | Lock calls | Lock waits ms | Gate waits | Host ms | Local ms | "
                  "Page-ins | Most CPU and waits in a pass ms | Draw max ms | Sampler |",
                  "|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
        for step in SEARCH_HOST_STEPS:
            r = busy.get(step) or {}
            lines.append("| %s |" % step + " %s |" * 12 % tuple(r.get(field, "-") for field in (
                "busy_cpu_ms", "busy_blocked_ms", "busy_samples", "busy_lock_calls", "busy_lock_wait_ms", "busy_gate_waits",
                "busy_host_ms", "busy_local_ms", "busy_pageins", "judged_max_ms", "draw_max_ms", "sampler")))
    lines += ["", "| Source | Tasks | Cancelled | One on_done | Pages | Late sent | Late taken | Violations |",
              "|---|---|---|---|---|---|---|---|"]
    for source, r in sorted(search_host_storm(launch).items()):
        lines.append("| %s | %s | %s | %s | %s | %s | %s | %s |" % (
            source.replace("_", " "), r.get("tasks"), r.get("cancelled"), r.get("done_once"), r.get("pages"),
            r.get("late_offered"), r.get("late_taken"), r.get("violations")))
    return "\n".join(lines) + "\n"


# --- The search flow (U2-1) ---
#
# One --search-flow launch: the jl_search element typed into through its field and Return pressed, Browsing pinned on
# (mode 1) or off (mode 0). Its checks are the U2 exit's rows the trial answers (docs/design/2026-11-17-unified-search.md,
# U2): typed keys give the strip's count equal to the index's hits; typing writes nothing; Return puts the hits in the
# Browser as a search with one undo point each (Cmd+Z goes back one Show); an empty Return leaves the Browser as it was;
# Return in the Browser is the router's fork (recorded, nothing plays); a drag carries the rows' entities in order;
# Return to the first grouped draw under 100 ms at p95 near 10k hits, warm. Mode 0: Return says Browsing isn't
# available and writes nothing. U3-1 P3: the result sections while typing, the cover following focus, and Return
# uncovering; the shell launch (plan "shell": 1) checks the trial ran, its typing and its sections. U3-1 P6: the split
# launch (plan "split_local": 1) checks the trial ran with the split read as pinned, its typing, the Library and Elsewhere
# lines against the reference split by Local's rule, each source's Show all and the strip's menu. S43 (K2): the Instant
# launch (plan "instant": 1) checks the trial ran with search_mode read as pinned, its steps, each settle's passes and what
# a Show near the ceiling costs; every other launch that search_mode was 0. S43 (K6): the album and artist links, in the
# Browser's panel in mode 1's launches, across the split in the split launch, from the shell's Playlist page in the shell's,
# and from a plain panel in a launch of its own (plan "plain": 1), which checks them alone.

SEARCH_FLOW_DRAW_MS = 100.0  # Return to the first grouped draw, p95, the 10k pair's warm Shows
SEARCH_FLOW_PASS_MS = 16.0   # the longest main-thread pass of a pick's typing (U3-1 P3, design 3.1, S33's hang rule);
#                              since U3-2 P1 (S41) a pass's product CPU plus its waits, by wall time on a line from before
SEARCH_FLOW_WALL_MS = 33.0   # U3-2 P1 (S41): the ceiling on a pass's wall time, two frames at 60 Hz
SEARCH_FLOW_OFFCPU_MEDIAN_MS = 4.0  # U3-2 P1: the bound on a launch's median time off the CPU in its picks' longest passes
SEARCH_FLOW_MEDIAN_PICKS = 5        # the picks a launch needs for that median to count
SEARCH_INSTANT_MAX_HITS = 15000     # S43: Instant's ceiling (Core/SearchElementPolicy.h's kInstantMaxHits)
SEARCH_INSTANT_SHOW_MS = 8.0        # what a Show of that many and the panel's refresh may take: half of a 16 ms pass
SEARCH_INSTANT_NEAR_HITS = 7500    # the fewest hits whose cost says anything of the ceiling's


def search_flow_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "search_flow"), None)


def search_flow_steps(launch):
    return {r.get("step"): r for r in search_records(launch, "search_flow_step")}


def search_flow_draws(launch):
    """Each Show's Return to its first grouped draw, by the timing tables' rule, from the Show's flush on: [{show, hits,
    pair, warm, resolve_ms, ms}], ms None when no grouped draw came before the next Return."""
    returns = search_records(launch, "search_flow_return")
    records = [r for r in draw_records(launch.events, launch.main_thread) if r["flags"] & DRAW_WINDOW_VISIBLE]
    out = []
    for i, ret in enumerate(returns):
        t = to_int(ret.get("t"))
        if t is None:
            continue
        stop = to_int(returns[i + 1].get("t")) if i + 1 < len(returns) else None
        flush = next((e for e in launch.events if e.t >= t and (stop is None or e.t < stop) and e.name in FLUSH_MARKS), None)
        ms = None
        if flush is not None:
            window = [r for r in records if r["begin"] >= flush.t and (stop is None or r["begin"] < stop)]
            grouped = first_where(window, lambda r: r["groups"] > 0 and 0 <= r["top"] < r["detected_upto"]
                                  and not r["flags"] & DRAW_ESTIMATED_IN_VIEW)
            if grouped is not None:
                ms = (grouped["t"] - t) / 1e6
        out.append({"show": ret.get("show"), "hits": to_int(ret.get("hits"), 0) or 0, "pair": ret.get("pair") == "1",
                    "warm": ret.get("warm") == "1", "resolve_ms": to_float(ret.get("resolve_ms")), "ms": ms})
    return out


def search_flow_check_ran(launch, trial):
    begin, end = trial.fields, trial.end_fields
    problems = []
    if end.get("status") != "ok":
        problems.append("ended %s" % (end.get("status") or "unfinished"))
    if begin.get("element") != "1":
        problems.append("no jl_search element")
    if begin.get("browser_panel") != "1":
        problems.append("no Browser panel")
    # U3-1 P6: search_split_local as the plan pinned it, 1 for the split launch, else 0 (a line from before P6 has none;
    # with the plan pinning it, that fails, as does the probe refusing the pin).
    split = search_plan_split(launch, trial)
    if split and search_split_pin_refused(launch):
        problems.append("the probe refused the split's pin")
    if split and begin.get("split_local") != "1":
        problems.append("search_split_local %s, not 1 as pinned" % begin.get("split_local", "-"))
    if not split and begin.get("split_local") not in (None, "0"):
        problems.append("search_split_local %s, not 0 as pinned" % begin.get("split_local"))
    # S43: search_mode too, 1 for the Instant launch, else 0 (a line from before it has none).
    instant = search_plan_instant(launch, trial)
    if instant and begin.get("search_mode") != "1":
        problems.append("search_mode %s, not 1 as pinned" % begin.get("search_mode", "-"))
    if not instant and begin.get("search_mode") not in (None, "0"):
        problems.append("search_mode %s, not 0 as pinned" % begin.get("search_mode"))
    mode, engine = begin.get("mode", "-"), begin.get("engine", "-")
    layout = "embedded Browser" if begin.get("embedded") == "1" else "jl_browser=none beside a Browser panel"
    evidence = "; ".join(problems) if problems else "ended ok; %s; mode %s, engine %s%s%s" % (
        layout, mode, {"0": "core", "1": "own"}.get(engine, engine), "; Local split" if split else "",
        "; Instant" if instant else "; a plain panel beside it" if search_plan_plain(launch, trial) else "")
    return ("The trial ran: the element, its Browser panel, the plan's mode", not problems, evidence)


def search_flow_step_check(launch, step, what, words):
    r = search_flow_steps(launch).get(step)
    if r is None:
        return (what, False, "no %s step" % step)
    return (what, r.get("ok") == "1", words(r))


def search_flow_check_typing(launch):
    keys = [r for r in search_records(launch, "search_flow_key") if r.get("window") != "1"]
    off = [r for r in keys if r.get("match") == "0"]
    unknown = sum(1 for r in keys if r.get("match") == "-1")

    def words(r):
        text = "%s of %s picks the same as the index%s; playlists %s, Browser %s, undo %s, active %s" % (
            r.get("keys_matched", "-"), r.get("keys_checked", "-"),
            " (%d not comparable: core syntax with the own engine)" % unknown if unknown else "",
            "kept" if r.get("playlists_same") == "1" else "CHANGED", "kept" if r.get("browser_same") == "1" else "CHANGED",
            "kept" if r.get("undo_same") == "1" else "CHANGED", "kept" if r.get("active_same") == "1" else "CHANGED")
        if off:
            text += "; first off: pick %s strip %s, index %s" % (off[0].get("pick"), off[0].get("strip"), off[0].get("ref"))
        return text

    return search_flow_step_check(launch, "typing", "Typed keys: the strip's count is the index's hits, nothing written",
                                  words)


SEARCH_FLOW_GROUPS = "Album and artist counts: the index's within Local's 2,000-hit window, \"+\" past it"
SEARCH_FLOW_WINDOW = 2000  # Local groups its first 2,000 hits (LocalGroups::kWindow, design 5.5)


def search_flow_check_groups(launch):
    """U3-1 P2 (M8): at every settled, comparable key the strip's album and artist counts. Within the window (the
    reference's hits 2,000 or fewer) they are the reference's, its hits grouped by Local's keys, with no "+"; past it each
    non-zero one carries the "+". At least one key must be past it (the window pick's), and one must count an album and an
    artist: Local and the reference format the same script, so a script that reads nothing on this core (the plan's risk
    3) would agree with itself at zero everywhere."""
    keys = [r for r in search_records(launch, "search_flow_key")
            if r.get("settled") == "1" and to_int(r.get("ref")) is not None]
    if not keys:
        return (SEARCH_FLOW_GROUPS, False, "no settled key the reference could count")
    if any("albums" not in r for r in keys):
        return (SEARCH_FLOW_GROUPS, False, "no album and artist counts (a probe from before U3-1 P2)")
    within, past, off, first_past = 0, 0, [], None
    counted = any((to_int(r.get("albums")) or 0) > 0 and (to_int(r.get("artists")) or 0) > 0 for r in keys)
    for r in keys:
        hits = to_int(r.get("ref"))
        albums, artists = r.get("albums"), r.get("artists")
        if hits <= SEARCH_FLOW_WINDOW:
            within += 1
            ok = (albums == r.get("ref_albums") and artists == r.get("ref_artists") and albums != "-"
                  and r.get("albums_plus") == "0" and r.get("artists_plus") == "0")
        else:
            past += 1
            first_past = first_past or r
            ok = (albums not in (None, "-") and artists not in (None, "-")
                  and (albums == "0" or r.get("albums_plus") == "1") and (artists == "0" or r.get("artists_plus") == "1"))
        if not ok:
            off.append(r)

    def shown(r, kind):
        return "%s%s" % (r.get(kind), "+" if r.get(kind + "_plus") == "1" else "")

    problems = []
    if off:
        r = off[0]
        problems.append("%d of %d keys off; first: %s, %s hits: strip %s albums, %s artists; index %s, %s" % (
            len(off), len(keys), "the window pick" if r.get("window") == "1" else "pick %s" % r.get("pick"),
            "{:,}".format(to_int(r.get("ref"))), shown(r, "albums"), shown(r, "artists"), r.get("ref_albums"),
            r.get("ref_artists")))
    if past == 0:
        problems.append("no key over the window")
    if not counted:
        problems.append("no key counted an album and an artist (Local's script read nothing?)")
    evidence = "; ".join(problems) if problems else (
        "%d keys within the window the index's, %d past it with \"+\" (%s hits: strip %s albums, %s artists; the index's "
        "%s and %s over every hit)" % (within, past, "{:,}".format(to_int(first_past.get("ref"))), shown(first_past, "albums"),
                                      shown(first_past, "artists"), first_past.get("ref_albums"),
                                      first_past.get("ref_artists")))
    return (SEARCH_FLOW_GROUPS, not problems, evidence)


SEARCH_FLOW_SECTIONS = ("Sections while typing: shown at every settled pick, over an embedded Browser, rows as the index's, "
                        "none waiting, each pass's CPU and waits < %.0f ms and wall < %.0f ms (S41), the pill's facts kept" % (
                            SEARCH_FLOW_PASS_MS, SEARCH_FLOW_WALL_MS))


def search_flow_check_sections(launch, trial):
    """U3-1 P3: at every settled pick with hits the sections show, and cover the embedded Browser (alpha 0, a later
    sibling with its frame; with jl_browser=none nothing is covered), each section's filled rows are min(slots, the
    index's count) where comparable (rows_ok 1, at least one), no placeholder is left, the pick's passes are within the
    rule (U3-2 P1, design S41: search_flow_pass_problems; on lines from before P1 the longest pass by the clock is under
    SEARCH_FLOW_PASS_MS), and the Browser panel's status facts are as before the typing (S21 under alpha 0)."""
    embedded = trial.fields.get("embedded") == "1"
    what = SEARCH_FLOW_SECTIONS
    lines = [r for r in search_records(launch, "search_flow_sections") if r.get("settled") == "1"]
    if not lines:
        return (what, False, "no settled sections line (a probe from before U3-1 P3?)")
    lines = [r for r in lines if (to_int(r.get("ref")) or 0) > 0 or r.get("shown") == "1"]
    if not lines:
        return (what, False, "no settled pick with hits")
    problems = []

    def first(label, bad):
        if bad:
            r = bad[0]
            problems.append("%s at %d of %d (first: %s)" % (label, len(bad), len(lines), "the window pick"
                                                             if r.get("window") == "1" else "pick %s" % r.get("pick")))

    first("not shown", [r for r in lines if r.get("shown") != "1"])
    if embedded:
        first("not covering", [r for r in lines if r.get("covers") != "1" or to_float(r.get("browser_alpha")) != 0.0])
    else:
        first("covering with no embedded Browser", [r for r in lines if r.get("covers") == "1"])
    first("rows off", [r for r in lines if r.get("rows_ok") == "0"])
    first("placeholders left", [r for r in lines if (to_int(r.get("placeholders")) or 0) > 0])
    first("the pill's facts changed", [r for r in lines if r.get("pill_same") != "1"])
    compared = sum(1 for r in lines if r.get("rows_ok") == "1")
    if compared == 0:
        problems.append("no pick's rows comparable with the index's")
    passes = [to_float(r.get("busy_max_ms")) for r in lines]
    passes = [SEARCH_INF if v is None else v for v in passes]
    longest = max(passes)
    at = lines[passes.index(longest)]
    judged_text = ""
    if any(search_flow_judges(r) for r in lines):
        judged_text = search_flow_pass_problems(lines, problems)
    elif longest >= SEARCH_FLOW_PASS_MS:
        problems.append("a pass of %s ms (%s%s)" % ("-" if longest == SEARCH_INF else "%.2f" % longest,
                                                    search_flow_pick_name(at), search_flow_busy_text(at)))
    r = lines[-1]
    evidence = "; ".join(problems) if problems else (
        "%d pick%s shown%s, %d with rows the index's; longest pass %.2f ms%s%s; last pick: %s tracks, %s albums, %s artists, "
        "Show all %s" % (len(lines), "" if len(lines) == 1 else "s", ", covering (alpha 0)" if embedded else ", nothing covered",
                         compared, longest, search_flow_busy_text(at), judged_text,
                         r.get("tracks_rows", "-"), r.get("albums_rows", "-"), r.get("artists_rows", "-"),
                         "shown" if r.get("show_all") == "1" else "MISSING"))
    return (what, not problems, evidence)


def search_flow_pick_name(r):
    if r.get("part") is not None:  # a stream step's line (U3-2)
        return "%s %s" % (search_stream_name(r), r.get("part"))
    if r.get("case") is not None:  # a settle's line (S43)
        return "settle %s" % r.get("case")
    return "the window pick" if r.get("window") == "1" else "pick %s" % r.get("pick")


def search_flow_judges(r):
    """U3-2 P1 (S41): whether a sections line is judged on its passes' product CPU plus waits: it has the judged pass's
    fields (a probe from P1 on) and its sampler read every sample (from P1b, and read at least one). Otherwise the wall
    rule judges it, as before."""
    return r.get("judged_max_ms") is not None and r.get("sampler") == "1"


def search_flow_stall(r):
    """U3-2 P1b (S41): the window pick's page-in stall, forgiven as preemption is. The pick is judged and its most judged
    pass (SEARCH_FLOW_PASS_MS or more of CPU and waits) paged in with no lock call and no gate wait, so its blocked time
    can't be one of the timed waits; with that blocked time left out of every such pass, the pick's most judged time
    (unpaged_max_ms) is under SEARCH_FLOW_PASS_MS, and its longest pass by the clock under the ceiling. Only the window
    pick, the first key after the launch (run22, run23: a cold first key's page-ins); every other pick as before, and a
    line from before P1b has no unpaged_max_ms."""
    if r.get("window") != "1" or not search_flow_judges(r):
        return False
    judged = to_float(r.get("judged_max_ms"))
    unpaged = to_float(r.get("unpaged_max_ms"))
    wall = to_float(r.get("busy_max_ms"))
    pageins = to_int(r.get("judged_pageins"))
    calls = to_int(r.get("judged_lock_calls"))
    gate = to_int(r.get("judged_gate_waits"))
    if None in (judged, unpaged, wall, pageins, calls, gate):
        return False
    return (judged >= SEARCH_FLOW_PASS_MS and unpaged < SEARCH_FLOW_PASS_MS and wall < SEARCH_FLOW_WALL_MS and
            pageins > 0 and calls == 0 and gate == 0)


def search_flow_judged_value(r):
    """The time a judged pick is held to: its most CPU and waits in a pass, or for a forgiven page-in stall (window pick
    only) the same with the stall's blocked time left out."""
    return to_float(r.get("unpaged_max_ms" if search_flow_stall(r) else "judged_max_ms"))


def search_flow_stall_text(r):
    """The page-in stall's own words: the pass's wall time, CPU, blocked time and page-ins, and the pick's most judged time
    without it."""
    return ("%s: a pass of %s ms by the clock, CPU %s ms, blocked %s ms with %s page-ins, no lock call or gate wait; "
            "the pick's most CPU and waits in a pass without it %s ms" % (
                search_flow_pick_name(r), r.get("judged_wall_ms", "-"), r.get("judged_cpu_ms", "-"),
                r.get("judged_blocked_ms", "-"), r.get("judged_pageins", "-"), r.get("unpaged_max_ms", "-")))


def search_flow_forgiven_any(r):
    """U3-2 P1b: forgiven by either rule, as the recur rule counts it: waiting to be scheduled, or the window pick's
    page-in stall."""
    return search_flow_forgiven(r) or search_flow_stall(r)


def search_flow_forgiven(r):
    """U3-2 P1: a judged pick whose longest pass was SEARCH_FLOW_PASS_MS or more by the clock, but under the ceiling, and
    whose most judged time in a pass was under SEARCH_FLOW_PASS_MS: the rest was time waiting to be scheduled. A page-in
    stall (search_flow_stall) is forgiven by its own rule, not this one."""
    wall = to_float(r.get("busy_max_ms"))
    judged = to_float(r.get("judged_max_ms"))
    return (search_flow_judges(r) and wall is not None and judged is not None and
            SEARCH_FLOW_PASS_MS <= wall < SEARCH_FLOW_WALL_MS and judged < SEARCH_FLOW_PASS_MS)


def search_flow_off_cpu(r):
    """The pick's longest pass's time off the CPU (wall minus CPU), or None."""
    wall = to_float(r.get("busy_max_ms"))
    cpu = to_float(r.get("busy_cpu_ms"))
    return None if wall is None or cpu is None else max(0.0, wall - cpu)


def search_flow_pass_problems(lines, problems, settles=False):
    """U3-2 P1 (design S41): the passes of a launch whose lines carry the judged fields. A judged pick fails when a pass's
    product CPU plus its waits (judged_max_ms) is SEARCH_FLOW_PASS_MS or more, or its longest pass by the clock is
    SEARCH_FLOW_WALL_MS or more; a pick whose sampler didn't read every sample, by the wall rule. The window pick's page-in
    stall (P1b, search_flow_stall) is held to its time without the stall, and said on its own. With
    SEARCH_FLOW_MEDIAN_PICKS judged picks or more, the launch fails when the median time off the CPU of their longest
    passes is SEARCH_FLOW_OFFCPU_MEDIAN_MS or more. With settles (S43) that median leaves out the passes' blocked time: a
    settle draws the whole panel, and its commit waits about 4.5 ms for the window server whoever ends the transaction. The
    time is in the waits held to SEARCH_FLOW_PASS_MS above; what the median is for, time no rule counts, is the rest.
    Appends the problems; returns the passing evidence's words."""
    off_cpu = "off the CPU and not in a counted wait" if settles else "off the CPU"
    judged = [r for r in lines if search_flow_judges(r)]
    unsampled = [r for r in lines if not search_flow_judges(r)]

    def worst(rows, field):
        values = [to_float(r.get(field)) for r in rows]
        values = [SEARCH_INF if v is None else v for v in values]
        top = max(values)
        return top, rows[values.index(top)]

    def worst_judged(rows):
        values = [search_flow_judged_value(r) for r in rows]
        values = [SEARCH_INF if v is None else v for v in values]
        top = max(values)
        return top, rows[values.index(top)]

    if judged:
        most, at = worst_judged(judged)
        if most >= SEARCH_FLOW_PASS_MS:
            problems.append("a pass of %s ms of CPU and waits (%s%s)" % (
                "-" if most == SEARCH_INF else "%.2f" % most, search_flow_pick_name(at), search_flow_judged_text(at)))
        wall, at = worst(judged, "busy_max_ms")
        if wall >= SEARCH_FLOW_WALL_MS:
            problems.append("a pass of %s ms by the clock, over %.0f (%s%s)" % (
                "-" if wall == SEARCH_INF else "%.2f" % wall, SEARCH_FLOW_WALL_MS, search_flow_pick_name(at),
                search_flow_busy_text(at)))
    if unsampled:
        wall, at = worst(unsampled, "busy_max_ms")
        if wall >= SEARCH_FLOW_PASS_MS:
            problems.append("a pass of %s ms with no sampled waits, by the clock (%s%s)" % (
                "-" if wall == SEARCH_INF else "%.2f" % wall, search_flow_pick_name(at), search_flow_busy_text(at)))
    offs = [(v, r) for v, r in ((search_flow_off_cpu(r), r) for r in judged) if v is not None]
    if settles:
        offs = [(max(0.0, v - (to_float(r.get("busy_blocked_ms")) or 0.0)), r) for v, r in offs]
    median = statistics.median(v for v, _ in offs) if offs else None
    if median is not None and len(offs) >= SEARCH_FLOW_MEDIAN_PICKS and median >= SEARCH_FLOW_OFFCPU_MEDIAN_MS:
        problems.append("the %s longest passes a median %.2f ms %s, over %.0f" % (
            "settles'" if settles else "picks'", median, off_cpu, SEARCH_FLOW_OFFCPU_MEDIAN_MS))
    if not judged:
        return ""
    most, at = worst_judged(judged)
    text = "; most CPU and waits in a pass %.2f ms (%s%s)" % (most, search_flow_pick_name(at), search_flow_judged_text(at))
    if median is not None:
        text += "; median %s %.2f ms" % (off_cpu, median)
    stalls = [r for r in judged if search_flow_stall(r)]
    if stalls:
        text += "; page-in stall forgiven (S41, the window pick): " + ", ".join(search_flow_stall_text(r) for r in stalls)
    forgiven = [r for r in judged if search_flow_forgiven(r)]
    if forgiven:
        text += "; forgiven, waiting to be scheduled: " + ", ".join(
            "%s %s ms by the clock, %.2f off the CPU (blocked %s, lock waits %s, page-ins %s)" % (
                search_flow_pick_name(r), r.get("busy_max_ms"), search_flow_off_cpu(r) or 0.0, r.get("busy_blocked_ms", "-"),
                r.get("busy_lock_wait_ms", "-"), r.get("busy_pageins", "-")) for r in forgiven)
    if unsampled:
        text += "; %d pick%s judged by the clock (no sampler)" % (len(unsampled), "" if len(unsampled) == 1 else "s")
    return text


def search_flow_saves_text(lines):
    """macOS's window-state saves in the lines' passes (K6): how many and the longest, left out of every pass's times. Empty
    with none, or for lines from before the probe timed them."""
    saves = sum(to_int(r.get("state_saves")) or 0 for r in lines)
    if not saves:
        return ""
    return "; macOS saved its windows' state %s, %.2f ms at most, left out" % (
        "once" if saves == 1 else "%d times" % saves, max(to_float(r.get("state_save_max_ms")) or 0.0 for r in lines))


def search_flow_judged_text(r):
    """U3-2 P1: the judged pass's parts: its wall time, when it began from the pick's first key, its CPU, the probe's own
    CPU in it (left out) and its waits."""
    return (": wall %s ms at %s ms, CPU %s ms, the probe's own %s ms, waits %s ms" % (
        r.get("judged_wall_ms", "-"), r.get("judged_at_ms", "-"), r.get("judged_cpu_ms", "-"), r.get("judged_probe_ms", "-"),
        r.get("judged_wait_ms", "-")))


def search_flow_busy_text(r):
    """U3-1 P6 review: what ran in a pick's longest pass, from its sections line: when it began from the pick's first key
    and after how many keys, its CPU time (the rest off the CPU), and its share of the element's refreshes, Local's
    deliveries and the trial's typing (a key's insertText, its refresh inside it). Empty for a line from before."""
    if r.get("busy_cpu_ms") is None:
        return ""
    text = (": at %s ms after %s keys, CPU %s ms, %s refreshes %s ms, Local's deliveries %s ms, %s keys typed %s ms; the "
            "pick's most CPU in a pass %s ms" % (r.get("busy_at_ms", "-"), r.get("busy_key", "-"), r.get("busy_cpu_ms", "-"),
                                                 r.get("busy_refreshes", "-"), r.get("busy_refresh_ms", "-"),
                                                 r.get("busy_deliver_ms", "-"), r.get("busy_keys", "-"),
                                                 r.get("busy_type_ms", "-"), r.get("cpu_max_ms", "-")))
    if r.get("busy_probe_ms") is None:
        return text
    # U3-2 P1: the rest of it, CPU but where named.
    return text + (", the probe's own %s ms, blocked %s ms (the probe's %s, %s samples), %s lock calls %s ms with %s off "
                   "the CPU (%s gate waits), host %s ms, Local %s ms, cover %s ms, %s page-ins, a trial worker %s; draw "
                   "after a pass at most %s ms; load %s" % (
                       r.get("busy_probe_ms"), r.get("busy_blocked_ms", "-"), r.get("busy_probe_blocked_ms", "-"),
                       r.get("busy_samples", "-"), r.get("busy_lock_calls", "-"), r.get("busy_lock_ms", "-"),
                       r.get("busy_lock_wait_ms", "-"), r.get("busy_gate_waits", "-"), r.get("busy_host_ms", "-"),
                       r.get("busy_local_ms", "-"), r.get("busy_cover_ms", "-"), r.get("busy_pageins", "-"),
                       "running" if r.get("busy_ref") == "1" else "idle", r.get("draw_max_ms", "-"), r.get("load1", "-")))


SEARCH_FLOW_GLASS = "Glass shot: Glass off for the light and dark shots, on for the Glass shot, which differs from the dark one"


def search_flow_check_glass(launch):
    """U3-1 P3 review (run17): the PNG lines say Glass was off (glass=0, the results view's own_blur=0) for the light and
    dark shots and on (glass=1, own_blur=1) for the Glass shot, with Reduce Transparency off; and the Glass PNG isn't the
    dark one byte for byte (both taken dark). run17's sandbox profile had glass_background 1, so all three were Glass and
    the Glass shot matched the dark one."""
    what = SEARCH_FLOW_GLASS
    pngs = {r.get("file"): r for r in search_records(launch, "search_flow_png")}
    names = (("search-sections-light.png", "0"), ("search-sections-dark.png", "0"), ("search-sections-glass.png", "1"))
    problems = []
    for name, want in names:
        r = pngs.get(name)
        if r is None:
            problems.append("no %s line" % name)
        elif r.get("status") != "ok":
            problems.append("%s FAILED (%s)" % (name, r.get("reason", "-")))
        elif "glass" not in r:
            problems.append("%s has no glass= field (a probe from before the Glass fix)" % name)
        elif r.get("reduce") == "1":
            problems.append("%s with Reduce Transparency on: no Glass to see" % name)
        elif r.get("glass") != want or r.get("own_blur") != want:
            problems.append("%s with glass=%s own_blur=%s (want %s)" % (name, r.get("glass", "-"), r.get("own_blur", "-"),
                                                                         want))
    written = all(pngs.get(name, {}).get("status") == "ok" for name in ("search-sections-dark.png",
                                                                        "search-sections-glass.png"))
    if written:
        try:
            with open(os.path.join(launch.folder, "search-sections-dark.png"), "rb") as f:
                dark = f.read()
            with open(os.path.join(launch.folder, "search-sections-glass.png"), "rb") as f:
                glass = f.read()
            if dark == glass:
                problems.append("the Glass PNG is the dark one, byte for byte")
        except OSError as e:
            problems.append("a PNG couldn't be read (%s)" % e.strerror)
    evidence = "; ".join(problems) if problems else (
        "light and dark with Glass off, the Glass shot with it on (the results view's own glass); the Glass PNG differs "
        "from the dark one")
    return (what, not problems, evidence)


SEARCH_FLOW_STRIP = "Field and strip drawn in every shot: the typed text in the field, the strip's line, nothing over them"


def search_flow_check_strip(launch):
    """U3-1 P4 (run18): in every PNG the field and the strip show (each view not hidden, alpha 1, in the root) and are
    drawn: their pixels, inset from the edges, not one flat colour (bar_drawn, strip_drawn); and the field holds the typed
    text. run18's Glass-off shots had neither: the results' fill, unclipped since macOS 14, painted over them."""
    what = SEARCH_FLOW_STRIP
    pngs = [r for r in search_records(launch, "search_flow_png") if r.get("status") == "ok"]
    if not pngs:
        return (what, False, "no PNG")
    problems = []
    for r in pngs:
        name = r.get("file", "-")
        if "bar_drawn" not in r:
            problems.append("%s: no strip facts (a probe from before the strip check)" % name)
            continue
        said = [words for key, words in (("bar_view", "the field's view hidden or out of place"),
                                         ("strip_view", "the strip's view hidden or out of place"),
                                         ("field_text_ok", "the field's text isn't the typed text")) if r.get(key) != "1"]
        if r.get("bar_drawn") != "1":
            said.append("the field not drawn (spread %s)" % r.get("bar_spread", "-"))
        if r.get("strip_drawn") != "1":
            said.append("the strip not drawn (spread %s)" % r.get("strip_spread", "-"))
        if said:
            problems.append("%s: %s%s" % (name, ", ".join(said),
                                          "; the results don't clip" if r.get("results_clips") == "0" else ""))
    if problems:
        return (what, False, "; ".join(problems))
    least = lambda key: min(to_int(r.get(key), 0) for r in pngs)
    return (what, True, "%d shots: the field (spread %d at the least) and the strip (%d) drawn, the field's text the typed "
            "text" % (len(pngs), least("bar_spread"), least("strip_spread")))


def search_flow_check_focus(launch):
    """U3-1 P3 (M3, D5): Down into the first row (the mark on Local, the cover kept a hop later), Up and Esc back to the
    field, focus in the Browser uncovers, the field covers again, and with the field empty Down goes to the Browser."""
    names = (("covered", "covered before"), ("down_row", "Down to the first row"), ("mark_local", "mark on Local"),
             ("cover_kept", "cover kept"), ("up_field", "Up to the field"), ("esc_field", "Esc to the field"),
             ("cover_after_keys", "covered after the keys"), ("uncovered", "the Browser uncovers"),
             ("recovered", "the field covers again"), ("empty_down", "empty field Down to the Browser"))

    def words(r):
        if r.get("why"):
            return r.get("why")
        bad = [label for key, label in names if r.get(key) == "0"]
        text = "first usable item %s; Down, Up, Esc, the Browser's focus and back%s" % (
            r.get("first", "-"), "" if r.get("empty_down") != "-1" else " (no embedded Browser: no empty Down)")
        return text + ("; failed: " + ", ".join(bad) if bad else ", as expected")

    return search_flow_step_check(launch, "focus", "Cover follows focus: Down, Up and Esc keep it; the Browser's focus "
                                  "uncovers", words)


def search_flow_check_uncover(launch):
    """U3-1 P3 (D6): every Show's Return uncovers, and so does a Return with no matches."""
    what = "Return uncovers: every Show and a no-match Return"
    shows = search_records(launch, "search_flow_show")
    if not shows:
        return (what, False, "no Show")
    if any("uncovered" not in r for r in shows):
        return (what, False, "no uncovered field on the Shows (a probe from before U3-1 P3)")
    covered = [r for r in shows if r.get("uncovered") != "1"]
    nomatch = search_flow_steps(launch).get("nomatch")
    problems = []
    if covered:
        problems.append("%d of %d Shows left it covered (first: show %s)" % (len(covered), len(shows),
                                                                           covered[0].get("show")))
    if nomatch is None:
        problems.append("no nomatch step")
    elif nomatch.get("ok") != "1":
        failed = [label for key, label in (("returned", "Return"), ("settled", "settled"), ("notice", "no-matches notice"),
                                           ("uncovered", "uncovered")) if nomatch.get(key) == "0"]
        problems.append("the no-match Return: %s" % (nomatch.get("why") or "failed: " + ", ".join(failed)))
    evidence = "; ".join(problems) if problems else "%d Shows uncovered; the no-match Return showed its notice and " \
        "uncovered" % len(shows)
    return (what, not problems, evidence)


def search_flow_check_prompt(launch):
    return search_flow_step_check(
        launch, "prompt", "Return with Browsing off shows the prompt and writes nothing",
        lambda r: "prompt %s, its buttons %s, resolving %s; playlists %s, Browser %s" % (
            "shown" if r.get("notice") == "1" else "MISSING",
            "shown" if r.get("buttons") == "1" else ("-" if r.get("buttons") is None else "MISSING"),
            "no" if r.get("showing") == "0" else "YES",
            "kept" if r.get("playlists_same") == "1" else "CHANGED", "kept" if r.get("browser_same") == "1" else "CHANGED"))


def search_flow_check_show(launch):
    shows = search_records(launch, "search_flow_show")
    bad = [r for r in shows if r.get("ok") != "1"]

    def words(r):
        text = "%s of %s Shows: the Browser holds the hits as a search with its label" % (r.get("shows_ok", "-"),
                                                                                        r.get("shows", "-"))
        if bad:
            b = bad[0]
            # strip_ok from D455's cap's removal (W18b); cap_ok on a label from before it.
            reasons = [k for k in ("count_ok", "kind_ok", "label_ok", "gen_ok", "holds", "strip_ok", "cap_ok", "responder", "focus",
                                   "same_browser", "settled", "came") if b.get(k) == "0" and not (
                                       k in ("responder", "focus") and b.get("embedded") == "0")]
            text += "; show %s: %s (hits %s, count %s)" % (b.get("show"), ", ".join(reasons) or "-", b.get("hits"),
                                                         b.get("count"))
        return text

    return search_flow_step_check(launch, "show", "Return shows the hits in the Browser and focuses it", words)


def search_flow_check_undo(launch):
    return search_flow_step_check(
        launch, "undo", "Cmd+Z goes back one Show, Cmd+Shift+Z forward",
        lambda r: r.get("why") or "undo %s, back one Show %s; redo %s, the last again %s" % tuple(
            "yes" if r.get(k) == "1" else "NO" for k in ("key_undo", "back_one_show", "key_redo", "redo_last")))


# U3-1 P4's row verbs, in the probe's order (OpenPathProbe.mm's kFlowVerbs), and how the evidence names each.
SEARCH_FLOW_VERBS = ("Row verbs: Return and Shift+Return play a track's rows from it, Option+Return shows them, an album's "
                     "and an artist's Return shows its tracks, Q queues, Show all shows every hit")
SEARCH_FLOW_VERB_OFF = "Row verb with Browsing off shows the prompt and writes nothing"
FLOW_VERBS = (("return_track", "Return on the second track"), ("shift_return_track", "Shift+Return on the second track"),
              ("option_return_track", "Option+Return on the first track"), ("return_album", "Return on the first album"),
              ("option_return_album", "Option+Return on the first album"), ("return_artist", "Return on the first artist"),
              ("q_track", "Q on the first track"), ("show_all", "Show all"))
FLOW_VERB_FLAGS = (("pressed", "not pressed"), ("came", "no outcome"), ("count_ok", "count"), ("kind_ok", "kind"),
                   ("label_ok", "label"), ("entity_ok", "entity"), ("gen_ok", "generation"), ("holds", "list not held"),
                   ("panel_ok", "the panel doesn't show it"), ("uncovered", "still covered"), ("responder", "not focused"),
                   ("focus", "not at its first item"), ("item_ok", "not the row's track"), ("via_ok", "via"),
                   ("cover_kept", "uncovered"), ("undo", "undo"), ("redo", "redo"))


def search_flow_verb_why(r):
    """What failed in one verb line: its why, the flags that say 0, and the counts that aren't one."""
    if r.get("why"):
        return r.get("why")
    reasons = [words for key, words in FLOW_VERB_FLAGS if r.get(key) == "0"]
    if r.get("count_ok") == "0":
        reasons[reasons.index("count")] = "count %s, want %s" % (r.get("count", "-"), r.get("want", "-"))
    for key, words in (("starts_delta", "starts"), ("plays_delta", "plays"), ("queues_delta", "queues")):
        if key in r and r.get(key) != "1":
            reasons.append("%s %s" % (words, r.get(key)))
    if r.get("result") not in (None, "0"):
        reasons.append("the router's result %s" % r.get("result"))
    if r.get("lock_reached") not in (None, "0"):
        reasons.append("the lock reached")
    if r.get("container") not in (None, "-") and r.get("container_resolves") != "1":
        reasons.append("Local's container resolves %s" % r.get("container_resolves", "-"))
    if r.get("start_ok") == "0":
        reasons.append("start %s" % r.get("start", "-"))
    if r.get("playing") == "1":
        reasons.append("playing")
    if r.get("guard_stops") not in (None, "0"):
        reasons.append("guard stops %s" % r.get("guard_stops"))
    return ", ".join(reasons) or "failed"


def search_flow_check_verbs(launch):
    """U3-1 P4 (design 3.3): each verb on one of Local's rows did what its line says, the step ok."""
    what = SEARCH_FLOW_VERBS
    lines = {r.get("verb"): r for r in search_records(launch, "search_flow_verb")}
    if not lines:
        return (what, False, "no verb lines (a probe from before U3-1 P4)")
    problems = []
    missing = [verb for verb, _ in FLOW_VERBS if verb not in lines]
    if missing:
        problems.append("no %s line" % ", ".join(missing))
    for verb, words in FLOW_VERBS:
        r = lines.get(verb)
        if r is not None and r.get("ok") != "1":
            problems.append("%s: %s" % (words, search_flow_verb_why(r)))
    step = search_flow_steps(launch).get("verbs")
    if step is None:
        problems.append("no verbs step")
    elif step.get("ok") != "1" and not problems:
        problems.append("the verbs step failed (%s of %s)" % (step.get("verbs_ok", "-"), step.get("verbs", "-")))
    if problems:
        return (what, False, "; ".join(problems))

    def g(verb, key):
        return lines[verb].get(key, "-")

    def ms(text):
        value = to_float(text)
        return "-" if value is None else "%.1f" % value

    fork = to_int(g("return_track", "fork_us"))
    evidence = ("%s: Now Playing %s tracks from row %s (fork %s ms), Shift+Return the same; %s: the Browser %s tracks; the "
                "first album: %s tracks in %s ms (Local's pass %s ms), Option+Return %s; the first artist: %s tracks in %s "
                "ms; Q: %s queued; Show all: %s. Each Show uncovered, with one undo point") % (
        FLOW_VERBS[0][1], g("return_track", "count"), g("return_track", "start").partition(":")[2],
        "-" if fork is None else "%.2f" % (fork / 1000.0), FLOW_VERBS[2][1], g("option_return_track", "count"),
        g("return_album", "count"), ms(g("return_album", "resolve_ms")), ms(g("return_album", "container_ms")),
        g("option_return_album", "count"), g("return_artist", "count"), ms(g("return_artist", "resolve_ms")),
        g("q_track", "queued"), "{:,}".format(to_int(g("show_all", "count"), 0)))
    return (what, True, evidence)


def search_flow_check_verb_off(launch):
    """U3-1 P4, mode 0: a row's Return with Browsing off shows the prompt; nothing resolved, written, played, queued or
    shown, no Now Playing; [Not Now] clears it."""
    return search_flow_step_check(
        launch, "verb_off", SEARCH_FLOW_VERB_OFF,
        lambda r: r.get("why") or ("Return on the first track: prompt %s, its buttons %s, resolving %s, played, queued or "
                                   "shown %s, Now Playing %s; playlists %s, Browser %s; [Not Now] cleared it: %s") % (
            "shown" if r.get("notice") == "1" else "MISSING" if r.get("pressed") == "1" else "MISSING (no row pressed)",
            "shown" if r.get("buttons") == "1" else "MISSING", "no" if r.get("showing") == "0" else "YES",
            "nothing" if r.get("nothing") == "1" else "SOMETHING", "none" if r.get("no_np") == "1" else "MADE",
            "kept" if r.get("playlists_same") == "1" else "CHANGED", "kept" if r.get("browser_same") == "1" else "CHANGED",
            "yes" if r.get("dismissed") == "1" else "NO"))


def search_flow_check_empty(launch):
    return search_flow_step_check(
        launch, "empty", "Empty Return leaves the Browser as it was",
        lambda r: "Browser %s, origin %s, notice %s" % ("kept" if r.get("browser_same") == "1" else "CHANGED",
                                                       "kept" if r.get("gen_same") == "1" else "CHANGED",
                                                       "none" if r.get("no_notice") == "1" else "SHOWN"))


def search_flow_check_turn_on(launch):
    """Mode 0's [Turn On Browsing] (U2-2): the switch the click's one setting written, once (the router's owner keys for
    the Browser it makes are counted apart), the Browser made at the click and the Return shown into it, no Now Playing
    yet."""
    def words(r):
        if r.get("why"):
            return r.get("why")
        return ("writes %s: the switch %s, the router's owner keys %s, view state %s, others %s (the switch alone: %s); "
                "the switch %s -> %s, "
                "the old key %s -> %s; the Browser %s, %s tracks; Now Playing %s; playlists %s -> %s" % (
                    r.get("writes", "-"), r.get("switch_writes", "-"), r.get("owner_writes", "-"),
                    r.get("view_writes", "-"), r.get("other_writes", "-") + ("" if r.get("other_keys", "-") == "-" else " [%s]" % r.get("other_keys")),
                    "yes" if r.get("only_switch") == "1" else "NO", r.get("stored_before", "-"),
                    r.get("stored", "-"), r.get("legacy_before", "-"), r.get("legacy", "-"),
                    "made at the click" if r.get("browser_made") == "1" and r.get("browser_before") == "0" else
                    ("there before" if r.get("browser_before") == "1" else "MISSING"), r.get("count", "-"),
                    "not yet" if r.get("np_now") == "0" and r.get("np_before") == "0" else "THERE",
                    r.get("playlists_before", "-"), r.get("playlists", "-")))
    return search_flow_step_check(
        launch, "turn_on", "Turn On Browsing writes the switch alone; the Browser appears and the Return shows", words)


def search_flow_check_first_play(launch):
    """Mode 0's fork after the turn-on: the first Play makes Now Playing (np_made), recorded, nothing plays."""
    what = "The first Play makes Now Playing (recorded, nothing plays)"
    r = search_flow_steps(launch).get("fork")
    if r is None:
        return (what, False, "no fork step")
    made = r.get("np_made") == "1"
    return (what, r.get("ok") == "1" and made,
            r.get("why") or "Now Playing %s, %s tracks, start %s, playing %s" % (
                "made by it" if made else ("NOT made by it" if r.get("np_made") == "0" else "not recorded"),
                r.get("np_count", "-"), r.get("start", "-"), r.get("playing", "-")))


def search_flow_check_fork(launch):
    return search_flow_step_check(
        launch, "fork", "Return in the Browser forks into Now Playing (recorded, nothing plays)",
        lambda r: r.get("why") or "start %s, Now Playing %s tracks, the Browser's list %s, playing %s" % (
            r.get("start", "-"), r.get("np_count", "-"), "yes" if r.get("np_same") == "1" else "NO", r.get("playing", "-")))


def search_flow_check_drag(launch):
    return search_flow_step_check(
        launch, "drag", "A drag from the Browser carries its rows' entities in order",
        lambda r: r.get("why") or "%s of %s the same, in order, %s read back" % (r.get("same", "-"), r.get("rows", "-"),
                                                                                 r.get("read", "-")))


SEARCH_FLOW_ROW_DRAG = "A result-row drag: a track row's one item, Local's entity and its file, Copy; no album drag"


def search_flow_check_row_drag(launch):
    """U3-1 P5 (D26): Local's track row 0's dragging item, written and read back: one entity, Local's src, the row's
    location and subsong, public.file-url the track's file, the plain text (if any) the location, Copy in both contexts;
    album row 0 drags nothing. K4: public.file-url among the board's types and one file from a FileURLsOnly read, the
    track's. Whether the drag has the host's stats and the path goes through a link is said, not judged. A launch from
    before K4 has none of the five, and is judged as it was."""
    def words(r):
        if r.get("why"):
            return r.get("why")
        names = (("src_local", "Local's src"), ("loc_same", "the row's location"), ("sub_same", "its subsong"),
                 ("file_url", "a file URL"), ("file_same", "the track's file"), ("mask_copy", "Copy"))
        bad = [label for key, label in names if r.get(key) != "1"]
        if r.get("read") != "1":
            bad.insert(0, "%s entities read" % r.get("read", "-"))
        if r.get("text") == "other":
            bad.append("plain text not the location")
        read_back = "urls_only" in r
        if read_back:
            if r.get("types_file_url") != "1":
                bad.append("no public.file-url among the types")
            if r.get("urls_only") != "1":
                bad.append("%s files from a file-URL read" % r.get("urls_only"))
            elif r.get("url_same") != "1":
                bad.append("a file-URL read gives another file")
        if r.get("album_drag") != "0" or r.get("album_item", "-1") == "-1":
            bad.append("no album row" if r.get("album_item", "-1") == "-1" else "an album row drags")
        text = "track row 0: %s, text %s" % (r.get("kind", "-"), r.get("text", "-"))
        if read_back:
            text += ", the host's stats %s, %s" % ("known" if r.get("stats_known") == "1" else "unknown",
                                                   "through a link" if r.get("via_link") == "1" else "no link")
        return text + ("; failed: " + ", ".join(bad) if bad else
                       "; 1 entity, Local's src, the row's location and subsong, the track's file URL, Copy%s; album row 0 "
                       "drags nothing" % (", the same file from a file-URL read" if read_back else ""))
    return search_flow_step_check(launch, "row_drag", SEARCH_FLOW_ROW_DRAG, words)


def search_flow_check_find(launch):
    """H4 (design S37): Cmd+F in the Browser panel finds the last Show's text: n of m (m the Browser's count when the
    own engine's rule is the find's), Return and Cmd+Shift+G step, Esc selects and focuses the current match; then
    Cmd+Shift+F's first step focuses the element's field."""
    def words(r):
        if r.get("why"):
            return r.get("why")
        names = (("took", "Cmd+F"), ("typed", "typed"), ("ready", "index"), ("count_ok", "count"),
                 ("first_ok", "first match"), ("marks", "marks"), ("status_ok", "n of m"), ("next_ok", "Return"),
                 ("g_took", "Cmd+Shift+G taken"), ("previous_ok", "Cmd+Shift+G"), ("closed", "Esc closed"),
                 ("selected", "selected"), ("focused", "focused"), ("responder", "view first responder"),
                 ("host_focus", "host focus"), ("host_selected", "host selection"), ("shortcut", "Cmd+Shift+F"),
                 ("field_focused", "search field focused"))
        bad = [label for key, label in names if r.get(key) == "0"]
        text = "%s of %s Browser tracks found (%s)" % (
            r.get("count", "-"), r.get("browser_count", "-"),
            "every one expected: own engine, plain words" if r.get("comparable") == "1" else "at least one expected")
        return text + ("; failed: " + ", ".join(bad) if bad else "; steps, Esc and Cmd+Shift+F as expected")
    return search_flow_step_check(
        launch, "find", "Cmd+F finds in the Browser panel, Esc selects the match; Cmd+Shift+F goes to the field", words)


def search_flow_check_draw(launch):
    draws = search_flow_draws(launch)
    timed = [d["ms"] for d in draws if d["pair"] and d["warm"]]
    missing = sum(1 for d in draws if d["pair"] and d["warm"] and d["ms"] is None)
    values = [SEARCH_INF if v is None else v for v in timed]
    what = "Return to the first grouped draw: p95 < %.0f ms near 10k hits, warm" % SEARCH_FLOW_DRAW_MS
    if not values:
        return (what, False, "no warm Show timed")
    p95 = nearest_rank_value(values, 0.95)
    hits = sorted({d["hits"] for d in draws if d["pair"]})
    evidence = "p95 %s ms over %d Shows at %s hits" % ("-" if p95 == SEARCH_INF else "%.1f" % p95, len(values),
                                                       " and ".join("{:,}".format(h) for h in hits))
    if missing:
        evidence += "; %d with no grouped draw" % missing
    return (what, p95 < SEARCH_FLOW_DRAW_MS, evidence)


def nearest_rank_value(values, share):
    ordered = sorted(values)
    rank = max(1, int(math.ceil(share * len(ordered))))
    return ordered[min(rank, len(ordered)) - 1]


SEARCH_FLOW_SPLIT_LINES = ("Split lines: Library and Elsewhere at every settled pick, each the index's part by Local's "
                           "rule, together its hits; the mark on Library, no Local line, two headers")
SEARCH_FLOW_SPLIT_SHOW = "Show all under Library and Elsewhere: the Browser holds that source's count"
SEARCH_FLOW_SPLIT_MENU = ("The strip's menu: the two search modes, Preview checked, Split Local Results (Test), checked, its "
                          "tooltip, and Preferences; anywhere on the strip, none outside it")
SEARCH_FLOW_SPLIT_KEYS = ("Right in the field, Left and Right in the Browser and a click on a source's line show that source's "
                          "tracks; a new search starts at the first source")


def search_flow_check_split_lines(launch):
    """U3-1 P6: each pick's two lines once both sources ended: each count the reference's part (its hits kept before the
    library's end are Library's), the two summing to its hits, the mark on Library, no "Local" line, and the results
    under a Library and an Elsewhere header, every item under its own source's. Whether any pick hit the library is
    reported, not judged: the sandbox library is 15 files."""
    records = search_records(launch, "search_flow_split_lines")
    if not records:
        return (SEARCH_FLOW_SPLIT_LINES, False, "no split lines")
    problems = []
    for r in records:
        # match=-1: the reference can't say (core syntax under the own engine), as the typing check counts it.
        comparable = r.get("match") != "-1"
        wrong = [what for what, bad in (
            ("not settled", r.get("settled") != "1"), ("counts %s and %s against the index's %s and %s" % (
                r.get("lib"), r.get("else"), r.get("ref_lib"), r.get("ref_else")), comparable and r.get("match") != "1"),
            ("not summing to %s" % r.get("ref"), comparable and r.get("sum_ok") != "1"),
            ("the mark not on Library", r.get("marked_lib") != "1" or r.get("marked_else") != "0"),
            ("a Local line", r.get("local_line") != "0"),
            ("headers %s" % r.get("headers"), r.get("headers_ok") != "1")) if bad]
        if wrong:
            problems.append("pick %s: %s" % (r.get("pick"), ", ".join(wrong)))
    hit = [r for r in records if (to_int(r.get("ref_lib"), 0) or 0) > 0]
    unknown = sum(1 for r in records if r.get("match") == "-1")
    if unknown == len(records):
        problems.append("no pick comparable")
    evidence = "; ".join(problems) if problems else (
        "%d picks: each part the index's, summing to its hits%s; the mark on Library; headers Library, Elsewhere; "
        "Library hits in %d of them" % (len(records), " (%d not comparable)" % unknown if unknown else "", len(hit)))
    return (SEARCH_FLOW_SPLIT_LINES, not problems, evidence)


def search_flow_check_split_show(launch):
    """U3-1 P6: each source's Show all for the pick with the most Library hits: the Browser holds the count its line
    says, as a search from Local. A source whose line counts no hits has no Show all, which is right; one must have
    been pressed."""
    step = search_flow_steps(launch).get("split_show")
    shows = search_records(launch, "search_flow_split_show")
    if step is None:
        return (SEARCH_FLOW_SPLIT_SHOW, False, "no split_show step")
    words = []
    for r in shows:
        if r.get("pressed") == "1":
            words.append("%s %s of %s%s" % (r.get("source"), r.get("count"), r.get("want"),
                                            "" if r.get("ok") == "1" else " (NOT ok: came %s, entity %s, gen %s)" % (
                                                r.get("came"), r.get("entity_ok"), r.get("gen_ok"))))
        else:
            words.append("%s no Show all (%s hits)%s" % (r.get("source"), r.get("want"),
                                                          "" if r.get("ok") == "1" else ", NOT ok"))
    passed = step.get("ok") == "1" and len(shows) == 2 and all(r.get("ok") == "1" for r in shows)
    return (SEARCH_FLOW_SPLIT_SHOW, passed, "; ".join(words) if words else "no Show all")


def search_flow_check_split_keys(launch):
    """S46: not tested, and no failure, where the pick has no hits in one of the sources."""
    return search_flow_step_check(launch, "split_keys", SEARCH_FLOW_SPLIT_KEYS, lambda r: (
        "Library %s, Elsewhere %s: Right %s, Return %s, the Browser's Left %s and Right %s, the click %s, the new search %s" % (
            r.get("lib"), r.get("else"), r.get("right"), r.get("return"), r.get("browser_left"), r.get("browser_right"),
            r.get("click"), r.get("fresh")) if r.get("tested") == "1" else
        "NOT TESTED: Library %s hits, Elsewhere %s" % (r.get("lib"), r.get("else"))))


def search_flow_check_split_menu(launch):
    return search_flow_step_check(launch, "split_menu", SEARCH_FLOW_SPLIT_MENU, lambda r: (
        "menu %s, %s items; modes %s; the split's title %s, checked %s, tooltip %s; off the lines %s; outside none %s" % (
            r.get("menu"), r.get("items"), r.get("modes_ok"), r.get("title_ok"), r.get("on"), r.get("tooltip_ok"),
            r.get("off_lines"), r.get("outside_none"))))


# S43's Back to the results, in the probe's order (OpenPathProbe.mm's kFlowBacks), and how the evidence names each.
SEARCH_FLOW_BACK = ("Back to the results: Backspace in the Browser brings a held Show's results back, the Browser as it was, and "
                    "the same Return then writes nothing")
FLOW_BACKS = (("field", "after Return's Show"), ("row", "after a row's Show"), ("command", "Cmd+Backspace"),
              ("sorted", "after a sort of the Browser"), ("put_back", "a track taken out and put back"),
              ("edited", "after an edit"), ("typed_again", "the same text typed again"),
              ("rebuilt", "Local's index rebuilt"),
              ("other_show", "another Show in the Browser"))
# The flags every case's line has, then each case's own, with what a 0 means. cover, focus, swallowed, hashes, again_shows,
# new_shows and remove_item aren't flags of that kind: search_flow_back_why reads them.
FLOW_BACK_FLAGS = (("shown", "the Show didn't come"), ("replaced", "the other Show didn't come"),
                   ("forward_kept", "Forward Delete did something"), ("menu", "no track menu"),
                   ("sorted", "the Browser wasn't sorted"), ("gone", "not nothing with a track out"),
                   ("typed", "the other text didn't settle"), ("rebuilt", "the index didn't change"),
                   ("uncovered_before", "covered before the key"),
                   ("taken", "the key not taken"), ("text_whole", "the field's text not whole after a repeat"),
                   ("row_ok", "another row"), ("count_ok", "a count not the text's"),
                   ("control", "a fresh Backspace didn't delete one character in the field"),
                   ("caret_end", "the caret not at the text's end"),
                   ("again", "no second Return"), ("again_kept", "the Browser changed by the second Return"),
                   ("again_uncovered", "still covered after it"), ("again_responder", "the Browser not focused after it"),
                   ("new_shown", "the new Show didn't come"), ("uncovered", "still covered after the new Show"))
FLOW_BACK_HASHES = {"sorted": "0", "put_back": "1"}  # the cases whose hold reads are counted


def search_flow_back_why(case, r):
    """What failed in one case's line: the flags that say 0, where the focus went, and the counts that aren't the case's."""
    reasons = [words for key, words in FLOW_BACK_FLAGS if r.get(key) == "0"]
    if r.get("kept") == "0":
        reasons.append("the Browser changed, %s removed" % r.get("removed", "-"))
    cover, focus = ("0", "browser") if case == "other_show" else ("1", "row" if case == "row" else "field")
    if r.get("cover") != cover:
        reasons.append("the results %s" % ("cover" if cover == "0" else "don't cover"))
    if r.get("focus") != focus:
        reasons.append("the focus in %s, not %s" % (r.get("focus", "-"), focus))
    if cover == "1" and r.get("swallowed") != "1":
        reasons.append("a repeat not swallowed")
    if case in FLOW_BACK_HASHES and r.get("hashes") != FLOW_BACK_HASHES[case]:
        reasons.append("%s set hashes, not %s" % (r.get("hashes", "-"), FLOW_BACK_HASHES[case]))
    if r.get("again_shows", "0") != "0":
        reasons.append("the second Return wrote %s Shows" % r.get("again_shows"))
    if r.get("new_shows", "1") != "1":
        reasons.append("that Return wrote %s Shows" % r.get("new_shows"))
    if r.get("remove_item", "0") != "0":
        reasons.append("Remove in the track menu")
    if r.get("playing") == "1":
        reasons.append("playing")
    if r.get("guard_stops") not in (None, "0"):
        reasons.append("guard stops %s" % r.get("guard_stops"))
    return ", ".join(reasons) or "failed"


def search_flow_check_browser_back(launch):
    """S43 (K1): each case's line ok, then the step, which also put the last Show back for the steps after."""
    what = SEARCH_FLOW_BACK
    lines = {r.get("case"): r for r in search_records(launch, "search_flow_back")}
    step = search_flow_steps(launch).get("browser_back")
    if not lines and step is None:
        return (what, False, "no browser_back step")
    problems = []
    missing = [case for case, _ in FLOW_BACKS if case not in lines]
    if missing:
        problems.append("no %s line" % ", ".join(missing))
    for case, words in FLOW_BACKS:
        r = lines.get(case)
        if r is not None and r.get("ok") != "1":
            problems.append("%s: %s" % (words, search_flow_back_why(case, r)))
    if step is None:
        problems.append("no browser_back step")
    elif step.get("last_show") != "1":
        problems.append("the last Show wasn't put back")
    elif step.get("ok") != "1" and not problems:
        problems.append("the step failed (%s of %s)" % (step.get("cases_ok", "-"), step.get("cases", "-")))
    if problems:
        return (what, False, "; ".join(problems))
    return (what, True, (
        "to the field after Return's Show, to its row after a row's, by Cmd+Backspace, after a sort (by the %s, no hash) and "
        "after a track was taken out (nothing then) and put back (1 hash), to the field after an edit; 0 removed, a repeat "
        "swallowed and the text whole, each same Return wrote 0 Shows; the same text typed again wrote 1, and so did the same "
        "Return after Local's index was rebuilt; nothing after another Show; no Remove in the track menu") % lines["sorted"].get("by", "-"))


# S43's links to the album and the artist (K6), each launch's step with its cases in the probe's order (OpenPathProbe.mm's
# kFlowLinks), and how the evidence names each case.
FLOW_LINKS = {
    "browser_link": (
        "Album and artist links in the Browser: a hover only over the text and not under the results, a click's one Show past "
        "the double-click interval, and none after a double-click, a key, an edit, a Cmd-click or a drag",
        (("list_hover", "the hover"), ("list_covered", "the hover under the results"), ("list_album", "a click on an album"),
         ("list_held", "the same album again"), ("list_back", "Backspace after it"), ("list_double", "a double-click"),
         ("list_key", "a key in the wait"), ("list_edit", "an edit in the wait"), ("list_command", "a Cmd-click"),
         ("list_drag", "a drag"), ("list_header", "a click on a heading"), ("list_menu", "the track menu's Go to Album"),
         ("rows_artist", "a click on an artist in Rows"))),
    "plain_link": (
        "Album and artist links in a plain panel: an artist's or an album's Show into the Browser with the panel's playlist "
        "kept, no link in a heading, a drag and a double-click as on the row's other text, in List and Rows",
        (("list_artist", "a click on an artist"), ("list_header", "a click on a heading"), ("list_drag", "a drag"),
         ("list_double", "a double-click"), ("list_key", "a key during the resolve"),
         ("rows_artist", "a click on an artist in Rows"), ("rows_album", "a click on Rows' Album column"),
         ("rows_header", "a click on a heading in Rows"), ("rows_drag", "a drag in Rows"),
         ("rows_double", "a double-click in Rows"), ("list_added", "a track just added"))),
    "shell_link": (
        "A link from the shell's Playlist page brings up the Browser page with its Show, also when the Browser holds it, and "
        "nothing when no track has the key",
        (("page", "the Playlist page"), ("cold", "a click on an artist there"), ("held", "the same artist again"),
         ("unknown", "a key no track has"))),
    "split_link": (
        "With Local split a navigation shows the album's or artist's tracks from both Library and Elsewhere",
        (("container", "a navigation to an album or an artist"),)),
}
# A check's result when its launch ran well but had nothing to check the point with: true, as nothing failed, and said
# instead of pass.
FLOW_NOT_TESTED = "not tested"
# The flags a case's line may have, with what a 0 means. Not here: what search_flow_link_why reads by its value.
FLOW_LINK_FLAGS = (
    ("came", "the Show didn't come"), ("typed", "the text didn't settle"), ("index_ok", "another track hovered"),
    ("gone", "the hover kept once the mouse left"), ("pending", "no wait began"), ("cancelled", "the wait not dropped"),
    ("moved", "the focus not one further"), ("added", "the track not added"), ("none_pending", "a click waits"),
    ("pressed", "the press on no link"), ("began", "didn't begin"), ("sent", "the item not sent"),
    ("origin_ok", "the Show not that album's or artist's"), ("query_ok", "its query not the field's text"),
    ("focus_ok", "the focus not on the track alone"), ("text_same", "the field's text changed"),
    ("np_same", "Now Playing not the Browser's tracks"), ("list_same", "the panel's playlist changed"),
    ("active_same", "another playlist active"), ("selected_ok", "not the clicked row selected"),
    ("header_row", "no heading"), ("group_selected", "the group not selected"),
    ("same_item", "not what a double-click on the row's other text plays"), ("dropped", "the resolve not dropped"),
    ("hinted", "the new track's tags not hinted"), ("tagged", "the new track without the artist"),
    ("link", "no link on the new track"), ("taken_out", "the new track not taken out again"),
    ("page", "the Browser page not up"), ("page_stays", "the Playlist page gone"), ("menu", "no track menu"))
# The fields that must have a value of their own, by case; a case's line without one isn't judged by it.
FLOW_LINK_VALUES = {
    "list_hover": (("hover", "artist"), ("hand", "1"), ("beside", "none"), ("beside_hand", "0"), ("header", "album"),
                   ("header_hand", "1")),
    "list_header": (("header", "album"),), "list_menu": (("items", "2"),),
    "list_key": (("ran", "1"), ("focus", "field")),
    "plain header": (("header", "none"),),
    "page": (("reach", "page"), ("hover", "artist"), ("hand", "1"), ("items", "2")),
}
FLOW_LINK_WHY = {
    "no_panel": "no panel shows the playlist", "no_track": "no track with a name and an album of two or more", "no_show": "the Show before it "
    "didn't come", "not_ready": "the panel didn't settle", "no_artist_link": "no link on the artist",
    "no_album_link": "no link on the album", "no_header_link": "no link in the heading", "no_album": "no album in Local",
    "no_playlist_page": "the shell didn't show its Playlist page (a JL Shell from before its Browser page's follow rule?)",
}


def search_flow_link_shows(r):
    """Whether the line is a case that must bring a Show: it has that Show's count and wait."""
    return r.get("dbl_interval") is not None


def search_flow_link_why(step, case, r):
    """What failed in one case's line: the case's missing piece, its flags that say 0, its values and its Shows."""
    if r.get("why"):
        return FLOW_LINK_WHY.get(r["why"], r["why"])
    reasons = [words for key, words in FLOW_LINK_FLAGS if r.get(key) == "0"]
    values = FLOW_LINK_VALUES.get(case, ())
    if step == "plain_link" and case in ("list_header", "rows_header"):
        values = FLOW_LINK_VALUES["plain header"]
    if case == "list_covered":
        embedded = r.get("embedded") == "1"
        values = (("hover", "none" if embedded else "artist"), ("hand", "0" if embedded else "1"))
        if embedded and r.get("covers") != "1":
            reasons.append("the results don't cover")
    reasons += ["%s %s, not %s" % (key, r[key], want) for key, want in values if key in r and r[key] != want]
    if case == "list_back":
        return search_flow_back_why("field", r)
    want = "1" if search_flow_link_shows(r) else "0"
    if r.get("shows", want) != want:
        reasons.append("%s Shows, not %s" % (r["shows"], want))
    if case == "list_key" and r.get("from") is not None:
        off = r.get("moved") == "0" if step == "browser_link" else r.get("to") != r["from"]
        if off:
            reasons.append("the panel's focus from %s to %s" % (r["from"], r.get("to", "-")))
    if r.get("up_shows", "0") != "0":
        reasons.append("a Show at the mouse-up")
    if r.get("kept") == "0" and case != "list_edit":
        reasons.append("the Browser changed")
    waited, interval = to_float(r.get("waited_ms")), to_float(r.get("dbl_interval"))
    if waited is not None and interval is not None and waited < interval:
        reasons.append("the Show %.0f ms after the click, within the double-click interval" % waited)
    if r.get("count_ok") == "0":
        reasons.append("%s tracks, not the index's %s" % (r.get("count", "-"), r.get("want", "-")))
    if r.get("starts_delta", "1") != "1" or r.get("direct", "1") != "1":
        reasons.append("not one Play (%s)" % r.get("start", "-"))
    if r.get("responder", "browser") != "browser":
        reasons.append("the focus in %s, not browser" % r["responder"])
    if r.get("playing") == "1":
        reasons.append("playing")
    if r.get("guard_stops") not in (None, "0"):
        reasons.append("guard stops %s" % r.get("guard_stops"))
    return ", ".join(reasons) or "failed"


def search_flow_link_words(step, lines):
    """What a step's lines say when all passed: the Shows' waits, and the passes and counts the spec asks to report."""
    shown = [r for r in lines.values() if search_flow_link_shows(r)]
    waits = [to_float(r.get("waited_ms")) or 0.0 for r in shown if to_float(r.get("dbl_interval"))]
    words = ["%d cases" % len(lines)]
    if waits:
        words.append("%s by a click, %s ms after it, the double-click interval %.0f ms" % (
            "1 Show" if len(waits) == 1 else "%d Shows" % len(waits),
            "%.0f" % waits[0] if len(waits) == 1 else "%.0f to %.0f" % (min(waits), max(waits)),
            max(to_float(r.get("dbl_interval")) or 0.0 for r in shown)))
    if step == "browser_link":
        words.append("longest pass with the mouse over a heading of the new list %s ms" % (
            lines["list_header"].get("link_pass_max_ms", "-")))
    if step == "plain_link":
        added = lines["list_added"]
        words.append("the track just added in a Show of %s (Local's corpus %s at the click)" % (
            added.get("count", "-"), "old" if added.get("stale") == "1" else "already new"))
    if step == "shell_link":
        cold = lines["cold"]
        words.append("the Show %s ms after the wait with Local's corpus let go, longest pass %s ms" % (
            cold.get("nav_cold_ms", "-"), cold.get("link_pass_max_ms", "-")))
    if step == "split_link":
        there = lines["container"]
        count = "%s of %s tracks" % (there.get("count", "-"), there.get("want", "-"))
        if search_flow_split_untested(step, lines):
            words = ["NOT TESTED: no album and no artist of the corpus has tracks in both Library and Elsewhere; an album in "
                     "one of them came with %s" % count]
        else:
            words = ["an %s in both Library and Elsewhere, %s" % (there.get("kind", "album"), count)]
    return "; ".join(words)


def search_flow_split_untested(step, lines):
    """Whether split_link went to an album of one source alone, as nothing in the corpus is in both: the split's point isn't
    tested then, however well the navigation went."""
    return step == "split_link" and lines["container"].get("spans") != "1"


def search_flow_check_links(launch, step_name):
    """S43 (K6): each of a step's cases has its line, ok, and the step came. FLOW_NOT_TESTED in place of a pass when the
    launch had nothing to check the step's point with."""
    what, cases = FLOW_LINKS[step_name]
    lines = {r.get("case"): r for r in search_records(launch, "search_flow_link") if r.get("step") == step_name}
    step = search_flow_steps(launch).get(step_name)
    if not lines and step is None:
        return (what, False, "no %s step" % step_name)
    problems = []
    missing = [case for case, _ in cases if case not in lines]
    if missing:
        problems.append("no %s line" % ", ".join(missing))
    problems += ["%s: %s" % (words, search_flow_link_why(step_name, case, lines[case])) for case, words in cases
                 if case in lines and lines[case].get("ok") != "1"]
    if step is None:
        problems.append("no %s step" % step_name)
    elif step.get("ok") != "1" and not problems:
        problems.append("the step failed (%s of %s)" % (step.get("cases_ok", "-"), step.get("cases", "-")))
    if problems:
        return (what, False, "; ".join(problems))
    return (what, FLOW_NOT_TESTED if search_flow_split_untested(step_name, lines) else True,
            search_flow_link_words(step_name, lines))


# S43's Instant (K2), in the probe's order (OpenPathProbe.mm's kFlowInstants): each check, its steps, and how the evidence
# names each step.
SEARCH_INSTANT_FILL = ("Instant: a text fills the Browser 300 ms after its last key, in Local's order, once, with the results "
                       "never covering; an edit and back fills it again")
SEARCH_INSTANT_KEYS = ("Instant: Return and Backspace write nothing, Down shows what is pending at once and goes to the first "
                       "row, unless the focus left the field, Esc drops it")
SEARCH_INSTANT_OVER = ("Instant: over 15,000 hits nothing is written, the results cover, the line ends in \"to show\" and "
                       "Return shows them")
SEARCH_INSTANT_HELD = ("Instant: nothing is written while an input method composes, nor once the user clicked in the Browser "
                       "or moved the focus there")
SEARCH_INSTANT_PASSES = ("Instant: the passes of the settles near the ceiling: CPU and waits < %.0f ms, wall < %.0f ms (S41)" % (
    SEARCH_FLOW_PASS_MS, SEARCH_FLOW_WALL_MS))
# The settles S41's rule judges: one fill after another with the focus in the field, the largest and those between them.
SEARCH_INSTANT_JUDGED = ("near", "near_between")
SEARCH_INSTANT_COST = ("Instant: at 15,000 hits a Show and the panel's refresh take under %.0f ms, from the texts near it" %
                       SEARCH_INSTANT_SHOW_MS)
FLOW_INSTANTS = (
    (SEARCH_INSTANT_FILL, (("instant_fill", "a text at once"), ("instant_again", "no second Show"),
                           ("instant_edit_back", "an edit and back"), ("instant_keys", "a key every 80 ms"),
                           ("instant_near", "near the ceiling"))),
    (SEARCH_INSTANT_KEYS, (("instant_return", "Return"), ("instant_back", "Backspace in the Browser"),
                           ("instant_down", "Down"), ("instant_left", "Down, then the focus elsewhere"),
                           ("instant_esc", "Esc"))),
    (SEARCH_INSTANT_OVER, (("instant_over", "over the ceiling"),)),
    (SEARCH_INSTANT_HELD, (("instant_ime", "an input method's text"), ("instant_mouse", "a click in the Browser"),
                           ("instant_focus", "the focus in the Browser"))),
)
# A step's fields that say what went wrong when they are 0. Counts (shows, covers, ran, counted) are given with their
# value instead (search_instant_why).
FLOW_INSTANT_FLAGS = (
    ("came", "the Show didn't come"), ("count_ok", "the Browser's count isn't the index's"),
    ("origin_ok", "the Browser's origin isn't the text's search"), ("order_ok", "not in Local's order"),
    ("waited", "not shown 300 ms after the last key"), ("uncovered", "covered"), ("field", "the field lost the focus or its text"),
    ("kept", "the Browser changed"), ("back", "the edit didn't go back"), ("same_tracks", "other tracks"),
    ("returned", "no Return"), ("first_row", "the Browser not focused at its first row"),
    ("focused", "the Browser hadn't the focus"), ("pending", "no settle pending at the key"), ("down", "no Down"), ("at_once", "not shown at the key"), ("left", "the focus didn't leave the field"),
    ("away", "the focus taken to the Browser"),
    ("empty", "the field not emptied"), ("settled", "Local didn't settle"), ("covers", "the results don't cover"),
    ("to_show", "the line doesn't end in \"to show\""), ("return_shown", "Return's Show didn't come"),
    ("marked", "no marked text"), ("none_pending", "a settle pending"), ("still_marked", "the composition ended early"),
    ("committed", "the text not committed"))
# What each step's counts must be.
FLOW_INSTANT_COUNTS = {
    "instant_fill": (("shows", "1"), ("covers", "0")), "instant_again": (("shows", "0"),),
    "instant_edit_back": (("shows", "1"),), "instant_return": (("shows", "0"),),
    "instant_back": (("shows", "0"), ("covers", "0")), "instant_keys": (("shows", "1"), ("covers", "0")),
    "instant_down": (("shows", "1"),), "instant_left": (("shows", "1"),), "instant_esc": (("shows", "0"),),
    "instant_over": (("shows", "0"), ("return_shows", "1")), "instant_near": (),
    "instant_ime": (("marked_shows", "0"), ("shows", "1")),
    "instant_mouse": (("shows", "0"), ("ran", "1"), ("counted", "1")),
    "instant_focus": (("shows", "0"), ("ran", "1")),
}


def search_plan_instant(launch, trial):
    """Whether the launch is the Instant one (S43): its trial's "instant": 1 in plan.json, or the probe's echo of it. The
    plan's word counts when the probe says nothing, as search_plan_split's does."""
    if trial is None:
        return False
    return plan_trial(launch, trial).get("instant") == 1 or trial.fields.get("instant_plan") == "1"


def search_plan_plain(launch, trial):
    """Whether the launch is the one with a plain panel beside the element (S43, K6): its trial's "plain": 1 in plan.json,
    or the probe's echo of it."""
    if trial is None:
        return False
    return plan_trial(launch, trial).get("plain") == 1 or trial.fields.get("plain_plan") == "1"


def search_instant_why(step, r):
    """What failed in an Instant step: the flags that say 0 and the counts that aren't the step's."""
    if r.get("why"):
        return "no text for it" if r.get("why") == "no_text" else r.get("why")
    counts = FLOW_INSTANT_COUNTS[step]
    counted = [name for name, _ in counts]
    reasons = [words for key, words in FLOW_INSTANT_FLAGS if r.get(key) == "0" and key not in counted]
    reasons += ["%s %s, not %s" % (name, r.get(name, "-"), want) for name, want in counts if r.get(name) != want]
    if step == "instant_near" and r.get("turns_ok") != r.get("turns"):
        reasons.append("%s of %s shown" % (r.get("turns_ok", "-"), r.get("turns", "-")))
    if r.get("playing") == "1":
        reasons.append("playing")
    if r.get("guard_stops") not in (None, "0"):
        reasons.append("guard stops %s" % r.get("guard_stops"))
    return ", ".join(reasons) or "failed"


def search_flow_check_instant(launch, what, steps):
    """One of S43's Instant checks: each of its steps there and ok."""
    found = search_flow_steps(launch)
    problems, words = [], []
    for step, name in steps:
        r = found.get(step)
        if r is None:
            problems.append("%s: no %s step" % (name, step))
        elif r.get("ok") != "1":
            problems.append("%s: %s" % (name, search_instant_why(step, r)))
        else:
            wait = to_float(r.get("wait_ms"))
            hits = to_int(r.get("hits"))
            words.append(name + (" (%.0f ms after the last key)" % wait if wait is not None else "") +
                         (" (%s hits)" % "{:,}".format(hits) if hits is not None else ""))
    return (what, not problems, "; ".join(problems if problems else words))


def search_flow_settles(launch):
    """Each settle's line (S43), with the panel's flush after its Show: the first cb_flush on main from the Show's start
    to the next settle's, in ms, None with none. And its refresh: the flush up to its last delta_e, None with none. What
    follows in the flush is the commit of a removal's transaction, which draws the panel there and then, at any count."""
    records = search_records(launch, "search_flow_settle")
    flushes = [(b, e) for b, e in spans_of(launch.events, "cb_flush") if b.thread == launch.main_thread]
    applied = [e.t for e in launch.events if e.name == "delta_e" and e.thread == launch.main_thread]
    out = []
    for i, r in enumerate(records):
        t = to_int(r.get("t"))
        stop = to_int(records[i + 1].get("t")) if i + 1 < len(records) else None
        own = next(((b, e) for b, e in flushes if t is not None and b.t >= t and (stop is None or b.t < stop)), None)
        ends = [] if own is None else [at for at in applied if own[0].t <= at <= own[1].t]
        out.append((r, None if own is None else (own[1].t - own[0].t) / 1e6, (ends[-1] - own[0].t) / 1e6 if ends else None))
    return out


def search_flow_check_instant_passes(launch):
    """S43: the passes of the settles near the ceiling, from their text's last key on, by S41's rule, as a pick's. The
    others are said, not judged, as Return's aren't: the Browser's first fill, and those that draw it again as the focus
    moves or the group headers land. Their cost doesn't grow with the tracks, and they come in a pause of the typing."""
    settles = search_records(launch, "search_flow_settle")
    lines = [r for r in settles if r.get("case") in SEARCH_INSTANT_JUDGED]
    if not lines:
        return (SEARCH_INSTANT_PASSES, False, "no settle line")
    problems = []
    words = ""
    if any(search_flow_judges(r) for r in lines):
        words = search_flow_pass_problems(lines, problems, settles=True)
    else:
        problems.append("no settle with sampled waits")
    walls = [to_float(r.get("busy_max_ms")) or 0.0 for r in lines]
    others = ", ".join("%s %.2f ms" % (r.get("case", "-"), to_float(r.get("busy_max_ms")) or 0.0)
                       for r in settles if r.get("case") not in SEARCH_INSTANT_JUDGED)
    return (SEARCH_INSTANT_PASSES, not problems, ("; ".join(problems) if problems else
            "%d settles; longest pass %.2f ms%s" % (len(lines), max(walls), words)) + search_flow_saves_text(lines) +
            ("; not judged, longest pass: " + others if others else ""))


def search_flow_check_instant_cost(launch):
    """S43: what a settle at the ceiling costs on main by its tracks. Each Show near it: the router's call and the panel's
    refresh after it, in proportion to the hits taken up to the ceiling. The median is under SEARCH_INSTANT_SHOW_MS, or
    the ceiling comes down in proportion. The draw and the commit after the refresh cost the same at any count, so no
    ceiling changes them: they are said beside it, and the passes' check holds the whole near it. Texts with too few hits say
    nothing of it, and fail."""
    costs, problems = [], []
    for r, flush, refresh in search_flow_settles(launch):
        if r.get("case") != "near":
            continue
        hits, show = to_int(r.get("hits")) or 0, to_float(r.get("show_ms"))
        if hits < SEARCH_INSTANT_NEAR_HITS:
            problems.append("the text nearest the ceiling has %s hits, under %s" % (
                "{:,}".format(hits), "{:,}".format(SEARCH_INSTANT_NEAR_HITS)))
            break
        if show is None or refresh is None:
            problems.append("a Show with no %s" % ("span" if show is None else "refresh after it"))
            continue
        costs.append((hits, show, refresh, flush - refresh, (show + refresh) * SEARCH_INSTANT_MAX_HITS / hits))
    if not costs and not problems:
        problems.append("no Show near the ceiling")
    if problems:
        return (SEARCH_INSTANT_COST, False, "; ".join(problems))
    median = statistics.median(c[4] for c in costs)
    evidence = "%s: a median %.2f ms at %s" % ("; ".join(
        "%s hits: Show %.2f ms, refresh %.2f ms (draw and commit %.2f ms)" % ("{:,}".format(hits), show, refresh, rest)
        for hits, show, refresh, rest, _ in costs), median, "{:,}".format(SEARCH_INSTANT_MAX_HITS))
    if median >= SEARCH_INSTANT_SHOW_MS:
        evidence += "; the ceiling that fits is about %s" % "{:,}".format(
            int(SEARCH_INSTANT_MAX_HITS * SEARCH_INSTANT_SHOW_MS / median // 1000 * 1000))
    return (SEARCH_INSTANT_COST, median < SEARCH_INSTANT_SHOW_MS, evidence)


def search_flow_checks(launch):
    trial = search_flow_trial_of(launch)
    if trial is None:
        return [("The trial ran", False, "no search_flow trial in this launch")]
    if search_plan_split(launch, trial):
        return [search_flow_check_ran(launch, trial), search_flow_check_typing(launch),
                search_flow_check_split_lines(launch), search_flow_check_split_show(launch),
                search_flow_check_split_keys(launch), search_flow_check_split_menu(launch),
                search_flow_check_links(launch, "split_link")]
    if search_plan_plain(launch, trial):
        return [search_flow_check_ran(launch, trial), search_flow_check_links(launch, "plain_link")]
    if search_plan_instant(launch, trial):
        return [search_flow_check_ran(launch, trial)] + [
            search_flow_check_instant(launch, what, steps) for what, steps in FLOW_INSTANTS] + [
            search_flow_check_instant_passes(launch), search_flow_check_instant_cost(launch)]
    if trial.fields.get("shell") == "1":
        return [search_flow_check_ran(launch, trial), search_flow_check_typing(launch),
                search_flow_check_sections(launch, trial), search_flow_check_strip(launch),
                search_flow_check_links(launch, "shell_link")]
    checks = [search_flow_check_ran(launch, trial), search_flow_check_typing(launch), search_flow_check_groups(launch)]
    if trial.fields.get("mode") == "0":
        return checks + [search_flow_check_verb_off(launch), search_flow_check_prompt(launch),
                         search_flow_check_turn_on(launch), search_flow_check_first_play(launch)]
    return checks + [search_flow_check_sections(launch, trial), search_flow_check_glass(launch),
                     search_flow_check_strip(launch), search_flow_check_focus(launch),
                     search_flow_check_show(launch), search_flow_check_uncover(launch), search_flow_check_undo(launch),
                     search_flow_check_verbs(launch), search_flow_check_row_drag(launch),
                     search_flow_check_browser_back(launch), search_flow_check_links(launch, "browser_link"),
                     search_flow_check_empty(launch), search_flow_check_fork(launch),
                     search_flow_check_drag(launch), search_flow_check_find(launch),
                     search_flow_check_draw(launch)]


def search_flow_summary(launch, fail):
    """A launch's checks in a line: pass, with the points it couldn't test, or fail (the word as given) and which checks."""
    checks = search_flow_checks(launch)
    failed = [what for what, passed, _ in checks if not passed]
    if failed:
        return fail + "; ".join(failed)
    untested = [what for what, passed, _ in checks if passed == FLOW_NOT_TESTED]
    return "pass" + ("; not tested: " + "; ".join(untested) if untested else "")


def search_flow_verdict(folder):
    """One --search-flow launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    return search_flow_summary(launch, "fail: ")


def search_flow_recur(folder_a, folder_b):
    """U3-2 P1 (design S41): two runs' launches of the same row. A pick the per-pass rule forgave in both (its longest
    pass SEARCH_FLOW_PASS_MS or more by the clock, its judged time under it), or whose page-in stall was forgiven in both
    (P1b, the window pick), fails: load moves between runs, and a stall that comes back at the same text is the
    product's or the probe's. A launch with no judged sections line can't be compared, and fails."""
    picks = []
    for folder in (folder_a, folder_b):
        launch = verdict_launch(folder)
        lines = [r for r in search_records(launch, "search_flow_sections") if r.get("settled") == "1"]
        if not any(search_flow_judges(r) for r in lines):
            return "fail: no sections line with U3-2 P1's judged fields in %s" % os.path.basename(os.path.normpath(folder))
        picks.append({search_flow_pick_name(r): r for r in lines if search_flow_forgiven_any(r)})
    both = [name for name in picks[0] if name in picks[1]]
    if not both:
        return "pass"

    def why(a, b):
        if not search_flow_stall(a) and not search_flow_stall(b):
            return "%s and %s ms by the clock" % (a.get("busy_max_ms"), b.get("busy_max_ms"))
        return " and ".join("%s ms by the clock%s" % (r.get("busy_max_ms"), ", a page-in stall" if search_flow_stall(r)
                                                      else "") for r in (a, b))

    return "fail: " + "; ".join("%s forgiven in both runs (%s)" % (name, why(picks[0][name], picks[1][name]))
                                for name in both)


def search_flow_report(folder):
    """The launch's checks, each Show's hits and times, and the reference index, as markdown."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    lines = ["## Search flow (U2-1)", "", "Launch %s. \"Search flow trial\" in docs/OPEN_PATH_PROBE.md." % launch.name, "",
             "| Check | Result | Evidence |", "|---|---|---|"]
    for what, passed, evidence in search_flow_checks(launch):
        lines.append("| %s | %s | %s |" % (
            what, FLOW_NOT_TESTED if passed == FLOW_NOT_TESTED else "pass" if passed else "FAIL", evidence))
    ref = search_host_one(launch, "search_flow_ref") or {}
    lines += ["", "The reference index: %s engine over %s tracks, built in %s ms." % (
        ref.get("engine", "-"), ref.get("n", "-"), ref.get("ms", "-"))]
    sections = search_records(launch, "search_flow_sections")
    if sections:
        lines += ["", "| Pick | Settled | Index hits | Shown | Covers | Browser alpha | Tracks | Albums | Artists | Stale | "
                  "Waiting | Show all | Rows ok | Longest pass ms | Pill kept |", "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
        for r in sections:
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                "window" if r.get("window") == "1" else r.get("pick", "-"), r.get("settled", "-"), r.get("ref", "-"),
                r.get("shown", "-"), r.get("covers", "-"), r.get("browser_alpha", "-"), r.get("tracks_rows", "-"),
                r.get("albums_rows", "-"), r.get("artists_rows", "-"), r.get("stale", "-"), r.get("placeholders", "-"),
                r.get("show_all", "-"), r.get("rows_ok", "-"), r.get("busy_max_ms", "-"), r.get("pill_same", "-")))
        # U3-1 P6 review: each pick's longest pass, what ran in it.
        if any(r.get("busy_cpu_ms") is not None for r in sections):
            lines += ["", "| Pick | Longest pass ms | At ms | After keys | CPU ms | Refreshes | Refresh ms | Local's deliveries ms "
                      "| Keys typed | Typing ms | Most CPU in a pass ms |", "|---|---|---|---|---|---|---|---|---|---|---|"]
            for r in sections:
                lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                    "window" if r.get("window") == "1" else r.get("pick", "-"), r.get("busy_max_ms", "-"),
                    r.get("busy_at_ms", "-"), r.get("busy_key", "-"), r.get("busy_cpu_ms", "-"),
                    r.get("busy_refreshes", "-"), r.get("busy_refresh_ms", "-"), r.get("busy_deliver_ms", "-"),
                    r.get("busy_keys", "-"), r.get("busy_type_ms", "-"), r.get("cpu_max_ms", "-")))
        # U3-2 P1: the rest of the longest pass, and the judged pass.
        if any(r.get("judged_max_ms") is not None for r in sections):
            lines += ["", "| Pick | Probe's own ms | Blocked ms | Probe blocked ms | Samples | Lock calls | Lock ms | Lock "
                      "waits ms | Gate waits | Host ms | Local ms | Cover ms | Page-ins | Worker | Judged max ms | Its wall ms "
                      "| At ms | Its CPU ms | Its probe ms | Its waits ms | Its blocked ms | Its lock calls | Its gate waits "
                      "| Its page-ins | Without page-in stalls ms | Draw max ms | Load | Sampler |",
                      "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"
                      "---|---|"]
            for r in sections:
                lines.append("| %s |" % ("window" if r.get("window") == "1" else r.get("pick", "-")) + " %s |" * 27 % tuple(
                    r.get(field, "-") for field in (
                        "busy_probe_ms", "busy_blocked_ms", "busy_probe_blocked_ms", "busy_samples", "busy_lock_calls",
                        "busy_lock_ms", "busy_lock_wait_ms", "busy_gate_waits", "busy_host_ms", "busy_local_ms",
                        "busy_cover_ms", "busy_pageins", "busy_ref", "judged_max_ms", "judged_wall_ms", "judged_at_ms",
                        "judged_cpu_ms", "judged_probe_ms", "judged_wait_ms", "judged_blocked_ms", "judged_lock_calls",
                        "judged_gate_waits", "judged_pageins", "unpaged_max_ms", "draw_max_ms", "load1", "sampler")))
            # U3-2 P1b: the window pick's page-in stall, forgiven, on its own line.
            stalls = [r for r in sections if r.get("settled") == "1" and search_flow_stall(r)]
            if stalls:
                lines += ["", "Page-in stall forgiven (S41, the window pick only): %s." % "; ".join(
                    search_flow_stall_text(r) for r in stalls)]
    split = search_records(launch, "search_flow_split_lines")
    if split:
        lines += ["", "| Pick | Settled | Library | Elsewhere | Index hits | Index Library | Index Elsewhere | Sum ok | Match "
                  "| Mark on Library | Headers |", "|---|---|---|---|---|---|---|---|---|---|---|"]
        for r in split:
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                r.get("pick", "-"), r.get("settled", "-"), r.get("lib", "-"), r.get("else", "-"), r.get("ref", "-"),
                r.get("ref_lib", "-"), r.get("ref_else", "-"), r.get("sum_ok", "-"), r.get("match", "-"),
                r.get("marked_lib", "-"), r.get("headers", "-")))
    pngs = search_records(launch, "search_flow_png")
    if pngs:
        lines += ["", "PNGs: %s." % "; ".join(
            "%s %s" % (r.get("file", "-"), "%sx%s, %s%s" % (
                r.get("w"), r.get("h"), r.get("capture", "-"),
                ", Glass %s" % ("on" if r.get("own_blur") == "1" else "off") if "own_blur" in r else "")
                       if r.get("status") == "ok" else "FAILED (%s)" % r.get("reason", "-")) for r in pngs)]
    verbs = search_records(launch, "search_flow_verb")
    if verbs:
        named = dict(FLOW_VERBS)
        lines += ["", "| Verb | Ok | Result item | Count | Want | To outcome ms | Local's pass ms | Undo, redo |",
                  "|---|---|---|---|---|---|---|---|"]
        for r in verbs:
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s |" % (
                named.get(r.get("verb"), r.get("verb", "-")), r.get("ok", "-"), r.get("item", "-"),
                r.get("queued", r.get("count", "-")), r.get("want", "-") if "queued" not in r else "1",
                r.get("resolve_ms", "-"), r.get("container_ms", "-"),
                "%s, %s" % (r.get("undo"), r.get("redo")) if "undo" in r else "-"))
    backs = search_records(launch, "search_flow_back")
    if backs:
        named = dict(FLOW_BACKS)
        lines += ["", "| Back | Ok | Covers | Focus | Removed | Set hashes | Same Return's Shows |",
                  "|---|---|---|---|---|---|---|"]
        for r in backs:
            lines.append("| %s | %s | %s | %s | %s | %s | %s |" % (
                named.get(r.get("case"), r.get("case", "-")), r.get("ok", "-"), r.get("cover", "-"), r.get("focus", "-"),
                r.get("removed", "-"), r.get("hashes", "-"), r.get("again_shows", "-")))
    links = search_records(launch, "search_flow_link")
    if links:
        named = {(step, case): words for step, (_, cases) in FLOW_LINKS.items() for case, words in cases}
        lines += ["", "| Link | Ok | Shows | After the click ms | Tracks | Index's | Focus | Longest pass ms |",
                  "|---|---|---|---|---|---|---|---|"]
        for r in links:
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s |" % (
                named.get((r.get("step"), r.get("case")), r.get("case", "-")), r.get("ok", "-"), r.get("shows", "-"),
                r.get("waited_ms", "-"), r.get("count", "-"), r.get("want", "-"), r.get("responder", "-"),
                r.get("link_pass_max_ms", "-")))
    settles = search_flow_settles(launch)
    if settles:
        texts = search_host_one(launch, "search_flow_instant_texts") or {}
        lines += ["", "Instant's texts: %s candidates; hits %s and %s, near the ceiling %s, over it %s." % (
            texts.get("candidates", "-"), texts.get("fill_hits", "-"), texts.get("other_hits", "-"),
            texts.get("near_hits", "-"), texts.get("over_hits", "-")), "",
            "| Settle | Ok | Hits | Wait ms | Resolve ms | Set hash us | Show ms | Refresh ms | Flush ms | Longest pass ms | Judged max ms |",
            "|---|---|---|---|---|---|---|---|---|---|---|"]
        for r, flush, refresh in settles:
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                r.get("case", "-"), r.get("ok", "-"), r.get("hits", "-"), r.get("wait_ms", "-"), r.get("resolve_ms", "-"),
                r.get("hash_us", "-"), r.get("show_ms", "-"), "-" if refresh is None else "%.3f" % refresh,
                "-" if flush is None else "%.3f" % flush,
                r.get("busy_max_ms", "-"), r.get("judged_max_ms", "-")))
    draws = search_flow_draws(launch)
    if draws:
        lines += ["", "| Show | Hits | Pair | Warm | Resolve ms | To grouped draw ms |", "|---|---|---|---|---|---|"]
        for d in draws:
            lines.append("| %s | %s | %s | %s | %s | %s |" % (
                d["show"], "{:,}".format(d["hits"]), "yes" if d["pair"] else "no", "yes" if d["warm"] else "no",
                "-" if d["resolve_ms"] is None else "%.1f" % d["resolve_ms"], "-" if d["ms"] is None else "%.1f" % d["ms"]))
    return "\n".join(lines) + "\n"


def search_flow_lines(launches):
    """The label report's word on its search flow launches: each one's verdict, and where the numbers are."""
    taken = [l for l in launches if search_flow_trial_of(l) is not None and not search_plan_stream(l, search_flow_trial_of(l))]
    if not taken:
        return []
    lines = ["## Search flow", "",
             "The jl_search element typed into and Return pressed (U2-1, \"Search flow trial\" in docs/OPEN_PATH_PROBE.md). "
             "The numbers are probe_report.py --search-flow-report over the launch's folder.", ""]
    for launch in taken:
        lines.append("- %s: %s." % (launch.describe(), search_flow_summary(launch, "FAIL: ")))
    return lines + [""]


# The search stream trial (U3-2; measure_open_path.sh --search-stream, "Search stream trial" in docs/OPEN_PATH_PROBE.md): the
# search_flow trial with the plan's "stream": 1, its texts typed while the probe's three fake sources send pages, end, fail
# and are cancelled. S40: a filled row keeps its place until the text changes, at every redraw, but for a source's own at its
# own end, which one step wants; what else moves is said, not judged. Each search ends once and nothing late is taken; an
# error, an early end and an Enter-only source do as the design says; a Single source's track, a fake album and a fake's list
# of tracks play or show through resolve(). A step typed twice has a line of each kind for each try: the last one's says how
# the step went, and every try's frames, record and passes are judged. The passes by S41's
# rule: one over it on its CPU, its waits or the median is noted (D561), one over the wall ceiling fails.

SEARCH_STREAM_PAGES = ("stream_pages_50", "stream_pages_200", "stream_pages_1000")
SEARCH_STREAM_VERBS = ("stream_single", "stream_album", "stream_list")
SEARCH_STREAM_STEPS = SEARCH_STREAM_PAGES + ("stream_cancel", "stream_error", "stream_keep", "stream_collapse",
                                            "stream_enter") + SEARCH_STREAM_VERBS
# Then a source's own radio, album and artist (S50, S51), with nothing typed: a "# search_stream_source" line each, and what
# each must say beside its ok.
SEARCH_STREAM_SHOWN = (("came", "1"), ("list_ok", "1"), ("entity_ok", "1"), ("label_ok", "1"), ("id_absent", "1"),
                       ("focus_ok", "1"), ("resolves", "1"), ("related_refs", "1"), ("kinds_ok", "1"))
SEARCH_STREAM_SOURCE_WANTS = {
    "source_radio": SEARCH_STREAM_SHOWN + (("kind", "radio"), ("undo", "1"), ("undo_kind", "search"), ("redo", "1"),
                                           ("redo_kind", "radio")),
    "source_menu": SEARCH_STREAM_SHOWN + (("titled", "1"), ("enabled", "1"), ("sent", "1"), ("kind", "radio")),
    "source_sorted": tuple((prefix + field, value) for prefix, kind in (
        ("sort_", "radio"), ("unsort_", "radio"), ("less_", "search"), ("unless_", "radio"), ("more_", "search"),
        ("unmore_", "radio")) for field, value in (("done", "1"), ("list_ok", "1"), ("kind", kind))),
    "source_late": (("began", "1"), ("waiting", "1"), ("ended", "1"), ("newer", "1"), ("kept", "1"), ("related_refs", "1")),
    "source_failed": (("began", "1"), ("ended", "1"), ("line_ok", "1"), ("kept", "1")),
    "source_album": SEARCH_STREAM_SHOWN + (("kind", "search"),),
    "source_artist": SEARCH_STREAM_SHOWN + (("kind", "search"),),
    "source_offline": (("came", "1"), ("to_local", "1"), ("silent", "1"), ("related_refs", "1")),
    "source_save": (("unmarked", "1"), ("sorted", "1"), ("marked", "1"), ("kinds_ok", "1"), ("removed", "2")),
    "source_signed_out": (("grey", "1"), ("local_only", "1"), ("came", "1"), ("to_local", "1"), ("resolves", "0"))}
SEARCH_STREAM_ORDER = "Local,Fake_A,Fake_B,Fake_C"
SEARCH_STREAM_NOTED = "noted"
SEARCH_STREAM_PARTS = ("typing", "after")
SEARCH_STREAM_LATE = "Fake_A.page_after_cancel"  # what its Late script does on purpose, in stream_cancel alone
SEARCH_STREAM_RETURN = "stream_enter_return"  # stream_enter's frames and soft lines again, after its Return
SEARCH_STREAM_OWN = ("stream_collapse", "Fake_A")  # the step and source whose end moves filled rows of its own up, as S40 has it
# Who the host must have read the three fakes to be: the stream spec's (SearchProbeFake.mm's setStreamIdentities).
SEARCH_STREAM_READ = (
    ("Fake A", "a", (("kinds", "track,album"), ("enter", "0"), ("single", "0"), ("resolve", "1"), ("debounce", "0"))),
    ("Fake B", "b", (("kinds", "track"), ("enter", "1"), ("single", "0"), ("resolve", "1"), ("debounce", "0"))),
    ("Fake C", "c", (("kinds", "track"), ("enter", "0"), ("single", "1"), ("resolve", "1"), ("debounce", "400"))))

SEARCH_STREAM_RAN = "The stream trial ran: Local and the three stream fakes, every step"
SEARCH_STREAM_PAGED = "Pages at 50, 200 and 1000 ms: every row of the last text drawn"
SEARCH_STREAM_FRAMES = "No filled row moves"
SEARCH_STREAM_CANCEL = "A cancelled stream delivers nothing more"
SEARCH_STREAM_ONCE = "Each search ends once"
SEARCH_STREAM_ERROR = "An error stays on its source"
SEARCH_STREAM_PARTIAL = "An ended source keeps or collapses its slots as S40 says"
SEARCH_STREAM_ENTER = "Enter-only waits for Return"
SEARCH_STREAM_SINGLE = "A Single source plays one track"
SEARCH_STREAM_ALBUM = "A fake's album shows its tracks"
SEARCH_STREAM_LIST = "A fake's track row plays its section"
SEARCH_STREAM_SOURCE = "A source's own radio, album and artist"
SEARCH_STREAM_SECTIONS = ("Sections while streaming: each pass's CPU and waits < %.0f ms and wall < %.0f ms (S41)" % (
    SEARCH_FLOW_PASS_MS, SEARCH_FLOW_WALL_MS))


def search_plan_stream(launch, trial):
    """Whether the launch is the stream one (U3-2): its trial's "stream": 1 in plan.json, or the probe's echo of it."""
    if trial is None:
        return False
    return plan_trial(launch, trial).get("stream") == 1 or trial.fields.get("stream_plan") == "1"


def search_stream_tries(launch):
    """{step: its tries' lines, in order}."""
    out = {}
    for r in search_records(launch, "search_stream_step"):
        out.setdefault(r.get("step"), []).append(r)
    return out


def search_stream_steps(launch):
    """{step: its last try's line}."""
    return {step: tries[-1] for step, tries in search_stream_tries(launch).items()}


def search_stream_name(r):
    """A line's step, with its try when it isn't the first."""
    return (r.get("step") or "-") + ("" if r.get("try", "1") == "1" else " try " + r.get("try"))


def search_stream_lines_wanted(launch):
    """The (step, try) each kind of a step's lines must have: every try there is a step line of, the first of one with none."""
    tries = search_stream_tries(launch)
    return [(step, r.get("try", "1")) for step in SEARCH_STREAM_STEPS for r in tries.get(step) or [{}]]


def search_stream_counts(text):
    """{name: count} of "Fake_A:2,Local:1"; {} of "none"."""
    out = {}
    for item in (text or "none").split(","):
        name, _, count = item.rpartition(":")
        if name:
            out[name] = out.get(name, 0) + (to_int(count) or 0)
    return out


def search_stream_reasons(r, *wants):
    """The step's fields that aren't what they must be, as words."""
    if r.get("why"):
        return ["no row for it" if r.get("why") == "no_row" else r.get("why")]
    return ["%s %s, not %s" % (name, r.get(name, "-"), want) for name, want in wants if r.get(name) != want]


def search_stream_quiet(r):
    """What no step may do: play, or stop the playback guard."""
    return [] if r.get("why") else search_stream_reasons(r, ("playing", "0"), ("guard_stops", "0"))


def search_stream_step_check(launch, what, wants, words, steps):
    """A check over steps' own lines: each there, its fields as wanted, and its own word ok. wants(step) and words(step, r)."""
    found = search_stream_steps(launch)
    problems, evidence = [], []
    for step in steps:
        r = found.get(step)
        if r is None:
            problems.append("no %s step" % step)
            continue
        reasons = search_stream_reasons(r, *wants(step)) + search_stream_quiet(r)
        if not reasons and r.get("ok") != "1":
            reasons = ["the probe's word is not ok"]
        if reasons:
            problems.append("%s: %s" % (step, ", ".join(reasons)))
        else:
            evidence.append(words(step, r))
    return (what, not problems, "; ".join(problems if problems else evidence))


def search_stream_check_ran(launch, trial):
    begin, end = trial.fields, trial.end_fields
    problems = []
    if end.get("status") != "ok":
        problems.append("ended %s" % (end.get("status") or "unfinished"))
    if begin.get("stream_plan") != "1":
        problems.append("the probe didn't read the plan's stream")
    if begin.get("fake") != "stream":
        problems.append("the fake sources %s, not stream" % begin.get("fake", "-"))
    for field, want, words in (("element", "1", "no jl_search element"), ("browser_panel", "1", "no Browser panel"),
                               ("mode", "1", "Browsing not on"), ("engine", "1", "not the own engine"),
                               ("search_mode", "0", "not Preview"), ("split_local", "0", "Local split")):
        if begin.get(field) != want:
            problems.append(words)
    sources = search_host_one(launch, "search_stream_sources") or {}
    if sources.get("order") != SEARCH_STREAM_ORDER:
        problems.append("the sources %s" % sources.get("order", "-"))
    if sources.get("warm") != "1":
        problems.append("Local not warm")
    if sources:
        problems += ["the host read %s with %s %s, not %s" % (name, field, sources.get("%s_%s" % (key, field), "-"), want)
                     for name, key, wants in SEARCH_STREAM_READ for field, want in wants
                     if sources.get("%s_%s" % (key, field)) != want]
    found = search_stream_steps(launch)
    missing = [step for step in SEARCH_STREAM_STEPS if step not in found]
    if missing:
        problems.append("no %s" % ", ".join(missing))
    evidence = "; ".join(problems) if problems else (
        "ended ok; %s, each fake read by the host as the spec has it; %d steps; %s tracks behind the fakes; warm in %s ms") % (
        sources.get("order").replace("_", " ").replace(",", ", "), len(found), sources.get("tracks", "-"),
        sources.get("warm_ms", "-"))
    return (SEARCH_STREAM_RAN, not problems, evidence)


def search_stream_check_pages(launch):
    return search_stream_step_check(
        launch, SEARCH_STREAM_PAGED, lambda step: (("settled", "1"), ("a_filled", "7"), ("c_filled", "4")),
        lambda step, r: "%s ms: %s pages of Fake A's and %s of Fake C's in %s searches, %s redraws" % (
            r.get("gap_ms", "-"), r.get("pages_a", "-"), r.get("pages_c", "-"), r.get("tasks", "-"), r.get("refreshes", "-")),
        SEARCH_STREAM_PAGES)


def search_stream_soft_text(launch):
    """What moved without breaking S40's promise, over the steps, and the most at stream_enter's Return (D561)."""
    total = {"placeholders_moved": 0, "stale_moved": 0, "show_all_moved": 0}
    causes, collapsed, returned = {}, {}, None
    for r in search_records(launch, "search_stream_soft"):
        if r.get("step") == SEARCH_STREAM_RETURN:
            # the second line of one step: its counts go on from the first's
            returned = r
            continue
        for field in total:
            total[field] += to_int(r.get(field)) or 0
        for into, field in ((causes, "cause"), (collapsed, "collapsed_by")):
            for name, count in search_stream_counts(r.get(field)).items():
                into[name] = into.get(name, 0) + count
    text = "moved, not judged: %d placeholders, %d stale rows%s%s, %d Show all at their own source's end" % (
        total["placeholders_moved"], total["stale_moved"],
        " (%s" % ", ".join("%s %d" % item for item in sorted(causes.items())) if causes else "",
        ("; collapsed: %s)" % ", ".join("%s %d" % (name.replace("_", " "), count) for name, count in sorted(collapsed.items()))
         if collapsed else ")") if causes else "", total["show_all_moved"])
    if returned is not None:
        text += "; at the Return %s lines moved, %s pt at most" % (returned.get("return_moved", "-"), returned.get("return_most", "-"))
    return text


def search_stream_check_frames(launch):
    """S40's promise over every try's redraws: no filled row or Show all moved, changed its id or went while its text stood,
    whatever moved it, and there were some to watch. A filled row its own source's end moved up counts too, but for Fake A's in
    stream_collapse, which search_stream_check_partial wants. What else moved is in the evidence."""
    lines = {(r.get("step"), r.get("try", "1")): r for r in search_records(launch, "search_stream_frames")}
    wanted = search_stream_lines_wanted(launch)
    problems = []
    for key in wanted + [(SEARCH_STREAM_RETURN, "1")]:
        r = lines.get(key)
        name = search_stream_name({"step": key[0], "try": key[1]})
        if r is None:
            problems.append("%s: no frames line" % name)
            continue
        counts = [(to_int(r.get(field)), words) for field, words in (
            ("moved", "moved"), ("id_changed", "changed their row"), ("gone", "went"),
            ("source_moved", "moved or went as a source came, went or grew"), ("own_moved", None))]
        if any(count is None for count, _ in counts):
            problems.append("%s: no counts" % name)
        bad = ["%d %s" % (count, words) for count, words in counts if count and words]
        by = search_stream_counts(r.get("own_by"))
        own = (to_int(r.get("own_moved")) or 0) - (by.pop(SEARCH_STREAM_OWN[1], 0) if key[0] == SEARCH_STREAM_OWN[0] else 0)
        if own:
            bad.append("%d moved up at their own source's end (%s)" % (own, ", ".join(sorted(by)).replace("_", " ") or "-"))
        if bad:
            problems.append("%s: %s (first: %s)" % (name, ", ".join(bad), r.get("first_move", "-").replace("_", " ")))
        elif (to_int(r.get("filled")) or 0) == 0 or (to_int(r.get("refreshes")) or 0) < 2:
            problems.append("%s: nothing to watch (%s filled rows in %s redraws)" % (
                name, r.get("filled", "-"), r.get("refreshes", "-")))
    if problems:
        return (SEARCH_STREAM_FRAMES, False, "; ".join(problems) + "; " + search_stream_soft_text(launch))
    kept = [lines[key] for key in wanted]  # the Return's counts go on from stream_enter's
    return (SEARCH_STREAM_FRAMES, True, "%d filled rows and %d Show all kept their places over %d redraws; %s" % (
        sum(to_int(r.get("filled")) or 0 for r in kept), sum(to_int(r.get("show_alls")) or 0 for r in kept),
        sum(to_int(r.get("refreshes")) or 0 for r in kept), search_stream_soft_text(launch)))


def search_stream_check_cancel(launch):
    what = SEARCH_STREAM_CANCEL
    r = search_stream_steps(launch).get("stream_cancel")
    if r is None:
        return (what, False, "no stream_cancel step")
    reasons = search_stream_reasons(r, ("settled", "1"), ("second_page", "1"), ("late_taken", "0"), ("stale_kept", "1"),
                                    ("filled_in", "1"))
    if not r.get("why"):
        if (to_int(r.get("late_after_key")) or 0) < 1:
            reasons.append("no late page offered after the key, so none was refused")
        if (to_int(r.get("drawn")) or 0) < 1 or (to_int(r.get("stale_refreshes")) or 0) < 1:
            reasons.append("no stale row seen")
        if not any(name == SEARCH_STREAM_LATE for name, _ in search_stream_violations(r)):
            reasons.append("the contract didn't see the late page")
    reasons += search_stream_quiet(r)
    if not reasons and r.get("ok") != "1":
        reasons = ["the probe's word is not ok"]
    return (what, not reasons, "; ".join(reasons) if reasons else
            "%s late pages of Fake A's offered after the key, none taken; its %s drawn rows stale in their places over %s "
            "redraws, then the new text's in them" % (r.get("late_after_key"), r.get("drawn"), r.get("stale_refreshes")))


def search_stream_violations(r):
    """A step's contract violations: [(source.rule, count)]."""
    return list(search_stream_counts(r.get("violations")).items())


def search_stream_check_once(launch):
    """Every try's searches ended, one on_done each, no late page taken, and no contract rule broken but the one Fake A
    breaks on purpose in stream_cancel. stream_enter's line is of after its Return, Fake B's search in it."""
    found = search_stream_tries(launch)
    problems = ["no %s step" % step for step in SEARCH_STREAM_STEPS if step not in found]
    tasks = 0
    for step, r in [(step, r) for step in SEARCH_STREAM_STEPS for r in found.get(step, [])]:
        wants = [("settled", "1"), ("done_once", "1"), ("late_taken", "0")]
        reasons = ["%s %s, not %s" % (name, r.get(name, "-"), want) for name, want in wants if r.get(name) != want]
        if r.get("violations") is None:
            reasons.append("no contract record")
        reasons += ["%s %d" % (name.replace("_", " "), count) for name, count in search_stream_violations(r)
                    if not (step == "stream_cancel" and name == SEARCH_STREAM_LATE)]
        if (to_int(r.get("tasks")) or 0) < 1:
            reasons.append("no search")
        if reasons:
            problems.append("%s: %s" % (search_stream_name(r), ", ".join(reasons)))
        tasks += to_int(r.get("tasks")) or 0
    return (SEARCH_STREAM_ONCE, not problems, "; ".join(problems) if problems else
            "%d searches in %d steps, one on_done each; no contract rule broken but Fake A's late page in stream_cancel, "
            "its script's" % (tasks, len(SEARCH_STREAM_STEPS)))


def search_stream_end_words(r):
    """How Fake A's end and Fake C's first page came, and Fake A's rows then."""
    return "Fake A ended %s ms %s Fake C's first page, its rows %s filled, %s blank" % (
        r.get("apart_ms", "-"), "after" if r.get("later_first") == "1" else "before", r.get("a_filled", "-"), r.get("a_blank", "-"))


def search_stream_check_error(launch):
    return search_stream_step_check(
        launch, SEARCH_STREAM_ERROR,
        lambda step: (("settled", "1"), ("line_ok", "1"), ("later_first", "1"), ("rule_ok", "1"), ("a_filled", "2"),
                      ("c_filled", "2")),
        lambda step, r: "\"Fake A \u2014 Fake failed\"; its 2 rows stay, and Fake C's 2; " + search_stream_end_words(r),
        ("stream_error",))


def search_stream_check_partial(launch):
    """Each step's last try, its two events in the step's order. One before it only for their order: settled, and by the rule
    for the order they came in. And Fake A's own album row moved up at its end in stream_collapse, as S40's layout has it."""
    wants = {"stream_keep": (("order_ok", "1"), ("later_first", "1"), ("rule_ok", "1"), ("collapse_moved", "0")),
             "stream_collapse": (("order_ok", "1"), ("later_first", "0"), ("rule_ok", "1"), ("a_blank", "0"))}
    tries = search_stream_tries(launch)
    what, passed, evidence = search_stream_step_check(
        launch, SEARCH_STREAM_PARTIAL, lambda step: (("settled", "1"),) + wants[step],
        lambda step, r: "%s (%s): %s, %s lines of the others moved up" % (
            step, "1 try" if len(tries[step]) == 1 else "%d tries" % len(tries[step]), search_stream_end_words(r),
            r.get("collapse_moved", "-")),
        ("stream_keep", "stream_collapse"))
    problems = [] if passed else [evidence]
    for step in wants:
        for r in tries.get(step, [])[:-1]:
            reasons = search_stream_reasons(r, ("settled", "1"), ("order_ok", "0"), ("rule_ok", "1")) + search_stream_quiet(r)
            if reasons:
                problems.append("%s: typed again after a try that failed (%s)" % (search_stream_name(r), ", ".join(reasons)))
    step, source = SEARCH_STREAM_OWN
    if step in tries:
        r = tries[step][-1]
        if not (to_int(r.get("collapse_moved")) or 0):
            problems.append("%s: nothing moved up" % step)
        frames = [f for f in search_records(launch, "search_stream_frames")
                  if (f.get("step"), f.get("try", "1")) == (step, r.get("try", "1"))]
        own = search_stream_counts(frames[-1].get("own_by")).get(source, 0) if frames else 0
        if not own:
            problems.append("%s: no filled row of Fake A's own moved up at its end" % step)
        else:
            evidence += "; %d filled rows of its own moved up too, %s ms at most after they were drawn" % (
                own, frames[-1].get("own_stood_ms", "-"))
    return (what, not problems, "; ".join(problems) if problems else evidence)


def search_stream_check_enter(launch):
    """Fake B never searched by typing, in any step, and once by the Return."""
    what, passed, evidence = search_stream_step_check(
        launch, SEARCH_STREAM_ENTER,
        lambda step: (("settled", "1"), ("line_ok", "1"), ("marked_local", "1"), ("shown", "1"), ("searches_after", "1")),
        lambda step, r: "\"Press Return to search Fake B\" till the Return, then one search; the Return's Show was Local's",
        ("stream_enter",))
    typed = ["%s: Fake B searched %s times by typing" % (search_stream_name(r), r.get("searches_b", "-"))
             for r in search_records(launch, "search_stream_step") if r.get("searches_b") != "0"]
    if typed:
        return (what, False, "; ".join(([] if passed else [evidence]) + typed))
    return (what, passed, evidence)


def search_stream_check_single(launch):
    return search_stream_step_check(
        launch, SEARCH_STREAM_SINGLE,
        lambda step: (("settled", "1"), ("came", "1"), ("np_count", "1"), ("start_ok", "1"), ("list_ok", "1"), ("item_ok", "1"),
                      ("entity_ok", "1"), ("starts_delta", "1"), ("lock_reached", "0"), ("refs_ok", "1")),
        lambda step, r: "Return on Fake C's row 1: Now Playing holds that track alone and starts there; one resolve, %s track; "
                        "%s ms" % (r.get("track_refs", "-"), r.get("resolve_ms", "-")), ("stream_single",))


def search_stream_check_album(launch):
    return search_stream_step_check(
        launch, SEARCH_STREAM_ALBUM,
        lambda step: (("settled", "1"), ("came", "1"), ("list_ok", "1"), ("entity_ok", "1"), ("label_ok", "1"), ("uncovered", "1"),
                      ("undo", "1"), ("redo", "1"), ("refs_ok", "1")),
        lambda step, r: "Return on Fake A's album row 0: the Browser holds its %s tracks, named by the row, one undo point; one "
                        "resolve, %s album; %s ms" % (r.get("count", "-"), r.get("album_refs", "-"), r.get("resolve_ms", "-")),
        ("stream_album",))


def search_stream_check_list(launch):
    return search_stream_step_check(
        launch, SEARCH_STREAM_LIST,
        lambda step: (("settled", "1"), ("came", "1"), ("np_count", "8"), ("start_ok", "1"), ("list_ok", "1"), ("item_ok", "1"),
                      ("entity_ok", "1"), ("starts_delta", "1"), ("lock_reached", "0"), ("refs_ok", "1")),
        lambda step, r: "Return on Fake A's row 1: Now Playing holds its 8 held rows and starts at that one; one resolve, %s "
                        "tracks; %s ms" % (r.get("track_refs", "-"), r.get("resolve_ms", "-")), ("stream_list",))


def search_stream_check_source(launch):
    """The source steps, one line each, as wanted, with the probe's own word ok."""
    found = {}
    for r in search_records(launch, "search_stream_source"):
        found.setdefault(r.get("step"), []).append(r)
    problems = []
    for step, wants in SEARCH_STREAM_SOURCE_WANTS.items():
        lines = found.get(step, [])
        if len(lines) != 1:
            problems.append("%s: %d lines" % (step, len(lines)) if lines else "no %s step" % step)
            continue
        reasons = search_stream_reasons(lines[0], *wants) + search_stream_quiet(lines[0])
        if not reasons and lines[0].get("ok") != "1":
            reasons = ["the probe's word is not ok"]
        if reasons:
            problems.append("%s: %s" % (step, ", ".join(reasons)))
    return (SEARCH_STREAM_SOURCE, not problems, "; ".join(problems) if problems else
            "the radio in its own style, undone and redone with it, and again from the track menu; the style kept by a sort, not "
            "by a track removed or added; a late radio dropped for a newer Show; \"No radio for this track\" in the strip; album "
            "and artist links to Fake A, to Local when it is signed out or offline; a saved radio marked for TIDAL alone")


def search_stream_check_sections(launch):
    """Each try's passes, its typing's and those after, by S41's rule (search_flow_pass_problems). Over it on its CPU, its
    waits or the median it is noted, not failed (D561): the product's cost with three more sources, for the user to weigh. A
    pass at the wall ceiling fails, as does a step with no line, or no line with sampled waits."""
    lines = search_records(launch, "search_stream_sections")
    parts = {(r.get("step"), r.get("try", "1"), r.get("part")) for r in lines}
    missing = ["%s %s" % (search_stream_name({"step": step, "try": number}), part)
               for step, number in search_stream_lines_wanted(launch) for part in SEARCH_STREAM_PARTS
               if (step, number, part) not in parts]
    if missing:
        return (SEARCH_STREAM_SECTIONS, False, "no line for " + ", ".join(missing))
    if not any(search_flow_judges(r) for r in lines):
        return (SEARCH_STREAM_SECTIONS, False, "no line with sampled waits")
    problems = []
    words = search_flow_pass_problems(lines, problems)
    walls = [to_float(r.get("busy_max_ms")) for r in lines]
    walls = [SEARCH_INF if v is None else v for v in walls]
    if not problems:
        return (SEARCH_STREAM_SECTIONS, True, "%d parts; longest pass %.2f ms (%s)%s" % (
            len(lines), max(walls), search_flow_pick_name(lines[walls.index(max(walls))]), words) + search_flow_saves_text(lines))
    over = [r for r in lines if search_flow_judges(r) and (search_flow_judged_value(r) or 0.0) >= SEARCH_FLOW_PASS_MS]
    evidence = "; ".join(problems)
    if over:
        evidence += "; over it: " + ", ".join("%s %s ms (the probe's own %s left out)" % (
            search_flow_pick_name(r), r.get("judged_max_ms", "-"), r.get("judged_probe_ms", "-")) for r in over)
    failed = any(wall >= SEARCH_FLOW_WALL_MS for wall in walls)
    return (SEARCH_STREAM_SECTIONS, False if failed else SEARCH_STREAM_NOTED, evidence + search_flow_saves_text(lines))


def search_stream_checks(launch):
    trial = search_flow_trial_of(launch)
    if trial is None or not search_plan_stream(launch, trial):
        return [(SEARCH_STREAM_RAN, False, "no search_flow trial with the plan's stream in this launch")]
    return [search_stream_check_ran(launch, trial), search_stream_check_pages(launch), search_stream_check_frames(launch),
            search_stream_check_cancel(launch), search_stream_check_once(launch), search_stream_check_error(launch),
            search_stream_check_partial(launch), search_stream_check_enter(launch), search_stream_check_single(launch),
            search_stream_check_album(launch), search_stream_check_list(launch), search_stream_check_source(launch),
            search_stream_check_sections(launch)]


def search_stream_summary(launch, fail):
    """The launch's checks in a line: pass, with what is noted (a product finding, not a fail, D561), or fail and which."""
    checks = search_stream_checks(launch)
    noted = [what for what, passed, _ in checks if passed == SEARCH_STREAM_NOTED]
    failed = [what for what, passed, _ in checks if not passed]
    return (fail + "; ".join(failed) if failed else "pass") + ("; noted: " + "; ".join(noted) if noted else "")


def search_stream_verdict(folder):
    """One --search-stream launch: pass (with what is noted), or fail and which checks."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    return search_stream_summary(launch, "fail: ")


def search_stream_report(folder):
    """The launch's checks, each step's record and moves, its passes by part, and what a refresh costs, as markdown."""
    launch = verdict_launch(folder)
    launch.done = read_done(folder)
    lines = ["## Search stream (U3-2)", "", "Launch %s. \"Search stream trial\" in docs/OPEN_PATH_PROBE.md." % launch.name, "",
             "| Check | Result | Evidence |", "|---|---|---|"]
    for what, passed, evidence in search_stream_checks(launch):
        lines.append("| %s | %s | %s |" % (
            what, SEARCH_STREAM_NOTED if passed == SEARCH_STREAM_NOTED else "pass" if passed else "FAIL", evidence))

    def table(tag, head, fields):
        records = search_records(launch, tag)
        if not records:
            return []
        return ["", "| %s |" % " | ".join(head), "|" + "---|" * len(head)] + [
            "| %s |" % " | ".join((r.get(field) or "-").replace("_", " ") if field in ("step", "first_move", "violations", "cause",
                                                                                    "collapsed_by", "own_by") else r.get(field, "-")
                                  for field in fields) for r in records]

    lines += table("search_stream_step", ("Step", "Try", "Ok", "Settled", "Keys", "Searches", "One end each", "Fake A's pages",
                                          "Fake C's pages", "Redraws", "Late offered", "Late taken", "Violations",
                                          "Fake B's searches by typing"),
                   ("step", "try", "ok", "settled", "keys", "tasks", "done_once", "pages_a", "pages_c", "refreshes", "late_offered",
                    "late_taken", "violations", "searches_b"))
    lines += table("search_stream_frames", ("Step", "Try", "Redraws", "Filled rows", "Show all", "Moved", "Other row", "Gone",
                                            "Moved as a source came, went or grew", "Moved up at their own source's end", "Whose",
                                            "Stood there ms at most", "First"),
                   ("step", "try", "refreshes", "filled", "show_alls", "moved", "id_changed", "gone", "source_moved",
                    "own_moved", "own_by", "own_stood_ms", "first_move"))
    lines += table("search_stream_soft", ("Step", "Try", "Placeholders moved", "Stale moved", "Cause", "Collapsed", "Show all "
                                          "moved by its own source", "Moved at the Return", "Most pt"),
                   ("step", "try", "placeholders_moved", "stale_moved", "cause", "collapsed_by", "show_all_moved", "return_moved",
                    "return_most"))
    # The refresh's parts in each part's two passes (D591): the longest by the clock, and the one with the most CPU and waits.
    for title, kind in (("longest pass", "busy"), ("pass with the most CPU and waits", "judged")):
        wall = "busy_max_ms" if kind == "busy" else "judged_wall_ms"
        lines += ["", "Each part's %s:" % title] + table(
            "search_stream_sections", ("Step", "Part", "Try", "Lines drawn", "Wall ms", "At ms", "CPU ms", "Probe's own ms", "Blocked ms",
                                       "Refreshes", "Refresh ms", "Local's deliveries ms", "Keys", "Typing ms", "Host ms",
                                       "Local ms", "Cover ms", "CPU and waits ms", "Draw ms", "Load"),
            ("step", "part", "try", "lines", wall) + tuple(kind + "_" + field for field in (
                "at_ms", "cpu_ms", "probe_ms", "blocked_ms", "refreshes", "refresh_ms", "deliver_ms", "keys", "type_ms",
                "host_ms", "local_ms", "cover_ms")) + ("judged_max_ms", "draw_max_ms", "load1"))
    costs = table("search_stream_refresh", ("Lines drawn", "Refreshes", "Mean us", "Most us"),
                  ("lines", "refreshes", "mean_us", "max_us"))
    if costs:
        lines += ["", "What a refresh costs by the lines it draws:"] + costs
    return "\n".join(lines) + "\n"


def search_stream_lines(launches):
    """The label report's word on its search stream launches: each one's verdict, and where the numbers are."""
    taken = [l for l in launches if search_plan_stream(l, search_flow_trial_of(l))]
    if not taken:
        return []
    lines = ["## Search stream", "",
             "The jl_search element typed into while the probe's fake sources send pages (U3-2, \"Search stream trial\" in "
             "docs/OPEN_PATH_PROBE.md). The numbers are probe_report.py --search-stream-report over the launch's folder.", ""]
    for launch in taken:
        lines.append("- %s: %s." % (launch.describe(), search_stream_summary(launch, "FAIL: ")))
    return lines + [""]


def search_idle_flags(launches):
    """U1's exit (sketch 4.4): a launch with no search_host or search_flow trial whose quit says the host listed providers
    or Local built a corpus. Classic is unchanged for anyone without jl_search. A launch with no "# search_idle" (a probe
    from before U1-3, or no quit) says nothing."""
    flags = []
    for launch in launches:
        if search_host_trial_of(launch) is not None or search_flow_trial_of(launch) is not None:
            continue
        for r in search_records(launch, "search_idle"):
            if r.get("enumerated", "0") != "0" or r.get("builds", "0") != "0":
                flags.append("unified search ran in %s with no jl_search: enumerated=%s builds=%s" % (
                    launch.describe(), r.get("enumerated", "-"), r.get("builds", "-")))
    return flags


def search_host_lines(launches):
    """The label report's word on its search host launches: each one's verdict, and where the numbers are."""
    taken = [l for l in launches if search_host_trial_of(l) is not None]
    if not taken:
        return []
    lines = ["## Search host", "",
             "The source host driven through Local and the probe's fake sources (U1-4, \"Search host trial\" in "
             "docs/OPEN_PATH_PROBE.md). The numbers are probe_report.py --search-host-report over the launch's folder.", ""]
    for launch in taken:
        failed = [what for what, passed, _ in search_host_checks(launch) if not passed]
        lines.append("- %s: %s." % (launch.describe(), "pass" if not failed else "FAIL: " + "; ".join(failed)))
    return lines + [""]


def search_lines(launches):
    """The label report's word on its search launches: how each ended, and where the numbers are."""
    taken = search_launches(launches)
    offmain = search_offmain_launches(launches)
    if not taken and not offmain:
        return []
    lines = ["## Search", "",
             "The search census and keystroke cost (U1-0, \"Search trial\" in docs/OPEN_PATH_PROBE.md). Its numbers and exit "
             "verdicts are probe_report.py --search-report over the OS-cold and app-cold launches, with --search-offmain "
             "over the off-main one, whose crash is an answer, not a failure.", ""]
    for launch in taken:
        census = search_records(launch, "search_census")
        lines.append("- %s, %s-cold: settled %s, the trial %s; %s." % (
            launch.describe(), search_cold(launch), search_settle(launch), search_status(launch),
            "sim=%s sfm2=%s libidx=%s snap=%s" % tuple(census[0].get(k, "-") for k in ("sim", "sfm2", "libidx", "snap"))
            if census else "no census line"))
    for launch in offmain:
        result = search_offmain_result(launch.folder)
        lines.append("- %s, the off-main launch: %s, last %s." % (launch.describe(), result["state"], result["where"]))
    lines.append("")
    return lines


def search_flags(launches):
    flags = []
    for launch in search_launches(launches):
        if search_settle(launch) != "ok":
            flags.append("search, %s: the settle %s" % (launch.describe(), search_settle(launch)))
        if search_status(launch) != "ok":
            flags.append("search, %s: the trial %s" % (launch.describe(), search_status(launch)))
    return flags


# A group pattern (P9-5, N6; measure_open_path.sh --group-pattern, "Group pattern" in docs/OPEN_PATH_PROBE.md): launch 1's
# group_pattern trial holds the fixture's split and next tracks to N6's gate with the option off and on, in List, Rows and
# Grid, unless the fixture is unsupported, and the invariant on the 10k and 50k fixtures; launch 2 pins the invariant's B and
# must hit the layout files launch 1 wrote under B's key, put its edits back and read keys equal in the shadow check.
GROUP_STYLES = ("list", "rows", "grid")
GROUP_TARGETS = ("10k", "50k")
GROUP_GATE_END = 9          # split's 6 tracks and next's 3 (OpenPathProbeCore.h's kGroupFixtureGateEnd)
GROUP_GATE = {"0": [0, 2, 4, 6], "1": [0, 6]}


def group_starts(text):
    """A group_pattern line's starts, as numbers; [] for "-" or nothing readable."""
    if not text or text == "-":
        return []
    out = []
    for part in text.split(","):
        number = to_int(part)
        if number is None:
            return []
        out.append(number)
    return out


def group_gate_passes(record):
    """N6's gate on one group_pattern line, read again from its starts rather than its own gate= field."""
    want = GROUP_GATE.get(record.get("on"))
    return want is not None and [s for s in group_starts(record.get("starts")) if s < GROUP_GATE_END] == want


def group_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "group_pattern"), None)


def group_fixture_supported(launch):
    return (launch.group_fixture or {}).get("fixture") == "ok"


def group_got(record, *keys):
    return " ".join("%s=%s" % (key, (record or {}).get(key, "-")) for key in keys)


def group_first_checks(launch):
    """Launch 1's checks: (what, passed, what it rests on)."""
    trial = group_trial_of(launch)
    if trial is None:
        return [("The group_pattern trial ran", False, "no group_pattern trial in this launch")]
    status = trial.end_fields.get("status")
    checks = [("The trial ran to its end", status == "ok", "ended %s" % (status or "unfinished"))]
    fixture = launch.group_fixture
    checks.append(("The fixture's self-check ran: ok, or unsupported and said so (N6)",
                   fixture is not None and fixture.get("fixture") in ("ok", "unsupported"),
                   group_got(fixture, "items", "split_artists", "split_album_artists", "tagged_album_artist", "fixture",
                             "reason") if fixture is not None else "no group_fixture line"))
    if group_fixture_supported(launch):
        by_step = {(r.get("on"), r.get("style")): r for r in launch.group_patterns}
        for on, word in (("0", "off"), ("1", "on")):
            for style in GROUP_STYLES:
                record = by_step.get((on, style))
                want = ",".join(str(n) for n in GROUP_GATE[on])
                passed = (record is not None and record.get("settle") == "ok" and record.get("shown") == "1" and
                          record.get("header0_ok") == "1" and group_gate_passes(record))
                checks.append(("Option %s, %s: split and next start at %s, group 0 named by track 0 (N6)" % (word, style, want),
                               passed, group_got(record, "starts", "settle", "shown", "header0_ok") if record else "no line"))
        hashes = {on: {r.get("spec_hash") for r in launch.group_patterns if r.get("on") == on} for on in ("0", "1")}
        checks.append(("The spec key differs with the option on (one hash each way)",
                       len(hashes["0"]) == 1 and len(hashes["1"]) == 1 and hashes["0"] != hashes["1"],
                       "off %s, on %s" % (",".join(sorted(h or "-" for h in hashes["0"])) or "-",
                                          ",".join(sorted(h or "-" for h in hashes["1"])) or "-")))
    by_target = {r.get("target"): r for r in launch.group_invariants}
    for target in GROUP_TARGETS:
        record = by_target.get(target)
        sampled = to_int((record or {}).get("sampled"), -1)
        passed = (record is not None and record.get("status") == "ok" and record.get("window_same") == "1" and
                  record.get("full_same") == "1" and sampled > 0 and record.get("headers_ok") == record.get("sampled") and
                  record.get("off_ge") == "1" and record.get("spec_a") != record.get("spec_b"))
        checks.append(("The invariant on %s: B's starts are A's, after the window and in full, each sampled B header its "
                       "first track's, B off has at least A's groups" % target, passed,
                       group_got(record, "status", "items", "window_a", "window_b", "window_same", "full_a", "full_b",
                                 "full_same", "sampled", "headers_ok", "off_groups", "off_ge") if record else "no line"))
    opened = {r.get("target"): r for r in launch.group_b_opens}
    hashes = {r.get("spec_hash") for r in launch.group_b_opens}
    passed = (all((opened.get(t) or {}).get("settle") == "ok" and (opened.get(t) or {}).get("shown") == "1"
                  for t in GROUP_TARGETS) and len(hashes) == 1)
    checks.append(("B opened on 10k and 50k until quiet, under one spec key, so their files are written under it", passed,
                   "; ".join("%s %s" % (t, group_got(opened.get(t), "settle", "shown", "groups")) for t in GROUP_TARGETS)))
    checks.append(("Nothing played: no guard stop (K2)",
                   launch.guard_stops == 0 and trial.end_fields.get("guard_stops") == "0",
                   "%d guard stops, the trial's guard_stops=%s" % (launch.guard_stops, trial.end_fields.get("guard_stops", "-"))))
    return checks


def group_second_checks(launch, first):
    """Launch 2's checks under the pinned B: (what, passed, what it rests on)."""
    pinned = launch.group_preset
    hashes = {r.get("spec_hash") for r in first.group_b_opens} if first is not None else set()
    checks = [("The plan's group_preset pinned the invariant's B, the spec launch 1 opened under",
               pinned is not None and pinned.get("status") == "pinned" and len(hashes) == 1 and
               pinned.get("spec_hash") in hashes,
               group_got(pinned, "name", "status", "spec_hash") + " (launch 1: %s)" % (",".join(sorted(h or "-" for h in hashes)) or "-"))]
    for kind, target in (("cold", "10k"), ("switch", "50k")):
        trial = next((t for t in launch.trials if t.fields.get("kind") == kind and t.fields.get("label") == target), None)
        checks.append(("The %s open of %s under B hits the file launch 1 wrote under B's key" % (kind, target),
                       trial is not None and trial.cache == "hit",
                       "cache=%s" % (trial.cache or "-") if trial is not None else "no such trial"))
    # The edits verdict the classic set holds: every flag analyse_edits sets fails it, from a skipped step or a span that
    # read the whole list to D11's full replace and the put back. Its steps must have been read, so a launch left
    # unanalysed doesn't pass on no flags.
    edits = next((t for t in launch.trials if t.fields.get("kind") == "edits"), None)
    put_back = (edits.put_back or {}) if edits is not None else {}
    checks.append(("The edits trial under B: settled with no timeout and no flag (no step skipped, no span that read the "
                   "whole list, each flush drawn, D11's full replace), and its list put back as it was",
                   edits is not None and edits.end_fields.get("status") == "settled" and
                   edits.end_fields.get("timeouts") == "0" and put_back.get("same") == "1" and bool(edits.edit_steps) and
                   not edits.flags,
                   group_got(edits.end_fields, "status", "steps", "timeouts", "skipped") + " " +
                   group_got(put_back, "same", "count") + ", %d steps read, " % len(edits.edit_steps) +
                   ("flags: " + "; ".join(edits.flags) if edits.flags else "no flag")
                   if edits is not None else "no edits trial"))
    for target in GROUP_TARGETS:
        panel = next((r for r in launch.shadow if r.get("label") == target and r.get("patterns") == "panel"), None)
        checks.append(("The shadow check on %s under B: tracks compared, 0 mismatches, keys equal" % target,
                       panel is not None and to_int(panel.get("compared"), 0) > 0 and panel.get("mismatches") == "0" and
                       panel.get("key") == "0",
                       group_got(panel, "compared", "mismatches", "header", "subgroup", "key") if panel
                       else "no panel shadow line"))
    checks.append(("Nothing played: no guard stop (K2)", launch.guard_stops == 0, "%d guard stops" % launch.guard_stops))
    return checks


def group_verdict(first_folder, second_folder):
    """The pair: pass, or fail and which checks. An unsupported fixture says so: the gate then rests on the invariant."""
    first = verdict_launch(first_folder)
    second = verdict_launch(second_folder)
    analyse_launch(second)
    if group_trial_of(first) is None:
        return "fail: no group_pattern trial in launch 1"
    failed = [what for what, passed, _ in group_first_checks(first) + group_second_checks(second, first) if not passed]
    if failed:
        return "fail: " + "; ".join(failed)
    if not group_fixture_supported(first):
        return ("pass: the fixture is unsupported (%s), so the gate rests on the invariant alone and hands-on item 4 is "
                "required before 2.0" % (first.group_fixture or {}).get("reason", "-"))
    return "pass"


def group_lines(launches):
    """The group_pattern pair's checks, or nothing for a label with none."""
    firsts = [l for l in launches if group_trial_of(l) is not None]
    if not firsts:
        return []
    lines = ["## Group pattern", "",
             "A group pattern decides where groups break (P9-5, N6, \"Group pattern\" in docs/OPEN_PATH_PROBE.md): the "
             "fixture's split album is three groups with the option off and one with it on, in List, Rows and Grid, while the "
             "next album keeps its own; on the 10k and 50k fixtures B's starts are A's; and with B pinned the next launch hits "
             "B's files, runs its edits with no flag and puts them back, and reads keys equal. Counts and hashes only.", ""]
    seconds = [l for l in launches if l.group_preset is not None]
    for first in firsts:
        second = next((l for l in seconds if l.rep == first.rep + 1), None)
        checks = group_first_checks(first) + (group_second_checks(second, first) if second is not None else
                                              [("Launch 2 under B ran", False, "no launch with a group_preset")])
        failed = [what for what, passed, _ in checks if not passed]
        word = "FAIL" if failed else ("pass, fixture unsupported" if not group_fixture_supported(first) else "pass")
        lines.extend(["%s: %s." % (first.describe(), word), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
        if first.group_fixture is not None:
            lines.append("tagged.cue, logged only: album artist read from the disc PERFORMER=%s; all starts off %s, on %s."
                         % (first.group_fixture.get("tagged_album_artist", "-"),
                            next((r.get("starts") for r in first.group_patterns if r.get("on") == "0"), "-"),
                            next((r.get("starts") for r in first.group_patterns if r.get("on") == "1"), "-")))
            lines.append("")
    return lines


def group_flags(launches):
    """A failing group_pattern launch 1's checks."""
    flags = []
    for launch in launches:
        if group_trial_of(launch) is None:
            continue
        flags.extend("group pattern, %s: %s" % (launch.describe(), what)
                     for what, passed, _ in group_first_checks(launch) if not passed)
    return flags


# The profile census (W1): what the run copy held before a launch and after it (probe_sandbox.sh census), and what the
# probe read in process at the plan's end ("# census_pl", "# census_cfg"). After equals before, but for what a control run
# showed the host doing by itself, which census_host_deltas.txt lists. docs/OPEN_PATH_PROBE.md, "Census".
CENSUS_BEFORE, CENSUS_AFTER = "census-before.txt", "census-after.txt"
# 2 from K11 (W2): each playlist's playlist file, content=. 3 from W2d: the playlist active at launch, the active line. 4 from
# Z1: SimPlaylist's own keys and the jl.browsing keys, the spl and jl lines. 5 from P9-9: the copy's UI-Layout.txt and the
# shell trial's folder and files, the layout and shell_trial lines. 4 still reads, with no layout to compare; before and
# after must be the same version.
CENSUS_VERSION = "5"
CENSUS_VERSIONS = ("4", "5")
# P9-9: the codes the layout and shell_trial lines give, which no control file may allow; a shell_trial launch's census
# names them as the trial's own files instead of as changed.
SHELL_TRIAL_CENSUS_CODES = ("layout", "shell_trial")
SHELL_TRIAL_CENSUS_FILES = ("saved", "state", "edited")
DEFAULT_HOST_DELTAS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "census_host_deltas.txt")
# Z1: SimPlaylist's own writes a control run showed, which census_spl_allow.txt lists in the host deltas file's form: only
# spl:<name> (a fixed name's key added, removed or changed) and spl:<family> (anchors, v1anchors, v1cache or other). Never a
# jl:<suffix>: with Browsing off nothing writes a jl.browsing key, so no file can let one through.
DEFAULT_SPL_ALLOW = os.path.join(os.path.dirname(os.path.abspath(__file__)), "census_spl_allow.txt")
CENSUS_SPL_CODE = re.compile(r"spl:[a-z][a-z0-9_]*(\.[a-z0-9_]+)*")
# What a control may allow, per trial kind: the playlists' order, files index.txt doesn't name, and on a fixture or a user
# playlist its property values (the same property GUIDs), its markers table, the rest of its props file (the schema,
# another table, the file coming or going), or its playlist file's bytes (K11); the markers table and the playlist file
# of the playlist active at launch (W2d), which the host saves at quit (K1), as their own class; and a lock by its name's
# hash and its mask. Never a playlist added or removed, a property GUID, index.txt's lines, or a jl.browsing row or key:
# those are what SimPlaylist's own writes change.
CENSUS_PARTS = ("values", "markers", "rest", "content")
CENSUS_CLASSES = ("fixture", "user")
# W2d: only these two take the active class. Its other parts stay fixture or user, and an active line allows nothing on
# any other playlist.
CENSUS_ACTIVE_PARTS = ("markers", "content")
CENSUS_ALLOWABLE = (("order", "orphans") + tuple("%s:%s" % (part, kind) for part in CENSUS_PARTS for kind in CENSUS_CLASSES) +
                    tuple("%s:active" % part for part in CENSUS_ACTIVE_PARTS))
CENSUS_LOCK = re.compile(r"lock:[0-9a-f]{16}:0x[0-9a-f]+")
# A props file the census couldn't read: not a plain file, or a journal beside it.
CENSUS_UNREAD = ("-", "error", "journal")
CENSUS_HASHES = ("dump", "props", "keys", "markers", "rest")
# A playlist file the census couldn't read (K11): a link, or unreadable.
CENSUS_CONTENT_UNREAD = ("-", "error")
# The fixtures' names (probe_sandbox.sh's FIXTURE_NAMES): a plan that names one names the fixtures for the content check.
CENSUS_FIXTURE_NAMES = ("probe 10k", "probe 50k")
CENSUS_GUID = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")


def census_guid_hash(guid):
    """FNV-1a, 64 bits, over the GUID as the host prints it, upper case with no braces: the census's gh."""
    value = 0xcbf29ce484222325
    for byte in guid.upper().encode("ascii"):
        value = ((value ^ byte) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return "%016x" % value


# A column header's sort (P9-7, N3, N13, N14; measure_open_path.sh --sort, "Header sort" in docs/OPEN_PATH_PROBE.md): the
# sort trial's steps on the 10k and 50k fixtures and a 200k scratch playlist (variant main), a bound panel's (bound), and a
# quit with a sort out (quit, two launches). State and hashes are checked; the times are reported, not gated.
SORT_RESULTS = {0: "sorted", 1: "in order already", 2: "refused", 3: "no pattern", 4: "dropped", 5: "cancelled", 6: "gone"}
SORT_MAIN_SPANS = ("sort_snapshot", "sort_apply", "sort_reorder", "sort_flush")
SORT_FIXTURES = ("10k", "50k")
SORT_QUIT_WAIT_MS = 1000  # the shutdown gate's timeout (PlaylistCallbacks.mm's kWorkerDrainTimeout)


def sort_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "sort"), None)


def sort_variant_of(launch):
    trial = sort_trial_of(launch)
    return None if trial is None else (trial.fields.get("variant") or plan_trial(launch, trial).get("variant") or "main")


def sort_step(launch, name):
    return next((r for r in launch.sort_steps if r.get("name") == name), None)


def sort_got(record, *keys):
    return " ".join("%s=%s" % (key, (record or {}).get(key, "-")) for key in keys) if record else "no such step"


def sort_window(launch, name):
    """The events of a step: after the line before it, up to its own line."""
    steps = launch.sort_steps
    for i, record in enumerate(steps):
        if record.get("name") == name:
            low = steps[i - 1]["_t"] if i > 0 else (sort_trial_of(launch).begin_t or 0)
            return [e for e in launch.events if low < e.t <= record["_t"]]
    return []


def sort_span_ms(launch, name, span):
    """A step's span, summed, in ms; None with none."""
    return span_ms(sort_window(launch, name), span)


def sort_sorted(record, descending):
    """A sort step that sorted the list that way: driven, one sort asked for past the gate, sorted (or in order already),
    the host's own sort agreeing, the mark and the chevron on the trial's column that way, and settled."""
    if record is None:
        return False
    return (record.get("driven") == "1" and record.get("snapshots") == "1" and record.get("result") in ("0", "1") and
            record.get("verified") == "1" and record.get("descending") == ("1" if descending else "0") and
            record.get("mark_col") == "same" and record.get("mark_desc") == ("1" if descending else "0") and
            record.get("mark_undo") == ("1" if record.get("result") == "0" else "0") and record.get("ind_col") == "same" and
            record.get("ind_desc") == ("1" if descending else "0") and record.get("settle") == "ok")


SORT_SORTED_KEYS = ("driven", "why", "snapshots", "result", "verified", "mark_col", "mark_desc", "mark_undo", "ind_col",
                    "ind_desc", "settle")


def sort_back_to(record, earlier):
    """A step that left the list as an earlier step did, with no mark or chevron left, settled."""
    return (record is not None and earlier is not None and record.get("driven") == "1" and
            record.get("order") == earlier.get("order") and record.get("count") == earlier.get("count") and
            record.get("mark_col") == "-" and record.get("ind_col") == "-" and record.get("settle") == "ok")


def sort_fixture_checks(launch, target):
    """One list's steps: the click, again, Cmd+Z twice, the menu's Sort Descending and Undo Sort, and the put-back."""
    p = lambda name: sort_step(launch, "%s_%s" % (target, name))
    deep, click, again, undo, undo_again = p("deep"), p("click"), p("click_again"), p("undo"), p("undo_again")
    menu, undo_sort, put_back = p("menu_descending"), p("undo_sort"), p("put_back")
    checks = [
        ("%s: opened, at three quarters, with a column to sort by" % target,
         deep is not None and deep.get("driven") == "1" and deep.get("settle") == "ok",
         sort_got(deep, "driven", "why", "top_after", "settle")),
        ("%s: a click sorts ascending, verified by the host's own sort; the mark and the chevron on its column" % target,
         sort_sorted(click, False), sort_got(click, *SORT_SORTED_KEYS)),
        ("%s: a second click sorts descending" % target, sort_sorted(again, True), sort_got(again, *SORT_SORTED_KEYS)),
        ("%s: Cmd+Z gives the first sort's order back, the mark gone" % target, sort_back_to(undo, click),
         sort_got(undo, "order", "mark_col", "ind_col", "settle")),
        ("%s: Cmd+Z again gives the starting order back" % target, sort_back_to(undo_again, deep),
         sort_got(undo_again, "order", "mark_col", "ind_col", "settle")),
        ("%s: the menu showed both sort items enabled, and Sort Descending sorts descending" % target,
         sort_sorted(menu, True) and (menu or {}).get("menu") == "A+_D+", sort_got(menu, "menu", *SORT_SORTED_KEYS)),
        ("%s: Undo Sort, shown with the mark live (N4), gives the starting order back" % target,
         sort_back_to(undo_sort, deep) and (undo_sort or {}).get("menu") == "A+_D+*_U+",
         sort_got(undo_sort, "menu", "order", "mark_col", "settle")),
        ("%s: the list ends in its starting order, with nothing to put back" % target,
         put_back is not None and put_back.get("put_back") == "same" and put_back.get("order") == (deep or {}).get("order"),
         sort_got(put_back, "put_back", "order")),
    ]
    return checks


def sort_checks(launch):
    """The main variant's checks: (what, passed, what it rests on)."""
    trial = sort_trial_of(launch)
    if trial is None:
        return [("The sort trial ran", False, "no sort trial in this launch")]
    status = trial.end_fields.get("status")
    checks = [("The trial ran to its end", status == "ok", "ended %s" % (status or "unfinished"))]
    for target in SORT_FIXTURES:
        checks.extend(sort_fixture_checks(launch, target))
    deep10, playing, double, double_undo = (sort_step(launch, n) for n in ("10k_deep", "10k_playing", "10k_double_click",
                                                                           "10k_double_undo"))
    checks.append(("10k: a click on a column that can't sort (Playing) does nothing",
                   playing is not None and playing.get("driven") == "1" and playing.get("snapshots") == "0" and
                   playing.get("order") == (deep10 or {}).get("order") and playing.get("mark_col") == "-",
                   sort_got(playing, "driven", "why", "snapshots", "order", "mark_col")))
    checks.append(("10k: a double click sorts once", sort_sorted(double, False), sort_got(double, *SORT_SORTED_KEYS)))
    checks.append(("10k: and its Cmd+Z gives the starting order back", sort_back_to(double_undo, deep10),
                   sort_got(double_undo, "order", "mark_col", "settle")))
    deep, click, undo = (sort_step(launch, "200k_" + n) for n in ("deep", "click", "undo"))
    checks.append(("200k (repeated items): a click sorts ascending, verified", sort_sorted(click, False),
                   sort_got(click, *SORT_SORTED_KEYS)))
    checks.append(("200k: Cmd+Z gives the starting order back", sort_back_to(undo, deep), sort_got(undo, "order", "settle")))
    lock, locked, unlock = (sort_step(launch, "200k_" + n) for n in ("lock", "locked_click", "unlock"))
    checks.append(("200k: under a probe lock against reordering a click sorts nothing, with both items disabled and the "
                   "undo history as it was",
                   locked is not None and lock is not None and locked.get("driven") == "1" and
                   locked.get("snapshots") == "0" and locked.get("order") == lock.get("order") and
                   locked.get("undo") == lock.get("undo") and locked.get("menu") == "A-_D-" and locked.get("mark_col") == "-",
                   sort_got(locked, "driven", "why", "snapshots", "menu", "order", "undo", "mark_col")))
    dropped, dropped_back = sort_step(launch, "200k_dropped"), sort_step(launch, "200k_dropped_back")
    checks.append(("200k: one track added right after a click: the sort dropped, no undo point, nothing reordered",
                   dropped is not None and unlock is not None and dropped.get("driven") == "1" and
                   dropped.get("snapshots") == "1" and dropped.get("result") == "4" and
                   dropped.get("undo") == unlock.get("undo") and dropped.get("mark_col") == "-" and
                   to_int(dropped.get("count"), -1) == to_int(unlock.get("count"), -2) + 1,
                   sort_got(dropped, "driven", "why", "snapshots", "result", "undo", "count", "mark_col")))
    checks.append(("200k: the added track taken off, the starting order back", sort_back_to(dropped_back, deep),
                   sort_got(dropped_back, "order", "settle")))
    removed = sort_step(launch, "200k_remove")
    checks.append(("The scratch playlist removed, and none left",
                   removed is not None and removed.get("driven") == "1" and trial.end_fields.get("left") == "0",
                   "%s left=%s" % (sort_got(removed, "driven", "why"), trial.end_fields.get("left", "-"))))
    not_driven = [r.get("name", "-") for r in launch.sort_steps if r.get("driven") != "1"]
    checks.append(("Every step driven", bool(launch.sort_steps) and not not_driven,
                   ("not driven: " + ", ".join(not_driven)) if not_driven else "%d steps" % len(launch.sort_steps)))
    checks.extend(sort_common_checks(launch, trial))
    return checks


def sort_common_checks(launch, trial):
    """What every variant but quit's first launch holds: the census untouched, no Finder act, nothing played."""
    census = census_verdict_of(launch, read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW))
    return [
        ("The census: profile untouched but the fixtures' content (P9-7)", census["word"] == "untouched", census["text"]),
        ("The Finder-open policy never acted", trial.end_fields.get("finder_acts") == "0",
         "finder_acts=%s" % trial.end_fields.get("finder_acts", "-")),
        ("Nothing played: no guard stop (K2)", launch.guard_stops == 0 and trial.end_fields.get("guard_stops") == "0",
         "%d guard stops, the trial's guard_stops=%s" % (launch.guard_stops, trial.end_fields.get("guard_stops", "-"))),
    ]


def sort_bound_checks(launch):
    """The bound variant's checks."""
    trial = sort_trial_of(launch)
    if trial is None:
        return [("The sort trial ran", False, "no sort trial in this launch")]
    status = trial.end_fields.get("status")
    opened, deep, click, undo, put_back = (sort_step(launch, "bound_" + n) for n in ("open", "deep", "click", "undo",
                                                                                     "put_back"))
    a_orders = {r.get("a_order") for r in (opened, deep, click, undo, put_back) if r is not None}
    return [
        ("The trial ran to its end", status == "ok", "ended %s" % (status or "unfinished")),
        ("The panel bound to 50k opened, at three quarters, with 10k active",
         deep is not None and deep.get("driven") == "1" and deep.get("active") == "10k",
         sort_got(deep, "driven", "why", "active")),
        ("A click on its header sorts the 50k fixture, verified, with 10k still active", sort_sorted(click, False) and
         (click or {}).get("active") == "10k", sort_got(click, "active", *SORT_SORTED_KEYS)),
        ("Its Cmd+Z gives 50k's starting order back", sort_back_to(undo, deep), sort_got(undo, "order", "settle")),
        ("The 10k fixture untouched throughout", len(a_orders) == 1 and "-" not in a_orders and None not in a_orders,
         "a_order " + ", ".join(sorted(str(o) for o in a_orders))),
        ("50k ends in its starting order", put_back is not None and put_back.get("put_back") == "same",
         sort_got(put_back, "put_back")),
    ] + sort_common_checks(launch, trial)


SORT_ORDER_OUTCOMES = {1: "done", 2: "aborted", 3: "failed", 4: "skipped"}  # sort_order_e's b (OpenPathTimers.h)


def sort_quit_holders(events):
    """Who was in the host when the quit's wait ended (F2, D303): art loads and rechecks, as art_host spans begun and not
    ended, counted by thread, and the sort's work, as a sort_order_b with no sort_order_e. (art, sort), or None with no
    quit_wait_e."""
    wait = next((e for e in events if e.name == "quit_wait_e"), None)
    if wait is None:
        return None
    art, sort = {}, 0
    for e in events:
        if e.t > wait.t:
            break
        if e.name in ("art_host_b", "art_host_e"):
            art[e.thread] = art.get(e.thread, 0) + (1 if e.name == "art_host_b" else -1)
        elif e.name == "sort_order_b":
            sort += 1
        elif e.name == "sort_order_e":
            sort -= 1
    return sum(n for n in art.values() if n > 0), max(sort, 0)


def sort_quit_end(events):
    """How the click's sort work ended at the quit: (outcome, ms from the gate closing to its end, whether it ended before the
    quit's wait did), from the first sort_order_e after the last sort_order_b, or None with none."""
    begun = [e for e in events if e.name == "sort_order_b"]
    if not begun:
        return None
    end = next((e for e in events if e.name == "sort_order_e" and e.t >= begun[-1].t), None)
    if end is None:
        return None
    gate = next((e for e in events if e.name == "gate_closed"), None)
    wait = next((e for e in events if e.name == "quit_wait_e"), None)
    return (SORT_ORDER_OUTCOMES.get(end.b, str(end.b)), None if gate is None else (end.t - gate.t) / 1e6,
            wait is None or end.t <= wait.t)


def sort_quit_ended_in_time(end):
    """N3: the sort's work ended at the quit's abort well inside the gate's wait, or came back before the wait was over."""
    if end is None:
        return False
    outcome, after_gate_ms, before_wait_end = end
    if not before_wait_end:
        return False
    if after_gate_ms is None or after_gate_ms >= SORT_QUIT_WAIT_MS / 2:
        return False
    # Done may come back before the gate closed (a negative time); aborted is the quit's own doing, so after it.
    return outcome == "done" or (outcome == "aborted" and after_gate_ms >= 0)


def sort_quit_checks(first, second):
    """The quit variant's checks, across its two launches."""
    trial = sort_trial_of(first)
    if trial is None:
        return [("The sort trial ran in launch 1", False, "no sort trial in launch 1")]
    quit = first.sort_quit or {}
    wait = next((e for e in first.events if e.name == "quit_wait_e"), None)
    wait_ms = span_ms(first.events, "quit_wait")
    orders = [e for e in first.events if e.name == "sort_order_e"]
    holders = sort_quit_holders(first.events)
    end = sort_quit_end(first.events)
    check = second.sort_quit_check or {} if second is not None else {}
    smoke = second.smoke if second is not None else {}
    checks = [
        ("Launch 1: the 200k scratch playlist sorted by a click, its work in the host when the plan quit (N3)",
         first.sort_quit is not None and quit.get("order_begun") == "1" and trial.end_fields.get("status") == "ok",
         sort_got(first.sort_quit, "count", "order_begun", "running", "waited_ms")),
        ("Launch 1: no art load or recheck out at the click, so the quit's wait is the sort's (F2)",
         quit.get("loads_out") == "0" and quit.get("rechecks_out") == "0",
         sort_got(first.sort_quit, "loads_out", "rechecks_out", "art_waited_ms")),
        ("Launch 1 quit clean: on_quit reached, its wait ended, no crash (quit-check)", first.done.get("quit") == "clean",
         "quit=%s" % first.done.get("quit", "-")),
        ("The sort's work ended at the quit's abort within half the gate's %d ms, or came back first (N3)" %
         SORT_QUIT_WAIT_MS, sort_quit_ended_in_time(end),
         "no sort_order_e after its sort_order_b" if end is None else "outcome=%s after_gate=%s before_wait_end=%d" % (
             end[0], "-" if end[1] is None else "%.1f ms" % end[1], 1 if end[2] else 0)),
        ("The quit's wait for workers: none left, well under the gate's %d ms (N3)" % SORT_QUIT_WAIT_MS,
         wait is not None and wait.a == 0 and wait_ms is not None and wait_ms < SORT_QUIT_WAIT_MS / 2,
         "still_in=%s wait=%s%s" % ("-" if wait is None else wait.a, "-" if wait_ms is None else "%.1f ms" % wait_ms,
                                    "" if holders is None else "; in the host then: art=%d sort=%d" % holders)),
        ("Launch 2: smoke ran: the playlists read, nothing playing, a draw",
         to_int(smoke.get("playlists"), 0) > 0 and "read_error" not in smoke and smoke.get("is_playing") == "0" and
         smoke.get("draw_fired") == "1",
         " ".join("%s=%s" % (key, smoke.get(key, "-")) for key in ("playlists", "is_playing", "draw_fired")) if smoke
         else "no smoke line"),
        ("Launch 2: the scratch playlist found, in the order launch 1 left it before the click, then removed",
         second is not None and check.get("found") == "1" and check.get("order") == quit.get("order") and
         check.get("count") == quit.get("count") and check.get("removed") == "1",
         "%s; launch 1 order=%s count=%s" % (sort_got(second.sort_quit_check if second is not None else None, "found",
                                                      "order", "count", "removed"), quit.get("order", "-"),
                                             quit.get("count", "-"))),
        ("Nothing played: no guard stop in either launch (K2)",
         first.guard_stops == 0 and (second is None or second.guard_stops == 0),
         "%d and %s guard stops" % (first.guard_stops, "-" if second is None else second.guard_stops)),
    ]
    return checks, ("aborted by the quit" if any(e.b == 2 for e in orders) else
                    "came back first" if any(e.b == 1 for e in orders) else "no sort_order_e")


def sort_verdict(folder):
    """One --sort launch (main): pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if sort_trial_of(launch) is None:
        return "fail: no sort trial in this launch"
    if sort_variant_of(launch) != "main":
        return "fail: the sort trial's variant is %s, not main" % sort_variant_of(launch)
    failed = [what for what, passed, _ in sort_checks(launch) if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def sort_bound_verdict(folder):
    """One --sort --bound launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    if sort_trial_of(launch) is None:
        return "fail: no sort trial in this launch"
    if sort_variant_of(launch) != "bound":
        return "fail: the sort trial's variant is %s, not bound" % sort_variant_of(launch)
    failed = [what for what, passed, _ in sort_bound_checks(launch) if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def sort_quit_verdict(first_folder, second_folder):
    """A --sort --quit pair: pass, with what the sort's work did at the quit, or fail and which checks."""
    first = verdict_launch(first_folder)
    second = verdict_launch(second_folder)
    first.done = read_done(first_folder)
    if sort_trial_of(first) is None or sort_variant_of(first) != "quit":
        return "fail: no sort trial of variant quit in launch 1"
    checks, order = sort_quit_checks(first, second)
    failed = [what for what, passed, _ in checks if not passed]
    return ("pass: the sort's work %s" % order) if not failed else "fail: " + "; ".join(failed)


def read_done(folder):
    """A launch folder's measure.done, as key=value lines."""
    done = {}
    path = os.path.join(folder, "measure.done")
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                key, _, value = line.strip().partition("=")
                if key:
                    done[key] = value
    return done


def sort_numbers(launch, name):
    """A sort step's numbers, as the report lists them: main-thread spans, the order off main, the longest gap, groups,
    the first grouped paint and the stale header draws."""
    record = sort_step(launch, name)
    if record is None:
        return None
    cells = []
    for span in SORT_MAIN_SPANS:
        ms = sort_span_ms(launch, name, span)
        cells.append("-" if ms is None else "%.1f" % ms)
    order = sort_span_ms(launch, name, "sort_order")
    cells.append("-" if order is None else "%.0f" % order)
    cells.append(record.get("main_gap_ms", "-"))
    cells.append("%s → %s" % (record.get("groups_before", "-"), record.get("groups_after", "-")))
    cells.append(record.get("first_grouped_ms", "-"))
    cells.append("%s / %s" % (record.get("stale_draws", "-"), record.get("stale_ms", "-")))
    cells.append(record.get("own_windows", "-"))
    return cells


SORT_NUMBERED = ("10k_click", "10k_click_again", "10k_undo", "10k_menu_descending", "10k_undo_sort", "50k_click",
                 "50k_click_again", "50k_undo", "50k_menu_descending", "50k_undo_sort", "200k_click", "200k_undo",
                 "bound_click", "bound_undo")


def sort_arm_of(launch):
    """P9-8's A/B arm, from the plan's own_window: "on", "off", or None for a plan without it (the shipped behaviour)."""
    value = launch.plan.get("own_window")
    return "on" if value is True else "off" if value is False else None


def sort_lines(launches):
    """The sort launches' checks and numbers, or nothing for a label with none."""
    taken = [l for l in launches if sort_trial_of(l) is not None]
    if not taken:
        return []
    lines = ["## Header sort", "",
             "A click on a column header sorts the playlist and Cmd+Z undoes it (P9-7, \"Header sort\" in "
             "docs/OPEN_PATH_PROBE.md). The checks rest on state and hashes. The numbers are reported, not gated: in ms, "
             "the main-thread spans sort_snapshot, sort_apply, sort_reorder and sort_flush, sort_order off main, the "
             "longest gap on main while the order was out, the groups before and after (N13: a sort by a track field "
             "splits the albums), the first grouped paint after the reorder (an undo step's: after its Cmd+Z or Undo Sort "
             "was sent), the draws that showed a stale header with how long they lasted, and the opens that were the "
             "panel's own reorder opening a window (P9-8). The 200k list repeats the 50k one four times, so its numbers "
             "are on repeated items and its cold reads undercount.", ""]
    for launch in taken:
        variant = sort_variant_of(launch)
        if variant == "main":
            checks = sort_checks(launch)
        elif variant == "bound":
            checks = sort_bound_checks(launch)
        elif variant == "quit":
            second = next((l for l in launches if sort_variant_of(l) == "quit_check" and l.rep == launch.rep + 1), None)
            checks, order = sort_quit_checks(launch, second)
            checks = checks + [("What the sort's work did at the quit (reported)", True, order)]
        else:
            continue
        failed = [what for what, passed, _ in checks if not passed]
        arm = sort_arm_of(launch)
        lines.extend(["%s, %s%s: %s." % (launch.describe(), variant, ", own_window %s" % arm if arm else "",
                                         "FAIL" if failed else "pass"), "",
                      "| Check | Result | What it rests on |", "|---|---|---|"])
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
        rows = [(name, sort_numbers(launch, name)) for name in SORT_NUMBERED]
        rows = [(name, cells) for name, cells in rows if cells is not None]
        if rows:
            lines.extend(["| Step | snapshot | apply | reorder | flush | order (off main) | longest gap | groups | first "
                          "grouped paint | stale draws / ms | own windows |", "|---|---|---|---|---|---|---|---|---|---|---|"])
            for name, cells in rows:
                lines.append("| %s%s | %s |" % (name, " (repeated items)" if name.startswith("200k") else "",
                                                " | ".join(cells)))
            lines.append("")
    return lines


# P9-8's A/B (N15; measure_open_path.sh --sort --own-window on|off, the arms run ABBA, each under its own label): what a
# header sort and its undo show between the reorder and the first draw with every visible header right, by arm. Kept when
# every launch's sort verdict passes, the on arm's stale header time drops, the row on top stays wherever the off arm kept
# it, and the flag took: own windows in the on arm, none in the off arm. The first grouped paint is listed, not gated: the off
# arm's is the old groups' at once, the on arm's a window's, which D11 measured at 12.3-14.1 ms for count-changing replaces.
SORT_AB_STEPS = ("10k_click", "10k_click_again", "10k_undo", "10k_menu_descending", "10k_undo_sort", "50k_click",
                 "50k_click_again", "50k_undo", "50k_menu_descending", "50k_undo_sort", "200k_click", "200k_undo")


def sort_ab_median(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def sort_ab_ms(value):
    return "-" if value is None else "%.1f" % value


def sort_right_paint_ms(record):
    """From the reorder (an undo's send) to the first draw with every visible header right: the stale time when a draw was
    stale, else the first grouped paint; None when no draw after it was seen."""
    stale_draws = to_int(record.get("stale_draws"), 0)
    stale = to_float(record.get("stale_ms"), -1.0)
    first = to_float(record.get("first_grouped_ms"), -1.0)
    if stale_draws > 0 and stale > 0:
        return stale
    return first if first >= 0 else None


def sort_ab(folders):
    """The A/B's lines: a table by step and arm, then the result, "result: gain" or "result: no gain: <why>"."""
    arms = {"off": [], "on": []}
    lines, reasons = [], []
    for folder in folders:
        launch = verdict_launch(folder)
        name = os.path.basename(folder.rstrip("/"))
        arm = sort_arm_of(launch)
        if arm is None:
            reasons.append("%s has no own_window in its plan" % name)
            continue
        if sort_trial_of(launch) is None or sort_variant_of(launch) != "main":
            reasons.append("%s isn't a --sort launch of variant main" % name)
            continue
        verdict = sort_verdict(folder)
        if verdict != "pass":
            reasons.append("%s (own_window %s) %s" % (name, arm, verdict))
        arms[arm].append(launch)
    for arm in ("off", "on"):
        if not arms[arm]:
            reasons.append("no launch with own_window %s" % arm)
    lines.append("Header sort A/B (P9-8): own_window off %d launch%s, on %d." % (
        len(arms["off"]), "" if len(arms["off"]) == 1 else "es", len(arms["on"])))
    lines.extend(["", "| Step | stale draws off / on | stale ms off / on | first right paint ms off / on | first grouped "
                  "paint ms off / on | top kept off / on | own windows off / on |", "|---|---|---|---|---|---|---|"])
    top_lost = []
    for name in SORT_AB_STEPS:
        cells = {}
        for arm in ("off", "on"):
            records = [r for r in (sort_step(l, name) for l in arms[arm]) if r is not None]
            stale = [to_float(r.get("stale_ms"), -1.0) for r in records]
            kept = sum(1 for r in records if r.get("top_after") == r.get("top_before"))
            cells[arm] = {
                "draws": sort_ab_median([to_int(r.get("stale_draws")) for r in records]),
                "stale": sort_ab_median([v for v in stale if v >= 0]),
                "right": sort_ab_median([sort_right_paint_ms(r) for r in records]),
                "first": sort_ab_median([v for v in (to_float(r.get("first_grouped_ms"), -1.0) for r in records) if v >= 0]),
                "kept": "%d/%d" % (kept, len(records)),
                "kept_all": bool(records) and kept == len(records),
                "seen": bool(records),
                "own": sum(to_int(r.get("own_windows"), 0) for r in records),
                "own_seen": any(r.get("own_windows") is not None for r in records),
            }
        off, on = cells["off"], cells["on"]
        if off["kept_all"] and on["seen"] and not on["kept_all"]:
            top_lost.append(name)
        lines.append("| %s | %s / %s | %s / %s | %s / %s | %s / %s | %s / %s | %s / %s |" % (
            name + (" (repeated items)" if name.startswith("200k") else ""),
            "-" if off["draws"] is None else "%g" % off["draws"], "-" if on["draws"] is None else "%g" % on["draws"],
            sort_ab_ms(off["stale"]), sort_ab_ms(on["stale"]), sort_ab_ms(off["right"]), sort_ab_ms(on["right"]),
            sort_ab_ms(off["first"]), sort_ab_ms(on["first"]), off["kept"], on["kept"],
            off["own"] if off["own_seen"] else "-", on["own"] if on["own_seen"] else "-"))

    def stale_total(launch):
        values = [to_float((sort_step(launch, name) or {}).get("stale_ms"), -1.0) for name in SORT_AB_STEPS]
        return sum(v for v in values if v >= 0)

    def own_total(launch):
        return sum(to_int((sort_step(launch, name) or {}).get("own_windows"), 0) for name in SORT_AB_STEPS)

    stale_off = sort_ab_median([stale_total(l) for l in arms["off"]])
    stale_on = sort_ab_median([stale_total(l) for l in arms["on"]])
    first_on = sort_ab_median([v for l in arms["on"] for v in (
        to_float((sort_step(l, name) or {}).get("first_grouped_ms"), -1.0) for name in SORT_AB_STEPS) if v >= 0])
    lines.extend(["", "Stale header time over these steps, a launch's sum, median: off %s ms, on %s ms. The on arm's first "
                  "grouped paint, median over the steps: %s ms (D11 measured 12.3-14.1 ms for a window)." % (
                      sort_ab_ms(stale_off), sort_ab_ms(stale_on), sort_ab_ms(first_on))])
    if stale_off is not None and stale_on is not None and not stale_on < stale_off:
        reasons.append("the stale header time didn't drop (off %s ms, on %s ms)" % (sort_ab_ms(stale_off),
                                                                                  sort_ab_ms(stale_on)))
    if top_lost:
        reasons.append("the row on top moved with own_window on in " + ", ".join(top_lost))
    if any(own_total(l) > 0 for l in arms["off"]):
        reasons.append("an own window with own_window off: the flag didn't take")
    if arms["on"] and not all(own_total(l) > 0 for l in arms["on"]):
        reasons.append("no own window in an own_window on launch: the flag didn't take")
    lines.append("")
    lines.append("result: gain" if not reasons else "result: no gain: " + "; ".join(reasons))
    return lines


def sort_flags(launches):
    """A failing sort launch's checks."""
    flags = []
    for launch in launches:
        variant = sort_variant_of(launch)
        if variant == "main":
            checks = sort_checks(launch)
        elif variant == "bound":
            checks = sort_bound_checks(launch)
        else:
            continue
        flags.extend("header sort, %s: %s" % (launch.describe(), what) for what, passed, _ in checks if not passed)
    return flags


# The shell trial (P9-9, N7, N14; measure_open_path.sh --shell-trial, "Shell trial" in docs/OPEN_PATH_PROBE.md): one fresh run
# copy with JL Shell added and its own classic layout, two or three launches with one shell_trial action each. The files are
# judged from the census (version 5: the copy's UI-Layout.txt and the trial's simplaylist_shell/ files by hash and size) and
# the trial's own line, the window from its panels census. "Byte for byte" is by SHA-256 and size. skip_restore is the
# negative control: its verdict must fail.
SHELL_TRIAL_RUN_ACTIONS = {
    "main": ("switch", "back", "mode"),
    "edited": ("switch", "back", "mode"),
    "skip_restore": ("switch", "back", "mode"),
    "after_saved": ("switch", "mode"),
    "after_state": ("switch", "mode"),
    "after_layout": ("switch", "mode"),
    "corrupt_saved": ("switch", "back", "mode"),
    "back_after_edited_copy": ("switch", "back", "back"),
    "back_after_restore": ("switch", "back", "mode"),
}
SHELL_TRIAL_SWITCH_FAULTS = ("after_saved", "after_state", "after_layout")
SHELL_TRIAL_BACK_FAULTS = ("back_after_edited_copy", "back_after_restore")
# The runs whose driver writes Scripts/layouts/shell-trial-edited.txt over the switch's line between launches 1 and 2.
SHELL_TRIAL_EDIT_RUNS = ("edited", "back_after_edited_copy")
# The fault runs' table (p9-design P9-9, N7; ShellTrialTests' "the mode at each crash point"): the mode the last launch reads,
# and what UI-Layout.txt then holds: pre, the layout as it was before the run; written, the line the switch wrote; edit, the
# driver's edit. back_after_edited_copy's launch 3 reads its mode, then a Back from there runs to its end.
SHELL_TRIAL_FAULT_TABLE = {
    "after_saved": ("ready", "pre"),
    "after_state": ("own_layout", "pre"),
    "after_layout": ("in_shell", "written"),
    "corrupt_saved": ("backup_damaged", "written"),
    "back_after_edited_copy": ("in_shell_edited", "edit"),
    "back_after_restore": ("own_layout", "pre"),
}
# What a step fault leaves, from that launch's census after: whether state.txt is there, and what UI-Layout.txt holds. The
# saved copy is the layout before the run in every one; at back_after_edited_copy the edit's copy is the edit too.
SHELL_TRIAL_FAULT_FILES = {
    "after_saved": (False, "pre"),
    "after_state": (True, "pre"),
    "after_layout": (True, "written"),
    "back_after_edited_copy": (True, "edit"),
    "back_after_restore": (True, "pre"),
}
SHELL_TRIAL_LAYOUT_WORDS = {"pre": "as before the run", "written": "the written line", "edit": "the edit"}
SHELL_TRIAL_PANEL_KEYS = ("host", "slot", "chrome", "bind", "hidden")
# The words a shell_trial line can carry: mode and mode_before are ShellTrial.h's shellTrialModeName (layout_changed since
# N17, D297), result the probe's own (OpenPathProbe.mm; record_not_removed since N17). probe_report_check.py holds both to
# the sources, so a mode or a result added there and not here fails there first.
SHELL_TRIAL_MODES = ("ready", "already_shell", "in_shell", "in_shell_edited", "layout_changed", "own_layout",
                     "backup_damaged", "error")
SHELL_TRIAL_RESULTS = ("done", "refused", "backup_damaged", "failed", "stopped", "record_not_removed", "read")
ST_SWITCH = "Launch 1's switch ran to its end from ready, and the mode reads in_shell"
ST_SAVED = "The saved copy is the layout as it was before the run, byte for byte"
ST_R2 = "R2: after launch 1's quit UI-Layout.txt still holds the line the switch wrote"
ST_R2_MEASURED = ("R2 was measured: launch 1's switch is shown to have written the line (its line read it back, and the census "
                  "after launch 1 holds its saved copy and state.txt), and the censuses after launch 1 and before launch 2 "
                  "read the layout")
ST_RESTART = "Launch %d's restart was recorded and never run (P9-D19, N14)"
ST_HOSTED = "Launch 2: the shell hosts SimPlaylist (host=1 slot=page)"
ST_EDIT = "The edit between launches 1 and 2 took: UI-Layout.txt is neither the written line nor the layout before the run"
ST_BACK = "Launch 2's Back ran to its end from %s and put the saved bytes back: the mode reads ready"
ST_KEPT = "UI-Layout.shell-edited.txt holds the edit, byte for byte"
ST_AFTER_BACK = ("After launch 2's quit: UI-Layout.txt is the layout as it was before the run, state.txt gone, the saved copy "
                 "kept")
ST_L3_LAYOUT = "Launch 3: UI-Layout.txt is the layout as it was before the run, byte for byte"
ST_L3_MODE = "Launch 3 reads ready and writes nothing"
ST_L3_PANELS = "Launch 3's panels are as in launch 1 before the switch, a plain launch"
ST_L3_SMOKE = "Launch 3's listops and smoke ran to their ends"
ST_L3_CENSUS = "Launch 3's census: profile untouched"
ST_CORRUPT = ("Launch 2 flipped a byte of the saved copy and Back refused it: backup_damaged, UI-Layout.txt unchanged, "
              "state.txt kept, no restart")
ST_FAULT = "Launch %d stopped at %s and exited there as a crash would (70)"
ST_FAULT_FILES = "The files at %s: the saved copy the layout before the run, state.txt %s, UI-Layout.txt %s"
ST_MODE = "Launch %d reads %s with UI-Layout.txt %s, and writes nothing"
ST_SHOWN = "Launch %d: the shell hosts SimPlaylist (host=1 slot=page)"
ST_RESUME_MODE = ("Launch %d reads %s, the table's mode for what the fault left: the edit in place, its copy kept, state.txt "
                  "there")
ST_RESUME_BACK = ("Launch %d's Back from there ran to its end: ready, the layout before the run back, state.txt gone, the saved "
                  "copy and the edit's copy kept")
ST_PREFS = "Prefs: only frame and tab keys in every launch (prefs-diff --allow-added-tabs --fail-removed)"
ST_MANIFEST = "The daily files untouched in every launch (manifest-diff)"
ST_PLAYED = "Nothing played: no guard stop (K2)"
ST_WORDS = "Every launch's shell_trial line names a mode and a result the probe knows"


def shell_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "shell_trial"), None)


def shell_trial_spec(launch):
    """The plan's shell_trial, by its trial if the probe began it, else the first in the plan; {} with none."""
    trial = shell_trial_of(launch)
    if trial is not None:
        return plan_trial(launch, trial)
    trials = launch.plan.get("trials") if isinstance(launch.plan, dict) else None
    return next((t for t in trials or [] if isinstance(t, dict) and t.get("kind") == "shell_trial"), {})


def shell_censuses(launch):
    return (read_census(os.path.join(launch.folder, CENSUS_BEFORE)), read_census(os.path.join(launch.folder, CENSUS_AFTER)))


def shell_layout(census):
    """UI-Layout.txt in a census as (vh, bytes), None with no census or no layout line (one from before version 5)."""
    if not census or not census["layout"]:
        return None
    return census["layout"].get("vh", "-"), census["layout"].get("bytes", "-")


def shell_file(census, word):
    """A trial file in a census as (vh, bytes): saved, state or edited; None with no census or no such line."""
    line = census["shell_trial"].get("file:" + word) if census else None
    return None if line is None else (line.get("vh", "-"), line.get("bytes", "-"))


def shell_there(found):
    return found is not None and found[0] not in ("none", "error", "-")


def shell_text(found):
    if found is None:
        return "no line"
    vh, size = found
    return vh if vh in ("none", "error", "-") else "%s (%s bytes)" % (vh[:12], size)


def shell_hash_text(vh):
    return vh[:12] if vh and len(vh) == 64 else (vh or "-")


def shell_panels(launch, when):
    return [tuple(p.get(key, "-") for key in SHELL_TRIAL_PANEL_KEYS) for p in launch.shell_trial_panels
            if p.get("when") == when]


def shell_panels_text(panels):
    return "; ".join(" ".join("%s=%s" % pair for pair in zip(SHELL_TRIAL_PANEL_KEYS, p)) for p in panels) or "none"


def shell_hosted(launch):
    return any(p.get("host") == "1" and p.get("slot") == "page" and p.get("hidden") == "0"
               for p in launch.shell_trial_panels if p.get("when") == "start")


def shell_got(record, *keys):
    return " ".join("%s=%s" % (key, shell_hash_text(record.get(key, "-")) if key.endswith(("_sha", "_hash")) else
                               record.get(key, "-")) for key in keys)


def shell_unchanged(launch):
    """Whether a launch's census after holds UI-Layout.txt and the trial's files as its census before did, and what each
    said."""
    before, after = shell_censuses(launch)
    if not before or not after or not before["layout"] or not after["layout"]:
        return False, "no census with a layout line, before and after"
    same = before["layout"] == after["layout"] and before["shell_trial"] == after["shell_trial"]
    return same, "UI-Layout.txt %s before, %s after; the trial's folder %s before, %s after" % (
        shell_text(shell_layout(before)), shell_text(shell_layout(after)),
        before["shell_trial"].get("folder", {}).get("folder", "-"), after["shell_trial"].get("folder", {}).get("folder", "-"))


def shell_fault_checks(launch, number, fault, pre, written, edit=None):
    """A launch stopped by a step fault: its line and # fault_exit at that point, no trial_end, and the files it left. edit is
    the driver's edit as (vh, bytes), from the census before launch 2, in a run that has one."""
    record = launch.shell_trial or {}
    exited = launch.fault_exit or {}
    trial = shell_trial_of(launch)
    ended = trial is not None and bool(trial.end_fields)
    checks = [(ST_FAULT % (number, fault),
               record.get("fault") == fault and record.get("step") == fault and record.get("result") == "stopped" and
               exited.get("point") == fault and exited.get("code") == "70" and not ended,
               "%s; fault_exit point=%s code=%s; %s" % (shell_got(record, "fault", "step", "result"), exited.get("point", "-"),
                                                       exited.get("code", "-"), "a trial_end" if ended else "no trial_end"))]
    _, after = shell_censuses(launch)
    state_there, layout_kind = SHELL_TRIAL_FAULT_FILES[fault]
    saved, state, layout = shell_file(after, "saved"), shell_file(after, "state"), shell_layout(after)
    want = {"pre": pre[0] if pre else None, "written": written,
            "edit": edit[0] if shell_there(edit) else None}[layout_kind]
    ok = (pre is not None and saved == pre and (shell_there(state) if state_there else state is not None and state[0] == "none")
          and layout is not None and want is not None and layout[0] == want)
    if fault == "back_after_edited_copy":
        # The edit's copy written before the fault: N7's crash point, the layout not yet restored.
        edited = shell_file(after, "edited")
        ok = ok and shell_there(edited) and edited == edit
    checks.append((ST_FAULT_FILES % (fault, "there" if state_there else "not there",
                                     SHELL_TRIAL_LAYOUT_WORDS[layout_kind] +
                                     (", its copy kept" if fault == "back_after_edited_copy" else "")), ok,
                   "the layout before the run %s; after launch %d: saved %s, state %s, UI-Layout.txt %s%s" % (
                       shell_text(pre), number, shell_text(saved), shell_text(state), shell_text(layout),
                       (", edited %s; the edit %s" % (shell_text(shell_file(after, "edited")), shell_text(edit)))
                       if fault == "back_after_edited_copy" else "")))
    return checks


def shell_mode_checks(launch, number, run, pre, written):
    """The fault run's last launch: the mode and the layout the table says, nothing written; after after_layout, the shell
    showing."""
    want_mode, layout_kind = SHELL_TRIAL_FAULT_TABLE[run]
    record = launch.shell_trial or {}
    before, _ = shell_censuses(launch)
    layout = shell_layout(before)
    want = (pre[0] if pre else None) if layout_kind == "pre" else written
    same, said = shell_unchanged(launch)
    checks = [(ST_MODE % (number, want_mode, SHELL_TRIAL_LAYOUT_WORDS[layout_kind]),
               record.get("action") == "mode" and record.get("result") == "read" and record.get("mode") == want_mode and
               layout is not None and layout[0] == want and same,
               "%s; %s" % (shell_got(record, "result", "mode"), said))]
    if run == "after_layout":
        checks.append((ST_SHOWN % number, shell_hosted(launch), shell_panels_text(shell_panels(launch, "start"))))
    return checks


def shell_resume_checks(launch, number, run, pre, edit):
    """back_after_edited_copy's launch 3: what the fault left reads the table's mode, and a Back from there runs to its end,
    the edit's copy still the edit."""
    want_mode, _ = SHELL_TRIAL_FAULT_TABLE[run]
    record = launch.shell_trial or {}
    before, after = shell_censuses(launch)
    files_before = (shell_layout(before), shell_file(before, "edited"), shell_file(before, "state"), shell_file(before, "saved"))
    files_after = (shell_layout(after), shell_file(after, "edited"), shell_file(after, "state"), shell_file(after, "saved"))
    layout_b, edited_b, state_b, saved_b = files_before
    layout_a, edited_a, state_a, saved_a = files_after

    def files_text(files):
        return "UI-Layout.txt %s, edited %s, state %s, saved %s" % tuple(shell_text(found) for found in files)

    checks = [(ST_RESUME_MODE % (number, want_mode),
               record.get("action") == "back" and record.get("mode_before") == want_mode and shell_there(edit) and
               layout_b == edit and edited_b == edit and shell_there(state_b) and pre is not None and saved_b == pre,
               "%s; before launch %d: %s; the edit %s, the layout before the run %s" % (
                   shell_got(record, "action", "mode_before"), number, files_text(files_before), shell_text(edit),
                   shell_text(pre)))]
    trial = shell_trial_of(launch)
    ended = trial.end_fields.get("status", "unfinished") if trial else "no trial"
    checks.append((ST_RESUME_BACK % number,
                   record.get("step") == "end" and record.get("result") == "done" and record.get("mode") == "ready" and
                   pre is not None and record.get("layout_sha") == pre[0] and record.get("kept_edited") == "1" and
                   ended == "ok" and layout_a == pre and state_a is not None and state_a[0] == "none" and saved_a == pre and
                   shell_there(edit) and edited_a == edit,
                   "%s; ended %s; after launch %d: %s" % (
                       shell_got(record, "step", "result", "mode", "layout_sha", "kept_edited"), ended, number,
                       files_text(files_after))))
    checks.append((ST_RESTART % number, record.get("restart") == "recorded" and record.get("restarts") == "1",
                   shell_got(record, "restart", "restarts")))
    return checks


def shell_edit_check(layout_before2, pre, written):
    """The driver's edit between launches 1 and 2 took: launch 2 found neither the written line nor the layout before."""
    return (ST_EDIT, shell_there(layout_before2) and layout_before2[0] != written and
            (pre is None or layout_before2[0] != pre[0]),
            "UI-Layout.txt before launch 2 %s; the written line %s" % (shell_text(layout_before2), shell_hash_text(written)))


def shell_trial_r2(launches):
    """R2 (p9-design P9-9, the stop condition) from a run's launches in order: (state, what it rests on). held: UI-Layout.txt
    after launch 1's quit is the line the switch wrote. rewritten: launch 1's switch is shown to have written the line (its
    line read the written line back at its end, and the census after launch 1 holds its saved copy and state.txt, so it
    wrote the profile the census reads), and the layout launch 1's quit left for launch 2 is another, as the census before
    launch 2 agrees (in a run with the driver's edit that census holds the edit, which isn't the line either). not
    measured: what isn't shown, the reason. not taken: a run whose launch 1 stops at its fault, before the switch's end."""
    if not launches:
        return "not measured", "no launch"
    run = shell_trial_spec(launches[0]).get("run")
    if run in SHELL_TRIAL_SWITCH_FAULTS:
        return "not taken", "launch 1 of %s stops at its fault before the switch's end" % run
    first = launches[0]
    record = first.shell_trial
    if not record:
        return "not measured", "launch 1 has no shell_trial line"
    if record.get("action") != "switch" or record.get("step") != "end" or record.get("result") != "done":
        return "not measured", "launch 1's switch didn't run to its end: %s" % shell_got(record, "action", "step", "result",
                                                                                        "reason")
    written = record.get("written_sha", "-")
    if written in ("-", "") or written != record.get("line_hash") or record.get("layout_sha") != written:
        return "not measured", "launch 1's line doesn't read the line it wrote back: %s" % shell_got(
            record, "layout_sha", "written_sha", "line_hash")
    _, after1 = shell_censuses(first)
    layout1 = shell_layout(after1)
    if layout1 is None or layout1[0] in ("error", "-"):
        return "not measured", "the census after launch 1 doesn't read UI-Layout.txt: %s" % shell_text(layout1)
    # The switch's files in the profile the census reads; whether the saved copy is the layout before is ST_SAVED's.
    saved1, state1 = shell_file(after1, "saved"), shell_file(after1, "state")
    if not shell_there(saved1) or not shell_there(state1):
        return "not measured", "the census after launch 1 doesn't hold the switch's files: saved %s, state %s" % (
            shell_text(saved1), shell_text(state1))
    if len(launches) < 2:
        return "not measured", "no launch 2"
    before2, _ = shell_censuses(launches[1])
    layout2 = shell_layout(before2)
    if layout2 is None or layout2[0] in ("error", "-"):
        return "not measured", "the census before launch 2 doesn't read UI-Layout.txt: %s" % shell_text(layout2)
    said = "UI-Layout.txt after launch 1's quit %s, before launch 2 %s; the line written %s" % (
        shell_text(layout1), shell_text(layout2), shell_hash_text(written))
    if layout1[0] == written:
        return "held", said
    if layout2[0] == written:
        return "not measured", "the census after launch 1 and the one before launch 2 disagree: " + said
    return "rewritten", said


def shell_trial_checks(launches):
    """The shell trial run's checks over its launches in order: (what, passed, what it rests on)."""
    if not launches:
        return [("The shell trial ran", False, "no shell_trial launch")]
    run = shell_trial_spec(launches[0]).get("run")
    actions = SHELL_TRIAL_RUN_ACTIONS.get(run)
    if actions is None:
        return [("The plan names a shell trial run", False, "run=%s" % run)]
    got = tuple(shell_trial_spec(l).get("action", "-") for l in launches)
    if got != actions:
        return [("The run's launches, one action each: %s" % ", ".join(actions), False,
                 "the launches' actions: %s" % (", ".join(got) or "none"))]
    first = launches[0]
    before1, after1 = shell_censuses(first)
    pre = shell_layout(before1)
    if pre is not None and pre[0] in ("error", "-"):
        pre = None
    rec1 = first.shell_trial or {}
    written = rec1.get("written_sha", "-")
    if written == "-":
        written = rec1.get("line_hash")
    checks = []
    if run in SHELL_TRIAL_SWITCH_FAULTS:
        checks += shell_fault_checks(first, 1, run, pre, written)
        checks += shell_mode_checks(launches[1], 2, run, pre, written)
    else:
        trial1 = shell_trial_of(first)
        ended = trial1.end_fields.get("status", "unfinished") if trial1 else "no trial"
        checks.append((ST_SWITCH, rec1.get("action") == "switch" and rec1.get("step") == "end" and
                       rec1.get("result") == "done" and rec1.get("mode_before") == "ready" and
                       rec1.get("mode") == "in_shell" and ended == "ok",
                       "%s; ended %s" % (shell_got(rec1, "step", "result", "mode_before", "mode"), ended)))
        saved = shell_file(after1, "saved")
        checks.append((ST_SAVED, pre is not None and saved == pre and rec1.get("saved_sha") == pre[0] and
                       rec1.get("saved_bytes") == pre[1],
                       "the layout before the run %s; the saved copy after launch 1 %s; the record's %s" % (
                           shell_text(pre), shell_text(saved), shell_got(rec1, "saved_sha", "saved_bytes"))))
        # R2 is judged only where it was measured; where it wasn't, the run fails on that, not on R2 (the stop condition).
        r2, r2_said = shell_trial_r2(launches)
        if r2 in ("held", "rewritten"):
            checks.append((ST_R2, r2 == "held", r2_said))
        else:
            checks.append((ST_R2_MEASURED, False, r2_said))
        checks.append((ST_RESTART % 1, rec1.get("restart") == "recorded" and rec1.get("restarts") == "1",
                       shell_got(rec1, "restart", "restarts")))
        second = launches[1]
        rec2 = second.shell_trial or {}
        before2, after2 = shell_censuses(second)
        if run == "corrupt_saved":
            saved_before, saved_after = shell_file(before2, "saved"), shell_file(after2, "saved")
            layout_before, layout_after = shell_layout(before2), shell_layout(after2)
            checks.append((ST_CORRUPT, rec2.get("action") == "back" and rec2.get("fault") == "corrupt_saved" and
                           rec2.get("result") == "backup_damaged" and rec2.get("mode_before") == "in_shell" and
                           rec2.get("mode") == "backup_damaged" and rec2.get("restart") == "none" and
                           rec2.get("layout_sha") == written and layout_before is not None and
                           layout_before[0] == written and layout_after == layout_before and pre is not None and
                           saved_before == pre and shell_there(saved_after) and saved_after[0] != pre[0] and
                           shell_there(shell_file(after2, "state")),
                           "%s; UI-Layout.txt %s before, %s after; saved %s before, %s after; state after %s" % (
                               shell_got(rec2, "result", "mode_before", "mode", "restart"), shell_text(layout_before),
                               shell_text(layout_after), shell_text(saved_before), shell_text(saved_after),
                               shell_text(shell_file(after2, "state")))))
            checks += shell_mode_checks(launches[2], 3, run, pre, written)
        elif run in SHELL_TRIAL_BACK_FAULTS:
            edit = None
            if run in SHELL_TRIAL_EDIT_RUNS:
                edit = shell_layout(before2)
                checks.append(shell_edit_check(edit, pre, written))
            checks += shell_fault_checks(second, 2, run, pre, written, edit)
            if run == "back_after_edited_copy":
                checks += shell_resume_checks(launches[2], 3, run, pre, edit)
            else:
                checks += shell_mode_checks(launches[2], 3, run, pre, written)
        else:
            edited = run == "edited"
            checks.append((ST_HOSTED, shell_hosted(second), shell_panels_text(shell_panels(second, "start"))))
            layout_before2 = shell_layout(before2)
            if edited:
                checks.append(shell_edit_check(layout_before2, pre, written))
            want_before = "in_shell_edited" if edited else "in_shell"
            trial2 = shell_trial_of(second)
            ended2 = trial2.end_fields.get("status", "unfinished") if trial2 else "no trial"
            checks.append((ST_BACK % want_before, rec2.get("action") == "back" and rec2.get("step") == "end" and
                           rec2.get("result") == "done" and rec2.get("mode_before") == want_before and
                           rec2.get("mode") == "ready" and pre is not None and rec2.get("layout_sha") == pre[0] and
                           rec2.get("kept_edited") == ("1" if edited else "0") and ended2 == "ok",
                           "%s; ended %s" % (shell_got(rec2, "result", "mode_before", "mode", "layout_sha", "kept_edited"),
                                             ended2)))
            if edited:
                kept = shell_file(after2, "edited")
                checks.append((ST_KEPT, shell_there(kept) and kept == layout_before2,
                               "UI-Layout.shell-edited.txt after launch 2 %s; UI-Layout.txt before it %s" % (
                                   shell_text(kept), shell_text(layout_before2))))
            checks.append((ST_RESTART % 2, rec2.get("restart") == "recorded" and rec2.get("restarts") == "1",
                           shell_got(rec2, "restart", "restarts")))
            layout2, state2, saved2 = shell_layout(after2), shell_file(after2, "state"), shell_file(after2, "saved")
            checks.append((ST_AFTER_BACK, pre is not None and layout2 == pre and state2 is not None and
                           state2[0] == "none" and saved2 == pre,
                           "after launch 2: UI-Layout.txt %s, state %s, saved %s; the layout before the run %s" % (
                               shell_text(layout2), shell_text(state2), shell_text(saved2), shell_text(pre))))
            third = launches[2]
            rec3 = third.shell_trial or {}
            before3, after3 = shell_censuses(third)
            layout_before3, layout_after3 = shell_layout(before3), shell_layout(after3)
            checks.append((ST_L3_LAYOUT, pre is not None and layout_before3 == pre and layout_after3 == pre,
                           "UI-Layout.txt %s before launch 3, %s after; the layout before the run %s" % (
                               shell_text(layout_before3), shell_text(layout_after3), shell_text(pre))))
            same3, said3 = shell_unchanged(third)
            checks.append((ST_L3_MODE, rec3.get("action") == "mode" and rec3.get("result") == "read" and
                           rec3.get("mode") == "ready" and same3, "%s; %s" % (shell_got(rec3, "result", "mode"), said3)))
            panels1, panels3 = shell_panels(first, "start"), shell_panels(third, "start")
            checks.append((ST_L3_PANELS, bool(panels1) and panels1 == panels3,
                           "launch 1: %s; launch 3: %s" % (shell_panels_text(panels1), shell_panels_text(panels3))))
            listops = [t for t in third.trials if t.fields.get("kind") == "listops"]
            statuses = [t.end_fields.get("status", "unfinished") for t in listops]
            checks.append((ST_L3_SMOKE, bool(listops) and all(status == "ok" for status in statuses) and bool(third.smoke),
                           "listops %s; smoke %s" % (", ".join(statuses) or "none",
                                                     "%d fields" % len(third.smoke) if third.smoke else "none")))
            census3 = census_verdict_of(third, read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW))
            checks.append((ST_L3_CENSUS, census3["word"] == "untouched", census3["text"]))
    # A launch with no line fails the checks above; here, the words of the lines there are.
    unknown = ["launch %d %s" % (i + 1, shell_got(l.shell_trial, "mode_before", "mode", "result"))
               for i, l in enumerate(launches) if l.shell_trial and (
                   l.shell_trial.get("mode_before") not in SHELL_TRIAL_MODES or
                   l.shell_trial.get("mode") not in SHELL_TRIAL_MODES or
                   l.shell_trial.get("result") not in SHELL_TRIAL_RESULTS)]
    checks.append((ST_WORDS, not unknown, "; ".join(unknown) or "every line's words known"))
    prefs = [l.done.get("prefs", "-") for l in launches]
    checks.append((ST_PREFS, all(value in ("clean", "frames") for value in prefs),
                   ", ".join("launch %d %s" % (i + 1, value) for i, value in enumerate(prefs))))
    manifests = [l.done.get("manifest", "-") for l in launches]
    checks.append((ST_MANIFEST, all(value == "clean" for value in manifests),
                   ", ".join("launch %d %s" % (i + 1, value) for i, value in enumerate(manifests))))
    stops = [l.guard_stops for l in launches]
    checks.append((ST_PLAYED, not any(stops), ", ".join("launch %d %d" % (i + 1, n) for i, n in enumerate(stops))))
    return checks


def shell_trial_notes(launches):
    """What the run records and doesn't judge: the window after the outside write (N14), Mac.UI.layoutID by launch, the
    shell the copy has and the line's elements, and each launch's census."""
    notes = []
    first = launches[0]
    start, after_write = shell_panels(first, "start"), shell_panels(first, "after_write")
    if after_write:
        notes.append("Launch 1's window a second after the outside write: %s (N14, expected the same)." % (
            "the same panels" if after_write == start else "changed, %s against %s" % (shell_panels_text(after_write),
                                                                                       shell_panels_text(start))))
    ids = [(l.shell_trial or {}).get("layout_id_h", "-") for l in launches]
    notes.append("Mac.UI.layoutID's hash by launch: %s (%s)." % (", ".join(shell_hash_text(i) for i in ids),
                                                                 "the same throughout" if len(set(ids)) == 1 else "it changed"))
    trial = shell_trial_of(first)
    if trial is not None:
        notes.append("JL Shell resolves: %s; its version through componentversion: %s; the line's elements beside "
                     "simplaylist: %s." % ("yes" if trial.fields.get("shell") == "1" else "no",
                                           trial.fields.get("shell_version", "-"), trial.fields.get("elements", "-")))
    host_deltas, spl_allow = read_host_deltas(DEFAULT_HOST_DELTAS), read_spl_allow(DEFAULT_SPL_ALLOW)
    for i, launch in enumerate(launches):
        notes.append("Launch %d's census: %s." % (i + 1, census_verdict_of(launch, host_deltas, spl_allow)["text"]))
    return notes


def shell_verdict_launch(folder):
    """A launch read from its folder with its plan and its measure.done, for the shell trial's verdict."""
    launch = verdict_launch(folder)
    done_path = os.path.join(folder, "measure.done")
    if os.path.exists(done_path):
        with open(done_path, encoding="utf-8") as f:
            launch.done = dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)
    return launch


def shell_trial_verdict(folders):
    """A shell trial run's launches, in order: pass, or fail and which checks."""
    launches = [shell_verdict_launch(folder) for folder in folders]
    if not any(shell_trial_spec(l) for l in launches):
        return "fail: no shell_trial trial in these launches"
    failed = [what for what, passed, _ in shell_trial_checks(launches) if not passed]
    return "pass" if not failed else "fail: " + "; ".join(failed)


def shell_trial_launches(launches):
    """The label's shell trial launches by their launch number: one run per label."""
    return sorted((l for l in launches if l.row == "shell_trial"), key=lambda l: l.rep)


def shell_trial_lines(launches):
    """The shell trial run's checks and notes, or nothing for a label with none."""
    taken = shell_trial_launches(launches)
    if not taken:
        return []
    run = shell_trial_spec(taken[0]).get("run", "-")
    checks = shell_trial_checks(taken)
    failed = [what for what, passed, _ in checks if not passed]
    lines = ["## Shell trial", "",
             "The shell trial's switch and restore in the real host (P9-9, \"Shell trial\" in docs/OPEN_PATH_PROBE.md): one "
             "fresh run copy with JL Shell added, one shell_trial action per launch, the files judged by SHA-256 and size "
             "from the census. skip_restore is the negative control, which must fail. Run %s: %s." % (
                 run, "FAIL" if failed else "pass"), "",
             "| Check | Result | What it rests on |", "|---|---|---|"]
    for what, passed, evidence in checks:
        lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
    lines.append("")
    lines.extend("- " + note for note in shell_trial_notes(taken))
    lines.append("")
    return lines


def shell_trial_flags(launches):
    """A failing shell trial run's checks, but the negative control's, whose failure is what it shows."""
    taken = shell_trial_launches(launches)
    if not taken or shell_trial_spec(taken[0]).get("run") == "skip_restore":
        return []
    return ["the shell trial run: %s" % what for what, passed, _ in shell_trial_checks(taken) if not passed]


def census_named(plan):
    """What a launch's plan names (K11): the GUID hashes of every "guid" in it, and whether a "name" in it is a fixture's.
    The content check holds only the playlists it doesn't name: a trial edits, and puts back, what it names."""
    hashes, fixtures = set(), [False]

    def walk(value):
        if isinstance(value, dict):
            for key, item in value.items():
                if key == "guid" and isinstance(item, str) and CENSUS_GUID.fullmatch(item):
                    hashes.add(census_guid_hash(item))
                elif key == "name" and item in CENSUS_FIXTURE_NAMES:
                    fixtures[0] = True
                walk(item)
        elif isinstance(value, list):
            for item in value:
                walk(item)

    walk(plan if isinstance(plan, dict) else {})
    return hashes, fixtures[0]


# A scope census_host_deltas.txt may name beside the plan's trial kinds (W6f): a panels trial with the bound steps (W2),
# whose clicks and selections in the fixtures the host saves at quit, as no other panels run makes any.
CENSUS_SCOPES = {"panels_bound": lambda trial: trial.get("kind") == "panels" and trial.get("bound_steps") == 1}


def census_kinds(plan, before=None):
    """What a host deltas line's first word may name for a launch: its plan's trial kinds, each scope in CENSUS_SCOPES
    one of its trials falls in, and with the census before, "migrating" when it has no foo_simplaylist_mac.schema key (Z1):
    SimPlaylist 2.0's first launch on that profile, which runs the one-time migrations (the schema, GUID anchors, column
    ids and pre_ids) as any first launch on a fresh copy of base does, and no later launch on the copy."""
    trials = plan.get("trials") if isinstance(plan, dict) else None
    trials = [t for t in trials or [] if isinstance(t, dict)]
    kinds = {t.get("kind") for t in trials}
    kinds.update(scope for scope, falls_in in CENSUS_SCOPES.items() if any(falls_in(t) for t in trials))
    if before and before["spl"].get("spl:schema", {}).get("vh") == "none":
        kinds.add("migrating")
    return kinds


def read_census(path):
    """A census file: "head", "index", "orphans", "config" and "active" as fields, "playlists" by GUID hash and "order" of
    them, and from version 4 (Z1) "spl" and "jl", each line's fields by its code (spl:display_style, spl:anchors, jl:enabled,
    jl:other), from version 5 (P9-9) "layout" and "shell_trial" (folder, file:saved, file:state, file:edited), or None with no
    file."""
    if not os.path.exists(path):
        return None
    census = {"head": {}, "index": {}, "orphans": {}, "config": {}, "active": {}, "playlists": {}, "order": [], "spl": {},
              "jl": {}, "layout": {}, "shell_trial": {}}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            word, _, rest = line.strip().partition(" ")
            fields = key_values(rest)
            if word == "pl":
                gh = fields.get("gh", "-")
                census["playlists"][gh] = fields
                census["order"].append(gh)
            elif word in ("census", "index", "orphans", "config", "active"):
                census["head" if word == "census" else word] = fields
            elif word in ("spl", "jl") and (fields.get("key") or fields.get("family")):
                census[word]["%s:%s" % (word, fields.get("key") or fields.get("family"))] = fields
            elif word == "layout":
                census["layout"] = fields
            elif word == "shell_trial" and ("folder" in fields or "file" in fields):
                census["shell_trial"]["folder" if "folder" in fields else "file:" + fields["file"]] = fields
    return census


def census_spl_keys(census):
    """How many SimPlaylist keys a census saw (Z1): the fixed names it found and every family's count. "-" with no spl
    lines: no census, one from before version 4, or a config.sqlite it couldn't read."""
    if not census or not census["spl"]:
        return "-"
    total = 0
    for fields in census["spl"].values():
        if "key" in fields:
            total += 0 if fields.get("vh", "none") == "none" else 1
        else:
            total += to_int(fields.get("count")) or 0
    return str(total)


def read_host_deltas(path, spl=False):
    """The host deltas a control run showed: (trial kind or *, delta) pairs, and the lines that aren't one. A line that
    isn't one leaves every verdict that reads the file short of untouched, so a typo can't widen what's allowed. With spl,
    census_spl_allow.txt's (Z1): the same form, and only SimPlaylist's own keys, spl:<name> or spl:<family>."""
    entries, problems = [], []
    if not path or not os.path.exists(path):
        return entries, problems
    with open(path, encoding="utf-8", errors="replace") as f:
        for number, line in enumerate(f, 1):
            words = line.split("#", 1)[0].split()
            if not words:
                continue
            if len(words) < 2 or not re.fullmatch(r"\*|[a-z0-9_]+", words[0]):
                problems.append("line %d isn't <trial kind or *> <delta>" % number)
            elif spl and words[1].startswith("jl:"):
                problems.append("line %d: %s is a jl.browsing key, which nothing may write with Browsing off" % (number, words[1]))
            elif spl and not CENSUS_SPL_CODE.fullmatch(words[1]):
                problems.append("line %d: %s isn't one of SimPlaylist's own keys, spl:<name> or spl:<family>" % (number, words[1]))
            elif not spl and words[1] not in CENSUS_ALLOWABLE and not CENSUS_LOCK.fullmatch(words[1]):
                problems.append("line %d: %s isn't a delta a control may allow" % (number, words[1]))
            else:
                entries.append((words[0], words[1]))
    return entries, problems


def read_spl_allow(path):
    """census_spl_allow.txt's entries and the lines that aren't one (Z1): SimPlaylist's own writes a control run showed."""
    return read_host_deltas(path, spl=True)


def census_taken(launch):
    """Whether the launch has any census, out of process or in."""
    return (launch.census_cfg is not None or bool(launch.census_pl) or
            any(os.path.exists(os.path.join(launch.folder, name)) for name in (CENSUS_BEFORE, CENSUS_AFTER)))


def census_active(before):
    """The GUID hash of the playlist active at launch (W2d), from the census before's active line, and None with what's
    missing when it isn't known: then nothing is the active class, and the verdict can't be untouched."""
    line = before.get("active") or {}
    gh = line.get("gh", "-")
    if not line:
        return None, "the census before has no active line"
    if not re.fullmatch(r"[0-9a-f]{16}", gh):
        return None, "from=%s" % line.get("from", "-")
    if gh not in before["playlists"]:
        return None, "the census before has no playlist with its hash"
    return gh, ""


def census_out_of_process(before, after, named=(frozenset(), False)):
    """What differs between a launch's two censuses, as (code, note) with one per playlist for a playlist's; what couldn't be
    read; and how many props files were written again with the same content, which isn't a delta. named is census_named's:
    the playlists whose playlist file isn't held (K11). The markers and playlist file of the playlist active at launch are
    the active class (W2d), whether it's a fixture or a user playlist; with that playlist unknown there's no active class,
    and the launch is incomplete at best."""
    deltas, unread, rewritten = [], [], 0
    named_hashes, named_fixtures = named
    if before is None or after is None:
        unread.append("no census %s the launch" % ("before" if before is None else "after"))
        return deltas, unread, rewritten
    versions = []
    for census, when in ((before, "before"), (after, "after")):
        version = census["head"].get("version", "none")
        versions.append(version)
        if version not in CENSUS_VERSIONS:
            unread.append("the census %s is version %s, not %s" % (when, version, " or ".join(CENSUS_VERSIONS)))
    if not unread and versions[0] != versions[1]:
        unread.append("the census before is version %s and the census after version %s" % tuple(versions))
    if unread:
        return deltas, unread, rewritten
    active, why = census_active(before)
    if active is None:
        unread.append("the playlist active at launch isn't known (%s)" % why)
    was_lists, now_lists = before["playlists"], after["playlists"]
    deltas += [("added", "")] * len(set(now_lists) - set(was_lists))
    deltas += [("removed", "")] * len(set(was_lists) - set(now_lists))
    was_index, now_index = before["index"], after["index"]
    if any(was_index.get(key) != now_index.get(key) for key in ("bad_lines", "duplicates")) or (
            set(now_lists) == set(was_lists) and was_index.get("set") != now_index.get("set")):
        deltas.append(("index", "its lines that aren't a GUID and a name, or its GUIDs twice"))
    elif set(now_lists) == set(was_lists) and was_index.get("order") != now_index.get("order"):
        deltas.append(("order", ""))
    for gh in before["order"]:
        if gh not in now_lists:
            continue
        was, now = was_lists[gh], now_lists[gh]
        kind = "fixture" if was.get("fixture") == "1" else "user"
        if any(was.get(key, "-") in CENSUS_UNREAD or now.get(key, "-") in CENSUS_UNREAD for key in CENSUS_HASHES):
            unread.append("a %s playlist's props file: %s before, %s after" % (
                kind, "read" if was.get("dump", "-") not in CENSUS_UNREAD else was.get("dump", "-"),
                "read" if now.get("dump", "-") not in CENSUS_UNREAD else now.get("dump", "-")))
            continue
        if was["keys"] != now["keys"]:
            deltas.append(("keys:" + kind, ""))
        elif was["props"] != now["props"]:
            deltas.append(("values:" + kind, ""))
        if was["markers"] != now["markers"]:
            deltas.append(("markers:" + ("active" if gh == active else kind), ""))
        if was["rest"] != now["rest"]:
            deltas.append(("rest:" + kind, ""))
        if was["dump"] == now["dump"] and (was.get("size"), was.get("mtime")) != (now.get("size"), now.get("mtime")):
            rewritten += 1
        # K11: the playlist file, the tracks in it, for each playlist the plan doesn't name.
        if gh in named_hashes or (kind == "fixture" and named_fixtures):
            continue
        if was.get("content", "-") in CENSUS_CONTENT_UNREAD or now.get("content", "-") in CENSUS_CONTENT_UNREAD:
            unread.append("a %s playlist's playlist file: %s before, %s after" % (
                kind, "read" if was.get("content", "-") not in CENSUS_CONTENT_UNREAD else was.get("content", "-"),
                "read" if now.get("content", "-") not in CENSUS_CONTENT_UNREAD else now.get("content", "-")))
        elif was["content"] != now["content"]:
            deltas.append(("content:" + ("active" if gh == active else kind), ""))
    if any(before["orphans"].get(key) != after["orphans"].get(key) for key in ("count", "set")):
        deltas.append(("orphans", "%s before, %s after" % (before["orphans"].get("count", "-"), after["orphans"].get("count", "-"))))
    if versions[0] == "5":
        trial_deltas, trial_unread = census_shell_trial_delta(before, after)
        deltas += trial_deltas
        unread += trial_unread
    was_rows, now_rows = before["config"].get("jl_browsing", "-"), after["config"].get("jl_browsing", "-")
    if not was_rows.isdigit() or not now_rows.isdigit():
        unread.append("config.sqlite's jl.browsing rows: %s before, %s after" % (was_rows, now_rows))
        return deltas, unread, rewritten
    if was_rows != now_rows:
        deltas.append(("jl_browsing", "rows in config.sqlite, %s before, %s after" % (was_rows, now_rows)))
    keyed, keyed_unread = census_keys_delta(before, after)
    return deltas + keyed, unread + keyed_unread, rewritten


def census_shell_trial_delta(before, after):
    """P9-9 (census version 5): the copy's UI-Layout.txt and the shell trial's folder and files, after against before, as
    (code, note): layout, or shell_trial with what of it. A file or folder the census couldn't read (error), or a line one
    census hasn't got, is unread."""
    deltas, unread = [], []

    def how(old, new):
        return "added" if old == "none" else "removed" if new == "none" else "changed"

    was, now = before["layout"], after["layout"]
    if not was or not now:
        unread.append("the census %s has no layout line" % ("before" if not was else "after"))
    elif "error" in (was.get("vh"), now.get("vh")):
        unread.append("UI-Layout.txt: %s before, %s after" % ("unread" if was.get("vh") == "error" else "read",
                                                              "unread" if now.get("vh") == "error" else "read"))
    elif (was.get("vh"), was.get("bytes")) != (now.get("vh"), now.get("bytes")):
        deltas.append(("layout", "UI-Layout.txt %s" % how(was.get("vh"), now.get("vh"))))
    old_trial, new_trial = before["shell_trial"], after["shell_trial"]
    for key in ["folder"] + ["file:" + word for word in SHELL_TRIAL_CENSUS_FILES]:
        old, new = old_trial.get(key), new_trial.get(key)
        if old is None or new is None:
            unread.append("the census %s has no shell_trial %s line" % ("before" if old is None else "after", key))
            continue
        if key == "folder":
            if "error" in (old.get("folder"), new.get("folder")):
                unread.append("the shell trial's folder: %s before, %s after" % (old.get("folder"), new.get("folder")))
            elif old.get("folder") != new.get("folder"):
                deltas.append(("shell_trial", "the folder %s" % ("made" if new.get("folder") == "present" else "gone")))
            elif old.get("entries") != new.get("entries"):
                deltas.append(("shell_trial", "the folder's entries, %s before, %s after" % (old.get("entries", "-"),
                                                                                           new.get("entries", "-"))))
        elif "error" in (old.get("vh"), new.get("vh")):
            # A folder the census couldn't read is said once, on its own line's.
            if "error" not in (old_trial.get("folder", {}).get("folder"), new_trial.get("folder", {}).get("folder")):
                unread.append("the shell trial's %s: %s before, %s after" % (key[5:], "unread" if old.get("vh") == "error"
                                                                             else "read", "unread" if new.get("vh") == "error"
                                                                             else "read"))
        elif (old.get("vh"), old.get("bytes")) != (new.get("vh"), new.get("bytes")):
            deltas.append(("shell_trial", "%s %s" % (key[5:], how(old.get("vh"), new.get("vh")))))
    return deltas, unread


def census_keys_delta(before, after):
    """Z1: SimPlaylist's own keys and the jl.browsing keys, after against before, as (code, note): spl:<name> and jl:<suffix>
    added, removed or changed; spl:<family> and jl:other with how. What one census has a line for and the other hasn't is
    unread. Both from a config.sqlite that was read: the caller has checked the config line."""
    deltas, unread = [], []
    for word in ("spl", "jl"):
        was, now = before[word], after[word]
        if not was or not now:
            unread.append("the census %s has no %s lines" % ("before" if not was else "after", word))
            continue
        for code in list(was) + [code for code in now if code not in was]:
            if code not in was or code not in now:
                unread.append("the census %s has no line for %s" % ("before" if code not in was else "after", code))
                continue
            old, new = was[code], now[code]
            if "key" in old:
                if (old.get("table"), old.get("vh")) == (new.get("table"), new.get("vh")):
                    continue
                note = ("added" if old.get("vh") == "none" else "removed" if new.get("vh") == "none" else "changed")
            elif old.get("count") != new.get("count"):
                note = "count %s before, %s after" % (old.get("count", "-"), new.get("count", "-"))
            elif old.get("set") != new.get("set"):
                note = "other names, the same count"
            elif old.get("values") != new.get("values"):
                note = "the same names, other values"
            else:
                continue
            deltas.append((code, note))
    return deltas, unread


def census_in_process(launch, before, kinds=frozenset()):
    """What the probe read at the plan's end against the census before: the store's jl.browsing keys and every lock, as
    (code, note); what couldn't be read; and how many playlists were locked. kinds: the plan's trial kinds. An in-flight
    trial that quits in its query takes no in-process census, as one there would sit in the gap it times (A1), so a launch
    with one and no census says that, and is incomplete as a build from before W1 is."""
    deltas, unread = [], []
    if launch.census_cfg is None and not launch.census_pl:
        if launch.fault_exit is not None:
            unread.append("no in-process census: the launch exited at its shell trial fault, as a crash there would, "
                          "before the plan's end")
        elif "inflight" in kinds:
            unread.append("no in-process census: the in-flight trial quits in its query, and a census there would sit in the "
                          "gap it times, so the locks and the store's jl.browsing keys at the quit weren't read")
        else:
            unread.append("no in-process census: a probe build from before W1, so the locks and the store's jl.browsing keys "
                          "at the plan's end weren't read")
        return deltas, unread, 0
    unread += ["the probe's census said: " + error for error in launch.census_errors]
    live = (launch.census_cfg or {}).get("jl_browsing", "-")
    rows = before["config"].get("jl_browsing", "-") if before else "-"
    if not live.isdigit():
        unread.append("the store's jl.browsing keys at the plan's end: %s" % live)
    elif rows.isdigit() and live != rows:
        deltas.append(("jl_browsing_live", "keys in the store at the plan's end %s, rows before %s" % (live, rows)))
    known = before["playlists"] if before else {}
    locks = 0
    for line in launch.census_pl:
        if line.get("lock") != "1":
            continue
        locks += 1
        gh = line.get("gh", "-")
        if gh in known:
            where = "a fixture" if known[gh].get("fixture") == "1" else "a user playlist"
        else:
            where = "a playlist the census before hasn't got"
        deltas.append(("lock:%s:%s" % (line.get("lockname_hash", "-"), line.get("mask", "-")), where))
    return deltas, unread, locks


def census_mode(launch):
    """The jl.browsing.enabled the probe pinned for the run, as its "# pin_settings" says (D230, W12), or None: a probe build from
    before W12, which has no router."""
    return (launch.pin_note or {}).get("jl.browsing.enabled")


def census_router_marks(launch):
    """K11: in a launch the probe ran in mode 0, the play router's lock installs and property writes, which must be none
    (router_lock, router_prop), as (code, note). Nothing for a launch in mode 1, the router trial's, nor for one from before
    W12."""
    if census_mode(launch) != "0":
        return []
    counts = Counter(e.name for e in launch.events if e.name in ROUTER_WRITE_MARKS)
    if not counts:
        return []
    return [("router_marks", "%d router_lock, %d router_prop with Browsing off" % (counts["router_lock"], counts["router_prop"]))]


def census_roles(launch):
    """How many playlists carried the router's role and origin properties at the plan's end (W12's census fields), None
    for a launch whose census lines don't say."""
    if not any("role" in line for line in launch.census_pl):
        return None
    return (sum(1 for line in launch.census_pl if line.get("role") == "1"),
            sum(1 for line in launch.census_pl if line.get("origin") == "1"))


def plural(count, word, words=None):
    return "%d %s" % (count, word if count == 1 else words or word + "s")


def census_text(code, count, notes):
    """One delta in words, its code first, as census_host_deltas.txt would name it."""
    said = " (%s)" % "; ".join(notes) if notes else ""
    if code in ("added", "removed"):
        return "%s: %s" % (code, plural(count, "playlist"))
    if code.startswith(("keys:", "values:", "markers:", "rest:", "content:", "lock:")):
        return "%s on %s%s" % (code, plural(count, "playlist"), said)
    return code + said


def census_verdict_of(launch, host_deltas, spl_allow=([], [])):
    """A launch's census: its word (untouched, changed or incomplete), the verdict's text, the playlists before and after,
    the props files written again with the same content, the locks at the plan's end, and SimPlaylist's keys before, at
    the plan's end and after (Z1). host_deltas and spl_allow are read_host_deltas' and read_spl_allow's: what the host
    changes by itself, and SimPlaylist's own writes, each as a control run showed."""
    entries, problems = host_deltas
    spl_entries, spl_problems = spl_allow
    before = read_census(os.path.join(launch.folder, CENSUS_BEFORE))
    after = read_census(os.path.join(launch.folder, CENSUS_AFTER))
    kinds = census_kinds(launch.plan, before)
    out_deltas, unread, rewritten = census_out_of_process(before, after, census_named(launch.plan))
    in_deltas, in_unread, locks = census_in_process(launch, before, kinds)
    in_deltas += census_router_marks(launch)
    unread += in_unread + ["the host deltas file's " + problem for problem in problems]
    unread += ["the SimPlaylist allowances file's " + problem for problem in spl_problems]
    grouped, order = defaultdict(list), []
    for code, note in out_deltas + in_deltas:
        if code not in grouped:
            order.append(code)
        grouped[code].append(note)
    changed, allowed, ours, trial_files = [], [], [], []
    for code in order:
        notes = []
        for note in grouped[code]:
            if note and note not in notes:
                notes.append(note)
        text = census_text(code, len(grouped[code]), notes)
        # P9-9: in a shell_trial launch the copy's layout and the trial's folder are the trial's own files, which its own
        # verdict holds to exactly what each step writes; in any other launch a change there is changed.
        if code in SHELL_TRIAL_CENSUS_CODES and "shell_trial" in kinds:
            trial_files.append(text)
        elif any(code == delta and (kind == "*" or kind in kinds) for kind, delta in entries):
            allowed.append(text)
        elif any(code == delta and (kind == "*" or kind in kinds) for kind, delta in spl_entries):
            ours.append(text)
        else:
            changed.append(text)
    word = "changed" if changed else "incomplete" if unread else "untouched"
    parts = ["; ".join(changed)] if changed else []
    if unread:
        parts.append(("not read: " if changed else "") + "; ".join(unread))
    text = word + (": " + "; ".join(parts) if parts else "")
    if allowed:
        text += " (host deltas allowed: %s)" % "; ".join(allowed)
    if ours:
        text += " (SimPlaylist's own writes allowed: %s)" % "; ".join(ours)
    if trial_files:
        text += " (the shell trial's own files: %s)" % "; ".join(trial_files)
    recorded = launch.census_cfg is not None or bool(launch.census_pl)
    roles = census_roles(launch)
    locks_text = None
    if recorded:
        locks_text = str(locks)
        if roles and any(roles):
            locks_text += " (role tags %d, origins %d)" % roles
    spl_keys = "%s, %s, %s" % (census_spl_keys(before), (launch.census_cfg or {}).get("spl_keys", "-"),
                               census_spl_keys(after))
    return {"word": word, "text": text, "rewritten": rewritten, "locks": locks_text, "spl_keys": spl_keys,
            "before": before["index"].get("guids", "-") if before else "-",
            "after": after["index"].get("guids", "-") if after else "-"}


def census_verdict(folder, host_deltas_path=DEFAULT_HOST_DELTAS, spl_allow_path=DEFAULT_SPL_ALLOW):
    """One launch's census verdict, for the driver: untouched, changed or incomplete, and what."""
    launch = Launch(os.path.basename(folder), "", 0, "", 0, folder)
    plan_path = os.path.join(folder, "plan.json")
    if os.path.exists(plan_path):
        try:
            with open(plan_path, encoding="utf-8") as f:
                launch.plan = json.load(f)
        except ValueError:
            launch.plan = {}
    read_events(launch)
    return census_verdict_of(launch, read_host_deltas(host_deltas_path), read_spl_allow(spl_allow_path))["text"]


def census_lines(launches, host_deltas_path, spl_allow_path=DEFAULT_SPL_ALLOW):
    """The census of each launch, or nothing for a label with none, as every label from before W1."""
    taken = [l for l in launches if census_taken(l)]
    if not taken:
        return []
    host_deltas = read_host_deltas(host_deltas_path)
    spl_allow = read_spl_allow(spl_allow_path)
    verdicts = [(l, census_verdict_of(l, host_deltas, spl_allow)) for l in launches]
    lines = ["## Profile census", ""]
    lines.append("What the run copy held before each launch and after it, and what the probe read at the plan's end "
                 "(\"Census\" in docs/OPEN_PATH_PROBE.md). Host deltas allowed, from %s: %s. SimPlaylist's own writes "
                 "allowed, from %s: %s." % (
                     os.path.basename(host_deltas_path or "none"), plural(len(host_deltas[0]), "entry", "entries"),
                     os.path.basename(spl_allow_path or "none"), plural(len(spl_allow[0]), "entry", "entries")))
    lines.append("Profile untouched: %d of %s." % (sum(1 for _, v in verdicts if v["word"] == "untouched"),
                                                   fmt_launches(len(verdicts))))
    lines.append("")
    lines.append("| Launch | Playlists before | After | Props files written again, same content | Locks at the plan's end | "
                 "SimPlaylist keys: before, plan's end, after | Verdict |")
    lines.append("|---|---|---|---|---|---|---|")
    for launch, verdict in verdicts:
        lines.append("| %s | %s | %s | %d | %s | %s | %s |" % (
            launch.describe(), verdict["before"], verdict["after"], verdict["rewritten"],
            "-" if verdict["locks"] is None else verdict["locks"], verdict["spl_keys"], verdict["text"]))
    lines.append("")
    return lines


def census_flags(launches, host_deltas_path, spl_allow_path=DEFAULT_SPL_ALLOW):
    """A launch whose profile census isn't untouched, in a label that has one."""
    if not any(census_taken(l) for l in launches):
        return []
    host_deltas = read_host_deltas(host_deltas_path)
    spl_allow = read_spl_allow(spl_allow_path)
    return ["%s: profile census %s" % (l.describe(), v["text"])
            for l, v in ((l, census_verdict_of(l, host_deltas, spl_allow)) for l in launches) if v["word"] != "untouched"]


def build_report(label, all_launches, left_out, compared=None, host_deltas=DEFAULT_HOST_DELTAS, left_out_mounts=(),
                 spl_allow=DEFAULT_SPL_ALLOW):
    launches = [l for l in all_launches if not l.sampled]
    sampled = [l for l in all_launches if l.sampled]
    all_cut = launches and all(l.done.get("volume_bookmarks") == "0" for l in launches)
    lines = ["# Open-path timings: %s%s" % (label, ", volume cut" if all_cut else ""), ""]
    matrices = sorted({str(l.plan.get("matrix")) for l in all_launches if l.plan.get("matrix")})
    reuse = any(l.plan.get("reuse_run") for l in all_launches)
    lines.append("Matrix: %s%s. Launches used: %d. Attempts left out: %d." %
                 ("/".join(matrices) or "unknown", ", reused run copy" if reuse else "", len(launches), left_out))
    lines.extend(style_lines(launches))
    if sampled:
        lines.append("Sampled from loadView on, so perturbed and in no number here: %d launches. Its stacks are in %s, in "
                     "each one's folder." % (len(sampled), SAMPLE_FILE))
    lines.extend(build_lines(launches))
    marks = [l.mark_ns for l in launches if l.mark_ns is not None]
    if marks:
        lines.append("A mark costs %.1f ns (median)." % statistics.median(marks))
    loads = [v for v in (to_float((l.done.get("loadavg_before") or "").split(" ")[0]) for l in launches) if v is not None]
    if loads:
        lines.append("Load average before a launch: %.1f median, %.1f highest. %s" % (statistics.median(loads), max(loads),
                                                                                   refresh_text(launches)))
    elif launches:
        lines.append(refresh_text(launches))
    lines.extend(screen_lines(launches))
    stats = [v for v in (to_float(l.done.get("stat_ms")) for l in launches) if v is not None]
    if stats:
        lines.append("Mount stat before a launch: %.2f ms median, %.2f ms highest." % (statistics.median(stats), max(stats)))
    absent = sum(1 for l in launches if l.done.get("stat_ms") == "absent")
    if absent:
        lines.append("The music mount was absent before %d launches: their art rows mean nothing." % absent)
    no_answer = sum(1 for l in launches if l.done.get("stat_ms") == "timeout")
    if no_answer:
        lines.append("The music mount didn't answer a stat in time before %d launches: their art rows may have run with it "
                     "not answering." % no_answer)
    lines.extend(volume_cut_lines(launches))
    lines.extend(mount_lines(all_launches))
    lines.extend(art_slots_lines(launches))
    lines.extend(art_fetch_lines(launches))
    lines.extend(art_host_lines(launches))
    lines.extend(detection_read_lines(launches))
    lines.extend(window_lines(launches))
    lines.extend(recheck_lines(launches))
    lines.extend(quit_wait_lines(launches))
    lines.extend(prepared_lines(launches))
    occluded = [t.metrics["occluded"] for l in launches for t in l.trials if "occluded" in t.metrics]
    if occluded:
        lines.append("First paint with the window occluded: %d of %d trials." % (sum(occluded), len(occluded)))
    lines.append("")
    lines.append("Times in ms, median / min. Cold columns count from loadView (D10), switch columns from "
                 "switch_req. Every trial counts, whatever its flags say, but for a cold one whose first rebuild "
                 "was on another playlist, which counts in no number. A cold trial stops at the host's own switch "
                 "away, if there is one (D46): nothing after it counts. (2 of 3) beside a number: it comes from "
                 "only that many of the cell's samples.")
    lines.append("")

    groups = defaultdict(lambda: defaultdict(list))
    for launch in launches:
        for trial in launch.trials:
            column = column_of(launch, trial)
            if column:
                groups[(trial.fields.get("label", "-"), trial.fields.get("anchor", "-"))][column].append(trial)

    keys = sorted(groups, key=lambda k: (order_key(k[0], TARGET_ORDER), order_key(k[1], ANCHOR_ORDER)))
    mixed = screens_mixed(launches)
    for target, anchor in keys:
        cells = groups[(target, anchor)]
        all_trials = [t for trials in cells.values() for t in trials]
        lines.append(heading(target, anchor, all_trials))
        lines.append("")
        lines.extend(table_rows(cells, screens=mixed))
        lines.append("")
        note = cut_note(cells, all_cut)
        if note:
            lines.append(note)
            lines.append("")
        note = grid_anchor_note(cells)
        if note:
            lines.append(note)
            lines.append("")

    lines.extend(miss_lines(launches))
    lines.extend(cold_hit_lines(launches))
    lines.extend(flick_lines(launches))
    lines.extend(edits_lines(launches))
    lines.extend(return_lines(launches))
    lines.extend(gap_lines(launches))
    lines.extend(shadow_lines(launches))
    lines.extend(inflight_lines(launches))
    lines.extend(estimated_lines(launches))
    lines.extend(knob_lines(launches))
    lines.extend(listops_lines(launches, compared))
    lines.extend(panels_lines(launches))
    lines.extend(styles_pinned_lines(launches))
    lines.extend(bound_lines(launches))
    lines.extend(styles_lines(launches))
    lines.extend(builder_lines(launches))
    lines.extend(builder_switch_lines(launches))
    lines.extend(router_lines(launches))
    lines.extend(roles_lines(launches))
    lines.extend(role_panels_lines(launches))
    lines.extend(browser_lines(launches))
    lines.extend(welcome_lines(launches))
    lines.extend(browsing_hidden_lines(launches))
    lines.extend(prefs_lines(launches))
    lines.extend(status_lines_of(launches))
    lines.extend(decorated_lines(launches))
    lines.extend(fields_lines(launches))
    lines.extend(search_lines(launches))
    lines.extend(search_host_lines(launches))
    lines.extend(search_flow_lines(launches))
    lines.extend(search_stream_lines(launches))
    lines.extend(kinds_lines(launches))
    lines.extend(fileinfo_lines(launches))
    lines.extend(tag_edit_lines(launches))
    lines.extend(tag_links_lines(launches))
    lines.extend(notes_lines(launches))
    lines.extend(group_lines(launches))
    lines.extend(sort_lines(launches))
    lines.extend(shell_trial_lines(launches))
    lines.extend(census_lines(all_launches, host_deltas, spl_allow))

    flags = (shadow_flags(launches) + miss_flags(launches) + cold_hit_flags(launches) + estimated_flags(launches) +
             knob_flags(launches) + listops_flags(launches, compared) + panels_flags(launches) +
             styles_pinned_flags(launches) + bound_flags(launches) +
             styles_flags(launches) + router_flags(launches) + roles_flags(launches) + role_panels_flags(launches) +
             browser_flags(launches) + welcome_flags(launches) + browsing_hidden_flags(launches) + prefs_flags(launches) +
             status_flags(launches) + decorated_flags(launches) + fields_flags(launches) + search_flags(launches) +
             search_idle_flags(launches) + kinds_idle_flags(launches) + group_flags(launches) +
             sort_flags(launches) + shell_trial_flags(launches) +
             builder_flags(launches) + builder_switch_flags(launches) + style_flags(launches))
    cut_count = sum(1 for l in launches if l.done.get("volume_bookmarks") == "0")
    if 0 < cut_count < len(launches):
        flags.append("this label mixes %d launches with the volume cut and %d without, so its medians mean nothing"
                     % (cut_count, len(launches) - cut_count))
    flags.extend(screen_flags(launches))
    flags.extend(build_flags(launches))
    flags.extend(census_flags(all_launches, host_deltas, spl_allow))
    flags.extend(mount_flags(all_launches))
    flags.extend(left_out_mounts)
    for launch in all_launches:
        where = launch.describe()
        if launch.sampled:
            flags.append("%s: sampled from loadView on, so no timing of it is used" % where)
            flags.extend("%s: %s" % (where, problem) for problem in sample_problems(launch))
        for error in launch.errors:
            flags.append("%s: %s" % (where, error))
        if launch.dropped:
            flags.append("%s: %d events dropped" % (where, launch.dropped))
        if launch.ring_wrapped:
            flags.append("%s: the event ring wrapped, so an entry may be torn" % where)
        if launch.guard_stops:
            flags.append("%s: the playback guard stopped playback %d times" % (where, launch.guard_stops))
        panels = sum(1 for e in launch.events if e.name == "instantiate")
        # The panels trial is about more than one, and reads each on its own.
        if panels > 1 and panels_trial_of(launch) is None and kinds_trial_of(launch) is None:
            flags.append("%s: %d panels, and draw records assume one" % (where, panels))
        if launch.done.get("prefs") not in (None, "clean"):
            flags.append("%s: prefs %s" % (where, launch.done.get("prefs")))
        for trial in launch.trials:
            if column_of(launch, trial) is None and trial.fields.get("kind") not in ("flick", "return", "edits"):
                continue
            for flag in trial.flags:
                flags.append("%s, trial %d (%s %s): %s" % (where, trial.index, trial.fields.get("kind", "-"),
                                                           trial.fields.get("label", "-"), flag))
    lines.append("## Flags")
    lines.append("")
    if flags:
        lines.extend("- " + flag for flag in flags)
    else:
        lines.append("None.")
    lines.append("")
    return "\n".join(lines)


def make_report(out, label):
    report, count, _ = make_report_compared(out, label, None)
    return report, count


def make_report_compared(out, label, compare, host_deltas=DEFAULT_HOST_DELTAS, spl_allow=DEFAULT_SPL_ALLOW):
    """The report, how many launches it used, and with a label to compare with, what listops_comparison found."""
    launches, left_out = load_launches(out, label)
    for launch in launches:
        analyse_launch(launch)
    compared = listops_comparison(launches, out, compare) if compare else None
    return (build_report(label, launches, left_out, compared, host_deltas, left_out_mount_flags(out, label, launches),
                         spl_allow),
            len(launches), compared)


# --- The kinds trial (A2a) ---
#
# measure_open_path.sh --kinds ("Kinds trial" in docs/OPEN_PATH_PROBE.md): the display style by the kind of the playlist a
# panel shows (docs/design/2026-12-18-display-profiles-and-file-info.md, A.2-A.5, A.9). Two launches: the main variant's
# K1-K8 on scratch playlists (K5, A2b: the menu's writes on a linked panel), the search variant's K11, K9 and K10 with the playlist active at launch named the
# Browser. Each check reads the probe's "# kinds_step" lines, one per step, and for K11 each view's "# kinds_first_draw".

KINDS_ANCHOR_PT = 1.0
KINDS_STYLE_SWITCHES = ("k4_ab", "k4_bc", "k4_cb", "k4_ba")
KINDS_K5_STEPS = ("k5_grid", "k5_same_preview", "k5_same", "k5_restore")
KINDS_MAIN_STEPS = ("setup", "visit_b", "visit_c", "visit_a", "k1", "k2", "k3", "k4_mark") + KINDS_STYLE_SWITCHES + (
    "k4_ac", "k6_to_b", "k6_preview", "k6_revert") + KINDS_K5_STEPS + (
    "k7_to_c", "k7", "k7_undo", "k8_to_a", "k8_done_show", "k8_done_switch",
    "k8_done_again", "k8_done_end", "k8_done_restore", "k8_skip_show", "k8_skip_switch", "k8_skip_end", "cleanup")
KINDS_RADIO_STEPS = ("k12_radio", "k12_undo", "k12_redo", "k12_end")  # the embedded Browser isn't judged in them
KINDS_SEARCH_STEPS = ("k11", "k9_away", "k9_back", "k10_off", "k10_on") + KINDS_RADIO_STEPS + ("cleanup",)
# What no step may write to the store: the style keys, the three kind style keys and any suite key, which the trial holds in
# the overlay. A step's keys_written names each write as "# welcome_writes" does, a suite key by its full name, with a count.
KINDS_UNWRITTEN = ("display_style", "linked_display_style", "search_display_style", "radio_display_style", "row_size",
                   "tile_size")
# K5's menu choices (A2b): the writes each must make, exactly, and which the store check lets through, as the probe holds
# them in the overlay (it ends the trial when the overlay doesn't hold the value). The style keys and options K5 looks at.
KINDS_K5_WRITES = {"k5_grid": {"linked_display_style": 1, "grid_tile_size": 1}, "k5_same": {"linked_display_style": 1}}
KINDS_STYLE_KEYS = KINDS_UNWRITTEN + ("grid_tile_size", "rows_group_headers", "header_display_style")


def kinds_written(step):
    """A step's keys_written as (name, count) pairs, [] for "-" or none."""
    text = step.get("keys_written", "-")
    if text in ("", "-"):
        return []
    pairs = []
    for item in text.split(","):
        name, _, count = item.rpartition(":")
        pairs.append((name or item, to_int(count, 1) if name else 1))
    return pairs


def kinds_forbidden_write(name):
    return name in KINDS_UNWRITTEN or name.startswith("jl.") or name == "jl_other"


def kinds_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "kinds"), None)


def kinds_steps(launch):
    """Each "# kinds_step" by its name."""
    return {r.get("name"): r for r in launch.kinds_steps}


def kinds_step_text(step):
    return "%s: %s %s (%s, pin %s), the other panel %s" % (
        step.get("name", "-"), step.get("playlist", "-"), step.get("style", "-"), step.get("kind", "-"),
        step.get("pin", "-"), step.get("other_style", "-"))


def kinds_common_checks(launch, names):
    """The checks both variants have: the trial's end, every step's settle and styles, no post inside an open."""
    trial = kinds_trial_of(launch)
    steps = kinds_steps(launch)
    end = trial.end_fields if trial else {}
    present = all(name in steps for name in names)
    ended = trial is not None and end.get("status") == "ok" and end.get("left") == "0" and present
    missing = [name for name in names if name not in steps]
    checks = [("The trial ran every step and left no scratch playlist", ended,
               "status %s, %s steps, %s left%s" % (end.get("status", "none"), end.get("steps", "-"), end.get("left", "-"),
                                                   "; missing " + ", ".join(missing) if missing else ""))]
    wrong = []
    for name in names:
        step = steps.get(name)
        if step is None:
            continue
        if step.get("settle") != "ok":
            wrong.append("%s didn't settle" % name)
        if step.get("expect", "-") != "-" and step.get("style") != step.get("expect"):
            wrong.append("%s: %s, %s expected" % (name, step.get("style", "-"), step.get("expect")))
        if step.get("expect_other", "-") != "-" and step.get("other_style") != step.get("expect_other"):
            wrong.append("%s: the other panel %s, %s expected" % (name, step.get("other_style", "-"),
                                                                    step.get("expect_other")))
    checks.append(("Every step settled with each panel in the style it should show", present and not wrong,
                   "; ".join(wrong) if wrong else "every step as expected"))
    inside = ["%s: %s" % (name, steps[name].get("posts_in_open", "-")) for name in names
              if name in steps and to_int(steps[name].get("posts_in_open"), -1) != 0]
    checks.append(("No notification was posted from inside an open (I1)", present and not inside,
                   "; ".join(inside) if inside else "posts_in_open 0 at every step"))
    writes = ["%s %s" % (name, steps[name].get("keys_written", "-")) for name in names
              if name in steps and steps[name].get("keys_written", "-") != "-"]
    forbidden = ["%s %s" % (name, written) for name in names if name in steps
                 for written, _ in kinds_written(steps[name])
                 if kinds_forbidden_write(written) and written not in KINDS_K5_WRITES.get(name, {})]
    unnamed = [name for name in names if name in steps and "keys_written" not in steps[name]]
    checks.append(("No step wrote a style, kind style or suite key to the store", present and not forbidden and not unnamed,
                   ("; ".join(forbidden) if forbidden else "none") + "; the steps' writes: " +
                   ("; ".join(writes) if writes else "none") + ("; no keys_written at " + ", ".join(unnamed)
                                                               if unnamed else "")))
    return checks


def kinds_switch_check(step, applied, panels=1):
    """A switching step: every draw of the follow panel after it in the target's style; an open in each panel that
    switched (one panel follows the active playlist in main, two in search) with one derive in it; every other derive a
    detection job's landing, which a large list's open has later as on any open (no derive of the adopt's own); and the
    adopt."""
    if step is None:
        return False
    applies, inside, landed = (to_int(step.get(k), -1) for k in ("applies", "open_applies", "land_applies"))
    return (to_int(step.get("draws"), 0) > 0 and step.get("wrong_target") == "0" and step.get("wrong_old") == "0" and
            step.get("opens") == str(panels) and inside == panels and landed >= 0 and applies == inside + landed and
            step.get("adopts_applied") == ("1" if applied else "0"))


def kinds_switch_text(step):
    if step is None:
        return "no line"
    return "%s: %s draws, %s of the target in another style, %s of the outgoing in the target's; %s opens, %s derives in " \
           "them, %s in detection landings, %s in all; %s adopts applied; first draw %s ms" % (
               step.get("name", "-"), step.get("draws", "-"), step.get("wrong_target", "-"), step.get("wrong_old", "-"),
               step.get("opens", "-"), step.get("open_applies", "-"), step.get("land_applies", "-"),
               step.get("applies", "-"), step.get("adopts_applied", "-"), step.get("first_draw_ms", "-"))


def kinds_main_checks(launch):
    steps = kinds_steps(launch)
    checks = kinds_common_checks(launch, KINDS_MAIN_STEPS)
    k1 = steps.get("k1", {})
    checks.append(("K1: an unmarked playlist is Main, in List, with no kind key or owner key read", (
        k1.get("style") == "list" and k1.get("kind") == "main" and k1.get("pin") == "none" and
        k1.get("style_reads") == "0" and k1.get("owner_reads") == "0"),
        "%s; style_reads %s, owner_reads %s, key_reads %s" % (kinds_step_text(k1), k1.get("style_reads", "-"),
                                                             k1.get("owner_reads", "-"), k1.get("key_reads", "-"))))
    anchors = []
    held = True
    for name in ("k2", "k3"):
        step = steps.get(name, {})
        before, after = to_float(step.get("anchor_y_before")), to_float(step.get("anchor_y_after"))
        ok = to_int(step.get("anchor_index"), -1) >= 0 and None not in (before, after) and \
            abs(after - before) <= KINDS_ANCHOR_PT
        held = held and ok
        anchors.append("%s: track %s at %s pt in the window before, %s after" % (
            name, step.get("anchor_index", "-"), step.get("anchor_y_before", "-"), step.get("anchor_y_after", "-")))
    k2, k3 = steps.get("k2", {}), steps.get("k3", {})
    marked = (k2.get("style") == "rows" and k2.get("kind") == "linked" and k2.get("pin") == "kind" and
              k3.get("style") == "list" and k3.get("kind") == "main" and k2.get("adopts") == "0")
    checks.append(("K2, K3: a mark switches the shown playlist to Rows and its removal back to List, through the settings "
                   "path", marked, "%s; %s; adopts %s" % (kinds_step_text(k2), kinds_step_text(k3), k2.get("adopts", "-"))))
    checks.append(("K2, K3: each switch kept its anchor track where it was on screen (D177)", held,
                   "; ".join(anchors) + "; %.1f pt allowed" % KINDS_ANCHOR_PT))
    top_offset, k1_offset = to_float(k3.get("top_offset")), to_float(k3.get("k1_offset"))
    back = (to_int(k3.get("top_index"), -1) >= 0 and k3.get("top_index") == k3.get("k1_top") and
            None not in (top_offset, k1_offset) and abs(top_offset - k1_offset) <= KINDS_ANCHOR_PT)
    checks.append(("K3: the round trip came back to K1's top", back, "top %s at %s after K3, %s at %s after K1" % (
        k3.get("top_index", "-"), k3.get("top_offset", "-"), k3.get("k1_top", "-"), k3.get("k1_offset", "-"))))
    switches = [steps.get(name) for name in KINDS_STYLE_SWITCHES]
    same = steps.get("k4_ac")
    k4_ok = all(kinds_switch_check(step, True) for step in switches) and kinds_switch_check(same, False)
    checks.append(("K4: every switch between marked B and unmarked A and C drew only the target's style, with one derive in "
                   "its open",
                   k4_ok, "; ".join(kinds_switch_text(step) for step in switches + [same]) +
                   " (k4_ac is the same-style reference)"))
    p, r = steps.get("k6_preview", {}), steps.get("k6_revert", {})
    k6_ok = (p.get("style") == "list" and r.get("style") == "rows" and r.get("kind") == "linked" and
             r.get("config_writes") == "0" and r.get("keys_written") == "-" and r.get("welcome") == "0" and
             p.get("config_writes") == "0")
    checks.append(("K6: the menu's preview of List on linked B, closed with no choice, came back to Rows with nothing "
                   "written (C1)", k6_ok, "preview %s, revert %s; config writes %s and %s, keys %s" % (
                       p.get("style", "-"), r.get("style", "-"), p.get("config_writes", "-"), r.get("config_writes", "-"),
                       r.get("keys_written", "-"))))
    k5_wrong = []
    k5_want = {"k5_grid": ("grid", "kind"), "k5_same_preview": ("list", "kind"), "k5_same": ("list", "none"),
               "k5_restore": ("rows", "kind")}
    for name in KINDS_K5_STEPS:
        step = steps.get(name)
        if step is None:
            k5_wrong.append("%s: no line" % name)
            continue
        style, pin = k5_want[name]
        if (step.get("style"), step.get("kind"), step.get("pin"), step.get("other_style")) != (style, "linked", pin, "list"):
            k5_wrong.append(kinds_step_text(step))
        style_writes = {written: count for written, count in kinds_written(step)
                        if written in KINDS_STYLE_KEYS or written.startswith("jl.") or written == "jl_other"}
        if style_writes != KINDS_K5_WRITES.get(name, {}):
            k5_wrong.append("%s wrote %s" % (name, ", ".join("%s %d" % item for item in sorted(style_writes.items()))
                                             if style_writes else "no style key"))
    checks.append(("K5: the menu on linked B stored Medium Tiles in linked_display_style and grid_tile_size, not "
                   "display_style, and Same as Playlists -1 alone, B following Main", not k5_wrong,
                   "; ".join(k5_wrong) if k5_wrong else "; ".join("%s %s" % (name, steps[name].get("keys_written", "-"))
                                                                  for name in KINDS_K5_STEPS)))
    k7 = steps.get("k7", {})
    k7_ok = (k7.get("style") == "rows" and k7.get("kind") == "linked" and k7.get("adopts") == "0" and
             k7.get("adopts_applied") == "0" and k7.get("transitions") == "1" and k7.get("posts_in_open") == "0")
    checks.append(("K7: a track added and C marked in one turn: no adopt, one style change, no post inside the open (I1)",
                   k7_ok, "%s; adopts %s, style changes in its draws %s, posts %s, inside an open %s" % (
                       kinds_step_text(k7), k7.get("adopts", "-"), k7.get("transitions", "-"), k7.get("posts", "-"),
                       k7.get("posts_in_open", "-"))))
    want = {
        "k8_done_show": ("grid", "1", "grid", "1"), "k8_done_switch": ("rows", "0", "grid", "1"),
        "k8_done_again": ("rows", "0", "grid", "1"),
        "k8_done_end": ("rows", "0", "grid", "0"), "k8_done_restore": ("list", "0", "list", "0"),
        "k8_skip_show": ("grid", "1", "grid", "1"), "k8_skip_switch": ("rows", "0", "grid", "1"),
        "k8_skip_end": ("rows", "0", "list", "0"),
    }
    wrong = []
    for name, (style, welcome, other, other_welcome) in want.items():
        step = steps.get(name, {})
        got = (step.get("style"), step.get("welcome"), step.get("other_style"), step.get("other_welcome"))
        if got != (style, welcome, other, other_welcome):
            wrong.append("%s: %s (welcome %s), the bound panel %s (welcome %s)" % ((name,) + got))
    for name in ("k8_done_switch", "k8_skip_switch"):
        step = steps.get(name)
        if step is None or step.get("wrong_target") != "0" or step.get("wrong_old") != "0":
            wrong.append(kinds_switch_text(step))
    checks.append(("K8: with the welcome sheet's look up, B showed Rows from the switch on, and the Main panel kept the "
                   "look for Done and reverted it for Skip (I2)", not wrong,
                   "; ".join(wrong) if wrong else "every step as expected"))
    return checks


def kinds_search_checks(launch):
    steps = kinds_steps(launch)
    checks = kinds_common_checks(launch, KINDS_SEARCH_STEPS)
    first = {}
    for r in launch.kinds_first_draws:
        first.setdefault(r.get("panel"), r)
    # The two panels that follow the active playlist draw the Browser first; the embedded one shows no playlist (the
    # router resolves no Browser from the bare owner key, K15) and is judged by its role.
    want = {"follow": ("rows", "search", "browser"), "styled": ("list", None, "browser"),
            "browser": ("rows", "search", "none")}
    wrong = []
    for panel, (style, kind, playlist) in want.items():
        r = first.get(panel)
        if r is None or r.get("style") != style or (kind and r.get("kind") != kind) or r.get("playlist") != playlist:
            wrong.append("%s: %s" % (panel, "no first draw" if r is None else "%s (%s, pin %s, on %s)" % (
                r.get("style", "-"), r.get("kind", "-"), r.get("pin", "-"), r.get("playlist", "-"))))
    checks.append(("K11: launched with Browsing on and the Browser active, each panel's first draw was in its style",
                   not wrong, "; ".join(wrong) if wrong else "; ".join(
                       "%s %s (%s) on %s" % (p, first[p].get("style"), first[p].get("kind"), first[p].get("playlist"))
                       for p in want)))
    embedded = [name for name in KINDS_SEARCH_STEPS if name not in KINDS_RADIO_STEPS]
    away, back = steps.get("k9_away"), steps.get("k9_back")
    k9_ok = (away is not None and back is not None and away.get("kind") == "main" and away.get("playlist") == "D" and
             back.get("kind") == "search" and back.get("pin") == "kind" and back.get("playlist") == "browser" and
             kinds_switch_check(away, True, 2) and kinds_switch_check(back, True, 2) and
             all(steps.get(name, {}).get("browser_style") == "rows" for name in embedded))
    checks.append(("K9: the classic panel switched away from the Browser and back is in List, then Rows, the jl_style=list "
                   "one in List, the embedded Browser in Rows; one derive in each switching panel's open",
                   k9_ok, "%s; %s; %s; %s; the embedded Browser %s" % (
                       kinds_step_text(away or {}), kinds_step_text(back or {}), kinds_switch_text(away),
                       kinds_switch_text(back),
                       ", ".join(steps.get(name, {}).get("browser_style", "-") for name in embedded))))
    off, on = steps.get("k10_off", {}), steps.get("k10_on", {})
    k10_ok = (off.get("style") == "list" and off.get("kind") == "main" and on.get("style") == "rows" and
              on.get("kind") == "search" and off.get("adopts") == "0" and on.get("adopts") == "0")
    checks.append(("K10: Browsing off showed the Browser in Main's style, on again in the search view's (I7)", k10_ok,
                   "%s; %s" % (kinds_step_text(off), kinds_step_text(on))))
    radio = [steps.get(name, {}) for name in KINDS_RADIO_STEPS]
    k12_ok = [(step.get("style"), step.get("kind"), step.get("playlist")) for step in radio] == [
        ("grid", "radio", "browser"), ("rows", "search", "browser")] * 2
    checks.append(("K12: a radio in the active Browser was undone and redone with its kind and style in the panel that "
                   "follows it (S50, D303)", k12_ok, "; ".join(kinds_step_text(step) for step in radio)))
    idle = launch.kinds_idle or {}
    checks.append(("The quit's count saw Browsing on and owner reads", idle.get("browsing_seen") == "1" and
                   to_int(idle.get("owner_reads"), 0) > 0, "browsing_seen %s, owner_reads %s" % (
                       idle.get("browsing_seen", "-"), idle.get("owner_reads", "-"))))
    return checks


def kinds_checks(launch):
    trial = kinds_trial_of(launch)
    if trial is None:
        return [("A kinds trial ran", False, "no kinds trial in %s" % launch.name)]
    variant = trial.fields.get("variant")
    return kinds_search_checks(launch) if variant == "search" else kinds_main_checks(launch)


def kinds_verdict(main_folder, search_folder):
    """The two --kinds launches: pass, or fail and which checks."""
    failed = []
    for folder, variant in ((main_folder, "main"), (search_folder, "search")):
        launch = verdict_launch(folder)
        trial = kinds_trial_of(launch)
        if trial is None or trial.fields.get("variant") != variant:
            failed.append("%s: no kinds trial of the %s variant" % (launch.name, variant))
            continue
        failed.extend("%s: %s" % (variant, what) for what, passed, _ in kinds_checks(launch) if not passed)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def kinds_lines(launches):
    """The label report's "Kinds" section: each kinds launch's checks with what they rest on."""
    taken = [l for l in launches if kinds_trial_of(l) is not None]
    if not taken:
        return []
    lines = ["## Kinds", "",
             "The display style by the kind of the playlist shown (A2a, \"Kinds trial\" in docs/OPEN_PATH_PROBE.md). The "
             "verdict is probe_report.py --kinds-verdict over the two launches' folders.", ""]
    for launch in taken:
        lines += ["### %s" % launch.describe(), "", "| Check | Result | Evidence |", "|---|---|---|"]
        for what, passed, evidence in kinds_checks(launch):
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


def kinds_idle_flags(launches):
    """A.8's classic gate: a launch with no kinds trial whose quit says no mark was ever read, Browsing never on and no
    search view resolved must have read no kind style key and no owner key. A launch with no "# kinds_idle" (a probe from
    before A2a, or no quit) says nothing."""
    flags = []
    for launch in launches:
        idle = launch.kinds_idle
        if idle is None or kinds_trial_of(launch) is not None:
            continue
        classic = (idle.get("linked_most") == "0" and idle.get("browsing_seen") == "0" and
                   idle.get("search_resolved") == "0")
        if classic and (idle.get("style_reads") != "0" or idle.get("owner_reads") != "0"):
            flags.append("%s: a classic launch read kind keys: style_reads=%s owner_reads=%s (A.8 wants 0 and 0)" % (
                launch.describe(), idle.get("style_reads", "-"), idle.get("owner_reads", "-")))
    return flags


# --- The File Info trial (B1) ---
#
# measure_open_path.sh --fileinfo ("File Info trial (B1)" in docs/OPEN_PATH_PROBE.md): the jl_fileinfo element beside a
# panel that follows the active playlist, the 10k fixture's selection and focus set step by step (docs/design/
# 2026-12-18-display-profiles-and-file-info.md, B.2-B.5). Each check reads the probe's "# fileinfo_step" lines, one per step:
# the panel's state beside the probe's own reads of the playlist and the track (want_*), and the panel's counters' change.

FILEINFO_STEPS = ("setup", "none", "one", "three_focus_in", "three_focus_out", "same_track", "all", "refresh", "one_again")
# The steps whose track is the one shown before them, so the caption alone changes; and the display hook's refresh.
FILEINFO_NO_RENDER = ("same_track", "refresh")
# The 10,000: one render, not one per track.
FILEINFO_ONE_RENDER = ("all",)


def fileinfo_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "fileinfo"), None)


def fileinfo_steps(launch):
    """Each "# fileinfo_step" by its name."""
    return {r.get("name"): r for r in launch.fileinfo_steps}


def fileinfo_shown_text(step):
    return "%s: %s %s of %s, caption %s" % (step.get("name", "-"), step.get("source", "-"), step.get("shown_index", "-"),
                                            step.get("count", "-"), step.get("caption", "-"))


def fileinfo_checks(launch):
    trial = fileinfo_trial_of(launch)
    if trial is None:
        return [("A File Info trial ran", False, "no fileinfo trial in %s" % launch.name)]
    steps = fileinfo_steps(launch)
    begin, end = trial.fields, trial.end_fields
    missing = [name for name in FILEINFO_STEPS if name not in steps]
    present = not missing
    ran = (begin.get("element") == "1" and begin.get("watches") == "1" and begin.get("attached") == "1" and
           end.get("status") == "ok" and end.get("restored") == "1" and end.get("guard_stops") == "0" and present)
    checks = [("The trial found the File Info panel, ran every step and put the fixture back", ran,
               "element %s, watches %s, attached %s; status %s, %s steps, restored %s, guard_stops %s; the trial's "
               "writes %s (%s)%s" % (
                   begin.get("element", "-"), begin.get("watches", "-"), begin.get("attached", "-"),
                   end.get("status", "none"), end.get("steps", "-"), end.get("restored", "-"), end.get("guard_stops", "-"),
                   end.get("config_writes", "-"), end.get("keys_written", "-"),
                   "; missing " + ", ".join(missing) if missing else ""))]
    wrong = []
    for name in FILEINFO_STEPS:
        step = steps.get(name)
        if step is None:
            continue
        if step.get("settle") != "ok":
            wrong.append("%s didn't settle" % name)
        if step.get("showing") != "1":
            wrong.append("%s: the panel wasn't showing" % name)
        for field in ("source", "count", "caption"):
            if step.get(field) != step.get("want_" + field):
                wrong.append("%s: %s %s, %s expected" % (name, field, step.get(field, "-"), step.get("want_" + field, "-")))
        if step.get("want_source") == "selection" and step.get("shown_index") != step.get("want_index"):
            wrong.append("%s: shown_index %s, %s expected" % (name, step.get("shown_index", "-"), step.get("want_index", "-")))
        if step.get("same_track") != "1":
            wrong.append("%s: another track than the playlist's" % name)
    checks.append(("Every step showed the track B.2 picks: the focus when selected, else the first selected, else the "
                   "playing track, else none", present and not wrong,
                   "; ".join(wrong) if wrong else "; ".join(fileinfo_shown_text(steps[n]) for n in FILEINFO_STEPS
                                                              if n in steps)))
    data = []
    for name in FILEINFO_STEPS:
        step = steps.get(name)
        if step is None or step.get("want_source") == "none":
            continue
        if step.get("loaded") != step.get("want_loaded"):
            data.append("%s: loaded %s, the metadb %s" % (name, step.get("loaded", "-"), step.get("want_loaded", "-")))
            continue
        if step.get("loaded") == "1":
            if not (step.get("meta_fields") == step.get("want_meta") == step.get("meta")):
                data.append("%s: %s tags, %s rows, the metadb %s" % (name, step.get("meta_fields", "-"),
                                                                    step.get("meta", "-"), step.get("want_meta", "-")))
            if step.get("info_fields") != step.get("want_info") or \
                    to_int(step.get("info"), -1) < to_int(step.get("info_fields"), 0):
                data.append("%s: %s info fields, %s rows, the metadb %s" % (
                    name, step.get("info_fields", "-"), step.get("info", "-"), step.get("want_info", "-")))
        if step.get("path_ok") != step.get("want_path_ok"):
            data.append("%s: Show in Finder %s, %s expected" % (name, step.get("path_ok", "-"), step.get("want_path_ok", "-")))
        least = 3 if step.get("want_path_ok") == "1" else 1
        if to_int(step.get("loc"), 0) < least:
            data.append("%s: %s location rows, at least %d expected" % (name, step.get("loc", "-"), least))
    shown = [n for n in FILEINFO_STEPS if n in steps and steps[n].get("want_source") != "none"]
    checks.append(("Each track's tags, technical info and location match what the metadb holds for it", present and
                   bool(shown) and not data,
                   "; ".join(data) if data else "; ".join(
                       "%s: %s tags, %s info, %s location rows" % (n, steps[n].get("meta", "-"), steps[n].get("info", "-"),
                                                                   steps[n].get("loc", "-")) for n in shown) or
                   "no step showed a track"))
    moved = ["%s (%s selected, focus %s)" % (n, steps[n].get("selected", "-"), steps[n].get("focus", "-"))
             for n in FILEINFO_STEPS if n in steps and steps[n].get("sel_kept") != "1"]
    checks.append(("The panel left the selection and the focus as each step set them", present and not moved,
                   "; ".join(moved) if moved else "as set at every step"))
    renders = []
    for name in FILEINFO_STEPS:
        step = steps.get(name)
        if step is None:
            continue
        count = to_int(step.get("renders"), -1)
        if name in FILEINFO_NO_RENDER and count != 0:
            renders.append("%s: %s renders, 0 expected" % (name, step.get("renders", "-")))
        elif name in FILEINFO_ONE_RENDER and count != 1:
            renders.append("%s: %s renders, 1 expected" % (name, step.get("renders", "-")))
        elif not 0 <= count <= 1:
            renders.append("%s: %s renders, at most 1 expected" % (name, step.get("renders", "-")))
    refresh = steps.get("refresh", {})
    if refresh and refresh.get("events") != "0":
        renders.append("refresh: %s events, a display hook's change should bring none" % refresh.get("events", "-"))
    checks.append(("One render per change, none for the same track or a display hook's refresh, one for all 10,000 (B.5)",
                   present and not renders,
                   "; ".join(renders) if renders else "; ".join(
                       "%s %s/%s/%s" % (n, steps[n].get("events", "-"), steps[n].get("passes", "-"),
                                        steps[n].get("renders", "-")) for n in FILEINFO_STEPS if n in steps) +
                   " (events/passes/renders)"))
    return checks


def fileinfo_verdict(folder):
    """One --fileinfo launch: pass, or fail and which checks."""
    launch = verdict_launch(folder)
    failed = [what for what, passed, _ in fileinfo_checks(launch) if not passed]
    return "pass" if not failed else "fail: " + "; ".join(failed)


def fileinfo_lines(launches):
    """The label report's "File Info" section: each fileinfo launch's checks with what they rest on."""
    taken = [l for l in launches if fileinfo_trial_of(l) is not None]
    if not taken:
        return []
    lines = ["## File Info", "",
             "The jl_fileinfo panel follows the selection (B1, \"File Info trial (B1)\" in docs/OPEN_PATH_PROBE.md). The "
             "verdict is probe_report.py --fileinfo-verdict over the launch's folder.", ""]
    for launch in taken:
        lines += ["### %s" % launch.describe(), "", "| Check | Result | Evidence |", "|---|---|---|"]
        for what, passed, evidence in fileinfo_checks(launch):
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence))
        lines.append("")
    return lines


# --- The tag editing trial (S47) ---
#
# measure_open_path.sh --tag-edit ("Tag editing" in docs/OPEN_PATH_PROBE.md): each case is one in-place edit on a copy of its
# own of a generated file. Two witnesses: the probe's "# tag_edit" lines, for what the field showed, what the host answered
# and what the row shows after; and the files themselves, read here and not by foobar2000, against the fixture they were
# copied from. tags-before.json, from make_tag_fixture.py, has every copy's hash, size, time and mode from before the launch.

TE_RAN = "The trial ran every case, nothing ended it early, and it ended on a playlist of its own"
TE_PLAN = "The plan has each case this verdict knows, with a write wanted where one is due and nowhere else"
TE_OPENED = "The field opened where it may and nowhere else, starting from the stored values"
TE_ENDED = "Each edit ended as it should: the field closed, the metadb and the row have what the file has, no message but the one due"
TE_WRITER = "The writer refuses a file outside the folder, and says written, already there and changed for what they are"
TE_WRITTEN = "Each file written has the wanted values, and every other field, block and audio byte as before"
TE_UNTOUCHED = "Each file no write was due for is as it was: bytes, size, time and mode"
TE_STRAY = "Nothing else is in the trial's folders, and the fixture is unchanged"
TE_LAUNCH = "No volume could be reached, and the guarded files are clean"

# Every case, by name: those in both styles without the style, and those asked of the writer itself. Written here a second
# time on purpose: a case the generator lost, or one whose expectation turned round, must not pass.
TAG_EDIT_WRITES = {"title", "artist", "artist_mp3", "album_removed", "track", "bpm", "key", "bpm_mp3", "key_mp3", "bpm_new", "key_new",
                   "bpm_new_mp3", "key_new_mp3", "key_both_mp3", "genre", "date", "date_mp3", "moved", "leave", "custom", "custom_new"}
TAG_EDIT_KEEPS = {"unchanged", "escape", "track_total", "bare_title", "bare_artist", "readonly", "cue", "changed", "removed", "switch",
                  "provider", "custom_unknown", "already"}
TAG_EDIT_CLOSED = {"readonly", "cue", "provider", "custom_unknown"}  # those that open no field
TAG_EDIT_DIRECT = {"no_folder": None, "outside": None, "link": None, "write": "write", "same": "already", "stale": "changed"}
TAG_EDIT_FOLDERS = ("tags", "outside")

# ID3v2's text frames by the name the fixture and foobar2000 give the field, and other spellings of a field's name.
ID3_FIELDS = {"TIT2": "TITLE", "TPE1": "ARTIST", "TALB": "ALBUM", "TPE2": "ALBUM ARTIST", "TDRC": "DATE", "TCON": "GENRE",
              "TBPM": "BPM", "TKEY": "INITIAL KEY"}
TAG_FIELD_NAMES = {"ALBUMARTIST": "ALBUM ARTIST", "TRACKTOTAL": "TOTALTRACKS", "UNSYNCEDLYRICS": "LYRICS", "UNSYNCED LYRICS": "LYRICS"}


class TagFile:
    """What one file holds: its fields, name -> values in order; where each came from; its other parts, by hash; its audio."""

    def __init__(self):
        self.fields = {}
        self.sources = {}
        self.others = []
        self.audio = b""

    def add(self, name, values, source):
        name = TAG_FIELD_NAMES.get(name.upper(), name.upper())
        self.fields.setdefault(name, []).extend(values)
        self.sources.setdefault(name, []).append(source)

    def other(self, what, data):
        self.others.append("%s %s" % (what, hashlib.sha256(data).hexdigest()[:16]))


def read_flac_tags(data):
    """A FLAC file by its metadata blocks. ValueError for what isn't one."""
    if data[:4] != b"fLaC":
        raise ValueError("no fLaC at its start")
    held, at, last, comments = TagFile(), 4, False, 0
    while not last:
        if at + 4 > len(data):
            raise ValueError("it ends in its metadata")
        kind, last = data[at] & 0x7F, bool(data[at] & 0x80)
        size = int.from_bytes(data[at + 1:at + 4], "big")
        block = data[at + 4:at + 4 + size]
        if len(block) != size:
            raise ValueError("a metadata block runs past its end")
        at += 4 + size
        if kind == 4:
            comments += 1
            read_vorbis_comment(block, held)
        elif kind != 1:  # padding
            held.other("block %d" % kind, block)
    if comments != 1:
        raise ValueError("%d comment blocks" % comments)
    held.audio = data[at:]
    return held


def read_vorbis_comment(block, held):
    def number(at):
        if at + 4 > len(block):
            raise ValueError("a comment block cut short")
        return int.from_bytes(block[at:at + 4], "little")

    at = 4 + number(0)
    count = number(at)
    at += 4
    for _ in range(count):
        size = number(at)
        text = block[at + 4:at + 4 + size]
        if len(text) != size:
            raise ValueError("a comment runs past its block")
        at += 4 + size
        name, equals, value = text.decode("utf-8").partition("=")
        if not equals:
            raise ValueError("a comment with no name")
        held.add(name, [value], name)
    if at != len(block):
        raise ValueError("%d bytes after the comments" % (len(block) - at))


def id3_text(encoding, data):
    """The text's values: ID3v2.4 puts a zero between them, and one at the end is no value."""
    codec = {0: "latin-1", 1: "utf-16", 2: "utf-16-be", 3: "utf-8"}.get(encoding)
    if codec is None:
        raise ValueError("a text encoding %d" % encoding)
    if encoding != 1:
        text = data.decode(codec)
    else:  # each value can have a byte order mark of its own
        text = "\0".join(part.decode(codec) if part else "" for part in id3_split16(data))
    values = text.split("\0")
    while len(values) > 1 and not values[-1]:
        values.pop()
    return values


def id3_split16(data):
    parts, start = [], 0
    for i in range(0, len(data) - 1, 2):
        if data[i:i + 2] == b"\0\0":
            parts.append(data[start:i])
            start = i + 2
    return parts + [data[start:]]


def id3_described(encoding, data):
    """A frame's description, and what follows it."""
    if encoding in (1, 2):
        for i in range(0, len(data) - 1, 2):
            if data[i:i + 2] == b"\0\0":
                return id3_text(encoding, data[:i])[0], data[i + 2:]
    elif b"\0" in data:
        head, _, rest = data.partition(b"\0")
        return id3_text(encoding, head)[0], rest
    raise ValueError("a description with no end")


def read_mp3_tags(data):
    """An MP3 by its ID3v2.3 or 2.4 tag. Whatever is after the tag is the audio, a second tag at the end too."""
    if data[:3] != b"ID3" or data[3] not in (3, 4):
        raise ValueError("no ID3v2.3 or 2.4 tag at its start")

    def syncsafe(raw):
        return (raw[0] << 21) | (raw[1] << 14) | (raw[2] << 7) | raw[3]

    version, flags = data[3], data[5]
    end = 10 + syncsafe(data[6:10])
    if end > len(data):
        raise ValueError("its tag runs past its end")
    held = TagFile()
    held.audio = data[end + (10 if flags & 0x10 else 0):]
    body = data[10:end]
    if version == 3 and flags & 0x80:
        body = body.replace(b"\xff\x00", b"\xff")
    at = 0
    if flags & 0x40:
        at = syncsafe(body[:4]) if version == 4 else 4 + int.from_bytes(body[:4], "big")
    dates = {}
    while at + 10 <= len(body) and body[at] != 0:
        kind = body[at:at + 4].decode("latin-1")
        size = syncsafe(body[at + 4:at + 8]) if version == 4 else int.from_bytes(body[at + 4:at + 8], "big")
        form = body[at + 9]
        frame = body[at + 10:at + 10 + size]
        if len(frame) != size:
            raise ValueError("%s runs past the tag" % kind)
        at += 10 + size
        if form & (0x0C if version == 4 else 0xC0):
            raise ValueError("%s is compressed or encrypted" % kind)
        if version == 4:
            frame = frame[1 if form & 0x40 else 0:]
            frame = frame[4 if form & 0x01 else 0:]
            if form & 0x02:
                frame = frame.replace(b"\xff\x00", b"\xff")
        read_id3_frame(kind, frame, held, dates)
    if any(body[at:]):
        raise ValueError("bytes after the tag's last frame")
    if "TYER" in dates:
        day = dates.get("TDAT", "")
        held.add("DATE", [dates["TYER"] + ("-%s-%s" % (day[2:], day[:2]) if len(day) == 4 else "")], "+".join(sorted(dates)))
    return held


def read_id3_frame(kind, frame, held, dates):
    if not frame:
        raise ValueError("%s is empty" % kind)
    encoding, rest = frame[0], frame[1:]
    if kind == "TRCK":
        track, _, total = id3_text(encoding, rest)[0].partition("/")
        held.add("TRACKNUMBER", [track], kind)
        if total:
            held.add("TOTALTRACKS", [total], kind)
    elif kind in ("TYER", "TDAT"):
        dates[kind] = id3_text(encoding, rest)[0]
    elif kind == "TXXX":
        name, value = id3_described(encoding, rest)
        held.add(name, id3_text(encoding, value), "TXXX:" + name)
    elif kind in ("COMM", "USLT"):
        name, value = id3_described(encoding, rest[3:])
        field = "COMMENT" if kind == "COMM" else "LYRICS"
        held.add(field + (" " + name if name else ""), id3_text(encoding, value), kind)
    elif kind == "APIC":
        mime, _, rest = rest.partition(b"\0")
        held.other("picture %s type %d" % (mime.decode("latin-1"), rest[0] if rest else -1),
                   id3_described(encoding, rest[1:])[1])
    elif kind[0] == "T":
        held.add(ID3_FIELDS.get(kind, kind), id3_text(encoding, rest), kind)
    else:
        held.other(kind, frame)


def read_tags(name, data):
    return read_mp3_tags(data) if name.endswith(".mp3") else read_flac_tags(data)


def tag_values_text(values):
    if values is None:
        return "-"
    return ", ".join(v if len(v) <= 40 else "%d characters" % len(v) for v in values) or "none"


def tag_file_differences(name, before, after, fields, want):
    """What differs in a written file from before with those fields, one or a tag's two names, as wanted; and the names its field is stored under."""
    try:
        was, now = read_tags(name, before), read_tags(name, after)
    except (ValueError, IndexError) as e:  # UnicodeDecodeError is a ValueError
        return ["it can't be read: %s" % e], "-"
    wanted = dict(was.fields)
    for field in fields:
        wanted.pop(field, None)
        if want:
            wanted[field] = want
    wrong = []
    for held in sorted(set(wanted) | set(now.fields)):
        if wanted.get(held) != now.fields.get(held):
            wrong.append("%s is %s, not %s" % (held, tag_values_text(now.fields.get(held, [])), tag_values_text(wanted.get(held, []))))
    if sorted(was.others) != sorted(now.others):
        wrong.append("its other parts are %s, not %s" % (", ".join(sorted(now.others)) or "none", ", ".join(sorted(was.others)) or "none"))
    if was.audio != now.audio:
        wrong.append("its audio differs, %d bytes and not %d" % (len(now.audio), len(was.audio)))
    return wrong, "+".join(source for field in fields for source in now.sources.get(field, [])) or "-"


def tag_edit_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "tag_edit"), None)


def tag_edit_plan(launch):
    return next((t for t in launch.plan.get("trials", []) if isinstance(t, dict) and t.get("kind") == "tag_edit"), {})


def tag_edit_words(text):
    """A line's text, or its list of them, as the probe wrote it: quoted, percent-encoded, none for no value, - for unknown."""
    if text is None or text == "-":
        return None
    return [] if text == "none" else [unquote(part[1:-1]) for part in text.split(",")]


def tag_edit_word(text):
    words = tag_edit_words(text)
    return words[0] if words else None


def tag_edit_case_name(case):
    """The case without its style."""
    return case["case"].partition("_")[2]


def tag_edit_wants(case):
    """The tag's values in the file once the case is over."""
    disk = case.get("disk")
    return case["want"] if case["want"] is not None else [disk[1]] if disk else case["from"]


def tag_edit_plan_problems(cases):
    due = {"%s_%s" % (style, name) for style in ("list", "rows") for name in TAG_EDIT_WRITES | TAG_EDIT_KEEPS}
    due |= {"direct_" + name for name in TAG_EDIT_DIRECT}
    names = [c["case"] for c in cases]
    wrong = ["no %s" % name for name in sorted(due - set(names))] + ["%s is unknown" % name for name in sorted(set(names) - due)]
    wrong += ["%s twice" % name for name in sorted(set(names)) if names.count(name) > 1]
    files = Counter(c["file"] for c in cases)
    wrong += ["%d cases share %s" % (n, file) for file, n in sorted(files.items()) if n > 1]
    for case in cases:
        name = tag_edit_case_name(case)
        writes = TAG_EDIT_DIRECT.get(name) == "write" if case["style"] == "-" else name in TAG_EDIT_WRITES
        if writes != (case["want"] is not None):
            wrong.append("%s: %s" % (case["case"], "a write is due" if writes else "no write is due"))
        if case["opens"] != (case["style"] != "-" and name not in TAG_EDIT_CLOSED):
            wrong.append("%s: whether its field may open is wrong" % case["case"])
    return wrong


def tag_edit_open_problems(case, line):
    if case["style"] == "-":
        return []
    wrong = []
    # List draws nothing for a component's empty field, so there is nothing to click.
    if case["case"] == "list_provider" and line.get("why") == "no_text" and line.get("opened") == "0":
        return []
    if line.get("why") != "-":
        wrong.append("why=%s" % line.get("why"))
    if line.get("hit") != "1" or line.get("waited") != "1":
        wrong.append("the click didn't count: hit %s, waited %s" % (line.get("hit"), line.get("waited")))
    if line.get("opened") != ("1" if case["opens"] else "0"):
        wrong.append("opened=%s" % line.get("opened"))
    elif case["opens"]:
        start, shown, grey = (tag_edit_word(line.get(f)) for f in ("start", "shown", "placeholder"))
        if start != "; ".join(case["from"]):
            wrong.append("it starts from %s, not %s" % (start, "; ".join(case["from"]) or "nothing"))
        if case.get("shown") == "fallback":
            if not shown or grey != shown:
                wrong.append("the row shows %s, the empty field %s" % (shown, grey))
        elif case.get("shown") and shown != case["shown"]:
            wrong.append("the row shows %s, not %s" % (shown, case["shown"]))
    return wrong


def tag_edit_end_problems(case, line):
    """What a case in a style left: its field, the metadb, the row and what the user was told."""
    if case["style"] == "-":
        return []
    wrong = []
    name = tag_edit_case_name(case)
    if line.get("closed") != "1":
        wrong.append("the field stayed open")
    if line.get("settled") != "1":
        wrong.append("the metadb never had it")
    if line.get("kept") != ("1" if case["end"] == "refused" else "-"):
        wrong.append("kept=%s after Return" % line.get("kept"))
    wants = tag_edit_wants(case)
    # A cue sheet's titles are the sheet's own, and a provider's field no tag.
    if name not in ("cue", "provider") and tag_edit_words(line.get("after")) != wants:
        wrong.append("the metadb has %s, not %s" % (tag_values_text(tag_edit_words(line.get("after"))), tag_values_text(wants)))
    if wants != case["from"] and wants:
        shown = tag_edit_word(line.get("shown_after")) or ""
        if any(value not in shown for value in wants):
            wrong.append("the row shows %s" % (shown or "nothing"))
    elif wants != case["from"]:
        if line.get("shown_after") == line.get("shown"):
            wrong.append("the row still shows the removed value")
    elif name != "removed" and line.get("shown_after") != line.get("shown"):
        wrong.append("the row shows %s, not %s" % (tag_edit_word(line.get("shown_after")), tag_edit_word(line.get("shown"))))
    due = 1 if name == "changed" else 0
    if to_int(line.get("popup"), -1) != due:
        wrong.append("%s messages, %d due" % (line.get("popup"), due))
    if line.get("console") != "none":
        wrong.append("the console has %s" % tag_values_text(tag_edit_words(line.get("console"))))
    return wrong


def tag_edit_writer_problems(case, line):
    if case["style"] != "-":
        return []
    step = TAG_EDIT_DIRECT.get(tag_edit_case_name(case))
    wrong = ["why=%s" % line.get("why")] if line.get("why") != "-" else []
    if line.get("refused") != ("1" if step is None else "0"):
        wrong.append("refused=%s" % line.get("refused"))
    if line.get("step") != (step or "none"):
        wrong.append("step=%s" % line.get("step"))
    if step == "write" and line.get("code") != "0":
        wrong.append("code=%s" % line.get("code"))
    if to_int(line.get("popup"), -1) != (1 if step == "changed" else 0):
        wrong.append("%s messages" % line.get("popup"))
    if step != "write" and line.get("console") != "none":
        wrong.append("the console has %s" % tag_values_text(tag_edit_words(line.get("console"))))
    return wrong


def tag_edit_file_state(path):
    """A file as tags-before.json describes one, and its bytes."""
    with open(path, "rb") as f:
        data = f.read()
    stat = os.stat(path)
    return {"sha256": hashlib.sha256(data).hexdigest(), "size": stat.st_size, "mtime_ns": stat.st_mtime_ns,
            "mode": stat.st_mode & 0o7777}, data


def tag_edit_files(launch, trial, cases):
    """The files against the fixture: what is wrong with those written, with those not, and with the folders; the evidence for
    each case; and how many files were read of each kind."""
    written, untouched, stray, notes, counts = [], [], [], {}, [0, 0]
    folder = launch.folder
    try:
        with open(os.path.join(folder, "tags-before.json"), encoding="utf-8") as f:
            before = json.load(f)
        fixture = {}
        for name, digest in before["fixture"].items():
            state, data = tag_edit_file_state(os.path.join(trial["fixture"], name))
            fixture[name] = data
            if state["sha256"] != digest:
                stray.append("the fixture's %s has changed" % name)
        if sorted(os.listdir(trial["fixture"])) != sorted(before["fixture"]):
            stray.append("the fixture's folder holds something else")
        due = before["files"]
        links = {"tags/" + c["file"] for c in cases if c.get("direct") == "link"}
        found = set()
        for top in TAG_EDIT_FOLDERS:
            for at, _, names in os.walk(os.path.join(folder, top)):
                found |= {os.path.relpath(os.path.join(at, name), folder) for name in names}
    except (OSError, ValueError, KeyError, TypeError) as e:
        problem = "the files can't be compared: %s" % type(e).__name__
        return [problem], [problem], [problem], notes, counts
    stray += ["%s is new" % name for name in sorted(found - set(due) - links)]
    stray += ["%s is gone" % name for name in sorted((set(due) | links) - found)]
    by_file = {"tags/" + c["file"]: c for c in cases}
    for name in sorted(set(due) & found):
        state, data = tag_edit_file_state(os.path.join(folder, name))
        case = by_file.get(name)
        source = os.path.basename(name)
        original = fixture.get(source, b"")
        if hashlib.sha256(original).hexdigest() != due[name]["sha256"]:
            stray.append("%s wasn't the fixture's %s before" % (name, source))
            continue
        if case and case["want"] is not None:
            counts[0] += 1
            wrong, stored = tag_file_differences(source, original, data, [f for f in (case["field"], case.get("also")) if f],
                                                 case["want"])
            if state["mode"] != due[name]["mode"]:
                wrong.append("its mode is %o, not %o" % (state["mode"], due[name]["mode"]))
            written += ["%s: %s" % (case["case"], what) for what in wrong]
            notes[case["case"]] = "; ".join(wrong) or "as asked, in %s" % stored
        else:
            counts[1] += 1
            disk = case.get("disk") if case else None
            if disk:  # the probe's own change, and nothing on top of it
                same = data == original.replace(disk[0].encode("utf-8"), disk[1].encode("utf-8"), 1)
            else:
                same = state == due[name]
            if not same:
                untouched.append("%s: %s" % (case["case"] if case else name, ", ".join(
                    "%s differs" % key for key in ("sha256", "size", "mtime_ns", "mode") if state[key] != due[name][key]) or
                    "the probe's change isn't there"))
            if case:
                notes[case["case"]] = ("the probe's change alone" if disk else "untouched") if same else "DIFFERS"
    return written, untouched, stray, notes, counts


def tag_edit_checks(launch):
    trial = tag_edit_trial_of(launch)
    if trial is None:
        return [(TE_RAN, False, "no tag_edit trial in %s" % launch.name)], {}
    plan = tag_edit_plan(launch)
    cases = [c for c in plan.get("cases", []) if isinstance(c, dict)]
    lines = {line.get("case"): line for line in launch.tag_edits}
    end = trial.end_fields
    missing = [c["case"] for c in cases if c["case"] not in lines]
    fixture = launch.tag_fixture or {}
    ran = (bool(cases) and not missing and len(launch.tag_edits) == len(cases) and trial.fields.get("folder") == "ok" and
           fixture.get("status") == "ok" and end.get("status") == "ok" and end.get("guard_stops") == "0" and
           end.get("active") == "scratch")
    checks = [(TE_RAN, ran, "folder %s, files %s; status %s, %d of %d cases, active at the end %s, guard_stops %s%s" % (
        trial.fields.get("folder", "-"), fixture.get("status", "none"), end.get("status", "none"), len(launch.tag_edits),
        len(cases), end.get("active", "-"), end.get("guard_stops", "-"), "; missing " + ", ".join(missing) if missing else ""))]

    def judged(what, problems, good):
        checks.append((what, bool(cases) and not problems, "; ".join(problems) or good))

    judged(TE_PLAN, tag_edit_plan_problems(cases), "%d cases" % len(cases))
    for what, problems_of, good in ((TE_OPENED, tag_edit_open_problems, "as due in every case"),
                                    (TE_ENDED, tag_edit_end_problems, "as due in every case"),
                                    (TE_WRITER, tag_edit_writer_problems, "as due in all %d" % len(TAG_EDIT_DIRECT))):
        judged(what, ["%s: %s" % (c["case"], p) for c in cases if c["case"] in lines for p in problems_of(c, lines[c["case"]])] +
               ["%s: no line" % name for name in missing], good)
    written, untouched, stray, notes, counts = tag_edit_files(launch, plan, cases)
    judged(TE_WRITTEN, written, "%d files" % counts[0])
    judged(TE_UNTOUCHED, untouched, "%d files" % counts[1])
    judged(TE_STRAY, stray, "%d files in all" % sum(counts))
    done = launch.done
    checks.append((TE_LAUNCH, done.get("manifest") == "clean" and done.get("volume_bookmarks") == "0",
                   "manifest %s, volume bookmarks %s, census %s" % (done.get("manifest", "-"), done.get("volume_bookmarks", "-"),
                                                                    done.get("census", "-"))))
    return checks, notes


def tag_launch(folder):
    launch = verdict_launch(folder)
    try:
        with open(os.path.join(folder, "measure.done"), encoding="utf-8") as f:
            launch.done = dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)
    except OSError:
        launch.done = {}
    return launch


def tag_edit_verdict(folder):
    """One --tag-edit launch: pass, or fail and which checks."""
    launch = tag_launch(folder)
    failed = [what for what, passed, _ in tag_edit_checks(launch)[0] if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def tag_edit_lines(launches):
    """The label report's "Tag editing" section: each launch's checks with what they rest on, and every case."""
    taken = [l for l in launches if tag_edit_trial_of(l) is not None]
    if not taken:
        return []
    lines = ["## Tag editing", "",
             "One in-place edit a case, each on a generated file of its own (S47, \"Tag editing\" in docs/OPEN_PATH_PROBE.md). "
             "The verdict is probe_report.py --tag-edit-verdict over the launch's folder. Step and code are the writer's, "
             "known only where the trial asked it directly.", ""]

    def cell(text):
        return "-" if text is None else (text or "(empty)").replace("|", "\\|")

    for launch in taken:
        checks, notes = tag_edit_checks(launch)
        lines += ["### %s" % launch.describe(), "", "| Check | Result | Evidence |", "|---|---|---|"]
        for what, passed, evidence in checks:
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", cell(evidence)))
        lines += ["", "| Case | No. | File | Field | Opened from | Shown | Shown after | Metadb after | Step, code | Told | The file |",
                  "|---|---|---|---|---|---|---|---|---|---|---|"]
        for line in launch.tag_edits:
            told = [t for t in (tag_edit_word(line.get("popup_text")) if line.get("popup") != "0" else None,
                                tag_values_text(tag_edit_words(line.get("console"))) if line.get("console") != "none" else None) if t]
            lines.append("| %s |" % " | ".join(cell(text) for text in (
                line.get("case"), line.get("n"), os.path.basename(tag_edit_word(line.get("file")) or "-"), tag_edit_word(line.get("field")),
                tag_edit_word(line.get("start")) if line.get("opened") == "1" else None, tag_edit_word(line.get("shown")),
                tag_edit_word(line.get("shown_after")), tag_values_text(tag_edit_words(line.get("after"))),
                "%s, %s" % (line.get("step"), line.get("code")), " ".join("; ".join(told).split()) or None,
                notes.get(line.get("case")))))
        lines.append("")
    return lines


# --- Tag links (S48) ---
#
# measure_open_path.sh --tag-links ("Tag links" in docs/OPEN_PATH_PROBE.md): the links of a year, a genre and a BPM, typed
# genre: and bpm:, and Local's table of these values, on the whole cloned library and a few generated files. The probe judges
# each case and set against its own reading of the tracks; here is what has to be there, and the files, which it doesn't read.

TL_RAN = "The trial ran every case, nothing ended it early, and it ended on its own playlist"
TL_TYPED = "bpm:128 typed right after the launch, with no table and with one found the same tracks each time"
TL_REF = "The reference read every track, and the table's memory was measured"
TL_SETS = "Each link and typed text finds the reference's tracks, the same ones on both engines"
TL_FAST = "After a rebuild bpm: waits for no table, its first page in 30 ms"
TL_CASES = "Each case did what it should"
TL_FILES = "The two edited files have the wanted values and everything else as before; no other file changed"
TL_LAUNCH = TE_LAUNCH

TAG_LINKS_PAGE_MS = 30.0  # the plan's target for a key
TAG_LINKS_STATES = ["launch", "index", "table"]
TAG_LINKS_SETS = ["year", "genre", "bpm", "typed_bpm", "typed_range", "typed_word", "typed_clause"]
# Written here a second time on purpose, as tag editing's: the case, and the field it writes.
TAG_LINKS_CASES = {"hover": None, "hover_mp3": None, "year": None, "held": None, "genre_second": None, "bpm": None, "results": None,
                   "back": None, "menu": None, "no_values": None, "typed_bpm": None, "typed_range": None, "typed_genre": None,
                   "edited_genre": "GENRE", "edited_bpm": "BPM"}


def tag_links_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "tag_links"), None)


def tag_links_of(launch, tag):
    return [fields for held, fields in launch.tag_links if held == tag]


def tag_links_files(launch, cases):
    """What is wrong with the launch's files, and how many there are."""
    edits = {"tags/" + c["file"]: (TAG_LINKS_CASES.get(c.get("case")), c.get("want")) for c in cases if c.get("action") == "edit"}
    wrong = []
    try:
        with open(os.path.join(launch.folder, "tags-before.json"), encoding="utf-8") as f:
            before = json.load(f)["files"]
        found = {os.path.relpath(os.path.join(at, name), launch.folder)
                 for top in ("tags", "tags-original") for at, _, names in os.walk(os.path.join(launch.folder, top)) for name in names}
        wrong += ["%s is new" % name for name in sorted(found - set(before))]
        wrong += ["%s is gone" % name for name in sorted((set(before) | set(edits)) - found)]
        for name in sorted(set(before) & found):
            state, data = tag_edit_file_state(os.path.join(launch.folder, name))
            field, want = edits.get(name, (None, None))
            if not field:
                if state != before[name]:
                    wrong.append("%s changed" % name)
                continue
            base = os.path.basename(name)
            _, original = tag_edit_file_state(os.path.join(launch.folder, "tags-original", base))
            wrong += ["%s: %s" % (base, what) for what in tag_file_differences(base, original, data, [field], want)[0]]
            if state["mode"] != before[name]["mode"]:
                wrong.append("%s: its mode is %o" % (base, state["mode"]))
    except (OSError, ValueError, KeyError, TypeError) as e:
        return ["the files can't be compared: %s" % type(e).__name__], 0
    return wrong, len(before)


def tag_links_checks(launch):
    trial = tag_links_trial_of(launch)
    if trial is None:
        return [(TL_RAN, False, "no tag_links trial in %s" % launch.name)]
    plan = next((t for t in launch.plan.get("trials", []) if isinstance(t, dict) and t.get("kind") == "tag_links"), {})
    cases = [c for c in plan.get("cases", []) if isinstance(c, dict)]
    begin, end = trial.fields, trial.end_fields
    files = (tag_links_of(launch, "files") or [{}])[0]
    lines = tag_links_of(launch, "case")
    names = [line.get("case") for line in lines]
    ran = ([c.get("case") for c in cases] == list(TAG_LINKS_CASES) and names == list(TAG_LINKS_CASES) and
           all(begin.get(key) == value for key, value in (("folder", "ok"), ("element", "1"), ("mode", "1"), ("engine", "1"))) and
           files.get("status") == "ok" and end.get("status") == "ok" and end.get("active") == "scratch" and
           end.get("guard_stops") == "0")
    checks = [(TL_RAN, ran, "folder %s, files %s, status %s, %d of %d cases, active at the end %s, guard_stops %s" % (
        begin.get("folder", "-"), files.get("status", "none"), end.get("status", "none"), len(lines), len(TAG_LINKS_CASES),
        end.get("active", "-"), end.get("guard_stops", "-")))]

    typing = tag_links_of(launch, "typing")
    hits = [line.get("hits") for line in typing]
    checks.append((TL_TYPED, [line.get("state") for line in typing] == TAG_LINKS_STATES and
                   all(line.get("ok") == "1" for line in typing) and len(set(hits)) == 1 and to_int(hits[0], 0) > 0,
                   "hits " + (", ".join("%s %s" % (line.get("state"), line.get("hits")) for line in typing) or "none")))
    ref, memory = (tag_links_of(launch, "ref") or [{}])[0], (tag_links_of(launch, "memory") or [{}])[0]
    checks.append((TL_REF, ref.get("ok") == "1" and to_int(ref.get("n"), 0) > 0 and memory.get("ok") == "1",
                   "%s tracks, reference ok %s, memory ok %s" % (ref.get("n", "no"), ref.get("ok", "-"), memory.get("ok", "-"))))

    sets = tag_links_of(launch, "set")
    wrong = ["%s, %s: %s tracks of %s, same as own %s" % (line.get("what"), line.get("engine"), line.get("count"), line.get("want"),
                                                          line.get("same_as_own"))
             for line in sets if line.get("ok") != "1"]
    due = [(engine, what) for engine in ("own", "core") for what in TAG_LINKS_SETS]
    if [(line.get("engine"), line.get("what")) for line in sets] != due:
        wrong.append("%d sets, not the %d due" % (len(sets), len(due)))
    checks.append((TL_SETS, not wrong, "; ".join(wrong) or "%d sets" % len(sets)))

    rebuilt = (tag_links_of(launch, "rebuilt") or [{}])[0]
    page = to_float(rebuilt.get("page_ms"))
    checks.append((TL_FAST, rebuilt.get("ok") == "1" and page is not None and 0 <= page <= TAG_LINKS_PAGE_MS,
                   "page after %s ms, passes %s before the rebuild, %s after it, %s after the search, %s of %s tracks" % tuple(
                       rebuilt.get(key, "-") for key in ("page_ms", "passes_before", "passes_at", "passes_after", "hits", "want"))))
    failed = ["%s: %s" % (line.get("case"), " ".join("%s=%s" % pair for pair in line.items() if pair[0] not in ("index", "case", "ok")))
              for line in lines if line.get("ok") != "1"]
    checks.append((TL_CASES, bool(lines) and not failed, "; ".join(failed) or "%d cases" % len(lines)))
    wrong, count = tag_links_files(launch, cases)
    checks.append((TL_FILES, bool(cases) and not wrong, "; ".join(wrong) or "%d files, the originals among them" % count))
    done = launch.done
    checks.append((TL_LAUNCH, done.get("manifest") == "clean" and done.get("volume_bookmarks") == "0",
                   "manifest %s, volume bookmarks %s" % (done.get("manifest", "-"), done.get("volume_bookmarks", "-"))))
    return checks


def tag_links_verdict(folder):
    """One --tag-links launch: pass, or fail and which checks."""
    launch = tag_launch(folder)
    failed = [what for what, passed, _ in tag_links_checks(launch) if not passed] + guard_failures(launch)
    return "pass" if not failed else "fail: " + "; ".join(failed)


def tag_links_lines(launches):
    """The label report's "Tag links" section: each launch's checks, then its numbers, which nothing judges but the page."""
    taken = [l for l in launches if tag_links_trial_of(l) is not None]
    if not taken:
        return []
    lines = ["## Tag links", "",
             "The year, genre and BPM links, typed genre: and bpm:, and Local's table of these values (S48, \"Tag links\" in "
             "docs/OPEN_PATH_PROBE.md). The verdict is probe_report.py --tag-links-verdict over the launch's folder. Times are "
             "in ms; -1 is none.", ""]

    def table(launch, tag, columns):
        rows = tag_links_of(launch, tag)
        if not rows:
            return []
        out = ["", "| %s |" % " | ".join(columns), "|%s" % ("---|" * len(columns))]
        return out + ["| %s |" % " | ".join(row.get(c, "-").replace("|", "\\|") for c in columns) for row in rows]

    for launch in taken:
        lines += ["### %s" % launch.describe(), "", "| Check | Result | Evidence |", "|---|---|---|"]
        for what, passed, evidence in tag_links_checks(launch):
            lines.append("| %s | %s | %s |" % (what, "pass" if passed else "FAIL", evidence.replace("|", "\\|")))
        typing = {line.get("state"): line for line in tag_links_of(launch, "typing")}
        if "launch" in typing:
            first = typing["launch"]
            lines += ["", "bpm:128 typed at %s ms a key right after the launch: the first results %s ms after \"bpm:1\", those of the "
                      "whole text %s ms after its last key; %s of %s keys' searches ended with no results." % tuple(
                          first.get(key, "-") for key in ("gap_ms", "first_ms", "last_ms", "ended", "keys"))]
        lines += table(launch, "typing", ["state", "keys", "searches", "ended", "waits", "first_ms", "last_ms", "hits", "passes",
                                          "facets_ms", "own_ms", "snap_ms"])
        lines += table(launch, "ref", ["n", "library", "second_forms", "ms", "years", "bpms", "genres", "several"])
        lines += table(launch, "memory", ["n", "rows_bytes", "table_bytes", "map_bytes", "make_ms"])
        lines += table(launch, "set", ["engine", "what", "of", "ok", "count", "want", "ms", "tag_ms", "facets_ms"])
        lines += table(launch, "rebuilt", ["ok", "rebuild_ms", "page_ms", "done_ms", "facets_ms"])
        lines.append("")
    return lines


# --- Notes ---
#
# measure_open_path.sh --notes ("Notes" in docs/OPEN_PATH_PROBE.md). The probe judges each step; here is that every step ran,
# that nothing played, and that the second launch began with the notes property on what the first left it on.

NOTES_EDITS = ("below", "last", "sort", "add", "drag")
NOTES_PASSES = ("", "_undo", "_redo", "_back")


def notes_edit_names(prefix, edits=NOTES_EDITS):
    return [prefix + "_" + edit + after for edit in edits for after in NOTES_PASSES]


# Written here a second time on purpose: the steps of each launch, in order.
NOTES_STEPS = {
    "1": ["open", "add", "rows", "grid", "list"] + notes_edit_names("shown") + ["add_unshown"] + notes_edit_names("hidden") +
         notes_edit_names("repeat_hidden", ("below", "last", "add")) + ["open_repeat"] +
         notes_edit_names("repeat_shown", ("below", "last", "add")) +
         ["open_again", "click_note", "right_click_note", "double_click", "delete", "delete_undo", "recycle", "restore", "lock",
          "no_property", "cleanup", "quit"],
    "2": ["found", "found_shown", "found_cleanup"],
}


def notes_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "notes"), None)


def notes_failures(launch, part):
    """What failed in one launch of the pair, in words."""
    trial = notes_trial_of(launch)
    if trial is None:
        return ["no notes trial in launch %s" % part]
    checks = launch.notes
    failed = ["%s: %s" % (c.get("name"), " ".join("%s=%s" % pair for pair in c.items() if pair[0] in ("why", "at", "want")))
              for c in checks if c.get("ok") != "1"]
    if (trial.fields.get("part"), trial.end_fields.get("status")) != (part, "ok") or [c.get("name") for c in checks] != NOTES_STEPS[part]:
        failed.append("launch %s ran %d of its %d steps, status %s" % (part, len(checks), len(NOTES_STEPS[part]),
                                                                      trial.end_fields.get("status", "none")))
    return failed + guard_failures(launch)


def notes_verdict(first_folder, second_folder):
    first, second = verdict_launch(first_folder), verdict_launch(second_folder)
    failed = notes_failures(first, "1") + notes_failures(second, "2")
    if not failed and notes_trial_of(first).end_fields.get("props") != notes_trial_of(second).fields.get("props"):
        failed.append("the notes property isn't on as many playlists in launch 2 as launch 1 left it on")
    return "pass" if not failed else "fail: " + "; ".join(failed)


def notes_lines(launches):
    """The label report's "Notes" section: each launch's steps."""
    lines = []
    for launch in (l for l in launches if notes_trial_of(l) is not None):
        lines += [] if lines else ["## Notes", ""]
        lines += ["### %s" % launch.describe(), "", "| Step | Result | ms | Values |", "|---|---|---|---|"]
        for fields in launch.notes:
            values = " ".join("%s=%s" % pair for pair in fields.items() if pair[0] not in ("index", "name", "ok", "ms"))
            result = "pass" if fields.get("ok") == "1" else "FAIL"
            lines.append("| %s | %s | %s | %s |" % (fields.get("name"), result, fields.get("ms", "-"),
                                                    values.replace("|", "\\|")))
        lines.append("")
    return lines


# --- The configStore notify check (A0) ---
#
# probe_sandbox.sh launch <name> --trials notify_check ("configStore notify check (A0)" in docs/OPEN_PATH_PROBE.md): the
# probe's own key written through configStore on main, with a notify from addNotify on it, and each write's callbacks
# counted. The answers settle A.6's change signal (docs/design/2026-12-18-display-profiles-and-file-info.md) before A1
# freezes the contract: with no notify for a set, the header adds kKindsChangedNotification.

NOTIFY_CHECK_KEY = "jl.probe.notify_check"
# Each write in the probe's order (OpenPathProbe.mm, kNotifyCheckSteps): its field in the line, and what it wrote.
NOTIFY_CHECK_STEPS = (
    ("set", 'set "a", the first set'),
    ("change", 'set "b", a changed value'),
    ("empty", 'set "", the empty string'),
    ("after_empty", 'set "c" after the empty string'),
    ("delete", "delete"),
)
# The four the design asks about.
NOTIFY_CHECK_ANSWERS = (("set", "A first set"), ("change", "A changed value"), ("empty", "An empty-string set"),
                        ("delete", "A delete"))
# The writes a kinds writer makes (A.6: the whole text, or "" for no marks). It never deletes.
NOTIFY_CHECK_WRITER = ("set", "change", "empty", "after_empty")
NOTIFY_CHECK_THREADS = {"main": "the main thread", "other": "another thread, never main",
                        "mixed": "the main thread for some, another thread for others", "none": "none, no callback came"}


def notify_check_trial_of(launch):
    return next((t for t in launch.trials if t.fields.get("kind") == "notify_check"), None)


def notify_check_steps(record):
    """Each write as (field, what it wrote, its callbacks within two main-queue hops, those inside the call among them, the
    late ones in the 250 ms after the hops); None where the line has no number, a write that didn't run."""
    sync = (record.get("sync") or "").split(",")
    late = (record.get("late") or "").split(",")
    rows = []
    for i, (field, what) in enumerate(NOTIFY_CHECK_STEPS):
        rows.append((field, what, to_int(record.get(field)), to_int(sync[i]) if i < len(sync) else None,
                     to_int(late[i]) if i < len(late) else None))
    return rows


def notify_check_word(fired, late):
    """yes: a callback within two main-queue hops; late: only in the 250 ms after them; no: none; not run."""
    if fired is None:
        return "not run"
    if fired > 0:
        return "yes"
    return "late" if late else "no"


def notify_check_problems(launch):
    """Why the answers can't stand as they are: [] when the check finished clean."""
    record = launch.notify_check
    if record is None:
        return ["no \"# notify_check\" line: the trial didn't run, or the probe build is older than it"]
    trial = notify_check_trial_of(launch)
    problems = []
    if record.get("status") != "ok":
        problems.append("the check ended %s at %s" % (record.get("status", "-"), record.get("where", "-")))
    if trial is not None and trial.fields.get("on_main") != "1":
        problems.append("the writes weren't made on the main thread")
    if record.get("readback", "-") != "ok":
        problems.append("a write didn't read back as written: %s" % record.get("readback", "-"))
    if record.get("left") == "1":
        problems.append("the key was still there after its delete; the clean-up deleted it")
    if record.get("gone") != "1":
        problems.append("the key %s is still in the run copy's store" % NOTIFY_CHECK_KEY)
    if record.get("released") != "1":
        problems.append("the notify wasn't released")
    if launch.guard_stops:
        problems.append("the playback guard stopped playback in the sandbox (K2)")
    return problems


def notify_check_report(folder):
    """One notify_check launch's answers as markdown, and whether the check finished clean."""
    launch = verdict_launch(folder)
    record = launch.notify_check
    problems = notify_check_problems(launch)
    lines = ["## configStore notify in process (A0)", "",
             "Launch %s: `%s` written through configStore on the main thread, outside the probe's overlay, with a notify "
             "from addNotify on it (\"configStore notify check (A0)\" in docs/OPEN_PATH_PROBE.md)." % (
                 launch.name, NOTIFY_CHECK_KEY), ""]
    if record is None:
        lines += ["No answer: %s." % problems[0]]
        return "\n".join(lines) + "\n", False
    rows = notify_check_steps(record)
    words = {field: notify_check_word(fired, late) for field, _, fired, _, late in rows}
    lines += ["| Write | Notified | Callbacks within two hops | Inside the call | Late, in the 250 ms after |",
              "|---|---|---|---|---|"]
    for field, what, fired, sync, late in rows:
        lines.append("| %s | %s | %s | %s | %s |" % (what, words[field], *("-" if v is None else v for v in (fired, sync, late))))
    thread = record.get("thread", "-")
    lines += ["", "Answers:", ""]
    lines += ["- %s notifies: %s." % (name, words[field]) for field, name in NOTIFY_CHECK_ANSWERS]
    lines += ["- The callback's thread: %s." % NOTIFY_CHECK_THREADS.get(thread, thread), ""]
    lines.append("set \"\" read back as %s. Callbacks in all: %s (main %s, other %s); in the 2 s after the last write's window: "
                 "%s." % (record.get("empty_reads", "-"), record.get("callbacks", "-"), record.get("on_main", "-"),
                          record.get("off_main", "-"), record.get("tail", "-")))
    if (to_int(record.get("tail"), 0) or 0) > 0:
        lines.append("A callback came later than 250 ms after its write, so a \"no\" above may be a late one.")
    if record.get("pre") == "1":
        lines.append("The key was there from an earlier launch, and was deleted before the notify went on.")
    lines.append("")
    if problems:
        lines.append("A.6's change signal: no answer, as the check didn't finish clean:")
        lines += ["- %s." % problem for problem in problems]
    else:
        silent = [field for field in NOTIFY_CHECK_WRITER if words[field] == "no"]
        slow = [field for field in NOTIFY_CHECK_WRITER if words[field] == "late"]
        if silent:
            lines.append("A.6's change signal: kKindsChangedNotification is needed, as a set fired no notify (%s)."
                         % ", ".join(silent))
        elif slow:
            lines.append("A.6's change signal: the notify is enough, every set fired one, but %s only after two main-queue "
                         "hops." % ", ".join(slow))
        else:
            lines.append("A.6's change signal: the notify is enough, every set fired one within two main-queue hops; "
                         "kKindsChangedNotification isn't needed.")
    return "\n".join(lines) + "\n", not problems


def main():
    parser = argparse.ArgumentParser(description="The open-path timing table.")
    parser.add_argument("out", nargs="?", help="the folder holding the launches' folders")
    parser.add_argument("--label")
    parser.add_argument("--output", help="where to write it; default <out>/<label>.report.md")
    parser.add_argument("--inflight-verdict", metavar="FOLDER", help="prints what one in-flight launch shows: overlap, no_overlap or no_quit")
    parser.add_argument("--estimated-verdict", metavar="FOLDER", help="prints what one estimated launch's checks came to: pass, or fail and which")
    parser.add_argument("--knob-verdict", metavar="FOLDER", help="prints what one knob launch's checks came to: pass, or fail and which")
    parser.add_argument("--listops-summary", metavar="FOLDER", help="prints one list-operations launch's steps and checks in a line")
    parser.add_argument("--panels-summary", metavar="FOLDER", help="prints one panels launch's panels, steps and captures in a line")
    parser.add_argument("--styles-verdict", metavar="FOLDER", help="prints what one styles launch's checks came to: pass, or fail and which")
    parser.add_argument("--menu-preview-verdict", metavar="FOLDER", help="prints what one panels launch's menu preview came to: pass, or fail and which")
    parser.add_argument("--bound-verdict", metavar="FOLDER", help="prints what one bound-pair panels launch's bound steps came to (W2): pass, or fail and which")
    parser.add_argument("--mixed-verdict", metavar="FOLDER", help="prints what one bound-mixed panels launch's bound steps came to (W2): pass, or fail and which")
    parser.add_argument("--bound-edits-verdict", metavar="FOLDER", help="prints what one --edits --bound launch came to (W2): pass, or fail and which")
    parser.add_argument("--census-verdict", metavar="FOLDER", help="prints one launch's profile census: untouched, changed or "
                        "incomplete, and what")
    parser.add_argument("--router-verdict", metavar="FOLDER", help="prints what one --router launch came to (W12; from W15 either "
                        "of its two, the second with role-trio.txt's panels): pass, or fail and which")
    parser.add_argument("--roles-verdict", metavar="FOLDER", nargs="+", help="prints what a --roles set of launches came to "
                        "(W13, W14), part 1's folder, part 2's, then launch 3's: pass, or fail and which")
    parser.add_argument("--role-panels-verdict", metavar="FOLDER", help="prints what one role layout's panels launch came to "
                        "(W14): pass, or fail and which")
    parser.add_argument("--styles-pinned-verdict", metavar="FOLDER", help="prints what one styles-pinned panels launch came "
                        "to (W8): pass, or fail and which")
    parser.add_argument("--browser-verdict", metavar="FOLDER", help="prints what one --browser launch came to (W18): pass, or "
                        "fail and which")
    parser.add_argument("--welcome-verdict", metavar="FOLDER", nargs=3, help="prints what a --welcome run's three launches came "
                        "to (Z6), launch 0's folder, launch 1's and launch 2's: pass, or fail and which checks")
    parser.add_argument("--browsing-hidden-verdict", metavar="FOLDER", help="prints what one --browsing-hidden launch came to "
                        "(P9-1): pass, or fail and which checks")
    parser.add_argument("--prefs-verdict", metavar="FOLDER", help="prints what one --prefs launch came to (P9-4, with Try JL "
                        "Shell's card from P9-10 and the columns from P10-2): pass, or fail and which checks")
    parser.add_argument("--status-verdict", metavar="FOLDER", help="prints what one --status launch came to (p9s-design S6): "
                        "pass, or fail and which checks; a negative control (the plan's status_fault), \"control ok, failed "
                        "as expected: \" and its checks when it failed exactly those, else \"fail: control wrong: \" and the "
                        "difference; exits 2 on a fail")
    parser.add_argument("--decorated-verdict", metavar="FOLDER", help="prints what one --decorated launch came to "
                        "(p9s-design S7, C9): pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--fields-verdict", metavar="FOLDER", help="prints what one --fields launch came to (P9S-F): pass, "
                        "or fail and which checks, correctness only; exits 2 on a fail")
    parser.add_argument("--search-report", metavar="FOLDER", nargs="+", help="prints the search census and keystroke "
                        "cost (U1-0) over a --search run's launches, the OS-cold and the app-cold, as markdown with its exit "
                        "verdicts; exits 2 if a launch didn't settle or its search trial didn't end ok")
    parser.add_argument("--search-host-verdict", metavar="FOLDER", help="prints what one --search-host launch came to "
                        "(U1-4): pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--search-host-report", metavar="FOLDER", help="prints one --search-host launch's checks and "
                        "numbers (U1-4) as markdown; exits 2 if a check failed")
    parser.add_argument("--search-flow-verdict", metavar="FOLDER", help="prints what one --search-flow launch came to "
                        "(U2-1): pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--search-flow-report", metavar="FOLDER", help="prints one --search-flow launch's checks and "
                        "numbers (U2-1) as markdown; exits 2 if a check failed")
    parser.add_argument("--search-flow-recur", metavar="FOLDER", nargs=2, help="prints whether a pick the sections rule "
                        "forgave (over 16 ms by the clock, under it in CPU and waits) was forgiven in both of two runs' "
                        "launches of the same row (U3-2 P1): pass, or fail and which picks; exits 2 on a fail")
    parser.add_argument("--search-stream-verdict", metavar="FOLDER", help="prints what one --search-stream launch came to "
                        "(U3-2): pass, with a pass over the CPU rule noted, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--search-stream-report", metavar="FOLDER", help="prints one --search-stream launch's checks and "
                        "numbers (U3-2) as markdown; exits 2 if a check failed")
    parser.add_argument("--notify-check", metavar="FOLDER", help="prints what one notify_check launch found (A0): whether "
                        "an in-process configStore write fires addNotify, by write, and on which thread; exits 2 if the "
                        "check didn't finish clean")
    parser.add_argument("--kinds-verdict", metavar="FOLDER", nargs=2, help="prints what a --kinds pair came to (A2a), the "
                        "main launch's folder and the search launch's: pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--fileinfo-verdict", metavar="FOLDER", help="prints what one --fileinfo launch came to (B1): "
                        "pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--tag-edit-verdict", metavar="FOLDER", help="prints what one --tag-edit launch came to (S47), its "
                        "files read too: pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--tag-links-verdict", metavar="FOLDER", help="prints what one --tag-links launch came to (S48), its "
                        "files read too: pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--notes-verdict", metavar="FOLDER", nargs=2, help="prints what a --notes pair came to, launch 1's "
                        "folder and launch 2's: pass, or fail and which checks; exits 2 on a fail")
    parser.add_argument("--search-offmain", metavar="FOLDER", help="with --search-report: the off-main launch's folder, "
                        "what it came to (add_tracks off main: ok, or the step it crashed in) an answer either way")
    parser.add_argument("--group-pattern-verdict", metavar="FOLDER", nargs=2, help="prints what a --group-pattern pair came to "
                        "(P9-5), launch 1's folder and launch 2's: pass, or fail and which checks")
    parser.add_argument("--sort-verdict", metavar="FOLDER", help="prints what one --sort launch came to (P9-7): pass, or "
                        "fail and which checks")
    parser.add_argument("--sort-bound-verdict", metavar="FOLDER", help="prints what one --sort --bound launch came to "
                        "(P9-7): pass, or fail and which checks")
    parser.add_argument("--sort-quit-verdict", metavar="FOLDER", nargs=2, help="prints what a --sort --quit pair came to "
                        "(P9-7, N3), launch 1's folder and launch 2's: pass, or fail and which checks")
    parser.add_argument("--sort-ab", metavar="FOLDER", nargs="+", help="prints P9-8's A/B of --sort --own-window off and on "
                        "launches (N15): a table by step and arm, then \"result: gain\" or \"result: no gain: <why>\"")
    parser.add_argument("--shell-trial-verdict", metavar="FOLDER", nargs="+", help="prints what a --shell-trial run came to "
                        "(P9-9), its launches' folders in order, two or three: pass, or fail and which checks")
    parser.add_argument("--shell-trial-r2", metavar="FOLDER", nargs="+", help="prints what the same launches say of R2, the "
                        "stop condition: \"held: \", \"rewritten: \", \"not measured: \" or \"not taken: \" and what it "
                        "rests on")
    parser.add_argument("--host-deltas", metavar="FILE", default=DEFAULT_HOST_DELTAS,
                        help="the host deltas a control run showed (default: census_host_deltas.txt beside this script)")
    parser.add_argument("--spl-allow", metavar="FILE", default=DEFAULT_SPL_ALLOW,
                        help="SimPlaylist's own writes a control run showed (default: census_spl_allow.txt beside this "
                        "script)")
    parser.add_argument("--compare", metavar="LABEL", help="holds the label's list-operations record against this label's, field for field: "
                        "what differs goes in the report and to the output, and the exit is 2 if anything does")
    args = parser.parse_args()

    if args.host_deltas != DEFAULT_HOST_DELTAS and not os.path.isfile(args.host_deltas):
        sys.exit("no such file: " + args.host_deltas)
    if args.spl_allow != DEFAULT_SPL_ALLOW and not os.path.isfile(args.spl_allow):
        sys.exit("no such file: " + args.spl_allow)
    if args.census_verdict:
        if not os.path.isdir(args.census_verdict):
            sys.exit("no such folder: " + args.census_verdict)
        print(census_verdict(args.census_verdict, args.host_deltas, args.spl_allow))
        return
    if args.browsing_hidden_verdict:
        if not os.path.isdir(args.browsing_hidden_verdict):
            sys.exit("no such folder: " + args.browsing_hidden_verdict)
        print(browsing_hidden_verdict(args.browsing_hidden_verdict))
        return
    if args.prefs_verdict:
        if not os.path.isdir(args.prefs_verdict):
            sys.exit("no such folder: " + args.prefs_verdict)
        print(prefs_verdict(args.prefs_verdict))
        return
    if args.status_verdict:
        if not os.path.isdir(args.status_verdict):
            sys.exit("no such folder: " + args.status_verdict)
        verdict = status_verdict(args.status_verdict)
        print(verdict)
        if not status_passed(verdict):
            sys.exit(2)
        return
    if args.decorated_verdict:
        if not os.path.isdir(args.decorated_verdict):
            sys.exit("no such folder: " + args.decorated_verdict)
        verdict = decorated_verdict(args.decorated_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.fields_verdict:
        if not os.path.isdir(args.fields_verdict):
            sys.exit("no such folder: " + args.fields_verdict)
        verdict = fields_verdict(args.fields_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.search_host_verdict or args.search_host_report:
        folder = args.search_host_verdict or args.search_host_report
        if not os.path.isdir(folder):
            sys.exit("no such folder: " + folder)
        verdict = search_host_verdict(folder)
        if args.search_host_report:
            sys.stdout.write(search_host_report(folder))
        else:
            print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.search_flow_verdict or args.search_flow_report:
        folder = args.search_flow_verdict or args.search_flow_report
        if not os.path.isdir(folder):
            sys.exit("no such folder: " + folder)
        verdict = search_flow_verdict(folder)
        if args.search_flow_report:
            sys.stdout.write(search_flow_report(folder))
        else:
            print(verdict)
        if verdict.startswith("fail"):
            sys.exit(2)
        return
    if args.search_stream_verdict or args.search_stream_report:
        folder = args.search_stream_verdict or args.search_stream_report
        if not os.path.isdir(folder):
            sys.exit("no such folder: " + folder)
        verdict = search_stream_verdict(folder)
        if args.search_stream_report:
            sys.stdout.write(search_stream_report(folder))
        else:
            print(verdict)
        if verdict.startswith("fail"):
            sys.exit(2)
        return
    if args.search_flow_recur:
        for folder in args.search_flow_recur:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        verdict = search_flow_recur(*args.search_flow_recur)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.notify_check:
        if not os.path.isdir(args.notify_check):
            sys.exit("no such folder: " + args.notify_check)
        text, ok = notify_check_report(args.notify_check)
        sys.stdout.write(text)
        if not ok:
            sys.exit(2)
        return
    if args.kinds_verdict:
        for folder in args.kinds_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        verdict = kinds_verdict(*args.kinds_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.fileinfo_verdict:
        if not os.path.isdir(args.fileinfo_verdict):
            sys.exit("no such folder: " + args.fileinfo_verdict)
        verdict = fileinfo_verdict(args.fileinfo_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.tag_edit_verdict:
        if not os.path.isdir(args.tag_edit_verdict):
            sys.exit("no such folder: " + args.tag_edit_verdict)
        verdict = tag_edit_verdict(args.tag_edit_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.tag_links_verdict:
        if not os.path.isdir(args.tag_links_verdict):
            sys.exit("no such folder: " + args.tag_links_verdict)
        verdict = tag_links_verdict(args.tag_links_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.notes_verdict:
        for folder in args.notes_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        verdict = notes_verdict(*args.notes_verdict)
        print(verdict)
        if verdict != "pass":
            sys.exit(2)
        return
    if args.search_offmain and not args.search_report:
        sys.exit("--search-offmain goes with --search-report")
    if args.search_report:
        for folder in args.search_report:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        if args.search_offmain and not os.path.isdir(args.search_offmain):
            sys.exit("no such folder: " + args.search_offmain)
        text, ok = search_report(args.search_report, args.search_offmain)
        sys.stdout.write(text)
        if not ok:
            sys.exit(2)
        return
    if args.group_pattern_verdict:
        for folder in args.group_pattern_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print(group_verdict(*args.group_pattern_verdict))
        return
    if args.sort_verdict:
        if not os.path.isdir(args.sort_verdict):
            sys.exit("no such folder: " + args.sort_verdict)
        print(sort_verdict(args.sort_verdict))
        return
    if args.sort_bound_verdict:
        if not os.path.isdir(args.sort_bound_verdict):
            sys.exit("no such folder: " + args.sort_bound_verdict)
        print(sort_bound_verdict(args.sort_bound_verdict))
        return
    if args.sort_quit_verdict:
        for folder in args.sort_quit_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print(sort_quit_verdict(*args.sort_quit_verdict))
        return
    if args.shell_trial_verdict:
        if len(args.shell_trial_verdict) not in (2, 3):
            parser.error("--shell-trial-verdict takes the run's two or three launches' folders, in order")
        for folder in args.shell_trial_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print(shell_trial_verdict(args.shell_trial_verdict))
        return
    if args.shell_trial_r2:
        if len(args.shell_trial_r2) not in (2, 3):
            parser.error("--shell-trial-r2 takes the run's two or three launches' folders, in order")
        for folder in args.shell_trial_r2:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print("%s: %s" % shell_trial_r2([shell_verdict_launch(folder) for folder in args.shell_trial_r2]))
        return
    if args.sort_ab:
        for folder in args.sort_ab:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print("\n".join(sort_ab(args.sort_ab)))
        return
    if args.inflight_verdict:
        if not os.path.isdir(args.inflight_verdict):
            sys.exit("no such folder: " + args.inflight_verdict)
        print(inflight_verdict(args.inflight_verdict))
        return
    if args.estimated_verdict:
        if not os.path.isdir(args.estimated_verdict):
            sys.exit("no such folder: " + args.estimated_verdict)
        print(estimated_verdict(args.estimated_verdict))
        return
    if args.knob_verdict:
        if not os.path.isdir(args.knob_verdict):
            sys.exit("no such folder: " + args.knob_verdict)
        print(knob_verdict(args.knob_verdict))
        return
    if args.listops_summary:
        if not os.path.isdir(args.listops_summary):
            sys.exit("no such folder: " + args.listops_summary)
        print(listops_summary(args.listops_summary))
        return
    if args.panels_summary:
        if not os.path.isdir(args.panels_summary):
            sys.exit("no such folder: " + args.panels_summary)
        print(panels_summary(args.panels_summary))
        return
    if args.styles_verdict:
        if not os.path.isdir(args.styles_verdict):
            sys.exit("no such folder: " + args.styles_verdict)
        print(styles_verdict(args.styles_verdict))
        return
    if args.menu_preview_verdict:
        if not os.path.isdir(args.menu_preview_verdict):
            sys.exit("no such folder: " + args.menu_preview_verdict)
        print(menu_preview_verdict(args.menu_preview_verdict))
        return
    for folder, kind in ((args.bound_verdict, "bound"), (args.mixed_verdict, "mixed")):
        if folder:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
            print(bound_verdict(folder, kind))
            return
    if args.bound_edits_verdict:
        if not os.path.isdir(args.bound_edits_verdict):
            sys.exit("no such folder: " + args.bound_edits_verdict)
        print(bound_edits_verdict(args.bound_edits_verdict))
        return
    if args.router_verdict:
        if not os.path.isdir(args.router_verdict):
            sys.exit("no such folder: " + args.router_verdict)
        print(router_verdict(args.router_verdict))
        return
    if args.roles_verdict:
        if len(args.roles_verdict) not in (2, 3):
            parser.error("--roles-verdict takes part 1's folder, part 2's and launch 3's")
        for folder in args.roles_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print(roles_verdict(*args.roles_verdict))
        return
    if args.role_panels_verdict:
        if not os.path.isdir(args.role_panels_verdict):
            sys.exit("no such folder: " + args.role_panels_verdict)
        print(role_panels_verdict(args.role_panels_verdict))
        return
    if args.styles_pinned_verdict:
        if not os.path.isdir(args.styles_pinned_verdict):
            sys.exit("no such folder: " + args.styles_pinned_verdict)
        print(styles_pinned_verdict(args.styles_pinned_verdict))
        return
    if args.browser_verdict:
        if not os.path.isdir(args.browser_verdict):
            sys.exit("no such folder: " + args.browser_verdict)
        print(browser_verdict(args.browser_verdict))
        return
    if args.welcome_verdict:
        for folder in args.welcome_verdict:
            if not os.path.isdir(folder):
                sys.exit("no such folder: " + folder)
        print(welcome_verdict(*args.welcome_verdict))
        return
    if not args.out or not args.label:
        parser.error("an out folder and --label are required")
    if not os.path.isdir(args.out):
        sys.exit("no such folder: " + args.out)
    report, count, compared = make_report_compared(args.out, args.label, args.compare, args.host_deltas, args.spl_allow)
    if count == 0:
        sys.exit("no finished launches for the label '%s'" % args.label)
    if compared is not None and compared["differences"] is None:
        sys.exit(compared["why"])
    target = args.output or os.path.join(args.out, args.label + ".report.md")
    with open(target, "w", encoding="utf-8") as f:
        f.write(report)
    print("%d launches, written to %s" % (count, target))
    if compared is not None:
        if not compared["differences"]:
            print("List operations: the same as %s, field for field." % compared["base"])
            return
        print("List operations: %d fields differ from %s:" % (len(compared["differences"]), compared["base"]))
        for line in compared["differences"]:
            print("  " + line)
        sys.exit(2)


if __name__ == "__main__":
    main()
