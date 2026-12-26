#!/bin/bash
#
# probe_sandbox.sh - Run foobar2000 with the open-path probe in a disposable clone of
# the profile, next to the daily instance, which stays untouched.
#
# Usage:
#   ./Scripts/probe_sandbox.sh <command> [arguments]
#
# Commands:
#   recovery                The recovery copy: the whole daily profile but waveform_cache/,
#                           plus the prefs. Refuses if one exists; it stays until reviewed.
#   base [--replace]        The frozen clone every run starts from.
#   reset [--component <path>] [--keep-art-store]
#                           A fresh run copy of base, with the probe build in it. --component
#                           takes an archived build from components/ under the probe root.
#                           run/.probe_component says which: build, or the archived file's name.
#                           --keep-art-store carries the old copy's simplaylist_layout/art over,
#                           and nothing else, and refuses if there's none. If one fails on the
#                           way, the store is in art-store.keep under the probe root, where the
#                           next one looks too. A plain reset removes that.
#   prepare-run [--active <index>] [--anchor <guid> <index> <offset>] [--no-anchor <guid>]
#               [--v1-anchor <key> <index> <offset>] [--no-v1-anchor <key>]
#               [--no-volume-bookmarks] [--no-art-store] [--no-layouts]
#               [--add-component <name>] [--layout <file>] [--unanswered]
#               [--seed-browsing <n>] [--seed-legacy-browsing <n>]
#                           Edit the run copy's config.sqlite, with its process down: which
#                           playlist opens, and the saved scroll position by playlist GUID. The
#                           v1 options do the row 1.6.x has under a sanitized name, which a run
#                           copy that hasn't migrated yet copies to the GUID key if none is
#                           there. --no-volume-bookmarks takes out the rows the host reaches a
#                           mac-volume:// path through, and the library's watched folders, so this
#                           process can't reach the music volume ("Volume cut" in
#                           docs/OPEN_PATH_PROBE.md). --no-art-store removes
#                           simplaylist_layout/art from the copy, so its covers are fetched again.
#                           --no-layouts removes the files in simplaylist_layout/ and leaves the art
#                           store in there, so every list opens as a miss with its anchor and the
#                           migrations as they were. --add-component clones a component on
#                           RUN_ONLY_COMPONENTS from the daily profile's user-components into the copy,
#                           and only the copy, refused if a file of it changes on the way, and writes its
#                           version and binary sha256 to run/.extra_components; a reset drops both.
#                           --layout writes the file as the copy's UI-Layout.txt in one write and reads
#                           it back: a plain file of at most 64 KiB, with none of the panels base takes
#                           out, and naming jl_shell only with foo_jl_shell in the copy. A layout with
#                           @F10K@ or @F50K@ (Scripts/layouts/bound-*.txt) gets base's fixture GUIDs in
#                           their place, written to run/.layout.txt first, and is refused for a base
#                           without the fixtures or for any @...@ left after that ("Bound panels"). All
#                           of it is checked before anything changes ("Shell run copy" in
#                           docs/OPEN_PATH_PROBE.md). --unanswered takes foo_simplaylist_mac.welcome_seen
#                           out of every config table of the run copy's, in the edit's one transaction,
#                           and reads it back as gone, so the welcome sheet is unanswered there (p8-design
#                           L4); base keeps what it has. --seed-browsing writes Browsing's switch,
#                           jl.browsing.enabled, as the whole number n into the run copy's configInts, and
#                           --seed-legacy-browsing the key it had before P9-1 renamed it, jl.browsing.mode
#                           (N16), each in the edit's one transaction and read back as n ("Browsing hidden"
#                           in docs/OPEN_PATH_PROBE.md). Other options can repeat; --layout, each component
#                           and each seed come once.
#   reclone                 Replace the run copy by a fresh clone of itself, with its process down,
#                           keeping all that its launches saved in it: each file is then a new file
#                           to the OS cache, as in a fresh clone of base. For an OS-cold launch of a
#                           saved layout, measure_open_path.sh --matrix cold-hit.
#   promote-fixtures        Move the fixture playlists from the run copy into base, once. Base
#                           stays frozen after that, and every run copy has them.
#   manifest-before <name>  Stat the daily files that must not change during a launch.
#   prefs-before <name>     Export the prefs domain the two instances share.
#   launch <name> [--trials smoke,probes | --plan-file <file>] [--direct] [--no-daily-ok] [--decorator] [--status]
#          [--fields] [--fake-source <spec>]
#                           Start the second process. --plan-file takes the plan from a JSON
#                           object with a "trials" array; this script sets where it runs.
#                           --direct execs the binary instead of using open. --no-daily-ok
#                           allows a launch with no daily instance running, for after the
#                           smoke test has passed. --decorator registers the probe's own row
#                           decorator provider in that process, for the estimated trial.
#                           --status registers the probe's own status provider there
#                           (SPL_PROBE_STATUS=1), for the status trial (p9s-design S6).
#                           --fields registers the probe's own title-formatting field
#                           provider there (SPL_PROBE_FIELDS=1), for the fields trial (P9S-F).
#                           --fake-source registers the probe's three fake search sources there
#                           (SPL_PROBE_FAKE_SOURCE=<spec>): 1, three plain track sources, for the
#                           search_host trial (U1-4); stream, one with albums, one Enter-only and
#                           one Single with a debounce, for the search_flow trial's stream launch
#                           (U3-2).
#                           First it takes the mount census (K19): the music share's smbfs
#                           mounts, into mounts-before.txt, by a filter it picks then and
#                           keeps for wait (mounts-filter.txt).
#   wait <name> [--timeout seconds] [--fault-exit] [--crash-ok]
#                           Poll lsof at 1 Hz until the process ends. Kills it, by checked
#                           pid, on a timeout or a containment hit. A process that ends before
#                           its plan's # plan_done fails; with --fault-exit, one that ended at
#                           its plan's # fault_exit (the shell trial's step faults, which exit
#                           there as a crash would) passes, and one that finished its plan
#                           fails, as its fault never fired. With --crash-ok (the search run's
#                           off-main launch), one that ended before its plan_done passes too,
#                           its crash report by pid, or none, in crashed.txt: pid= and
#                           report= lines. Once the process has gone,
#                           the mount census again, by the launch's filter, into
#                           mounts-after.txt, and mounts.status:
#                           same, new:<point>[,<point>] for a mount that wasn't there before
#                           the launch (printed as mounts=new:<point>; never unmounted here),
#                           or unknown.
#   prefs-diff <name> [--restore] [--allow-added-tabs] [--fail-removed]
#                           Compare the prefs (D24). --restore puts back the frame keys the
#                           sandbox window produced. --allow-added-tabs treats added
#                           foo_ui_std-tabs-* keys, which the changed layout creates, like
#                           added frame keys instead of as a stop. --fail-removed makes any
#                           removed key a stop, a frame's too (the shell trial, N14).
#   manifest-diff <name>    Compare the daily files.
#   smoke-check <name>      The smoke test's verdict, from what the steps above saved.
#   quit-check <name>       Whether a launch that quit with work out got through it: its on_quit
#                           ran, its wait for workers ended, and no crash report has its pid.
#   kill-run <name>         Kill the run's process, only if lsof confirms it holds the
#                           run copy's lock.
#   census <name> before|after
#                           The profile census (W1), with the run copy's process down: index.txt's GUIDs,
#                           each playlist's props file and playlist file (K11), the config's jl.browsing.* rows,
#                           SimPlaylist's own keys by their fixed names and per-playlist families (Z1), and
#                           the playlist active at launch, base's (W2d), and from P9-9 the copy's
#                           UI-Layout.txt and the shell trial's simplaylist_shell/ files, as hashes and
#                           counts with no playlist's name, into census-before.txt or census-after.txt in <name>'s
#                           folder. before comes after prepare-run and before launch, after once the
#                           process has ended. It only reads, every database through SQLite's read-only
#                           URI. probe_report.py holds the two against each other ("Census" in
#                           docs/OPEN_PATH_PROBE.md).
#   status                  What exists and what's running. Read-only.
#   --self-test [dir]       Check this script's guards in a fake tree under dir (default: a
#                           new temporary folder). Touches no real profile or prefs, and
#                           starts no foobar2000. See probe_sandbox_selftest.sh.
#
# <name> names the folder under out/ a launch's files go in. Use a new one per launch.
#
# Exit codes: 0 ok; 1 refused, nothing was done; 2 the test failed; 3 stop launches.
#
# Everything personal comes from <probe root>/local.conf, never from this file. See
# docs/OPEN_PATH_PROBE.md.

set -u
set -o pipefail
export LC_ALL=C
# Apple's tools first: GNU cp reads -c as something else, and would really copy.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

readonly EXIT_REFUSED=1
readonly EXIT_FAILED=2
readonly EXIT_STOP=3

readonly DOMAIN="com.foobar2000.mac"
readonly APP_PROCESS="foobar2000"
readonly PROFILE_REL="Library/foobar2000-v2"
readonly MIN_FREE_GIB=8
readonly MAX_CLONE_GROWTH_GIB=1
readonly DEFAULT_WAIT_SECONDS=300
# Below this many of wait's polls, a file lsof never showed says nothing: see smoke-check. Among smoke launches a miss
# came at 3 polls in 3 of 8 and at 4 or more in 0 of 6 (docs/DEVLOG.md, AF10).
readonly MIN_LSOF_POLLS=4
# How long a launch waits to hear if the music mount is there. See mount_state.
MOUNT_CHECK_SECONDS=5
# What ReportCrash gets to write its report in, after the process has gone. See quit-check.
CRASH_REPORT_WAIT_SECONDS=5

# Default deny: a component that is on neither list isn't cloned either. The probe build of
# SimPlaylist comes in at reset. A component joins ALLOWED_COMPONENTS only once
# git grep -E 'NSHomeDirectory|Library/foobar2000' over its source finds nothing (K19, D241): one that builds the
# profile's path from the home folder would read and write the daily profile from the sandbox.
readonly ALLOWED_COMPONENTS=" foo_jl_album_art foo_jl_effects_dsp foo_jl_playback_controls foo_jl_queue_manager foo_jl_spectrum foo_jl_vectorscope foo_jl_wave_seekbar foo_input_gme foo_openmpt54 "
readonly EXCLUDED_COMPONENTS=" foo_jl_plorg foo_jl_tidal foo_jl_scrobble foo_jl_cloud_streamer foo_jl_biography foo_jl_bpm foo_jl_shell "
readonly EXCLUDED_PANELS="foo_plorg|artist_biography|lastfm_scrobbler|cloud_browser|tidal-browser"
# What a run copy can get and base never does: each stays on EXCLUDED_COMPONENTS, so base doesn't clone it, and only
# prepare-run --add-component clones it, into the run copy, which the next reset discards.
readonly RUN_ONLY_COMPONENTS=" foo_jl_shell "
# prepare-run --layout's limit. A layout is a few lines of text.
readonly MAX_LAYOUT_BYTES=65536
# The playlists the probe owns. Created by the fixtures trial; see promote-fixtures.
readonly FIXTURE_NAMES="probe 10k:probe 50k"
# The rows the host resolves a mac-volume:// path through, one per volume. Its .originalPath rows
# stay: they only ever give display text ("Volume cut" in docs/OPEN_PATH_PROBE.md).
readonly VOLUME_BOOKMARKS="name LIKE 'mac.volume.%.bookmark'"
# The host's config tables, which the census reads too.
readonly CONFIG_TABLE_NAMES="configInts configStrings configBlobs configReals config"
# The welcome sheet's answer (p8-design Z5, L4): prepare-run --unanswered takes it out of the run copy.
readonly WELCOME_KEY="foo_simplaylist_mac.welcome_seen"
# Browsing's switch (shared/JLPlayRouterCore.h's kModeKey) and the key it had before P9-1 renamed it (N16, D276): what
# prepare-run --seed-browsing and --seed-legacy-browsing write into the run copy for measure_open_path.sh --browsing-hidden.
readonly BROWSING_SWITCH_KEY="jl.browsing.enabled"
readonly BROWSING_LEGACY_KEY="jl.browsing.mode"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"

say() { printf '%s\n' "$*"; }
die() { printf 'REFUSED: %s\n' "$*" >&2; exit "$EXIT_REFUSED"; }
fail_exit() { printf 'FAILED: %s\n' "$*" >&2; exit "$EXIT_FAILED"; }

real_home() {
    dscl . -read "/Users/$(id -un)" NFSHomeDirectory | sed 's/^NFSHomeDirectory: //'
}

# --- Where things are ---

[ -n "${HOME:-}" ] || die "HOME is not set"
case "$HOME" in /*) ;; *) die "HOME is not absolute: $HOME" ;; esac

ROOT="$HOME/Projects/Foobar2000-probe"
DAILY="$HOME/$PROFILE_REL"
BASE="$ROOT/base"
RUN="$ROOT/run"
RECOVERY="$ROOT/recovery"
OUTS="$ROOT/out"
LOCAL_CONF="$ROOT/local.conf"
APP="/Applications/foobar2000.app"
COMPONENT="$SCRIPT_DIR/../build/probe/Release/foo_jl_simplaylist.component"
SQLITE="/usr/bin/sqlite3"
KILL_BIN="/bin/kill"
SETTLE_SECONDS=300
SETTLE_SLEEP=15
OUT=""

# The self-test's seam, inert otherwise. It moves the targets outside the root to show that
# the guards refuse them, and only works under a fake HOME with every command that reaches
# the real world stubbed.
apply_self_test_seam() {
    [ "$HOME" != "$(real_home)" ] || die "self-test mode with the real HOME"
    [ -n "${SPL_PROBE_STUBS:-}" ] || die "self-test mode without stubs"
    local command
    for command in defaults open lsof pgrep ps log ioreg kill mount; do
        case "$(PATH="$SPL_PROBE_STUBS:$PATH" command -v "$command")" in
            kill) [ -x "$SPL_PROBE_STUBS/kill" ] || die "self-test mode: kill isn't stubbed" ;;
            "$SPL_PROBE_STUBS"/*) ;;
            *) die "self-test mode: $command isn't stubbed" ;;
        esac
    done
    PATH="$SPL_PROBE_STUBS:$PATH"
    KILL_BIN="$SPL_PROBE_STUBS/kill"
    MOUNT_CHECK_SECONDS="${SPL_PROBE_TEST_MOUNT_STAT_SECONDS:-$MOUNT_CHECK_SECONDS}"
    CRASH_REPORT_WAIT_SECONDS=0
    RUN="${SPL_PROBE_TEST_RUN:-$RUN}"
    BASE="${SPL_PROBE_TEST_BASE:-$BASE}"
    RECOVERY="${SPL_PROBE_TEST_RECOVERY:-$RECOVERY}"
    OUTS="${SPL_PROBE_TEST_OUTS:-$OUTS}"
    APP="${SPL_PROBE_TEST_APP:-$APP}"
    COMPONENT="${SPL_PROBE_TEST_COMPONENT:-$COMPONENT}"
    SETTLE_SECONDS="${SPL_PROBE_TEST_SETTLE_SECONDS:-$SETTLE_SECONDS}"
    SETTLE_SLEEP="${SPL_PROBE_TEST_SETTLE_SLEEP:-$SETTLE_SLEEP}"
}

# --- Guards ---

# Every destructive or SQL path goes through this. No "..", no symlink on the way, and
# never the root itself.
assert_under_root() {
    local path="${1:-}"
    case "$path" in
        "$ROOT"/?*) ;;
        *) die "outside $ROOT: '$path'" ;;
    esac
    case "$path" in
        */../*|*/..|*/./*|*/.|*//*) die "not a plain path: '$path'" ;;
    esac
    local walk="$path"
    while :; do
        [ ! -L "$walk" ] || die "symlink in the path: '$walk'"
        [ "$walk" != "$ROOT" ] || break
        walk="$(dirname "$walk")"
    done
}

safe_rm_rf() {
    assert_under_root "$1"
    rm -rf -- "$1" || die "can't remove: $1"
}

ensure_root() {
    [ ! -L "$ROOT" ] || die "the probe root is a symlink: $ROOT"
    mkdir -p "$ROOT" || die "can't create $ROOT"
    chmod 700 "$ROOT" || die "can't chmod $ROOT"
}

