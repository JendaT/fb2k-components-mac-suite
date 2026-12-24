#!/bin/bash
#
# capture_refshots.sh - Capture the reference shots in one sandbox launch, through
# probe_sandbox.sh, and keep them under <probe root>/refshots/<label>/, outside the repo.
#
# Usage:
#   ./Scripts/capture_refshots.sh --label <name> [--set classic|styles|roles|columns] [--stability] [--prime] [--component <commit>]
#       [--only <shot,shot>] [--params <k=v,k=v>] [--dry-run] [--no-daily-ok]
#   ./Scripts/capture_refshots.sh bisect --ref <label> --good <commit> --bad <commit>
#       [--only <shot,shot>] [--dry-run] [--no-daily-ok]
#   ./Scripts/capture_refshots.sh --identity [--set classic|styles|roles|columns] [--only <shot,shot>] [--params <k=v,k=v>]
#   ./Scripts/capture_refshots.sh --list [--set classic|styles|roles|columns]
#
#   --label        Names the set. Letters, digits, '_' and '-'. A set is never overwritten.
#   --set          Which shots: classic, the default, the 29 that say List is unchanged; or styles, the display
#                  styles' own (D183): Rows' 9 (Y7), then Grid's 10 (Y10, Y11's open group last). A styles set has its
#                  own names and identity, and says "set styles" in its provenance.txt; compare it with another styles
#                  set, or a set with fewer shots (before Y10, or Y11) with compare_shots.sh --only and its shots' names.
#                  Or roles (W17): the band's states and the echo, 14 shots of one panel bound to guid_cached by
#                  jl_bind=guid:{...}, its band set by the probe, with its own names, identity and "set roles". It
#                  takes no --params: its panel's are its own.
#                  Or columns (K3): one shot of Rows with the five columns of Scripts/fixtures/rows_columns_five.json, for
#                  the eye. No reference has it. It isn't ok unless its rows drew all five.
#   --stability    The stability gate: capture twice, as <label> and <label>.check, and compare. It
#                  writes <label>/STABLE if every shot matches, otherwise <label>/unstable.txt, which
#                  compare_shots.sh then skips (D22).
#   --prime        Then a second pass as <label>.primed, on a fresh run copy that keeps only the art
#                  store. Every capture is store-empty, as a reset takes the store away. This one shows
#                  covers from the store, and is compared with the first, tolerance 0 and nothing masked:
#                  a hit has to show what a miss shows. Not on the same run copy: the first pass moved its
#                  saved positions, and the second would open somewhere else.
#   --component    A build archived by build_probe.sh --archive, instead of the one in build/probe.
#   --only         Just these shots. Each shot says its whole state, so any subset runs alone.
#   --params       Layout parameters for the shot panel, as a layout line or the shell would hand them
#                  over: jl_host=shell,jl_slot=main. Keys are jl_ and lowercase letters, values letters,
#                  digits and _:{}.- only, each key once; anything else is refused. They go into the shots
#                  trial as panel_params, into the set's provenance.txt, and into its identity. A shell
#                  set keeps the classic shots' names, so compare_shots.sh --subset compares it with them.
#   --dry-run      Print the shots and the commands. Starts nothing, writes nothing.
#   --no-daily-ok  Passed to launch: no daily instance needs to be running.
#   --list         Print the shots' names, of the classic set or --set's.
#   --identity     Print the hash that names these shots, with these params, in bisect's sets. Without
#                  --params it is the hash of the shots alone, as it was before --params existed. A
#                  styles set's is the hash of {"set": "styles", "shots": ...}, with its panel_params if any; a
#                  roles set's {"set": "roles", "panel_params": ..., "shots": ...}, with its own panel_params.
#
#   bisect         D20: after a batch's tip differs from --ref, find the commit. It takes the commits
#                  after --good up to --bad, keeps those with an archived build, and captures from
#                  them, halving, against the same base. --bad isn't captured: comparing it is what
#                  brought you here. A set it has made of the same shots is reused if you run it again.
#                  The params are --ref's, from its provenance.txt: bisect takes no --params. Its set
#                  too: a styles reference bisects with the styles shots, and bisect takes no --set.
#                  And only the shots --ref has, by its manifest.tsv: without --only, a reference from
#                  before shots were added to its set (a styles set from before Y10 or Y11) bisects
#                  with the ones it has, and says which it left out; --only naming a shot it hasn't is
#                  refused, as the comparison would count it as extra.
#
# Before the launch it checks local.conf and the music mount, and after it the prefs, the daily
# files and the playback guard (K2: a stop exits 2 at once, a failed attempt's included, with no retry: BC-F), as
# measure_open_path.sh does. A crash or hang gets one retry, then exits 2 (the two-attempt rule). A lost mount, or one that has stopped
# answering, is a retry for the caller, not a result: it
# exits 2 and stores nothing.
#
# Exit codes: 0 ok; 1 refused; 2 a capture failed, or a shot in it isn't ok, or the stability gate
# failed; 3 stop launches; 4 only the comparison's "retry" stands between it and a result.
#
# Personal mapping comes from <probe root>/local.conf. See docs/OPEN_PATH_PROBE.md.

set -u
set -o pipefail
export LC_ALL=C
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

readonly EXIT_REFUSED=1
readonly EXIT_FAILED=2
readonly EXIT_STOP=3
readonly EXIT_RETRY=4

readonly MAX_ATTEMPTS=2
# Every shot at both its timeouts, and startup and quit. The estimate below is what to expect.
WAIT_SECONDS=1800
# How long a look at the music mount waits for its answer. See mount_state.
MOUNT_CHECK_SECONDS=5
# The self-test's seam, so a hang there takes seconds. probe_sandbox.sh refuses this mode under the real HOME.
if [ "${SPL_PROBE_SELF_TEST:-}" = 1 ]; then
    WAIT_SECONDS="${SPL_PROBE_TEST_WAIT_SECONDS:-$WAIT_SECONDS}"
    MOUNT_CHECK_SECONDS="${SPL_PROBE_TEST_MOUNT_STAT_SECONDS:-$MOUNT_CHECK_SECONDS}"
fi
readonly WAIT_SECONDS MOUNT_CHECK_SECONDS
readonly PROFILE_REL="Library/foobar2000-v2"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SANDBOX="$SCRIPT_DIR/probe_sandbox.sh"
COMPARE="$SCRIPT_DIR/compare_shots.sh"

