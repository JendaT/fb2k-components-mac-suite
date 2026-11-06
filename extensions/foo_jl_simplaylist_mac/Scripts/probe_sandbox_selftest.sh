#!/bin/bash
#
# probe_sandbox_selftest.sh - Checks probe_sandbox.sh's guards against a fake tree. Run it
# through ./Scripts/probe_sandbox.sh --self-test [dir].
#
# Every driver run below gets a fake HOME, so all its derived paths are in the fake tree,
# and stubs first on PATH for every command that reaches the real world: defaults, open,
# lsof, pgrep, ps, kill, log, ioreg. The driver refuses to run in this mode with the real
# HOME or without those stubs. It starts no foobar2000: the fake app is a script. The real
# profile and prefs are never read or written.

set -u
set -o pipefail
export LC_ALL=C
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

DRIVER="${1:?usage: probe_sandbox_selftest.sh <driver> [dir]}"
PARENT="${2:-${TMPDIR:-/tmp}}"
mkdir -p "$PARENT" || exit 1
PARENT="$(cd "$PARENT" && pwd -P)"
FAKE="$(mktemp -d "$PARENT/selftest.XXXXXX")" || exit 1

case "$HOME" in
    "$FAKE"|"$FAKE"/*) echo "refusing: HOME is inside the test tree"; exit 1 ;;
esac

STUBS="$FAKE/stubs"
FAKE_HOME="$FAKE/home"
ROOT="$FAKE_HOME/Projects/Foobar2000-probe"
DAILY="$FAKE_HOME/Library/foobar2000-v2"
OUTSIDE="$FAKE/outside"
APP_DIR="$FAKE/foobar2000.app"
COMPONENT="$FAKE/foo_jl_simplaylist.component"
REAL_PATH="$PATH"

PASSED=0
FAILED=0
ok() { PASSED=$((PASSED + 1)); }
bad() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n' "$*"; }
section() { printf '== %s\n' "$*"; }

# ---------------------------------------------------------------------------- stubs

write_stubs() {
    mkdir -p "$STUBS"

    cat > "$STUBS/defaults" <<'EOF'
#!/bin/bash
# export <domain> <file>; write <domain> <key> -string v | -array a b; delete <domain> <key>
echo "$*" >> "$SPL_FAKE/defaults.log"
prefs="$SPL_FAKE/prefs.plist"
case "$1" in
    export) cp "$prefs" "$3" ;;
    write)
        key="$3"; kind="$4"; shift 4
        if [ "$kind" = "-string" ]; then
            plutil -replace "$key" -string "$1" "$prefs"
        else
            json="["; sep=""
            for item in "$@"; do json="$json$sep\"$item\""; sep=","; done
            plutil -replace "$key" -json "$json]" "$prefs"
        fi
        ;;
    delete) plutil -remove "$3" "$prefs" ;;
esac
EOF

    cat > "$STUBS/open" <<'EOF'
#!/bin/bash
# Runs the fake app with the --env values, and records its pid for the pgrep stub.
echo "$*" >> "$SPL_FAKE/open.log"
assignments=(); app=""
while [ $# -gt 0 ]; do
    case "$1" in
        --env) assignments+=("$2"); shift ;;
        -a) app="$2"; shift ;;
        --args) break ;;
    esac
    shift
done
env "${assignments[@]}" nohup "$app/Contents/MacOS/foobar2000" > /dev/null 2>&1 &
echo "$!" >> "$SPL_FAKE/pids"
EOF

    cat > "$STUBS/pgrep" <<'EOF'
#!/bin/bash
[ -f "$SPL_FAKE/pids" ] || exit 1
while read -r pid; do kill -0 "$pid" 2>/dev/null && echo "$pid"; done < "$SPL_FAKE/pids"
exit 0
EOF

    cat > "$STUBS/ps" <<'EOF'
#!/bin/bash
# ps -o comm= -p <pid>
kill -0 "$4" 2>/dev/null && echo "/fake/foobar2000"
EOF

    # lsof -t <file>: the pid in <file's kind>; lsof -p <pid> -F...: per lsof_mode.
    cat > "$STUBS/lsof" <<'EOF'
#!/bin/bash
args=" $* "
run_profile="$SPL_FAKE/home/Projects/Foobar2000-probe/run/Library/foobar2000-v2"
daily="$SPL_FAKE/home/Library/foobar2000-v2"
case "$args" in
    *" -t "*)
        case "$args" in
            *"$daily/running"*) [ -f "$SPL_FAKE/daily_pid" ] && cat "$SPL_FAKE/daily_pid" ;;
            *) [ -f "$SPL_FAKE/run_holder" ] && cat "$SPL_FAKE/run_holder" ;;
        esac
        exit 0
        ;;
esac
mode="$(cat "$SPL_FAKE/lsof_mode" 2>/dev/null || echo run)"
emit() { printf 'f3\na%s\nt%s\nn%s\n' "$1" "$2" "$3"; }
echo "p1"
if [ "$mode" != "none" ]; then
    emit u REG "$run_profile/running"
    emit u REG "$run_profile/config.sqlite"
    emit u REG "$run_profile/metadb.sqlite"
fi
case "$mode" in
    daily) emit r REG "$daily/config.sqlite" ;;
    media) emit w REG "/Volumes/music/album/track.flac" ;;
    library) emit w REG "$SPL_FAKE/home/Library/Caches/something" ;;
esac
exit 0
EOF

    cat > "$STUBS/kill" <<'EOF'
#!/bin/bash
echo "$*" >> "$SPL_FAKE/kill.log"
exec /bin/kill "$@"
EOF

    # Real df, with the available column replaced if df_kb says so.
    cat > "$STUBS/df" <<'EOF'
#!/bin/bash
if [ -f "$SPL_FAKE/df_kb" ]; then
    /bin/df "$@" | awk -v kb="$(cat "$SPL_FAKE/df_kb")" 'NR == 2 { $4 = kb } { print }'
else
    /bin/df "$@"
fi
EOF

    # Real cp, unless cp_mode says otherwise.
    cat > "$STUBS/cp" <<'EOF'
#!/bin/bash
case "$(cat "$SPL_FAKE/cp_mode" 2>/dev/null)" in
    fail) exit 1 ;;
    touch_once)
        rm -f "$SPL_FAKE/cp_mode"
        touch "$SPL_FAKE/home/Library/foobar2000-v2/config.sqlite"
        ;;
    drop) echo 1000 > "$SPL_FAKE/df_kb" ;;
esac
exec /bin/cp "$@"
EOF

    # Real stat, unless the daily side should look like another volume.
    cat > "$STUBS/stat" <<'EOF'
#!/bin/bash
if [ -f "$SPL_FAKE/stat_other_volume" ] && [ "$1" = "-f" ] && [ "$2" = "%d" ]; then
    case "$3" in "$SPL_FAKE/home/Library/"*) echo 1; exit 0 ;; esac
fi
exec /usr/bin/stat "$@"
EOF

    printf '#!/bin/bash\nexit 0\n' > "$STUBS/log"
    printf '#!/bin/bash\nexit 0\n' > "$STUBS/ioreg"
    chmod +x "$STUBS"/*
}

# ------------------------------------------------------------------------- fake tree

make_db() {
    /usr/bin/sqlite3 "$1" "PRAGMA journal_mode=DELETE; CREATE TABLE t(a); INSERT INTO t VALUES (1);" > /dev/null
}

write_fake_tree() {
    local name
    mkdir -p "$DAILY/library-v2.0/AAAA" "$DAILY/playlists-v2.0/backup_x" "$DAILY/waveform_cache" \
        "$DAILY/user-components" "$DAILY/.jl-install" "$FAKE_HOME/Projects" "$OUTSIDE"
    make_db "$DAILY/config.sqlite"
    make_db "$DAILY/metadb.sqlite"
    make_db "$DAILY/radio.sqlite"
    make_db "$DAILY/library-v2.0/AAAA/content.sqlite"
    make_db "$DAILY/playlists-v2.0/playlist-1-props.sqlite"
    make_db "$DAILY/playlists-v2.0/backup_x/old-props.sqlite"
    printf 'g1:one\ng2:two\n' > "$DAILY/playlists-v2.0/index.txt"
    echo fplite > "$DAILY/playlists-v2.0/playlist-1.fplite"
    echo fplite > "$DAILY/playlists-v2.0/backup_x/old.fplite"
    echo folders > "$DAILY/library-v2.0/folders"
    echo cache > "$DAILY/waveform_cache/big.bin"
    echo version > "$DAILY/version.txt"
    echo large > "$DAILY/LargeFieldsConfig-v2.txt"
    echo yaml > "$DAILY/foo_plorg.yaml"
    echo json > "$DAILY/plorg_volume_uuids.json"
    echo bad > "$DAILY/config.sqlite.bad"
    echo x > "$DAILY/.jl-install/x"
    : > "$DAILY/running"
    cat > "$DAILY/UI-Layout.txt" <<'EOF'
splitter horizontal style=thin
 tabs
  foo_plorg tab-name="Plorg"
  playlist-picker tab-name="fb pl"
 simplaylist
 tabs
  artist_biography tab-name="Bio"
  lastfm_scrobbler tab-name="Last.fm"
  cloud_browser tab-name="Cloud Browser"
  tidal-browser tab-name="Tidal browser"
  selection-properties sections=metadata tab-name="Now Playing"
EOF
    for name in foo_jl_album_art foo_jl_effects_dsp foo_jl_playback_controls foo_jl_queue_manager \
        foo_jl_spectrum foo_jl_vectorscope foo_jl_wave_seekbar foo_input_gme foo_openmpt54 \
        foo_jl_plorg foo_jl_tidal foo_jl_scrobble foo_jl_cloud_streamer foo_jl_biography foo_jl_bpm \
        foo_jl_shell foo_jl_simplaylist foo_jl_unknown; do
        mkdir -p "$DAILY/user-components/$name/$name.component"
        echo binary > "$DAILY/user-components/$name/$name.component/binary"
    done

    mkdir -p "$COMPONENT/Contents/MacOS"
    echo "SPL_PROBE_PLAN" > "$COMPONENT/Contents/MacOS/foo_jl_simplaylist"

    plutil -create xml1 "$FAKE/prefs.plist"
    plutil -insert "NSWindow Frame foobar2000-main" -string "1 2 3 4 0 0 9 9 " "$FAKE/prefs.plist"
    plutil -insert "NSSplitView Subview Frames split-a" -json '["0.000000, 0.000000, 10.000000, 20.000000, NO, NO"]' "$FAKE/prefs.plist"
    plutil -insert "lastOpenPage" -string "page" "$FAKE/prefs.plist"

    # The fake app. What it does is set by app_mode.
    mkdir -p "$APP_DIR/Contents/MacOS"
    cat > "$APP_DIR/Contents/MacOS/foobar2000" <<'EOF'
#!/bin/bash
out="$(dirname "$SPL_PROBE_PLAN")"
mode="$(cat "$SPL_FAKE/app_mode" 2>/dev/null || echo quit)"
echo "$$" > "$out/probe.pid"
events="$out/events-$$.tsv"
case "$mode" in
    hang) exec sleep 300 ;;
    refuse) echo "reason outside" > "$out/refused.txt"; exec sleep 300 ;;
    crash) printf '# spl_probe\t1\n' > "$events"; exit 1 ;;
esac
touch "$HOME/Library/foobar2000-v2/new-file"
{
    printf '# spl_probe\t1\n'
    printf '100\tcomp_loaded\t1\t0\t0\t0\n'
    printf '200\ton_init\t1\t0\t0\t0\n'
    printf '# smoke\t1\tprofile=%s\n' "$HOME/Library/foobar2000-v2"
    printf '# smoke\t1\thome=%s\n' "$HOME"
    printf '# smoke\t1\tplaylists=%s\n' "$(cat "$SPL_FAKE/app_playlists" 2>/dev/null || echo 2)"
    printf '# smoke\t1\tis_playing=0\n# smoke\t1\tguard_stops=0\n'
    printf '# smoke\t1\tdraw_fired=%s\n' "$(cat "$SPL_FAKE/app_draw" 2>/dev/null || echo 1)"
    printf '# smoke\t1\tordered_front=0\n# smoke\t1\tocclusion_state=8194\n# smoke\t1\tmodal=0\n'
    printf '# window\t1\tfoobar2000-main\t5 6 7 8 0 0 9 9 \n'
    printf '# split\t1\tsplit-a\t0.000000, 0.000000, 11.000000, 21.000000;\n'
    printf '# plan_done\t1\ttrials=1 then=quit\n'
    printf '# trial\tquit\tloadavg=0 0 0\n'
} > "$events"
sleep 2
EOF
    chmod +x "$APP_DIR/Contents/MacOS/foobar2000"
}

# --------------------------------------------------------------------------- helpers

# Runs the driver: env assignments, then "--", then its arguments. Sets STATUS and OUTPUT.
drive() {
    local -a assignments=()
    while [ "$1" != "--" ]; do
        assignments+=("$1")
        shift
    done
    shift
    OUTPUT="$(env HOME="$FAKE_HOME" PATH="$STUBS:$REAL_PATH" SPL_PROBE_SELF_TEST=1 SPL_PROBE_STUBS="$STUBS" \
        SPL_FAKE="$FAKE" SPL_PROBE_TEST_APP="$APP_DIR" SPL_PROBE_TEST_COMPONENT="$COMPONENT" \
        SPL_PROBE_TEST_SETTLE_SECONDS=2 SPL_PROBE_TEST_SETTLE_SLEEP=1 \
        ${assignments[@]+"${assignments[@]}"} "$DRIVER" "$@" 2>&1)"
    STATUS=$?
}

# expect <label> <status> <env...> -- <args...>
expect() {
    local label="$1" want="$2"
    shift 2
    drive "$@"
    if [ "$STATUS" = "$want" ]; then
        ok
    else
        bad "$label: exit $STATUS, wanted $want"
        printf '%s\n' "$OUTPUT" | sed 's/^/    /'
    fi
}

output_has() {
    if grep -Fq -- "$2" <<< "$OUTPUT"; then ok; else bad "$1: output lacks '$2'"; printf '%s\n' "$OUTPUT" | sed 's/^/    /'; fi
}

exists() { if [ -e "$2" ]; then ok; else bad "$1: missing $2"; fi; }
absent() { if [ ! -e "$2" ]; then ok; else bad "$1: should not exist: $2"; fi; }
same() { if [ "$2" = "$3" ]; then ok; else bad "$1: '$2' != '$3'"; fi; }

# Everything about the fake daily tree that a write would change.
daily_fingerprint() {
    (cd "$DAILY" && find . -type f -print0 | xargs -0 stat -f '%Fm %z %N' | sort)
    (cd "$DAILY" && find . -type f -print0 | xargs -0 shasum | sort -k2)
}

# A file the refused command must leave alone, in a target outside the root.
canary_check() {
    local label="$1" want
    want="$(cat "$OUTSIDE/canary/file" 2>/dev/null)"
    same "$label: canary untouched" "$want" "canary"
    if [ "$(find "$OUTSIDE" -mindepth 1 | wc -l | tr -d ' ')" = "2" ]; then ok; else bad "$label: something new under the outside folder"; find "$OUTSIDE" -mindepth 1; fi
}

reset_outside() {
    /bin/rm -rf "$OUTSIDE"
    mkdir -p "$OUTSIDE/canary"
    echo canary > "$OUTSIDE/canary/file"
}

clear_flags() {
    rm -f "$FAKE/cp_mode" "$FAKE/df_kb" "$FAKE/stat_other_volume" "$FAKE/lsof_mode" "$FAKE/app_mode" \
        "$FAKE/kill.log" "$FAKE/run_holder" "$FAKE/app_playlists" "$FAKE/app_draw"
}

kill_fakes() {
    local pid
    [ -f "$FAKE/pids" ] || return 0
    while read -r pid; do /bin/kill "$pid" 2>/dev/null; done < "$FAKE/pids"
    rm -f "$FAKE/pids"
}
trap kill_fakes EXIT

write_stubs
write_fake_tree
echo "$$" > "$FAKE/daily_pid"

# ------------------------------------------------------------------------ the driver

section "static: the script has one way to delete, copy, query and kill"
BODY="$(grep -v '^[[:space:]]*#' "$DRIVER")"
same "one rm -rf" "$(grep -c 'rm -rf' <<< "$BODY")" "1"
same "one sqlite3 call" "$(grep -c '"\$SQLITE" -readonly' <<< "$BODY")" "1"
same "one cp" "$(grep -cE '(^[[:space:]]*|[;&|][[:space:]]*)cp ' <<< "$BODY")" "1"
same "no app-wide kill" "$(grep -cE 'killall|pkill|osascript' <<< "$BODY")" "0"
same "kill only through KILL_BIN" "$(grep -cE '(^[[:space:]]*|[;&|][[:space:]]*)kill [^-]' <<< "$BODY")" "0"

section "help"
expect "--help" 0 -- --help
output_has "--help" "Usage:"

section "mode guards"
OUTPUT="$(env HOME="$FAKE_HOME" PATH="$STUBS:$REAL_PATH" "$DRIVER" status 2>&1)"; STATUS=$?
same "a fake HOME without test mode is refused" "$STATUS" "1"
OUTPUT="$(env HOME="$FAKE_HOME" PATH="$REAL_PATH" SPL_PROBE_SELF_TEST=1 "$DRIVER" status 2>&1)"; STATUS=$?
same "test mode without stubs is refused" "$STATUS" "1"
OUTPUT="$(env HOME="$FAKE_HOME" PATH="$REAL_PATH" SPL_PROBE_SELF_TEST=1 SPL_PROBE_STUBS="$FAKE/empty" "$DRIVER" status 2>&1)"; STATUS=$?
same "test mode with an empty stub folder is refused" "$STATUS" "1"
OUTPUT="$(env PATH="$STUBS:$REAL_PATH" SPL_PROBE_SELF_TEST=1 SPL_PROBE_STUBS="$STUBS" "$DRIVER" status 2>&1)"; STATUS=$?
same "test mode with the real HOME is refused" "$STATUS" "1"

section "every destructive command refuses a path outside the probe root"
reset_outside
expect "recovery" 1 "SPL_PROBE_TEST_RECOVERY=$OUTSIDE/canary" -- recovery
output_has "recovery" "outside"
canary_check "recovery"
expect "base" 1 "SPL_PROBE_TEST_BASE=$OUTSIDE/canary" -- base --replace
output_has "base" "outside"
canary_check "base"
expect "reset, run" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- reset
output_has "reset, run" "outside"
canary_check "reset, run"
expect "reset, base" 1 "SPL_PROBE_TEST_BASE=$OUTSIDE/canary" -- reset
output_has "reset, base" "outside"
canary_check "reset, base"
expect "launch, run" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- launch name1
output_has "launch, run" "outside"
canary_check "launch, run"
expect "wait, run" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- wait name1
output_has "wait, run" "outside"
canary_check "wait, run"
expect "kill-run, run" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- kill-run name1
output_has "kill-run, run" "outside"
canary_check "kill-run, run"
expect "smoke-check, run" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- smoke-check name1
output_has "smoke-check, run" "outside"
canary_check "smoke-check, run"

for command in manifest-before manifest-diff prefs-before prefs-diff launch wait smoke-check kill-run; do
    expect "$command, out folder" 1 "SPL_PROBE_TEST_OUTS=$OUTSIDE/canary" -- "$command" name1
    output_has "$command, out folder" "outside"
    canary_check "$command, out folder"
    for name in ../../../outside/canary /tmp .. . "" "a/b" "a b" ".hidden"; do
        expect "$command, name '$name'" 1 -- "$command" "$name"
        output_has "$command, name '$name'" "a run name is"
    done
done
canary_check "after the run names"

# The root's own neighbours and tricks, through the guard itself: a target can only come
# from the seam here, so each is a target for reset.
for target in "$ROOT" "$ROOT/" "$ROOT-evil/run" "$ROOT/../outside" "$ROOT/run/../.." "$ROOT//run" "$FAKE_HOME" "/" "$DAILY" "$DAILY/config.sqlite"; do
    expect "reset, target '$target'" 1 "SPL_PROBE_TEST_RUN=$target" -- reset
done
exists "the fake daily profile survives" "$DAILY/config.sqlite"

mkdir -p "$ROOT"
ln -s "$OUTSIDE/canary" "$ROOT/run"
expect "reset, run is a symlink out of the root" 1 -- reset
output_has "symlinked run" "symlink"
canary_check "symlinked run"
rm "$ROOT/run"
/bin/rm -rf "$ROOT/out"
ln -s "$OUTSIDE/canary" "$ROOT/out"
expect "prefs-before, out is a symlink out of the root" 1 -- prefs-before name1
output_has "symlinked out" "symlink"
canary_check "symlinked out"
rm "$ROOT/out"
ln -s "$OUTSIDE/canary" "$ROOT/base"
expect "base --replace, base is a symlink out of the root" 1 -- base --replace
output_has "symlinked base" "symlink"
canary_check "symlinked base"
/bin/rm -rf "$ROOT"
ln -s "$OUTSIDE/canary" "$ROOT"
expect "prefs-before, the root itself is a symlink" 1 -- prefs-before name1
canary_check "symlinked root"
rm "$ROOT"

section "recovery"
FINGERPRINT="$(daily_fingerprint)"
expect "recovery" 0 -- recovery
exists "recovery has the profile" "$ROOT/recovery/foobar2000-v2/config.sqlite"
exists "recovery has the extras" "$ROOT/recovery/foobar2000-v2/plorg_volume_uuids.json"
exists "recovery has the backups" "$ROOT/recovery/foobar2000-v2/playlists-v2.0/backup_x/old.fplite"
exists "recovery has dot folders" "$ROOT/recovery/foobar2000-v2/.jl-install/x"
exists "recovery has the prefs" "$ROOT/recovery/defaults.plist"
absent "recovery skips the waveform cache" "$ROOT/recovery/foobar2000-v2/waveform_cache"
absent "no tmp left" "$ROOT/recovery.tmp"
same "the root is private" "$(stat -f %Lp "$ROOT")" "700"
same "recovery doesn't change the daily files" "$(daily_fingerprint)" "$FINGERPRINT"
expect "recovery twice is refused" 1 -- recovery
output_has "recovery twice" "stays until"
/bin/rm -rf "$ROOT/recovery"

section "base"
expect "base" 0 -- base
B="$ROOT/base/Library/foobar2000-v2"
for name in config.sqlite metadb.sqlite UI-Layout.txt version.txt LargeFieldsConfig-v2.txt \
    library-v2.0/folders library-v2.0/AAAA/content.sqlite playlists-v2.0/index.txt \
    playlists-v2.0/playlist-1.fplite playlists-v2.0/playlist-1-props.sqlite; do
    exists "base has $name" "$B/$name"
done
for name in running waveform_cache foo_plorg.yaml plorg_volume_uuids.json .jl-install config.sqlite.bad \
    radio.sqlite playlists-v2.0/backup_x; do
    absent "base skips $name" "$B/$name"
done
for name in foo_jl_album_art foo_jl_effects_dsp foo_jl_playback_controls foo_jl_queue_manager \
    foo_jl_spectrum foo_jl_vectorscope foo_jl_wave_seekbar foo_input_gme foo_openmpt54; do
    exists "base has $name" "$B/user-components/$name"
done
for name in foo_jl_plorg foo_jl_tidal foo_jl_scrobble foo_jl_cloud_streamer foo_jl_biography foo_jl_bpm \
    foo_jl_shell foo_jl_simplaylist foo_jl_unknown; do
    absent "base skips $name" "$B/user-components/$name"
done
output_has "base" "neither list, not cloned: foo_jl_unknown"
output_has "base" "panels removed from the clone's layout: 5"
same "excluded panels are gone from the clone's layout" "$(grep -cE 'foo_plorg|artist_biography|lastfm_scrobbler|cloud_browser|tidal-browser' "$B/UI-Layout.txt")" "0"
same "other panels stay" "$(grep -cE 'playlist-picker|simplaylist|selection-properties' "$B/UI-Layout.txt")" "3"
same "the daily layout keeps them" "$(grep -cE 'foo_plorg|artist_biography|lastfm_scrobbler|cloud_browser|tidal-browser' "$DAILY/UI-Layout.txt")" "5"
same "base doesn't change the daily files" "$(daily_fingerprint)" "$FINGERPRINT"
expect "base twice is refused" 1 -- base
output_has "base twice" "stays frozen"
expect "base --replace" 0 -- base --replace

section "clones only, and consistency"
/bin/rm -rf "$ROOT/base"
echo fail > "$FAKE/cp_mode"
expect "cp -c fails: no-go, no fallback" 2 -- base
output_has "cp fails" "cp -c failed"
absent "cp fails: no base" "$ROOT/base"
clear_flags
touch "$FAKE/stat_other_volume"
expect "another volume is refused" 1 -- base
output_has "another volume" "not on one volume"
absent "another volume: no base" "$ROOT/base"
clear_flags
echo 20000000 > "$FAKE/df_kb"
echo drop > "$FAKE/cp_mode"
expect "free space falling during the clone is refused" 1 -- base
output_has "free space falling" "may not be one"
absent "free space falling: no base" "$ROOT/base"
clear_flags

: > "$DAILY/metadb.sqlite-journal"
expect "a journal beside a database: no-go" 2 -- base
output_has "journal" "a journal is beside a database"
absent "journal: no base" "$ROOT/base"
expect "a journal, recovery too" 2 -- recovery
absent "journal: no recovery" "$ROOT/recovery"
rm -f "$DAILY/metadb.sqlite-journal"

: > "$DAILY/playlists-v2.0/playlist-1-props.sqlite-wal"
expect "a wal beside a playlist database: no-go" 2 -- base
rm -f "$DAILY/playlists-v2.0/playlist-1-props.sqlite-wal"

echo touch_once > "$FAKE/cp_mode"
expect "a change during the clone: retried, then fine" 0 -- base
output_has "change during clone" "a daily file changed during the clone"
output_has "change during clone" "consistent on attempt 2"
exists "retried base exists" "$ROOT/base/Library/foobar2000-v2/config.sqlite"
clear_flags
/bin/rm -rf "$ROOT/base"

SAVED="$FAKE/saved.sqlite"
/bin/cp -p "$DAILY/library-v2.0/AAAA/content.sqlite" "$SAVED"
echo "not a database, long enough to be read as a header at all" > "$DAILY/library-v2.0/AAAA/content.sqlite"
expect "quick_check failing: no-go" 2 -- base
output_has "quick_check" "quick_check failed"
absent "quick_check: no base" "$ROOT/base"
/bin/cp -p "$SAVED" "$DAILY/library-v2.0/AAAA/content.sqlite"

/bin/cp -p "$DAILY/config.sqlite" "$SAVED"
/usr/bin/sqlite3 "$DAILY/config.sqlite" "PRAGMA journal_mode=WAL;" > /dev/null
expect "journal_mode not delete: no-go" 2 -- base
output_has "journal_mode" "journal_mode of config.sqlite"
/bin/cp -p "$SAVED" "$DAILY/config.sqlite"
rm -f "$DAILY/config.sqlite-wal" "$DAILY/config.sqlite-shm"

ln -s /etc/hosts "$DAILY/playlists-v2.0/absolute-link"
expect "an absolute symlink in the copy is refused" 1 -- base
output_has "symlink" "absolute symlink"
rm -f "$DAILY/playlists-v2.0/absolute-link"
/bin/rm -rf "$ROOT/base.tmp"

expect "base again, for what follows" 0 -- base
FINGERPRINT="$(daily_fingerprint)"

section "reset"
expect "no probe build: refused" 1 "SPL_PROBE_TEST_COMPONENT=$FAKE/none.component" -- reset
output_has "no probe build" "no probe build"
absent "no probe build: no run copy" "$ROOT/run"
mkdir -p "$FAKE/normal.component/Contents/MacOS"
echo normal > "$FAKE/normal.component/Contents/MacOS/foo_jl_simplaylist"
expect "a normal build: refused" 1 "SPL_PROBE_TEST_COMPONENT=$FAKE/normal.component" -- reset
output_has "a normal build" "not a probe build"
echo 1000 > "$FAKE/df_kb"
expect "below the free-space floor: refused" 1 -- reset
output_has "reset floor" "below the floor"
absent "below the floor: no run copy" "$ROOT/run"
clear_flags
expect "reset" 0 -- reset
R="$ROOT/run/Library/foobar2000-v2"
exists "run has the clone" "$R/config.sqlite"
exists "run has the probe build" "$R/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist"
touch "$R/running"
touch "$R/stale"
echo 12345 > "$FAKE/run_holder"
expect "a held run copy isn't reset" 1 -- reset
output_has "held run copy" "holds the run copy's lock"
exists "held run copy is still there" "$R/stale"
clear_flags
expect "reset replaces the run copy" 0 -- reset
absent "the old run copy has gone" "$R/stale"

section "manifest"
expect "manifest-diff needs a before" 1 -- manifest-diff m1
expect "manifest-before" 0 -- manifest-before m1
expect "no change" 0 -- manifest-diff m1
same "status clean" "$(cat "$ROOT/out/m1/manifest-diff.status")" "clean"
sleep 0.01
touch "$DAILY/playlists-v2.0/playlist-1.fplite"
expect "a changed playlist file is a stop" 3 -- manifest-diff m1
same "status changed" "$(cat "$ROOT/out/m1/manifest-diff.status")" "changed"
expect "manifest-before" 0 -- manifest-before m2
echo more >> "$DAILY/user-components/foo_jl_tidal/foo_jl_tidal.component/binary"
expect "a changed component is a stop" 3 -- manifest-diff m2
expect "manifest-before" 0 -- manifest-before m3
rm "$DAILY/foo_plorg.yaml"
expect "a removed file is a stop" 3 -- manifest-diff m3
echo yaml > "$DAILY/foo_plorg.yaml"
FINGERPRINT="$(daily_fingerprint)"

section "prefs"
OUTM="$ROOT/out/p"
PREFS_SAVED="$FAKE/prefs.saved"
/bin/cp "$FAKE/prefs.plist" "$PREFS_SAVED"
write_probe_frames() {
    printf '# window\t1\tfoobar2000-main\t5 6 7 8 0 0 9 9 \n# split\t1\tsplit-a\t0.000000, 0.000000, 11.000000, 21.000000;\n# split\t1\tsplit-new\t1.000000, 2.000000, 3.000000, 4.000000;\n' > "$OUTM/events-1.tsv"
}
expect "prefs-before" 0 -- prefs-before p
write_probe_frames
expect "no change" 0 -- prefs-diff p
same "status clean" "$(cat "$OUTM/prefs-diff.status")" "clean"

plutil -replace "NSWindow Frame foobar2000-main" -string "5 6 7 8 0 0 9 9 " "$FAKE/prefs.plist"
plutil -replace "NSSplitView Subview Frames split-a" -json '["0.000000, 0.000000, 11.000000, 21.000000, NO, NO"]' "$FAKE/prefs.plist"
plutil -insert "NSSplitView Subview Frames split-new" -json '["1.000000, 2.000000, 3.000000, 4.000000, NO, NO"]' "$FAKE/prefs.plist"
rm -f "$FAKE/defaults.log"
expect "the sandbox's frames: logged, no stop" 0 -- prefs-diff p
same "status frames" "$(cat "$OUTM/prefs-diff.status")" "frames"
output_has "frames" "FRAME changed, the sandbox's value: NSWindow Frame foobar2000-main"
output_has "frames" "FRAME added, the sandbox's value: NSSplitView Subview Frames split-new"
same "without --restore nothing is written" "$(grep -cE '^(write|delete)' "$FAKE/defaults.log")" "0"
expect "--restore puts them back" 0 -- prefs-diff p --restore
output_has "restore" "restored: 3"
same "restore wrote two and deleted one" "$(grep -cE '^(write|delete)' "$FAKE/defaults.log")" "3"
expect "after the restore: no change" 0 -- prefs-diff p
same "status clean again" "$(cat "$OUTM/prefs-diff.status")" "clean"

plutil -replace "NSWindow Frame foobar2000-main" -string "100 100 7 8 0 0 9 9 " "$FAKE/prefs.plist"
rm -f "$FAKE/defaults.log"
expect "a frame the sandbox didn't produce: logged" 0 -- prefs-diff p --restore
output_has "other frame" "not the sandbox's value, left alone"
output_has "other frame" "restored: 0"
same "a frame the sandbox didn't produce isn't written" "$(grep -cE '^(write|delete)' "$FAKE/defaults.log")" "0"
/bin/cp "$PREFS_SAVED" "$FAKE/prefs.plist"

plutil -replace "lastOpenPage" -string "other" "$FAKE/prefs.plist"
plutil -replace "NSWindow Frame foobar2000-main" -string "5 6 7 8 0 0 9 9 " "$FAKE/prefs.plist"
rm -f "$FAKE/defaults.log"
expect "any other key is a stop" 3 -- prefs-diff p --restore
output_has "other key" "STOP changed: lastOpenPage"
same "a stop writes nothing, not even the frames" "$(grep -cE '^(write|delete)' "$FAKE/defaults.log")" "0"
same "status stop" "$(cat "$OUTM/prefs-diff.status")" "stop"
/bin/cp "$PREFS_SAVED" "$FAKE/prefs.plist"

plutil -insert "foo_ui_std-tabs-ABCD" -integer 1 "$FAKE/prefs.plist"
expect "an added tabs key is a stop by default" 3 -- prefs-diff p
expect "--allow-added-tabs lets it through" 0 -- prefs-diff p --allow-added-tabs
output_has "tabs" "TABS added"
expect "--allow-added-tabs --restore removes it" 0 -- prefs-diff p --allow-added-tabs --restore
expect "after that: no change" 0 -- prefs-diff p
plutil -replace "foo_ui_std-tabs-other" -integer 1 "$FAKE/prefs.plist"
plutil -replace "foo_ui_std-tabs-other" -integer 2 "$FAKE/prefs.plist"
/bin/cp "$FAKE/prefs.plist" "$OUTM/defaults-before.plist"
plutil -replace "foo_ui_std-tabs-other" -integer 3 "$FAKE/prefs.plist"
expect "a changed tabs key stays a stop" 3 -- prefs-diff p --allow-added-tabs
/bin/cp "$PREFS_SAVED" "$FAKE/prefs.plist"

section "launch and wait"
expect "manifest-before" 0 -- manifest-before l00
expect "prefs-before" 0 -- prefs-before l00
expect "launch needs the recovery copy" 1 -- launch l00
output_has "no recovery" "run first: recovery"
absent "no recovery: nothing opened" "$FAKE/open.log"
expect "recovery, for what follows" 0 -- recovery
prepare() {
    expect "reset" 0 -- reset
    expect "manifest-before" 0 -- manifest-before "$1"
    expect "prefs-before" 0 -- prefs-before "$1"
}

expect "launch needs the before files" 1 -- launch l0
output_has "launch" "run first"
absent "launch without the before files opens nothing" "$FAKE/open.log"

prepare l1
rm -f "$FAKE/daily_pid"
expect "no daily instance: refused" 1 -- launch l1
output_has "no daily" "no running daily instance"
absent "no daily instance: nothing opened" "$FAKE/open.log"
echo "$$" > "$FAKE/daily_pid"
echo 1000 > "$FAKE/df_kb"
expect "below the floor: refused" 1 -- launch l1
output_has "launch floor" "below the floor"
absent "below the floor: nothing opened" "$FAKE/open.log"
clear_flags
touch "$R/running"
echo 12345 > "$FAKE/run_holder"
expect "a held run copy: refused" 1 -- launch l1
absent "held: nothing opened" "$FAKE/open.log"
clear_flags
expect "a bad trial kind: refused" 1 -- launch l1 --trials 'smoke,"x'
absent "bad trial: nothing opened" "$FAKE/open.log"

section "a clean smoke run"
expect "launch" 0 -- launch l1 --trials smoke
exists "the plan was written" "$ROOT/out/l1/plan.json"
same "the plan names the run copy" "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["sandbox"])' "$ROOT/out/l1/plan.json")" "$ROOT/run"
same "the plan quits" "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["then"])' "$ROOT/out/l1/plan.json")" "quit"
OPENED="$(cat "$FAKE/open.log")"
for part in "-n" "-g" "HOME=$ROOT/run" "CFFIXED_USER_HOME=$ROOT/run" "SPL_PROBE_PLAN=$ROOT/out/l1/plan.json" "-noresume"; do
    case "$OPENED" in *"$part"*) ok ;; *) bad "open lacks '$part': $OPENED" ;; esac
done
expect "launching twice under one name is refused" 1 -- launch l1
expect "wait" 0 -- wait l1 --timeout 30
absent "a clean run kills nothing" "$FAKE/kill.log"
expect "prefs-diff" 0 -- prefs-diff l1
expect "manifest-diff" 0 -- manifest-diff l1
expect "smoke-check" 0 -- smoke-check l1
output_has "smoke" "SMOKE: PASSED"
output_has "smoke" "PASS  lsof showed the run copy's running"
output_has "smoke" "PASS  lsof showed the run copy's metadb.sqlite"
output_has "smoke" "PASS  profile path is the clone's"
output_has "smoke" "PASS  playlist count 2"
output_has "smoke" "PASS  drawRect: fired"
output_has "smoke" "on_init"
same "the daily files are unchanged by the whole run" "$(daily_fingerprint)" "$FINGERPRINT"

section "smoke-check failures"
prepare l2
echo 3 > "$FAKE/app_playlists"
echo 0 > "$FAKE/app_draw"
expect "launch" 0 -- launch l2
expect "wait" 0 -- wait l2 --timeout 30
expect "prefs-diff" 0 -- prefs-diff l2
expect "manifest-diff" 0 -- manifest-diff l2
expect "wrong playlist count and no draw fail" 2 -- smoke-check l2
output_has "smoke fail" "FAIL  playlist count '3', expected 2"
output_has "smoke fail" "FAIL  drawRect: didn't fire"
clear_flags
prepare l3
expect "launch" 0 -- launch l3
expect "smoke-check while running is refused" 1 -- smoke-check l3
expect "wait" 0 -- wait l3 --timeout 30
expect "smoke-check without the diffs fails" 2 -- smoke-check l3
output_has "no diffs" "no prefs result"
output_has "no diffs" "no manifest result"

section "hang: timeout, then kill by checked pid"
prepare l4
echo hang > "$FAKE/app_mode"
expect "launch" 0 -- launch l4
PID="$(cat "$ROOT/out/l4/launch.pid")"
expect "wait times out" 2 -- wait l4 --timeout 2
output_has "hang" "timed out"
if kill -0 "$PID" 2>/dev/null; then bad "the hung process is still alive"; else ok; fi
grep -q "^$PID\$" "$FAKE/kill.log" && ok || bad "kill.log lacks the pid"
clear_flags

section "kill-run only with the lock confirmed"
prepare l5
echo hang > "$FAKE/app_mode"
expect "launch" 0 -- launch l5
PID="$(cat "$ROOT/out/l5/launch.pid")"
echo none > "$FAKE/lsof_mode"
expect "not holding the run lock: refused" 2 -- kill-run l5
output_has "unconfirmed" "refused to kill"
absent "unconfirmed: no kill" "$FAKE/kill.log"
if kill -0 "$PID" 2>/dev/null; then ok; else bad "the unconfirmed process was killed"; fi
echo run > "$FAKE/lsof_mode"
echo "$PID" > "$ROOT/out/l5/daily.pid"
expect "the recorded daily pid: refused" 2 -- kill-run l5
absent "daily pid: no kill" "$FAKE/kill.log"
echo "$$" > "$ROOT/out/l5/daily.pid"
echo "$PID" > "$FAKE/daily_pid"
expect "the pid holding the daily lock: refused" 2 -- kill-run l5
absent "daily lock: no kill" "$FAKE/kill.log"
echo "$$" > "$FAKE/daily_pid"
expect "confirmed: killed" 0 -- kill-run l5
exists "kill.log" "$FAKE/kill.log"
if kill -0 "$PID" 2>/dev/null; then bad "the confirmed process is alive"; else ok; fi
expect "kill-run again: nothing alive, fine" 0 -- kill-run l5
clear_flags

section "containment"
prepare l6
echo hang > "$FAKE/app_mode"
expect "launch" 0 -- launch l6
PID="$(cat "$ROOT/out/l6/launch.pid")"
echo daily > "$FAKE/lsof_mode"
expect "an lsof hit under the daily profile is a stop" 3 -- wait l6 --timeout 30
output_has "daily hit" "STOP (containment)"
if kill -0 "$PID" 2>/dev/null; then bad "not killed on a containment stop"; else ok; fi
exists "the hits are saved" "$ROOT/out/l6/lsof-hits.tsv"
exists "the manifest diff is saved" "$ROOT/out/l6/manifest-diff.status"
clear_flags

prepare l7
echo hang > "$FAKE/app_mode"
expect "launch" 0 -- launch l7
echo media > "$FAKE/lsof_mode"
expect "a file written outside the sandbox is a stop" 3 -- wait l7 --timeout 30
output_has "media write" "STOP (containment)"
clear_flags

prepare l8
echo refuse > "$FAKE/app_mode"
expect "launch" 0 -- launch l8
expect "the interlock refusing is a stop" 3 -- wait l8 --timeout 30
output_has "refused" "interlock refused"
clear_flags

prepare l9
echo daily > "$FAKE/lsof_mode"
echo hang > "$FAKE/app_mode"
expect "an lsof hit at launch is a stop" 3 -- launch l9
clear_flags
kill_fakes

prepare l10
echo hang > "$FAKE/app_mode"
expect "launch" 0 -- launch l10
PID="$(cat "$ROOT/out/l10/launch.pid")"
echo none > "$FAKE/lsof_mode"
expect "timeout with no confirmation: reported, left alone" 2 -- wait l10 --timeout 2
output_has "not confirmed" "NOT KILLED"
if kill -0 "$PID" 2>/dev/null; then ok; else bad "the unconfirmed process was killed on a timeout"; fi
kill_fakes
clear_flags

prepare l11
echo library > "$FAKE/lsof_mode"
expect "launch" 0 -- launch l11
expect "a write under ~/Library alone is no stop" 0 -- wait l11 --timeout 30
expect "prefs-diff" 0 -- prefs-diff l11
expect "manifest-diff" 0 -- manifest-diff l11
expect "smoke-check passes and mentions it" 0 -- smoke-check l11
output_has "library write" "writes under ~/Library"
clear_flags

section "crash"
prepare l12
echo crash > "$FAKE/app_mode"
expect "launch" 0 -- launch l12
expect "ending before the plan finished fails" 2 -- wait l12 --timeout 30
output_has "crash" "before its plan finished"
clear_flags

section "--direct"
prepare l13
expect "launch --direct" 0 -- launch l13 --direct
PID="$(cat "$ROOT/out/l13/launch.pid")"
exists "the fake app got the plan" "$ROOT/out/l13/events-$PID.tsv"
same "--direct gave it the run copy as HOME" "$(sed -n 's/^# smoke.*home=//p' "$ROOT/out/l13/events-$PID.tsv")" "$ROOT/run"
expect "wait" 0 -- wait l13 --timeout 30
clear_flags

section "status"
expect "status" 0 -- status
output_has "status" "free space:"

same "the daily files are unchanged at the end" "$(daily_fingerprint)" "$FINGERPRINT"

kill_fakes
printf 'SELF-TEST: %d passed, %d failed\n' "$PASSED" "$FAILED"
if [ "$FAILED" -ne 0 ]; then
    echo "Test tree kept: $FAKE"
    exit 2
fi
/bin/rm -rf "$FAKE"
exit 0