# Sets OUT. A variable, not a command substitution, so that a refusal ends the script.
set_out() {
    local name="${1:-}"
    case "$name" in
        ""|.*|*[!A-Za-z0-9._-]*) die "a run name is letters, digits, '.', '_' and '-': '$name'" ;;
    esac
    OUT="$OUTS/$name"
    assert_under_root "$OUT"
    ensure_root
    mkdir -p "$OUT" || die "can't create $OUT"
}

free_kb() {
    df -k "$HOME/Projects" | awk 'NR == 2 { print $4 }'
}

assert_free_floor() {
    local kb gib
    kb="$(free_kb)"
    case "$kb" in ""|*[!0-9]*) die "can't read the free space" ;; esac
    gib=$((kb / 1024 / 1024))
    say "free space: $gib GiB"
    [ "$gib" -ge "$MIN_FREE_GIB" ] || die "free space is below the floor of $MIN_FREE_GIB GiB"
}

# man cp: -c falls back to a real copy across filesystems, or on one without clones. So
# check that a clone is what will happen: same volume, and APFS.
APFS_CHECKED=""
assert_cloneable() {
    local src="$1" parent="$2" device
    [ "$(stat -f %d "$src")" = "$(stat -f %d "$parent")" ] || die "not on one volume, cp -c would really copy: $src"
    [ "$APFS_CHECKED" != "$parent" ] || return 0
    device="$(df -k "$parent" | awk 'NR == 2 { print $1 }')"
    case "$(mount | grep -F "$device on ")" in
        *"(apfs"*) ;;
        *) die "not APFS, cp -c would really copy: $parent" ;;
    esac
    APFS_CHECKED="$parent"
}

# The only copy in this script. Returns 1 if cp fails or a source has gone; there is no
# fallback.
clone() {
    local src="$1" dst="$2" parent
    assert_under_root "$dst"
    [ -e "$src" ] || { say "missing: $src"; return 1; }
    [ ! -e "$dst" ] || die "already exists: $dst"
    parent="$(dirname "$dst")"
    assert_cloneable "$src" "$parent"
    cp -cRp "$src" "$dst" || return 1
}

# Says which link leads out of a tree, or nothing. Each is followed a path part at a time, as the
# kernel does, and every step has to stay inside: a chain can leave through "<link>/..", which looks
# harmless until the link is followed, and a dangling link is written through like any other, so
# realpath alone won't do. A loop leads nowhere, so it's left alone.
first_link_out() {
    python3 -I - "$1" <<'PY'
import os, sys

tree = os.path.realpath(sys.argv[1])

def inside(path):
    return path == tree or path.startswith(tree + os.sep)

def leads_out(link):
    here = os.path.realpath(os.path.dirname(link))
    pending = [os.path.basename(link)]
    hops = 0
    while pending:
        part = pending.pop(0)
        if part in ("", "."):
            continue
        if part == "..":
            here = os.path.dirname(here)
        else:
            step = os.path.join(here, part)
            if os.path.islink(step):
                hops += 1
                if hops > 64:
                    return False
                target = os.readlink(step)
                if target.startswith("/"):
                    return True
                pending = target.split("/") + pending
                continue
            here = step
        if not inside(here):
            return True
    return False

for folder, folders, files in os.walk(tree):
    for name in folders + files:
        link = os.path.join(folder, name)
        if not os.path.islink(link):
            continue
        target = os.readlink(link)
        if target.startswith("/"):
            print("an absolute symlink in the copy: %s -> %s" % (link, target))
            sys.exit(0)
        if leads_out(link):
            print("a symlink out of the copy: %s -> %s" % (link, target))
            sys.exit(0)
PY
}

# A link out of a copy would let the second process write through it.
assert_no_links_out() {
    local found
    found="$(first_link_out "$1")" || die "can't check the symlinks in the copy: $1"
    [ -z "$found" ] || die "$found"
}

# Sets SQL_RESULT. Read-only, and only on copies under the root.
sql_ro() {
    assert_under_root "$1"
    SQL_RESULT="$("$SQLITE" -readonly "$1" "$2" 2>&1)"
}