say() { printf '%s\n' "$*"; }
die() { printf 'REFUSED: %s\n' "$*" >&2; exit "$EXIT_REFUSED"; }
# LAUNCH_NOTE, set for a launch's checks, goes on the message: a new mount of the music share (K19, BC-F).
LAUNCH_NOTE=""
fail_exit() { printf 'FAILED: %s%s\n' "$*" "${LAUNCH_NOTE:+ (${LAUNCH_NOTE#, })}" >&2; exit "$EXIT_FAILED"; }

[ -n "${HOME:-}" ] || die "HOME is not set"
ROOT="$HOME/Projects/Foobar2000-probe"
OUTS="$ROOT/out"
SETS="$ROOT/refshots"
COMPONENTS="$ROOT/components"
LOCAL_CONF="$ROOT/local.conf"
BASE_INDEX="$ROOT/base/$PROFILE_REL/playlists-v2.0/index.txt"

LABEL=""
STABILITY=0
PRIME=0
KEEP_ART_STORE=0
COMPONENT_COMMIT=""
ONLY=""
DRY_RUN=0
DAILY_OK=()
LOG=/dev/null
BAD_SHOTS=0
SHOTS_ID=""
PARAMS=""
IDENTITY=0
LIST=0
# --set: classic, styles (D183), roles (W17) or columns (K3): which shots a capture, --list or --identity is of.
SET=classic

usage() {
    sed -n '3,/^# Personal mapping/p' "${BASH_SOURCE[0]}" | sed -e '$d' -e 's/^# \{0,1\}//'
    exit "${1:-0}"
}

check_label() {
    case "$1" in
        ""|*[!A-Za-z0-9_-]*) die "a label is letters, digits, '_' and '-': '$1'" ;;
    esac
}

# A set's name, or refuses naming $2.
check_set() {
    case "$1" in
        classic|styles|roles|columns) ;;
        *) die "$2: a set is classic, styles, roles or columns: '$1'" ;;
    esac
}

# Layout params as --params takes them, or refuses naming $2: k=v pairs, comma-separated, keys jl_ and lowercase
# letters, values letters, digits and _:{}.- (so no space, quote, slash, comma or '='), and each key once.
check_params() {
    local pattern='^jl_[a-z]+=[A-Za-z0-9_:{}.-]+(,jl_[a-z]+=[A-Za-z0-9_:{}.-]+)*$' pair key seen=","
    local -a pairs=()
    [[ "$1" =~ $pattern ]] || die "$2: layout params are k=v[,k=v], keys jl_[a-z]+, values [A-Za-z0-9_:{}.-]+: '$1'"
    IFS=, read -r -a pairs <<< "$1"
    for pair in "${pairs[@]}"; do
        key="${pair%%=*}"
        case "$seen" in
            *",$key,"*) die "$2: $key is there twice: '$1'" ;;
        esac
        seen="$seen$key,"
    done
}

# The params as the shots trial's panel_params: one JSON object, keys sorted. Nothing for none.
params_json() {
    [ -n "$PARAMS" ] || return 0
    python3 -I -c 'import json, sys; print(json.dumps(dict(pair.split("=", 1) for pair in sys.argv[1].split(",")), sort_keys=True, separators=(",", ":")))' "$PARAMS"
}

# ------------------------------------------------------------------------- the personal mapping

conf_value() {
    [ -f "$LOCAL_CONF" ] || return 0
    sed -n "s/^$1=//p" "$LOCAL_CONF" | head -1
}

# The 0-based position of a line of index.txt, by its GUID at the start, or empty.
guid_index() {
    [ -f "$BASE_INDEX" ] && [ -n "$1" ] || return 0
    grep -n -F "$1:" "$BASE_INDEX" | head -1 | awk -F: '{ print $1 - 1 }'
}

# The music mount: none set, present, absent, or timeout. A look at one that has stopped answering doesn't come back,
# and neither the preflight nor the check after a capture has a timeout of its own. So it's a process of its own, as in
# measure_open_path.sh's stat_latency_ms, and it's left behind if it hasn't answered in time.
mount_state() {
    local mount_path state=""
    mount_path="$(conf_value music_mount)"
    if [ -z "$mount_path" ]; then
        say none
        return 0
    fi
    read -r -t "$MOUNT_CHECK_SECONDS" state < <(mount_look "$mount_path")
    say "${state:-timeout}"
}

# The check's process. With exec, as a redirection on the call would leave it holding the originals, and whatever reads
# this script's stderr would wait for it.
mount_look() {
    exec </dev/null 2>/dev/null
    # The self-test's look that doesn't come back.
    [ "${SPL_PROBE_SELF_TEST:-}" != 1 ] || [ ! -e "${SPL_FAKE:-}/mount_hang" ] || sleep "$(cat "$SPL_FAKE/mount_hang")"
    if [ -d "$1" ]; then say present; else say absent; fi
}

preflight() {
    local key value problems=0
    for key in guid_cached guid_p4 guid_subgroups; do
        value="$(conf_value "$key")"
        if [ -z "$value" ]; then
            [ "$key" != guid_subgroups ] || continue  # optional: the cached playlist stands in
            say "local.conf: $key is not set"
            problems=1
        elif ! grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' <<< "$value"; then
            say "local.conf: $key isn't a GUID"
            problems=1
        elif [ -z "$(guid_index "$value")" ]; then
            say "local.conf: $key isn't in base's index.txt"
            problems=1
        fi
    done
    case "$(mount_state)" in
        absent)
            say "the music mount in local.conf isn't there, so the art would be missing from every shot"
            problems=1
            ;;
        timeout)
            say "the music mount in local.conf didn't answer in $MOUNT_CHECK_SECONDS s, so the art would be missing from every shot"
            problems=1
            ;;
        none)
            say "NOTE: no music_mount in local.conf, so a lost mount shows up only in the no_image counts."
            ;;
    esac
    [ "$problems" = 0 ] && return 0
    if [ "$DRY_RUN" = 1 ]; then
        say "A real run would refuse for the reasons above. Going on with blanks."
        return 0
    fi
    die "see the lines above; docs/OPEN_PATH_PROBE.md has the local.conf keys"
}

# ---------------------------------------------------------------------------------- the shots

# Writes the plan to $1, and prints the shots' names. Everything about the set is here, $SET's shots. With
# --identity it writes nothing, and prints what names these shots, whatever order --only had them in.
write_plan() {
    local subgroups_label=cached subgroups_guid
    subgroups_guid="$(conf_value guid_subgroups)"
    if [ -n "$subgroups_guid" ]; then
        subgroups_label=subgroups
    else
        subgroups_guid="$(conf_value guid_cached)"
    fi
    python3 -I - "$1" "$ONLY" \
        "$(conf_value guid_cached)" "$(guid_index "$(conf_value guid_cached)")" \
        "$(conf_value guid_p4)" "$(guid_index "$(conf_value guid_p4)")" \
        "$subgroups_label" "$subgroups_guid" "$(guid_index "$subgroups_guid")" "$(params_json)" "$SET" \
        "$SCRIPT_DIR/fixtures/rows_columns_five.json" <<'PY'
import hashlib, json, sys

target, only, cached_guid, cached_index, p4_guid, p4_index, sub_label, sub_guid, sub_index = sys.argv[1:10]
# --params, or None. Without them nothing below differs from before they existed.
params = json.loads(sys.argv[10]) if sys.argv[10] else None
# --set: classic, whose shots and identity are as they were before sets existed, styles, roles or columns.
shot_set = sys.argv[11]
five_columns = sys.argv[12]

def where(guid, index):
    return {"guid": guid, "index": int(index) if index else -1}

PLAYLISTS = {"cached": where(cached_guid, cached_index), "p4": where(p4_guid, p4_index),
             sub_label: where(sub_guid, sub_index)}

# useGrouping treats an empty header pattern as no grouping.
UNGROUPED = json.dumps({"presets": [{"name": "probe ungrouped", "sorting_pattern": "",
                                     "header": {"pattern": "", "display": "text"},
                                     "group_column": {"pattern": "", "display": "front"},
                                     "subgroups": []}],
                        "active_index": 0}, separators=(",", ":"))

# The default columns with the queue column in them. A queue entry shows nowhere else.
QUEUE_COLUMNS = json.dumps({"columns": [
    {"name": "Playing", "pattern": "", "width": 24, "alignment": "center"},
    {"name": "#", "pattern": "%tracknumber%", "width": 32, "alignment": "right"},
    {"name": "Queue #", "pattern": "__queue_position__", "width": 40, "alignment": "center"},
    {"name": "Title", "pattern": "%title%", "width": 250, "alignment": "left", "auto_resize": True},
    {"name": "Artist", "pattern": "%artist%", "width": 150, "alignment": "left", "auto_resize": True},
    {"name": "Duration", "pattern": "%length%", "width": 50, "alignment": "right"},
]}, separators=(",", ":"))

VARIANTS = [("ungrouped", {"group_presets": UNGROUPED})] + [
    ("style%d" % style, {"header_display_style": style}) for style in range(4)]

shots = []

def shot(playlist, position, variant, settings, **state):
    entry = dict(PLAYLISTS[playlist])
    entry.update(name="%s-%s-%s" % (playlist, position, variant), position=position, settings=settings)
    entry.update(state)
    shots.append(entry)

if shot_set == "classic":
    # Each playlist, each variant, top and saved: 20.
    for playlist in ("cached", "p4"):
        for variant, settings in VARIANTS:
            for position in ("top", "saved"):
                shot(playlist, position, variant, settings)

    # The defaults: 2.
    DEFAULTS = {"album_art_size": 64, "group_column_width": 80, "header_display_style": 0}
    for position in ("top", "saved"):
        shot("p4", position, "defaults", DEFAULTS)

    # Light appearance, 2, and glass, 1.
    for style in (0, 2):
        shot("cached", "saved", "aqua-style%d" % style, {"header_display_style": style}, appearance="aqua")
    shot("cached", "saved", "glass-style2", {"header_display_style": 2, "glass_background": 1})

    # D26: what the refactors touch. 4. Offsets count from the first track in view.
    STYLE0 = {"header_display_style": 0}
    shot("cached", "saved", "selection", STYLE0, select={"offset": 2, "count": 5})
    shot("cached", "saved", "playing", STYLE0, playing={"offset": 8})
    shot("cached", "saved", "queue", dict(STYLE0, columns=QUEUE_COLUMNS), queue={"offset": 4})
    shot(sub_label, "subgroup", "hidesingleoff",
         {"header_display_style": 0, "hide_single_subgroup": 0, "show_first_subgroup_header": 1})
elif shot_set == "styles":
    # The styles set (Y7, Y10): the display styles' own shots, on the classic base settings (List, glass off). Each shot's
    # settings hold the style keys, in the overlay, which a pinned key gives way to (D183): the plan's pin_settings is one
    # value for the whole run, and the base's display_style 0 in the overlay would win over it anyway. The header style
    # too, which Rows draws nothing of, so the profile's can't move what the derive is given. The classic shots' playlists,
    # positions and states, by the same names, with rows- in front of the variant. 9.
    ROWS_LIGHT = {"header_display_style": 0, "display_style": 1, "rows_group_headers": 1}
    ROWS_NONE = dict(ROWS_LIGHT, rows_group_headers=0)
    shot("cached", "saved", "rows-light", ROWS_LIGHT)
    shot("cached", "saved", "rows-none", ROWS_NONE)
    shot("cached", "top", "rows-light", ROWS_LIGHT)
    shot("p4", "saved", "rows-light", ROWS_LIGHT)
    shot("cached", "saved", "rows-ungrouped", dict(ROWS_LIGHT, group_presets=UNGROUPED))
    shot("cached", "saved", "rows-selection", ROWS_LIGHT, select={"offset": 2, "count": 5})
    shot("cached", "saved", "rows-playing", ROWS_LIGHT, playing={"offset": 8})
    shot("cached", "saved", "rows-aqua", ROWS_LIGHT, appearance="aqua")
    shot("cached", "saved", "rows-glass", dict(ROWS_LIGHT, glass_background=1))
    # Grid's (Y10), after Rows', so Rows' shots run as they did before them: medium tiles saved and at the top, small and
    # large saved, the other playlist, the ungrouped preset (every track a List row), the selection, the playing row
    # (a play badge on its group's tile) and aqua, by the same names with grid- in front of the variant. Every style key
    # in each, the tile size too, so neither the pin nor the profile can move one. 9. Then Y11's: medium tiles, saved, with
    # the first track in view's group open under its row of tiles, as a plain click on its tile opens it (grid_open, the
    # probe's -probeGridToggleGroupAt:), which the shot's end closes again. 10.
    GRID_M = {"header_display_style": 0, "display_style": 2, "rows_group_headers": 1, "grid_tile_size": 1}
    shot("cached", "saved", "grid-m", GRID_M)
    shot("cached", "top", "grid-m", GRID_M)
    shot("cached", "saved", "grid-s", dict(GRID_M, grid_tile_size=0))
    shot("cached", "saved", "grid-l", dict(GRID_M, grid_tile_size=2))
    shot("p4", "saved", "grid-m", GRID_M)
    shot("cached", "saved", "grid-ungrouped", dict(GRID_M, group_presets=UNGROUPED))
    shot("cached", "saved", "grid-selection", GRID_M, select={"offset": 2, "count": 5})
    shot("cached", "saved", "grid-playing", GRID_M, playing={"offset": 8})
    shot("cached", "saved", "grid-aqua", GRID_M, appearance="aqua")
    shot("cached", "saved", "grid-open", GRID_M, grid_open={"offset": 0})
elif shot_set == "roles":
    # The roles set (W17): the band's states and the echo. One panel bound to the cached playlist by jl_bind=guid, so it
    # has a band and shows that playlist whichever is active (the trial switches nothing for it). The band's state and
    # text are set by the probe (band: its probe name, core/simplaylist/RoleBandText.h, and the text that state says), as the panel
    # would set them, since the sandbox makes no role playlist and plays nothing: the list under every band is the cached
    # playlist's, not what that state would show. Without band, the panel's own: the playlist's name. The echo row is a
    # fake index, as the playing row's is, offset 8 as the playing shots'. Every style key in each, as the styles set's.
    # The label is a placeholder. 14.
    params = {"jl_bind": "guid:{%s}" % cached_guid}
    LIST = {"header_display_style": 0, "display_style": 0, "rows_group_headers": 1, "grid_tile_size": 1}
    ROWS = dict(LIST, display_style=1)
    GRID = dict(LIST, display_style=2)
    LABEL = "Test Album"
    BROWSER = {"state": "browser", "text": LABEL}
    shot("cached", "saved", "band-name", LIST)
    shot("cached", "saved", "band-browser", LIST, band=BROWSER)
    shot("cached", "saved", "band-browser-plain", LIST, band={"state": "browser", "text": ""})
    shot("cached", "saved", "band-nowplaying", LIST, band={"state": "nowplaying", "text": LABEL})
    shot("cached", "saved", "band-playing-from", LIST, band={"state": "playing_from", "text": LABEL})
    shot("cached", "saved", "band-saved", LIST, band={"state": "saved", "text": LABEL})
    shot("cached", "saved", "band-not-found", LIST, band={"state": "not_found", "text": ""})
    shot("cached", "saved", "band-browsing-off", LIST, band={"state": "browsing_off", "text": ""})
    shot("cached", "saved", "band-browser-removed", LIST, band={"state": "browser_removed", "text": ""})
    shot("cached", "saved", "band-aqua", LIST, band=BROWSER, appearance="aqua")
    shot("cached", "saved", "echo", LIST, band=BROWSER, echo={"offset": 8})
    shot("cached", "saved", "echo-aqua", LIST, band=BROWSER, echo={"offset": 8}, appearance="aqua")
    shot("cached", "saved", "rows-echo", ROWS, band=BROWSER, echo={"offset": 8})
    shot("cached", "saved", "grid-echo", GRID, band=BROWSER, echo={"offset": 8})
elif shot_set == "columns":
    # The columns set (K3, unified-search S44): Rows with five columns of its own, to look at. rows_drawn: what its rows
    # must draw, or the probe says rows_columns for its status. A set of its own, so the styles set stays as it is. 1.
    with open(five_columns, encoding="utf-8") as f:
        FIVE = f.read().strip()
    shot("cached", "saved", "rows-columns",
         {"header_display_style": 0, "display_style": 1, "rows_group_headers": 1, "rows_columns": FIVE},
         rows_drawn=len(json.loads(FIVE)["columns"]))

if only:
    wanted = only.split(",")
    known = {s["name"] for s in shots}
    unknown = [name for name in wanted if name not in known]
    if unknown:
        sys.exit("no such shot: " + ", ".join(unknown))
    shots = [s for s in shots if s["name"] in wanted]

if target == "--identity":
    # The classic shots alone without params, so the classic sets' names stay what they were. Another set's
    # says so, so its names are never a classic set's; a roles set's panel_params are always there, its own.
    if shot_set == "classic":
        named = shots if params is None else {"panel_params": params, "shots": shots}
    else:
        named = {"set": shot_set, "shots": shots}
        if params is not None:
            named["panel_params"] = params
    print(hashlib.sha256(json.dumps(named, sort_keys=True).encode("utf-8")).hexdigest()[:12])
    sys.exit(0)

if target != "-":
    # Glass off unless a shot says so: behind glass a shot would show nothing the window doesn't.
    # List unless a shot says so (D183), on top of the probe's run-wide pin: the classic shots are List's. The styles and
    # roles sets' shots each say so, and the columns set's.
    trial = {"kind": "shots", "base_settings": {"glass_background": 0, "display_style": 0}}
    if params is not None:
        trial["panel_params"] = params
    trial["shots"] = shots
    plan = {"trials": [trial], "then": "quit"}
    with open(target, "w", encoding="utf-8") as f:
        json.dump(plan, f, indent=1)
        f.write("\n")
for s in shots:
    print(s["name"])
PY
}