# Writes go through this, and only to the run copy.
sql_run() {
    assert_under_root "$1"
    case "$1" in "$RUN"/*) ;; *) die "a write outside the run copy: '$1'" ;; esac
    SQL_RESULT="$("$SQLITE" "$1" "$2" 2>&1)"
}

# --- Capture: recovery and base ---

# What the consistency check stats: every *.sqlite and playlists-v2.0/* of the set, and any
# journal beside them. NUL-separated.
capture_files() {
    local kind="$1" profile="$2"
    case "$kind" in
        recovery)
            find "$profile" -path "$profile/waveform_cache" -prune -o -type f ! -name .DS_Store \
                \( -name '*.sqlite' -o -name '*-journal' -o -name '*-wal' -o -path "$profile/playlists-v2.0/*" \) -print0
            ;;
        base)
            find "$profile" -maxdepth 1 -type f \( -name config.sqlite -o -name metadb.sqlite \
                -o -name config.sqlite-journal -o -name config.sqlite-wal \
                -o -name metadb.sqlite-journal -o -name metadb.sqlite-wal \) -print0 || return 1
            find "$profile/library-v2.0" "$profile/playlists-v2.0" -path "$profile/playlists-v2.0/backup_*" -prune -o \
                -type f ! -name .DS_Store \
                \( -name '*.sqlite' -o -name '*-journal' -o -name '*-wal' -o -path "$profile/playlists-v2.0/*" \) -print0
            ;;
    esac
}

# "<mtime> <size> <path relative to the profile>" per file, sorted.
capture_stats() {
    local kind="$1" profile="$2"
    capture_files "$kind" "$profile" | xargs -0 stat -f '%Fm %z %N' |
        awk -v prefix="$profile/" '{ i = index($0, prefix); print substr($0, 1, i - 1) substr($0, i + length(prefix)) }' |
        sort
}

# A here-string, not a pipe: with pipefail, grep -q ending early fails the pipeline.
has_journal() {
    grep -Eq -- '-(journal|wal)$' <<< "$1"
}

clone_recovery() {
    local dest="$1" entry
    while IFS= read -r -d '' entry; do
        case "$(basename "$entry")" in waveform_cache) continue ;; esac
        clone "$entry" "$dest/$(basename "$entry")" || return 1
    done < <(find "$DAILY" -mindepth 1 -maxdepth 1 -print0)
    # Covers a launch fetches again. On a disk this full, a clone of them would pin their old blocks
    # while the store churns. A clear's old directory goes the same way.
    while IFS= read -r -d '' entry; do
        safe_rm_rf "$entry"
    done < <(find "$dest/simplaylist_layout" -mindepth 1 -maxdepth 1 \( -name art -o -name 'art.trash.*' \) -print0 2>/dev/null)
}

clone_base() {
    local dest="$1" name entry
    for name in config.sqlite metadb.sqlite UI-Layout.txt version.txt LargeFieldsConfig-v2.txt library-v2.0; do
        clone "$DAILY/$name" "$dest/$name" || return 1
    done

    mkdir -p "$dest/playlists-v2.0" || die "can't create the copy's playlists-v2.0"
    while IFS= read -r -d '' entry; do
        name="$(basename "$entry")"
        case "$name" in backup_*|.DS_Store) continue ;; esac
        clone "$entry" "$dest/playlists-v2.0/$name" || return 1
    done < <(find "$DAILY/playlists-v2.0" -mindepth 1 -maxdepth 1 -print0)

    mkdir -p "$dest/user-components" || die "can't create the copy's user-components"
    while IFS= read -r -d '' entry; do
        name="$(basename "$entry")"
        case "$ALLOWED_COMPONENTS" in
            *" $name "*)
                clone "$entry" "$dest/user-components/$name" || return 1
                continue
                ;;
        esac
        case "$EXCLUDED_COMPONENTS" in
            *" $name "*) say "component excluded: $name" ;;
            *)
                [ "$name" = foo_jl_simplaylist ] || [ "$name" = .DS_Store ] ||
                    say "component on neither list, not cloned: $name"
                ;;
        esac
    done < <(find "$DAILY/user-components" -mindepth 1 -maxdepth 1 -print0)
}

# quick_check on every copied database, and journal_mode on the two the plan names.
check_databases() {
    local profile="$1" db count=0 failed=0 name
    while IFS= read -r -d '' db; do
        sql_ro "$db" "PRAGMA quick_check;"
        count=$((count + 1))
        if [ "$SQL_RESULT" != "ok" ]; then
            say "quick_check failed: ${db#"$profile"/}: $SQL_RESULT"
            failed=1
        fi
    done < <(find "$profile" -type f -name '*.sqlite' -print0)
    for name in config.sqlite metadb.sqlite; do
        [ -f "$profile/$name" ] || { say "missing from the copy: $name"; failed=1; continue; }
        sql_ro "$profile/$name" "PRAGMA journal_mode;"
        if [ "$SQL_RESULT" != "delete" ]; then
            say "journal_mode of $name isn't delete: $SQL_RESULT"
            failed=1
        fi
    done
    say "databases checked: $count"
    [ "$failed" = 0 ]
}

# One try: stat, clone, stat again, compare, check. A failed try is retried by capture.
capture_attempt() {
    local kind="$1" dest="$2" before after copied free_before free_after
    before="$(capture_stats "$kind" "$DAILY")" || { say "capture: can't stat the daily files"; return 1; }
    if has_journal "$before"; then say "capture: a journal is beside a database"; return 1; fi

    free_before="$(free_kb)"
    mkdir -p "$dest" || die "can't create $dest"
    "clone_$kind" "$dest" || { say "capture: cp -c failed"; return 1; }
    free_after="$(free_kb)"
    if [ $((free_before - free_after)) -gt $((MAX_CLONE_GROWTH_GIB * 1024 * 1024)) ]; then
        safe_rm_rf "$dest"
        die "free space fell by over $MAX_CLONE_GROWTH_GIB GiB during the clone, so it may not be one"
    fi

    after="$(capture_stats "$kind" "$DAILY")" || { say "capture: can't stat the daily files"; return 1; }
    if has_journal "$after"; then say "capture: a journal appeared during the clone"; return 1; fi
    if [ "$before" != "$after" ]; then say "capture: a daily file changed during the clone"; return 1; fi

    copied="$(capture_stats "$kind" "$dest")" || { say "capture: can't stat the copy"; return 1; }
    if [ "$before" != "$copied" ]; then say "capture: the copy doesn't match the daily files"; return 1; fi

    assert_no_links_out "$dest"
    check_databases "$dest"
}

capture() {
    local kind="$1" dest="$2" deadline attempt=0
    assert_under_root "$dest"
    deadline=$(($(date +%s) + SETTLE_SECONDS))
    while :; do
        attempt=$((attempt + 1))
        if capture_attempt "$kind" "$dest"; then
            say "capture: consistent on attempt $attempt"
            return 0
        fi
        safe_rm_rf "$dest"
        [ "$(date +%s)" -lt "$deadline" ] || fail_exit "no-go (D22): no consistent capture in $SETTLE_SECONDS s"
        sleep "$SETTLE_SLEEP"
    done
}

remove_excluded_panels() {
    local layout="$1/UI-Layout.txt" pattern
    assert_under_root "$layout"
    assert_under_root "$layout.new"
    pattern="^[[:space:]]*($EXCLUDED_PANELS)([[:space:]]|\$)"
    grep -Ev "$pattern" "$layout" > "$layout.new"
    [ -s "$layout.new" ] || die "the layout came out empty"
    say "panels removed from the clone's layout: $(grep -Ec "$pattern" "$layout")"
    mv "$layout.new" "$layout" || die "can't replace the clone's layout"
}

cmd_recovery() {
    assert_under_root "$RECOVERY"
    assert_under_root "$RECOVERY.tmp"
    [ ! -e "$RECOVERY" ] || die "a recovery copy exists and stays until the user has reviewed: $RECOVERY"
    [ -d "$DAILY" ] || die "no daily profile: $DAILY"
    ensure_root
    safe_rm_rf "$RECOVERY.tmp"
    say "free space: $(($(free_kb) / 1024 / 1024)) GiB"
    capture recovery "$RECOVERY.tmp/foobar2000-v2"
    defaults export "$DOMAIN" "$RECOVERY.tmp/defaults.plist" || die "can't export the prefs"
    [ -s "$RECOVERY.tmp/defaults.plist" ] || die "the prefs export is empty"
    mv "$RECOVERY.tmp" "$RECOVERY" || die "can't move the recovery copy in place"
    say "free space: $(($(free_kb) / 1024 / 1024)) GiB"
    say "recovery copy: $RECOVERY"
}

cmd_base() {
    local replace=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --replace) replace=1 ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done
    assert_under_root "$BASE"
    assert_under_root "$BASE.tmp"
    [ "$replace" = 1 ] || [ ! -e "$BASE" ] || die "base exists and stays frozen; --replace to rebuild it: $BASE"
    [ -d "$DAILY" ] || die "no daily profile: $DAILY"
    ensure_root
    safe_rm_rf "$BASE.tmp"
    say "free space: $(($(free_kb) / 1024 / 1024)) GiB"
    capture base "$BASE.tmp/$PROFILE_REL"
    remove_excluded_panels "$BASE.tmp/$PROFILE_REL"
    safe_rm_rf "$BASE"
    mv "$BASE.tmp" "$BASE" || die "can't move base in place"
    say "free space: $(($(free_kb) / 1024 / 1024)) GiB"
    say "base: $BASE"
}

# --- Run copy ---

run_lock() { printf '%s\n' "$RUN/$PROFILE_REL/running"; }

# The pids that hold a profile's lock file. Only the app takes one, so only its processes are asked. By the file name alone
# lsof looks at every mount and every process, and one that doesn't answer hangs it for good (2026-12-25). With no app
# process it asks launchd, which holds none.
lock_holders() {
    local pids status
    pids="$(pgrep -x "$APP_PROCESS")"
    status=$?
    [ "$status" -le 1 ] || die "can't list the $APP_PROCESS processes"
    pids="$(printf '%s' "$pids" | tr '\n' ',')"
    lsof -nP -t -a -p "${pids:-1}" "$1" 2>/dev/null
}

assert_run_not_held() {
    local holders
    assert_under_root "$RUN"
    [ -e "$(run_lock)" ] || return 0
    holders="$(lock_holders "$(run_lock)")"
    pgrep -x "$APP_PROCESS" > /dev/null || [ $? -eq 1 ] || die "can't list the $APP_PROCESS processes"
    [ -z "$holders" ] || die "pid $holders holds the run copy's lock"
}

cmd_reset() {
    local component="$COMPONENT" build=build binary target keep_art=0 art="$RUN/$PROFILE_REL/simplaylist_layout/art" kept="$ROOT/art-store.keep"
    while [ $# -gt 0 ]; do
        case "$1" in
            --component)
                [ $# -ge 2 ] || die "--component needs a path"
                component="$2"
                case "$component" in
                    "$ROOT/components/"*.component) ;;
                    *) die "an archived build is a .component in $ROOT/components: '$component'" ;;
                esac
                assert_under_root "$component"
                build="$(basename "$component")"
                shift
                ;;
            --keep-art-store) keep_art=1 ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done
    binary="$component/Contents/MacOS/foo_jl_simplaylist"
    assert_under_root "$RUN"
    assert_under_root "$BASE"
    [ -d "$BASE/$PROFILE_REL" ] || die "no base; run: base"
    [ -f "$binary" ] || die "no probe build at $component; run ./Scripts/build_probe.sh"
    grep -q SPL_PROBE_PLAN "$binary" || die "not a probe build: $binary"
    assert_run_not_held
    ensure_root
    assert_free_floor
    assert_under_root "$kept"
    if [ "$keep_art" = 0 ]; then
        safe_rm_rf "$kept"
    elif [ -d "$art" ]; then
        assert_under_root "$art"
        safe_rm_rf "$kept"
        mv "$art" "$kept" || die "can't move the art store aside"
    elif [ -d "$kept" ]; then
        assert_under_root "$art"
        say "the art store is where a reset that failed left it: $kept"
    else
        die "--keep-art-store, and the run copy has no art store"
    fi
    safe_rm_rf "$RUN"
    clone "$BASE" "$RUN" || die "cp -c failed: $BASE"
    if [ "$keep_art" = 1 ]; then
        mkdir -p "$(dirname "$art")" || die "can't create the run copy's layout folder"
        mv "$kept" "$art" || die "can't move the art store back"
    fi
    target="$RUN/$PROFILE_REL/user-components/foo_jl_simplaylist"
    assert_under_root "$target"
    mkdir -p "$target" || die "can't create $target"
    clone "$component" "$target/foo_jl_simplaylist.component" || die "cp -c failed: $component"
    xattr -cr "$target" || die "can't clear the attributes of $target"
    # Which build the copy holds, for measure_open_path.sh --reuse-run, which resets nothing: build for the tree's, the
    # archived file's name for --component's. In the copy, outside its profile, so the next reset replaces it.
    say "$build" > "$RUN/.probe_component" || die "can't write in the run copy"
    say "run copy: $RUN"
}

# The OS's file cache is per file, and a clone is a new file with none of its pages in it, whatever was cached for the
# file it came from. So a clone of a copy a launch has read is as cold to the OS cache as reset's clone of base, and
# keeps what that launch saved: "OS-cold hit" in docs/OPEN_PATH_PROBE.md. The old copy goes once the new one is whole,
# and its cached pages with it.
cmd_reclone() {
    local next="$RUN.reclone" free_before free_after
    [ $# -eq 0 ] || die "reclone takes no options: $1"
    assert_under_root "$RUN"
    assert_under_root "$next"
    [ -d "$RUN/$PROFILE_REL" ] || die "no run copy; run: reset"
    assert_run_not_held
    ensure_root
    assert_free_floor
    # What a reclone that failed on the way left. A clone onto it would land inside it.
    safe_rm_rf "$next"
    free_before="$(free_kb)"
    if ! clone "$RUN" "$next"; then
        safe_rm_rf "$next"
        die "cp -c failed: $RUN"
    fi
    free_after="$(free_kb)"
    # A real copy would have read every file and left the new ones in the cache.
    if [ $((free_before - free_after)) -gt $((MAX_CLONE_GROWTH_GIB * 1024 * 1024)) ]; then
        safe_rm_rf "$next"
        die "free space fell by over $MAX_CLONE_GROWTH_GIB GiB during the clone, so it may not be one"
    fi
    safe_rm_rf "$RUN"
    mv "$next" "$RUN" || die "can't move the new run copy in place: $next"
    say "run copy recloned: $RUN"
}

# Key names and numbers only reach the SQL after a check of their shape.
assert_playlist_key() {
    case "$1" in
        ""|*[!A-Za-z0-9_-]*) die "a playlist key is letters, digits, '_' and '-': '$1'" ;;
    esac
}

assert_playlist_guid() {
    grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' <<< "$1" ||
        die "not a playlist GUID: '$1'"
}

# The form the panel makes its keys in. Only after assert_playlist_guid.
upper_guid() {
    printf '%s' "$1" | tr 'a-f' 'A-F'
}

assert_count() {
    case "$1" in
        ""|*[!0-9]*) die "not a count: '$1'" ;;
    esac
}

assert_offset() {
    case "$1" in
        ""|.|*[!0-9.]*|*.*.*) die "not an offset: '$1'" ;;
    esac
}

# Sets BOOKMARK_COUNT: how many volume bookmark rows a config.sqlite under the root has, or
# "unknown" if it can't say, which a run copy without the table would be.
count_volume_bookmarks() {
    sql_ro "$1" "SELECT count(*) FROM configBlobs WHERE $VOLUME_BOOKMARKS;"
    case "$SQL_RESULT" in
        ""|*[!0-9]*) BOOKMARK_COUNT="unknown" ;;
        *) BOOKMARK_COUNT="$SQL_RESULT" ;;
    esac
}

# Sets CONFIG_TABLES_THERE: which of the host's five config tables (CONFIG_TABLE_NAMES) a config.sqlite has,
# space-separated. 1 if it can't be read, or answers with a name that isn't one of them.
list_config_tables() {
    local table names=""
    CONFIG_TABLES_THERE=""
    for table in $CONFIG_TABLE_NAMES; do
        names="${names:+$names, }'$table'"
    done
    sql_ro "$1" "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ($names) ORDER BY name;" || return 1
    for table in $SQL_RESULT; do
        case " $CONFIG_TABLE_NAMES " in *" $table "*) ;; *) return 1 ;; esac
        CONFIG_TABLES_THERE="$CONFIG_TABLES_THERE $table"
    done
}

# Sets WELCOME_COUNT: the rows of WELCOME_KEY across the tables in CONFIG_TABLES_THERE, or "unknown".
count_welcome_rows() {
    local table query=""
    for table in $CONFIG_TABLES_THERE; do
        query="${query:+$query + }(SELECT count(*) FROM $table WHERE name = '$WELCOME_KEY')"
    done
    WELCOME_COUNT=0
    [ -n "$query" ] || return 0
    sql_ro "$1" "SELECT $query;"
    case "$SQL_RESULT" in
        ""|*[!0-9]*) WELCOME_COUNT="unknown" ;;
        *) WELCOME_COUNT="$SQL_RESULT" ;;
    esac
}

# --- Run copy: a component of its own, and a layout ---

# "<mtime> <size> <mode> <path relative to the tree>[ -> <link target>]" per file and link, sorted. Stat only.
component_stats() {
    local tree="$1"
    find "$tree" \( -type f -o -type l \) -print0 | xargs -0 stat -f '%Fm %z %Sp %N%SY' |
        awk -v prefix="$tree/" '{ i = index($0, prefix); print substr($0, 1, i - 1) substr($0, i + length(prefix)) }' |
        sort
}

# Before anything changes. The daily side is only listed and stat'ed here: what the bundle says is read from the copy.
check_extra_component() {
    local name="$1" src
    case "$RUN_ONLY_COMPONENTS" in
        *" $name "*) ;;
        *) die "--add-component takes only:$RUN_ONLY_COMPONENTS: '$name'" ;;
    esac
    src="$DAILY/user-components/$name"
    [ ! -L "$src" ] && [ -d "$src" ] || die "not installed in the daily profile, or not a plain folder: $src"
    [ ! -L "$src/$name.component" ] && [ -f "$src/$name.component/Contents/Info.plist" ] ||
        die "no $name.component with an Info.plist in $src"
    [ ! -e "$RUN/$PROFILE_REL/user-components/$name" ] && [ ! -L "$RUN/$PROFILE_REL/user-components/$name" ] ||
        die "$name is in the run copy already; a reset takes it out"
    assert_no_links_out "$src"
}

# Clones a checked component into the run copy, and records which build it is. A file of it that changes on the way,
# a copy that doesn't match, or a bundle that names no binary takes the copy out again and refuses.
add_extra_component() {
    local name="$1" src="$DAILY/user-components/$1" dst="$RUN/$PROFILE_REL/user-components/$1" record="$RUN/.extra_components"
    local before after copied plist version executable binary sha bytes
    assert_under_root "$dst"
    assert_under_root "$record"
    before="$(component_stats "$src")" || die "can't stat $src"
    [ -n "$before" ] || die "no files in $src"
    if ! clone "$src" "$dst"; then
        safe_rm_rf "$dst"
        die "cp -c failed: $src"
    fi
    after="$(component_stats "$src")" || { safe_rm_rf "$dst"; die "can't stat $src after the copy"; }
    if [ "$before" != "$after" ]; then
        safe_rm_rf "$dst"
        die "a file of $name changed during the copy, so the copy is gone. Try again once it has settled."
    fi
    copied="$(component_stats "$dst")"
    if [ "$before" != "$copied" ]; then
        safe_rm_rf "$dst"
        die "the copy of $name doesn't match the daily files, so it is gone"
    fi
    xattr -cr "$dst" || { safe_rm_rf "$dst"; die "can't clear the attributes of $dst"; }
    plist="$dst/$name.component/Contents/Info.plist"
    version="$(plutil -extract CFBundleShortVersionString raw -o - "$plist" 2>/dev/null)"
    executable="$(plutil -extract CFBundleExecutable raw -o - "$plist" 2>/dev/null)"
    binary="$dst/$name.component/Contents/MacOS/$executable"
    case "$version" in ""|*[!A-Za-z0-9._-]*) safe_rm_rf "$dst"; die "$name's Info.plist has no version: '$version'" ;; esac
    case "$executable" in ""|.*|*[!A-Za-z0-9._-]*) safe_rm_rf "$dst"; die "$name's Info.plist names no binary: '$executable'" ;; esac
    [ ! -L "$binary" ] && [ -f "$binary" ] || { safe_rm_rf "$dst"; die "$name has no binary: Contents/MacOS/$executable"; }
    sha="$(shasum -a 256 "$binary" | awk '{ print $1 }')"
    bytes="$(stat -f %z "$binary")"
    case "$sha" in ""|*[!0-9a-f]*) safe_rm_rf "$dst"; die "can't hash $binary" ;; esac
    say "$name version=$version sha256=$sha bytes=$bytes" >> "$record" || fail_exit "can't write $record"
    say "component added: $name version=$version sha256=$sha bytes=$bytes"
}

# The GUID base's index.txt gives a fixture, by its name on FIXTURE_NAMES, as the host prints it: upper case, no braces.
# Refuses a base without that fixture, and prints no other playlist's name.
base_fixture_guid() {
    local name="$1" index="$BASE/$PROFILE_REL/playlists-v2.0/index.txt" guid
    case ":$FIXTURE_NAMES:" in
        *":$name:"*) ;;
        *) die "not a fixture's name: '$name'" ;;
    esac
    [ -f "$index" ] || die "no base; run: base"
    guid="$(python3 -I - "$index" "$name" <<'PY'
import re, sys

with open(sys.argv[1], encoding="utf-8-sig", errors="replace", newline="") as f:
    for line in f.read().splitlines():
        match = re.fullmatch(r"([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}):(.*)", line)
        if match and match.group(2) == sys.argv[2]:
            print(match.group(1).upper())
            break
PY
)" || die "can't read base's index.txt"
    [ -n "$guid" ] || die "base has no '$name' fixture, which the layout's placeholders need: run measure_open_path.sh --fixtures"
    assert_playlist_guid "$guid"
    printf '%s\n' "$guid"
}

# A bound layout's placeholders, @F10K@ and @F50K@, given base's fixture GUIDs, in a new file under the run root,
# run/.layout.txt, which check_layout then holds as it does a template. The template stays as it is, and only that file
# reaches the run copy; the next reset takes it with the rest of the run root. Sets LAYOUT_SUBSTITUTED to it, or to the
# file itself when it has no placeholder. Refuses a base without the fixtures, a layout with any @...@ left after that, or
# one the GUIDs take over the limit. Called after every other check, so a refusal here is still before the run copy
# changes: it's written as .layout.txt.new and moved in only once every check has passed, and a refusal takes the .new
# away and leaves a .layout.txt from before as it was.
substitute_layout() {
    local file="$1" shell_coming="$2" target="$RUN/.layout.txt" fresh="$RUN/.layout.txt.new" f10k="" f50k="" message left
    LAYOUT_SUBSTITUTED="$file"
    if grep -q -e '@F10K@' -e '@F50K@' "$file"; then
        ! grep -q '@F10K@' "$file" || f10k="$(base_fixture_guid "probe 10k")" || exit "$EXIT_REFUSED"
        ! grep -q '@F50K@' "$file" || f50k="$(base_fixture_guid "probe 50k")" || exit "$EXIT_REFUSED"
        assert_under_root "$target"
        assert_under_root "$fresh"
        safe_rm_rf "$fresh"
        message="$(python3 -I - "$file" "$fresh" "$f10k" "$f50k" "$MAX_LAYOUT_BYTES" <<'PY' 2>&1
import os, sys

source, target, f10k, f50k, limit = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5])
with open(source, "rb") as f:
    data = f.read(limit + 1)
if f10k:
    data = data.replace(b"@F10K@", f10k.encode("ascii"))
if f50k:
    data = data.replace(b"@F50K@", f50k.encode("ascii"))
if len(data) > limit:
    sys.exit("with the GUIDs in, the layout is %d bytes, over %d" % (len(data), limit))
fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
try:
    os.write(fd, data)
finally:
    os.close(fd)
PY
)" || { safe_rm_rf "$fresh"; die "can't fill in the layout's placeholders: $message"; }
        LAYOUT_SUBSTITUTED="$fresh"
    fi
    if grep -Eq '@[A-Za-z0-9_]+@' "$LAYOUT_SUBSTITUTED"; then
        left="$(grep -Eo '@[A-Za-z0-9_]+@' "$LAYOUT_SUBSTITUTED" | sort -u | tr '\n' ' ')"
        [ "$LAYOUT_SUBSTITUTED" = "$file" ] || safe_rm_rf "$LAYOUT_SUBSTITUTED"
        die "the layout has a placeholder left that this script doesn't fill in: $left"
    fi
    [ "$LAYOUT_SUBSTITUTED" != "$file" ] || return 0
    if ! (check_layout "$LAYOUT_SUBSTITUTED" "$shell_coming"); then
        safe_rm_rf "$LAYOUT_SUBSTITUTED"
        exit "$EXIT_REFUSED"
    fi
    mv "$fresh" "$target" || { safe_rm_rf "$fresh"; fail_exit "can't move the filled-in layout in place"; }
    LAYOUT_SUBSTITUTED="$target"
    say "layout placeholders filled in from base's fixtures: $(basename "$file")"
}

# Before anything changes. shell_coming is 1 when this call adds foo_jl_shell.
check_layout() {
    local file="$1" shell_coming="$2" size
    [ ! -L "$file" ] && [ -f "$file" ] && [ -r "$file" ] || die "--layout takes a plain file: '$file'"
    size="$(stat -f %z "$file")" || die "can't stat the layout: $file"
    [ "$size" -gt 0 ] || die "the layout is empty: $file"
    [ "$size" -le "$MAX_LAYOUT_BYTES" ] || die "the layout is $size bytes, over $MAX_LAYOUT_BYTES: $file"
    if grep -Eq -- "$EXCLUDED_PANELS" "$file"; then
        die "the layout names a panel base takes out ($EXCLUDED_PANELS): $file"
    fi
    if grep -Eq -- '(^|[^A-Za-z0-9_])jl_shell([^A-Za-z0-9_]|$)' "$file" && [ "$shell_coming" != 1 ] &&
        [ ! -d "$RUN/$PROFILE_REL/user-components/foo_jl_shell" ]; then
        die "the layout names jl_shell, and the run copy has no foo_jl_shell: add it with --add-component foo_jl_shell"
    fi
}

# The layout in one write(2), to a new file that then replaces the run copy's.
write_in_one() {
    python3 -I - "$1" "$2" "$MAX_LAYOUT_BYTES" <<'PY'
import os, sys

source, target, limit = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(source, "rb") as f:
    data = f.read(limit + 1)
if not data or len(data) > limit:
    sys.exit("the layout is %d bytes now" % len(data))
fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
try:
    written = os.write(fd, data)
finally:
    os.close(fd)
if written != len(data):
    sys.exit("one write took %d of %d bytes" % (written, len(data)))
PY
}

# file is what goes in; named, what the line says it is (the template, for a layout with its placeholders filled in).
write_layout() {
    local file="$1" named="${2:-$1}" target="$RUN/$PROFILE_REL/UI-Layout.txt" message
    assert_under_root "$target"
    assert_under_root "$target.new"
    safe_rm_rf "$target.new"
    message="$(write_in_one "$file" "$target.new" 2>&1)" || { safe_rm_rf "$target.new"; fail_exit "can't write the layout: $message"; }
    mv "$target.new" "$target" || fail_exit "can't move the layout in place"
    cmp -s "$file" "$target" || fail_exit "the run copy's UI-Layout.txt doesn't read back as $file"
    say "layout written: $(basename "$named"), $(stat -f %z "$target") bytes, read back"
}

# With the process down. Whole or not at all, read back after. A failure means what the design
# took for the host's tables isn't so, and no launch should follow it. Every refusal comes before the first change.
cmd_prepare_run() {
    local db="$RUN/$PROFILE_REL/config.sqlite" sql="" active="" count=0 key index offset cut=0 taken=0 no_art=0 no_layouts=0 layout layouts_gone=0
    local layout_file="" layout_in="" adds=" " name shell_coming=0 unanswered=0 welcome_taken=0 table
    local seed_switch="" seed_legacy="" seed_key seed_value
    local -a checks=()
    assert_under_root "$RUN"
    assert_under_root "$db"
    [ -f "$db" ] || die "no run copy; run: reset"
    assert_run_not_held
    [ ! -e "$db-journal" ] || die "a journal beside the run copy's config.sqlite"
    while [ $# -gt 0 ]; do
        case "$1" in
            --active)
                [ $# -ge 2 ] || die "--active needs an index"
                assert_count "$2"
                active="$2"
                sql="$sql UPDATE configInts SET value=$2 WHERE name='core.activePlaylistIndex';"
                shift
                ;;
            --anchor|--v1-anchor)
                [ $# -ge 4 ] || die "$1 needs a key, an index and an offset"
                index="$3"; offset="$4"
                if [ "$1" = --anchor ]; then
                    assert_playlist_guid "$2"
                    key="foo_simplaylist_mac.scroll_anchor.g.$(upper_guid "$2")"
                else
                    assert_playlist_key "$2"
                    key="foo_simplaylist_mac.scroll_anchor.$2"
                fi
                assert_count "$index"
                assert_offset "$offset"
                sql="$sql DELETE FROM configStrings WHERE name='$key';"
                sql="$sql INSERT INTO configStrings(name, value) VALUES('$key', '{\"index\":$index,\"offset\":$offset}');"
                checks+=("$key={\"index\":$index,\"offset\":$offset}")
                shift 3
                ;;
            --no-anchor|--no-v1-anchor)
                [ $# -ge 2 ] || die "$1 needs a key"
                if [ "$1" = --no-anchor ]; then
                    assert_playlist_guid "$2"
                    key="foo_simplaylist_mac.scroll_anchor.g.$(upper_guid "$2")"
                else
                    assert_playlist_key "$2"
                    key="foo_simplaylist_mac.scroll_anchor.$2"
                fi
                sql="$sql DELETE FROM configStrings WHERE name='$key';"
                checks+=("$key=")
                shift
                ;;
            --no-volume-bookmarks)
                cut=1
                sql="$sql DELETE FROM configBlobs WHERE $VOLUME_BOOKMARKS;"
                ;;
            --no-art-store) no_art=1 ;;
            --unanswered) unanswered=1 ;;
            --seed-browsing|--seed-legacy-browsing)
                [ $# -ge 2 ] || die "$1 needs a whole number"
                case "$2" in
                    0|[1-9]|[1-9][0-9]|[1-9][0-9][0-9]|[1-9][0-9][0-9][0-9]|-[1-9]) ;;
                    *) die "$1 takes a whole number from -9 to 9999: '$2'" ;;
                esac
                if [ "$1" = --seed-browsing ]; then
                    [ -z "$seed_switch" ] || die "one --seed-browsing"
                    seed_switch="$2"
                    seed_key="$BROWSING_SWITCH_KEY"
                else
                    [ -z "$seed_legacy" ] || die "one --seed-legacy-browsing"
                    seed_legacy="$2"
                    seed_key="$BROWSING_LEGACY_KEY"
                fi
                sql="$sql DELETE FROM configInts WHERE name='$seed_key'; INSERT INTO configInts(name, value) VALUES('$seed_key', $2);"
                shift
                ;;
            --no-layouts) no_layouts=1 ;;
            --add-component)
                [ $# -ge 2 ] || die "--add-component needs a component name"
                case "$adds" in *" $2 "*) die "--add-component $2 twice" ;; esac
                check_extra_component "$2"
                adds="$adds$2 "
                shift
                ;;
            --layout)
                [ $# -ge 2 ] || die "--layout needs a file"
                [ -z "$layout_file" ] || die "one --layout"
                layout_file="$2"
                shift
                ;;
            *) die "unknown option: $1" ;;
        esac
        count=$((count + 1))
        shift
    done
    [ "$count" -gt 0 ] || die "nothing to do"
    if [ -n "$layout_file" ]; then
        case "$adds" in *" foo_jl_shell "*) shell_coming=1 ;; esac
        check_layout "$layout_file" "$shell_coming"
    fi

    if [ "$cut" = 1 ]; then
        # A second launch on a copy has none left, so it's base that says there was something to
        # take out. With none there, a cut would measure a normal run under a cut label.
        count_volume_bookmarks "$BASE/$PROFILE_REL/config.sqlite"
        case "$BOOKMARK_COUNT" in
            0|unknown) fail_exit "base has no volume bookmark rows to take out ($BOOKMARK_COUNT), so a cut would change nothing" ;;
        esac
        count_volume_bookmarks "$db"
        taken="$BOOKMARK_COUNT"
    fi

    # L4: the welcome sheet's answer comes out of every config table the run copy has, in the edit's one transaction, and
    # reads back as gone. Only the run copy: sql_run refuses any other file. Base keeps whatever it has.
    if [ "$unanswered" = 1 ]; then
        list_config_tables "$db" || fail_exit "can't tell which config tables the run copy has: $SQL_RESULT"
        [ -n "$CONFIG_TABLES_THERE" ] || fail_exit "the run copy's config.sqlite has none of the host's config tables"
        count_welcome_rows "$db"
        [ "$WELCOME_COUNT" != unknown ] || fail_exit "can't count the run copy's welcome_seen rows: $SQL_RESULT"
        welcome_taken="$WELCOME_COUNT"
        for table in $CONFIG_TABLES_THERE; do
            sql="$sql DELETE FROM $table WHERE name='$WELCOME_KEY';"
        done
    fi

    # The last check: a bound layout's placeholders filled in, in a file of the run root's (Bound panels).
    if [ -n "$layout_file" ]; then
        substitute_layout "$layout_file" "$shell_coming"
        layout_in="$LAYOUT_SUBSTITUTED"
    fi

    # The first changes. A refusal on the way takes its own copy out, so it still leaves nothing done.
    for name in $adds; do
        add_extra_component "$name"
    done
    [ -z "$layout_file" ] || write_layout "$layout_in" "$layout_file"
    if [ "$no_art" = 1 ]; then
        safe_rm_rf "$RUN/$PROFILE_REL/simplaylist_layout/art"
    fi
    # Only what's directly in there and a plain file: the art store and what a clear left are folders.
    if [ "$no_layouts" = 1 ]; then
        while IFS= read -r -d '' layout; do
            safe_rm_rf "$layout"
            layouts_gone=$((layouts_gone + 1))
        done < <(find "$RUN/$PROFILE_REL/simplaylist_layout" -mindepth 1 -maxdepth 1 -type f -print0 2>/dev/null)
        say "layout files taken out: $layouts_gone"
    fi
    # The host's library scans its watched folders by their own file:// paths, which no bookmark gates. A
    # folder that leads to the mount would still be opened there at launch, so a cut has none.
    if [ "$cut" = 1 ]; then
        safe_rm_rf "$RUN/$PROFILE_REL/library-v2.0/folders"
    fi
    if [ -n "$sql" ]; then
        sql_run "$db" "BEGIN; $sql COMMIT;" || fail_exit "the edit failed: $SQL_RESULT"
        [ -z "$SQL_RESULT" ] || fail_exit "the edit said: $SQL_RESULT"
    fi
    if [ -n "$active" ]; then
        sql_ro "$db" "SELECT value FROM configInts WHERE name='core.activePlaylistIndex';"
        [ "$SQL_RESULT" = "$active" ] || fail_exit "core.activePlaylistIndex reads '$SQL_RESULT' after setting $active"
    fi
    for key in ${checks[@]+"${checks[@]}"}; do
        sql_ro "$db" "SELECT value FROM configStrings WHERE name='${key%%=*}';"
        [ "$SQL_RESULT" = "${key#*=}" ] || fail_exit "${key%%=*} reads something else after the edit"
    done
    if [ "$cut" = 1 ]; then
        count_volume_bookmarks "$db"
        [ "$BOOKMARK_COUNT" = 0 ] || fail_exit "$BOOKMARK_COUNT volume bookmark rows after taking them out"
        say "volume bookmarks taken out: $taken"
    fi
    if [ "$unanswered" = 1 ]; then
        count_welcome_rows "$db"
        [ "$WELCOME_COUNT" = 0 ] || fail_exit "welcome_seen reads $WELCOME_COUNT rows after taking it out"
        say "welcome_seen taken out: $welcome_taken rows, so the welcome sheet is unanswered in the run copy"
    fi
    for seed_key in "$BROWSING_SWITCH_KEY" "$BROWSING_LEGACY_KEY"; do
        if [ "$seed_key" = "$BROWSING_SWITCH_KEY" ]; then seed_value="$seed_switch"; else seed_value="$seed_legacy"; fi
        [ -n "$seed_value" ] || continue
        sql_ro "$db" "SELECT value FROM configInts WHERE name='$seed_key';"
        [ "$SQL_RESULT" = "$seed_value" ] || fail_exit "$seed_key reads '$SQL_RESULT' after seeding $seed_value"
        say "$seed_key seeded: $seed_value in configInts, read back"
    done
    say "run copy prepared: $count edits"
}

# Fixture lines of the run copy's index.txt, one "<guid>" per line, if it is base's index plus
# the fixtures and nothing else. Prints no other playlist's name.
fixture_guids() {
    python3 -I - "$1" "$2" "$FIXTURE_NAMES" <<'PY'
import re, sys

def lines(path):
    with open(path, encoding="utf-8-sig", newline="") as f:
        return [line for line in f.read().splitlines() if line]

base, run, names = lines(sys.argv[1]), lines(sys.argv[2]), sys.argv[3].split(":")
if run[:len(base)] != base:
    sys.exit("the run copy's playlists aren't base's, in base's order")
added = run[len(base):]
wanted = {}
for line in added:
    match = re.fullmatch(r"([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}):(.*)", line)
    if not match or match.group(2) not in names or match.group(2) in wanted:
        sys.exit("the run copy has %d new playlists, and not just the fixtures" % len(added))
    wanted[match.group(2)] = match.group(1)
if set(wanted) != set(names):
    sys.exit("the run copy has %d of the %d fixtures" % (len(wanted), len(names)))
print("\n".join(wanted[name] for name in names))
PY
}

cmd_promote_fixtures() {
    local run_lists="$RUN/$PROFILE_REL/playlists-v2.0" base_lists="$BASE/$PROFILE_REL/playlists-v2.0"
    local guids guid name file
    assert_under_root "$RUN"
    assert_under_root "$BASE"
    assert_under_root "$base_lists/index.txt.new"
    [ -f "$run_lists/index.txt" ] || die "no run copy; run: reset"
    [ -f "$base_lists/index.txt" ] || die "no base; run: base"
    assert_run_not_held
    if base_has_fixtures; then die "base already has the fixtures"; fi
    guids="$(fixture_guids "$base_lists/index.txt" "$run_lists/index.txt" 2>&1)" || die "not promoted: $guids"

    for guid in $guids; do
        [ -f "$run_lists/playlist-$guid.fplite" ] || die "the run copy has no playlist file for $guid"
        [ ! -e "$run_lists/playlist-$guid-props.sqlite-journal" ] || die "a journal beside $guid's props"
    done
    for guid in $guids; do
        for name in "playlist-$guid.fplite" "playlist-$guid-props.sqlite"; do
            file="$base_lists/$name"
            assert_under_root "$file"
            [ -e "$run_lists/$name" ] || continue
            [ ! -e "$file" ] || safe_rm_rf "$file"  # base's index doesn't name it, so it's left from a failed try
            clone "$run_lists/$name" "$file" || die "cp -c failed: $name"
            case "$name" in
                *.sqlite)
                    sql_ro "$file" "PRAGMA quick_check;"
                    [ "$SQL_RESULT" = "ok" ] || fail_exit "quick_check failed on the fixture's props: $SQL_RESULT"
                    ;;
            esac
        done
    done
    [ ! -e "$base_lists/index.txt.new" ] || safe_rm_rf "$base_lists/index.txt.new"
    clone "$run_lists/index.txt" "$base_lists/index.txt.new" || die "cp -c failed: index.txt"
    mv "$base_lists/index.txt.new" "$base_lists/index.txt" || die "can't replace base's index.txt"
    say "fixtures in base: $(printf '%s\n' "$guids" | grep -c .)"
}

base_has_fixtures() {
    local name index="$BASE/$PROFILE_REL/playlists-v2.0/index.txt" names="$FIXTURE_NAMES"
    [ -f "$index" ] || return 1
    while [ -n "$names" ]; do
        name="${names%%:*}"
        grep -Eq ":$name"$'\r?$' "$index" || return 1
        case "$names" in *:*) names="${names#*:}" ;; *) names="" ;; esac
    done
    return 0
}

# --- Per launch: manifest and prefs ---

assert_not_launched() {
    [ ! -e "$OUT/launch.pid" ] || die "$OUT already has a launch; use a new name"
}

manifest_snapshot() {
    local name
    {
        find "$DAILY/playlists-v2.0" "$DAILY/user-components" -type f ! -name .DS_Store -print0 || return 1
        # P9-9: the shell trial's folder, if one ever appears in the daily profile: the folder itself and all in it, so a
        # trial that reached the daily profile would show as a change, the folder's coming included.
        [ ! -e "$DAILY/simplaylist_shell" ] || find "$DAILY/simplaylist_shell" ! -name .DS_Store -print0 || return 1
        for name in UI-Layout.txt version.txt foo_plorg.yaml; do
            [ ! -e "$DAILY/$name" ] || printf '%s\0' "$DAILY/$name"
        done
    } | xargs -0 stat -f '%Fm %z %N' | sort -k3 > "$1"
}

cmd_manifest_before() {
    set_out "${1:-}"
    assert_not_launched
    manifest_snapshot "$OUT/manifest-before.txt" || die "can't stat the daily files"
    [ -s "$OUT/manifest-before.txt" ] || die "the manifest is empty"
    say "manifest: $(wc -l < "$OUT/manifest-before.txt" | tr -d ' ') files"
}

user_idle_seconds() {
    ioreg -c IOHIDSystem -d 4 2>/dev/null | awk -F'= ' '/HIDIdleTime/ { print int($2 / 1000000000); exit }'
}

# Sets MANIFEST_CHANGED. Saves the diff either way.
manifest_compare() {
    [ -f "$OUT/manifest-before.txt" ] || die "no manifest-before in $OUT"
    manifest_snapshot "$OUT/manifest-after.txt" || die "can't stat the daily files"
    if diff "$OUT/manifest-before.txt" "$OUT/manifest-after.txt" > "$OUT/manifest-diff.txt"; then
        MANIFEST_CHANGED=0
        say "clean" > "$OUT/manifest-diff.status"
    else
        MANIFEST_CHANGED=1
        say "changed" > "$OUT/manifest-diff.status"
    fi
}

cmd_manifest_diff() {
    set_out "${1:-}"
    manifest_compare
    if [ "$MANIFEST_CHANGED" = 0 ]; then
        say "manifest: no change"
        return 0
    fi
    cat "$OUT/manifest-diff.txt"
    say "STOP or repeat: daily files changed during the launch. The user was idle for $(user_idle_seconds) s."
    say "Idle daily instance: a stop. Possibly in use: log it and repeat the launch once; a second change is a stop."
    exit "$EXIT_STOP"
}

# --- Per launch: the profile census (W1) ---

# SimPlaylist's own config keys, which the census prints by name (Z1, p8-design P8-12), without the foo_simplaylist_mac.
# prefix: every key core/simplaylist/ConfigKeys.h names, in its order (Tests/probe_report_check.py holds the two to the same
# set), but welcome_seen, then schema (ConfigAnchorStore.cpp), welcome_seen (the welcome sheet's, which ConfigKeys.h
# names from Z5; kept where Z1 put it, so the census lines keep their order), and the two retired keys 1.6.x left behind
# and nothing reads (subgroup_height, active_preset_index), so that the "other" family is only keys nobody names; then
# the flag of the preset added once (P11-2), then album colors (P13 S1), then the search engine (U1-3), then the two kind
# styles (display-profiles design A.2), then the split of Local (U3-1 P6), then the search mode (S43), then Rows' columns
# (K3), then the click on a link (S47), last, so the lines before them keep their order too.
readonly SPL_CENSUS_KEYS="group_presets group_presets.corrupt columns custom_columns columns.pre_ids columns.corrupt
    custom_columns.corrupt group_column_width album_art_size now_playing_shading header_display_style
    show_first_subgroup_header dim_parentheses hide_single_subgroup display_size column_header_size header_accent_color
    glass_background group_header_spacing inline_album_spacing display_style rows_group_headers grid_tile_size
    debug_rendering drag_to_finder_move queue_display_style doubleclick_preserves_queue keep_playing_playlist
    sort_library_selection library_selection_sort_pattern show_group_duration finder_open_behavior
    finder_open_target_playlist last_sort_pattern
    schema welcome_seen subgroup_height active_preset_index preset_album_artist_added album_colors search_engine
    linked_display_style search_display_style search_split_local search_mode rows_columns rows_columns.corrupt
    link_click radio_display_style"

# What the run copy's profile holds that a write by SimPlaylist would change, as hashes and counts with no name: index.txt's
# GUIDs, each playlist's props file, the config's jl.browsing.* rows and SimPlaylist's own keys (Z1) ("Census" in
# docs/OPEN_PATH_PROBE.md), and which playlist is active at launch, from base's index.txt and config.sqlite (W2d). It only
# reads: every database through SQLite's read-only URI, which writes no journal and makes no file, and no file that's a link
# or has a journal beside it is opened. Names are read only to tell the fixtures, the probe's own, from the rest, and to sort
# SimPlaylist's keys into the fixed names and the families; only the fixed names are printed.
census_of() {
    python3 -I - "$1" "$FIXTURE_NAMES" "$2" "$BASE/$PROFILE_REL" "$SPL_CENSUS_KEYS" <<'PY'
import hashlib, os, re, sqlite3, sys, urllib.parse

profile, fixture_names, when, base = sys.argv[1], set(sys.argv[2].split(":")), sys.argv[3], sys.argv[4]
spl_names = sys.argv[5].split()
lists = os.path.join(profile, "playlists-v2.0")
GUID = r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
LINE = re.compile(r"(%s):(.*)" % GUID)
PLAYLIST_FILE = re.compile(r"playlist-(%s)(-props\.sqlite|\.fplite)" % GUID)
JOURNALS = ("-journal", "-wal", "-shm")
CONFIG_TABLES = ("configInts", "configStrings", "configBlobs", "configReals", "config")
BROWSING = "jl.browsing."
SPL = "foo_simplaylist_mac."
# The suite keys of jl.browsing. the census prints by name (shared/JLPlayRouterCore.h), without the prefix; any other is in
# jl's other family.
JL_NAMES = ("enabled", "owner.browser", "owner.nowplaying", "owner.copies")
# SimPlaylist's per-playlist families, by the start of the key without SPL: the scroll anchors by playlist GUID, the v1
# anchors by sanitized playlist name, and 1.6.x's group cache by the same. A key in none, and not a fixed name, is "other".
SPL_FAMILIES = (("anchors", "scroll_anchor.g."), ("v1anchors", "scroll_anchor."), ("v1cache", "group_cache."))
ACTIVE_KEY = "core.activePlaylistIndex"
UNREAD = dict(dump="-", props="-", keys="-", nkeys="-", markers="-", rest="-", size="-", mtime="-")


def sha(text):
    return hashlib.sha256(text.encode("utf-8", "backslashreplace")).hexdigest()


NOTHING = sha("")


# FNV-1a, 64 bits, over the GUID as the host prints it, upper case with no braces: the probe's census_pl gh= is the same.
def guid_hash(guid):
    value = 0xcbf29ce484222325
    for byte in guid.encode("ascii"):
        value = ((value ^ byte) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return "%016x" % value


def plain_file(path):
    return not os.path.islink(path) and os.path.isfile(path)


def journal_beside(path):
    return any(os.path.lexists(path + suffix) for suffix in JOURNALS)


def open_ro(path):
    return sqlite3.connect("file:%s?mode=ro" % urllib.parse.quote(os.path.abspath(path)), uri=True)


def quoted(name):
    return '"%s"' % name.replace('"', '""')


def rows_text(db, table):
    return "\n".join(sorted(repr(tuple(row)) for row in db.execute("SELECT * FROM %s" % quoted(table))))


# The file's tables, each sorted: dump is all of it; props the props table's rows, keys their first column (the property
# GUIDs); markers the markers table; rest the schema and every other table. sqlite_master without rootpage, which a file
# written again with the same rows can change. No props file has the hashes of empty tables, dump and rest none.
def props_census(path):
    if not os.path.lexists(path):
        return dict(dump="none", props=NOTHING, keys=NOTHING, nkeys=0, markers=NOTHING, rest="none", size="-", mtime="-")
    if not plain_file(path):
        return dict(UNREAD, dump="error")
    if journal_beside(path):
        return dict(UNREAD, dump="journal")
    try:
        info = os.stat(path)
        db = open_ro(path)
        try:
            schema = db.execute("SELECT type, name, tbl_name, sql FROM sqlite_master").fetchall()
            schema_text = "\n".join(sorted(repr(tuple(row)) for row in schema))
            tables = sorted(name for kind, name, _, _ in schema if kind == "table")
            texts = {table: rows_text(db, table) for table in tables}
            keys = []
            if "props" in texts:
                columns = [column[1] for column in db.execute("PRAGMA table_info(props)")]
                column = "key" if "key" in columns else columns[0]
                keys = sorted(repr(row[0]) for row in db.execute("SELECT %s FROM props" % quoted(column)))
        finally:
            db.close()
    except (OSError, sqlite3.Error, IndexError):
        return dict(UNREAD, dump="error")

    def part(names):
        return sha(schema_text + "".join("\ntable %s\n%s" % (name, texts[name]) for name in names))

    return dict(dump=part(tables), props=sha(texts.get("props", "")), keys=sha("\n".join(keys)), nkeys=len(keys),
                markers=sha(texts.get("markers", "")), rest=part([t for t in tables if t not in ("props", "markers")]),
                size=info.st_size, mtime=info.st_mtime_ns)


# K11: the playlist file itself, the tracks in it, as the sha256 of its bytes: none with no file, error for one that's a link
# or can't be read. Read as bytes, and nothing of it is written. The report holds it for the playlists the launch's plan
# doesn't name.
def content_census(path):
    if not os.path.lexists(path):
        return "none"
    if not plain_file(path):
        return "error"
    digest = hashlib.sha256()
    try:
        with open(path, "rb") as f:
            for block in iter(lambda: f.read(1 << 20), b""):
                digest.update(block)
    except OSError:
        return "error"
    return digest.hexdigest()


# An index.txt's GUIDs in its order, upper case, the fixtures' among them, and how many lines aren't a GUID and a name; None
# for no plain file.
def read_index(path):
    guids, fixtures, bad = [], set(), 0
    if not plain_file(path):
        return None
    with open(path, encoding="utf-8-sig", errors="replace", newline="") as f:
        for line in f.read().splitlines():
            if not line:
                continue
            match = LINE.fullmatch(line)
            if not match:
                bad += 1
                continue
            guid = match.group(1).upper()
            guids.append(guid)
            if match.group(2) in fixture_names:
                fixtures.add(guid)
    return guids, fixtures, bad


# A config.sqlite's core.activePlaylistIndex, and None with why not: unread (not a plain file, a journal beside it, or SQLite
# couldn't) or no_row.
def saved_index(path):
    if not plain_file(path) or journal_beside(path):
        return None, "unread"
    try:
        db = open_ro(path)
        try:
            present = {row[0].lower(): row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
            row = None
            if "configints" in present:
                row = db.execute("SELECT value FROM %s WHERE name = ?" % quoted(present["configints"]), (ACTIVE_KEY,)).fetchone()
        finally:
            db.close()
    except sqlite3.Error:
        return None, "unread"
    if row is None or not isinstance(row[0], int):
        return None, "no_row"
    return row[0], None


listed_now = read_index(os.path.join(lists, "index.txt"))
if listed_now is None:
    sys.exit("no index.txt to read, or not a plain file")
guids, fixtures, bad = listed_now

print("census version=5 when=%s" % when)
print("index guids=%d set=%s order=%s bad_lines=%d duplicates=%d"
      % (len(guids), sha("\n".join(sorted(guids))), sha("\n".join(guids)), bad, len(guids) - len(set(guids))))
for number, guid in enumerate(guids):
    fields = props_census(os.path.join(lists, "playlist-%s-props.sqlite" % guid))
    print("pl i=%d gh=%s fixture=%d dump=%s props=%s keys=%s nkeys=%s markers=%s rest=%s size=%s mtime=%s content=%s"
          % (number, guid_hash(guid), 1 if guid in fixtures else 0, fields["dump"], fields["props"], fields["keys"],
             fields["nkeys"], fields["markers"], fields["rest"], fields["size"], fields["mtime"],
             content_census(os.path.join(lists, "playlist-%s.fplite" % guid))))

listed = set(guids)
orphans = []
for name in sorted(os.listdir(lists)):
    match = PLAYLIST_FILE.fullmatch(name)
    if match and match.group(1).upper() not in listed:
        orphans.append(match.group(1).upper() + match.group(2))
print("orphans count=%d set=%s" % (len(orphans), sha("\n".join(orphans))))

config_path = os.path.join(profile, "config.sqlite")
counts = dict.fromkeys(CONFIG_TABLES, "-")
total = "-"
# Z1: SimPlaylist's rows and the jl.browsing rows, as (name without its prefix, table, value), from the same read.
spl_rows, jl_rows = [], []
if not plain_file(config_path):
    total = "error"
elif journal_beside(config_path):
    total = "journal"
else:
    try:
        db = open_ro(config_path)
        try:
            present = {row[0].lower(): row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
            total = 0
            for table in CONFIG_TABLES:
                if table.lower() not in present:
                    continue
                counts[table] = db.execute("SELECT count(*) FROM %s WHERE substr(name, 1, %d) = ?"
                                           % (quoted(present[table.lower()]), len(BROWSING)), (BROWSING,)).fetchone()[0]
                total += counts[table]
                for prefix, into in ((SPL, spl_rows), (BROWSING, jl_rows)):
                    for name, value in db.execute("SELECT name, value FROM %s WHERE substr(name, 1, %d) = ?"
                                                  % (quoted(present[table.lower()]), len(prefix)), (prefix,)):
                        if isinstance(name, str):
                            into.append((name[len(prefix):], table, value))
        finally:
            db.close()
    except sqlite3.Error:
        total = "error"
        spl_rows, jl_rows = [], []
print("config jl_browsing=%s %s" % (total, " ".join("%s=%s" % (table, counts[table]) for table in CONFIG_TABLES)))


# Z1: a fixed name's rows as table=, the tables it's in (none: -), and vh=, the sha256 of its rows, each its table and value
# (repr) and sorted (none: "none"). A family's as count= (names), set= (the sha256 of the sorted names) and values= (of the
# sorted rows, each its name, table and value): never a name, as a family's are playlist GUIDs and names.
def fixed_line(word, name, rows):
    mine = sorted("%s\t%r" % (table, value) for key, table, value in rows if key == name)
    tables = sorted({line.split("\t", 1)[0] for line in mine})
    return "%s key=%s table=%s vh=%s" % (word, name, ",".join(tables) or "-", sha("\n".join(mine)) if mine else "none")


def family_line(word, family, rows):
    names = sorted({key for key, _, _ in rows})
    return "%s family=%s count=%d set=%s values=%s" % (
        word, family, len(names), sha("\n".join(names)), sha("\n".join(sorted("%s\t%s\t%r" % row for row in rows))))


def spl_family(key):
    if key in spl_names:
        return None
    for family, start in SPL_FAMILIES:
        if key.startswith(start):
            return family
    return "other"


# Only from a config.sqlite that could be read: with none, the config line says why and the report reads these as unread.
if isinstance(total, int):
    for name in spl_names:
        print(fixed_line("spl", name, spl_rows))
    for family in [family for family, _ in SPL_FAMILIES] + ["other"]:
        print(family_line("spl", family, [row for row in spl_rows if spl_family(row[0]) == family]))
    for name in JL_NAMES:
        print(fixed_line("jl", name, jl_rows))
    print(family_line("jl", "other", [row for row in jl_rows if row[0] not in JL_NAMES]))


# W2d: the playlist active at launch, whose focus marker and playlist file the host saves at quit (K1). The host goes back
# at launch to the playlist it remembers, by identity (D46), and in every K1 control that was base's: the playlist at the
# index base's config.sqlite holds, whatever the run copy's config.sqlite held by then, prepare-run --active's seed or what
# the host saved there at a launch before on the same copy (styles' second and third launches). So: base's
# core.activePlaylistIndex, the GUID on that line of base's index.txt, and its position in the run copy's (from=base); base=
# and config= are the index each config.sqlite holds. With any of it not sure, gh=- and from= says why, which the report
# reads as unknown.
base_saved, problem = saved_index(os.path.join(base, "config.sqlite"))
run_saved, _ = saved_index(config_path)
index, gh, source = "-", "-", "base"
if problem:
    source = "base_unread" if problem == "unread" else problem
else:
    try:
        listed_base = read_index(os.path.join(base, "playlists-v2.0", "index.txt"))
    except OSError:
        listed_base = None
    if listed_base is None:
        source = "base_unread"
    elif listed_base[2] or len(listed_base[0]) != len(set(listed_base[0])) or bad or len(guids) != len(set(guids)):
        source = "bad_index"
    elif not 0 <= base_saved < len(listed_base[0]):
        source = "out_of_range"
    elif listed_base[0][base_saved] not in guids:
        source = "not_listed"
    else:
        index = guids.index(listed_base[0][base_saved])
        gh = guid_hash(guids[index])
print("active index=%s gh=%s from=%s base=%s config=%s"
      % (index, gh, source, "-" if base_saved is None else base_saved, "-" if run_saved is None else run_saved))


# P9-9 (census version 5): the copy's UI-Layout.txt and the shell trial's folder (Core/ShellTrialFiles.h), each file by the
# sha256 of its bytes and its size, never its text: none with no file, error for a link, not a plain file, or unreadable. The
# folder: none, present (with how many entries it has, a temp file left over included) or error (a link, or not a folder).
def file_census(path):
    if not os.path.lexists(path):
        return "none", "-"
    if not plain_file(path):
        return "error", "-"
    digest, size = hashlib.sha256(), 0
    try:
        with open(path, "rb") as f:
            for block in iter(lambda: f.read(1 << 20), b""):
                digest.update(block)
                size += len(block)
    except OSError:
        return "error", "-"
    return digest.hexdigest(), size


print("layout vh=%s bytes=%s" % file_census(os.path.join(profile, "UI-Layout.txt")))
trial_folder = os.path.join(profile, "simplaylist_shell")
if not os.path.lexists(trial_folder):
    folder_state, entries = "none", "-"
elif os.path.islink(trial_folder) or not os.path.isdir(trial_folder):
    folder_state, entries = "error", "-"
else:
    try:
        folder_state, entries = "present", len(os.listdir(trial_folder))
    except OSError:
        folder_state, entries = "error", "-"
print("shell_trial folder=%s entries=%s" % (folder_state, entries))
for word, name in (("saved", "UI-Layout.saved.txt"), ("state", "state.txt"), ("edited", "UI-Layout.shell-edited.txt")):
    if folder_state == "present":
        found = file_census(os.path.join(trial_folder, name))
    else:
        found = (folder_state, "-")
    print("shell_trial file=%s vh=%s bytes=%s" % ((word,) + found))
PY
}

# Before a launch, after prepare-run, and after it once its process is down: census-before.txt and census-after.txt in its
# out folder. probe_report.py holds the two against each other, with what the probe read in process at the plan's end.
cmd_census() {
    local when="${2:-}" profile="$RUN/$PROFILE_REL" target pid message
    [ $# -le 2 ] || die "census takes a run name and before or after"
    case "$when" in
        before|after) ;;
        *) die "census takes before or after: '$when'" ;;
    esac
    set_out "${1:-}"
    target="$OUT/census-$when.txt"
    assert_under_root "$RUN"
    # Base's index.txt and config.sqlite say which playlist is active at launch (W2d).
    assert_under_root "$BASE"
    assert_under_root "$target"
    assert_under_root "$target.new"
    [ -f "$profile/playlists-v2.0/index.txt" ] && [ -f "$profile/config.sqlite" ] || die "no run copy; run: reset"
    [ ! -e "$target" ] || die "$OUT has its census $when already; use a new name"
    if [ "$when" = before ]; then
        assert_not_launched
    else
        [ -f "$OUT/census-before.txt" ] || die "no census before in $OUT, so nothing to hold this one against"
        [ -f "$OUT/launch.pid" ] || die "no launch in $OUT"
        pid="$(cat "$OUT/launch.pid")"
        ! pid_alive "$pid" || die "pid $pid is still running: the census reads the copy with its process down"
    fi
    assert_run_not_held
    safe_rm_rf "$target.new"
    if ! message="$(census_of "$profile" "$when" 2>&1 > "$target.new")"; then
        safe_rm_rf "$target.new"
        fail_exit "the census didn't finish: $message"
    fi
    mv "$target.new" "$target" || fail_exit "can't move the census in place"
    say "census $when: $(awk '
        $1 == "index" { split($2, g, "="); playlists = g[2] }
        $1 == "pl" { for (i = 2; i <= NF; i++) if ($i ~ /^dump=/ && $i != "dump=none") files++ }
        $1 == "config" { split($2, b, "="); browsing = b[2] }
        $1 == "spl" { seen = 1; if ($2 ~ /^key=/ && $4 != "vh=none") spl++; if ($2 ~ /^family=/) { split($3, c, "="); spl += c[2] } }
        $1 == "active" { split($2, a, "="); split($3, g, "="); split($4, s, "="); active = (g[2] == "-" ? "unknown, " s[2] : "index " a[2] " from " s[2]) }
        $1 == "layout" { split($2, v, "="); layout = (v[2] == "none" || v[2] == "error" ? v[2] : substr(v[2], 1, 12)) }
        $1 == "shell_trial" && $2 ~ /^folder=/ { split($2, f, "="); trial = f[2] }
        END { printf "%s playlists, %d props files, jl.browsing rows %s, SimPlaylist keys %s, active at launch %s, layout %s, shell trial folder %s", playlists, files, browsing, (seen ? spl + 0 : "unread"), active, layout, trial }' "$target")"
}

cmd_prefs_before() {
    set_out "${1:-}"
    assert_not_launched
    defaults export "$DOMAIN" "$OUT/defaults-before.plist" || die "can't export the prefs"
    [ -s "$OUT/defaults-before.plist" ] || die "the prefs export is empty"
    say "prefs exported"
}

# D24. Prints key names only: other values can be personal. A frame key is logged, and with
# --restore put back only if its value is what the sandbox window produced, as the probe
# logged it. Any other key is a stop, and a stop writes nothing.
cmd_prefs_diff() {
    set_out "${1:-}"
    shift
    local restore=0 allow_tabs=0 fail_removed=0 pid
    while [ $# -gt 0 ]; do
        case "$1" in
            --restore) restore=1 ;;
            --allow-added-tabs) allow_tabs=1 ;;
            --fail-removed) fail_removed=1 ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done
    [ -f "$OUT/defaults-before.plist" ] || die "no prefs-before in $OUT"
    if [ -f "$OUT/launch.pid" ]; then
        pid="$(cat "$OUT/launch.pid")"
        ! pid_alive "$pid" || die "pid $pid is still running; its prefs can still change"
    fi
    defaults export "$DOMAIN" "$OUT/defaults-after.plist" || die "can't export the prefs"
    python3 -I - "$OUT" "$DOMAIN" "$restore" "$allow_tabs" "$fail_removed" <<'PY'
import glob, plistlib, subprocess, sys

out, domain, restore, allow_tabs = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4] == "1"
# N14: the shell trial's launches fail on any removed key, a frame's or a daily-only one's too, not only on an unexpected
# added one.
fail_removed = sys.argv[5] == "1"
WINDOW, SPLIT, TABS = "NSWindow Frame ", "NSSplitView Subview Frames ", "foo_ui_std-tabs-"
# Keys of components the sandbox doesn't load, so a change is the daily instance's own.
DAILY_ONLY = ("com.foobar2000.tidal.",)

def load(name):
    with open(name, "rb") as f:
        return plistlib.load(f)

before = load(out + "/defaults-before.plist")
after = load(out + "/defaults-after.plist")

windows, splits = {}, {}
for path in sorted(glob.glob(out + "/events-*.tsv")):
    with open(path, errors="replace") as f:
        for line in f:
            if not line.startswith(("# window\t", "# split\t")):
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 4:
                continue
            if parts[0] == "# window":
                windows[parts[2]] = parts[3].strip()
            else:
                splits[parts[2]] = [frame for frame in parts[3].split(";") if frame]

def numbers(frame):
    return [float(x) for x in frame.split(",")[:4]]

def sandbox_produced(key, value):
    if key.startswith(WINDOW):
        want = windows.get(key[len(WINDOW):])
        return want is not None and isinstance(value, str) and value.strip() == want
    if key.startswith(SPLIT):
        want = splits.get(key[len(SPLIT):])
        if want is None or not isinstance(value, list) or len(value) != len(want):
            return False
        try:
            return all(abs(a - b) <= 0.5
                       for have, frame in zip(value, want)
                       for a, b in zip(numbers(have), numbers(frame)))
        except (AttributeError, ValueError):
            return False
    return False

added = sorted(set(after) - set(before))
removed = sorted(set(before) - set(after))
changed = sorted(k for k in before if k in after and before[k] != after[k])

report, to_restore, stops, frames = [], [], [], 0
for how, keys in (("added", added), ("changed", changed), ("removed", removed)):
    for key in keys:
        if fail_removed and how == "removed":
            stops.append(key)
            report.append("STOP removed, with --fail-removed: %s" % key)
        elif key.startswith(DAILY_ONLY):
            report.append("DAILY %s, a component the sandbox doesn't load: %s" % (how, key))
        elif key.startswith((WINDOW, SPLIT)):
            frames += 1
            if how != "removed" and sandbox_produced(key, after[key]):
                report.append("FRAME %s, the sandbox's value: %s" % (how, key))
                to_restore.append(key)
            else:
                report.append("FRAME %s, not the sandbox's value, left alone: %s" % (how, key))
        elif allow_tabs and how == "added" and key.startswith(TABS):
            frames += 1
            report.append("TABS added, allowed by --allow-added-tabs: %s" % key)
            to_restore.append(key)
        else:
            stops.append(key)
            report.append("STOP %s: %s" % (how, key))

def write_back(key):
    if key not in before:
        subprocess.run(["defaults", "delete", domain, key], check=True)
    elif isinstance(before[key], str):
        subprocess.run(["defaults", "write", domain, key, "-string", before[key]], check=True)
    elif isinstance(before[key], list) and all(isinstance(x, str) for x in before[key]):
        subprocess.run(["defaults", "write", domain, key, "-array"] + before[key], check=True)
    else:
        report.append("NOT RESTORED, unexpected type: %s" % key)
        return False
    return True

restored = []
if restore and not stops:
    for key in to_restore:
        if write_back(key):
            restored.append(key)
    subprocess.run(["defaults", "export", domain, out + "/defaults-restored.plist"], check=True)
    now = load(out + "/defaults-restored.plist")
    for key in restored:
        if now.get(key) != before.get(key):
            stops.append(key)
            report.append("STOP the restore didn't take: %s" % key)
    report.append("restored: %d" % len(restored))

status = "stop" if stops else ("frames" if frames else "clean")
report.append("prefs: %s (added %d, changed %d, removed %d)" % (status, len(added), len(changed), len(removed)))
with open(out + "/prefs-diff.txt", "w") as f:
    f.write("\n".join(report) + "\n")
with open(out + "/prefs-diff.status", "w") as f:
    f.write(status + "\n")
print("\n".join(report))
sys.exit(3 if stops else 0)
PY
    local result=$?
    case "$result" in
        0) return 0 ;;
        3)
            if [ "$fail_removed" = 1 ]; then
                say "STOP (D24, D25, N14): a prefs key other than a frame changed, or a key was removed. Launches stop."
            else
                say "STOP (D24, D25): a prefs key other than a frame changed. Launches stop."
            fi
            exit "$EXIT_STOP"
            ;;
        *) fail_exit "the prefs comparison didn't finish" ;;
    esac
}

# --- Launch and wait ---

pid_alive() {
    [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null
}

daily_lock_holder() {
    lock_holders "$DAILY/running" | head -1
}

is_app_process() {
    case "$(ps -o comm= -p "$1" 2>/dev/null)" in
        "$APP_PROCESS"|*"/$APP_PROCESS") return 0 ;;
        *) return 1 ;;
    esac
}

# Saves what this pid has open, new lines only, so the poll log is the union over the run.
# Returns 1 on a containment hit: anything under the daily profile, or a file written outside
# the run copy and the out folder, which could be a media file. A write under ~/Library that
# isn't the daily profile is logged, for smoke-check.
poll_lsof() {
    local pid="$1" from="$2" now snapshot fresh hits
    now="$(date +%s)"
    snapshot="$(lsof -nP -p "$pid" -Fftan 2>/dev/null | awk '
        /^f/ { mode = ""; type = "" }
        /^a/ { mode = substr($0, 2) }
        /^t/ { type = substr($0, 2) }
        /^n/ { print mode "\t" type "\t" substr($0, 2) }')"
    [ -n "$snapshot" ] || return 0
    # The log below has only what's new, so it can't say how many polls saw the process. smoke-check wants that, and
    # only wait's count: launch's poll lands about 0.1 s before wait's first, so it's no sample of its own.
    touch "$OUT/lsof-polls.txt"
    [ "$from" = launch ] || say "$now" >> "$OUT/lsof-polls.txt"
    touch "$OUT/lsof-seen.txt"
    fresh="$(printf '%s\n' "$snapshot" | grep -Fxv -f "$OUT/lsof-seen.txt")"
    [ -n "$fresh" ] || return 0
    printf '%s\n' "$fresh" >> "$OUT/lsof-seen.txt"
    printf '%s\n' "$fresh" | awk -v now="$now" '{ print now "\t" $0 }' >> "$OUT/lsof-poll.tsv"
    hits="$(printf '%s\n' "$fresh" | awk -F'\t' -v daily="$DAILY" -v run="$RUN/" -v out="$OUT/" -v library="$HOME/Library/" '
        { path = $3 }
        path == daily || index(path, daily "/") == 1 { print "daily\t" $0; next }
        $1 !~ /[wu]/ || $2 != "REG" { next }
        index(path, run) == 1 || index(path, out) == 1 { next }
        index(path, library) == 1 { print "library_write\t" $0; next }
        index(path, "/private/var/folders/") == 1 || index(path, "/private/tmp/") == 1 || index(path, "/dev/") == 1 { next }
        { print "write\t" $0 }')"
    [ -n "$hits" ] || return 0
    printf '%s\n' "$hits" >> "$OUT/lsof-hits.tsv"
    if grep -Eq '^(daily|write)' <<< "$hits"; then return 1; fi
    return 0
}

# Sets NEW_PID: the one process of this name that wasn't there before.
find_new_pid() {
    local before="$1" tries=0 now fresh
    NEW_PID=""
    while [ "$tries" -lt 60 ]; do
        now="$(pgrep -x "$APP_PROCESS" | sort)"
        fresh="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$now") | grep -v '^$')"
        case "$(printf '%s\n' "$fresh" | grep -c .)" in
            0) ;;
            1) NEW_PID="$fresh"; return 0 ;;
            *) fail_exit "more than one new $APP_PROCESS process: $(printf '%s ' "$fresh")" ;;
        esac
        tries=$((tries + 1))
        sleep 0.25
    done
    return 1
}

write_plan() {
    local trials="$1" kind json=""
    local -a kinds
    [ -n "$trials" ] || die "no trials"
    IFS=',' read -r -a kinds <<< "$trials"
    for kind in "${kinds[@]}"; do
        case "$kind" in ""|*[!a-z0-9_]*) die "bad trial kind: '$kind'" ;; esac
        json="$json${json:+, }{\"kind\": \"$kind\"}"
    done
    printf '{ "sandbox": "%s",\n  "out": "%s",\n  "launch": 1,\n  "trials": [%s],\n  "then": "quit" }\n' \
        "$RUN" "$OUT" "$json" > "$OUT/plan.json"
}

# The plan from a file, with where it runs set here, so a plan can't aim outside the sandbox.
write_plan_from_file() {
    python3 -I - "$1" "$RUN" "$OUT" "$OUT/plan.json" <<'PY'
import json, sys

path, run, out, target = sys.argv[1:5]
try:
    with open(path, encoding="utf-8") as f:
        plan = json.load(f)
except (OSError, ValueError) as error:
    sys.exit("can't read the plan file: %s" % error)
if not isinstance(plan, dict):
    sys.exit("the plan isn't an object")
trials = plan.get("trials")
if not isinstance(trials, list) or not trials:
    sys.exit("the plan has no trials")
if not all(isinstance(t, dict) and isinstance(t.get("kind"), str) for t in trials):
    sys.exit("a trial without a kind")
plan["sandbox"] = run
plan["out"] = out
plan.setdefault("launch", 1)
plan.setdefault("then", "quit")
with open(target, "w", encoding="utf-8") as f:
    json.dump(plan, f, indent=1)
    f.write("\n")
PY
}

# Whether the music mount is there. A look at one that has stopped answering doesn't come back, and a launch's wait
# hasn't started yet here. So it's a process of its own, as in measure_open_path.sh's stat_latency_ms, and it's left
# behind if it hasn't answered in time: that's a result, and doesn't stop the launch.
mount_state() {
    local mount_path="" state=""
    [ -f "$LOCAL_CONF" ] && mount_path="$(sed -n 's/^music_mount=//p' "$LOCAL_CONF" | head -1)"
    if [ -z "$mount_path" ]; then
        say "not configured"
        return 0
    fi
    read -r -t "$MOUNT_CHECK_SECONDS" state < <(mount_look "$mount_path")
    say "${state:-no answer in $MOUNT_CHECK_SECONDS s}"
}

# The check's process. With exec, as a redirection on the call would leave it holding the originals, and whatever reads
# this script's stderr would wait for it.
mount_look() {
    exec </dev/null 2>/dev/null
    # The self-test's look that doesn't come back.
    [ "${SPL_PROBE_SELF_TEST:-}" != 1 ] || [ ! -e "${SPL_FAKE:-}/mount_hang" ] || sleep "$(cat "$SPL_FAKE/mount_hang")"
    if [ -d "$1" ]; then say present; else say absent; fi
}

# --- The mount census (K19) ---

# Which smbfs mounts the census lists, picked once a launch, before it (BC-F): the share mounted at local.conf's music_mount,
# by its share path in lower case, whatever the host was called (one share can be mounted twice under two names for the host,
# as D241's second mount is); "*", every smbfs mount, with no smbfs mount there or no music_mount. The launch keeps it in
# mounts-filter.txt and the census after goes by it too, so a music mount gone during the launch can't make another share,
# there all along, read as a new mount of the music share. A share path only: no host and no user.
mount_filter() {
    local music_mount=""
    [ -f "$LOCAL_CONF" ] && music_mount="$(sed -n 's/^music_mount=//p' "$LOCAL_CONF" | head -1)"
    mount | awk -v music="${music_mount%/}" '
        / \(smbfs[,)]/ {
            line = $0
            sub(/ \(smbfs[,)].*$/, "", line)
            at = index(line, " on ")
            if (substr(line, 1, 2) != "//" || at == 0) next
            source = substr(line, 3, at - 3)
            slash = index(source, "/")
            if (music != "" && substr(line, at + 4) == music) share = tolower(slash ? substr(source, slash) : "/")
        }
        END { print (share == "" ? "*" : share) }'
}

# The smbfs mounts mount_filter's filter takes, one "<point>\t<share path>" line each, sorted. mount(8) reads the kernel's
# table and doesn't wait on a volume, so a share that has stopped answering still lists. The host and the user stay inside
# awk: no line here, in a file or printed, has either.
mount_census() {
    mount | awk -v filter="$1" '
        / \(smbfs[,)]/ {
            line = $0
            sub(/ \(smbfs[,)].*$/, "", line)
            at = index(line, " on ")
            if (substr(line, 1, 2) != "//" || at == 0) next
            source = substr(line, 3, at - 3)
            slash = index(source, "/")
            share = slash ? substr(source, slash) : "/"
            if (filter == "*" || tolower(share) == filter) printf "%s\t%s\n", substr(line, at + 4), share
        }' | sort
}

# The census by a filter into a file of the launch's folder, written only once it's taken. 1 if it couldn't be.
take_mount_census() {
    local file="$1" filter="$2" lines
    [ -n "$filter" ] || return 1
    lines="$(mount_census "$filter")" || return 1
    printf '%s' "$lines${lines:+$'\n'}" > "$file" || return 1
}

# The mount points in a census file, comma-separated, "none" for none, "unknown" with no file.
mount_points() {
    [ -f "$1" ] || { printf unknown; return 0; }
    awk -F'\t' '{ printf "%s%s", (NR > 1 ? "," : ""), $1 } END { if (NR == 0) printf "none" }' "$1"
}

# Once the launch's process has gone: the census again, and what's new since the one before the launch. Once per launch.
# A new mount is flagged, never unmounted: who made it, and whether anything still reads through it, isn't known here.
mounts_after_quit() {
    local status new filter
    [ ! -f "$OUT/mounts.status" ] || return 0
    filter="$(cat "$OUT/mounts-filter.txt" 2>/dev/null)"
    if [ ! -f "$OUT/mounts-before.txt" ] || ! take_mount_census "$OUT/mounts-after.txt" "$filter"; then
        status=unknown
    else
        new="$(awk -F'\t' 'FILENAME == ARGV[1] { seen[$0] = 1; next } !($0 in seen) { printf "%s%s", sep, $1; sep = "," }' \
            "$OUT/mounts-before.txt" "$OUT/mounts-after.txt")"
        status="same"
        [ -z "$new" ] || status="new:$new"
    fi
    say "$status" > "$OUT/mounts.status"
    say "mounts_after $status" >> "$OUT/launch.log"
    case "$status" in
        new:*) say "mounts=$status: the music share has a mount it didn't have before the launch. Left as it is." ;;
        unknown) say "mounts=unknown: no mount census before the launch, or none after" ;;
    esac
}

cmd_launch() {
    set_out "${1:-}"
    shift
    local trials="smoke" plan_file="" trials_given=0 direct=0 daily_ok=0 decorator=0 status=0 fields=0 fake_source=0 daily_pid
    local before message
    local music_mount
    while [ $# -gt 0 ]; do
        case "$1" in
            --trials) [ $# -ge 2 ] || die "--trials needs a value"; trials="$2"; trials_given=1; shift ;;
            --plan-file) [ $# -ge 2 ] || die "--plan-file needs a value"; plan_file="$2"; shift ;;
            --direct) direct=1 ;;
            --no-daily-ok) daily_ok=1 ;;
            --decorator) decorator=1 ;;
            --status) status=1 ;;
            --fields) fields=1 ;;
            --fake-source)
                [ $# -ge 2 ] || die "--fake-source needs 1 or stream"
                case "$2" in
                    1|stream) fake_source="$2" ;;
                    *) die "--fake-source takes 1 or stream: '$2'" ;;
                esac
                shift
                ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done

    assert_under_root "$RUN"
    assert_not_launched
    [ -z "$plan_file" ] || [ "$trials_given" = 0 ] || die "--trials or --plan-file, not both"
    [ -d "$RUN/$PROFILE_REL/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component" ] || die "no run copy with the probe build; run: reset"
    assert_run_not_held
    [ -f "$RECOVERY/defaults.plist" ] || die "run first: recovery"
    [ -f "$OUT/defaults-before.plist" ] || die "run first: prefs-before ${OUT##*/}"
    [ -f "$OUT/manifest-before.txt" ] || die "run first: manifest-before ${OUT##*/}"
    assert_free_floor
    count_volume_bookmarks "$RUN/$PROFILE_REL/config.sqlite"

    # With no daily lock, a HOME that didn't reach the process would open the daily profile.
    daily_pid="$(daily_lock_holder)"
    if [ -n "$daily_pid" ] && is_app_process "$daily_pid"; then
        say "$daily_pid" > "$OUT/daily.pid"
    elif [ "$daily_ok" = 1 ]; then
        say "" > "$OUT/daily.pid"
        say "no daily instance; allowed by --no-daily-ok"
    else
        die "no running daily instance holds $DAILY/running. Wait for one, or see the sandbox fallback."
    fi

    if [ -n "$plan_file" ]; then
        message="$(write_plan_from_file "$plan_file" 2>&1)" || die "$message"
        trials="from a plan file"
    else
        write_plan "$trials"
    fi
    music_mount="$(mount_state)"
    # The filter, then the census by it (BC-F). Neither fails a launch: without them the census after says unknown.
    local filter=""
    if ! filter="$(mount_filter)" || ! printf '%s\n' "$filter" > "$OUT/mounts-filter.txt" ||
        ! take_mount_census "$OUT/mounts-before.txt" "$filter"; then
        say "no mount census before the launch: mount(8) failed"
    fi
    {
        say "started $(date '+%Y-%m-%d %H:%M:%S')"
        say "free_gib $(($(free_kb) / 1024 / 1024))"
        say "music_mount $music_mount"
        say "mounts_before $(mount_points "$OUT/mounts-before.txt")"
        say "volume_bookmarks $BOOKMARK_COUNT"
        say "daily_pid $daily_pid"
        say "trials $trials"
    } > "$OUT/launch.log"
    touch "$OUT/stamp" || die "can't write in $OUT"
    say "music mount: $music_mount"
    say "music share mounts: $(mount_points "$OUT/mounts-before.txt")"

    before="$(pgrep -x "$APP_PROCESS" | sort)"
    if [ "$direct" = 1 ]; then
        HOME="$RUN" CFFIXED_USER_HOME="$RUN" SPL_PROBE_PLAN="$OUT/plan.json" SPL_PROBE_DECORATOR="$decorator" \
            SPL_PROBE_STATUS="$status" SPL_PROBE_FIELDS="$fields" SPL_PROBE_FAKE_SOURCE="$fake_source" nohup \
            "$APP/Contents/MacOS/$APP_PROCESS" -noresume -ApplePersistenceIgnoreState YES \
            > "$OUT/direct.log" 2>&1 &
        NEW_PID=$!
        disown "$NEW_PID" 2>/dev/null
    else
        open -n -g -a "$APP" \
            --env HOME="$RUN" --env CFFIXED_USER_HOME="$RUN" --env SPL_PROBE_PLAN="$OUT/plan.json" --env SPL_PROBE_DECORATOR="$decorator" \
            --env SPL_PROBE_STATUS="$status" --env SPL_PROBE_FIELDS="$fields" --env SPL_PROBE_FAKE_SOURCE="$fake_source" \
            --args -noresume -ApplePersistenceIgnoreState YES || fail_exit "open failed"
        find_new_pid "$before" || fail_exit "no new $APP_PROCESS process appeared"
    fi
    say "$NEW_PID" > "$OUT/launch.pid"
    say "launched pid $NEW_PID; daily pid ${daily_pid:-none}"
    say "next, at once: wait ${OUT##*/}"
    poll_lsof "$NEW_PID" launch || containment_stop "lsof at launch"
}