# ------------------------------------------------------------------------------- one launch

# Exit 3 from probe_sandbox.sh ends everything, here, whatever the caller wanted to do next.
sandbox() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '    probe_sandbox.sh %s\n' "$*"
        return 0
    fi
    "$SANDBOX" "$@" >> "$LOG" 2>&1
    local status=$?
    if [ "$status" = "$EXIT_STOP" ]; then
        say "STOP: probe_sandbox.sh $1 said to stop launches. No retry. See $LOG"
        tail -20 "$LOG"
        exit "$EXIT_STOP"
    fi
    if [ "$status" != 0 ]; then
        printf 'probe_sandbox.sh %s exited %s:\n' "$1" "$status" >&2
        tail -5 "$LOG" >&2
    fi
    return "$status"
}

# A new attempt's name: a launch's folder is never used twice.
next_name() {
    local attempt=1
    while [ -e "$OUTS/$1.a$attempt" ]; do
        attempt=$((attempt + 1))
    done
    printf '%s.a%s' "$1" "$attempt"
}

load_now() {
    sysctl -n vm.loadavg | tr -d '{}' | awk '{ print $1, $2, $3 }'
}

# A launch's "# shot" lines as manifest.tsv, next to the shots. Lists what isn't there, and exits
# 1 if anything is, and prints how many shots aren't ok.
write_manifest() {
    python3 -I - "$1" "$2" <<'PY'
import glob, json, os, sys

out, folder = sys.argv[1:3]
# The three after elapsed_ms from Y1: the classes the shot's settings step applied, its and the rest of the shot's opens of the
# list and detection jobs (rebuild_b and job_compile_b) and the style the probe read. The last from Y11: Grid's open group
# when the shot was taken, by its first track, -1 for none, empty from a probe before it. Appended, so compare_shots.sh,
# which reads fields by the header's names, compares a set from before them as it did.
COLUMNS = ["name", "status", "written", "no_image", "loading", "art", "art_rects", "art_bucket", "art_px", "top_index", "top_offset",
           "groups", "subgroups", "selected", "playing", "queue", "perturbed", "pending", "elapsed_ms", "classes", "rebuilds",
           "style", "grid_open"]
with open(os.path.join(out, "plan.json"), encoding="utf-8") as f:
    planned = [shot["name"] for shot in json.load(f)["trials"][0]["shots"]]
rows = {}
for path in glob.glob(os.path.join(out, "events-*.tsv")):
    with open(path, errors="replace") as f:
        for line in f:
            if line.startswith("# shot\t"):
                fields = dict(token.split("=", 1) for token in line.rstrip("\n").split("\t")[2].split(" ") if "=" in token)
                rows[fields.get("name")] = fields
problems = []
for name in planned:
    if name not in rows:
        problems.append("no line for %s" % name)
    elif rows[name].get("written") == "1":
        for suffix in (".png", ".art.tsv"):
            if not os.path.exists(os.path.join(folder, name + suffix)):
                problems.append("no %s%s" % (name, suffix))
if problems:
    print("\n".join(problems), file=sys.stderr)
    sys.exit(1)
with open(os.path.join(folder, "manifest.tsv"), "w") as f:
    f.write("\t".join(COLUMNS) + "\n")
    for name in planned:
        f.write("\t".join(rows[name].get(column, "") for column in COLUMNS) + "\n")
print(sum(1 for name in planned if rows[name].get("status") != "ok"))
PY
}