# For a containment stop: kill by checked pid, save the manifest diff and lsof output, don't
# attempt repair.
containment_stop() {
    say "STOP (containment): $1"
    [ ! -f "$OUT/lsof-hits.tsv" ] || cat "$OUT/lsof-hits.tsv"
    [ ! -f "$OUT/refused.txt" ] || cat "$OUT/refused.txt"
    kill_checked || say "NOT KILLED: lsof doesn't confirm this pid holds the run copy's lock. Report it to the user."
    mounts_after_quit
    manifest_compare
    say "manifest changed: $MANIFEST_CHANGED; saved in $OUT. No repair attempted. Report to the user."
    exit "$EXIT_STOP"
}

cmd_wait() {
    set_out "${1:-}"
    shift
    local timeout="$DEFAULT_WAIT_SECONDS" pid deadline fault_exit=0 crash_ok=0 name report=none
    while [ $# -gt 0 ]; do
        case "$1" in
            --timeout) [ $# -ge 2 ] || die "--timeout needs a value"; timeout="$2"; shift ;;
            --fault-exit) fault_exit=1 ;;
            --crash-ok) crash_ok=1 ;;
            *) die "unknown option: $1" ;;
        esac
        shift
    done
    case "$timeout" in ""|*[!0-9]*) die "bad timeout: $timeout" ;; esac
    assert_under_root "$RUN"
    [ -f "$OUT/launch.pid" ] || die "no launch in $OUT"
    pid="$(cat "$OUT/launch.pid")"
    deadline=$(($(date +%s) + timeout))

    while pid_alive "$pid"; do
        poll_lsof "$pid" wait || containment_stop "lsof shows the second process under the daily profile, or writing outside the sandbox"
        [ ! -e "$OUT/refused.txt" ] || containment_stop "the probe's interlock refused"
        if [ "$(date +%s)" -ge "$deadline" ]; then
            kill_checked || say "NOT KILLED: lsof doesn't confirm this pid holds the run copy's lock."
            mounts_after_quit
            fail_exit "timed out after $timeout s. A hang counts under the two-attempt rule."
        fi
        sleep 1
    done

    mounts_after_quit
    [ ! -e "$OUT/refused.txt" ] || containment_stop "the probe's interlock refused"
    if grep -q '^# plan_done' "$OUT/events-$pid.tsv" 2>/dev/null; then
        [ "$fault_exit" = 0 ] || fail_exit "pid $pid finished its plan, but --fault-exit expected it to exit at its fault: the fault never fired."
        say "pid $pid ended after its plan"
        return 0
    fi
    # The shell trial's step faults (P9-9, N7): the probe notes # fault_exit and exits there with 70, as a crash would. Only a
    # launch that asked for it passes so.
    if [ "$fault_exit" = 1 ] && grep -q '^# fault_exit' "$OUT/events-$pid.tsv" 2>/dev/null; then
        say "pid $pid ended at its plan's fault exit, as a crash there would"
        return 0
    fi
    # The search run's off-main launch (U1-0): a crash there is the answer it was launched for. Its crash report, by pid,
    # goes in crashed.txt, which tells the driver to skip the quit-check and not to retry.
    if [ "$crash_ok" = 1 ]; then
        sleep "$CRASH_REPORT_WAIT_SECONDS"
        while IFS= read -r -d '' name; do
            if grep -Eq "\"pid\" *: *$pid[^0-9]" "$name"; then
                report="$name"
            fi
        done < <(crash_reports_since_launch)
        printf 'pid=%s\nreport=%s\n' "$pid" "$report" > "$OUT/crashed.txt" || fail_exit "can't write $OUT/crashed.txt"
        say "pid $pid ended before its plan finished, which --crash-ok takes as the launch's answer. Crash report: $report"
        return 0
    fi
    fail_exit "pid $pid ended before its plan finished. A crash counts under the two-attempt rule."
}