# What the set came from. Outside the repo, and nothing here is personal anyway.
write_provenance() {
    local folder="$1" component="$2" commit="$3" binary="$2/Contents/MacOS/foo_jl_simplaylist"
    {
        say "captured $(date '+%Y-%m-%d %H:%M:%S')"
        say "commit $commit"
        say "binary_sha256 $(shasum -a 256 "$binary" | awk '{ print $1 }')"
        say "os $(sw_vers -productVersion) $(sw_vers -buildVersion)"
        say "scale 2x, 1280 x 800 pt"
        [ -z "$PARAMS" ] || say "params $PARAMS"
        [ "$SET" = classic ] || say "set $SET"
    } > "$folder/provenance.txt"
}

# What probe_report.py flags on a label's launch, as no report runs on a shot launch. The shots were
# taken by then, so they stand. It's about how the launch quit: a crash there wouldn't show, as only
# smoke-check reads crash reports.
warn_plan_end() {
    if grep -q '^# loads_wait.*status=timeout' "$1"; then
        say "WARNING: $2: art loads were still out 60 s after the plan's end, so it quit with them running."
    fi
    if grep -q '^# recheck_wait.*status=timeout' "$1"; then
        say "WARNING: $2: a recheck was still out 3 s after its abort at the plan's end, so it quit with one in the host."
    fi
}

# The mount census's flag for a launch's line (K19, from probe_sandbox.sh's wait): a mount of the music share after the
# launch that wasn't there before it. Empty otherwise.
mounts_flag() {
    local status
    status="$(cat "$OUTS/$1/mounts.status" 2>/dev/null)"
    case "$status" in new:*) printf ', mounts=%s' "$status" ;; esac
}

# K2 (D233), as measure_open_path.sh holds every launch to it: a "# guard" line, the playback guard stopping playback at
# arming or a later start, fails the capture. For every attempt that started, a failed one included, before capture_set
# could retry it (BC-F); nothing for one with no pid or no events, which never ran.
guard_gate() {
    local name="$1" pid events
    pid="$(cat "$OUTS/$name/launch.pid" 2>/dev/null)"
    [ -n "$pid" ] || return 0
    events="$OUTS/$name/events-$pid.tsv"
    [ -f "$events" ] || return 0
    if grep -q $'^# guard\t' "$events"; then
        grep $'^# guard\t' "$events"
        fail_exit "the playback guard stopped playback in the sandbox: $name. Nothing in a probe build may start it (K2)."
    fi
}

# One attempt. Sets BAD_SHOTS, and moves the shots into the set. Non-zero if it's worth a retry.
capture_attempt() {
    local label="$1" name folder="$SETS/$1" status=0 check component events pid bad commit
    local -a reset_args=()
    LAUNCH_NOTE=""
    name="$(next_name "shots.$label")"
    component="$SCRIPT_DIR/../build/probe/Release/foo_jl_simplaylist.component"
    commit="$(git -C "$SCRIPT_DIR" rev-parse HEAD 2>/dev/null) (build/probe, sources as they were)"
    if [ -n "$COMPONENT_COMMIT" ]; then
        component="$COMPONENTS/$COMPONENT_COMMIT.component"
        reset_args=(--component "$component")
        commit="$COMPONENT_COMMIT"
    fi

    [ "$KEEP_ART_STORE" = 0 ] || reset_args+=(--keep-art-store)
    sandbox reset ${reset_args[@]+"${reset_args[@]}"} || return $?
    sandbox manifest-before "$name" || return $?
    sandbox prefs-before "$name" || return $?
    if [ "$DRY_RUN" = 1 ]; then
        sandbox launch "$name" --plan-file "<plan>" ${DAILY_OK[@]+"${DAILY_OK[@]}"}
        sandbox wait "$name" --timeout "$WAIT_SECONDS"
        sandbox prefs-diff "$name" --restore
        sandbox manifest-diff "$name"
        return 0
    fi
    write_plan "$OUTS/$name/plan-input.json" > /dev/null || die "the plan: see above"

    if sandbox launch "$name" --plan-file "$OUTS/$name/plan-input.json" ${DAILY_OK[@]+"${DAILY_OK[@]}"}; then
        sandbox wait "$name" --timeout "$WAIT_SECONDS" || status=$?
    else
        status=$?
    fi
    # Whatever happened to the launch. A restore applies only to what D24 allows. Exit 3 from either
    # beats a failure already in status, as sandbox() has exited with it, so there's no retry.
    sandbox prefs-diff "$name" --restore
    check=$?
    [ "$status" != 0 ] || status="$check"
    sandbox manifest-diff "$name"
    check=$?
    [ "$status" != 0 ] || status="$check"
    if [ "$status" != 0 ]; then
        say "$name: FAILED with exit $status$(mounts_flag "$name"). See $LOG"
        guard_gate "$name"
        return "$status"
    fi

    pid="$(cat "$OUTS/$name/launch.pid")"
    events="$OUTS/$name/events-$pid.tsv"
    # What stops the capture from here on carries the launch's new mount on its message (K19, BC-F).
    LAUNCH_NOTE="$(mounts_flag "$name")"
    warn_plan_end "$events" "$name"
    guard_gate "$name"
    if grep -q '^# trial_error' "$events"; then
        grep '^# trial_error' "$events"
        if grep -q 'unknown_kind=shots' "$events"; then
            fail_exit "the probe build is older than this script: $name. Run ./Scripts/build_probe.sh."
        fi
        fail_exit "the shots trial couldn't run: $name."
    fi
    case "$(mount_state)" in
        absent) fail_exit "the music mount went during the capture, so its art can't be trusted. Capture again: $name." ;;
        timeout) fail_exit "the music mount stopped answering during the capture, so its art can't be trusted. Capture again: $name." ;;
    esac
    bad="$(write_manifest "$OUTS/$name" "$OUTS/$name/shots")" || fail_exit "the shots aren't what the plan asked for: $name"
    write_provenance "$OUTS/$name/shots" "$component" "$commit"
    mkdir -p "$SETS" || die "can't create $SETS"
    [ ! -e "$folder" ] || die "a set exists: $folder"
    mv "$OUTS/$name/shots" "$folder" || fail_exit "can't move the shots to $folder"
    BAD_SHOTS="$bad"
    LAUNCH_NOTE=""
    say "$name: $(($(wc -l < "$folder/manifest.tsv") - 1)) shots in $folder, load $(load_now), $bad not ok$(mounts_flag "$name")"
    if [ "$bad" != 0 ]; then
        awk -F'\t' 'NR > 1 && $2 != "ok" { printf "    %s: %s\n", $1, $2 }' "$folder/manifest.tsv"
    fi
    awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "no_image") column = i; next }
                $column + 0 > 0 { shots++; groups += $column }
                END { if (shots) printf "    no_image: %d groups across %d shots. Normal for albums with no art; a comparison judges it.\n", groups, shots }' \
        "$folder/manifest.tsv"
}

# The two-attempt rule. A refusal isn't a failed test, and doesn't get a second go.
capture_set() {
    local label="$1" tries=0 status
    [ "$DRY_RUN" = 1 ] || [ ! -e "$SETS/$label" ] || die "a set exists, and sets aren't overwritten: $SETS/$label"
    while :; do
        capture_attempt "$label"
        status=$?
        [ "$status" != 0 ] || return 0
        [ "$status" = "$EXIT_FAILED" ] || exit "$status"
        tries=$((tries + 1))
        if [ "$tries" -ge "$MAX_ATTEMPTS" ]; then
            fail_exit "failed twice: $label. A crash or hang counts under the two-attempt rule. See $LOG"
        fi
        say "Retrying once."
    done
}

start_log() {
    [ "$DRY_RUN" = 0 ] || return 0
    mkdir -p "$OUTS" || die "can't create $OUTS"
    LOG="$OUTS/shots.$1.log"
}

print_plan_summary() {
    local names count
    names="$(write_plan -)" || die "the plan: see above"
    count="$(grep -c . <<< "$names")"
    say "$count shots, one launch. Estimate: a few minutes; art over the network decides it. Not measured yet."
    [ "$SET" = classic ] || say "Set: $SET."
    [ -z "$PARAMS" ] || say "panel_params: $(params_json)"
    say "Load now: $(load_now)."
    if [ "$DRY_RUN" = 1 ]; then
        sed 's/^/  /' <<< "$names"
    fi
}

# ----------------------------------------------------------------------------------- a set

resolve_component() {
    local full
    [ -n "$COMPONENT_COMMIT" ] || return 0
    full="$(git -C "$SCRIPT_DIR" rev-parse --verify --quiet "$COMPONENT_COMMIT^{commit}")" || die "no such commit: $COMPONENT_COMMIT"
    COMPONENT_COMMIT="$full"
    [ "$DRY_RUN" = 1 ] || [ -d "$COMPONENTS/$full.component" ] || die "no archived build of $full; build_probe.sh --archive makes one"
}

# Shots either capture didn't trust, by their status.
untrusted_names() {
    awk -F'\t' 'FNR > 1 && $2 != "ok" { print $1 }' "$SETS/$LABEL/manifest.tsv" "$1/manifest.tsv" | sort -u
}

# Shots that failed the gate. A "retry" says nothing about stability unless the status is the reason,
# so with only those there is no one to name, and run_capture says to capture again.
unstable_names() {
    local check="$1" summary="$2"
    {
        awk -F'\t' 'NR > 1 && $2 != "same" && $2 != "retry" { print $1 }' "$summary"
        untrusted_names "$check"
    } | sort -u
}