# Only a pid that holds the run copy's lock, by lsof, and isn't the daily one. Nothing here
# addresses the app by name.
confirm_run_pid() {
    local pid="$1" recorded="" files
    [ -f "$OUT/daily.pid" ] && recorded="$(cat "$OUT/daily.pid")"
    [ "$pid" != "$recorded" ] || return 1
    [ "$pid" != "$(daily_lock_holder)" ] || return 1
    is_app_process "$pid" || return 1
    files="$(lsof -nP -p "$pid" -Fn 2>/dev/null)"
    grep -Fxq "n$(run_lock)" <<< "$files"
}

# Returns 1 if a live pid of this run couldn't be confirmed, and was left alone.
kill_checked() {
    assert_under_root "$RUN"
    local file pid tries refused=0 seen=""
    for file in probe.pid launch.pid; do
        [ -f "$OUT/$file" ] || continue
        pid="$(cat "$OUT/$file")"
        case "$pid" in ""|*[!0-9]*) say "bad pid in $file"; continue ;; esac
        case " $seen " in *" $pid "*) continue ;; esac
        seen="$seen $pid"
        if ! pid_alive "$pid"; then
            say "pid $pid isn't running"
            continue
        fi
        if ! confirm_run_pid "$pid"; then
            say "refused to kill pid $pid: not confirmed as holding $(run_lock)"
            refused=1
            continue
        fi
        say "killing pid $pid"
        "$KILL_BIN" "$pid"
        tries=0
        while pid_alive "$pid" && [ "$tries" -lt 40 ]; do
            sleep 0.25
            tries=$((tries + 1))
        done
        if pid_alive "$pid" && confirm_run_pid "$pid"; then
            say "pid $pid ignored SIGTERM; SIGKILL"
            "$KILL_BIN" -KILL "$pid"
        fi
    done
    [ "$refused" = 0 ]
}

cmd_kill_run() {
    set_out "${1:-}"
    kill_checked || exit "$EXIT_FAILED"
}

# --- Smoke test verdict ---

SMOKE_FAILED=0
SMOKE_STOP=0
pass() { say "PASS  $*"; }
fail() { say "FAIL  $*"; SMOKE_FAILED=1; }
stop() { say "STOP  $*"; SMOKE_STOP=1; }
info() { say "INFO  $*"; }

smoke_value() {
    awk -F'\t' -v key="$1=" '$1 == "# smoke" && index($3, key) == 1 { value = substr($3, length(key) + 1) } END { print value }' "$2"
}

# W10: one smoke line of a drag's entity list read back, "S of C the same, in order, R read back, first F, local L", with
# what $3 has to hold besides. PASS when every one of the C captured tracks read back at its place (S = R = C), no result
# with none captured, FAIL otherwise.
entities_verdict() {
    local label="$1" value="$2" want="$3" same captured read held=1
    same="${value%% of *}"
    captured="${value#* of }"
    captured="${captured%% *}"
    read="${value#*in order, }"
    read="${read%% *}"
    case "$value" in *"$want"*) ;; *) held=0 ;; esac
    if [ "$captured" = 0 ]; then
        info "$label: $value, so no result"
    elif [ "$same" = "$captured" ] && [ "$read" = "$captured" ] && [ "$held" = 1 ]; then
        pass "$label: $value"
    else
        fail "$label: $value"
    fi
}