# The same shots from the store the passes before filled. A hit has to show what a miss shows.
run_primed_pass() {
    local primed="$LABEL.primed" status
    [ "$PRIME" = 1 ] || return 0
    say "The primed pass: covers from the art store, and everything else as it was for the first."
    KEEP_ART_STORE=1
    capture_set "$primed"
    KEEP_ART_STORE=0
    if [ "$DRY_RUN" = 1 ]; then
        say "  compare_shots.sh $SETS/$LABEL $SETS/$primed $SETS/$primed/diff"
        return 0
    fi
    "$COMPARE" "$SETS/$LABEL" "$SETS/$primed" "$SETS/$primed/diff"
    status=$?
    case "$status" in
        0) say "PRIMED: PASSED. A cover from the store draws what a fetched one does." ;;
        4) say "PRIMED: NO RESULT. Art or the library moved between the two. Capture again under a new label."; exit "$EXIT_RETRY" ;;
        *) fail_exit "PRIMED: the two passes differ, exit $status. See $SETS/$primed/diff/summary.tsv." ;;
    esac
}

run_capture() {
    local status check unstable
    check_label "$LABEL"
    resolve_component
    preflight
    print_plan_summary
    start_log "$LABEL"
    capture_set "$LABEL"
    if [ "$STABILITY" = 0 ]; then
        [ "$DRY_RUN" = 1 ] || [ "$BAD_SHOTS" = 0 ] || fail_exit "$BAD_SHOTS shots aren't ok; the set is kept at $SETS/$LABEL. See its manifest.tsv."
        run_primed_pass
        return 0
    fi

    say "Stability gate: the same build again."
    capture_set "$LABEL.check"
    if [ "$DRY_RUN" = 1 ]; then
        say "  compare_shots.sh $SETS/$LABEL $SETS/$LABEL.check $SETS/$LABEL.check/diff"
        run_primed_pass
        return 0
    fi
    check="$SETS/$LABEL.check"
    # "--subset" isn't used: a shot in one capture and not the other fails the gate.
    "$COMPARE" "$SETS/$LABEL" "$check" "$check/diff"
    status=$?
    [ -f "$check/diff/summary.tsv" ] || fail_exit "the comparison failed. See above."
    unstable="$(unstable_names "$check" "$check/diff/summary.tsv")"
    if [ -n "$unstable" ]; then
        printf '%s\n' "$unstable" > "$SETS/$LABEL/unstable.txt"
        say "STABILITY: FAILED. $(grep -c . <<< "$unstable") shots, listed in $SETS/$LABEL/unstable.txt, which comparisons now skip. See D22 before using this set."
        exit "$EXIT_FAILED"
    fi
    case "$status" in
        0) ;;
        4)
            say "STABILITY: NO RESULT. Art or the library moved between the two, which says nothing about the drawing. Capture again under a new label."
            exit "$EXIT_RETRY"
            ;;
        *) fail_exit "the comparison exited $status with no shot to blame. See above." ;;
    esac
    date '+%Y-%m-%d %H:%M:%S' > "$SETS/$LABEL/STABLE"
    say "STABILITY: PASSED. $SETS/$LABEL is a reference."
    run_primed_pass
}

# ------------------------------------------------------------------------------------ bisect

# Bisect's shots, as far as the reference has them (its manifest.tsv names every shot it took, failed or not). Without
# --only, the set's shots the manifest names, as --only, when that leaves any out: a reference from before shots were
# added to the set would otherwise compare the rest as extra, exit 2, at the first capture. With --only, refuses a shot
# the manifest doesn't name, for the same reason, before anything starts. Nothing with no manifest (a dry run's
# reference may not exist).
reference_shots() {
    local ref="$1" manifest="$SETS/$1/manifest.tsv" held planned name kept="" absent="" kept_count absent_count
    [ -f "$manifest" ] || return 0
    held="$(awk -F'\t' 'NR > 1 && $1 != "" { print $1 }' "$manifest")"
    # The set's shots, or --only's, which this checks are the set's: "no such shot" as for any --only.
    planned="$(write_plan -)" || die "the plan: see above"
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        if grep -Fxq -- "$name" <<< "$held"; then
            kept="$kept${kept:+,}$name"
        else
            absent="$absent${absent:+,}$name"
        fi
    done <<< "$planned"
    if [ -n "$ONLY" ]; then
        [ -z "$absent" ] || die "--only: $ref has no $absent, which the comparison would count as extra"
        return 0
    fi
    [ -n "$kept" ] || die "$ref's manifest names none of the $SET shots"
    [ -n "$absent" ] || return 0
    ONLY="$kept"
    kept_count="$(tr ',' '\n' <<< "$kept" | grep -c .)"
    absent_count="$(tr ',' '\n' <<< "$absent" | grep -c .)"
    say "Shots from $ref's manifest: $kept_count of the set's $((kept_count + absent_count)). Left out, as $ref hasn't them: $absent"
}

# Sets VERDICT for the commit at this position: same, or differs. Exits on anything else.
judge_commit() {
    local ref="$1" commit="$2" label status attempt
    for attempt in 1 2; do
        # The shots are part of what a capture is: --subset compares what two sets share, so another
        # selection's set could only say "same" about shots it never took.
        label="bisect-$ref-$(cut -c1-12 <<< "$commit")-$SHOTS_ID"
        [ "$attempt" = 1 ] || label="$label-again"
        COMPONENT_COMMIT="$commit"
        if [ "$DRY_RUN" = 1 ]; then
            say "  captures $label, and compares it with $ref"
            capture_set "$label"
            VERDICT=same
            return 0
        fi
        if [ -d "$SETS/$label" ]; then
            say "$label: already captured, using it."
        else
            capture_set "$label"
        fi
        "$COMPARE" "$SETS/$ref" "$SETS/$label" "$SETS/$label/diff" --subset
        status=$?
        case "$status" in
            0) VERDICT=same; return 0 ;;
            1) VERDICT=differs; return 0 ;;
            4) say "$label: a retry, not a result." ;;
            *) fail_exit "the comparison failed for $label. See above." ;;
        esac
    done
    fail_exit "twice no result for $commit: art or the library wouldn't hold still. Check the mount."
}