# on_quit's wait for workers, from its span. Empty with no such span: a build from before it, or a launch that never got
# to its quit, as when a hung share holds the plan until the launch's wait kills it.
quit_wait_text() {
    awk -F'\t' '$2 == "quit_wait_b" { begin = $1 }
                 $2 == "quit_wait_e" && begin != "" { printf "%.1f ms, %d still in", ($1 - begin) / 1000000, $4 }' "$1"
}

# Whether a drag sample that was cut can have left out a mount name that's out of date, by its three lines: the sample,
# what cut it, and text against resolver. Such a name belongs to a volume, so with every volume's first track compared, the
# tracks left out can't hide one. A playlist looked at in part can: a volume with no track in that part isn't in the count
# of volumes at all. And a track read with no answer from the resolver wasn't compared. The count doesn't say whose track
# that was, so any of them leaves it open.
drag_sample_may_miss_a_volume() {
    local volumes="${1##*the first track of }" no_answer="${3##*, }"
    case "$2" in
        *"playlists looked at only to item"*) return 0 ;;
    esac
    [ "${no_answer%% with no answer*}" = 0 ] || return 0
    volumes="${volumes% volumes}"
    [ "${volumes%% of *}" != "${volumes##* of }" ]
}

# Each one's path, NUL after it. Needs OUT.
crash_reports_since_launch() {
    find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 -newer "$OUT/stamp" -name "$APP_PROCESS*" -print0 2>/dev/null
}

# For a launch that quit on purpose with work out, which wait can't judge: it goes by plan_done, and that comes before
# the quit. A crash inside exit() comes after every line here too, so only a report shows it, and that's written
# after the process has gone.
cmd_quit_check() {
    set_out "${1:-}"
    assert_under_root "$RUN"
    [ -f "$OUT/launch.pid" ] || die "no launch in $OUT"
    local pid events name
    pid="$(cat "$OUT/launch.pid")"
    events="$OUT/events-$pid.tsv"
    sleep "$CRASH_REPORT_WAIT_SECONDS"
    while IFS= read -r -d '' name; do
        if grep -Eq "\"pid\" *: *$pid[^0-9]" "$name"; then
            fail_exit "crash report of pid $pid: $name. A crash counts under the two-attempt rule."
        fi
    done < <(crash_reports_since_launch)
    grep -q $'^# trial\tquit' "$events" 2>/dev/null || fail_exit "pid $pid never reached its on_quit."
    grep -q $'\tquit_wait_e\t' "$events" 2>/dev/null || fail_exit "pid $pid has no end to its wait at quit."
    say "pid $pid quit clean"
}

cmd_smoke_check() {
    set_out "${1:-}"
    assert_under_root "$RUN"
    assert_under_root "$BASE"
    local run_profile="$RUN/$PROFILE_REL" pid events poll="$OUT/lsof-poll.tsv" name value expected holder recorded polls="" sample no_sample text_paths source_due source_off

    [ -f "$OUT/launch.pid" ] || die "no launch in $OUT"
    pid="$(cat "$OUT/launch.pid")"
    ! pid_alive "$pid" || die "pid $pid is still running; run: wait ${OUT##*/}"
    events="$OUT/events-$pid.tsv"

    # 1. Open files: the sandbox's, none of the daily profile's. The count is wait's polls, about 1.1 s apart, so a launch
    # of about 2 s has 2 of them, and what they didn't catch says nothing (D90). A folder with no count is from before it,
    # so it's as it was.
    [ -f "$poll" ] || fail "no lsof poll log"
    [ ! -f "$OUT/lsof-polls.txt" ] || polls="$(wc -l < "$OUT/lsof-polls.txt" | tr -d ' ')"
    for name in running config.sqlite metadb.sqlite; do
        if [ -f "$poll" ] && awk -F'\t' -v want="$run_profile/$name" '$4 == want { found = 1 } END { exit !found }' "$poll"; then
            pass "lsof showed the run copy's $name"
        elif [ -n "$polls" ] && [ "$polls" -lt "$MIN_LSOF_POLLS" ]; then
            info "lsof never showed the run copy's $name, in $polls polls: too small a sample to say"
        else
            fail "lsof never showed the run copy's $name"
        fi
    done
    if [ -f "$OUT/lsof-hits.tsv" ] && grep -Eq '^(daily|write)' "$OUT/lsof-hits.tsv"; then
        stop "lsof hits under the daily profile or writes outside the sandbox: $OUT/lsof-hits.tsv"
    else
        pass "no lsof hit under the daily profile, and no write outside the sandbox"
    fi
    if [ -f "$OUT/lsof-hits.tsv" ] && grep -q '^library_write' "$OUT/lsof-hits.tsv"; then
        info "writes under ~/Library, not the daily profile: $(grep -c '^library_write' "$OUT/lsof-hits.tsv"), in $OUT/lsof-hits.tsv"
    fi

    # 2. The daily lock.
    recorded=""
    [ -f "$OUT/daily.pid" ] && recorded="$(cat "$OUT/daily.pid")"
    holder="$(daily_lock_holder)"
    if [ -z "$recorded" ]; then
        info "no daily instance at launch"
    elif [ "$holder" = "$recorded" ] && [ "$holder" != "$pid" ]; then
        pass "the daily lock is still held by pid $holder"
    else
        fail "the daily lock was pid $recorded at launch and is '$holder' now"
    fi

    # 3. What the probe recorded.
    [ ! -e "$OUT/refused.txt" ] || stop "the interlock refused: $OUT/refused.txt"
    if [ ! -f "$events" ]; then
        fail "no probe events: $events"
    else
        pass "probe events: $events"
        value="$(smoke_value profile "$events")"
        case "$value" in
            "$run_profile"|"$run_profile"/*) pass "profile path is the clone's" ;;
            *) fail "profile path: '$value'" ;;
        esac
        value="$(smoke_value home "$events")"
        case "$value" in
            "$RUN"|"$RUN"/*) pass "NSHomeDirectory is the clone's" ;;
            *) fail "NSHomeDirectory: '$value'" ;;
        esac
        expected="$(grep -c . "$BASE/$PROFILE_REL/playlists-v2.0/index.txt")"
        value="$(smoke_value playlists "$events")"
        if [ "$value" = "$expected" ]; then pass "playlist count $value"; else fail "playlist count '$value', expected $expected"; fi
        value="$(smoke_value is_playing "$events")"
        if [ "$value" = "0" ]; then pass "not playing"; else fail "is_playing: '$value'"; fi
        # K2 (D233): every trial gates guard_stops == 0. Counted from the launch's "# guard" lines, one per stop at arming or
        # of a later start, as the smoke line's guard_stops is taken once, in the smoke trial.
        value="$(grep -c $'^# guard\t' "$events")"
        if [ "$value" = "0" ]; then pass "no playback guard stop"; else fail "the playback guard stopped playback: $value # guard lines (K2)"; fi

        # 4. drawRect: and occlusion.
        value="$(smoke_value draw_fired "$events")"
        if [ "$value" = "1" ]; then pass "drawRect: fired"; else fail "drawRect: didn't fire"; fi
        value="$(smoke_value occlusion_state "$events")"
        if [ -n "$value" ]; then
            info "occlusionState $value, orderFrontRegardless used: $(smoke_value ordered_front "$events")"
        else
            fail "occlusionState wasn't logged"
        fi

        # The wait at quit. A task still in at its end is the risk the wait is there for, not a verdict.
        value="$(quit_wait_text "$events")"
        info "wait at quit: ${value:-no record: a probe build from before it, or a hung share got the launch killed before its quit}"

        # What a drag's promise gives a reader, against the resolver: the item the app's drag source built for the
        # track (DragSourceBuilder.h), through a private pasteboard on the real host. Off from it, a drag to Finder
        # offers the wrong file, or one that's gone. No answer from the resolver, as on a volume cut, leaves nothing to
        # compare: the text path stands only where the file there has the host's stats for the track, and the rest give
        # no URL, so a cut volume's tracks read 0. It reads on a worker, where the resolver has 10 s against a drag's 1 s
        # on main, so a pass doesn't say a real drag gets the same answer in time, and it doesn't go through the writer a
        # one-track drag is built with. The sample notes all of this when it ends, and a track already going has no
        # limit on its time, so no record has two causes.
        no_sample="no record: a probe build from before it, or a hung share held the sample until the launch's wait ended it"
        # Those promises are the drag source's, built for the sampled tracks as one drag. Each track with a text path has
        # to have one, and each has to carry the host's stats for its own track: where the file the resolver names has
        # them and the promise's check fails, the source paired that track's path with another's stats.
        value="$(smoke_value promise_source "$events")"
        if [ -z "$value" ]; then
            info "the drag source's promises: $no_sample"
        else
            source_due="${value#* of }"
            source_due="${source_due%% *}"
            source_off="${value##*, }"
            source_off="${source_off%% *}"
            if [ "$source_due" = 0 ]; then
                info "the drag source's promises: $value, so no result"
            elif [ "${value%% of *}" = "$source_due" ] && [ "$source_off" = 0 ]; then
                pass "the drag source's promises: $value"
            else
                fail "the drag source's promises: $value"
            fi
        fi
        value="$(smoke_value promise_read_back "$events")"
        if [ -z "$value" ]; then
            info "promise read back: $no_sample"
        elif [ "$value" = "0 of 0" ]; then
            info "promise read back: 0 of 0 equal the resolver, so no result"
        elif [ "${value%% of *}" = "${value##* of }" ]; then
            pass "promise read back: $value equal the resolver"
        else
            fail "promise read back: $value equal the resolver"
        fi
        value="$(smoke_value promise_differs "$events")"
        [ -z "$value" ] || info "the first promise that differs: $value"
        value="$(smoke_value promise_no_answer "$events")"
        [ -z "$value" ] || info "with no answer from the resolver: $value"
        # What that text check goes by, the host's stats, against the file the resolver names, where it's known to be the
        # track's. Below all, those tracks would be left out of a drop after no answer or a slow one, though their text
        # path is right: stats the host has none of, or a file changed since it read it. INFO, as the profile's files are
        # what it measures; a time off by the same amount on every file would be the units.
        value="$(smoke_value promise_stats "$events")"
        [ -z "$value" ] || info "the host's stats on the resolver's file: $value"
        value="$(smoke_value promise_stats_differ "$events")"
        [ -z "$value" ] || info "the first file without them: $value"

        # W10: the drag's JL entity list, read back in process as another component's drop reads it (jl_pb::readEntities),
        # from the drag's one item as a drag start builds it: the sample's drag, whose tracks are all on this Mac, and K5's
        # scratch list of remote tracks, which have no file to offer, so the list goes on the plain item. Each read back is
        # the capture's location and subsong at its place. The item's value is read, not written to a pasteboard as the
        # item, so no promise is read and a pass doesn't say Finder takes the extra type: that's the hands-on drag.
        no_entities="no record: a probe build from before W10"
        value="$(smoke_value drag_entities "$events")"
        if [ -z "$value" ]; then info "the drag's entity list: $no_entities"; else entities_verdict "the drag's entity list" "$value" "local 1"; fi
        value="$(smoke_value drag_entities_remote "$events")"
        if [ -z "$value" ]; then
            info "the entity list with no file to offer (K5): $no_entities"
        else
            entities_verdict "the entity list with no file to offer (K5)" "$value" "first pasteboard_item, local 0"
        fi

        # What a drag starts with, the host's text. Where it differs, the line above is what makes the drag right. A track
        # through a link to the share has its path as its text, so its text and the resolver are the same by their making.
        text_paths="$(smoke_value drag_paths "$events")"
        info "drag paths on mac-volume or a link to a share, text against resolver: ${text_paths:-$no_sample}"
        value="$(smoke_value drag_path_differs "$events")"
        [ -z "$value" ] || info "the first that differs: $value"
        # A mount name that's out of date shows only for a volume with a track the resolver answered for.
        sample="$(smoke_value drag_sample "$events")"
        info "drag sample: ${sample:-$no_sample}"
        # Which paths the sample took (P9-DS, D293): mac-volume tracks on an older base, file:// tracks through a link to
        # the share on one migrated to the shadow link, each link counting as a volume above.
        value="$(smoke_value drag_sample_kinds "$events")"
        if [ -n "$value" ]; then
            info "the drag sample's paths: $value"
        elif [ -n "$sample" ]; then
            info "the drag sample's paths: no record: a probe build from before P9-DS, which sampled mac-volume paths only"
        fi
        value="$(smoke_value drag_sample_cut "$events")"
        if [ -n "$value" ] && drag_sample_may_miss_a_volume "$sample" "$value" "$text_paths"; then
            info "the drag sample was cut: $value. A mount name that's out of date could be in what it left out"
        elif [ -n "$value" ]; then
            info "the drag sample was cut: $value"
        fi

        # 6. The part the probe can see of a modal.
        value="$(smoke_value modal "$events")"
        if [ "$value" = "0" ]; then pass "no modal window in the process"; else fail "modal: '$value'"; fi

        if grep -q '^# plan_done' "$events"; then pass "the plan finished"; else fail "the plan didn't finish"; fi
        if grep -q '^# trial'$'\t''quit' "$events"; then pass "on_quit ran"; else fail "on_quit didn't run"; fi

        # D19: the actual order. For docs/DEVLOG.md.
        info "startup order (event, a):"
        awk -F'\t' '$2 ~ /^(comp_loaded|init_stage|on_init|instantiate|load_view_b)$/ { print "      " $2, $4 }' "$events"
    fi

    # 5. Prefs, and the daily files.
    case "$(cat "$OUT/prefs-diff.status" 2>/dev/null)" in
        clean) pass "prefs: no change" ;;
        frames) info "prefs: frame keys only, see $OUT/prefs-diff.txt" ;;
        stop) stop "prefs: a key other than a frame changed, see $OUT/prefs-diff.txt" ;;
        *) fail "no prefs result; run: prefs-diff ${OUT##*/}" ;;
    esac
    case "$(cat "$OUT/manifest-diff.status" 2>/dev/null)" in
        clean) pass "manifest: no change" ;;
        changed) stop "manifest: daily files changed, see $OUT/manifest-diff.txt" ;;
        *) fail "no manifest result; run: manifest-diff ${OUT##*/}" ;;
    esac

    # Redirection, positively.
    find "$RUN" -maxdepth 3 -newer "$OUT/stamp" -iname '*foobar*' > "$OUT/find-run.txt" 2>/dev/null
    if [ -s "$OUT/find-run.txt" ]; then pass "writes appeared under the run copy"; else fail "nothing new under the run copy"; fi
    # Not all of ~/Library: walking it reaches folders whose first read can raise a TCC
    # prompt, like other apps' containers. Only where a process would put its own files, and
    # no deeper than a folder named after it.
    {
        find "$HOME/Library" -maxdepth 1 -newer "$OUT/stamp" -iname '*foobar*'
        for name in Caches "Saved Application State" HTTPStorages WebKit "Application Support"; do
            [ ! -d "$HOME/Library/$name" ] || find "$HOME/Library/$name" -maxdepth 1 -newer "$OUT/stamp" -iname '*foobar*'
        done
        for name in Preferences Logs; do
            [ ! -d "$HOME/Library/$name" ] || find "$HOME/Library/$name" -maxdepth 2 -newer "$OUT/stamp" -iname '*foobar*'
        done
    } > "$OUT/find-library.txt" 2>/dev/null
    info "new under ~/Library, by name (the daily instance runs too; prefs are shared by design): $(wc -l < "$OUT/find-library.txt" | tr -d ' ')"
    sed 's/^/      /' "$OUT/find-library.txt"

    # 6. TCC: what the log says. A prompt would also leave the plan unfinished, unless answered.
    log show --style compact --start "$(date -r "$(stat -f %m "$OUT/stamp")" '+%Y-%m-%d %H:%M:%S')" \
        --predicate 'process == "tccd" AND eventMessage CONTAINS[c] "foobar2000"' > "$OUT/tcc-log.txt" 2>/dev/null
    info "tccd log lines naming foobar2000 since the launch: $(grep -c 'foobar2000' "$OUT/tcc-log.txt"), in $OUT/tcc-log.txt"

    # Crash reports, of this process.
    while IFS= read -r -d '' name; do
        if grep -Eq "\"pid\" *: *$pid[^0-9]" "$name"; then fail "crash report of pid $pid: $name"; else info "another crash report since the launch: $name"; fi
    done < <(crash_reports_since_launch)

    if [ "$SMOKE_STOP" = 1 ]; then
        say "SMOKE: STOP"
        exit "$EXIT_STOP"
    fi
    if [ "$SMOKE_FAILED" = 1 ]; then
        say "SMOKE: FAILED"
        exit "$EXIT_FAILED"
    fi
    say "SMOKE: PASSED (no TCC prompt is judged from the log above and the plan having finished)"
}

# --- Status ---

cmd_status() {
    local name
    say "probe root: $([ -d "$ROOT" ] && say exists || say missing)"
    for name in recovery base run; do
        say "$name: $([ -d "$ROOT/$name" ] && say exists || say missing)"
    done
    say "fixtures in base: $(base_has_fixtures && say yes || say no)"
    say "free space: $(($(free_kb) / 1024 / 1024)) GiB, floor $MIN_FREE_GIB"
    say "daily lock holder: $(daily_lock_holder)"
    say "$APP_PROCESS pids: $(pgrep -x "$APP_PROCESS" | tr '\n' ' ')"
    if [ -e "$(run_lock)" ]; then
        say "run lock holder: $(lock_holders "$(run_lock)" | tr '\n' ' ')"
    fi
    say "music mount: $(mount_state)"
    if [ -d "$OUTS" ]; then
        say "out folders: $(ls "$OUTS" | tr '\n' ' ')"
    fi
}

usage() {
    sed -n '3,/^# Everything personal/p' "$SCRIPT_PATH" | sed -e '$d' -e 's/^# \{0,1\}//'
    exit "${1:-0}"
}

main() {
    [ $# -ge 1 ] || usage "$EXIT_REFUSED"
    local command="$1"
    shift
    case "$command" in
        --help|-h|help) usage 0 ;;
        --self-test) exec "$SCRIPT_DIR/probe_sandbox_selftest.sh" "$SCRIPT_PATH" "$@" ;;
    esac

    if [ "${SPL_PROBE_SELF_TEST:-0}" = 1 ]; then
        apply_self_test_seam
    else
        [ "$HOME" = "$(real_home)" ] || die "HOME isn't this user's home directory: $HOME"
    fi

    case "$command" in
        recovery) cmd_recovery "$@" ;;
        base) cmd_base "$@" ;;
        reset) cmd_reset "$@" ;;
        prepare-run) cmd_prepare_run "$@" ;;
        reclone) cmd_reclone "$@" ;;
        promote-fixtures) cmd_promote_fixtures "$@" ;;
        manifest-before) cmd_manifest_before "$@" ;;
        manifest-diff) cmd_manifest_diff "$@" ;;
        prefs-before) cmd_prefs_before "$@" ;;
        prefs-diff) cmd_prefs_diff "$@" ;;
        launch) cmd_launch "$@" ;;
        wait) cmd_wait "$@" ;;
        smoke-check) cmd_smoke_check "$@" ;;
        quit-check) cmd_quit_check "$@" ;;
        kill-run) cmd_kill_run "$@" ;;
        census) cmd_census "$@" ;;
        status) cmd_status "$@" ;;
        *) die "unknown command: $command" ;;
    esac
}

main "$@"