run_bisect() {
    local ref="" good="" bad="" commit good_full bad_full lo hi mid count=0
    local -a archived=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --ref) [ $# -ge 2 ] || die "--ref needs a value"; ref="$2"; shift ;;
            --good) [ $# -ge 2 ] || die "--good needs a value"; good="$2"; shift ;;
            --bad) [ $# -ge 2 ] || die "--bad needs a value"; bad="$2"; shift ;;
            --only) [ $# -ge 2 ] || die "--only needs a value"; ONLY="$2"; shift ;;
            --params) die "bisect takes the params from --ref's provenance.txt" ;;
            --set) die "bisect takes the set from --ref's provenance.txt" ;;
            --dry-run) DRY_RUN=1 ;;
            --no-daily-ok) DAILY_OK=(--no-daily-ok) ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done
    [ -n "$ref" ] && [ -n "$good" ] && [ -n "$bad" ] || die "bisect needs --ref, --good and --bad"
    check_label "$ref"
    [ "$DRY_RUN" = 1 ] || [ -d "$SETS/$ref" ] || die "no such set: $SETS/$ref"
    # A shell set's commits are captured as it was. Checked as --params would be: provenance.txt is a file anyone
    # could have edited.
    if [ -f "$SETS/$ref/provenance.txt" ]; then
        PARAMS="$(sed -n 's/^params //p' "$SETS/$ref/provenance.txt" | head -1)"
    fi
    if [ -n "$PARAMS" ]; then
        check_params "$PARAMS" "$ref's provenance.txt"
        say "Layout params from $ref's provenance: $PARAMS"
    fi
    # And a styles set's commits with the styles shots. No set line is a classic set, as every set from before sets was.
    if [ -f "$SETS/$ref/provenance.txt" ]; then
        SET="$(sed -n 's/^set //p' "$SETS/$ref/provenance.txt" | head -1)"
        SET="${SET:-classic}"
    fi
    check_set "$SET" "$ref's provenance.txt"
    [ "$SET" = classic ] || say "Set from $ref's provenance: $SET"
    good_full="$(git -C "$SCRIPT_DIR" rev-parse --verify --quiet "$good^{commit}")" || die "no such commit: $good"
    bad_full="$(git -C "$SCRIPT_DIR" rev-parse --verify --quiet "$bad^{commit}")" || die "no such commit: $bad"
    git -C "$SCRIPT_DIR" merge-base --is-ancestor "$good_full" "$bad_full" || die "--good isn't an ancestor of --bad"

    while IFS= read -r commit; do
        [ -n "$commit" ] || continue
        count=$((count + 1))
        if [ -d "$COMPONENTS/$commit.component" ]; then archived+=("$commit"); fi
    done < <(git -C "$SCRIPT_DIR" rev-list --reverse --first-parent "$good_full..$bad_full")
    [ "${#archived[@]}" -gt 0 ] || die "none of the $count commits has an archived build"
    [ "${archived[$((${#archived[@]} - 1))]}" = "$bad_full" ] || die "--bad has no archived build, so what it differs in can't be replayed"
    preflight
    reference_shots "$ref"
    print_plan_summary
    SHOTS_ID="$(write_plan --identity)" || die "the plan: see above"
    say "$count commits, ${#archived[@]} archived. About $(awk -v n="${#archived[@]}" 'BEGIN { c = 0; while (n > 1) { n = n / 2; c++ } print c }') captures."
    start_log "bisect-$ref"

    # lo matches and hi differs. lo starts before the list: --good is the last known match.
    lo=-1
    hi=$((${#archived[@]} - 1))
    while [ $((hi - lo)) -gt 1 ]; do
        mid=$(((lo + hi) / 2))
        judge_commit "$ref" "${archived[$mid]}"
        say "${archived[$mid]}: $VERDICT"
        if [ "$VERDICT" = same ]; then lo="$mid"; else hi="$mid"; fi
    done

    local first="${archived[$hi]}" last="$good_full"
    [ "$lo" -lt 0 ] || last="${archived[$lo]}"
    say "BISECT: first archived commit that differs: $(git -C "$SCRIPT_DIR" log -1 --format='%H %s' "$first")"
    say "BISECT: last one that matches:              $(git -C "$SCRIPT_DIR" log -1 --format='%H %s' "$last")"
    say "BISECT: commits in between, not archived, so either may hold it: $(git -C "$SCRIPT_DIR" rev-list --count "$last..$first^")"
}

# -------------------------------------------------------------------------------------- main

main() {
    case "${1:-}" in
        "") usage "$EXIT_REFUSED" ;;
        --help|-h|help) usage 0 ;;
        bisect) shift; run_bisect "$@"; return ;;
    esac
    while [ $# -gt 0 ]; do
        case "$1" in
            --list) LIST=1 ;;
            --set) [ $# -ge 2 ] || die "--set needs classic, styles, roles or columns"; check_set "$2" --set; SET="$2"; shift ;;
            --label) [ $# -ge 2 ] || die "--label needs a value"; LABEL="$2"; shift ;;
            --stability) STABILITY=1 ;;
            --prime) PRIME=1 ;;
            --component) [ $# -ge 2 ] || die "--component needs a commit"; COMPONENT_COMMIT="$2"; shift ;;
            --only) [ $# -ge 2 ] || die "--only needs a value"; ONLY="$2"; shift ;;
            --params) [ $# -ge 2 ] || die "--params needs k=v[,k=v]"; check_params "$2" --params; PARAMS="$2"; shift ;;
            --identity) IDENTITY=1 ;;
            --dry-run) DRY_RUN=1 ;;
            --no-daily-ok) DAILY_OK=(--no-daily-ok) ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done
    # The roles set's panel is bound by its own params (W17), which --params would replace.
    [ "$SET" != roles ] || [ -z "$PARAMS" ] || die "--set roles takes no --params: its panel's are its own, jl_bind to guid_cached"
    if [ "$LIST" = 1 ]; then
        [ "$IDENTITY" = 0 ] && [ -z "$LABEL$ONLY$PARAMS$COMPONENT_COMMIT" ] && [ "$STABILITY$PRIME$DRY_RUN" = 000 ] \
            && [ "${#DAILY_OK[@]}" = 0 ] || die "--list takes only --set"
        write_plan -
        return
    fi
    if [ "$IDENTITY" = 1 ]; then
        [ -z "$LABEL" ] && [ "$STABILITY$PRIME$DRY_RUN" = 000 ] && [ -z "$COMPONENT_COMMIT" ] && [ "${#DAILY_OK[@]}" = 0 ] \
            || die "--identity takes only --set, --only and --params"
        write_plan --identity || die "the plan: see above"
        return
    fi
    run_capture
}

main "$@"
