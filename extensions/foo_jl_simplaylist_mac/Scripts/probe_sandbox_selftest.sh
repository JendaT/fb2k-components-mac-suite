#!/bin/bash
#
# probe_sandbox_selftest.sh - Checks probe_sandbox.sh's guards against a fake tree. Run it
# through ./Scripts/probe_sandbox.sh --self-test [dir].
#
# Every driver run below gets a fake HOME, so all its derived paths are in the fake tree,
# and stubs first on PATH for every command that reaches the real world: defaults, open,
# lsof, pgrep, ps, kill, log, ioreg, mount. The driver refuses to run in this mode with the real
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
# With its start time: a long run's pids come round, and another process can hold a fake's pid once it has ended.
echo "$!|$(/bin/ps -o lstart= -p "$!" 2>/dev/null)" >> "$SPL_FAKE/pids"
EOF

    # Each live fake once: a long run can come round to a pid the file holds already, from a fake that has ended, and
    # then another process may hold it (one launch saw a fake's pid and its neighbour's), which only its start time tells
    # apart.
    cat > "$STUBS/pgrep" <<'EOF'
#!/bin/bash
[ -f "$SPL_FAKE/pids" ] || exit 1
while IFS='|' read -r pid started; do
    [ -n "$started" ] && kill -0 "$pid" 2>/dev/null && [ "$(/bin/ps -o lstart= -p "$pid" 2>/dev/null)" = "$started" ] && echo "$pid"
done < "$SPL_FAKE/pids" | sort -u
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
    [ "$mode" = no_config ] || emit u REG "$run_profile/config.sqlite"
    emit u REG "$run_profile/metadb.sqlite"
fi
case "$mode" in
    daily) emit r REG "$daily/config.sqlite" ;;
    media) emit w REG "/Volumes/music/album/track.flac" ;;
    library) emit w REG "$SPL_FAKE/home/Library/Caches/something" ;;
    mount_read) emit r REG "$SPL_FAKE/mount/album/track.flac" ;;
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
    touch_shell)
        rm -f "$SPL_FAKE/cp_mode"
        touch "$SPL_FAKE/home/Library/foobar2000-v2/user-components/foo_jl_shell/foo_jl_shell.component/Contents/MacOS/foo_jl_shell"
        ;;
    alter_copy)
        rm -f "$SPL_FAKE/cp_mode"
        /bin/cp "$@" || exit 1
        for last; do :; done
        echo altered >> "$last/foo_jl_shell.component/Contents/MacOS/foo_jl_shell"
        exit 0
        ;;
esac
exec /bin/cp "$@"
EOF

    # Real cmp, unless cmp_fail says a read-back should differ.
    cat > "$STUBS/cmp" <<'EOF'
#!/bin/bash
[ ! -f "$SPL_FAKE/cmp_fail" ] || exit 1
exec /usr/bin/cmp "$@"
EOF

    # Real stat, unless the daily side should look like another volume.
    cat > "$STUBS/stat" <<'EOF'
#!/bin/bash
if [ -f "$SPL_FAKE/stat_other_volume" ] && [ "$1" = "-f" ] && [ "$2" = "%d" ]; then
    case "$3" in "$SPL_FAKE/home/Library/"*) echo 1; exit 0 ;; esac
fi
exec /usr/bin/stat "$@"
EOF

    # Real mount, for the APFS check, with the machine's smbfs lines swapped for the fake's: mount_smb holds the fake share's
    # mounts (K19's census), so no run here sees a real share. mount_fail makes it fail.
    cat > "$STUBS/mount" <<'EOF'
#!/bin/bash
[ ! -f "$SPL_FAKE/mount_fail" ] || exit 1
/sbin/mount "$@" | grep -v ' (smbfs[,)]'
[ ! -f "$SPL_FAKE/mount_smb" ] || cat "$SPL_FAKE/mount_smb"
exit 0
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
    /usr/bin/sqlite3 "$DAILY/config.sqlite" "CREATE TABLE configInts(name TEXT PRIMARY KEY, value INTEGER);
        INSERT INTO configInts VALUES('core.activePlaylistIndex', 0);
        CREATE TABLE configStrings(name TEXT PRIMARY KEY, value TEXT);
        INSERT INTO configStrings VALUES('mac.volume.BBBBBBBB-0000-0000-0000-000000000001.originalPath', '/Volumes/music');
        CREATE TABLE configBlobs(name TEXT PRIMARY KEY, value BLOB);
        INSERT INTO configBlobs VALUES('mac.volume.BBBBBBBB-0000-0000-0000-000000000001.bookmark', x'626f6f6b');
        INSERT INTO configBlobs VALUES('mac.volume.BBBBBBBB-0000-0000-0000-000000000002.bookmark', x'626f6f6b');
        INSERT INTO configBlobs VALUES('cfg_var.CCCCCCCC-0000-0000-0000-000000000001', x'00');" > /dev/null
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
    mkdir -p "$DAILY/simplaylist_layout/art" "$DAILY/simplaylist_layout/art.trash.1.2"
    echo layout > "$DAILY/simplaylist_layout/AAAAAAAA-0000-0000-0000-000000000001.json"
    echo cover > "$DAILY/simplaylist_layout/art/0123456789abcdef0123456789abcdef.art"
    echo cover > "$DAILY/simplaylist_layout/art.trash.1.2/0123456789abcdef0123456789abcdef.art"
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
    # The shell as an install leaves it, for prepare-run --add-component: a bundle with its Info.plist and binary, and a
    # link inside it.
    local shell="$DAILY/user-components/foo_jl_shell/foo_jl_shell.component/Contents"
    mkdir -p "$shell/MacOS" "$shell/Resources"
    plutil -create xml1 "$shell/Info.plist"
    plutil -insert CFBundleExecutable -string foo_jl_shell "$shell/Info.plist"
    plutil -insert CFBundleShortVersionString -string 0.1.3 "$shell/Info.plist"
    echo "shell binary" > "$shell/MacOS/foo_jl_shell"
    ln -s ../MacOS "$shell/Resources/current"

    mkdir -p "$COMPONENT/Contents/MacOS"
    echo "SPL_PROBE_PLAN" > "$COMPONENT/Contents/MacOS/foo_jl_simplaylist"

    plutil -create xml1 "$FAKE/prefs.plist"
    plutil -insert "NSWindow Frame foobar2000-main" -string "1 2 3 4 0 0 9 9 " "$FAKE/prefs.plist"
    plutil -insert "NSSplitView Subview Frames split-a" -json '["0.000000, 0.000000, 10.000000, 20.000000, NO, NO"]' "$FAKE/prefs.plist"
    plutil -insert "lastOpenPage" -string "page" "$FAKE/prefs.plist"

    # What the fake app does with a plan of timing, fixture or shots trials: writes what the
    # probe would, and for fixtures, the files the host would.
    cat > "$FAKE/fake_trials.py" <<'EOF'
import hashlib, importlib.util, json, os, re, sqlite3, struct, sys, zlib

plan_path, events_path, mode, home = sys.argv[1:5]
fake = os.environ["SPL_FAKE"]
with open(plan_path) as f:
    plan = json.load(f)
lists = os.path.join(home, "Library/foobar2000-v2/playlists-v2.0")
lines = ["# spl_probe\t1", "# main_thread\t1", "t_ns\tevent\tthread\ta\tb\tc", "1000\tproc_start\t1\t0\t0\t0"]
now = 2000000
# An in-flight trial's quit in its query, which takes no in-process census (A1): the probe's quitInQuery doesn't.
inflight_quit = False

def ev(name, a=0, b=0, c=0):
    global now
    now += 1000000
    lines.append("%d\t%s\t1\t%d\t%d\t%d" % (now, name, a, b, c))

def write_png(path, red):
    width, height = 4, 3
    raw = (b"\0" + bytes((red, 20, 30, 255)) * width) * height

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw)))
        f.write(chunk(b"IEND", b""))

# W2's bound steps, as a build that acts on jl_bind would write them, and with mode bound_follow as one that doesn't: its
# panels show the active playlist (the negative control's shape). pair: panel 0 bound to the 10k fixture, panel 1 to the
# 50k one; mixed: panel 0 Active, panel 1 bound to the 10k fixture. W5's drag steps (K6): drag_bound reads the drag of the
# panel bound to the 50k fixture (in mixed, the bound one) with S active, then makes the 10k fixture active, and
# drag_bound_active reads the drag of the panel bound to it.
BOUND_STEPS = ("bound_start", "switch", "edit_active", "edit_bound", "select_active", "select_bound", "undo_bound",
               "queue_bound", "focus_bound", "focus_active", "drag_bound", "drag_bound_active", "put_back")
DRAG_STEPS = ("drag_bound", "drag_bound_active")

def bound_lines(trial):
    global now
    mixed = trial.get("bound_layout") == "mixed"
    follow = mode == "bound_follow"
    host = {"f10k_count": 10000, "f10k_order": "1010101010101010", "f50k_count": 50000, "f50k_order": "5050505050505050"}
    s_count = {"bound_start": "gone", "switch": "20", "put_back": "gone"}
    for step in BOUND_STEPS:
        now += 1000000
        active = "other" if step in ("bound_start", "put_back") else "f10k" if step in DRAG_STEPS else "scratch"
        edited = step in ("edit_bound", "select_active", "select_bound")
        record = dict(host, f10k_count=10001 if edited else 10000, f10k_order="1011101110111011" if edited else "1010101010101010")
        queued = 5 if step in ("queue_bound", "focus_bound", "focus_active") + DRAG_STEPS and not mixed else 0
        driven, why = (0, "no_panel") if step == "focus_active" and not mixed else (1, "-")
        selection = {"focus_bound": 5, "focus_active": 3 if mixed else 5, "select_bound": 5}.get(step, 3 if active == "scratch" and step not in ("switch", "edit_active", "edit_bound") else 0)
        # select_bound makes B first responder before its click, and in mixed (B is A) it stays so through queue_bound:
        # Properties has the 5, then what undo_bound put back.
        if mixed and not follow and step in ("undo_bound", "queue_bound"):
            selection = 0
        # W6f: edit_bound makes A first responder, then adds a track selected, which its set after the edit gives
        # Properties; A stays first responder through select_active.
        if not follow and step in ("edit_bound", "select_active"):
            selection = 1
        pre = ("-", "-")
        if mixed and step == "focus_bound":
            pre = ("3" if follow else "5", "3")
        elif step == "select_bound":
            pre = ("3", "3") if follow else ("1", "1") if mixed else ("0", "0")
        elif step == "edit_bound":
            pre = ("0", "0")
        drag = ("-",) * 5
        if step in DRAG_STEPS:
            first = step == "drag_bound"
            # What the dragged panel shows: its own playlist, or with bound_follow the active one (S, then the 10k fixture).
            source = ("scratch" if first else "f10k") if follow else ("f50k" if first and not mixed else "f10k")
            drag = ("5" if follow or not first else "0", source, source, "5", "scratch" if first else "f10k")
        lines.append("# panels_step\t%d\tstep=%s settle=ok waited_ms=1100 panels=2" % (now, step))
        lines.append("# bound_step\t%d\tstep=%s settle=ok driven=%d why=%s via=-1 active=%s s_count=%s f10k_count=%d f10k_order=%s f10k_undo=0 f50k_count=%d f50k_order=%s f50k_undo=0 queue=%d queue_f10k=0 queue_f50k=%d queue_s=0 selection=%d restored=%d pre_sel=%s pre_selection=%s drag_indices=%s drag_source=%s drag_ref=%s drag_paths=%s drag_active=%s"
                     % ((now, step, driven, why, active, s_count.get(step, "21"), record["f10k_count"], record["f10k_order"],
                         record["f50k_count"], record["f50k_order"], queued, queued, selection, 1 if follow and step == "put_back" else 0,
                         pre[0], pre[1]) + drag))
        for i in (0, 1):
            plain = mixed and i == 0
            ref = active if plain or follow else ("f10k" if mixed or i == 0 else "f50k")
            tens = (mixed and i == 1) or (not mixed and i == 0)
            count = 10001 if tens and edited else (10000 if tens else 50000)
            sel = 5 if step in ("select_bound", "undo_bound", "queue_bound", "focus_bound", "focus_active") + DRAG_STEPS and not mixed and i == 1 else 0
            # W6f: A's track added selected at edit_bound, until undo_bound (in mixed, select_bound's click) takes it back.
            if tens and not follow and step in ("edit_bound", "select_active", "select_bound"):
                sel = 1
            # In mixed, B is A: undo_bound takes select_bound's 5 back and focus_bound selects them again.
            if mixed and i == 1 and step in ("select_bound", "focus_bound", "focus_active"):
                sel = 5
            if plain:
                count, sel = (4000 if active == "other" else 10000 if active == "f10k" else 21), (3 if step in BOUND_STEPS[4:10] else 0)
            opens = (1 if step == "bound_start" else 4 if step == "put_back" else 3 if step in DRAG_STEPS else 2) if plain else 1
            # W7: a bound panel's band above its header, the list under both; none on the Active panel, nor on a build that
            # doesn't act on jl_bind.
            banded = not plain and not follow
            frame = ("56.00", "574.00", "name", "28.00") if banded else ("28.00", "602.00", "-", "0.00")
            lines.append("# panel\t%d\tstep=%s i=%d host=0 slot=- chrome=full bind=%s hidden=0 frame_px=%d,56,8,4 fill=1 blur=0 header_hidden=0 header_accent=0 scroll_top=%s scroll_h=%s clip_w=1028.00 content_w=1000.00 band_pt=28.00 fill_index=-1 stored_fill_w=-1 alpha0_pct=0.0 bg_rgb=30,30,30 art_in_view=4 art_held=4 art_noart=0 art_unanswered=0 art_held_placeholder=0 draws=%d style=0 ref=%s count=%d top_index=0 active=%d sel=%d focus=-1 opens=%d rows_hash=%s text_ok=%d band=%s band_h=%s header_h=28.00 bind_form=%s bind_ref=%s s_differs=%s"
                         % (now, step, i, "active" if plain else "guid", i * 4, frame[0], frame[1],
                            1 if step == "edit_bound" and tens else 0, ref,
                            count, 1 if plain else 0, sel, opens, "a0a0a0a0a0a0a0a0" if tens else "b0b0b0b0b0b0b0b0",
                            0 if follow else 1, frame[2], frame[3], "-" if plain else "braces",
                            "-" if plain else ("f10k" if tens else "f50k"), "-" if active == "other" else "1"))
        name = "panels-%s.png" % step
        write_png(os.path.join(os.path.dirname(plan_path), name), 40)
        lines.append("# panels_png\t%d\tstatus=ok file=%s w=4 h=3" % (now, name))

def flags(name):
    """A flag file's "<shot> <value>" lines."""
    path = os.path.join(fake, name)
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return dict(line.split() for line in f if line.strip())

def run_shots(index, trial):
    folder = os.path.join(os.path.dirname(plan_path), "shots")
    os.makedirs(folder)
    binary = os.path.join(home, "Library/foobar2000-v2/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist")
    with open(binary) as f:
        variant = ([line.split("=")[1].strip() for line in f if line.startswith("variant=")] or ["0"])[0]
    statuses = flags("shots_status")
    variant_shots = flags("variant_shots")
    no_image = flags("shots_no_image")
    if variant == "2":
        no_image.update(flags("shots_no_image_variant2"))
    second_time = False
    if mode in ("second_differs", "second_no_image"):
        marker = os.path.join(fake, "second_seen")
        second_time = os.path.exists(marker)
        open(marker, "w").close()
    shots = trial["shots"]
    # As covers do: what a capture leaves in the run copy for a primed pass.
    art = os.path.join(home, "Library/foobar2000-v2/simplaylist_layout/art")
    os.makedirs(art, exist_ok=True)
    open(os.path.join(art, "0123456789abcdef0123456789abcdef.art"), "w").close()
    if mode == "shots_short":
        shots = shots[:-1]
    for number, shot in enumerate(shots):
        name = shot["name"]
        # The first shot is the one that differs, so the others show it's only that.
        changes = not variant_shots or name in variant_shots
        red = 10 + (int(variant) * 20 if changes else 0) + (100 if second_time and number == 0 else 0)
        write_png(os.path.join(folder, name + ".png"), red)
        if second_time and number == 0 and mode == "second_no_image":
            no_image[name] = "1"
        with open(os.path.join(folder, name + ".art.tsv"), "w") as f:
            f.write("# x\ty\tw\th\n0\t0\t1\t1\n")
        # The style the shot's settings, or else the base's, give the view: a styles set's shots say theirs. Grid's open
        # group (Y11): the first track in view's group, the first track 0's, with grid_open, else none.
        style = shot.get("settings", {}).get("display_style", trial.get("base_settings", {}).get("display_style", 0))
        lines.append("# shot\t1\tname=%s status=%s written=1 no_image=%s loading=0 art=1 art_rects=1 art_bucket=128 art_px=128 top_index=0 top_offset=0.00 groups=1 subgroups=0 selected=0 playing=-1 queue=0 perturbed=0 pending=0 elapsed_ms=1 classes=2 rebuilds=0 style=%d grid_open=%d rows_columns=%d"
                     % (name, statuses.get(name, "ok"), no_image.get(name, "0"), style, 0 if "grid_open" in shot else -1,
                        shot.get("rows_drawn", 1) if style == 1 else -1))
    lines.append("# trial_end\t1\tindex=%d kind=shots status=ok shots=%d written=%d failed=0" % (index, len(shots), len(shots)))

# The style pin, as the probe notes it from Y3: the plan's pin_settings over List's values (D183), from W12 the suite
# switch jl.browsing.enabled, 0 unless the plan pins it (D230), from Z1 display_size, Normal unless it does (L4), and from Z5
# welcome_seen, 1 (answered) unless it does; a null unpins a key, noted key=real (P8-11).
pin = plan.get("pin_settings") if isinstance(plan.get("pin_settings"), dict) else None
pin_keys = ("display_style", "rows_group_headers", "grid_tile_size", "jl.browsing.enabled", "display_size", "welcome_seen")
pinned = dict({"display_style": 0, "rows_group_headers": 1, "grid_tile_size": 1, "jl.browsing.enabled": 0, "display_size": 1,
               "welcome_seen": 1}, **(pin or {}))
lines.append("# pin_settings\t1\tfrom=%s %s" % ("plan" if pin else "default",
             " ".join("%s=%s" % (k, "real" if pinned[k] is None else "%d" % pinned[k]) for k in pin_keys)))

# The screen, as the probe notes it from X1 (screen_mode: none for a probe from before, external for a 60 fps one).
screen_mode = open(os.path.join(fake, "screen_mode")).read().strip() if os.path.exists(os.path.join(fake, "screen_mode")) else "built-in"
if screen_mode != "none":
    screen = ("name=External_Display display=2 builtin=0 scale=2.00 fps=60 w=3008 h=1692" if screen_mode == "external"
              else "name=Built-in_Display display=1 builtin=1 scale=2.00 fps=120 w=1512 h=982")
    lines.append("# screen\t1500\twhen=start window=none %s screens=1" % screen)
    lines.append("# screen\t1600\twhen=first_draw window=panel %s screens=1 occluded=0 occlusion=8194 visible=1" % screen)

if plan.get("browsing_offered") is True:
    lines.append("# browsing_offered\t1\ton")
if plan.get("background_builder"):
    lines.append("# background_builder\t1\ton first=%s" % ("given" if isinstance(plan["background_builder"], dict) else "none"))
    with open(os.path.join(fake, "builder_plans"), "a") as f:
        f.write(json.dumps(plan["background_builder"]) + "\n")

# Z6: the welcome coordinator, in a plan of measure_open_path.sh --welcome's. At the first panel's landing it reads
# welcome_seen through the pin: answered notes reason=answered; unanswered notes scheduled, and the sheet shows a second
# later, preselected from what the pins and the run copy's config.sqlite hold. A welcome trial answers it as the probe's
# does, writing what the coordinator writes into config.sqlite, each read back through the pin; a sheet still up at the
# quit ends closed. welcome_extra_write: the plan's welcome_fault. P9-2: the sheet asks only about the look, so it reads
# and writes no Browsing switch. Done by Return notes # welcome_return as the probe does (D292): the window wasn't key,
# AppKit's key step gave Done its Return back (D303), and the key event ended the sheet. With app_mode
# welcome_return_cleared, Done's key equivalent was cleared before the sheet showed, so the key step gave nothing back and
# nothing pressed it: the trial times out with the sheet up, and the quit closes it. Done's display writes post
# SettingsChanged inside the writes, so the panel marks settings_applied before welcome_end (D306). D310: a choice that
# moves a control is previewed on the panel at once, a style_preview look step (c 4) with the classes it brings (kLayout,
# 2, for the style or the tile size; kAppearance and kLayout, 3, for the row size) and # welcome_preview with nothing
# written; # welcome_answer comes right before the answer; Done's SettingsChanged then finds nothing to apply
# (settings_applied 0) and the keep step (c 3) applies nothing, Skip's revert step (c 2) brings the classes back, and a
# sheet still up at the quit has its preview reverted before it closes. With app_mode welcome_no_preview the build is one
# from before D310: no look step, # welcome_preview times out with nothing previewing, Done's writes apply as settings and
# Skip reverts nothing.
welcome_plan = plan.get("matrix") == "welcome"
welcome_db = os.path.join(home, "Library/foobar2000-v2/config.sqlite")
welcome_state = {"up": False}
SPL_PREFIX = "foo_simplaylist_mac."
WELCOME_KEYS = {"welcome_seen": SPL_PREFIX + "welcome_seen", "jl.browsing.enabled": "jl.browsing.enabled",
                "display_style": SPL_PREFIX + "display_style", "display_size": SPL_PREFIX + "display_size",
                "grid_tile_size": SPL_PREFIX + "grid_tile_size"}

def welcome_real(key):
    db = sqlite3.connect("file:%s?mode=ro" % welcome_db, uri=True)
    row = db.execute("SELECT value FROM configInts WHERE name = ?", (WELCOME_KEYS[key],)).fetchone()
    db.close()
    return None if row is None else row[0]

def welcome_read(key, default):
    """Through the pin, as getConfigInt reads it."""
    if pinned.get(key) is not None:
        return pinned[key]
    value = welcome_real(key)
    return default if value is None else value

def welcome_text(value):
    return "-" if value is None else str(value)

def welcome_router_on():
    """Browsing as the router reads it from P9-1 (browsingModeRead): the probe's pin, else the store only with the plan's
    browsing_offered, else off."""
    if pinned.get("jl.browsing.enabled") is not None:
        return pinned["jl.browsing.enabled"] == 1
    return plan.get("browsing_offered") is True and welcome_real("jl.browsing.enabled") == 1

if welcome_plan:
    # The first launch's migrations, as SimPlaylist 2.0 runs them at a panel's first open on a profile from before it: here
    # only the schema key, which the census tells a first launch by (Z1, L3).
    db = sqlite3.connect(welcome_db)
    db.execute("INSERT OR IGNORE INTO configInts VALUES ('foo_simplaylist_mac.schema', 1)")
    db.commit()
    db.close()
    seen = welcome_read("welcome_seen", 0)
    # Only a panel's landing starts the coordinator, and a role panel with Browsing off resolves nothing and never lands
    # (findRole, PlaylistViewportSession::open): with no other panel, no check and no sheet. The panels the sheet counts
    # are those landed by its check.
    layout = os.path.join(home, "Library/foobar2000-v2/UI-Layout.txt")
    layout_panels = ([l.strip() for l in open(layout).read().splitlines() if l.strip().startswith("simplaylist")]
                     if os.path.exists(layout) else ["simplaylist"])
    browsing_on = welcome_router_on()
    panels = sum(1 for l in layout_panels if browsing_on or "jl_bind=role:" not in l)
    if panels:
        now += 1000000
        lines.append("# welcome_check\t%d\treason=%s" % (now, "answered" if seen >= 1 else "scheduled"))
    if panels and seen < 1:
        style = welcome_read("display_style", 0)
        style = style if style in (0, 1, 2) else 0
        row = welcome_read("display_size", 1)
        row = row if row in (0, 1, 2) else 1
        tile = min(max(welcome_read("grid_tile_size", 1), 0), 2)
        welcome_state.update(up=True, style=style, row=row, tile=tile, seen=seen, panels=panels, preview=0)
        now += 1000000
        lines.append("# welcome_shown\t%d\tkind=auto host=classic panels=%d chosen=0 pre_style=%d pre_size=%d size_key=%s"
                     % (now, panels, style, tile if style == 2 else row, "grid_tile_size" if style == 2 else "display_size"))

def welcome_trial(index, trial):
    global now
    real = {key: welcome_real(key) for key in WELCOME_KEYS}
    index_lines = [l for l in open(os.path.join(lists, "index.txt"), "rb").read().splitlines() if l]
    now += 1000000
    lines.append("# trial_begin\t%d\tindex=%d kind=welcome action=%s via=%s style=%s size=%s playlists=%d real_seen=%s real_mode=%s real_style=%s real_size=%s real_tile=%s"
                 % (now, index, trial["action"], trial.get("via", "key"), trial.get("style", "keep"),
                    trial.get("size", "keep"), len(index_lines), welcome_text(real["welcome_seen"]),
                    welcome_text(real["jl.browsing.enabled"]), welcome_text(real["display_style"]),
                    welcome_text(real["display_size"]), welcome_text(real["grid_tile_size"])))
    if not welcome_state["up"]:
        lines.append("# trial_end\t%d\tindex=%d kind=welcome status=no_sheet elapsed_ms=10000 guard_stops=0" % (now, index))
        return
    png = "welcome-%s.png" % trial["action"]
    write_png(os.path.join(os.path.dirname(plan_path), png), 90)
    lines.append("# welcome_png\t%d\tstatus=ok file=%s" % (now, png))
    pre = welcome_state
    r_style = real["display_style"] if real["display_style"] in (0, 1, 2) else 0
    r_row = real["display_size"] if real["display_size"] in (0, 1, 2) else 1
    r_tile = min(max(1 if real["grid_tile_size"] is None else real["grid_tile_size"], 0), 2)
    style = (0 if r_style == 1 else 1) if trial.get("style") == "other" else pre["style"]
    if trial.get("size") == "other":
        size = 0 if (r_tile if style == 2 else r_row) == 2 else 2
    else:
        size = pre["tile"] if style == 2 else pre["row"]
    # D310: the look the change brings, previewed at once (the probe's two pop-up actions, the style's then the size's).
    pre_size = pre["tile"] if style == 2 else pre["row"]
    style_classes = 2 if style != pre["style"] else 0
    size_classes = (2 if style == 2 else 3) if size != pre_size else 0
    previewing = mode != "welcome_no_preview" and (style_classes or size_classes)
    if previewing:
        if style_classes:
            ev("style_preview", style_classes, -1, 4)
        if size_classes:
            ev("style_preview", size_classes | style_classes, -1, 4)
        ev("draw_b")
        ev("draw_e")
    now += 1000000
    lines.append("# welcome_choice\t%d\tindex=%d style=%d size=%d pre_style=%d pre_row=%d pre_tile=%d set=1"
                 % (now, index, style, size, pre["style"], pre["row"], pre["tile"]))
    welcome_state["preview"] = (style_classes | size_classes) if previewing else 0
    pre_shown = pre["tile"] if pre["style"] == 2 else pre["row"]
    if style_classes or size_classes:
        now += 300000000
        if previewing:
            lines.append("# welcome_preview\t%d\tindex=%d settle=ok waited_ms=310 style=%d want_style=%d size=%d want_size=%d "
                         "panels=%d previewing=%d matching=%d writes=- draws=1"
                         % (now, index, style, style, size, size, welcome_state["panels"], welcome_state["panels"],
                            welcome_state["panels"]))
        else:
            lines.append("# welcome_preview\t%d\tindex=%d settle=timeout waited_ms=10000 style=%d want_style=%d size=%d "
                         "want_size=%d panels=%d previewing=0 matching=0 writes=- draws=0"
                         % (now, index, pre["style"], style, pre_shown, size, welcome_state["panels"]))
    if trial["action"] == "quit":
        lines.append("# trial_end\t%d\tindex=%d kind=welcome status=ok elapsed_ms=600 guard_stops=0" % (now, index))
        return
    now += 1000000
    lines.append("# welcome_answer\t%d\tindex=%d action=%s via=%s" % (now, index, trial["action"], trial.get("via", "key")))
    if trial["action"] == "done" and trial.get("via", "key") == "key":
        if mode == "welcome_return_cleared":
            lines.append("# welcome_return\t%d\tindex=%d key_window=0 unparked=0 event=0 default_before=none "
                         "default_after=none key_before=none key_after=none enabled=1 pressed=0 ended=0" % (now, index))
            lines.append("# trial_end\t%d\tindex=%d kind=welcome status=timeout elapsed_ms=5600 guard_stops=0" % (now, index))
            return
        lines.append("# welcome_return\t%d\tindex=%d key_window=0 unparked=1 event=1 default_before=done "
                     "default_after=done key_before=return key_after=return enabled=1 pressed=0 ended=1" % (now, index))
    writes = []
    if trial["action"] == "done":
        if style != pre["style"]:
            writes.append(("display_style", style))
        size_key = "grid_tile_size" if style == 2 else "display_size"
        if size != (pre["tile"] if style == 2 else pre["row"]):
            writes.append((size_key, size))
    elif plan.get("welcome_fault") == "extra_write":
        writes.append(("display_size", (pre["row"] + 1) % 3))
    writes.append(("welcome_seen", 1))
    made, readback = [], "ok"
    db = sqlite3.connect(welcome_db)
    for key, value in writes:
        db.execute("INSERT OR REPLACE INTO configInts VALUES (?, ?)", (WELCOME_KEYS[key], value))
        made.append(key)
        if pinned.get(key) is not None and pinned[key] != value:
            readback = key
            break
    db.commit()
    db.close()
    classes = 0
    if trial["action"] == "done":
        for key in made:
            classes |= {"display_style": 2, "grid_tile_size": 2, "display_size": 3}.get(key, 0)
    if classes:
        # A panel previewing the look finds nothing new in what's now stored (D310).
        ev("settings_applied", 0 if welcome_state["preview"] else classes)
    if welcome_state["preview"]:
        if trial["action"] == "done":
            ev("style_preview", 0, -1, 3)
        else:
            ev("style_preview", welcome_state["preview"], -1, 2)
        welcome_state["preview"] = 0
    welcome_state["up"] = False
    now += 1000000
    lines.append("# welcome_end\t%d\toutcome=%s via=%s writes=%s readback=%s" % (now, trial["action"], trial.get("via", "key"),
                                                                                ",".join(made), readback))
    lines.append("# welcome_writes\t%d\tkeys=%s" % (now, ",".join(made)))
    after = {key: welcome_real(key) for key in WELCOME_KEYS}
    lines.append("# welcome_keys\t%d\tindex=%d welcome_seen=%s jl_browsing_mode=%s display_style=%s display_size=%s grid_tile_size=%s router_on=%d"
                 % (now, index, welcome_text(after["welcome_seen"]), welcome_text(after["jl.browsing.enabled"]),
                    welcome_text(after["display_style"]), welcome_text(after["display_size"]), welcome_text(after["grid_tile_size"]),
                    1 if welcome_router_on() else 0))
    if trial.get("applied") == 1:
        ev("draw_b")
        ev("draw_e")
        now += 300000000
        # What the answer leaves: Done the choice, Skip the preselection (the fault's extra row size included: the panel
        # draws what's stored, which isn't what the sheet preselected).
        done = trial["action"] == "done"
        want_style, want_size = (style, size) if done else (pre["style"], pre_shown)
        drawn_style, drawn_size = want_style, want_size
        if not done and plan.get("welcome_fault") == "extra_write" and pre["style"] != 2:
            drawn_size = (pre["row"] + 1) % 3
        good = (drawn_style, drawn_size) == (want_style, want_size)
        lines.append("# welcome_applied\t%d\tindex=%d settle=%s waited_ms=%d style=%d want_style=%d size=%d want_size=%d "
                     "panels=%d previewing=0 matching=%d draws=1"
                     % (now, index, "ok" if good else "timeout", 320 if good else 10000, drawn_style, want_style, drawn_size,
                        want_size, welcome_state["panels"], welcome_state["panels"] if good else 0))
    lines.append("# trial_end\t%d\tindex=%d kind=welcome status=ok elapsed_ms=1600 guard_stops=0" % (now, index))

# P9-1: the browsing_hidden trial, as the probe writes it. The switch reads as the probe's value when pinned, else the store's
# only with the plan's browsing_offered, else 0 (browsingModeRead); off, both role bands say browsing_off with no button and
# Option+Return plays the focus (a recorded default action); on (offered-new, the negative control), the role panels make
# their playlists as the router would (marks, two more playlists, our lock) and Option+Return shows.
def browsing_hidden_trial(index, trial):
    global now
    db = sqlite3.connect("file:%s?mode=ro" % welcome_db, uri=True)
    def real(key):
        row = db.execute("SELECT value FROM configInts WHERE name = ?", (key,)).fetchone()
        return None if row is None else row[0]
    stored, legacy = real("jl.browsing.enabled"), real("jl.browsing.mode")
    db.close()
    offered = plan.get("browsing_offered") is True
    probe_value = pinned.get("jl.browsing.enabled")
    read = probe_value if probe_value is not None else ((stored or 0) if offered else 0)
    on = read == 1
    count = len([l for l in open(os.path.join(lists, "index.txt"), "rb").read().splitlines() if l])
    now += 1000000
    lines.append("# trial_begin\t%d\tindex=%d kind=browsing_hidden seeded=%s value=%s offered=%d playlists=%d"
                 % (now, index, trial.get("seeded", "-"), trial.get("value", "-"), 1 if offered else 0, count))
    if on:
        ev("router_prop", 0, count)
        ev("router_prop", 0, count + 1)
        ev("router_lock", 1, 1, count)
    else:
        lines.append("# default_action\t%d\tplaylist=other item=2" % now)
    lines.append("# browsing_hidden\t%d\tindex=%d settle=ok waited_ms=300 stored=%s legacy=%s read=%d on=%d applied=1 role_panels=2 bands=%s band_buttons=0 show_item=%d opt_return=%s playlists_before=%d playlists_after=%d locks=%d lock_installs=%d props=%d shows=%d playing=0 guard_stops=0"
                 % (now, index, welcome_text(stored), welcome_text(legacy), read, 1 if on else 0,
                    "browser,nowplaying" if on else "browsing_off,browsing_off", 1 if on else 0, "shown" if on else "played",
                    count, count + 2 if on else count, 1 if on else 0, 1 if on else 0, 2 if on else 0, 1 if on else 0))
    lines.append("# trial_end\t%d\tindex=%d kind=browsing_hidden status=ok elapsed_ms=400 guard_stops=0" % (now, index))

# P9-7: the sort trial, as the probe writes it. main: each fixture's steps, the 10k extras and the 200k scratch playlist's;
# bound: the panel bound to 50k; quit: its three steps, the click and the end with the sort's work in the host, whose quit
# the plan's end then writes; quit_check: the scratch playlist read and removed. With app_mode sort_bad the first click
# isn't verified by the host's own sort. P9-8: each sort step and each undo of a live mark opens its own window and draws no
# stale header, unless the plan's own_window is false, and then it draws two stale ones over 130 ms and opens none.
SORT_FIELDS = ("driven", "why", "snapshots", "applies", "result", "order", "count", "undo", "redo", "active", "mark_col",
               "mark_desc", "mark_undo", "ind_col", "ind_desc", "menu", "groups_before", "groups_after", "top_before",
               "top_after", "main_gap_ms", "first_grouped_ms", "stale_draws", "stale_ms", "stale_checked", "own_windows",
               "verified", "descending", "a_order", "settle", "waited_ms", "put_back")
sort_own_window = plan.get("own_window") is not False
def own(fields):
    """A sort step's or a live mark's undo's draws and own windows (P9-8), by the plan's own_window."""
    if sort_own_window:
        fields.update({"own_windows": "1", "stale_draws": "0", "stale_ms": "0.0", "first_grouped_ms": "14.0"})
    else:
        fields.update({"own_windows": "0", "stale_draws": "2", "stale_ms": "130.0", "first_grouped_ms": "3.0"})
    return fields
sort_quit_plan = any(t.get("kind") == "sort" and t.get("variant") == "quit" for t in plan["trials"])
def sort_trial(index, trial):
    global now
    variant = trial.get("variant", "main")
    now += 1000000
    lines.append("# trial_begin\t%d\tindex=%d kind=sort variant=%s\tloadavg=1.00 1.00 1.00" % (now, index, variant))
    if variant == "quit_check":
        now += 1000000
        lines.append("# sort_quit_check\t%d\tindex=%d found=1 count=200000 order=2002002002002002 removed=1" % (now, index))
        lines.append("# trial_end\t%d\tindex=%d kind=sort variant=quit_check status=ok elapsed_ms=100 steps=0 driven=0 "
                     "not_driven=0 guard_stops=0 finder_acts=0 left=0" % (now, index))
        return
    number = [0]
    def step(name, target, **given):
        global now
        fields = {"driven": "1", "why": "-", "snapshots": "0", "applies": "0", "result": "-1", "order": "-", "count": "0",
                  "undo": "0", "redo": "0", "active": "10k", "mark_col": "-", "mark_desc": "-", "mark_undo": "-",
                  "ind_col": "-", "ind_desc": "-", "menu": "-", "groups_before": "10", "groups_after": "10",
                  "top_before": "0", "top_after": "0", "main_gap_ms": "0.0", "first_grouped_ms": "-1.0", "stale_draws": "0",
                  "stale_ms": "-1.0", "stale_checked": "0", "own_windows": "0", "verified": "-", "descending": "-",
                  "a_order": "-", "settle": "ok", "waited_ms": "300", "put_back": "-"}
        fields.update(given)
        if fields["snapshots"] == "1":
            ev("sort_snapshot_b")
            ev("sort_snapshot_e", 100)
            ev("sort_order_b")
            ev("sort_order_e", 100, 1)
            ev("sort_apply_b")
            if fields["result"] == "0":
                ev("sort_reorder_b")
                ev("sort_reorder_e", 1, 100)
            ev("sort_apply_e", int(fields["result"]), 100)
            if fields["result"] == "0":
                ev("sort_flush_b")
                ev("sort_flush_e", 1)
        now += 1000000
        lines.append("# sort_step\t%d\tindex=%d step=%d name=%s target=%s %s" % (
            now, index, number[0], name, target, " ".join("%s=%s" % (key, fields[key]) for key in SORT_FIELDS)))
        number[0] += 1
    def sorted_by(order, descending, menu, verified="1"):
        return own({"snapshots": "1", "applies": "1", "result": "0", "order": order, "undo": "1", "mark_col": "same",
                    "mark_desc": "1" if descending else "0", "mark_undo": "1", "ind_col": "same",
                    "ind_desc": "1" if descending else "0", "menu": menu, "verified": verified,
                    "descending": "1" if descending else "0"})
    if variant == "main":
        for target, count, extras in (("10k", "10000", True), ("50k", "50000", False)):
            start, up, down, menu_down = ("1" + target[:2]) * 4, ("a" + target[:2]) * 4, ("d" + target[:2]) * 4, ("e" + target[:2]) * 4
            start, up, down, menu_down = (x[:16] for x in (start, up, down, menu_down))
            step(target + "_open", target, order=start, count=count, active=target)
            lines.append("# sort_target\t%d\tindex=%d target=%s status=ok items=%s column=2 kind=title menu=A+_D+" % (now, index, target, count))
            step(target + "_deep", target, order=start, count=count, active=target)
            bad = mode == "sort_bad" and target == "10k"
            step(target + "_click", target, count=count, active=target, **sorted_by(up, False, "A+_D+", "0" if bad else "1"))
            step(target + "_click_again", target, count=count, active=target, **sorted_by(down, True, "A+*_D+_U+"))
            step(target + "_undo", target, order=up, count=count, active=target, undo="1", redo="1", **own({}))
            step(target + "_undo_again", target, order=start, count=count, active=target, redo="1")
            step(target + "_menu_descending", target, count=count, active=target, **sorted_by(menu_down, True, "A+_D+"))
            step(target + "_undo_sort", target, order=start, count=count, active=target, redo="1", menu="A+_D+*_U+", **own({}))
            if extras:
                step("10k_playing", target, order=start, count=count, active=target, redo="1")
                step("10k_double_click", target, count=count, active=target, **sorted_by(up, False, "A+_D+"))
                step("10k_double_undo", target, order=start, count=count, active=target, redo="1", **own({}))
            step(target + "_put_back", target, order=start, count=count, active=target, redo="1", put_back="same")
        scratch = "2002002002002002"
        step("200k_make", "200k", order=scratch, count="200000", active="50k")
        step("200k_open", "200k", order=scratch, count="200000", active="200k")
        lines.append("# sort_target\t%d\tindex=%d target=200k status=ok items=200000 column=2 kind=title menu=A+_D+" % (now, index))
        step("200k_deep", "200k", order=scratch, count="200000", active="200k")
        step("200k_click", "200k", count="200000", active="200k", **sorted_by("a200a200a200a200", False, "A+_D+"))
        step("200k_undo", "200k", order=scratch, count="200000", active="200k", redo="1", **own({}))
        step("200k_lock", "200k", order=scratch, count="200000", active="200k", redo="1")
        step("200k_locked_click", "200k", order=scratch, count="200000", active="200k", redo="1", menu="A-_D-")
        step("200k_unlock", "200k", order=scratch, count="200000", active="200k", redo="1")
        step("200k_dropped", "200k", snapshots="1", applies="1", result="4", order="f200f200f200f200", count="200001",
             active="200k", redo="1", menu="A+_D+")
        step("200k_dropped_back", "200k", order=scratch, count="200000", active="200k", redo="1")
        step("200k_remove", "200k", order="0000000000000000", count="0", active="10k")
        left = "0"
    elif variant == "bound":
        a = "1010101010101010"
        step("bound_open", "50k", order="5050505050505050", count="50000", a_order=a)
        lines.append("# sort_target\t%d\tindex=%d target=50k status=ok items=50000 column=2 kind=title menu=A+_D+" % (now, index))
        step("bound_deep", "50k", order="5050505050505050", count="50000", a_order=a)
        step("bound_click", "50k", count="50000", a_order=a, **sorted_by("a50a50a50a50a50a", False, "A+_D+"))
        step("bound_undo", "50k", order="5050505050505050", count="50000", redo="1", a_order=a, **own({}))
        step("bound_put_back", "50k", order="5050505050505050", count="50000", redo="1", put_back="same", a_order=a)
        left = "0"
    else:
        for name in ("quit_make", "quit_open", "quit_deep"):
            step(name, "200k", order="2002002002002002", count="200000", active="200k")
        ev("sort_snapshot_b")
        ev("sort_snapshot_e", 200000)
        ev("sort_order_b")
        now += 1000000
        lines.append("# sort_quit\t%d\tindex=%d count=200000 order=2002002002002002 order_begun=1 running=1 waited_ms=8 "
                     "loads_out=0 rechecks_out=0 art_waited_ms=120" % (now, index))
        left = "1"
    lines.append("# trial_end\t%d\tindex=%d kind=sort variant=%s status=ok elapsed_ms=4000 steps=%d driven=%d not_driven=0 "
                 "guard_stops=0 finder_acts=0 left=%s" % (now, index, variant, number[0], number[0], left))

# p9s-design S6: the status trial, as the probe writes it for a host that keeps its rules: the provider's line read within
# the coalescer's bound, nothing under the pill drawn, the popover, the rule steps for status-panels.txt and bound-mixed.txt,
# the stop with the run loop running (C4), one unregister at exit. The provider is the launch's SPL_PROBE_STATUS (launch
# --status), recorded in status_env. The plan's status_fault: nocoalesce reads a fire a time, noguard lets the late callbacks
# through (calls after the stop, a read and a pill draw, and the real quit's unregister a second one). The host's stops:
# the guarded quit step's (none with noguard), then the real quit's. With app_mode status_listdraw the storm draws the list
# under the pill; with status_noquitstop the real quit never calls the host's stop; with status_displayoff the display is
# off (P9S-G): the wheel reaches the list but nothing scrolls, and the pill's images are drawn again from the root.
status_plan = any(t.get("kind") == "status" for t in plan["trials"])
decorated_plan = any(t.get("kind") == "decorated" for t in plan["trials"])
status_state = {"provider": False, "unregistered": 0, "calls": 0, "after": 0, "stops": 0}
def status_trial(index, trial):
    global now
    provider = os.environ.get("SPL_PROBE_STATUS") == "1"
    with open(os.path.join(fake, "status_env"), "w") as f:
        f.write(os.environ.get("SPL_PROBE_STATUS", "unset"))
    fault = plan.get("status_fault")
    rule = trial.get("rule", "none")
    status_state["provider"] = provider
    if fault in ("nocoalesce", "noguard"):
        lines.append("# status_fault\t%d\t%s" % (now, fault))
    ev("draw_r1", 0, 40, 10)
    ev("status_enum", 1 if provider else 0)
    panels = {"none": 1, "panels": 3, "mixed": 2}[rule]
    calls = 40 if provider else 0
    now += 1000000
    display = "off" if mode == "status_displayoff" else "on"
    lines.append("# trial_begin\t%d\tindex=%d kind=status provider=%d rule=%s fault=%s panels=%d display=%s locked=0"
                 % (now, index, 1 if provider else 0, rule, fault or "none", panels, display))
    lines.append("# status_query\t%d\tindex=%d enumerated=1 providers=%d calls=%d calls_before_first_draw=0 registers=%d waited_ms=0"
                 % (now, index, 1 if provider else 0, 1 if provider else 0, 1 if provider else 0))
    settle = "# status_settle\t%d\tindex=%d status=ok waited_ms=300 panels=%d work=0 changes=0 quiet=1"
    lines.append(settle % (now, index, panels))
    if not provider:
        lines.append("# status_show\t%d\tindex=%d shown=0 panel=- pill_views=0 pill_w=0 pill_h=0 right_margin=0 bottom_margin=0 "
                     "above=0 scroll_same=1 clip_same=1 doc_same=1 reads=0 draws=-1 waited_ms=0" % (now, index))
        lines.append(settle % (now, index, panels))
        for step in ("storm", "hit", "popover"):
            lines.append("# status_%s\t%d\tindex=%d skipped=no_provider" % (step, now, index))
        lines.append("# status_hide\t%d\tindex=%d skipped=no_provider shown=0" % (now, index))
        lines.append("# status_png\t%d\tstatus=failed reason=no_provider file=-" % now)
        lines.append("# status_hooks\t%d\tindex=%d switched=1 panel_hops=0 first_draw_hops=1 reads=0 pill_views=0 providers=0"
                     % (now, index))
        status_state.update(stops=1)
        lines.append("# status_quit\t%d\tindex=%d stop=guarded provider=0 unregistered=0 calls_after_stop=0 late_fires=0 "
                     "pill_draws=0 reads=0 shown=0 stops=1" % (now, index))
        lines.append("# trial_end\t%d\tindex=%d kind=status status=ok elapsed_ms=3000 guard_stops=0" % (now, index))
        return
    ev("status_read", 1)
    ev("status_pill", 1, 1, 1)
    lines.append("# status_show\t%d\tindex=%d shown=1 panel=%s pill_views=1 pill_w=96 pill_h=20 right_margin=6 bottom_margin=6 "
                 "above=1 scroll_same=1 clip_same=1 doc_same=1 reads=1 draws=1 waited_ms=60"
                 % (now, index, "f10k" if rule == "panels" else "plain"))
    if rule == "none":
        lines.append(settle % (now, index, panels))
        reads = 150 if fault == "nocoalesce" else 13
        lines.append("# status_storm\t%d\tindex=%d fires=150 hz=50 ms=2981 reads=%d line_calls=%d draws=%d list_draws=%d "
                     "list_draws_all=%d off_main=0 shown=1"
                     % (now, index, reads, reads, reads, 1 if mode == "status_listdraw" else 0,
                        1 if mode == "status_listdraw" else 0))
        lines.append("# status_hit\t%d\tindex=%d inside=pill corner=list scroll_moved=%d drag_types_same=1 wheel_reached=1 "
                     "display=%s locked=0" % (now, index, 0 if display == "off" else 1, display))
        lines.append("# status_popover\t%d\tindex=%d pressed=1 open=1 rows=3 progress=8/10 refreshed=1 items_calls=3 fires=5"
                     % (now, index))
        names = ("status-popover.png", "status-aqua.png", "status-dark.png", "status-glass.png")
        lines.append("# status_png\t%d\tstatus=ok file=%s w=4 h=3 display=%s locked=0 capture=root" % (now, names[0], display))
        write_png(os.path.join(os.path.dirname(plan_path), names[0]), 70)
        lines.append("# status_popover_hide\t%d\tindex=%d open=1 stale=1 shown=1" % (now, index))
        lines.append("# status_popover_close\t%d\tindex=%d open=0 shown=0" % (now, index))
        lines.append("# status_hide\t%d\tindex=%d shown_before=1 shown=0" % (now, index))
        for name in names[1:]:
            if display == "off":
                lines.append("# status_capture\t%d\tstatus=failed reason=display_off file=%s" % (now, name))
            lines.append("# status_png\t%d\tstatus=ok file=%s w=4 h=3 display=%s locked=0 capture=%s"
                         % (now, name, display, "root" if display == "off" else "window"))
            write_png(os.path.join(os.path.dirname(plan_path), name), 80)
        lines.append("# status_hooks\t%d\tindex=%d switched=1 panel_hops=2 first_draw_hops=1 reads=2 pill_views=1 providers=1"
                     % (now, index))
    elif rule == "panels":
        for step, active, on in (("scratch", "scratch", "f10k"), ("f50k", "f50k", "f50k"), ("f10k", "f10k", "f10k")):
            lines.append("# status_rule\t%d\tindex=%d step=%s active=%s pill_on=%s pills=1 chrome_none_pill=0 popover=0 "
                         "scroll_same=1 settle=ok waited_ms=100" % (now, index, step, active, on))
        lines.append("# status_rule\t%d\tindex=%d step=back active=f10k scratch_gone=1" % (now, index))
        lines.append("# status_hide\t%d\tindex=%d shown_before=1 shown=0" % (now, index))
    else:
        for step, on, extra in (("mixed_f10k", "plain", ""), ("gone", "f10k", "opened=1 "), ("unhidden", "plain", "")):
            lines.append("# status_rule\t%d\tindex=%d step=%s %sactive=f10k pill_on=%s pills=1 chrome_none_pill=0 popover=0 "
                         "scroll_same=1 settle=ok waited_ms=0" % (now, index, step, extra, on))
        lines.append("# status_hide\t%d\tindex=%d shown_before=1 shown=0" % (now, index))
    late = 1 if fault == "noguard" else 0
    status_state.update(unregistered=1, calls=calls, after=late, stops=1 - late)
    lines.append("# status_quit\t%d\tindex=%d stop=%s provider=1 unregistered=1 calls_after_stop=%d late_fires=20 pill_draws=%d "
                 "reads=%d shown=1 stops=%d" % (now, index, "noguard" if late else "guarded", late, late, late, 1 - late))
    lines.append("# trial_end\t%d\tindex=%d kind=status status=ok elapsed_ms=18000 guard_stops=0" % (now, index))

# p9s-design S7, S8 and C9: the decorated trial, as the probe writes it for a build that draws the decorator's icon in each
# step's style: every track row in view with its place, its icon and ink there; and in header style 3 exactly the groups in
# reach asked for, each in view with its badge. The provider is the launch's SPL_PROBE_DECORATOR (launch --decorator),
# recorded in decorated_env; with none, no gutter and nothing decorated. With app_mode decorated_rows_blank the Rows step's
# places stay blank, as a build from before G1 draws them; with decorated_groups_none header style 3 asks for no group, as a
# build from before G2.
def decorated_trial(index, trial):
    global now
    provider = os.environ.get("SPL_PROBE_DECORATOR") == "1"
    with open(os.path.join(fake, "decorated_env"), "w") as f:
        f.write(os.environ.get("SPL_PROBE_DECORATOR", "unset"))
    now += 1000000
    lines.append("# decorated_settle\t%d\tindex=%d status=ok waited_ms=800 panels=1 work=0 changes=0 quiet=1" % (now, index))
    steps = trial.get("steps", [])
    lines.append("# trial_begin\t%d\tindex=%d kind=decorated provider=%d steps=%d gutter=%d"
                 % (now, index, 1 if provider else 0, len(steps), 16 if provider else 0))
    for step in steps:
        now += 600000000
        name = step["name"]
        style = step["settings"].get("display_style", 0)
        header = step["settings"].get("header_display_style", 0)
        rows = 14 if style == 1 else 31
        drawn = provider and not (mode == "decorated_rows_blank" and style == 1)
        # Groups of 8 in List: 31 rows in view meet 4 groups, and with 32 rows each way 10.
        groups, reach = (2, 8) if style == 1 else (4, 10)
        asks = reach if provider and style == 0 and header == 3 and mode != "decorated_groups_none" else 0
        badged = groups if provider and (header != 3 or asks) else 0
        lines.append("# decorated_step\t%d\tindex=%d step=%s asked=%d style=%d header=%d column=80 gutter=%d decorations=%d "
                     "rows=%d slots=%d decorated=%d inked=%d stray=0 groups=%d reach=%d group_asks=%d asks_outside=0 "
                     "asks_missing=%d badged=%d settle=ok waited_ms=600 draws=2"
                     % (now, index, name, style, style, header, 16 if provider else 0, 1 if provider else 0, rows,
                        rows if provider else 0, rows if provider else 0, rows if drawn else 0, groups, reach, asks,
                        reach - asks, badged))
        png = "decorated-%s.png" % name
        write_png(os.path.join(os.path.dirname(plan_path), png), 90)
        lines.append("# decorated_png\t%d\tstatus=ok file=%s w=4 h=3" % (now, png))
    lines.append("# trial_end\t%d\tindex=%d kind=decorated status=ok elapsed_ms=2500 steps=%d decorate_calls=%d"
                 % (now, index, len(steps), 12 if provider else 0))

# U1-0: the search trial, as the probe writes it on a core with the index: the census, the builds, keys on three custom
# indexes in both passes (the app-cold launch the narrowing pass first), flag_sort, the bare word, quoting, the tag edit and
# the aborts, the cold the plan's. The run copy's owner as the trial starts goes to search_owner_<cold>. With app_mode
# search_nofilter the core has no search filter manager, and the trial ends after the census, as the probe's does.
search_plan = any(t.get("kind") == "search" for t in plan["trials"])
def search_trial(index, trial):
    global now
    cold = trial.get("cold", "-")
    order = "narrow_first" if cold == "app" else "full_first"
    nofilter = mode == "search_nofilter"
    try:
        with open(os.path.join(home, ".measure_owner")) as f:
            owner = f.read().split(" ")[0].strip()
    except OSError:
        owner = "none"
    with open(os.path.join(fake, "search_owner_%s" % cold), "w") as f:
        f.write(owner)
    def note(tag, text):
        global now
        now += 1000000
        lines.append("# %s\t%d\tindex=%d %s" % (tag, now, index, text))
    note("search_settle", "status=ok waited_ms=1200 panels=1 work=0 changes=0 quiet=1")
    note("trial_begin", "kind=search cold=%s order=%s playlists=4 f10k=1 f50k=1" % (cold, order))
    note("search_census", "sim=1 sfm2=%d sfm3=1 lm4=1 lib_enabled=1 lib_init=1 lib_count=15 apm2=1 mdb2=1 libidx=1 libidx_ms=0.40 "
                          "pl_union=60100 pl_union_ms=4.20 lib_items_ms=0.30 merge_ms=0.50 snap=60115 snap_ms=5.00 lib_added=15 "
                          "playlists=4" % (0 if nofilter else 1))
    if nofilter:
        note("trial_end", "kind=search status=no_filter elapsed_ms=10 keys=0 key_aborted=0 key_errors=0 corpora=0 picks=0 "
                          "guard_stops=0")
        return
    note("search_picks", "picks=2 keys=6 keyword_skips=0")
    note("search_build", "corpus=union n=60115 build_ms=400.00 cold=%s where=main ok=1" % cold)
    note("search_first", "corpus=union app_cold=1 os_cold=%d ms=12.00 parse_us=300 search_us=11700 hits=20000 qlen=1 aborted=0 "
                         "err=0" % (1 if cold == "os" else 0))
    note("search_build", "corpus=union n=60115 build_ms=300.00 cold=warm where=main ok=1")
    # Shape U in slices on main, each within a frame: a main-safe build path whatever the off-main launch comes to.
    note("search_build", "corpus=union_sliced n=60115 build_ms=100.05 cold=after_union where=main ok=1 chunk=4096 chunks=15 "
                         "chunk_max_ms=7.00 chunk_p95_ms=6.80 create_ms=0.05 total_ms=100.05 wall_ms=300.00")
    note("search_first", "corpus=union_sliced app_cold=0 os_cold=0 ms=3.00 parse_us=200 search_us=2800 hits=20000 qlen=1 "
                         "aborted=0 err=0")
    for corpus, n in (("u10k", 10000), ("u50k", 50000)):
        note("search_build", "corpus=%s n=%d build_ms=%d.00 cold=after_union where=main ok=1" % (corpus, n, n // 150))
    for corpus, n in (("f10k", 10000), ("f50k", 50000)):
        note("search_build", "corpus=%s n=%d build_ms=2.00 cold=after_union where=main" % (corpus, n))
    note("search_sort", "corpus=u10k n=10000 plain_ms=1.00 flagsort_ms=1.50 reps=3 plain_runs=1.00,1.10,0.90 "
                        "flagsort_runs=1.50,1.60,1.40 implicit_ms=1.20 pattern_ms=20.00 same_order=1 same_keys=1 explicit=1 "
                        "implicit=input query=all cold=%s err=-" % cold)
    note("search_sort", "corpus=u50k n=50000 plain_ms=5.00 flagsort_ms=7.00 reps=3 plain_runs=5.00,5.10,4.90 "
                        "flagsort_runs=7.00,7.20,6.90 implicit_ms=6.00 pattern_ms=110.00 same_order=1 same_keys=1 explicit=1 "
                        "implicit=input query=all cold=%s err=-" % cold)
    for corpus, n, ms in (("union", 60115, 2.9), ("u10k", 10000, 0.5), ("u50k", 50000, 2.3)):
        for pass_name in (("narrow", "full") if order == "narrow_first" else ("full", "narrow")):
            for pick, length in enumerate((3, 3)):
                for qlen in range(1, length + 1):
                    subset = pass_name == "narrow" and qlen > 1
                    note("search_key", "corpus=%s n=%d pass=%s kind=typed pick=%d qlen=%d hits=%d parse_us=40 "
                                       "search_us=%d total_us=%d sorted=0 subset=%d aborted=0 err=0 started=1"
                         % (corpus, n, pass_name, pick, qlen, n // (10 * qlen), ms * 1000 - 40, ms * 1000 + 300,
                            1 if subset else 0))
    note("search_bare", "corpus=union pick=0 qlen=4 word_hits=120 fields_hits=120 same=1")
    for rule, ok, album, plain in (("control", 1, 0, 1), ("quoted_plain", 1, 0, 1), ("doubled", 1, 1, 0),
                                   ("backslash", 0, 0, 0), ("bare", 0, 0, 0)):
        note("search_quote", "rule=%s ok=%d parsed=1 tested=1 album=%d decoy=0 plain=%d via=test_v4" % (rule, ok, album, plain))
    note("search_tagedit", "status=ok before=1 seen=1 stale=0 fresh=1 live=1")
    for sample in range(10):
        delay = 1 + sample % 5
        note("search_abort", "corpus=union n=60115 delay_ms=%d offset_us=%d abort_at_us=%d started=1 latency_us=%d ended=aborted "
                             "run_us=3000" % (delay, delay * 1000 + 40, delay * 1000 - 120, 300 + 50 * sample))
    note("trial_end", "kind=search status=ok elapsed_ms=180000 keys=36 key_aborted=0 key_errors=0 corpora=3 picks=2 guard_stops=0")

# U1-0's off-main launch: create_index over no tracks on main, add_tracks off main in two chunks, a search off main, the release.
# With app_mode offmain_crash the app's shell cuts it after the first add_tracks's begin line and leaves a crash report.
search_offmain_plan = any(t.get("kind") == "search_offmain" for t in plan["trials"])
def search_offmain_trial(index, trial):
    global now
    try:
        with open(os.path.join(home, ".measure_owner")) as f:
            owner = f.read().split(" ")[0].strip()
    except OSError:
        owner = "none"
    with open(os.path.join(fake, "search_owner_offmain"), "w") as f:
        f.write(owner)
    def note(tag, text):
        global now
        now += 1000000
        lines.append("# %s\t%d\tindex=%d %s" % (tag, now, index, text))
    note("search_settle", "status=ok waited_ms=1200 panels=1 work=0 changes=0 quiet=1")
    note("trial_begin", "kind=search_offmain playlists=4 chunk=4096")
    note("search_census", "sim=1 sfm2=1 sfm3=1 lm4=1 lib_enabled=1 lib_init=1 lib_count=15 apm2=1 mdb2=1 libidx=1 libidx_ms=0.40 "
                          "pl_union=5000 pl_union_ms=0.40 lib_items_ms=0.30 merge_ms=0.10 snap=5015 snap_ms=0.80 lib_added=15 "
                          "playlists=4")
    note("search_offmain", "step=create phase=begin")
    note("search_offmain", "step=create phase=end ms=0.04")
    for chunk, n in ((1, 4096), (2, 919)):
        note("search_offmain", "step=add_tracks phase=begin chunk=%d chunks=2 n=%d" % (chunk, n))
        note("search_offmain", "step=add_tracks phase=end chunk=%d chunks=2 n=%d ms=%.2f" % (chunk, n, n / 500.0))
    note("search_offmain", "step=search phase=begin")
    note("search_offmain", "step=search phase=end ms=1.20 hits=400 qlen=1 aborted=0 err=0")
    note("search_offmain", "step=all phase=done n=5015 chunk=4096 chunks=2 chunk_max_ms=8.19 chunk_p95_ms=8.19 create_ms=0.04 "
                           "total_ms=10.07 wall_ms=12.00 search_ms=1.20 search_ok=1")
    note("search_offmain", "step=release phase=begin")
    note("search_offmain", "step=release phase=end ms=0.30")
    note("trial_end", "kind=search_offmain status=ok elapsed_ms=900 keys=0 key_aborted=0 key_errors=0 corpora=0 picks=2 "
                      "guard_stops=0")

# U1-4: the search host trial, as the probe writes it with the fake sources registered (launch --fake-source 1, recorded in
# fake_source_env) and the engine pinned (U3-1 P0: the plan's engine echoed as engine_pinned): Local first, the keys, the
# storm (Fake B's racy late pages dropped), the flood, the hang read at its deadline, the two throws, each step's longest
# main pass. Under the core engine (search_engine 0) Local's debounce swallows each pick's first key (started=0) and every
# storm key but the last. With none registered it ends at once, status=no_fake. With app_mode host_late a late page of
# Local's reached the session, as a host that missed a cancel would. With search_split_local pinned 1 (U3-1 P6, the plan's
# split_local echoed as split_pinned) Local is two sources, Library and Elsewhere, each key's line for each.
search_host_plan = any(t.get("kind") == "search_host" for t in plan["trials"])
def search_host_trial(index, trial):
    global now
    registered = os.environ.get("SPL_PROBE_FAKE_SOURCE") == "1"
    with open(os.path.join(fake, "fake_source_env"), "w") as f:
        f.write(os.environ.get("SPL_PROBE_FAKE_SOURCE", "unset"))
    engine = pinned.get("search_engine", 1) if pin else 1
    engine_pinned = trial.get("engine", "-")
    split = pinned.get("search_split_local", 0) or 0
    split_pinned = trial.get("split_local", "-")
    local_sources = (0, 1) if split else (0,)
    core = engine == 0
    def note(tag, text):
        global now
        now += 1000000
        lines.append("# %s\t%d\tindex=%d %s" % (tag, now, index, text))
    note("search_settle", "status=ok waited_ms=1200 panels=1 work=0 changes=0 quiet=1")
    note("trial_begin", "kind=search_host fake=%d engine=%d engine_pinned=%s split=%d split_pinned=%s playlists=4 f10k=1" % (
        1 if registered else 0, engine, engine_pinned, split, split_pinned))
    if not registered:
        note("trial_end", "kind=search_host status=no_fake elapsed_ms=0 keys=0 key_aborted=0 keys_same=0 keys_unstarted=0")
        return
    note("search_picks", "picks=2 keys=4 keyword_skips=0")
    note("search_host_enum", "providers=4 sources=%d order=%sFake_A,Fake_B,Fake_C local_first=1 fakes=1 locals=%d" % (
        3 + len(local_sources), "Local," * len(local_sources), len(local_sources)))
    note("search_host_warm", "ms=300.00 timed_out=0 tracks=10000 engine=%d snap_ms=40.00 slice_max_ms=8.00 lib_items_ms=0.10 "
         "own_build_ms=20.00 core_build_ms=0.00" % engine)
    note("search_host_busy", "step=warm busy_max_ms=8.00 passes=20")
    for pick in range(2):
        for qlen in (1, 2):
            for source in local_sources:
                if core and qlen == 1:
                    note("search_host_key", "pick=%d qlen=1 engine=0 source=%d ms=-1.00 track_ms=-1.00 hits=- status=0 "
                         "aborted=0 started=0 same=0" % (pick, source))
                    continue
                ms = 300.0 if core else 2.0
                note("search_host_key", "pick=%d qlen=%d engine=%d source=%d ms=%.2f track_ms=%.2f hits=40 status=0 "
                     "aborted=0 started=1 same=0" % (pick, qlen, engine, source, ms + 1.0, ms))
    # A space after a word: the query as it was, so no search (same=1), which the verdict leaves out.
    for source in local_sources:
        note("search_host_key", "pick=1 qlen=3 engine=%d source=%d ms=-1.00 track_ms=-1.00 hits=- status=0 aborted=0 "
             "started=0 same=1" % (engine, source))
    note("search_host_busy", "step=local busy_max_ms=3.00 passes=40")
    note("search_host_busy", "step=storm busy_max_ms=5.00 passes=300")
    late = 1 if mode == "host_late" else 0
    for source in ("Local", "Fake_A", "Fake_B", "Fake_C"):
        racy = source == "Fake_B"
        once = core and source == "Local"
        note("search_host_storm", "source=%s tasks=%d cancelled=%d done_once=%d done_missing=0 done_extra=0 pages=%d "
             "late_offered=%d late_taken=%d violations=%s" % (source, 1 if once else 300, 0 if once else 299, 1 if once else 300,
                                                              1 if once else 300, 299 if racy else late,
                                                              late if source == "Local" else 0,
                                                              "page_after_cancel:299" if racy else "none"))
    if core:
        note("search_host_abort", "keys=300 gap_ms=2 timed_out=0 n=0 p50_ms=0.00 p95_ms=0.00 max_ms=0.00")
    else:
        note("search_host_abort", "keys=300 gap_ms=2 timed_out=0 n=299 p50_ms=0.30 p95_ms=1.00 max_ms=2.00")
    note("search_host_busy", "step=flood busy_max_ms=2.00 passes=500")
    note("search_host_flood", "pages=500 rows=10000 changed=1 limit=10 line_ok=1 timed_out=0 violations=rows_over_the_limit:1")
    now += 15000000000
    note("search_host_busy", "step=hang busy_max_ms=1.00 passes=300")
    note("search_host_hang", "deadline_ms=15000 answering_ms=15002.00 cancel_ms=15001.00 tasks=1 dones=1 done_taken=0 "
         "violations=none")
    note("search_host_busy", "step=throw busy_max_ms=1.00 passes=20")
    note("search_host_throw", "source=Fake_B kind=cpp hidden=1 searches=1 logs=1 line_visible=0")
    note("search_host_throw", "source=Fake_C kind=objc hidden=1 searches=1 logs=1 line_visible=0")
    note("search_host_isolated", "local=1 fake_a=1 fake_a_line_ok=1 second_sources=2 second_fakes=1")
    note("trial_end", "kind=search_host status=ok elapsed_ms=16000 keys=%d key_aborted=0 keys_same=%d keys_unstarted=%d" % (
        (2 if core else 4) * len(local_sources), len(local_sources), (2 if core else 0) * len(local_sources)))

# U2-1: the search flow trial, as the probe writes it over the run copy's layout: jl_search with its embedded Browser, or
# jl_browser=none beside a role panel. Browsing and the engine are the pins'. Mode 1: the keys, the Shows (each Return's
# flush and grouped draw a few ms later), Cmd+Z, the empty Return, the fork, the drag and the find; mode 0: the keys and the
# prompt.
# With app_mode flow_slow the Shows' grouped draws come 150 ms after their Return. U3-1 P3: a sections line with each key
# line, mode 1's PNGs, focus step, uncovered Shows and no-match step; the shell launch (plan "shell": 1) one pick, its
# sections and its PNG. U3-1 P6: the split launch (plan "split_local": 1, search_split_local pinned 1) each pick's
# Library and Elsewhere lines, then each source's Show all and the strip's menu. S43: the Instant launch (plan "instant": 1,
# search_mode pinned 1) its steps and each settle's line, the panel's flush after its Show; with app_mode flow_instant_slow
# the Shows near the ceiling take 9 ms. S43's K6: the links' lines and step in launches 1 and 3, after split_menu, after the
# shell's PNG, and alone in the plain launch (plan "plain": 1); with app_mode flow_links_bad a double-click navigates, and
# the split launch finds nothing in both sources.
# U3-2: the stream launch (plan "stream": 1, launch --fake-source stream, recorded in fake_source_env) is search_stream_trial's:
# each stream step's passes, rows on record, soft moves and record of its searches. With app_mode stream_moved a filled row
# moves in stream_error; with stream_slow a pass of stream_cancel is over the CPU rule; with stream_plain the host read Fake B
# as no Enter-only source.
STREAM_STEPS = (
    ("stream_pages_50", "gap_ms=50 a_filled=7 c_filled=4"), ("stream_pages_200", "gap_ms=200 a_filled=7 c_filled=4"),
    ("stream_pages_1000", "gap_ms=1000 a_filled=7 c_filled=4"),
    ("stream_cancel", "gap_ms=200 second_page=1 late_after_key=2 drawn=6 stale_refreshes=3 stale_kept=1 filled_in=1"),
    ("stream_error", "gap_ms=200 line_ok=1 c_filled=2 later_first=1 apart_ms=600.0 a_filled=2 a_blank=5 a_waiting=0 rule_ok=1"),
    ("stream_keep", "order_ok=1 collapse_moved=0 later_first=1 apart_ms=600.0 a_filled=1 a_blank=6 a_waiting=0 rule_ok=1"),
    ("stream_collapse", "order_ok=1 collapse_moved=5 later_first=0 apart_ms=440.0 a_filled=2 a_blank=0 a_waiting=0 rule_ok=1"),
    ("stream_enter", "line_ok=1 marked_local=1 shown=1 searches_after=1"),
    ("stream_single", "pressed=1 came=1 resolve_ms=14.0 resolves=1 track_refs=1 album_refs=0 refs_ok=1 start=nowplaying:0 start_ok=1 "
     "starts_delta=1 plays_delta=1 lock_reached=0 result=0 np_count=1 want=1 list_ok=1 kind_ok=1 label_ok=1 entity_ok=1 item_ok=1 "
     "cover_kept=1"),
    ("stream_album", "pressed=1 came=1 resolve_ms=16.0 resolves=1 track_refs=0 album_refs=1 refs_ok=1 count=5 want=5 list_ok=1 "
     "kind_ok=1 label_ok=1 entity_ok=1 gen_ok=1 uncovered=1 undo=1 redo=1"),
    ("stream_list", "pressed=1 came=1 resolve_ms=15.0 resolves=1 track_refs=8 album_refs=0 refs_ok=1 start=nowplaying:1 start_ok=1 "
     "starts_delta=1 plays_delta=1 lock_reached=0 result=0 np_count=8 want=8 list_ok=1 kind_ok=1 label_ok=1 entity_ok=1 item_ok=1 "
     "cover_kept=1"),
)
def search_stream_trial(index, note):
    spec = os.environ.get("SPL_PROBE_FAKE_SOURCE", "unset")
    with open(os.path.join(fake, "fake_source_env"), "w") as f:
        f.write(spec)
    if spec != "stream":
        note("trial_end", "kind=search_flow status=no_stream_fakes elapsed_ms=0 steps=0 passed=0 guard_stops=0")
        return
    note("search_stream_sources", "warm=1 order=Local,Fake_A,Fake_B,Fake_C tracks=46 warm_ms=400.0 a_kinds=track,album a_enter=0 "
         "a_single=0 a_resolve=1 a_debounce=0 b_kinds=track b_enter=%d b_single=0 b_resolve=1 b_debounce=0 c_kinds=track c_enter=0 "
         "c_single=1 c_resolve=1 c_debounce=400" % (0 if mode == "stream_plain" else 1))
    for name, fields in STREAM_STEPS:
        for part, wall in (("typing", 8.0), ("after", 19.0 if mode == "stream_slow" and name == "stream_cancel" else 6.0)):
            note("search_stream_sections", "step=%s part=%s try=1 lines=28 busy_max_ms=%.2f passes=40 busy_at_ms=80.0 busy_key=1 "
                 "busy_keys=1 busy_cpu_ms=%.2f busy_refreshes=1 busy_refresh_ms=3.00 busy_deliver_ms=0.10 busy_type_ms=4.00 "
                 "cpu_max_ms=%.2f busy_probe_ms=0.30 busy_blocked_ms=0.00 judged_max_ms=%.2f judged_wall_ms=%.2f "
                 "judged_at_ms=80.0 judged_cpu_ms=%.2f judged_probe_ms=0.30 judged_wait_ms=0.00 judged_blocked_ms=0.00 "
                 "judged_lock_calls=1 judged_gate_waits=0 judged_pageins=0 unpaged_max_ms=%.2f draw_max_ms=1.00 state_saves=0 "
                 "state_save_max_ms=0.00 load1=1.00 sampler=1 judged_refreshes=1 judged_refresh_ms=3.00" % (
                     name, part, wall, wall - 0.5, wall - 0.5, wall - 0.8, wall, wall - 0.5, wall - 0.8))
        moved = 1 if mode == "stream_moved" and name == "stream_error" else 0
        for line in (name, name + "_return") if name == "stream_enter" else (name,):
            note("search_stream_frames", "step=%s try=1 refreshes=20 filled=13 show_alls=4 moved=%d id_changed=0 gone=0 "
                 "source_moved=0 %s first_move=%s" % (
                     line, moved, "own_moved=4 own_by=Fake_A:4 own_stood_ms=3.0" if name == "stream_collapse"
                     else "own_moved=0 own_by=none own_stood_ms=0.0", "Fake_C/tracks/0/502.0/480.0" if moved else "-"))
            note("search_stream_soft", "step=%s try=1 placeholders_moved=0 stale_moved=0 cause=none collapsed_by=none "
                 "show_all_moved=0 return_moved=0 return_most=0.0" % line)
        late = name == "stream_cancel"
        note("search_stream_step", "step=%s try=1 ok=1 playing=0 guard_stops=0 %s settled=1 keys=6 tasks=13 done_once=1 pages_a=4 "
             "pages_c=4 last_a=8 last_c=4 refreshes=20 late_offered=%d late_taken=0 violations=%s searches_b=0" % (
                 name, fields, 2 if late else 0, "Fake_A.page_after_cancel:2" if late else "none"))
    note("search_stream_refresh", "lines=28 refreshes=96 mean_us=3600.0 max_us=5100.0")
    note("trial_end", "kind=search_flow status=ok elapsed_ms=60000 steps=%d passed=%d guard_stops=0" % (
        len(STREAM_STEPS), len(STREAM_STEPS)))

search_flow_plan = any(t.get("kind") == "search_flow" for t in plan["trials"])
def search_flow_trial(index, trial):
    global now
    browsing = pinned.get("jl.browsing.enabled", 0) or 0
    engine = (pin or {}).get("search_engine", 1)
    layout = os.path.join(home, "Library/foobar2000-v2/UI-Layout.txt")
    text = open(layout).read() if os.path.exists(layout) else ""
    element = 1 if "jl_search" in text else 0
    embedded = 0 if "jl_browser=none" in text else element
    panel = 1 if embedded or "jl_bind=role:browser" in text else 0
    def note(tag, body):
        global now
        now += 1000000
        lines.append("# %s\t%d\tindex=%d %s" % (tag, now, index, body))
    def step(name, body):
        note("search_flow_step", "step=%s ok=1 playing=0 guard_stops=0 %s" % (name, body))
    shell = 1 if trial.get("shell") else 0
    split_plan = 1 if trial.get("split_local") else 0
    split = pinned.get("search_split_local", 0) or 0
    instant_plan = 1 if trial.get("instant") else 0
    search_mode = pinned.get("search_mode", 0) or 0
    plain = 1 if trial.get("plain") else 0
    stream = 1 if trial.get("stream") else 0
    def links(name, cases):
        passed = 0
        for case, body in cases:
            ok = 0 if mode == "flow_links_bad" and case == "list_double" else 1
            passed += ok
            note("search_flow_link", "step=%s case=%s ok=%d playing=0 guard_stops=0 %s" % (
                name, case, ok, body if ok else body.replace("shows=0 kept=1", "shows=1 kept=0")))
        note("search_flow_step", "step=%s ok=%d playing=0 guard_stops=0 cases=%d cases_ok=%d dbl_interval=500.0" % (
            name, 1 if passed == len(cases) else 0, len(cases), passed))
    def link_shown(count, wait=560.0, interval=500.0):
        return ("came=1 up_shows=0 shows=1 waited_ms=%.1f dbl_interval=%.1f count=%d want=%d count_ok=1 origin_ok=1 query_ok=1 "
                "focus_ok=1 text_same=1 responder=browser" % (wait, interval, count, count))
    def sections(pick, window, ref, albums, artists):
        note("search_flow_sections", "pick=%d window=%d settled=1 ref=%d shown=1 covers=%d browser_alpha=%s tracks_rows=4 "
             "albums_rows=%d artists_rows=%d stale=0 placeholders=0 show_all=1 rows_ok=1 busy_max_ms=6.20 passes=40 "
             "pill_same=1" % (pick, window, ref, embedded, "0.00" if embedded else "-1.00", albums, artists))
    note("search_settle", "status=ok waited_ms=1200 panels=1 work=0 changes=0 quiet=1")
    note("trial_begin", "kind=search_flow element=%d params=browser=%s,shell=0,slot=-,chrome=full,style=- embedded=%d "
         "browser_panel=%d mode=%d engine=%d playlists=4 f10k=1 shell=%d split_plan=%d split_local=%d instant_plan=%d "
         "search_mode=%d plain_plan=%d page_asked=%d stream_plan=%d fake=%s" % (
             element, "embedded" if embedded else "none", embedded, panel, browsing, engine, shell, split_plan, split,
             instant_plan, search_mode, plain, shell, stream,
             {"1": "plain", "stream": "stream"}.get(os.environ.get("SPL_PROBE_FAKE_SOURCE"), "none")))
    if not element:
        note("trial_end", "kind=search_flow status=no_element elapsed_ms=0 steps=0 passed=0 guard_stops=0")
        return
    note("search_picks", "picks=12 keyword_skips=0")
    if stream:
        search_stream_trial(index, note)
        return
    note("search_flow_ref", "engine=%s n=10000 ok=1 ms=20.00" % ("own" if engine == 1 else "core"))
    writes = "playlists_same=1 browser_same=1 undo_same=1 active_same=1"
    if split_plan:
        note("search_flow_split_ref", "library_items=15 library_kept=15 kept=10000")
        for pick in range(8):
            lib = 2 if pick == 3 else 0
            note("search_flow_split_lines", "pick=%d qlen=5 settled=1 lib=%d else=%d ref=40 ref_lib=%d ref_else=%d sum_ok=1 "
                 "match=1 marked_lib=1 marked_else=0 local_line=0 headers=Library,Elsewhere headers_ok=1 lib_show_all=%d "
                 "else_show_all=1" % (pick, lib, 40 - lib, lib, 40 - lib, 1 if lib else 0))
        step("typing", "keys_checked=8 keys_matched=8 " + writes)
        note("search_flow_split_show", "source=Library settled=1 item=9 want=2 pressed=1 came=1 count=2 count_ok=1 "
             "entity_ok=1 gen_ok=1 ok=1")
        note("search_flow_split_show", "source=Elsewhere settled=1 item=21 want=38 pressed=1 came=1 count=38 count_ok=1 "
             "entity_ok=1 gen_ok=1 ok=1")
        step("split_show", "shows=2 shows_ok=2 best_pick=3 best_lib=2")
        step("split_keys", "tested=1 lib=2 else=38 right=1 return=1 browser_left=1 browser_right=1 click=1 fresh=1")
        step("split_menu", "menu=1 items=6 title_ok=1 on=%d tooltip_ok=1 modes_ok=1 off_lines=1 outside_none=1" % split)
        links("split_link", (("container", "kind=album spans=%d " % (0 if mode == "flow_links_bad" else 1) +
                              link_shown(14, 60.0, 0.0)),))
        note("trial_end", "kind=search_flow status=ok elapsed_ms=8000 steps=4 passed=4 guard_stops=0")
        return
    if instant_plan:
        if search_mode != 1:
            note("trial_end", "kind=search_flow status=not_instant elapsed_ms=100 steps=0 passed=0 guard_stops=0")
            return
        note("search_flow_instant_texts", "candidates=40 ceiling=15000 fill_hits=9000 other_hits=8000 near_hits=14000 "
             "over_hits=52000")
        # A settle's Show, its flush 1 ms after it, and its line stamped at the Show.
        def settle(case, hits, wait=301.0):
            global now
            show_ms = 9.0 if mode == "flow_instant_slow" and case == "near" else 4.0
            now += 400000000
            at = now
            now += int(show_ms * 1000000)
            ev("cb_flush_b")
            ev("delta_e", 1, 0, hits)
            ev("cb_flush_e")
            lines.append("# search_flow_settle\t%d\tindex=%d case=%s ok=1 hits=%d count=%d shows=1 order_ok=1 origin_ok=1 "
                         "wait_ms=%.1f resolve_ms=20.0 hash_us=150.0 hash_tracks=%d show_ms=%.3f busy_max_ms=6.20 passes=40 "
                         "judged_max_ms=5.20 unpaged_max_ms=5.20 busy_cpu_ms=5.00 sampler=1" % (
                             at, index, case, hits, hits, wait, hits, show_ms))
            return "came=1 shows=1 count_ok=1 origin_ok=1 order_ok=1 wait_ms=%.1f" % wait
        step("instant_fill", settle("fill", 9000) + " waited=1 covers=0 uncovered=1 field=1")
        step("instant_again", "shows=0 kept=1")
        step("instant_edit_back", settle("edit_back", 9000) + " back=1 same_tracks=1 waited=1")
        step("instant_return", "returned=1 shows=0 kept=1 first_row=1")
        step("instant_back", "focused=1 shows=0 kept=1 field=1 covers=0")
        step("instant_keys", settle("keys", 8000) + " waited=1 covers=0 field=1")
        settle("down", 9000, 61.0)
        step("instant_down", "pending=1 down=1 at_once=1 shows=1 count_ok=1 first_row=1")
        step("instant_left", "down=1 left=1 shows=1 count_ok=1 away=1")
        step("instant_esc", "pending=1 shows=0 kept=1 empty=1")
        step("instant_over", "hits=52000 settled=1 shows=0 kept=1 covers=1 to_show=1 return_shown=1 return_shows=1 count_ok=1 "
             "uncovered=1 first_row=1")
        for turn in range(5):
            settle("near" if turn % 2 == 0 else "near_between", 14000 if turn % 2 == 0 else 9000)
        step("instant_near", "turns=5 turns_ok=5 hits=14000")
        step("instant_ime", "pending=1 marked=1 marked_shows=0 none_pending=1 still_marked=1 committed=1 waited=1 " +
             settle("ime", 9000))
        step("instant_mouse", "settled=1 ran=1 counted=1 shows=0 kept=1 focus=browser")
        step("instant_focus", "settled=1 ran=1 shows=0 kept=1 focused=1")
        note("trial_end", "kind=search_flow status=ok elapsed_ms=30000 steps=12 passed=12 guard_stops=0")
        return
    if plain:
        links("plain_link", [(style + case, body) for style, case, body in (
            ("list_", "artist", link_shown(40) + " list_same=1 active_same=1 selected_ok=1"),
            ("list_", "header", "header=none header_row=1 group_selected=1 shows=0 kept=1"),
            ("list_", "drag", "pressed=1 began=1 none_pending=1 shows=0 kept=1"),
            ("list_", "double", "other_plays=1 link_plays=1 same_item=1 shows=0 kept=1"),
            ("list_", "key", "shows=0 kept=1 ran=1 dropped=1 focus=field from=1 to=1"),
            ("list_", "added", "hinted=1 tagged=1 stale=1 link=1 taken_out=1 " + link_shown(41, 640.0)),
            ("rows_", "artist", link_shown(40) + " list_same=1 active_same=1 selected_ok=1"),
            ("rows_", "album", link_shown(12) + " list_same=1 active_same=1 selected_ok=1"),
            ("rows_", "header", "header=none header_row=1 group_selected=1 shows=0 kept=1"),
            ("rows_", "drag", "pressed=1 began=1 none_pending=1 shows=0 kept=1"),
            ("rows_", "double", "other_plays=1 link_plays=1 same_item=1 shows=0 kept=1"))])
        note("trial_end", "kind=search_flow status=ok elapsed_ms=15000 steps=1 passed=%d guard_stops=0" % (
            0 if mode == "flow_links_bad" else 1))
        return
    # U3-1 P2: the window pick first, past Local's 2,000-hit window, its counts with "+"; the picks within it.
    if not shell:
        note("search_flow_key", "pick=-1 qlen=1 keys=1 settled=1 strip=9000 ref=9000 match=1 settle_ms=30.0 window=1 "
             "albums=10 artists=10 albums_plus=1 artists_plus=1 ref_albums=800 ref_artists=300")
        sections(-1, 1, 9000, 3, 3)
    for pick in range(1 if shell else 8):
        note("search_flow_key", "pick=%d qlen=5 keys=5 settled=1 strip=40 ref=40 match=1 settle_ms=30.0 window=0 albums=3 "
             "artists=2 albums_plus=0 artists_plus=0 ref_albums=3 ref_artists=2" % pick)
        sections(pick, 0, 40, 3, 2)
    step("typing", "keys_checked=%d keys_matched=%d %s" % (1 if shell else 8, 1 if shell else 8, writes))
    # The PNGs as files too (the Glass check compares the dark and Glass ones' bytes), each line with Glass as it was.
    def png(name, red, glass=0, dark=0):
        write_png(os.path.join(os.path.dirname(plan_path), name), red)
        note("search_flow_png", "status=ok file=%s w=800 h=900 display=on locked=0 shown=1 glass=%d fill=%d own_blur=%d "
             "reduce=0 appearance=%s bar_view=1 strip_view=1 strip_lines=1 field_text_ok=1 bar_spread=200 strip_spread=180 "
             "bar_drawn=1 strip_drawn=1 results_clips=1 capture=window"
             % (name, glass, 0 if glass else 1, glass, "dark" if dark else "light"))
    if shell:
        png("search-shell.png", 120)
        links("shell_link", (("page", "reach=page hover=artist hand=1 menu=1 items=2"),
                             ("cold", link_shown(40, 812.5) + " page=1 active_same=1 nav_cold_ms=312.5 link_pass_max_ms=11.20"),
                             ("held", "shows=0 kept=1 page=1 focus_ok=1 responder=browser"),
                             ("unknown", "began=1 shows=0 kept=1 page_stays=1")))
        note("trial_end", "kind=search_flow status=ok elapsed_ms=9000 steps=2 passed=2 guard_stops=0")
        return
    if not browsing:
        # U3-1 P4: a row's Return with Browsing off, before the prompt step.
        step("verb_off", "item=2 pressed=1 notice=1 buttons=1 showing=0 nothing=1 no_np=1 dismissed=1 " + writes)
        step("prompt", "returned=1 notice=1 buttons=1 showing=0 " + writes)
        step("turn_on", "shown=1 only_switch=1 writes=4 switch_writes=1 owner_writes=2 view_writes=1 other_writes=0 other_keys=- stored_before=- stored=1 legacy_before=1 legacy=1 browser_before=0 "
             "browser_made=1 count=40 np_before=0 np_now=0 playlists_before=4 playlists=5")
        step("fork", "focus=3 start=nowplaying:3 starts_delta=1 direct=1 lock_reached=0 result=0 fork_us=500 np_count=40 "
             "np_same=1 np_made=1")
        note("trial_end", "kind=search_flow status=ok elapsed_ms=5000 steps=5 passed=5 guard_stops=0")
        return
    png("search-sections-light.png", 200)
    png("search-sections-dark.png", 30, dark=1)
    png("search-sections-glass.png", 50, glass=1, dark=1)
    step("focus", "covered=1 first=2 down_row=1 mark_local=1 cover_kept=1 up_field=1 esc_field=1 cover_after_keys=1 "
         "uncovered=1 recovered=1 empty_down=%d" % (1 if embedded else -1))
    note("search_flow_candidates", "candidates=20 a_hits=9000 b_hits=8000 large_hits=10000 largest_hits=10000")
    hits = [9000 if i % 2 == 0 else 8000 for i in range(12)] + [10000]
    for i, h in enumerate(hits):
        note("search_flow_return", "show=%d hits=%d pair=%d warm=%d resolve_ms=2.0" % (i, h, 1 if i < 12 else 0,
                                                                                   1 if i >= 2 else 0))
        ev("h_added", h)
        if mode == "flow_slow":
            now += 150000000
        ev("draw_b")
        ev("draw_e")
        ev("draw_r1", 0, 40, 10)
        ev("draw_r2", 0, 0, 40)
        ev("draw_r3", 0, 2, 0)
        note("search_flow_show", "show=%d ok=1 hits=%d count=%d count_ok=1 kind_ok=1 label_ok=1 gen_ok=1 holds=1 capped=0 "
             "cap_ok=1 embedded=%d responder=1 focus=1 same_browser=1 settled=1 came=1 qlen=2 uncovered=1" % (i, h, h, embedded))
    step("show", "shows=13 shows_ok=13")
    step("nomatch", "returned=1 settled=1 notice=1 covered_before=0 uncovered=1 qlen=10")
    step("undo", "key_undo=1 back_one_show=1 key_redo=1 redo_last=1")
    # U3-1 P4's row verbs, each on one of Local's rows; Show all last, the last Show's hits.
    play = ("pressed=1 came=1 resolve_ms=0.80 start=nowplaying:1 start_ok=1 starts_delta=1 plays_delta=1 lock_reached=0 "
            "result=0 fork_us=500 count=10 want=10 count_ok=1 kind_ok=1 label_ok=1 entity_ok=1 via_ok=1 item_ok=1 "
            "cover_kept=1")
    def shown(count, container, ms):
        return ("pressed=1 came=1 resolve_ms=%s count=%d want=%d count_ok=1 kind_ok=1 label_ok=1 entity_ok=1 gen_ok=1 "
                "holds=1 panel_ok=1 uncovered=1 embedded=%d responder=1 focus=1 item_ok=1 container=%s container_resolves=%d "
                "container_ms=%s undo=1 redo=1" % (ms, count, count, embedded, container, 0 if container == "-" else 1,
                                                   "-" if container == "-" else "5.00"))
    for verb, item, body in (("return_track", 4, play), ("shift_return_track", 4, play),
                             ("option_return_track", 3, shown(10, "-", "1.00")), ("return_album", 9, shown(12, "album", "20.00")),
                             ("option_return_album", 9, shown(12, "album", "20.00")),
                             ("return_artist", 13, shown(40, "artist", "25.00")),
                             ("q_track", 3, "pressed=1 came=1 resolve_ms=0.70 queued=1 queues_delta=1 item_ok=1 cover_kept=1"),
                             ("show_all", 16, shown(10000, "-", "60.00"))):
        note("search_flow_verb", "verb=%s ok=1 item=%d settled=1 playing=0 guard_stops=0 %s" % (verb, item, body))
    step("verbs", "verbs=8 verbs_ok=8")
    # U3-1 P5: Local's track row 0 dragged, album row 0 not.
    step("row_drag", "item=3 kind=item_promise read=1 src_local=1 loc_same=1 sub_same=1 file_url=1 file_same=1 text=- "
         "mask_copy=1 album_item=9 album_drag=0 types_file_url=1 urls_only=1 url_same=1 stats_known=1 via_link=1")
    # S43's Back to the results: a line a case, then the step.
    def seen(focus="field", cover=1, hashes=0):
        return ("uncovered_before=1 taken=1 cover=%d focus=%s text_whole=1 swallowed=%d removed=0 kept=1 hashes=%d" % (
            cover, focus, cover, hashes))
    again = " again=1 again_shows=0 again_kept=1 again_uncovered=1 again_responder=1"
    for case, body in (("field", seen() + again), ("row", "row_ok=1 " + seen("row") + again),
                       ("command", "forward_kept=1 menu=1 remove_item=0 " + seen() + again),
                       ("sorted", "sorted=1 by=header " + seen() + again),
                       ("put_back", "gone=1 gone_cover=0 " + seen(hashes=1) + again),
                       ("edited", "typed=1 " + seen() + " count=9000 want=9000 count_ok=1"),
                       ("typed_again", seen() + " control=1 caret_end=1 fewer=1 way=app keyed=0 new_shown=1 new_shows=1 count_ok=1 uncovered=1"),
                       ("rebuilt", "rebuilt=1 " + seen() + " new_shown=1 new_shows=1 count_ok=1 uncovered=1"),
                       ("other_show", "replaced=1 count=3 " + seen("browser", 0))):
        note("search_flow_back", "case=%s ok=1 playing=0 guard_stops=0 shown=1 %s" % (case, body))
    step("browser_back", "cases=9 cases_ok=9 last_show=1")
    # S43's links (K6): in launch 3's layout nothing covers the Browser's panel, so its hover stays under the results.
    links("browser_link", (
        ("list_hover", "hover=artist hand=1 index_ok=1 beside=none beside_hand=0 header=album header_hand=1 gone=1"),
        ("list_covered", "typed=1 embedded=%d covers=%d hover=%s hand=%d" % (
            embedded, embedded, "none" if embedded else "artist", 0 if embedded else 1)),
        ("list_album", link_shown(12)), ("list_held", "shows=0 kept=1 focus_ok=1 responder=browser"),
        ("list_back", seen()),
        ("list_double", "pending=1 cancelled=1 start=nowplaying:1 starts_delta=1 direct=1 lock_reached=0 result=0 fork_us=500 np_same=1 shows=0 "
         "kept=1"),
        ("list_key", "pending=1 cancelled=1 shows=0 kept=1 from=1 to=2 moved=1"),
        ("list_edit", "pending=1 added=1 shows=0 kept=0 cancelled=1"), ("list_command", "none_pending=1 shows=0 kept=1"),
        ("list_drag", "pressed=1 began=1 none_pending=1 shows=0 kept=1"),
        ("list_header", link_shown(12) + " header=album link_pass_max_ms=7.40"),
        ("list_menu", "menu=1 items=2 sent=1 " + link_shown(12, 52.0, 0.0)), ("rows_artist", link_shown(40))))
    step("empty", "returned=1 gen_same=1 no_notice=1 showing=0 " + writes)
    step("fork", "focus=3 start=nowplaying:3 starts_delta=1 direct=1 lock_reached=0 result=0 fork_us=500 np_count=10000 "
         "np_same=1")
    step("drag", "rows=5 captured=5 read=5 same=5 first=item_url local=1")
    # H4 (design S37): Cmd+F in the Browser panel.
    step("find", "took=1 typed=1 ready=1 comparable=1 count=10000 browser_count=10000 count_ok=1 first_ok=1 marks=1 "
         "status_ok=1 next_ok=1 g_took=1 previous_ok=1 closed=1 selected=1 focused=1 responder=1 host_focus=1 "
         "host_selected=1 shortcut=1 field_focused=1 qlen=2")
    note("trial_end", "kind=search_flow status=ok elapsed_ms=20000 steps=13 passed=%d guard_stops=0" % (
        12 if mode == "flow_links_bad" else 13))

# P9S-F: the fields trial, as the probe writes it for a host whose headers follow every refresh: a line per planned round
# and storm round, each updated, nothing off main, C10's switch back validated and updated, the put back. The provider is the
# launch's SPL_PROBE_FIELDS (launch --fields), recorded in fields_env; with none, provider=0 and nothing else runs. With
# app_mode fields_stale the fourth round's headers never show its value; with fields_c10stale the switch back's don't, as a
# build whose clean entry hid the refresh would (C10).
fields_plan = any(t.get("kind") == "fields" for t in plan["trials"])

# The tag editing trial (S47): Tests/fake_tag_edit.py makes the edits in the launch's files and has the lines. app_mode
# tag_lost: one edit loses another field of its file.
tag_edit_plan = any(t.get("kind") == "tag_edit" for t in plan["trials"])
def tag_edit_trial(index, trial):
    global now
    now += 1000000
    with open(os.path.join(fake, "tag_env"), "w") as f:
        f.write(os.environ.get("SPL_PROBE_FIELDS", "unset"))
    sys.dont_write_bytecode = True  # the module is in the worktree
    with open(os.path.join(fake, "tag_edit_module")) as f:
        spec = importlib.util.spec_from_file_location("fake_tag_edit", f.read().strip())
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    lines.extend(module.run(trial, index, now, "rows_bpm_mp3" if mode == "tag_lost" else None))

# The tag links trial (S48): Tests/fake_tag_links.py has its lines and makes its two edits. app_mode links_differ: the core
# engine finds a track fewer for a typed range.
tag_links_plan = any(t.get("kind") == "tag_links" for t in plan["trials"])
def tag_links_trial(index, trial):
    global now
    now += 1000000
    sys.dont_write_bytecode = True  # the module is in the worktree
    with open(os.path.join(fake, "tag_links_module")) as f:
        spec = importlib.util.spec_from_file_location("fake_tag_links", f.read().strip())
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    lines.extend(module.run(trial, index, now, mode == "links_differ"))

# The notes trial: every step the report asks for, passed. app_mode notes_lost: launch 2 finds a note elsewhere.
notes_plan = any(t.get("kind") == "notes" for t in plan["trials"])
def notes_trial(index, trial):
    global now
    now += 1000000
    sys.dont_write_bytecode = True  # the module is in the worktree
    with open(os.path.join(fake, "notes_module")) as f:
        spec = importlib.util.spec_from_file_location("probe_report", f.read().strip())
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    part = str(trial["part"])
    lines.append("# trial_begin\t%d\tindex=%d kind=notes part=%s props=%d" % (now, index, part, int(part) - 1))
    for name in module.NOTES_STEPS[part]:
        lost = mode == "notes_lost" and name == "found"
        lines.append("# notes_check\t%d\tindex=%d name=%s ok=%d why=%s ms=9.00 at=0,10,40"
                     % (now, index, name, 0 if lost else 1, "misplaced" if lost else "-"))
    lines.append("# trial_end\t%d\tindex=%d kind=notes part=%s status=ok checks=1 failed=0 props=%d elapsed_ms=9 guard_stops=0"
                 % (now, index, part, 2 - int(part)))

def fields_trial(index, trial):
    global now
    provider = os.environ.get("SPL_PROBE_FIELDS") == "1"
    with open(os.path.join(fake, "fields_env"), "w") as f:
        f.write(os.environ.get("SPL_PROBE_FIELDS", "unset"))
    rounds = [r for r in trial.get("rounds", []) if isinstance(r, dict)]
    storm = trial.get("storm", {})
    storm_rounds = storm.get("rounds", 0) if isinstance(storm, dict) else 0
    now += 1000000
    lines.append("# trial_begin\t%d\tindex=%d kind=fields provider=%d setting=header panels=1 rounds=%d storm=%d display=off locked=1"
                 % (now, index, 1 if provider else 0, len(rounds), storm_rounds))
    if not provider:
        lines.append("# trial_end\t%d\tindex=%d kind=fields status=no_provider elapsed_ms=0 rounds=0 storm=0 guard_stops=0"
                     % (now, index))
        return
    lines.append("# fields_settle\t%d\tindex=%d status=ok waited_ms=2000 panels=1 work=0 changes=0 quiet=1" % (now, index))
    lines.append("# fields_ready\t%d\tindex=%d shown=f10k up=full count=10000 groups=1400 applied=1 spec_hash=0123456789abcdef"
                 % (now, index))
    def round_line(number, phase, k, layout, updated):
        global now
        now += 1000000000
        inline = layout == "contiguous" and k <= 50
        lines.append("# fields_round\t%d\tindex=%d round=%d phase=%s k=%d layout=%s up=full watched=%d in_view=%d gap_ms=1000 "
                     "refresh_ms=0.50 cb_ms=0.10 cb_tracks=%d hook=0 flush_ms=0.20 find_hop_ms=0.80 inline_ms=%s land_ms=%s "
                     "rebuild_ms=0.00 main_ms=1.20 lookups=1 lookup_ms=0.60 found=%d reread=%s main_tracks=%d bg_tracks=%d "
                     "reread_ms=%s field_calls=%d latency_ms=%s updated=%d quiet=ok off_main=0"
                     % (now, index, number, phase, k, layout, min(k, 16), min(k, 30), k, "0.40" if inline else "0.00",
                        "0.00" if inline else "2.00", k, "inline" if inline else "bg", k + 10 if inline else 0,
                        0 if inline else 10000, "0.00" if inline else "120.00", k + 10, "8.00" if updated else "-",
                        1 if updated else 0))
    for number, spec in enumerate(rounds, 1):
        k = 10000 if spec.get("layout") == "all" else spec.get("k", 0)
        round_line(number, "round", k, spec.get("layout", "-"), not (mode == "fields_stale" and number == 4))
    for number in range(1, storm_rounds + 1):
        round_line(number, "storm", storm.get("k", 0), "scattered", True)
    now += 1000000
    lines.append("# fields_away\t%d\tindex=%d status=ok waited_ms=2500 panels=1 work=0 changes=0 quiet=1" % (now, index))
    lines.append("# fields_c10\t%d\tindex=%d step=away shown=f50k rows=16 shared=16" % (now, index))
    lines.append("# fields_c10\t%d\tindex=%d step=refresh rows=16 refresh_ms=0.30 cb_ms=0.05 lookups=1 found=16 main_ms=0.20 "
                 "quiet=ok off_main=0" % (now, index))
    stale = mode == "fields_c10stale"
    lines.append("# fields_c10\t%d\tindex=%d step=back shown=f10k hit=1 freshness=%s completion=%s validated=%d val_changed=%s "
                 "watched=16 in_view=16 main_ms=10.00 reread=%s bg_tracks=%d reread_ms=%s latency_ms=%s updated=%d quiet=ok "
                 "off_main=0" % (now, index, "clean" if stale else "epoch", "clean" if stale else "validate", 0 if stale else 1,
                                 "-" if stale else "1", "open" if stale else "validation+open", 0 if stale else 10000,
                                 "0.00" if stale else "150.00", "-" if stale else "160.00", 0 if stale else 1))
    lines.append("# fields_put_back\t%d\tindex=%d handles=10016 active_back=1 provider_off=1 quiet=ok" % (now, index))
    lines.append("# trial_end\t%d\tindex=%d kind=fields status=ok elapsed_ms=40000 rounds=%d storm=%d guard_stops=0"
                 % (now, index, len(rounds), storm_rounds))

# P9-4: the prefs trial, as the probe writes it, for a build whose pages lay out clean: the launch settled before the
# count (D309), nothing written on open, each control writing its key (Album Art's size also group_column_width), the
# group pattern's box ticked and unticked (P9-6), the rule held. With app_mode prefs_bad the open writes the preset list, as the end of editing did before P9-D8. Try JL
# Shell (P9-10) as the copy opens it (no jl_shell: the gate, no row), in each of the probe's 17 cases with its layout line,
# its row and two renders, then back as it opened; jl_dependency's keys and folder as before, by value and by entry (P9-L).
# Then the page widened to 3 and 4 columns and back to 2 with the header pattern field being edited (P10-2), each step
# with its layout line and its prefs_columns line, 3 and 4 rendered. With app_mode prefs_shell_cut LayoutChanged's card
# cuts a text.
PREFS_COLUMN_STEPS = [("3", 3, 1011, 978, 1050, "1", "-"), ("4", 4, 1329, 1296, 1017, "1", "-"),
                      ("3down", 3, 1312, 978, 1050, "1", "-"), ("2", 2, 660, 660, 1316, "-", "1")]
PREFS_SHELL_CASES = [("ready", "ready", "none", 1, 0, 1, "switch"), ("ready_old_shell", "ready", "none", 1, 1, 1, "switch"),
                     ("ready_no_shell", "ready", "none", 0, 1, 0, "-"), ("own_layout", "own_layout", "none", 1, 0, 1, "switch"),
                     ("already_shell", "already_shell", "none", 1, 0, 1, "-"),
                     ("in_shell", "in_shell", "none", 1, 0, 2, "back,show_saved"),
                     ("in_shell_not_loaded", "in_shell", "none", 0, 1, 3, "back,show_saved"),
                     ("in_shell_edited", "in_shell_edited", "none", 1, 0, 3, "back,show_saved"),
                     ("in_shell_no_file", "in_shell", "none", 1, 0, 2, "back,show_saved"),
                     ("in_shell_edited_missing", "in_shell_edited", "none", 1, 0, 3, "back,show_saved"),
                     ("layout_changed", "layout_changed", "none", 1, 0, 2, "switch,back,show_saved"),
                     ("layout_changed_no_shell", "layout_changed", "none", 0, 1, 2, "back,show_saved"),
                     ("backup_damaged", "backup_damaged", "none", 1, 0, 1, "show_folder"),
                     ("error", "error", "none", 1, 0, 1, "-"),
                     ("record_not_removed", "own_layout", "record_not_removed", 1, 0, 1, "restart"),
                     ("switched_restart_failed", "in_shell", "switched_restart_failed", 1, 0, 3, "back,show_saved"),
                     ("restored_restart_failed", "own_layout", "restored_restart_failed", 1, 0, 1, "-")]
def prefs_shell_line(index, case, mode, notice, resolves, gate, count, buttons, height):
    return ("# prefs_shell\t%d\tindex=%d case=%s mode=%s notice=%s resolves=%d version=%d card=1 gate=%d want_gate=%d "
            "lines=%d want_lines=%d texts=1 buttons=%s want_buttons=%s card_h=%d"
            % (now, index, case, mode, notice, resolves, resolves, gate, gate, count, count, buttons, buttons, height))
PREFS_ROWS = [("display_size", "popup"), ("column_header_size", "popup"), ("header_accent_color", "popup"),
              ("header_display_style", "popup"), ("group_header_spacing", "popup"), ("inline_album_spacing", "popup"),
              ("glass_background", "checkbox"), ("now_playing_shading", "checkbox"), ("dim_parentheses", "checkbox"),
              ("show_group_duration", "checkbox"), ("debug_rendering", "checkbox"), ("drag_to_finder_move", "checkbox"),
              ("queue_display_style", "popup"), ("doubleclick_preserves_queue", "checkbox"),
              ("keep_playing_playlist", "checkbox"), ("finder_open_behavior", "popup"),
              ("sort_library_selection", "checkbox"), ("show_first_subgroup_header", "checkbox"),
              ("hide_single_subgroup", "checkbox"), ("display_style", "popup"), ("rows_group_headers", "popup"),
              ("grid_tile_size", "popup"), ("album_art_size", "slider"), ("search_mode", "popup"),
              ("search_split_local", "checkbox"), ("link_click", "popup")]
def prefs_trial(index, trial):
    global now
    drive = trial.get("drive") is True
    now += 1000000
    lines.append("# prefs_settle\t%d\tindex=%d status=ok waited_ms=420 panels=1 work=0 changes=0 quiet=1" % (now, index))
    lines.append("# trial_begin\t%d\tindex=%d kind=prefs drive=%d" % (now, index, 1 if drive else 0))
    lines.append("# prefs_layout\t%d\tindex=%d page=main page_w=660 page_h=1316 columns=2 cards=6 help=4 help_texts=4 overlaps=0 outside=0 cut=0 preview_cut=0" % (now, index))
    lines.append("# prefs_layout\t%d\tindex=%d page=behavior page_w=660 page_h=667 columns=2 cards=2 help=2 help_texts=2 overlaps=0 outside=0 cut=0 preview_cut=0" % (now, index))
    lines.append("# prefs_layout\t%d\tindex=%d page=columns page_w=660 page_h=486 columns=2 cards=1 help=0 help_texts=0 overlaps=0 outside=0 cut=0 preview_cut=0" % (now, index))
    lines.append("# prefs_layout\t%d\tindex=%d page=columns_page page_w=660 page_h=700 columns=2 cards=3 help=0 help_texts=0 overlaps=0 outside=0 cut=0 preview_cut=0" % (now, index))
    for name in ("prefs-main-light.png", "prefs-main-dark.png", "prefs-behavior-light.png", "prefs-behavior-dark.png",
                 "prefs-columns-light.png", "prefs-columns-page-light.png", "prefs-columns-page-dark.png"):
        open(os.path.join(os.path.dirname(events_path), name), "wb").close()
        lines.append("# prefs_png\t%d\tstatus=ok file=%s w=1320 h=2632" % (now, name))
    lines.append(prefs_shell_line(index, "open", "ready", "none", 0, 1, 0, "-", 150))
    for case, shell_mode, notice, resolves, gate, count, buttons in PREFS_SHELL_CASES:
        now += 50000000
        cut = 1 if mode == "prefs_shell_cut" and case == "layout_changed" else 0
        lines.append("# prefs_layout\t%d\tindex=%d page=shell_%s page_w=660 page_h=1366 columns=2 cards=6 help=4 help_texts=4 overlaps=0 "
                     "outside=0 cut=%d preview_cut=0" % (now, index, case, cut))
        lines.append(prefs_shell_line(index, case, shell_mode, notice, resolves, gate, count, buttons, 200))
        for look in ("light", "dark"):
            name = "prefs-shell-%s-%s.png" % (case, look)
            open(os.path.join(os.path.dirname(events_path), name), "wb").close()
            lines.append("# prefs_png\t%d\tstatus=ok file=%s w=1320 h=432" % (now, name))
    lines.append(prefs_shell_line(index, "back", "ready", "none", 0, 1, 0, "-", 150))
    for at, columns, window_w, page_w, page_h, top, back in PREFS_COLUMN_STEPS:
        now += 10000000
        lines.append("# prefs_layout\t%d\tindex=%d page=cols_%s page_w=%d page_h=%d columns=%d cards=6 help=4 help_texts=4 "
                     "overlaps=0 outside=0 cut=0 preview_cut=0" % (now, index, at, page_w, page_h, columns))
        lines.append("# prefs_columns\t%d\tindex=%d at=%s want=%d window_w=%d clip_w=%d columns=%d page_w=%d page_h=%d views=1 "
                     "editor=1 ended=0 top=%s back=%s" % (now, index, at, columns, window_w, window_w, columns, page_w, page_h,
                                                          top, back))
        if at in ("3", "4"):
            name = "prefs-cols%s-light.png" % at
            open(os.path.join(os.path.dirname(events_path), name), "wb").close()
            lines.append("# prefs_png\t%d\tstatus=ok file=%s w=%d h=%d" % (now, name, 2 * page_w, 2 * page_h))
    lines.append("# prefs_columns\t%d\tindex=%d at=end field=1 took=1 enabled=0 ended=1" % (now, index))
    lines.append("# prefs_dep\t%d\tindex=%d keys_before=0 keys_after=0 keys_h_before=a8c7f832281a39c5 keys_h_after=a8c7f832281a39c5 "
                 "folder_before=none folder_after=none folder_h_before=- folder_h_after=-" % (now, index))
    written = "writes=1 keys=group_presets" if mode == "prefs_bad" else "writes=0 keys=-"
    lines.append("# prefs_open\t%d\tindex=%d %s field=1 editor=1 ended=1 behavior=1 sort_ended=1 columns=1 columns_page=1" % (now, index, written))
    if drive:
        for key, kind in PREFS_ROWS:
            now += 50000000
            if key == "sort_library_selection":
                lines.append("# prefs_control\t%d\tindex=%d id=%s kind=%s skipped=acts_beyond_config" % (now, index, key, kind))
                continue
            keys = "album_art_size,group_column_width" if key == "album_art_size" else key
            lines.append("# prefs_control\t%d\tindex=%d id=%s kind=%s found=1 keys=%s expect=%s ok=1 back=%s"
                         % (now, index, key, kind, keys, keys, key))
        for on, field_enabled, flag, kept, prefilled in ((1, 1, 1, 0, 1), (0, 0, 0, 1, 0)):
            now += 100000000
            lines.append("# prefs_click\t%d\tindex=%d control=group_pattern found=1 enabled=1 on=%d field_enabled=%d "
                         "keys=group_presets in_overlay=1 flag=%d pattern_set=1 field_same=1 kept=%d prefilled=%d "
                         "completions=1 settle=ok" % (now, index, on, field_enabled, flag, kept, prefilled))
        lines.append("# prefs_search_rows\t%d\tindex=%d found=1 order=1 shown=1 follows=1 back=1" % (now, index))
        lines.append("# prefs_rule\t%d\tindex=%d header_display=2 spacing=album" % (now, index))
        lines.append("# prefs_rule\t%d\tindex=%d header_display=0 spacing=both" % (now, index))
        lines.append("# prefs_drive\t%d\tindex=%d rows=%d driven=%d skipped=1 ok=%d"
                     % (now, index, len(PREFS_ROWS), len(PREFS_ROWS) - 1, len(PREFS_ROWS) - 1))
    lines.append("# trial_end\t%d\tindex=%d kind=prefs status=ok elapsed_ms=3000 guard_stops=0" % (now, index))

# P9-9: the shell_trial trial, as the probe runs it through ShellTrialFiles on the run copy's files: the panels census (a
# panel in the shell when the layout the process started with names jl_shell), the action, the line. A step fault notes
# # fault_exit and the plan ends there, with no plan end and nothing the host writes at quit, as the probe's _exit(70).
# shell_rewrite (app_mode): the host writes the saved layout back over the switch's line at quit (R2 not holding).
# shell_switch_fails (app_mode): the switch writes nothing and says failed, so R2 is never measured.
shell_plan = any(t.get("kind") == "shell_trial" for t in plan["trials"])
fault_exited = False
ST_PROFILE = os.path.join(home, "Library/foobar2000-v2")
ST_FOLDER = os.path.join(ST_PROFILE, "simplaylist_shell")
ST_LAYOUT = os.path.join(ST_PROFILE, "UI-Layout.txt")
ST_LINE = b"jl_shell"  # the line a switch writes (D347)

def st_read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None

def st_sha(data):
    return "none" if data is None else hashlib.sha256(data).hexdigest()

def st_write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)

def st_record():
    data = st_read(os.path.join(ST_FOLDER, "state.txt"))
    if data is None:
        return None
    return dict(line.split("=", 1) for line in data.decode().splitlines() if "=" in line)

def st_mode():
    layout, record = st_read(ST_LAYOUT), st_record()
    if record is None:
        return "already_shell" if layout is not None and layout.lstrip().startswith(b"jl_shell") else "ready"
    if st_sha(st_read(os.path.join(ST_FOLDER, "UI-Layout.saved.txt"))) != record.get("saved_sha256"):
        return "backup_damaged"
    if layout is not None and st_sha(layout) == record.get("written_sha256"):
        return "in_shell"
    saved_now = (layout is not None and st_sha(layout) == record.get("saved_sha256")) if record.get("existed") == "1" else layout is None
    if saved_now:
        return "own_layout"
    # N17: a classic layout that is neither is the user's change after a record was left behind.
    return "layout_changed" if layout is not None and not layout.lstrip().startswith(b"jl_shell") else "in_shell_edited"

ST_STARTED_IN_SHELL = (st_read(ST_LAYOUT) or b"").lstrip().startswith(b"jl_shell")

def shell_trial(index, trial):
    global now, fault_exited
    action, fault = trial.get("action"), trial.get("fault", "")

    def panels(when):
        global now
        now += 1000000
        params = "host=1 slot=page chrome=full bind=active" if ST_STARTED_IN_SHELL else "host=0 slot=- chrome=full bind=active"
        lines.append("# shell_trial_panel\t%d\tindex=%d when=%s i=0 %s hidden=0" % (now, index, when, params))
        lines.append("# shell_trial_panels\t%d\tindex=%d when=%s settle=ok waited_ms=100 panels=1 visible=1 hosted=%d"
                     % (now, index, when, 1 if ST_STARTED_IN_SHELL else 0))

    def line(step, result, mode_before, record, restart, kept=0, changed=0):
        global now
        now += 1000000
        record = record or {}
        lines.append("# shell_trial\t%d\tindex=%d action=%s fault=%s step=%s result=%s mode_before=%s mode=%s layout_sha=%s "
                     "saved_sha=%s saved_bytes=%s written_sha=%s line_hash=%s layout_changed=%d kept_edited=%d restart=%s "
                     "restarts=%d layout_id_h=%s reason=-"
                     % (now, index, action, fault or "-", step, result, mode_before, st_mode(), st_sha(st_read(ST_LAYOUT)),
                        record.get("saved_sha256", "-"), record.get("saved_bytes", "-"), record.get("written_sha256", "-"),
                        st_sha(ST_LINE), changed, kept, restart, 1 if restart == "recorded" else 0, "ab" * 32))

    def stop(point, mode_before, changed=0, kept=0):
        global fault_exited
        line(point, "stopped", mode_before, st_record(), "none", kept, changed)
        lines.append("# fault_exit\t%d\tindex=%d point=%s code=70" % (now, index, point))
        fault_exited = True

    mode_before = st_mode()
    now += 1000000
    lines.append("# trial_begin\t%d\tindex=%d kind=shell_trial run=%s action=%s fault=%s mode=%s layout_sha=%s shell=1 "
                 "shell_version=0.1.3 elements=albumart_ext" % (now, index, trial.get("run", "-"), action, fault or "-",
                                                               mode_before, st_sha(st_read(ST_LAYOUT))))
    panels("start")
    result, restart, kept, changed, record = "read", "none", 0, 0, None
    if action == "switch":
        if mode_before not in ("ready", "own_layout", "layout_changed"):
            result = "refused"
        elif mode == "shell_switch_fails":
            result = "failed"
        else:
            if mode_before == "layout_changed":
                # N17: the older saved copy kept, then the record left behind removed, before the normal switch.
                st_write(os.path.join(ST_FOLDER, "UI-Layout.saved.previous.txt"),
                         st_read(os.path.join(ST_FOLDER, "UI-Layout.saved.txt")))
                os.remove(os.path.join(ST_FOLDER, "state.txt"))
            original = st_read(ST_LAYOUT)
            st_write(os.path.join(ST_FOLDER, "UI-Layout.saved.txt"), original or b"")
            if fault == "after_saved":
                return stop(fault, mode_before)
            st_write(os.path.join(ST_FOLDER, "state.txt"), (
                "version=1\nsaved_sha256=%s\nsaved_bytes=%d\nexisted=%d\nwritten_sha256=%s\nswitched_at=1\n"
                % (st_sha(original or b""), len(original or b""), 0 if original is None else 1, st_sha(ST_LINE))).encode())
            if fault == "after_state":
                return stop(fault, mode_before)
            st_write(ST_LAYOUT, ST_LINE)
            if fault == "after_layout":
                return stop(fault, mode_before, 1)
            panels("after_write")
            result, restart, changed = "done", "recorded", 1
    elif action == "back":
        if fault == "corrupt_saved":
            saved = bytearray(st_read(os.path.join(ST_FOLDER, "UI-Layout.saved.txt")) or b"x")
            saved[0] ^= 1
            st_write(os.path.join(ST_FOLDER, "UI-Layout.saved.txt"), bytes(saved))
        if fault == "skip_restore":
            result, restart = "done", "recorded"
        else:
            now_mode = st_mode()
            if now_mode == "backup_damaged":
                result = "backup_damaged"
            elif now_mode not in ("in_shell", "in_shell_edited", "layout_changed"):
                result = "refused"
            else:
                record, layout = st_record(), st_read(ST_LAYOUT)
                if now_mode in ("in_shell_edited", "layout_changed") and layout is not None:
                    st_write(os.path.join(ST_FOLDER, "UI-Layout.shell-edited.txt"), layout)
                    kept = 1
                if fault == "back_after_edited_copy":
                    return stop(fault, mode_before, kept=kept)
                if record.get("existed") == "1":
                    st_write(ST_LAYOUT, st_read(os.path.join(ST_FOLDER, "UI-Layout.saved.txt")))
                elif os.path.exists(ST_LAYOUT):
                    os.remove(ST_LAYOUT)
                if fault == "back_after_restore":
                    return stop(fault, mode_before, 1)
                os.remove(os.path.join(ST_FOLDER, "state.txt"))
                result, restart, changed = "done", "recorded", 1
    line("end", result, mode_before, record or st_record(), restart, kept, changed)
    lines.append("# trial_end\t%d\tindex=%d kind=shell_trial status=ok elapsed_ms=1500 guard_stops=0" % (now, index))

for index, trial in enumerate(plan["trials"]):
    kind = trial["kind"]
    if kind == "quiet":
        continue
    if kind == "shell_trial":
        shell_trial(index, trial)
        if fault_exited:
            break
        continue
    if kind == "browsing_hidden":
        browsing_hidden_trial(index, trial)
        continue
    if kind == "prefs":
        prefs_trial(index, trial)
        continue
    if kind == "status":
        status_trial(index, trial)
        continue
    if kind == "decorated":
        decorated_trial(index, trial)
        continue
    if kind == "fields":
        fields_trial(index, trial)
        continue
    if kind == "tag_edit":
        tag_edit_trial(index, trial)
        continue
    if kind == "tag_links":
        tag_links_trial(index, trial)
        continue
    if kind == "notes":
        notes_trial(index, trial)
        continue
    if kind == "search":
        search_trial(index, trial)
        continue
    if kind == "search_offmain":
        search_offmain_trial(index, trial)
        continue
    if kind == "search_host":
        search_host_trial(index, trial)
        continue
    if kind == "search_flow":
        search_flow_trial(index, trial)
        continue
    if kind == "sort":
        sort_trial(index, trial)
        continue
    if kind == "smoke" and any(t.get("kind") == "sort" for t in plan["trials"]):
        # The sort quit_check launch's smoke (P9-7): what the report reads of it.
        for field in ("playlists=4", "is_playing=0", "guard_stops=0", "draw_fired=1"):
            lines.append("# smoke\t%d\t%s" % (now, field))
        continue
    if kind == "smoke" and (welcome_plan or shell_plan):
        # What the smoke trial writes that smoke-check reads, as the bash fake's smoke launch does, with the run copy's own
        # playlist count, and a new file the launch makes in the copy's profile, which smoke-check sees by its folder's time.
        count = len([l for l in open(os.path.join(lists, "index.txt"), "rb").read().splitlines() if l])
        for field in ("profile=%s" % os.path.join(home, "Library/foobar2000-v2"), "home=%s" % home, "playlists=%d" % count,
                      "is_playing=0", "guard_stops=0", "draw_fired=1", "ordered_front=0", "occlusion_state=8194", "modal=0"):
            lines.append("# smoke\t%d\t%s" % (now, field))
        open(os.path.join(home, "Library/foobar2000-v2", "new-file-" + os.path.basename(events_path)), "w").close()
        continue
    if kind == "welcome":
        welcome_trial(index, trial)
        continue
    if kind == "builder":
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=builder label=%s anchor=%s visit=%s expect=%s\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        ev("load_view_b")
        ev("bld_pass", 3, 12000)
        ev("bld_skip", 0, 2, 300)
        ev("bld_handles_b")
        ev("bld_handles_e", 1, 10000)
        ev("bld_read_b")
        ev("query_called", 1000, 2, 64)
        ev("query_returned", 1000, 2, 64)
        ev("bld_read_e", 10000, 0, 400000)
        ev("bld_hop_b")
        ev("bld_hop_e", 1)
        ev("bld_write", 120000, 1)
        timeout = mode == "builder_timeout"
        if not timeout:
            ev("bld_done", 1, 1, 1)
        lines.append("# trial_end\t%d\tindex=%d kind=builder status=%s elapsed_ms=1 built=1 skipped=1" % (now, index, "timeout" if timeout else "done"))
        continue
    if kind == "inflight" and trial.get("reads") == "builder":
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=inflight label=%s anchor=%s visit=%s expect=%s target=-1 items=-1 resolved_by=none\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        ev("query_called", 5, 2, 64)
        ev("query_entered", 5, 2, 64)
        no_overlap = mode == "builder_no_overlap"
        if no_overlap:
            ev("query_returned", 5, 2, 64)
        ev("quit_requested", 5, 2)
        lines.append("# trial_end\t%d\tindex=%d kind=inflight status=quit_requested elapsed_ms=1 query=5" % (now, index))
        inflight_quit = True
        ev("gate_closed")
        if not no_overlap:
            ev("query_returned", 5, 2, 64)
        ev("quit_wait_b")
        lines.append("# trial\tquit\tloadavg=0 0 0")
        ev("quit_wait_e", 0)
        continue
    # A switch during a build, in the probe's order since FX4: trial_begin before the wait, then the builder's state at the
    # switch, noted again for each try whose chunk ended before switch_req.
    at_switch = []
    if kind == "switch" and trial.get("during_build"):
        if mode == "builder_never":
            now += 1000000
            lines.append("# trial_begin\t%d\tindex=%d kind=switch label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                         % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
            lines.append("# trial_error\t%d\tindex=%d reason=no_build_in_flight tries=20" % (now, index))
            continue
        tries = 2 if mode == "builder_retry" else 1
        at_switch = ["# builder_at_switch\t%d\tindex=%d reading=1 chunks=%d chunk_out=1 tries=%d" % (now, index, 1 + t, t)
                     for t in range(1, tries + 1)]
    if kind == "shots":
        if mode == "shots_old":
            lines.append("# trial_error\t1\tindex=%d unknown_kind=shots" % index)
        else:
            run_shots(index, trial)
        continue
    if kind == "fixtures":
        for number, fixture in enumerate(trial["fixtures"]):
            guid = "AAAAAAAA-0000-0000-0000-%012d" % number
            with open(os.path.join(lists, "index.txt"), "ab") as f:
                f.write(("%s:%s\r\n" % (guid, fixture["name"])).encode())
            with open(os.path.join(lists, "playlist-%s.fplite" % guid), "w") as f:
                f.write("fplite")
            db = sqlite3.connect(os.path.join(lists, "playlist-%s-props.sqlite" % guid))
            db.execute("CREATE TABLE t(a)")
            db.commit()
            db.close()
            lines.append("# fixture\t1\tlabel=%s status=created items=%d" % (fixture["label"], fixture["items"]))
        lines.append("# trial_end\t1\tindex=%d status=ok" % index)
        continue
    if kind == "shadow":
        for patterns in ("panel", "wide"):
            lines.append("# shadow\t1\tindex=%d label=%s patterns=%s compared=116 no_info=16 added_no_info=16 mismatches=0 header=0 subgroup=0 length=0 batch=0 unanswered=0 first=none"
                         % (index, trial["label"], patterns))
        continue
    if kind == "inflight":
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=inflight label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        ev("switch_req")
        if mode == "inflight_no_query":
            # No query has sent a hop by the trial's timeout, and the plan ends as any does.
            lines.append("# trial_error\t%d\tindex=%d reason=no_query_in_flight" % (now, index))
            ev("gate_closed")
            ev("quit_wait_b")
            lines.append("# trial\tquit\tloadavg=0 0 0")
            ev("quit_wait_e", 0)
            continue
        ev("query_called", 1, 1, 2048)
        ev("query_entered", 1, 1, 2048)
        no_overlap = mode == "inflight_no_overlap" or (mode == "inflight_no_overlap_once" and not os.path.exists(os.path.join(fake, "inflight_seen")))
        open(os.path.join(fake, "inflight_seen"), "w").close()
        if no_overlap:
            ev("query_returned", 1, 1, 2048)
        if mode != "inflight_no_quit":
            ev("quit_requested", 1)
            lines.append("# trial_end\t%d\tindex=%d kind=inflight status=quit_requested elapsed_ms=1 query=1" % (now, index))
            inflight_quit = True
        if mode != "inflight_no_on_quit":
            ev("gate_closed")
            if not no_overlap:
                ev("query_returned", 1, 1, 2048)
            ev("quit_wait_b")
            lines.append("# trial\tquit\tloadavg=0 0 0")
            ev("quit_wait_e", 0)
        continue
    if kind == "router":
        # W12's router trial, as the probe writes it: each step's record, a recorder's line for each Play, a fork span; from
        # W13 the Finder step passing with a role skip in each of its 4 parts. router_bad: the first fork fails;
        # router_finder: W12's Finder step, the policy acting in each part and nothing skipped. From W15 the second launch
        # (the plan's "panels": 1, role-trio.txt) has its own steps, each key's Play recorded and the Q step's queue_map
        # mark; router_panels_bad: Return in the Browser panel reaches the default action instead (a recorded
        # default_action), with its record still saying ok. From W16 the first launch's key_show step, after its
        # "# menu_keys" line; router_menu_keys: a main-menu item bound to Option+Return, which fails the step. Since S21
        # (U2-2) key_show runs in both launches, browser_panel=0 in the first and 1 in the second, before its cleanup. From
        # S43's K1 key_delete follows it in both and browser_drop in the second, from its K6 no_links after that. Since W18b
        # browser_undo says whether the panel's band showed each list after its flush, "-" in the first launch, whose panel
        # has no band.
        now += 1000000
        panels = trial.get("panels") == 1
        lines.append("# trial_begin\t%d\tindex=%d kind=router f10k=1 f50k=1 playlists=6 mode=%d panels=%d"
                     % (now, index, pinned["jl.browsing.enabled"], 1 if panels else 0))
        passed = 0
        router_steps = (("start", "panels", "show1", "key_return", "key_space", "key_return2", "np_undo", "browser_undo",
                         "key_queue", "key_show", "key_delete", "browser_drop", "no_links", "cleanup") if panels else
                        ("start", "census", "ensure", "show1", "fork1", "start_only", "fork2", "browser_undo", "key_show",
                         "key_delete", "finder", "queue", "mode_off", "cleanup"))
        for step in router_steps:
            if step in ("fork1", "start_only", "fork2", "key_return", "key_space", "key_return2"):
                item = {"fork2": 7, "key_return2": 7, "key_return": 3, "key_space": 3}.get(step, 37)
                ev("router_fork_b")
                if mode == "router_panels_bad" and step == "key_return":
                    lines.append("# default_action\t%d\tplaylist=browser item=%d" % (now, item))
                else:
                    lines.append("# router_start\t%d\tplaylist=nowplaying item=%d" % (now, item))
                ev("router_fork_e", 0, item)
            if step == "key_queue":
                ev("queue_map", 5, 5, 6)
            # K11's marks where the router writes (BC-F): the role tags, then the lock on the Browser.
            if step in ("ensure", "panels") and mode != "router_no_marks":
                ev("router_prop", 0, 6)
                ev("router_prop", 0, 7)
                ev("router_lock", 1, 1, 6)
            finder_acts = step == "finder" and mode == "router_finder"
            if step == "finder":
                for part in range(4):
                    if finder_acts:
                        ev("finder_exit", 1, 1 + part // 2)
                    else:
                        ev("finder_role_skip", 2 - part % 2, 7 - part % 2)
            if step == "key_show":
                lines.append("# menu_keys\t%d\topt_return=%d titles=%s delete_keys=- edit_enabled=Remove:1 ctx_items=-"
                             % (now, 1 if mode == "router_menu_keys" else 0, "Fake_item" if mode == "router_menu_keys" else "-"))
            menu_bound = step == "key_show" and mode == "router_menu_keys"
            ok = 0 if finder_acts or menu_bound or (mode == "router_bad" and step == "fork1") else 1
            passed += ok
            lines.append("# router_step\t%d\tindex=%d step=%s ok=%d why=%s playing=0 guard_stops=0%s"
                         % (now, index, step, ok, "policy_acted" if finder_acts else "menu_keys" if menu_bound else "-",
                            (" browser_panel=%d menu_keys=%d" % (1 if panels else 0, 1 if menu_bound else 0))
                            if step == "key_show" else
                            " panels=1 echoes=0" if step == "mode_off" else
                            (" panel=1 key_undo=1 undo_first=1 label_second=1 holds_after_undo=0 band=plain key_redo=1 redo_second=1 "
                             "holds_after_redo=1 band_undo_ok=%s band_redo_ok=%s" % (("1", "1") if panels else ("-", "-")))
                            if step == "browser_undo" else ""))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=router status=done elapsed_ms=1 steps=%d passed=%d guard_stops=0"
                     % (now, index, len(router_steps), passed))
        continue
    if kind == "roles":
        # W13's roles trial, as the probe writes it, and what the host writes that the census between its launches sees:
        # part 1 adds three playlists (Now Playing, a copy, the restored Browser) to index.txt with their props files,
        # part 2 finds them and its cleanup takes them out. roles_bad: part 2's K3 re-links.
        part = trial["part"]
        roles_guids = ["EEEEEEEE-0000-0000-0000-00000000000%d" % n for n in (1, 2, 3)]
        index_path = os.path.join(lists, "index.txt")

        def roles_index():
            with open(index_path, encoding="utf-8-sig") as f:
                return [line for line in f.read().splitlines() if line]

        def roles_hash(guid):
            value = 0xcbf29ce484222325
            for byte in guid.encode("ascii"):
                value = ((value ^ byte) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
            return "%016x" % value

        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=roles part=%d f10k=1 f50k=1 playlists=%d mode=%d lock_installs=%d"
                     % (now, index, part, len(roles_index()), pinned["jl.browsing.enabled"], part - 1))
        steps = (("start", "census", "ensure", "show1", "duplicate", "show2", "remove", "restore", "roles") if part == 1 else
                 ("start", "scan", "k3_off", "k3_on", "k3_show", "copy_finder", "cleanup"))
        roles_line = ("browser=%s nowplaying=%s copy=%s copies=1 playlists=%%d browser_count=50000 copy_props=0123456789abcdef"
                      % (roles_hash(roles_guids[2]), roles_hash(roles_guids[0]), roles_hash(roles_guids[1])))
        passed = 0
        for step in steps:
            fields = ""
            if step == "scan":
                # W14: part 2 runs with role-pair.txt, whose panels show what the scan found.
                fields = ("browser=%s nowplaying=%s role_panels=2 panel_browser=%s panel_nowplaying=%s"
                          % (roles_hash(roles_guids[2]), roles_hash(roles_guids[0]), roles_hash(roles_guids[2]),
                             roles_hash(roles_guids[0])))
            if step == "restore":
                for number, guid in enumerate(roles_guids):
                    with open(index_path, "ab") as f:
                        f.write(("%s:spl roles %d\r\n" % (guid, number)).encode())
                    db = sqlite3.connect(os.path.join(lists, "playlist-%s-props.sqlite" % guid))
                    db.execute("CREATE TABLE props (key TEXT UNIQUE PRIMARY KEY NOT NULL, data BLOB)")
                    db.execute("INSERT INTO props VALUES ('{EEEEEEEE-0000-0000-0000-0000000000AA}', x'01')")
                    db.commit()
                    db.close()
                fields = "restored=1 restored_tag=1"
            if step in ("roles", "scan"):
                lines.append("# roles\t%d\tindex=%d part=%d %s" % (now, index, part, roles_line % len(roles_index())))
            if step == "copy_finder":
                ev("finder_detect", 1, 0, 100)
                ev("finder_role_skip", 1, 7)
            if step == "cleanup":
                kept = [line for line in roles_index() if line.split(":")[0].upper() not in roles_guids]
                with open(index_path, "w", encoding="utf-8-sig", newline="") as f:
                    f.write("".join(line + "\r\n" for line in kept))
                for guid in roles_guids:
                    os.remove(os.path.join(lists, "playlist-%s-props.sqlite" % guid))
                fields = "removed=4 count=%d" % len(kept)
            ok = 0 if mode == "roles_bad" and step == "k3_on" else 1
            passed += ok
            lines.append("# roles_step\t%d\tindex=%d part=%d step=%s ok=%d why=%s playing=0 guard_stops=0 %s"
                         % (now, index, part, step, ok, "relinked" if not ok else "-", fields))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=roles part=%d status=done elapsed_ms=1 steps=%d passed=%d guard_stops=0"
                     % (now, index, part, len(steps), passed))
        continue
    if kind == "edits" and trial.get("browser") == 1:
        # W18's browser variant: five Shows into the Browser, which roles-browser.txt's role:browser panel shows, each a
        # flush on the bound callback (b_edits) that opens the list again: a window then the whole list, or with the count
        # kept the old layout up and validated. The fixtures have 100 and 200 tracks, so the scratch Browser has 800, each
        # track four times. browser_bad: the 10k Show's first grouped draw comes 60 ms late, over X1's 50. Since W18b each
        # Show's band is read with no hash of the list, and the same-count Show's undo and redo have their own record.
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=edits label=%s anchor=%s visit=%s expect=%s expect_art=any target=8 items=0 resolved_by=role\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        record = ("# browser_show\t%d\tindex=%d step=%s result=%s show_us=%s count=%d expected=%s same=%s holds=%s undo=%s "
                  "panel_ref=browser panel_count=%d panel_opens=1 active=f10k active_same=1 browser_active=0 distinct=%s repeats=%s "
                  "band_ok=%s hash_us=%s")
        lines.append(record % (now, index, "0", "-", "-", 0, "-", "-", "-", "-", 0, "-", "-", "-", "-"))
        for step, before, after, distinct in ((10, 0, 200, 200), (11, 200, 100, 100), (12, 100, 100, 100), (13, 100, 200, 200),
                                              (14, 200, 800, 200)):
            kept = step == 12
            ev("edit_b", step, after, before)
            ev("b_edits", 2)
            ev("delta_b")
            ev("delta_plan_b")
            ev("delta_plan_e", 0)
            ev("rebuild_b")
            ev("val_handles_b" if kept else "sync_b")
            if kept:
                ev("val_handles_e")
            else:
                ev("sync_e", 40, 4, after)
            ev("rebuild_e")
            ev("band_b")
            ev("band_e", 0, 1, after)
            ev("delta_e", 1, 0, after)
            if mode == "browser_bad" and step == 11:
                now += 60000000
            ev("draw_b")
            ev("draw_e")
            ev("draw_r1", 0, 30, 4)
            ev("draw_r2", 0, 0, 40)
            ev("draw_r3", 0, 3, 8192)
            ev("val_main_b" if kept else "cont_hop_b")
            ev("val_main_e" if kept else "cont_hop_e", 1 if kept else 0)
            ev("groups_complete", 3 if kept else 1)
            ev("edit_e", step, 1, after)
            lines.append(record % (now, index, step, "0", "1000", after, after, "1", "1", "1", after, distinct, 4 if step == 14 else 1,
                                   "1", "500"))
            if kept:
                lines.append("# browser_band\t%d\tindex=%d step=12 undo=1 undo_settled=1 undo_changed=1 undo_count_kept=1 undo_holds=0 "
                             "undo_band_ok=1 undo_hashes=2 redo=1 redo_settled=1 redo_same=1 redo_holds=1 redo_band_ok=1 redo_hashes=1"
                             % (now, index))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=edits status=settled elapsed_ms=1 steps=5 timeouts=0 skipped=0 active_ok=1" % (now, index))
        continue
    if kind == "flick" and (trial.get("browser") == 1 or "rows_columns" in plan):
        # W18's flick on the 200k Browser the Shows left, the panel's playlist: three strips and the final screen. The same
        # for the matrix's flick in Rows with columns of its own (K3), all of them drawn.
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=flick label=%s anchor=%s visit=%s expect=%s expect_art=any %s\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"],
                        "target=8 items=800 resolved_by=panel" if trial.get("browser") == 1 else "target=1 items=100 resolved_by=name"))
        ev("flick_b", trial.get("steps", 40), trial.get("step_ms", 16), trial.get("step_points", 400))
        for strip in range(4):
            if strip == 3:
                ev("flick_e")
            ev("draw_b")
            ev("draw_e")
            ev("draw_r1", 20 * strip, 20 * strip + 30, 3)
            ev("draw_r2", 20 * strip, 0, 800)
            ev("draw_r3", 0, 2 if strip < 3 else 3, 8194)
            ev("draw_r4", 4, 4, 4)
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=flick status=settled elapsed_ms=1 draws=4 art_pending=0 active_ok=1 rows_columns=%d"
                     % (now, index, len(json.loads(plan["rows_columns"])["columns"]) if "rows_columns" in plan else -1))
        continue
    if kind == "browser":
        # W18's browser trial: the fork at 200k through the router's lock, the start recorded at Now Playing, then the
        # cleanup.
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=browser playlists=8 mode=%d browser=1" % (now, index, pinned["jl.browsing.enabled"]))
        ev("router_fork_b")
        lines.append("# router_start\t%d\tplaylist=nowplaying item=37" % now)
        ev("router_fork_e", 0, 37)
        lines.append("# browser_fork\t%d\tindex=%d ok=1 why=- took=1 came=1 lock_reached=1 result=0 start=nowplaying:37 browser_count=800 np_count=800 np_same=1 browser_same=1 fork_us=2000 playing=0 guard_stops=0" % (now, index))
        lines.append("# browser_cleanup\t%d\tindex=%d ok=1 why=- removed=2 browser_gone=1 np_gone=1 active_back=1 playlists=6 queue=0" % (now, index))
        lines.append("# trial_end\t%d\tindex=%d kind=browser status=done elapsed_ms=1 steps=2 passed=2 guard_stops=0" % (now, index))
        continue
    if kind == "edits" and trial.get("bound") == 1:
        # W2's bound edits: the full replace, through playlist_update_content and with as many tracks, each put back, on
        # the 10k fixture with the 50k fixture active. bound_follow: the panel shows the 50k fixture, and no flush comes.
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=edits label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        follow = mode == "bound_follow"
        panel = ("f50k", 200) if follow else ("f10k", 100)
        lines.append("# edits_bound\t%d\tindex=%d step=0 panel_ref=%s panel_count=%d panel_opens=1 active=f50k target_count=100" % (now, index, panel[0], panel[1]))
        for step, before, after in ((6, 100, 200), (7, 200, 100), (8, 100, 200), (7, 200, 100), (9, 100, 100), (7, 100, 100)):
            ev("edit_b", step, after, before)
            if not follow:
                ev("h_removed", 1, 1)
                ev("h_added", 1, 1)
                ev("delta_b")
                ev("rebuild_b")
                ev("sync_b")
                ev("sync_e", 40, 4, after)
                ev("rebuild_e")
                ev("delta_e", 1, 0, after)
                ev("draw_b")
                ev("draw_e")
                ev("draw_r1", 0, 30, 4)
                ev("draw_r2", 0, 0, 40)
                ev("draw_r3", 0, 3, 8192)
                ev("groups_complete", 1)
            ev("edit_e", step, 0 if follow else 1, after)
            lines.append("# edits_bound\t%d\tindex=%d step=%d panel_ref=%s panel_count=%d panel_opens=1 active=f50k target_count=%d"
                         % (now, index, step, panel[0], 200 if follow else after, after))
            if step == 7:
                lines.append("# edits_put_back\t%d\tindex=%d same=1 count=100 focus_same=1 top=50 offset=0.00 top_before=50 offset_before=0.00 at_start=1 timed=1" % (now, index))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=edits status=%s elapsed_ms=1 steps=6 timeouts=%d skipped=0 active_ok=1"
                     % (now, index, "timeout" if follow else "settled", 6 if follow else 0))
        continue
    if kind == "edits":
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=edits label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        for step, flush in ((1, "h_added"), (2, "h_removed"), (3, "h_added"), (4, "h_removed"), (5, "h_metadb")):
            ev("edit_b", step, 50, 100)
            ev(flush, 1, 1)
            ev("delta_b")
            ev("query_called", 1, 0, 12)
            ev("delta_e", 4, 12, 100)
            ev("draw_b")
            ev("draw_e")
            ev("draw_r1", 0, 30, 10)
            ev("draw_r2", 50, 0, 100)
            ev("draw_r3", 0, 3, 8192)
            ev("edit_e", step, 1, 100)
        # From X1: the whole list for the other fixture's 200 tracks, then back, each a window at the top and then the whole
        # list. A probe from before X1 (mode edits_old) has neither, and ends at 5 steps.
        steps = 5
        if trial.get("replace_with") and mode != "edits_old":
            steps = 7
            for step, before, after in ((6, 100, 200), (7, 200, 100)):
                ev("edit_b", step, after, before)
                ev("h_removed", 1, 1)
                ev("h_added", 1, 1)
                ev("delta_b")
                ev("delta_plan_b")
                ev("delta_plan_e", 0)
                ev("rebuild_b")
                ev("sync_b")
                ev("query_called", 2, 0, 40)
                ev("sync_e", 40, 4, after)
                ev("rebuild_e")
                ev("delta_e", 1, 0, after)
                ev("draw_b")
                ev("draw_e")
                ev("draw_r1", 0, 30, 4)
                ev("draw_r2", 0, 0, 40)
                ev("draw_r3", 0, 3, 8192)
                ev("query_called", 3, 1, after)
                ev("groups_complete", 1)
                ev("anchor_drift", 0, 1, 0)
                ev("edit_e", step, 1, after)
            now += 1000000
            lines.append("# edits_put_back\t%d\tindex=%d same=%d count=100 focus_same=1 top=50 offset=0.00 top_before=50 offset_before=0.00 at_start=1 timed=1"
                         % (now, index, 0 if mode == "putback_bad" else 1))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=edits status=settled elapsed_ms=1 steps=%d timeouts=0 skipped=0 active_ok=1" % (now, index, steps))
        continue
    if kind == "listops":
        # BT3: each step's state, with no time in it, so two labels of these compare the same. listops_error: a step that
        # never settles, which the probe ends as a trial error. From BT3f C is filled from A at tabs_same, and the three
        # cross-playlist Moves each read their insert back.
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=listops label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        copied = "[SimPlaylist] source changed during the drag; tracks copied, not moved"
        steps = [("setup", 40, 20, 40, "A", None, ""), ("click", 40, 20, 40, "A", None, ""), ("cmd_click", 40, 20, 40, "A", None, ""),
                 ("shift_click", 40, 20, 40, "A", None, ""), ("queue", 40, 20, 40, "A", None, ""), ("delete", 36, 20, 40, "A", None, ""),
                 ("undo", 40, 20, 40, "A", None, ""), ("redo", 36, 20, 40, "A", None, ""), ("undo_again", 40, 20, 40, "A", None, ""),
                 ("build_select", 40, 20, 40, "A", None, ""), ("drag_build", 40, 20, 40, "A", 4, ""), ("move", 40, 20, 40, "A", 4, ""),
                 ("copy_select", 40, 20, 40, "A", None, ""), ("option_copy", 43, 20, 40, "A", 3, ""), ("edited_select", 43, 20, 40, "A", None, ""),
                 ("edited_capture", 44, 20, 40, "A", 3, ""), ("edited_move", 47, 20, 40, "A", None, copied),
                 ("cross_select", 47, 20, 40, "A", None, ""), ("cross_capture", 47, 20, 40, "B", 3, ""), ("cross_move", 44, 23, 40, "B", None, ""),
                 ("cross_undo_dest", 44, 20, 40, "B", None, ""), ("cross_back", 44, 20, 40, "A", None, ""),
                 ("cross_undo_source", 47, 20, 40, "A", None, ""), ("tabs_same", 47, 20, 47, "A", None, ""),
                 ("tabs_select", 47, 20, 47, "A", None, ""), ("tabs_capture", 47, 20, 47, "B", 3, ""), ("tabs_move", 44, 23, 47, "B", None, ""),
                 ("removed_open", 44, 23, 47, "C", None, ""), ("removed_select", 44, 23, 47, "C", None, ""), ("removed_capture", 44, 23, None, "B", 4, ""),
                 ("removed_move", 44, 27, None, "B", None, copied), ("locations", 44, 30, None, "B", None, "[SimPlaylist] fb2k locations drop: 3 tracks"),
                 ("cleanup", None, None, None, "start", None, "")]
        for number, (name, a, b, c, active, drag, said) in enumerate(steps):
            now += 1000000
            if mode == "listops_error" and name == "delete":
                lines.append("# trial_error\t%d\tindex=%d reason=not_settled step=%d name=%s" % (now, index, number, name))
                break
            if drag is not None:
                lines.append("# listops_drag\t%d\tindex=%d step=%d name=%s tracks=%d writers=%d urls=0 promises=%d other=0 promised=1 first=item_promise internal=indices:array<number>,sourcePlaylist:number internal_same=1 snapshot=1 source_same=1 indices_same=1 paths=%d"
                             % (now, index, number, name, drag, drag, drag, drag))
                # The drag's entity list read back, on its own line (W10).
                lines.append("# drag_entities\t%d\tindex=%d step=%d name=%s n=%d tracks=%d captured=%d same=%d local=1 first=item_promise"
                             % (now, index, number, name, drag, drag, drag, drag))
            parts = []
            for prefix, count in (("a", a), ("b", b), ("c", c)):
                parts.append("%s_count=gone" % prefix if count is None else
                             "%s_count=%d %s_order=%016x %s_sel=cbf29ce484222325 %s_focus=-1 %s_undo=0 %s_redo=0" % (prefix, count, prefix, count, prefix, prefix, prefix, prefix))
            readback = 1 if name in ("cross_move", "tabs_move", "removed_move") else 0
            lines.append("# listops_step\t%d\tindex=%d step=%d name=%s driven=1 why=- op=- readback_found=%d readback_missing=0 active=%s %s queue=0 view_count=0 view_sel=cbf29ce484222325 view_focus=-1 console=%d"
                         % (now, index, number, name, readback, active, " ".join(parts), 1 if said else 0))
            if said:
                lines.append("# listops_console\t%d\tindex=%d step=%d line=0 text=%s" % (now, index, number, said))
        now += 1000000
        error = mode == "listops_error"
        lines.append("# trial_end\t%d\tindex=%d kind=listops status=%s elapsed_ms=1 steps=%d driven=%d not_driven=0 left=0 active_ok=1"
                     % (now, index, "error" if error else "ok", 5 if error else 33, 5 if error else 33))
        continue
    if kind == "panels":
        # Two panels, a classic one and one the shell's parameters reached, through the four steps. panels_timeout: the
        # header step runs out of time. A role layout's plan (W14, role_panels): role:browser beside role:nowplaying, both
        # "Browsing is off" over an empty list; role_band_bad: the second one's band waits instead. A pinned style plan
        # (W8, global_rows): jl_style=grid beside a plain panel through a fifth step, global_rows; pinned_ignored: as a
        # build that ignores jl_style, both plain, List then Rows.
        now += 1000000
        pinned_layout = trial.get("global_rows") == 1
        lines.append("# trial_begin\t%d\tindex=%d kind=panels label=- hold_s=%d panels=2%s"
                     % (now, index, trial["hold_s"], " global_rows=1" if pinned_layout else ""))
        timeout = mode == "panels_timeout"
        role_layout = trial.get("role_panels") == 1
        panel_hosts = (("host=0 slot=- chrome=full bind=browser", "host=0 slot=- chrome=full bind=nowplaying") if role_layout
                       else ("host=0 slot=- chrome=full bind=active",) * 2 if pinned_layout
                       else ("host=0 slot=- chrome=full bind=active", "host=1 slot=main chrome=full bind=active"))
        steps = ("glass0", "glass1", "header", "resize") + (("global_rows",) if pinned_layout else ())
        for number, step in enumerate(steps):
            if step == "resize":
                now += 1000000
                lines.append("# panels_resize\t%d\tstep=resize i=1 column=0 width_before=120.00 width_after=160.00 stored_before=120.00 stored_after=160.00 ticks=4 points=40" % now)
            now += 1000000
            settle = "timeout" if timeout and step == "header" else "ok"
            lines.append("# panels_step\t%d\tstep=%s settle=%s waited_ms=%d panels=2" % (now, step, settle, 30000 if settle == "timeout" else 1200))
            for i, host in enumerate(panel_hosts):
                role_fields = ""
                header_hidden = 0
                if role_layout:
                    band = "waiting" if mode == "role_band_bad" and i == 1 else "browsing_off"
                    role_fields = (" style=0 ref=none count=0 top_index=-1 active=0 sel=0 focus=-1 opens=1 rows_hash=- text_ok=- band=%s band_h=28.00 header_h=28.00 bind_form=role bind_ref=%s s_differs=-"
                                   % (band, ("browser", "nowplaying")[i]))
                if pinned_layout:
                    pinned = i == 0 and mode != "pinned_ignored"
                    style = 2 if pinned else 1 if step == "global_rows" else 0
                    header_hidden = 0 if style == 0 else 1
                    role_fields = (" style=%d ref=other count=100 top_index=0 active=1 sel=0 focus=-1 opens=1 rows_hash=- text_ok=- band=- band_h=0.00 header_h=%s bind_form=- bind_ref=- s_differs=- style_pin=%s"
                                   % (style, "0.00" if header_hidden else "28.00", "grid" if pinned else "-"))
                lines.append("# panel\t%d\tstep=%s i=%d %s hidden=0 frame_px=0,%d,8,4 fill=1 blur=0 header_hidden=%d header_accent=0 scroll_top=28.00 scroll_h=602.00 clip_w=2056.00 content_w=1968.00 band_pt=88.00 fill_index=-1 stored_fill_w=-1 alpha0_pct=0.0 bg_rgb=30,30,30 art_in_view=4 art_held=4 art_noart=0 art_unanswered=0 art_held_placeholder=0 draws=1%s"
                             % (now, step, i, host, i * 4, header_hidden, role_fields))
            name = "panels-%s.png" % step
            write_png(os.path.join(os.path.dirname(plan_path), name), 10 + number)
            lines.append("# panels_png\t%d\tstatus=ok file=%s w=4 h=3" % (now, name))
        if trial.get("bound_steps") == 1:
            bound_lines(trial)
        if trial["hold_s"] > 0:
            lines.append("# panels_hold\t%d\twindow=77 s=%d" % (now, trial["hold_s"]))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=panels status=%s elapsed_ms=1 steps=%d timeouts=%d panels=2"
                     % (now, index, "timeout" if timeout else "ok", len(steps), 1 if timeout else 0))
        # Its launch's quit is checked.
        ev("quit_wait_b")
        lines.append("# trial\tquit\tloadavg=0 0 0")
        ev("quit_wait_e", 0)
        continue
    if kind == "styles":
        # The plan's steps, each one changing the layout and nothing else, with a render after it. A first visit's switch
        # has the one detection job. styles_bad: the second step detects again, reads, and leaves the view elsewhere, and the
        # last step's document is a row taller than the first's.
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=styles label=%s anchor=%s visit=%s expect=%s expect_art=any target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        first = trial["visit"] == "first"
        seed = trial["anchor_seed"]
        ev("switch_req")
        ev("switch_ret")
        ev("rebuild_b")
        # The open's cache span: a hit with the layout file, a miss on a first visit, as the plan's expect says.
        # styles_cache: the other way round.
        hit = first == (mode == "styles_cache")
        ev("cache_e", 1 if hit else 0, 1 if hit else 0)
        if first:
            ev("job_compile_b")
            ev("job_compile_e")
        ev("groups_complete", 1)
        now += 1000000
        lines.append("# styles_open\t%d\tindex=%d settle=ok waited_ms=400 rebuilds=%d jobs=%d query_called=0 top_index=%d top_offset=0.00"
                     % (now, index, 2 if first else 1, 1 if first else 0, seed))
        bad = mode == "styles_bad"
        # From Y10 a step may be a width step, with no settings; every step's line says its kind, its apply spans, the
        # style the settings so far asked for (drawn as asked), the clip's width and Grid's columns and art.
        # styles_width_bad: a width step leaves Grid's columns as they were. From Y11 a step may be an open step, no
        # settings either: the group beside the anchor's, first track seed + 12, opens and the document grows by its
        # block; every step's line says Grid's open group, kept to the end. styles_open_bad: back in Grid it's closed. From
        # Y14 a step may be a preview step, no settings: a style_preview for each choice, a render of each, and the revert
        # (or the commit, which stores its choice's two keys and has one settings_applied of classes 0), as the probe's.
        asked = -1
        clip = 1013
        open_start = -1
        away = False
        for number, step in enumerate(trial["steps"]):
            redetect = bad and number == 1
            width = step.get("width")
            opening = "grid_open" in step
            previewing = "preview" in step
            if opening or previewing:
                width = None
            commit = step.get("commit", -1) if previewing else -1
            if previewing:
                for choice in step["preview"]:
                    ev("style_preview", 2, choice, 1)
                    name = "styles-%d-%s-c%d.png" % (number, step["name"], choice)
                    write_png(os.path.join(os.path.dirname(plan_path), name), 10 + number)
                    lines.append("# styles_preview_png\t%d\tstatus=ok file=%s w=4 h=3" % (now, name))
                ev("style_preview", 2, commit, 3 if commit >= 0 else 2)
                if commit >= 0:
                    ev("settings_applied", 0)
            elif width is None and not opening:
                asked = step["settings"].get("display_style", asked)
                ev("settings_applied", 6 if redetect else 0 if number == 0 else 2)
                if open_start >= 0 and asked != 2:
                    away = True
                elif open_start >= 0 and away and mode == "styles_open_bad":
                    open_start = -1
            columns = (clip - 16) // 176 if asked == 2 else 0
            if width is not None:
                before = columns
                clip += width
                columns = before if mode == "styles_width_bad" else (clip - 16) // 176
            grid = ("grid_tiles_wanted=%d grid_tiles_visible=%d grid_wanted_bytes=%d" % (columns * 9, columns * 5, columns * 9 * 320 * 320 * 4)
                    if asked == 2 else "grid_tiles_wanted=- grid_tiles_visible=- grid_wanted_bytes=-")
            # styles_cut: the art window and a width or open step's own fields cut at 63 characters, as the probe's 64-byte
            # formatted() wrote them until Y10's fix.
            cut = (lambda text: text[:63]) if mode == "styles_cut" else (lambda text: text)
            grid = cut(grid)
            doc = "1218366.00" if bad and number == len(trial["steps"]) - 1 else "1218344.00"
            if opening:
                open_before = open_start
                open_start = seed + 12
            kind = "open" if opening else "preview" if previewing else "settings" if width is None else "width"
            parts = len(step["preview"]) + 1 if previewing else 0
            extra = " kind=%s applies=%d asked_style=%d clip_w=%d.00 columns=%d %s grid_open=%d" % (
                kind, parts if previewing else 0 if number == 0 or width is not None or opening else 1, asked, clip, columns,
                grid, open_start)
            if width is not None:
                extra += cut(" width_pt=%d.00 clip_w_before=%d.00 columns_before=%d anchor_index=%d anchor_y_before=28.00 anchor_y_after=28.00" % (
                    width, clip - width, before, seed))
            if opening:
                doc = "1218652.00"
                extra += cut(" open_target=%d toggled=1 grid_open_before=%d doc_h_before=1218344.00 anchor_index=%d anchor_y_before=28.00 anchor_y_after=28.00" % (
                    open_start, open_before, seed))
            if previewing:
                extra += (" preview_choices=%s commit=%d pin_index=%d previews=%d preview_classes=2 parts_settled=%d parts=%d config_writes=%d keys_written=%s preview_equal=1 preview_diff_px=0 preview_scroller_diff_px=0 previewing_after=0" % (
                    ",".join(str(choice) for choice in step["preview"]), commit, seed + 12, parts, parts, parts,
                    2 if commit >= 0 else 0, "display_style,header_display_style" if commit >= 0 else "-"))
            now += 1000000
            lines.append("# styles_step\t%d\tindex=%d step=%d name=%s settle=ok waited_ms=400 classes=%d applied=%d rebuilds=%d jobs=%d query_called=%d sync=%d dur_walk=%d apply_ms=0.245 first_draw_ms=4.10 art_settled_ms=212.50 draws=3 top_index=%d top_offset=0.00 art_bucket=296 style=%d doc_h=%s clip_h=772.00%s"
                         % (now, index, number, step["name"],
                            0 if width is not None or opening else 6 if redetect else 0 if previewing or number == 0 else 2,
                            (1 if commit >= 0 else 0) if previewing else 0 if width is not None or opening else 1, 2 if redetect else 0,
                            1 if redetect else 0, 2 if redetect else 0, 7 if redetect else 0, 1 if redetect else 0,
                            seed + (1 if bad and number > 0 else 0), max(asked, 0), doc, extra))
            name = "styles-%d-%s.png" % (number, step["name"])
            write_png(os.path.join(os.path.dirname(plan_path), name), 10 + number)
            lines.append("# styles_png\t%d\tstatus=ok file=%s w=4 h=3" % (now, name))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=styles status=ok elapsed_ms=1 steps=%d planned=%d timeouts=0 rebuilds=%d jobs=%d query_called=0 round_trip_equal=%d anchor_back=%d first_top=%d first_offset=0.00 last_top=%d last_offset=0.00 active_ok=1 anchor_ok=1 anchor_index=%d anchor_offset=0.00"
                     % (now, index, len(trial["steps"]), len(trial["steps"]), 2 if first else 1, 1 if first else 0,
                        0 if bad else 1, 0 if bad else 1, seed, seed + (1 if bad else 0), seed))
        continue
    if kind == "knob":
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=knob label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        ev("switch_req")
        ev("worker_held")
        seed = trial["anchor_seed"]
        lines.append("# knob_landed\t%d\ttop=%d offset=0.00 groups=100 detected_first=40 detected_end=60 window_tracks=254 estimated_k=3" % (now, seed))
        now += 1000000
        lines.append("# knob_held\t%d\ttop=%d offset=0.00" % (now, seed))
        ev("worker_released", 1)
        # knob_bad: the correction lands while the knob is held, as with no deferral.
        bad = mode == "knob_bad"
        if bad:
            ev("groups_complete", 1)
            ev("anchor_drift", 250, 1, 0)
        else:
            ev("knob_wait", 1)
        held = "moved=12 window_up=0 waiting=0 completions=1" if bad else "moved=0 window_up=1 waiting=1 completions=0"
        now += 1000000
        lines.append("# knob_look\t%d\twhen=held top=%d offset=0.00 estimated_in_view=0 %s" % (now, seed, held))
        now += 1000000
        lines.append("# knob_released\t%d\twaited_ms=500" % now)
        if not bad:
            ev("groups_complete", 1)
            ev("anchor_drift", 0, 1, 1)
        for when in ("released", "settled"):
            now += 1000000
            lines.append("# knob_look\t%d\twhen=%s top=%d offset=0.00 moved=%d estimated_in_view=0 window_up=0 waiting=0 completions=1" % (now, when, seed, 12 if bad else 0))
        now += 1000000
        lines.append("# trial_end\t%d\tindex=%d kind=knob status=ok elapsed_ms=1 draws=9 rebuilds=1 completions=1 art_pending=0 ordered_front=0 active_ok=1 anchor_ok=1 anchor_index=%d anchor_offset=0.00 step_timeouts=0 top_before=%d offset_before=0.00 window_tracks=254 waited_ms=500"
                     % (now, index, seed, seed))
        continue
    if kind == "estimated":
        now += 1000000
        lines.append("# trial_begin\t%d\tindex=%d kind=estimated label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                     % (now, index, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
        ev("switch_req")
        ev("worker_held")
        with open(os.path.join(fake, "estimated_env"), "w") as f:
            f.write(os.environ.get("SPL_PROBE_DECORATOR", "unset"))
        if trial.get("quit_held"):
            ev("quit_requested")
            lines.append("# trial_end\t%d\tindex=%d kind=estimated status=quit_requested elapsed_ms=1 held=1" % (now, index))
            ev("gate_closed")
            if mode != "estimated_stuck":
                ev("worker_released")
            ev("quit_wait_b")
            lines.append("# trial\tquit\tloadavg=0 0 0")
            ev("quit_wait_e", 1 if mode == "estimated_stuck" else 0)
            continue
        lines.append("# estimated_landed\t%d\ttop=%d offset=0.00 groups=100 detected_first=40 detected_end=60 window_tracks=254 estimated_k=3 column=80.0 decorated=1" % (now, trial["anchor_seed"]))
        blank = 1 if mode == "estimated_bad" else 2
        place = "in_view=1 estimated_in_view=1 first_group=39 last_group=41 column=80.0 headers=2 headers_blank=%d padding=0 padding_blank=0 art_columns=2 art_columns_blank=2 real_headers=1 real_headers_marked=1 real_art=1 real_art_marked=1 real_badges=1 track_rows=6 track_rows_drawn=6 track_rows_decorated=6" % blank
        lines.append("# estimated_click\t%d\tstyle=0 place=landed what=control_band mod=plain row=9 group=45 detected=1 selected=12 first=500 last=511 group_first=500 group_last=511 group_selected=1 expect_first=500 expect_last=511 scrolled=0 host_same=1" % now)
        for style in trial["styles"]:
            for where in ("above", "below"):
                lines.append("# estimated_place\t%d\tstyle=%d place=%s group=39 %s" % (now, style, where, place))
                lines.append("# estimated_click\t%d\tstyle=%d place=%s what=band mod=plain row=9 group=39 detected=0 selected=0 first=-1 last=-1 group_first=100 group_last=102 group_selected=0 expect_first=-1 expect_last=-1 scrolled=0 host_same=1" % (now, style, where))
                lines.append("# estimated_click\t%d\tstyle=%d place=%s what=track mod=plain row=9 group=39 detected=0 selected=1 first=101 last=101 group_first=100 group_last=102 group_selected=0 expect_first=101 expect_last=101 scrolled=0 host_same=1" % (now, style, where))
                name = "estimated-%d-style%d-%s.png" % (index, style, where)
                write_png(os.path.join(os.path.dirname(plan_path), name), 10)
                lines.append("# estimated_png\t%d\tstatus=ok file=%s w=4 h=3" % (now, name))
        ev("worker_released", 1)
        ev("query_called", 2, 1, 2048)
        ev("query_returned", 2, 1, 2048)
        ev("groups_complete", 1)
        lines.append("# estimated_straddle\t%d\ttrack=%d row_at_press=9 row_at_release=19 selected=1 first=%d last=%d host_same=1" % (now, trial["anchor_seed"] + 1, trial["anchor_seed"] + 1, trial["anchor_seed"] + 1))
        lines.append("# trial_end\t%d\tindex=%d kind=estimated status=ok elapsed_ms=1 draws=9 rebuilds=1 completions=1 art_pending=0 ordered_front=0 active_ok=1 anchor_ok=1 anchor_index=%d anchor_offset=0.00 step_timeouts=0 top_before=%d offset_before=0.00 top_after=%d offset_after=0.00 window_tracks=254 window_moved=0 estimated_in_view=0 art_estimated=0 art_real=9 badge_estimated=0 badge_real=9 prepare_estimated=0 prepare_real=9 decorated=1 decorate_calls=9 decorate_group_calls=9"
                     % (now, index, trial["anchor_seed"], trial["anchor_seed"], trial["anchor_seed"]))
        continue
    seed = trial.get("anchor_seed", -1)
    now += 1000000
    lines.append("# trial_begin\t%d\tindex=%d kind=%s label=%s anchor=%s visit=%s expect=%s target=1 items=100 resolved_by=name\tloadavg=1.00 1.00 1.00"
                 % (now, index, kind, trial["label"], trial["anchor"], trial["visit"], trial["expect"]))
    if at_switch:
        lines.extend(at_switch)
        ev("bld_read_b")
    ev("load_view_b" if kind == "cold" else "switch_req")
    if kind == "cold" and plan.get("sample_load_view") is True:
        lines.append("# sample\t%d\tstatus=started pid=2 error=0 attached=1 attach_ms=50.0 file=sample-load-view.txt" % now)
        lines.append("# sample\t%d\tstatus=back exit=0 file_bytes=1000 waited_ms=10" % now)
    ev("rebuild_b")
    ev("cache_e", 0)
    ev("groups_complete", 1)
    ev("draw_b")
    ev("draw_e")
    ev("draw_r1", 0, 30, 10)
    ev("draw_r2", seed, 0, 100)
    ev("draw_r3", 0, 3, 8192)
    # A cold trial as the host makes it: the first rebuild on the target, then its own switch away.
    active_ok = 0 if kind == "cold" or mode == "switch_wrong" else 1
    cold_fields = ""
    if kind == "cold":
        host_first = mode in ("host_first", "host_first_once", "host_first_cold_once")
        off_target = host_first or mode == "wrong_first_rebuild"
        if not off_target:
            ev("cb_switch")
        cold_fields = " first_rebuild_ok=%d first_rebuild_on=1 switch_first=%d host_switched=%d host_switch_ms=%s" % (
            0 if off_target else 1, 1 if host_first else 0, 0 if off_target else 1,
            "-1.000000" if host_first else "none" if off_target else "9.000000")
    now += 1000000
    end_fields = "index=%d kind=%s status=settled" % (index, kind)
    if mode == "stale_probe":
        end_fields = "index=%d status=settled" % index
    lines.append("# trial_end\t%d\t%s elapsed_ms=1 draws=1 rebuilds=1 completions=1 art_pending=0 ordered_front=0 active_ok=%d anchor_ok=%d anchor_index=%d anchor_offset=0.00%s"
                 % (now, end_fields, active_ok, 0 if mode == "wrong_anchor" else 1, seed, cold_fields))
if fault_exited:
    # The probe's _exit(70) at a shell trial's step fault: no plan end, no census at it, nothing the host writes at quit.
    with open(events_path, "w") as f:
        f.write("\n".join(lines) + "\n")
    sys.exit(0)
lines.append("# loads_wait\t%d\tstatus=%s" % (now, "timeout out=2 waited_ms=60000" if mode == "loads_timeout" else "back out=0 waited_ms=1"))
lines.append("# recheck_wait\t%d\tstatus=%s" % (now, "timeout out=1 waited_ms=3000" if mode == "recheck_timeout" else "back out=0 waited_ms=1"))

# What the host would write that a census sees (W1): census_prop, a property on the first user playlist, whose props file
# it makes as the host does if there's none; census_browsing, a jl.browsing key in the store, which reaches config.sqlite.
index_guids = []
index_file = os.path.join(lists, "index.txt")
if os.path.exists(index_file):
    with open(index_file, encoding="utf-8-sig") as f:
        for line in f.read().splitlines():
            found = re.fullmatch(r"([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}):(.*)", line)
            if found:
                index_guids.append((found.group(1).upper(), found.group(2)))
config_db = os.path.join(home, "Library/foobar2000-v2/config.sqlite")
if mode == "census_prop":
    user = next(guid for guid, name in index_guids if not name.startswith("probe "))
    db = sqlite3.connect(os.path.join(lists, "playlist-%s-props.sqlite" % user))
    db.execute("CREATE TABLE IF NOT EXISTS props (key TEXT UNIQUE PRIMARY KEY NOT NULL, data BLOB)")
    db.execute("CREATE TABLE IF NOT EXISTS markers (key TEXT UNIQUE PRIMARY KEY NOT NULL, value INTEGER NOT NULL)")
    db.execute("INSERT INTO props VALUES ('{DDDDDDDD-0000-0000-0000-000000000001}', x'01')")
    db.commit()
    db.close()
if mode == "census_browsing":
    db = sqlite3.connect(config_db)
    db.execute("INSERT INTO configInts VALUES ('jl.browsing.enabled', 1)")
    db.commit()
    db.close()
# W2d: what the host does at quit in every K1 control, the playlist file of the playlist active at launch written (base's
# index 0, the first user playlist, whatever the seed), and census_other the same on the second user playlist. Both write
# config.sqlite too, as the host does in a launch, with the plan's last playlist's index in it, a fixture's: so a later
# launch on the same copy finds an index there that isn't base's, and the host still writes base's (K1's styles launches).
if mode in ("census_host", "census_other"):
    users = [guid for guid, name in index_guids if not name.startswith("probe ")]
    with open(os.path.join(lists, "playlist-%s.fplite" % users[0 if mode == "census_host" else 1]), "a") as f:
        f.write("saved at quit\n")
    names = [trial["name"] for trial in plan["trials"] if trial.get("name")]
    at = [number for number, (_, name) in enumerate(index_guids) if names and name == names[-1]]
    db = sqlite3.connect(config_db)
    if at:
        db.execute("UPDATE configInts SET value = ? WHERE name = 'core.activePlaylistIndex'", (at[0],))
    db.execute("INSERT OR REPLACE INTO configInts VALUES ('core.hostLaunches', "
               "COALESCE((SELECT value FROM configInts WHERE name = 'core.hostLaunches'), 0) + 1)")
    db.commit()
    db.close()

# The probe's census at the plan's end, as a build from W1 on writes it, but for census_old, a build from before, and an
# in-flight quit, which takes none: each playlist by its GUID's hash, census_lock a lock on the first, and the store's
# jl.browsing keys.
def guid_hash(guid):
    value = 0xcbf29ce484222325
    for byte in guid.encode("ascii"):
        value = ((value ^ byte) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return "%016x" % value

if mode != "census_old" and not inflight_quit:
    for number, (guid, _) in enumerate(index_guids):
        locked = mode == "census_lock" and number == 0
        lines.append("# census_pl\t%d\ti=%d gh=%s lock=%d mask=0x%x lockname_hash=%s"
                     % (now, number, guid_hash(guid), 1 if locked else 0, 0x40 if locked else 0, "5b3ff6d18de242a6" if locked else "-"))
    db = sqlite3.connect("file:%s?mode=ro" % config_db, uri=True)
    tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
    browsing = sum(db.execute("SELECT count(*) FROM %s WHERE substr(name, 1, 12) = 'jl.browsing.'" % table).fetchone()[0]
                   for table in ("configInts", "configStrings", "configBlobs", "configReals", "config") if table in tables)
    spl_keys = sum(db.execute("SELECT count(*) FROM %s WHERE substr(name, 1, 20) = 'foo_simplaylist_mac.'" % table).fetchone()[0]
                   for table in ("configInts", "configStrings", "configBlobs", "configReals", "config") if table in tables)
    db.close()
    lines.append("# census_cfg\t%d\tjl_browsing=%d spl_keys=%d playlists=%d us=1" % (now, browsing, spl_keys, len(index_guids)))
lines.append("# plan_done\t%d\ttrials=%d then=quit" % (now, len(plan["trials"])))
if sort_quit_plan:
    # The sort quit (P9-7): on_quit with the sort's work out, its abort ending it inside the wait, none left in it.
    lines.append("# trial\tquit\tloadavg=0 0 0")
    ev("gate_closed")
    ev("quit_wait_b")
    ev("sort_order_e", 200000, 2)
    ev("quit_wait_e", 0)
if status_plan:
    # The quit, which quit-check reads, and at exit the provider's counts after the real quit's stop (C4): with noguard the
    # providers were kept, so that stop unregisters again. The real quit's stop is one more of the host's, but with
    # status_noquitstop, where it never runs (nor its unregister).
    lines.append("# trial\tquit\tloadavg=0 0 0")
    ev("quit_wait_b")
    ev("quit_wait_e", 0)
    real_stop = 0 if mode == "status_noquitstop" else 1
    lines.append("# status_exit\t%d\tprovider=%d unregistered=%d calls=%d calls_after_stop=%d off_main=0 registers=%d stops=%d"
                 % (now, 1 if status_state["provider"] else 0,
                    status_state["unregistered"] + status_state["after"] * real_stop, status_state["calls"],
                    status_state["after"], 1 if status_state["provider"] else 0, status_state["stops"] + real_stop))
if decorated_plan or fields_plan or tag_edit_plan or tag_links_plan or notes_plan or search_plan or search_offmain_plan or search_host_plan or search_flow_plan:
    # The quit, which quit-check reads.
    lines.append("# trial\tquit\tloadavg=0 0 0")
    ev("quit_wait_b")
    ev("quit_wait_e", 0)
if welcome_plan or shell_plan:
    # The quit: on_quit's flush and the wait for workers, which smoke-check reads (a shell trial's launch 3 has one), and a
    # sheet still up ends closed, nothing written (Z5).
    lines.append("# trial\tquit\tloadavg=0 0 0")
    ev("quit_wait_b")
    ev("quit_wait_e", 0)
    if welcome_plan and welcome_state["up"]:
        # A preview still up is reverted before the sheet closes (D310).
        if welcome_state.get("preview"):
            ev("style_preview", welcome_state["preview"], -1, 2)
        lines.append("# welcome_end\t%d\toutcome=closed via=quit writes=- readback=-" % now)
        lines.append("# welcome_writes\t%d\tkeys=-" % now)
# R2 not holding: the host writes the layout it started with back at quit, over the switch's line.
if mode == "shell_rewrite" and any(t.get("kind") == "shell_trial" and t.get("action") == "switch" for t in plan["trials"]):
    saved = st_read(os.path.join(ST_FOLDER, "UI-Layout.saved.txt"))
    if saved is not None:
        st_write(ST_LAYOUT, saved)
with open(events_path, "w") as f:
    f.write("\n".join(lines) + "\n")
EOF

    # The fake app. What it does is set by app_mode.
    mkdir -p "$APP_DIR/Contents/MacOS"
    cat > "$APP_DIR/Contents/MacOS/foobar2000" <<'EOF'
#!/bin/bash
out="$(dirname "$SPL_PROBE_PLAN")"
mode="$(cat "$SPL_FAKE/app_mode" 2>/dev/null || echo quit)"
echo "$$" > "$out/probe.pid"
events="$out/events-$$.tsv"
# Which file the run copy's config.sqlite was at each launch: a reclone makes it another.
stat -f %i "$HOME/Library/foobar2000-v2/config.sqlite" >> "$SPL_FAKE/inodes" 2>/dev/null
case "$mode" in
    hang) exec sleep 300 ;;
    refuse) echo "reason outside" > "$out/refused.txt"; exec sleep 300 ;;
    crash) printf '# spl_probe\t1\n' > "$events"; exit 1 ;;
    # The shell trial's step fault (P9-9): the probe notes it and exits there with 70, no plan_done.
    fault_exit) printf '# spl_probe\t1\n# fault_exit\t1\tindex=0 point=after_saved code=70\n' > "$events"; exit 70 ;;
    crash_once) rm -f "$SPL_FAKE/app_mode"; printf '# spl_probe\t1\n' > "$events"; exit 1 ;;
    # The playback guard stepping in, then a crash: a failed attempt with a guard line, once (K2, BC-F). It lives a second,
    # so the launch sees its process and writes its pid: an attempt that started.
    guard_crash_once)
        rm -f "$SPL_FAKE/app_mode"
        printf '# spl_probe\t1\n# guard\t9000000000\tstop why=starting\n' > "$events"
        sleep 1
        exit 1
        ;;
    host_first_once) rm -f "$SPL_FAKE/app_mode" ;;
    # The same two, in the first launch with a cold trial: a cold-hit sample's first visit has none.
    crash_cold_once|host_first_cold_once)
        if grep -q '"kind": "cold"' "$SPL_PROBE_PLAN"; then
            rm -f "$SPL_FAKE/app_mode"
            if [ "$mode" = crash_cold_once ]; then
                printf '# spl_probe\t1\n' > "$events"
                exit 1
            fi
        fi
        ;;
    leak) plutil -insert spl_leak -string x "$SPL_FAKE/prefs.plist" ;;
    touch_daily) touch "$SPL_FAKE/home/Library/foobar2000-v2/version.txt" ;;
    hang_touch_daily)
        touch "$SPL_FAKE/home/Library/foobar2000-v2/version.txt"
        exec sleep 300
        ;;
    crash_touch_daily)
        touch "$SPL_FAKE/home/Library/foobar2000-v2/version.txt"
        printf '# spl_probe\t1\n' > "$events"
        exit 1
        ;;
    crash_leak)
        plutil -insert spl_leak -string x "$SPL_FAKE/prefs.plist"
        printf '# spl_probe\t1\n' > "$events"
        exit 1
        ;;
    inflight_crash|inflight_crash_once)
        # What exit() crashing looks like: every line is there, and only the report says.
        [ "$mode" != inflight_crash_once ] || rm -f "$SPL_FAKE/app_mode"
        sleep 1
        mkdir -p "$SPL_FAKE/home/Library/Logs/DiagnosticReports"
        printf '{"pid" : %s,\n}\n' "$$" > "$SPL_FAKE/home/Library/Logs/DiagnosticReports/foobar2000-$$.ips"
        ;;
    inflight_other_crash)
        sleep 1
        mkdir -p "$SPL_FAKE/home/Library/Logs/DiagnosticReports"
        printf '{"pid" : 1,\n}\n' > "$SPL_FAKE/home/Library/Logs/DiagnosticReports/foobar2000-other.ips"
        ;;
esac
[ "$mode" != lose_mount ] || /bin/rmdir "$SPL_FAKE/mount"
# A mount the launch makes, for the mount census (K19).
[ ! -f "$SPL_FAKE/app_add_mount" ] || cat "$SPL_FAKE/app_add_mount" >> "$SPL_FAKE/mount_smb"
# A mount that goes during the launch (BC-F): the table's lines with that text dropped.
if [ -f "$SPL_FAKE/app_drop_mount" ]; then
    grep -vF -f "$SPL_FAKE/app_drop_mount" "$SPL_FAKE/mount_smb" > "$SPL_FAKE/mount_smb.next"
    mv "$SPL_FAKE/mount_smb.next" "$SPL_FAKE/mount_smb"
fi
[ "$mode" != stop_mount ] || echo 30 > "$SPL_FAKE/mount_hang"
if grep -Eq '"kind": "(cold|switch|fixtures|shots|shadow|inflight|estimated|knob|listops|builder|panels|styles|edits|router|roles|welcome|browsing_hidden|prefs|sort|shell_trial|status|decorated|fields|tag_edit|tag_links|notes|search|search_offmain|search_host|search_flow)"|"matrix": "(welcome|search)"' "$SPL_PROBE_PLAN"; then
    python3 -I "$SPL_FAKE/fake_trials.py" "$SPL_PROBE_PLAN" "$events" "$mode" "$HOME"
    # U1-0's off-main launch crashing in its first add_tracks, as add_tracks off main would on a bugcheck: the events cut
    # after that step's begin line, no plan_done, and a crash report of this pid.
    if [ "$mode" = offmain_crash ] && grep -q '"kind": "search_offmain"' "$SPL_PROBE_PLAN"; then
        awk '{ print } /^# search_offmain\t/ && / step=add_tracks phase=begin / { exit }' "$events" > "$events.cut"
        mv "$events.cut" "$events"
        mkdir -p "$SPL_FAKE/home/Library/Logs/DiagnosticReports"
        printf '{"pid" : %s,\n}\n' "$$" > "$SPL_FAKE/home/Library/Logs/DiagnosticReports/foobar2000-$$.ips"
        exit 1
    fi
    # The playback guard stepping in on a start (K2).
    [ ! -f "$SPL_FAKE/app_guard" ] || printf '# guard\t9000000000\tstop why=starting\n' >> "$events"
    sleep 0.2
    exit 0
fi
touch "$HOME/Library/foobar2000-v2/new-file"
{
    printf '# spl_probe\t1\n'
    printf '100\tcomp_loaded\t1\t0\t0\t0\n'
    printf '200\ton_init\t1\t0\t0\t0\n'
    printf '# smoke\t1\tprofile=%s\n' "$HOME/Library/foobar2000-v2"
    printf '# smoke\t1\thome=%s\n' "$HOME"
    printf '# smoke\t1\tplaylists=%s\n' "$(cat "$SPL_FAKE/app_playlists" 2>/dev/null || echo 2)"
    printf '# smoke\t1\tis_playing=0\n# smoke\t1\tguard_stops=0\n'
    # The playback guard stepping in after the smoke line's count was taken (K2).
    [ ! -f "$SPL_FAKE/app_guard" ] || printf '# guard\t1\tstop why=starting\n'
    printf '# smoke\t1\tdraw_fired=%s\n' "$(cat "$SPL_FAKE/app_draw" 2>/dev/null || echo 1)"
    printf '# smoke\t1\tordered_front=0\n# smoke\t1\tocclusion_state=8194\n# smoke\t1\tmodal=0\n'
    if [ ! -f "$SPL_FAKE/app_no_quit_wait" ]; then
        if [ -f "$SPL_FAKE/app_drag_paths" ]; then
            printf '# smoke\t1\tdrag_paths=%s\n' "$(cat "$SPL_FAKE/app_drag_paths")"
        else
            printf '# smoke\t1\tdrag_paths=19 of 20 the same, 0 with no answer from the resolver\n'
            printf '# smoke\t1\tdrag_path_differs=/Volumes/a/x against /Volumes/a-1/x\n'
        fi
        printf '# smoke\t1\tdrag_sample=%s\n' "$(cat "$SPL_FAKE/app_drag_sample" 2>/dev/null || echo '20 of 20 tracks read, the first track of 2 of 2 volumes')"
        # A probe from before P9-DS has no such line.
        [ -f "$SPL_FAKE/app_no_drag_kinds" ] ||
            printf '# smoke\t1\tdrag_sample_kinds=%s\n' "$(cat "$SPL_FAKE/app_drag_kinds" 2>/dev/null || echo '20 tracks on mac-volume paths from 2 volumes, 0 through a link to a share from 0 links')"
        [ ! -f "$SPL_FAKE/app_drag_cut" ] || printf '# smoke\t1\tdrag_sample_cut=%s\n' "$(cat "$SPL_FAKE/app_drag_cut")"
    fi
    if [ ! -f "$SPL_FAKE/app_no_quit_wait" ]; then
        printf "# smoke\t1\tpromise_source=20 of 20 tracks with a text path have one from the drag source, 0 with stats that aren't the track's\n"
        printf '# smoke\t1\tpromise_read_back=%s\n' "$(cat "$SPL_FAKE/app_promise_read_back" 2>/dev/null || echo '20 of 20')"
        printf '# smoke\t1\tpromise_no_answer=0 of 0 read the text path\n'
        [ ! -f "$SPL_FAKE/app_promise_read_back" ] || printf '# smoke\t1\tpromise_differs=/Volumes/a/x against /Volumes/a-1/x\n'
        printf "# smoke\t1\tpromise_stats=19 of 20 the resolver answered for have the host's stats, 0 with none from the host\n"
        printf "# smoke\t1\tpromise_stats_differ=size 100 against the host's 100, time +3600.000 s from the host's\n"
        printf '# smoke\t1\tdrag_entities=%s\n' "$(cat "$SPL_FAKE/app_drag_entities" 2>/dev/null || echo '20 of 20 the same, in order, 20 read back, first item_promise, local 1')"
        printf '# smoke\t1\tdrag_entities_remote=3 of 3 the same, in order, 3 read back, first pasteboard_item, local 0\n'
    fi
    printf '# window\t1\tfoobar2000-main\t5 6 7 8 0 0 9 9 \n'
    printf '# split\t1\tsplit-a\t0.000000, 0.000000, 11.000000, 21.000000;\n'
    printf '# plan_done\t1\ttrials=1 then=quit\n'
    printf '# trial\tquit\tloadavg=0 0 0\n'
    if [ ! -f "$SPL_FAKE/app_no_quit_wait" ]; then
        printf '5000000\tquit_wait_b\t1\t0\t0\t0\n'
        printf '7500000\tquit_wait_e\t1\t%s\t0\t0\n' "$(cat "$SPL_FAKE/app_quit_left" 2>/dev/null || echo 0)"
    fi
} > "$events"
sleep "$(cat "$SPL_FAKE/app_lifetime" 2>/dev/null || echo 2)"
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
        "$FAKE/kill.log" "$FAKE/run_holder" "$FAKE/app_playlists" "$FAKE/app_draw" \
        "$FAKE/app_quit_left" "$FAKE/app_no_quit_wait" "$FAKE/app_promise_read_back" \
        "$FAKE/shots_status" "$FAKE/shots_no_image" "$FAKE/shots_no_image_variant2" "$FAKE/second_seen" \
        "$FAKE/variant_shots" "$FAKE/mount_hang" "$FAKE/app_drag_cut" "$FAKE/app_drag_sample" "$FAKE/app_lifetime" \
        "$FAKE/cmp_fail" "$FAKE/app_add_mount" "$FAKE/mount_fail" "$FAKE/app_guard" "$FAKE/app_drop_mount" \
        "$FAKE/app_drag_entities" "$FAKE/app_drag_paths" "$FAKE/app_drag_kinds" "$FAKE/app_no_drag_kinds"
}

kill_fakes() {
    local pid started
    [ -f "$FAKE/pids" ] || return 0
    # Only a fake still holding its pid, by its start time: never another process that came round to it.
    while IFS='|' read -r pid started; do
        [ -n "$started" ] && [ "$(/bin/ps -o lstart= -p "$pid" 2>/dev/null)" = "$started" ] && /bin/kill "$pid" 2>/dev/null
    done < "$FAKE/pids"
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
same "one sqlite3 read" "$(grep -c '"\$SQLITE" -readonly' <<< "$BODY")" "1"
same "one sqlite3 write" "$(grep -c '"\$SQLITE" "\$1"' <<< "$BODY")" "1"
same "no other sqlite3 call" "$(grep -c '"\$SQLITE"' <<< "$BODY")" "2"
same "one cp" "$(grep -cE '(^[[:space:]]*|[;&|][[:space:]]*)cp ' <<< "$BODY")" "1"
same "no app-wide kill" "$(grep -cE 'killall|pkill|osascript' <<< "$BODY")" "0"
same "kill only through KILL_BIN" "$(grep -cE '(^[[:space:]]*|[;&|][[:space:]]*)kill [^-]' <<< "$BODY")" "0"
same "the census's one way into SQLite" "$(grep -c 'sqlite3.connect(' <<< "$BODY")" "1"
same "and it's read-only" "$(grep 'sqlite3.connect(' <<< "$BODY" | grep -c 'file:%s?mode=ro')" "1"
same "with no SQL that writes" "$(sed -n '/^census_of() {/,/^}/p' "$DRIVER" | grep -cE '\b(INSERT|UPDATE|DELETE|CREATE|DROP|REPLACE|ALTER|ATTACH|DETACH|VACUUM|REINDEX|BEGIN|COMMIT)\b|PRAGMA [a-z_]+ *=')" "0"

section "help"
expect "--help" 0 -- --help
output_has "--help" "Usage:"
output_has "--help" "[--add-component <name>] [--layout <file>]"
output_has "--help" "[--unanswered]"
output_has "--help" "[--seed-browsing <n>] [--seed-legacy-browsing <n>]"
output_has "--help" "census <name> before|after"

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
exists "recovery has the layouts" "$ROOT/recovery/foobar2000-v2/simplaylist_layout/AAAAAAAA-0000-0000-0000-000000000001.json"
absent "recovery skips the art store" "$ROOT/recovery/foobar2000-v2/simplaylist_layout/art"
absent "and what a clear left" "$ROOT/recovery/foobar2000-v2/simplaylist_layout/art.trash.1.2"
exists "and the daily one still has it" "$DAILY/simplaylist_layout/art/0123456789abcdef0123456789abcdef.art"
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

# From the copy's library-v2.0/AAAA, "../.." is the top of the copy, so "../../.." is out of it.
ln -s ../../../outside "$DAILY/library-v2.0/AAAA/relative-link"
expect "a relative symlink out of the copy is refused, though it dangles" 1 -- base
output_has "relative symlink" "a symlink out of the copy"
absent "relative symlink: no base" "$ROOT/base"
rm -f "$DAILY/library-v2.0/AAAA/relative-link"
/bin/rm -rf "$ROOT/base.tmp"

ln -s ../../../Library/foobar2000-v2/config.sqlite "$DAILY/playlists-v2.0/relative-link"
expect "one that leads back to the daily profile is refused" 1 -- base
output_has "back to daily" "a symlink out of the copy"
rm -f "$DAILY/playlists-v2.0/relative-link"
/bin/rm -rf "$ROOT/base.tmp"

# Each of these two alone stays inside. Only followed one after the other do they get out.
ln -s ../.. "$DAILY/library-v2.0/AAAA/up-to-the-copy"
ln -s up-to-the-copy/../outside "$DAILY/library-v2.0/AAAA/through-a-link"
expect "a chain out of the copy is refused" 1 -- base
output_has "a chain" "through-a-link"
rm -f "$DAILY/library-v2.0/AAAA/through-a-link"
/bin/rm -rf "$ROOT/base.tmp"

ln -s content.sqlite "$DAILY/library-v2.0/AAAA/beside"
ln -s nowhere "$DAILY/library-v2.0/AAAA/dangling-inside"
ln -s loop-b "$DAILY/library-v2.0/AAAA/loop-a"
ln -s loop-a "$DAILY/library-v2.0/AAAA/loop-b"
expect "links that stay inside the copy are fine" 0 -- base
rm -f "$DAILY/library-v2.0/AAAA/up-to-the-copy" "$DAILY/library-v2.0/AAAA/beside" \
    "$DAILY/library-v2.0/AAAA/dangling-inside" "$DAILY/library-v2.0/AAAA/loop-a" "$DAILY/library-v2.0/AAAA/loop-b"
/bin/rm -rf "$ROOT/base"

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
expect "keeping an art store there isn't" 1 -- reset --keep-art-store
output_has "no store" "has no art store"
exists "and it leaves the run copy" "$R/config.sqlite"
mkdir -p "$R/simplaylist_layout/art"
echo cover > "$R/simplaylist_layout/art/a.art"
echo layout > "$R/simplaylist_layout/a.json"
touch "$R/stale"
expect "keeping the art store" 0 -- reset --keep-art-store
exists "the store's there" "$R/simplaylist_layout/art/a.art"
absent "and only the store" "$R/simplaylist_layout/a.json"
absent "the rest has gone" "$R/stale"
absent "nothing left aside" "$ROOT/art-store.keep"
echo fail > "$FAKE/cp_mode"
expect "a clone that fails after the store has moved" 1 -- reset --keep-art-store
exists "the store is aside" "$ROOT/art-store.keep/a.art"
expect "the next try fails the same way" 1 -- reset --keep-art-store
exists "and doesn't lose it" "$ROOT/art-store.keep/a.art"
rm "$FAKE/cp_mode"
expect "and the one that works finds it there" 0 -- reset --keep-art-store
output_has "says where it was" "where a reset that failed left it"
exists "the store's back" "$R/simplaylist_layout/art/a.art"
absent "nothing left aside" "$ROOT/art-store.keep"
expect "and a plain one takes it away" 0 -- reset
absent "the store" "$R/simplaylist_layout"
expect "keeping it, as above" 1 -- reset --keep-art-store
mkdir -p "$R/simplaylist_layout/art"
echo cover > "$R/simplaylist_layout/art/a.art"
echo fail > "$FAKE/cp_mode"
expect "a failed one again" 1 -- reset --keep-art-store
rm "$FAKE/cp_mode"
expect "a plain reset after it" 0 -- reset
absent "takes what was aside too" "$ROOT/art-store.keep"
expect "so a later one has nothing old to bring back" 1 -- reset --keep-art-store
output_has "says so" "has no art store"

section "reclone"
# What a launch saved in the copy comes along, every file a new one: a new inode is a new file to the OS cache.
inodes_of() { (cd "$1" && find . -type f -print0 | xargs -0 stat -f '%i' | sort); }
sums_of() { (cd "$1" && find . -type f -print0 | xargs -0 shasum | sort -k2); }
mkdir -p "$R/simplaylist_layout/art"
echo layout > "$R/simplaylist_layout/AAAAAAAA-0000-0000-0000-000000000000.json"
echo cover > "$R/simplaylist_layout/art/a.art"
echo "t.10k-deep.r1.primed" > "$ROOT/run/.measure_owner"
INODES="$(inodes_of "$ROOT/run")"
SUMS="$(sums_of "$ROOT/run")"
expect "reclone" 0 -- reclone
output_has "says so" "run copy recloned: $ROOT/run"
same "every file is there as it was" "$(sums_of "$ROOT/run")" "$SUMS"
same "and none is the file it was" "$(comm -12 <(printf '%s\n' "$INODES") <(inodes_of "$ROOT/run") | wc -l | tr -d ' ')" "0"
same "the layout a launch saved" "$(cat "$R/simplaylist_layout/AAAAAAAA-0000-0000-0000-000000000000.json")" "layout"
same "the owner comes along" "$(cat "$ROOT/run/.measure_owner")" "t.10k-deep.r1.primed"
same "and the note of the build" "$(cat "$ROOT/run/.probe_component")" "build"
absent "nothing left beside it" "$ROOT/run.reclone"
expect "takes no options" 1 -- reclone --now
mkdir -p "$ROOT/run.reclone/junk"
expect "what a reclone that failed on the way left goes first" 0 -- reclone
absent "gone" "$ROOT/run.reclone"
absent "and not cloned into" "$ROOT/run/junk"
same "the run copy as it was" "$(sums_of "$ROOT/run")" "$SUMS"
INODES="$(inodes_of "$ROOT/run")"
echo 1000 > "$FAKE/df_kb"
expect "below the free-space floor: refused" 1 -- reclone
output_has "floor" "below the floor"
clear_flags
echo fail > "$FAKE/cp_mode"
expect "a clone that fails" 1 -- reclone
output_has "says so" "cp -c failed"
absent "leaves nothing beside it" "$ROOT/run.reclone"
echo drop > "$FAKE/cp_mode"
expect "free space falling by over 1 GiB in the clone: refused" 1 -- reclone
output_has "says why" "so it may not be one"
absent "and that goes too" "$ROOT/run.reclone"
clear_flags
touch "$R/running"
echo 12345 > "$FAKE/run_holder"
expect "a held run copy isn't recloned" 1 -- reclone
output_has "held" "holds the run copy's lock"
clear_flags
same "nothing refused touched the run copy's files" "$(inodes_of "$ROOT/run" | grep -v "^$(stat -f %i "$R/running")\$")" "$INODES"
reset_outside
expect "refuses a run copy outside the root" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- reclone
output_has "outside" "outside"
canary_check "reclone"
/bin/rm -rf "$ROOT/run"
expect "no run copy" 1 -- reclone
output_has "says so" "no run copy"
expect "a fresh one, for what follows" 0 -- reset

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
# P9-9: the shell trial's folder in the daily profile, should a trial ever reach it: the folder coming is a change, and a
# file in it.
expect "manifest-before" 0 -- manifest-before m4
mkdir "$DAILY/simplaylist_shell"
expect "a shell trial folder appearing in the daily profile is a stop (P9-9)" 3 -- manifest-diff m4
expect "manifest-before" 0 -- manifest-before m5
echo saved > "$DAILY/simplaylist_shell/UI-Layout.saved.txt"
expect "and a file in it" 3 -- manifest-diff m5
/bin/rm -rf "${DAILY:?}/simplaylist_shell"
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
# N14: with --fail-removed any removed key is a stop, a frame's too; an added tabs key is still --allow-added-tabs's.
/bin/cp "$PREFS_SAVED" "$OUTM/defaults-before.plist"
plutil -remove "NSSplitView Subview Frames split-a" "$FAKE/prefs.plist"
rm -f "$FAKE/defaults.log"
expect "a removed frame key is no stop by default" 0 -- prefs-diff p
output_has "says so" "FRAME removed, not the sandbox's value, left alone: NSSplitView Subview Frames split-a"
expect "with --fail-removed it is (N14)" 3 -- prefs-diff p --restore --fail-removed
output_has "says which" "STOP removed, with --fail-removed: NSSplitView Subview Frames split-a"
output_has "and why" "or a key was removed. Launches stop."
same "status stop" "$(cat "$OUTM/prefs-diff.status")" "stop"
same "a stop writes nothing" "$(grep -cE '^(write|delete)' "$FAKE/defaults.log")" "0"
/bin/cp "$PREFS_SAVED" "$FAKE/prefs.plist"
plutil -insert "foo_ui_std-tabs-ABCD" -integer 1 "$FAKE/prefs.plist"
expect "--fail-removed leaves an added tabs key to --allow-added-tabs" 0 -- prefs-diff p --allow-added-tabs --fail-removed
output_has "says so" "TABS added"
expect "an unknown option" 1 -- prefs-diff p --fail-added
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
output_has "smoke" "PASS  no playback guard stop"
output_has "smoke" "on_init"
output_has "smoke" "INFO  wait at quit: 2.5 ms, 0 still in"
output_has "smoke" "PASS  the drag source's promises: 20 of 20 tracks with a text path have one from the drag source, 0 with stats that aren't the track's"
output_has "smoke" "PASS  promise read back: 20 of 20 equal the resolver"
output_has "smoke" "INFO  with no answer from the resolver: 0 of 0 read the text path"
output_has "smoke" "INFO  the host's stats on the resolver's file: 19 of 20 the resolver answered for have the host's stats, 0 with none from the host"
output_has "smoke" "INFO  the first file without them: size 100 against the host's 100, time +3600.000 s from the host's"
output_has "smoke" "INFO  drag paths on mac-volume or a link to a share, text against resolver: 19 of 20 the same, 0 with no answer from the resolver"
output_has "smoke" "INFO  the first that differs: /Volumes/a/x against /Volumes/a-1/x"
output_has "smoke" "INFO  drag sample: 20 of 20 tracks read, the first track of 2 of 2 volumes"
output_has "smoke" "INFO  the drag sample's paths: 20 tracks on mac-volume paths from 2 volumes, 0 through a link to a share from 0 links"
output_has "smoke" "PASS  the drag's entity list: 20 of 20 the same, in order, 20 read back, first item_promise, local 1"
output_has "smoke" "PASS  the entity list with no file to offer (K5): 3 of 3 the same, in order, 3 read back, first pasteboard_item, local 0"
if grep -q "the drag sample was cut" <<< "$OUTPUT"; then bad "a sample with nothing cut says it was"; else ok; fi
same "the daily files are unchanged by the whole run" "$(daily_fingerprint)" "$FINGERPRINT"

section "smoke-check failures"
prepare l2
echo 3 > "$FAKE/app_playlists"
echo 0 > "$FAKE/app_draw"
echo 2 > "$FAKE/app_quit_left"
echo '19 of 20' > "$FAKE/app_promise_read_back"
echo 'stopped at its deadline, 19 tracks not read' > "$FAKE/app_drag_cut"
echo '1 of 20 tracks read, the first track of 1 of 2 volumes' > "$FAKE/app_drag_sample"
echo '19 of 20 the same, in order, 20 read back, first item_promise, local 1' > "$FAKE/app_drag_entities"
touch "$FAKE/app_guard"
expect "launch" 0 -- launch l2
expect "wait" 0 -- wait l2 --timeout 30
expect "prefs-diff" 0 -- prefs-diff l2
expect "manifest-diff" 0 -- manifest-diff l2
expect "wrong playlist count and no draw fail" 2 -- smoke-check l2
output_has "smoke fail" "FAIL  playlist count '3', expected 2"
output_has "smoke fail" "FAIL  drawRect: didn't fire"
output_has "a guard stop after the smoke line's count, from the launch's guard lines (K2)" \
    "FAIL  the playback guard stopped playback: 1 # guard lines (K2)"
output_has "who the wait at quit left" "INFO  wait at quit: 2.5 ms, 2 still in"
output_has "a promise off the resolver" "FAIL  promise read back: 19 of 20 equal the resolver"
output_has "a promise off the resolver" "INFO  the first promise that differs: /Volumes/a/x against /Volumes/a-1/x"
output_has "an entity out of place (W10)" "FAIL  the drag's entity list: 19 of 20 the same, in order, 20 read back, first item_promise, local 1"
output_has "a sample that was cut" "INFO  the drag sample was cut: stopped at its deadline, 19 tracks not read. A mount name that's out of date could be in what it left out"
clear_flags
prepare l3
touch "$FAKE/app_no_quit_wait"
expect "launch" 0 -- launch l3
expect "smoke-check while running is refused" 1 -- smoke-check l3
expect "wait" 0 -- wait l3 --timeout 30
expect "smoke-check without the diffs fails" 2 -- smoke-check l3
output_has "no diffs" "no prefs result"
output_has "no diffs" "no manifest result"
output_has "a build from before the wait's record, or a launch killed before its quit" "INFO  wait at quit: no record: a probe build from before it, or a hung share got the launch killed before its quit"
# Which is also what a hung share leaves, with the launch's wait ending the sample.
NO_SAMPLE="no record: a probe build from before it, or a hung share held the sample until the launch's wait ended it"
output_has "and before the read back" "INFO  promise read back: $NO_SAMPLE"
output_has "and before the drag source's line" "INFO  the drag source's promises: $NO_SAMPLE"
output_has "and before the text's line" "INFO  drag paths on mac-volume or a link to a share, text against resolver: $NO_SAMPLE"
output_has "and before the sample's line" "INFO  drag sample: $NO_SAMPLE"
if grep -q "the drag sample's paths" <<< "$OUTPUT"; then bad "with no sample, no line says which paths it took"; else ok; fi
output_has "and before the entity list's line (W10)" "INFO  the drag's entity list: no record: a probe build from before W10"
output_has "and before K5's" "INFO  the entity list with no file to offer (K5): no record: a probe build from before W10"
clear_flags

section "smoke-check: too few polls to say"
prepare l3p
echo no_config > "$FAKE/lsof_mode"
# Long enough for wait's second poll, gone before its third: the shape of the launches D90 names.
echo 1.7 > "$FAKE/app_lifetime"
expect "launch" 0 -- launch l3p
if [ -f "$ROOT/out/l3p/lsof-polls.txt" ] && [ "$(grep -c . "$ROOT/out/l3p/lsof-polls.txt")" -eq 0 ]; then ok; else bad "launch's own poll should make the count's file and add no line"; fi
expect "wait" 0 -- wait l3p --timeout 30
expect "prefs-diff" 0 -- prefs-diff l3p
expect "manifest-diff" 0 -- manifest-diff l3p
if [ "$(grep -c . "$ROOT/out/l3p/lsof-polls.txt")" -ge 2 ]; then ok; else bad "every poll of wait's should count, new lines or not: $(grep -c . "$ROOT/out/l3p/lsof-polls.txt")"; fi
expect "on the count that launch really gave, a file not seen isn't a failure" 0 -- smoke-check l3p
output_has "the real count" "INFO  lsof never showed the run copy's config.sqlite, in"
output_has "the real count" "SMOKE: PASSED"
: > "$ROOT/out/l3p/lsof-polls.txt"
expect "seen by launch's poll and none of wait's" 0 -- smoke-check l3p
output_has "0 polls" "INFO  lsof never showed the run copy's config.sqlite, in 0 polls: too small a sample to say"
printf '1\n2\n' > "$ROOT/out/l3p/lsof-polls.txt"
expect "a file not seen in 2 polls isn't a failure" 0 -- smoke-check l3p
output_has "2 polls" "INFO  lsof never showed the run copy's config.sqlite, in 2 polls: too small a sample to say"
output_has "2 polls" "PASS  lsof showed the run copy's running"
output_has "2 polls" "SMOKE: PASSED"
printf '1\n2\n3\n' > "$ROOT/out/l3p/lsof-polls.txt"
expect "nor in 3, which can miss it too" 0 -- smoke-check l3p
output_has "3 polls" "INFO  lsof never showed the run copy's config.sqlite, in 3 polls: too small a sample to say"
output_has "3 polls" "SMOKE: PASSED"
printf '1\n2\n3\n4\n' > "$ROOT/out/l3p/lsof-polls.txt"
expect "in 4 polls it is" 2 -- smoke-check l3p
output_has "4 polls" "FAIL  lsof never showed the run copy's config.sqlite"
/bin/rm "$ROOT/out/l3p/lsof-polls.txt"
expect "and with no count, as in a folder from before it" 2 -- smoke-check l3p
output_has "no count" "FAIL  lsof never showed the run copy's config.sqlite"

section "smoke-check: what a sample that was cut can have left out"
prepare l3c
expect "launch" 0 -- launch l3c
expect "wait" 0 -- wait l3c --timeout 30
expect "prefs-diff" 0 -- prefs-diff l3c
expect "manifest-diff" 0 -- manifest-diff l3c
# A key's last line is the one that counts, so each case adds its own to that launch's events.
smoke_with_sample() {
    printf '# smoke\t1\tdrag_sample=%s\n# smoke\t1\tdrag_sample_cut=%s\n# smoke\t1\tdrag_paths=%s\n' "$1" "$2" "${3:-5 of 6 the same, 0 with no answer from the resolver}" >> "$ROOT/out/l3c/events-$(cat "$ROOT/out/l3c/launch.pid").tsv"
    expect "smoke-check" 0 -- smoke-check l3c
}
STALE_NAME="A mount name that's out of date could be in what it left out"
smoke_with_sample "6 of 20 tracks read, the first track of 2 of 2 volumes" "stopped at its deadline, 14 tracks not read"
output_has "the deadline with every volume read" "INFO  the drag sample was cut: stopped at its deadline, 14 tracks not read"
if grep -q "$STALE_NAME" <<< "$OUTPUT"; then bad "with every volume's first track read, a stale name can't be in what was left out"; else ok; fi
smoke_with_sample "1 of 20 tracks read, the first track of 1 of 2 volumes" "stopped at its deadline, 19 tracks not read"
output_has "the deadline with a volume unread" "INFO  the drag sample was cut: stopped at its deadline, 19 tracks not read. $STALE_NAME"
smoke_with_sample "20 of 20 tracks read, the first track of 20 of 23 volumes" "3 volumes past its 20 tracks"
output_has "volumes past the list" "INFO  the drag sample was cut: 3 volumes past its 20 tracks. $STALE_NAME"
smoke_with_sample "20 of 20 tracks read, the first track of 2 of 2 volumes" "5 playlists looked at only to item 200"
output_has "a playlist looked at in part, which can hide a volume from the count" "INFO  the drag sample was cut: 5 playlists looked at only to item 200. $STALE_NAME"
smoke_with_sample "6 of 20 tracks read, the first track of 2 of 2 volumes" "stopped at its deadline, 14 tracks not read; 5 playlists looked at only to item 200"
output_has "and that with the deadline" "; 5 playlists looked at only to item 200. $STALE_NAME"
smoke_with_sample "6 of 20 tracks read, the first track of 2 of 2 volumes" "stopped at its deadline, 14 tracks not read" "4 of 6 the same, 2 with no answer from the resolver"
output_has "a first track read with no answer wasn't compared" "INFO  the drag sample was cut: stopped at its deadline, 14 tracks not read. $STALE_NAME"
same "the words the driver goes by are the probe's" "$(grep -c 'the first track of %zu of %zu volumes' "$(dirname "$DRIVER")/../src/Integration/OpenPathProbe.mm") $(grep -c ' playlists looked at only to item ' "$(dirname "$DRIVER")/../src/Core/OpenPathProbeCore.h") $(grep -c 'drag_paths=%d of %d the same, %d with no answer from the resolver' "$(dirname "$DRIVER")/../src/Integration/OpenPathProbe.mm")" "1 1 1"

section "smoke-check: the drag source's promises"
# On l3c's launch, each case adding its line, as the last one counts.
smoke_with_source() {
    printf '# smoke\t1\tpromise_source=%s\n' "$2" >> "$ROOT/out/l3c/events-$(cat "$ROOT/out/l3c/launch.pid").tsv"
    expect "smoke-check" "$1" -- smoke-check l3c
}
SOURCE_LINE="tracks with a text path have one from the drag source"
smoke_with_source 0 "20 of 20 $SOURCE_LINE, 0 with stats that aren't the track's"
output_has "every track promised with its own stats" "PASS  the drag source's promises: 20 of 20 $SOURCE_LINE, 0 with stats that aren't the track's"
smoke_with_source 2 "19 of 20 $SOURCE_LINE, 0 with stats that aren't the track's"
output_has "a track with a text path and no promise" "FAIL  the drag source's promises: 19 of 20 $SOURCE_LINE, 0 with stats that aren't the track's"
smoke_with_source 2 "20 of 20 $SOURCE_LINE, 3 with stats that aren't the track's"
output_has "promises with another track's stats" "FAIL  the drag source's promises: 20 of 20 $SOURCE_LINE, 3 with stats that aren't the track's"
smoke_with_source 0 "0 of 0 $SOURCE_LINE, 0 with stats that aren't the track's"
output_has "no track with a text path" "INFO  the drag source's promises: 0 of 0 $SOURCE_LINE, 0 with stats that aren't the track's, so no result"
same "the drag source's words are the probe's" "$(grep -c "promise_source=%d of %d $SOURCE_LINE, %d with stats that aren't the track's" "$(dirname "$DRIVER")/../src/Integration/OpenPathProbe.mm")" "1"

section "smoke-check: the drag's entity list (W10)"
# On l3c's launch, each case adding its lines, as the last one of a key counts.
smoke_with_entities() {
    printf '# smoke\t1\tdrag_entities=%s\n# smoke\t1\tdrag_entities_remote=%s\n' "$2" "$3" >> "$ROOT/out/l3c/events-$(cat "$ROOT/out/l3c/launch.pid").tsv"
    expect "smoke-check" "$1" -- smoke-check l3c
}
LOCAL_OK="20 of 20 the same, in order, 20 read back, first item_promise, local 1"
REMOTE_OK="3 of 3 the same, in order, 3 read back, first pasteboard_item, local 0"
smoke_with_entities 0 "$LOCAL_OK" "$REMOTE_OK"
output_has "both read back" "PASS  the drag's entity list: $LOCAL_OK"
output_has "both read back" "PASS  the entity list with no file to offer (K5): $REMOTE_OK"
smoke_with_entities 2 "20 of 20 the same, in order, 21 read back, first item_promise, local 1" "$REMOTE_OK"
output_has "more read back than captured" "FAIL  the drag's entity list: 20 of 20 the same, in order, 21 read back, first item_promise, local 1"
smoke_with_entities 2 "20 of 20 the same, in order, 20 read back, first item_promise, local 0" "$REMOTE_OK"
output_has "the sample's not all local" "FAIL  the drag's entity list: 20 of 20 the same, in order, 20 read back, first item_promise, local 0"
smoke_with_entities 2 "$LOCAL_OK" "3 of 3 the same, in order, 3 read back, first none, local 0"
output_has "no list on the plain item (K5)" "FAIL  the entity list with no file to offer (K5): 3 of 3 the same, in order, 3 read back, first none, local 0"
smoke_with_entities 2 "$LOCAL_OK" "0 of 3 the same, in order, 0 read back, first pasteboard_item, local 0"
output_has "none read back" "FAIL  the entity list with no file to offer (K5): 0 of 3 the same, in order, 0 read back, first pasteboard_item, local 0"
smoke_with_entities 0 "0 of 0 the same, in order, 0 read back, first none, local 0" "$REMOTE_OK"
output_has "no track sampled" "INFO  the drag's entity list: 0 of 0 the same, in order, 0 read back, first none, local 0, so no result"
same "the entity list's words are the probe's" "$(grep -c '%s=%zu of %zu the same, in order, %zu read back, first %s, local %d' "$(dirname "$DRIVER")/../src/Integration/OpenPathProbe.mm")" "1"

section "smoke-check: a base on file:// paths through a link to the share (P9-DS)"
# As the base has been since D293: every sampled track is a file:// path through one link, the link counting as the sample's
# one volume, its text and the resolver the same, and every playlist long. The promises, their read back and the entity
# list pass as on a mac-volume base.
clear_flags
prepare l3l
echo '20 of 20 the same, 0 with no answer from the resolver' > "$FAKE/app_drag_paths"
echo '20 of 20 tracks read, the first track of 1 of 1 volumes' > "$FAKE/app_drag_sample"
echo '0 tracks on mac-volume paths from 0 volumes, 20 through a link to a share from 1 links' > "$FAKE/app_drag_kinds"
echo '25 playlists looked at only to item 200' > "$FAKE/app_drag_cut"
expect "launch" 0 -- launch l3l
expect "wait" 0 -- wait l3l --timeout 30
expect "prefs-diff" 0 -- prefs-diff l3l
expect "manifest-diff" 0 -- manifest-diff l3l
expect "smoke-check" 0 -- smoke-check l3l
output_has "link base" "SMOKE: PASSED"
output_has "link base" "INFO  the drag sample's paths: 0 tracks on mac-volume paths from 0 volumes, 20 through a link to a share from 1 links"
output_has "link base" "INFO  drag sample: 20 of 20 tracks read, the first track of 1 of 1 volumes"
output_has "link base" "INFO  drag paths on mac-volume or a link to a share, text against resolver: 20 of 20 the same, 0 with no answer from the resolver"
output_has "link base" "PASS  the drag source's promises: 20 of 20 tracks with a text path have one from the drag source, 0 with stats that aren't the track's"
output_has "link base" "PASS  promise read back: 20 of 20 equal the resolver"
output_has "link base" "PASS  the drag's entity list: 20 of 20 the same, in order, 20 read back, first item_promise, local 1"
if grep -q "the first that differs" <<< "$OUTPUT"; then bad "a link base's text and resolver are the same: no difference to name"; else ok; fi
# A playlist looked at in part can still hide a mac-volume track, so the note stays.
output_has "link base" "INFO  the drag sample was cut: 25 playlists looked at only to item 200. A mount name that's out of date could be in what it left out"
# A probe from before P9-DS, which has no paths line.
clear_flags
prepare l3o
touch "$FAKE/app_no_drag_kinds"
expect "launch" 0 -- launch l3o
expect "wait" 0 -- wait l3o --timeout 30
expect "prefs-diff" 0 -- prefs-diff l3o
expect "manifest-diff" 0 -- manifest-diff l3o
expect "smoke-check" 0 -- smoke-check l3o
output_has "a probe from before P9-DS" "INFO  the drag sample's paths: no record: a probe build from before P9-DS, which sampled mac-volume paths only"
clear_flags
same "the paths line's words are the probe's" "$(grep -c 'drag_sample_kinds=%zu tracks on mac-volume paths from %zu volumes, %zu through a link to a share from %zu links' "$(dirname "$DRIVER")/../src/Integration/OpenPathProbe.mm")" "1"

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

section "the mount census (K19)"
# The fake share, mounted twice under two names for its host, as D241 found the real one, and another share. None of the
# host names or the user may reach a file or a printed line.
MOUNT_HOSTS='probehost|PROBEHOST|10\.9\.8\.7|probeuser|nas-other'
printf '%s\n' \
    '//probeuser@probehost.local/music on /Volumes/fakemusic (smbfs, nodev, nosuid, mounted by probeuser)' \
    '//probeuser@10.9.8.7/Music on /Volumes/fakemusic-1 (smbfs, nodev, nosuid, quarantine, mounted by probeuser)' \
    '//probeuser@nas-other/photos on /Volumes/fakephotos (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/mount_smb"
no_host_in() {
    local where="$1" found
    found="$(grep -rlE "$MOUNT_HOSTS" "$ROOT/out/$where" 2>/dev/null)"
    same "$where: no host or user in its files" "$found" ""
    if grep -Eq "$MOUNT_HOSTS" <<< "$OUTPUT"; then bad "$where: a host or the user in what was printed"; else ok; fi
}
DRIVER_BODY="$(grep -v '^[[:space:]]*#' "$DRIVER")"
same "it never unmounts" "$(grep -cE 'umount|unmount|diskutil' <<< "$DRIVER_BODY")" "0"

# No music_mount in local.conf: every smbfs mount counts.
prepare mc1
expect "launch" 0 -- launch mc1 --trials smoke
output_has "the launch lists the mounts" "music share mounts: /Volumes/fakemusic,/Volumes/fakemusic-1,/Volumes/fakephotos"
no_host_in mc1
expect "wait" 0 -- wait mc1 --timeout 30
same "the census before: points and share paths" "$(cat "$ROOT/out/mc1/mounts-before.txt")" \
    "$(printf '/Volumes/fakemusic\t/music\n/Volumes/fakemusic-1\t/Music\n/Volumes/fakephotos\t/photos')"
same "with no music_mount, the filter is every smbfs mount (BC-F)" "$(cat "$ROOT/out/mc1/mounts-filter.txt")" "*"
same "nothing new: same" "$(cat "$ROOT/out/mc1/mounts.status")" "same"
same "the launch log has both" "$(grep -E '^mounts_(before|after) ' "$ROOT/out/mc1/launch.log")" \
    "$(printf 'mounts_before /Volumes/fakemusic,/Volumes/fakemusic-1,/Volumes/fakephotos\nmounts_after same')"
if grep -q "mounts=" <<< "$OUTPUT"; then bad "nothing new, and wait printed a mounts line"; else ok; fi
no_host_in mc1

# music_mount names the share: its two mounts count, under either host name, and the other share doesn't.
mkdir -p "$ROOT"
printf 'music_mount=/Volumes/fakemusic/\n' > "$ROOT/local.conf"
prepare mc2
printf '%s\n' '//probeuser@PROBEHOST.local/music on /Volumes/fakemusic-2 (smbfs, nodev, nosuid, mounted by probeuser)' \
    '//probeuser@nas-other/scans on /Volumes/fakescans (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/app_add_mount"
expect "launch" 0 -- launch mc2 --trials smoke
output_has "only the music share" "music share mounts: /Volumes/fakemusic,/Volumes/fakemusic-1"
same "the filter kept for wait: the share's path (BC-F)" "$(cat "$ROOT/out/mc2/mounts-filter.txt")" "/music"
expect "a new mount fails nothing" 0 -- wait mc2 --timeout 30
output_has "wait flags the new one" "mounts=new:/Volumes/fakemusic-2"
if grep -q "fakescans" <<< "$OUTPUT"; then bad "another share's new mount was flagged"; else ok; fi
same "the status names it" "$(cat "$ROOT/out/mc2/mounts.status")" "new:/Volumes/fakemusic-2"
same "the census after has it" "$(cut -f1 "$ROOT/out/mc2/mounts-after.txt" | tr '\n' ' ')" \
    "/Volumes/fakemusic /Volumes/fakemusic-1 /Volumes/fakemusic-2 "
grep -q '/Volumes/fakemusic-2' "$FAKE/mount_smb" && ok || bad "the new mount isn't in the table any more: something unmounted it"
no_host_in mc2
expect "prefs-diff" 0 -- prefs-diff mc2
expect "manifest-diff" 0 -- manifest-diff mc2
clear_flags

# The share wasn't mounted at the launch, and the launch mounted it: every smbfs mount counted before, the share's after.
printf '%s\n' '//probeuser@nas-other/photos on /Volumes/fakephotos (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/mount_smb"
printf '%s\n' '//probeuser@probehost.local/music on /Volumes/fakemusic (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/app_add_mount"
prepare mc3
expect "launch" 0 -- launch mc3 --trials smoke
output_has "with the share away, every smbfs mount" "music share mounts: /Volumes/fakephotos"
expect "wait" 0 -- wait mc3 --timeout 30
same "mounted by the launch: new" "$(cat "$ROOT/out/mc3/mounts.status")" "new:/Volumes/fakemusic"
no_host_in mc3
clear_flags

# A hang: the census after comes after the kill.
prepare mc4
echo hang > "$FAKE/app_mode"
expect "launch" 0 -- launch mc4
printf '%s\n' '//probeuser@10.9.8.7/music on /Volumes/fakemusic-3 (smbfs, nodev, nosuid, mounted by probeuser)' >> "$FAKE/mount_smb"
expect "wait times out" 2 -- wait mc4 --timeout 2
output_has "and flags it" "mounts=new:/Volumes/fakemusic-3"
same "the status is written" "$(cat "$ROOT/out/mc4/mounts.status")" "new:/Volumes/fakemusic-3"
clear_flags

# mount(8) failing before the launch fails nothing, and the census after says unknown.
prepare mc5
touch "$FAKE/mount_fail"
expect "a census that can't be taken: the launch still goes" 0 -- launch mc5 --trials smoke
output_has "says so" "no mount census before the launch"
absent "and writes no census" "$ROOT/out/mc5/mounts-before.txt"
rm -f "$FAKE/mount_fail"
expect "wait" 0 -- wait mc5 --timeout 30
same "unknown" "$(cat "$ROOT/out/mc5/mounts.status")" "unknown"
output_has "printed" "mounts=unknown"
clear_flags

# The music share's mount at music_mount goes during the launch, another share there all along (BC-F): the census after
# goes by the filter the census before picked, the music share's, so the other share isn't a new mount of it.
printf '%s\n' '//probeuser@probehost.local/music on /Volumes/fakemusic (smbfs, nodev, nosuid, mounted by probeuser)' \
    '//probeuser@nas-other/photos on /Volumes/fakephotos (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/mount_smb"
printf '%s\n' '/Volumes/fakemusic (smbfs' > "$FAKE/app_drop_mount"
prepare mc6
expect "launch" 0 -- launch mc6 --trials smoke
output_has "the music share's mount" "music share mounts: /Volumes/fakemusic"
expect "wait" 0 -- wait mc6 --timeout 30
same "one filter for the launch: nothing new" "$(cat "$ROOT/out/mc6/mounts.status")" "same"
if grep -q "mounts=new" <<< "$OUTPUT"; then bad "the other share read as a new mount of the music share"; else ok; fi
same "the census after, by the music share's filter" "$(cat "$ROOT/out/mc6/mounts-after.txt")" ""
no_host_in mc6
clear_flags
rm -f "$ROOT/local.conf" "$FAKE/mount_smb"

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
expect "--fault-exit doesn't take a crash with no fault exit" 2 -- wait l12 --timeout 30 --fault-exit
output_has "says so" "before its plan finished"
clear_flags
# P9-9: the shell trial's step faults note # fault_exit and exit there with 70. Only --fault-exit takes that, and with it a
# plan that finished means the fault never fired.
prepare l12f
echo fault_exit > "$FAKE/app_mode"
expect "launch" 0 -- launch l12f
expect "a fault exit without --fault-exit fails as a crash" 2 -- wait l12f --timeout 30
output_has "says so" "before its plan finished"
expect "--fault-exit takes it (P9-9)" 0 -- wait l12f --timeout 30 --fault-exit
output_has "says so" "ended at its plan's fault exit, as a crash there would"
clear_flags
prepare l12g
expect "launch" 0 -- launch l12g --trials smoke
expect "--fault-exit with the plan finished: the fault never fired" 2 -- wait l12g --timeout 30 --fault-exit
output_has "says so" "the fault never fired"
clear_flags

section "--direct"
prepare l13
expect "launch --direct" 0 -- launch l13 --direct
PID="$(cat "$ROOT/out/l13/launch.pid")"
exists "the fake app got the plan" "$ROOT/out/l13/events-$PID.tsv"
same "--direct gave it the run copy as HOME" "$(sed -n 's/^# smoke.*home=//p' "$ROOT/out/l13/events-$PID.tsv")" "$ROOT/run"
expect "wait" 0 -- wait l13 --timeout 30
clear_flags

section "prepare-run"
RUN_DB="$ROOT/run/Library/foobar2000-v2/config.sqlite"
config_int() { /usr/bin/sqlite3 -readonly "$RUN_DB" "SELECT value FROM configInts WHERE name='core.activePlaylistIndex';"; }
config_string() { /usr/bin/sqlite3 -readonly "$RUN_DB" "SELECT value FROM configStrings WHERE name='foo_simplaylist_mac.scroll_anchor.$1';"; }
GUID_10K="AAAAAAAA-0000-0000-0000-000000000000"
GUID_50K="AAAAAAAA-0000-0000-0000-000000000001"

expect "reset" 0 -- reset
expect "sets the active playlist and anchors" 0 -- prepare-run --active 5 --anchor "$GUID_10K" 8000 0.0 --anchor "$GUID_50K" 40000 1.5
same "active" "$(config_int)" "5"
same "anchor" "$(config_string "g.$GUID_10K")" '{"index":8000,"offset":0.0}'
same "another anchor" "$(config_string "g.$GUID_50K")" '{"index":40000,"offset":1.5}'
expect "replaces an anchor and removes one" 0 -- prepare-run --anchor "$GUID_10K" 2249 0.0 --no-anchor "$GUID_50K"
same "replaced, not doubled" "$(/usr/bin/sqlite3 -readonly "$RUN_DB" "SELECT count(*) FROM configStrings WHERE name LIKE '%$GUID_10K';")" "1"
same "replaced" "$(config_string "g.$GUID_10K")" '{"index":2249,"offset":0.0}'
same "removed" "$(config_string "g.$GUID_50K")" ""
expect "a GUID in lower case makes the panel's key" 0 -- prepare-run --anchor "aaaaaaaa-0000-0000-0000-00000000000a" 1 0.0
same "upper case" "$(config_string "g.AAAAAAAA-0000-0000-0000-00000000000A")" '{"index":1,"offset":0.0}'
expect "and comes off the same way" 0 -- prepare-run --no-anchor "aaaaaaaa-0000-0000-0000-00000000000a"
same "gone" "$(config_string "g.AAAAAAAA-0000-0000-0000-00000000000A")" ""
expect "a v1 row, under the name" 0 -- prepare-run --v1-anchor probe_10k 7 0.5
same "v1" "$(config_string probe_10k)" '{"index":7,"offset":0.5}'
same "the new row stays out of it" "$(config_string "g.$GUID_10K")" '{"index":2249,"offset":0.0}'
expect "a v1 row off" 0 -- prepare-run --no-v1-anchor probe_10k
same "v1 gone" "$(config_string probe_10k)" ""
same "the new row still there" "$(config_string "g.$GUID_10K")" '{"index":2249,"offset":0.0}'
same "the active playlist stays" "$(config_int)" "5"
absent "no journal left" "$RUN_DB-journal"

BASE_DB="$ROOT/base/Library/foobar2000-v2/config.sqlite"
BASE_SUM="$(shasum "$BASE_DB")"
config_count() { /usr/bin/sqlite3 -readonly "$RUN_DB" "SELECT count(*) FROM $1 WHERE name LIKE '$2';"; }
same "a run copy starts with the host's rows" "$(config_count configBlobs 'mac.volume.%.bookmark')" "2"
same "and the library's watched folders" "$([ -f "$(dirname "$RUN_DB")/library-v2.0/folders" ] && echo there)" "there"
expect "the volume bookmarks come out" 0 -- prepare-run --no-volume-bookmarks
output_has "how many" "volume bookmarks taken out: 2"
absent "the library's watched folders go too" "$(dirname "$RUN_DB")/library-v2.0/folders"
same "base keeps its own" "$([ -f "$ROOT/base/Library/foobar2000-v2/library-v2.0/folders" ] && echo there)" "there"
same "none left" "$(config_count configBlobs 'mac.volume.%.bookmark')" "0"
same "other blobs stay" "$(config_count configBlobs 'cfg_var.%')" "1"
same "the original paths stay" "$(config_count configStrings 'mac.volume.%.originalPath')" "1"
same "the active playlist stays through it" "$(config_int)" "5"
RUN_LAYOUT="$ROOT/run/Library/foobar2000-v2/simplaylist_layout"
mkdir -p "$RUN_LAYOUT/art"
echo cover > "$RUN_LAYOUT/art/a.art"
echo layout > "$RUN_LAYOUT/a.json"
expect "the art store comes out" 0 -- prepare-run --no-art-store
absent "gone" "$RUN_LAYOUT/art"
exists "and the layouts stay" "$RUN_LAYOUT/a.json"
expect "with none there" 0 -- prepare-run --no-art-store
expect "as part of a seed" 0 -- prepare-run --active 3 --no-art-store
same "the seed took" "$(config_int)" "3"
mkdir -p "$RUN_LAYOUT/art" "$RUN_LAYOUT/art.trash.1.2"
echo cover > "$RUN_LAYOUT/art/a.art"
echo cover > "$RUN_LAYOUT/art.trash.1.2/a.art"
echo layout > "$RUN_LAYOUT/b.json"
expect "the layouts come out" 0 -- prepare-run --no-layouts
output_has "how many" "layout files taken out: 2"
absent "gone" "$RUN_LAYOUT/a.json"
absent "both" "$RUN_LAYOUT/b.json"
exists "the art store stays" "$RUN_LAYOUT/art/a.art"
exists "and what a clear left" "$RUN_LAYOUT/art.trash.1.2/a.art"
expect "with none there" 0 -- prepare-run --no-layouts
output_has "none this time" "layout files taken out: 0"
/bin/rm -rf "$RUN_LAYOUT"
expect "or no folder at all" 0 -- prepare-run --no-layouts
expect "and as part of a seed" 0 -- prepare-run --active 3 --anchor "$GUID_10K" 1 0.0 --no-layouts
same "the seed took" "$(config_int)" "3"
expect "the active playlist again" 0 -- prepare-run --active 5
expect "again, for the next launch on a copy" 0 -- prepare-run --no-volume-bookmarks
output_has "none this time" "volume bookmarks taken out: 0"
expect "as part of a seed" 0 -- prepare-run --active 3 --anchor "$GUID_10K" 1 0.0 --no-volume-bookmarks
same "the seed took" "$(config_int)" "3"
same "base keeps its rows" "$(shasum "$BASE_DB")" "$BASE_SUM"
cp -p "$BASE_DB" "$FAKE/base-config.saved"
/usr/bin/sqlite3 "$BASE_DB" "DELETE FROM configBlobs WHERE name LIKE 'mac.volume.%';"
expect "base with no rows: a cut would change nothing" 2 -- prepare-run --no-volume-bookmarks
output_has "says so" "base has no volume bookmark rows"
/bin/cp -p "$FAKE/base-config.saved" "$BASE_DB"
expect "the run copy, for what follows" 0 -- prepare-run --active 5 --anchor "$GUID_10K" 2249 0.0

# L4 (Z1): --unanswered takes the welcome sheet's answer out of the run copy alone, in every config table that has it.
WELCOME="foo_simplaylist_mac.welcome_seen"
welcome_rows() { /usr/bin/sqlite3 -readonly "$1" "SELECT (SELECT count(*) FROM configInts WHERE name='$WELCOME') + (SELECT count(*) FROM configStrings WHERE name='$WELCOME');"; }
cp -p "$BASE_DB" "$FAKE/base-config.saved"
/usr/bin/sqlite3 "$BASE_DB" "INSERT INTO configInts VALUES ('$WELCOME', 1);"
BASE_SUM="$(shasum "$BASE_DB")"
/usr/bin/sqlite3 "$RUN_DB" "INSERT INTO configInts VALUES ('$WELCOME', 1); INSERT INTO configStrings VALUES ('$WELCOME', '1');
    INSERT INTO configInts VALUES ('foo_simplaylist_mac.welcome_seen_not', 1);"
same "the sheet answered in the run copy, in two tables" "$(welcome_rows "$RUN_DB")" "2"
expect "unanswered" 0 -- prepare-run --unanswered
output_has "says how many" "welcome_seen taken out: 2 rows, so the welcome sheet is unanswered in the run copy"
same "gone from both tables" "$(welcome_rows "$RUN_DB")" "0"
same "a key that only starts the same stays" "$(config_count configInts 'foo_simplaylist_mac.welcome_seen_not')" "1"
same "the rest as it was" "$(config_int) $(config_string "g.$GUID_10K")" '5 {"index":2249,"offset":0.0}'
same "base keeps its answer" "$(shasum "$BASE_DB")" "$BASE_SUM"
absent "no journal left" "$RUN_DB-journal"
expect "with none there" 0 -- prepare-run --unanswered
output_has "says none" "welcome_seen taken out: 0 rows"
/usr/bin/sqlite3 "$RUN_DB" "INSERT INTO configInts VALUES ('$WELCOME', 1);"
expect "as part of a seed" 0 -- prepare-run --active 4 --unanswered
same "the seed took, the answer gone" "$(config_int) $(welcome_rows "$RUN_DB")" "4 0"
cp -p "$RUN_DB" "$FAKE/run-config.saved"
/usr/bin/sqlite3 "$RUN_DB" "DROP TABLE configInts; DROP TABLE configStrings; DROP TABLE configBlobs;"
expect "a config.sqlite with none of the host's config tables" 2 -- prepare-run --unanswered
output_has "says so" "none of the host's config tables"
/bin/cp -p "$FAKE/run-config.saved" "$RUN_DB"
/usr/bin/sqlite3 "$RUN_DB" "DELETE FROM configInts WHERE name = 'foo_simplaylist_mac.welcome_seen_not';"
/bin/cp -p "$FAKE/base-config.saved" "$BASE_DB"
BASE_SUM="$(shasum "$BASE_DB")"
expect "the run copy, for what follows, again" 0 -- prepare-run --active 5

# P9-1 (N16): --seed-browsing and --seed-legacy-browsing write Browsing's switch and its old key into the run copy alone.
seed_of() { /usr/bin/sqlite3 -readonly "$1" "SELECT group_concat(name || '=' || value, ' ') FROM (SELECT name, value FROM configInts WHERE name LIKE 'jl.browsing.%' ORDER BY name);"; }
BASE_SUM="$(shasum "$BASE_DB")"
expect "the switch seeded" 0 -- prepare-run --seed-browsing 1
output_has "says so" "jl.browsing.enabled seeded: 1 in configInts, read back"
same "the run copy holds it" "$(seed_of "$RUN_DB")" "jl.browsing.enabled=1"
expect "seeded again, to 7" 0 -- prepare-run --seed-browsing 7
same "one row, the new value" "$(seed_of "$RUN_DB")" "jl.browsing.enabled=7"
expect "the old key beside it, with a seed" 0 -- prepare-run --active 4 --seed-legacy-browsing 1
output_has "says so" "jl.browsing.mode seeded: 1 in configInts, read back"
same "both, and the seed" "$(seed_of "$RUN_DB") $(config_int)" "jl.browsing.enabled=7 jl.browsing.mode=1 4"
expect "both at once" 0 -- prepare-run --seed-browsing 0 --seed-legacy-browsing 0
same "both written" "$(seed_of "$RUN_DB")" "jl.browsing.enabled=0 jl.browsing.mode=0"
same "base untouched" "$(shasum "$BASE_DB")" "$BASE_SUM"
absent "no journal left" "$RUN_DB-journal"
BEFORE="$(shasum "$RUN_DB")"
expect "a seed that isn't a whole number" 1 -- prepare-run --seed-browsing 1.5
output_has "says so" "--seed-browsing takes a whole number from -9 to 9999: '1.5'"
expect "nor SQL" 1 -- prepare-run --seed-legacy-browsing "1); DROP TABLE configInts; --"
expect "nor nothing" 1 -- prepare-run --seed-browsing
expect "one --seed-browsing" 1 -- prepare-run --seed-browsing 1 --seed-browsing 0
expect "one --seed-legacy-browsing" 1 -- prepare-run --seed-legacy-browsing 1 --seed-legacy-browsing 0
same "the refused seeds changed nothing" "$(shasum "$RUN_DB")" "$BEFORE"
/usr/bin/sqlite3 "$RUN_DB" "DELETE FROM configInts WHERE name LIKE 'jl.browsing.%';"
expect "the run copy, for what follows, once more" 0 -- prepare-run --active 5

BEFORE="$(shasum "$RUN_DB")"
expect "nothing to do" 1 -- prepare-run
expect "an unknown option" 1 -- prepare-run --nope
expect "an index that isn't a count" 1 -- prepare-run --active "1; DROP TABLE configInts"
expect "a key that isn't a key" 1 -- prepare-run --v1-anchor "a'b" 1 0.0
expect "a key with a path" 1 -- prepare-run --no-v1-anchor "../x"
expect "a name where a GUID goes" 1 -- prepare-run --anchor probe_10k 1 0.0
expect "a name where a GUID goes, to remove" 1 -- prepare-run --no-anchor probe_10k
expect "a GUID with SQL in it" 1 -- prepare-run --no-anchor "AAAAAAAA-0000-0000-0000-00000000000'"
expect "an offset that isn't one" 1 -- prepare-run --anchor "$GUID_10K" 1 "0.0,1"
expect "an incomplete anchor" 1 -- prepare-run --anchor "$GUID_10K" 1
: > "$ROOT/run/Library/foobar2000-v2/running"
echo "$$" > "$FAKE/run_holder"
expect "the run copy in use" 1 -- prepare-run --active 1
output_has "held" "holds the run copy's lock"
expect "the run copy in use, for a cut" 1 -- prepare-run --no-volume-bookmarks
expect "the run copy in use, unanswered" 1 -- prepare-run --unanswered
clear_flags
same "the refused edits changed nothing" "$(shasum "$RUN_DB")" "$BEFORE"

/usr/bin/sqlite3 "$RUN_DB" "DELETE FROM configInts;"
expect "a host table without the key the design names" 2 -- prepare-run --active 1
output_has "no row" "core.activePlaylistIndex reads"
/usr/bin/sqlite3 "$RUN_DB" "DROP TABLE configStrings;"
expect "without the table the design names" 2 -- prepare-run --no-anchor "$GUID_10K"
output_has "no table" "the edit"
/usr/bin/sqlite3 "$RUN_DB" "DROP TABLE configBlobs;"
expect "without the blob table" 2 -- prepare-run --no-volume-bookmarks
output_has "no blob table" "the edit failed"

reset_outside
expect "refuses a run copy outside the root" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- prepare-run --active 1
output_has "outside" "outside"
expect "refuses a cut of a run copy outside the root" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- prepare-run --no-volume-bookmarks
expect "and taking the answer out of one" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- prepare-run --unanswered
canary_check "prepare-run"

section "prepare-run: a shell run copy"
LAYOUTS="$(dirname "$DRIVER")/layouts"
RP="$ROOT/run/Library/foobar2000-v2"
SHELL_SRC="$DAILY/user-components/foo_jl_shell"
SHELL_BIN="$SHELL_SRC/foo_jl_shell.component/Contents/MacOS/foo_jl_shell"
SHELL_RUN="$RP/user-components/foo_jl_shell"
EXTRA="$ROOT/run/.extra_components"
BASE_LAYOUT="$ROOT/base/Library/foobar2000-v2/UI-Layout.txt"
BASE_LAYOUT_SUM="$(shasum < "$BASE_LAYOUT")"
SHELL_LINE="foo_jl_shell version=0.1.3 sha256=$(shasum -a 256 "$SHELL_BIN" | awk '{ print $1 }') bytes=$(stat -f %z "$SHELL_BIN")"
same_file() { if /usr/bin/cmp -s "$2" "$3"; then ok; else bad "$1: $3 isn't $2"; fi; }
quarantined() { xattr "$1" 2>/dev/null | grep -c '^com.apple.quarantine$'; }

for name in shell-tabs shell-typed shell-chrome; do
    exists "the template $name" "$LAYOUTS/$name.txt"
done
# P9-9's shell-trial-edited.txt is the shell trial's edit, one JL Shell line written over the switch's, not a panels layout;
# U3-1 P3's search-shell.txt is the search flow's shell launch, jl_search as the shell's first page, a playlist the other.
same "only the tabs template, the shell trial's edit and the search flow's name the shell" \
    "$(grep -l jl_shell "$LAYOUTS"/*.txt | xargs -n1 basename | tr '\n' ' ')" "search-shell.txt shell-tabs.txt shell-trial-edited.txt "
same "each panels shell template is stacked: one splitter, two panels" \
    "$(for f in "$LAYOUTS"/shell-tabs.txt "$LAYOUTS"/shell-typed.txt "$LAYOUTS"/shell-chrome.txt; do printf '%s %s\n' "$(grep -c '^splitter horizontal' "$f")" "$(grep -c '^ [^ ]' "$f")"; done | sort -u)" "1 2"
# W2's bound templates: placeholders for the fixtures' GUIDs, and never a GUID or a name.
for name in bound-pair bound-mixed bound-one; do
    exists "the template $name" "$LAYOUTS/$name.txt"
    same "$name names the 10k fixture by its placeholder" "$(grep -c 'jl_bind=guid:{@F10K@}' "$LAYOUTS/$name.txt")" "1"
done
same "no GUID in any template" "$(cat "$LAYOUTS"/*.txt | grep -cE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-')" "0"
same "the pair side by side, two panels, each bound" \
    "$(grep -c '^splitter vertical' "$LAYOUTS/bound-pair.txt") $(grep -c '^ simplaylist jl_bind=guid:{@F[15]0K@}$' "$LAYOUTS/bound-pair.txt")" "1 2"
same "the mixed one: a plain panel beside a bound one" \
    "$(grep -c '^splitter vertical' "$LAYOUTS/bound-mixed.txt") $(grep -c '^ simplaylist$' "$LAYOUTS/bound-mixed.txt")" "1 1"
same "one panel in bound-one" "$(grep -c '^ [^ ]' "$LAYOUTS/bound-one.txt")" "1"
# S6's: the status trial's panel rule, side by side: a chrome-none panel and one bound to each fixture, by placeholder.
same "status-panels: one splitter, a chrome-none panel, one bound to each fixture" \
    "$(grep -c '^splitter vertical' "$LAYOUTS/status-panels.txt") $(grep -c '^ simplaylist jl_chrome=none$' "$LAYOUTS/status-panels.txt") $(grep -c '^ simplaylist jl_bind=guid:{@F[15]0K@}$' "$LAYOUTS/status-panels.txt") $(grep -c '^ [^ ]' "$LAYOUTS/status-panels.txt")" "1 1 2 3"

expect "reset" 0 -- reset
absent "a fresh run copy has no shell" "$SHELL_RUN"
absent "nor a record of one" "$EXTRA"
expect "shell-tabs with no shell in the run copy" 1 -- prepare-run --layout "$LAYOUTS/shell-tabs.txt"
output_has "says what to add" "add it with --add-component foo_jl_shell"
same_file "and the layout is base's" "$BASE_LAYOUT" "$RP/UI-Layout.txt"

# What the orchestrator runs (p5-design.md section 4), on the fake tree. The install's own attribute stays on the daily
# file, and the copy goes without it.
xattr -w com.apple.quarantine "0081;00000000;selftest;" "$SHELL_BIN"
expect "the shell and shell-tabs" 0 -- prepare-run --add-component foo_jl_shell --layout "$LAYOUTS/shell-tabs.txt" --no-art-store
output_has "prints the build" "component added: $SHELL_LINE"
output_has "and the layout" "layout written: shell-tabs.txt"
same "records the build" "$(cat "$EXTRA")" "$SHELL_LINE"
exists "the shell is in the run copy" "$SHELL_RUN/foo_jl_shell.component/Contents/MacOS/foo_jl_shell"
same "its link came as a link" "$(readlink "$SHELL_RUN/foo_jl_shell.component/Contents/Resources/current")" "../MacOS"
same "the copy has no quarantine" "$(quarantined "$SHELL_RUN/foo_jl_shell.component/Contents/MacOS/foo_jl_shell")" "0"
same "the daily file keeps its own" "$(quarantined "$SHELL_BIN")" "1"
same_file "the layout is the template" "$LAYOUTS/shell-tabs.txt" "$RP/UI-Layout.txt"
absent "nothing left beside it" "$RP/UI-Layout.txt.new"
same "base keeps its layout" "$(shasum < "$BASE_LAYOUT")" "$BASE_LAYOUT_SUM"
absent "base never gets the shell" "$ROOT/base/Library/foobar2000-v2/user-components/foo_jl_shell"
same "the daily files are unchanged" "$(daily_fingerprint)" "$FINGERPRINT"

expect "with the shell there, a layout naming it alone" 0 -- prepare-run --layout "$LAYOUTS/shell-tabs.txt"
expect "the shell again" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "in the run copy already"
same "one record still" "$(cat "$EXTRA")" "$SHELL_LINE"
expect "reclone keeps both" 0 -- reclone
exists "the shell" "$SHELL_RUN/foo_jl_shell.component/Contents/MacOS/foo_jl_shell"
same "and its record" "$(cat "$EXTRA")" "$SHELL_LINE"
expect "a plain reset drops both" 0 -- reset
absent "the shell" "$SHELL_RUN"
absent "its record" "$EXTRA"
same_file "and the layout is base's again" "$BASE_LAYOUT" "$RP/UI-Layout.txt"
expect "the shell alone" 0 -- prepare-run --add-component foo_jl_shell
same "records it" "$(cat "$EXTRA")" "$SHELL_LINE"
expect "reset" 0 -- reset
for name in shell-typed shell-chrome; do
    expect "$name, no shell needed" 0 -- prepare-run --layout "$LAYOUTS/$name.txt"
    same_file "$name is the run copy's layout" "$LAYOUTS/$name.txt" "$RP/UI-Layout.txt"
done
absent "and no shell came with them" "$SHELL_RUN"
LIMIT="$FAKE/layout-limit.txt"
{ printf 'splitter horizontal style=thin\n simplaylist\n'; head -c $((65536 - 44)) /dev/zero | tr '\0' ' '; } > "$LIMIT"
same "a layout at the limit" "$(stat -f %z "$LIMIT")" "65536"
expect "is written" 0 -- prepare-run --layout "$LIMIT"
same_file "whole" "$LIMIT" "$RP/UI-Layout.txt"

# Refused, and nothing changes.
RUN_SUMS="$(sums_of "$ROOT/run")"
/bin/cp "$LIMIT" "$FAKE/layout-over.txt"
printf ' ' >> "$FAKE/layout-over.txt"
expect "a layout over 64 KiB" 1 -- prepare-run --layout "$FAKE/layout-over.txt"
output_has "says by how much" "65537 bytes, over 65536"
: > "$FAKE/layout-empty.txt"
expect "an empty layout" 1 -- prepare-run --layout "$FAKE/layout-empty.txt"
expect "no file" 1 -- prepare-run --layout "$FAKE/nowhere.txt"
expect "a folder" 1 -- prepare-run --layout "$LAYOUTS"
ln -s "$LAYOUTS/shell-typed.txt" "$FAKE/layout-link.txt"
expect "a symlink to a layout" 1 -- prepare-run --layout "$FAKE/layout-link.txt"
expect "--layout with nothing after it" 1 -- prepare-run --layout
expect "two layouts" 1 -- prepare-run --layout "$LAYOUTS/shell-typed.txt" --layout "$LAYOUTS/shell-chrome.txt"
output_has "says so" "one --layout"
printf 'splitter horizontal style=thin\n simplaylist\n foo_plorg\n' > "$FAKE/layout-excluded.txt"
expect "a panel base takes out" 1 -- prepare-run --layout "$FAKE/layout-excluded.txt"
output_has "says so" "names a panel base takes out"
printf 'splitter horizontal style=thin\n simplaylist\n jl_shell mode=tabs pages=simplaylist,tidal-browser\n' > "$FAKE/layout-excluded-page.txt"
expect "one as a shell's page, with the shell coming" 1 -- prepare-run --add-component foo_jl_shell --layout "$FAKE/layout-excluded-page.txt"
expect "shell-tabs with no shell" 1 -- prepare-run --layout "$LAYOUTS/shell-tabs.txt"
expect "--add-component with nothing after it" 1 -- prepare-run --add-component
expect "a component not on the list" 1 -- prepare-run --add-component foo_jl_plorg
output_has "says which" "takes only: foo_jl_shell"
expect "one base has" 1 -- prepare-run --add-component foo_jl_album_art
expect "a path" 1 -- prepare-run --add-component ../foo_jl_shell
expect "the shell twice in one call" 1 -- prepare-run --add-component foo_jl_shell --add-component foo_jl_shell
output_has "says so" "foo_jl_shell twice"
: > "$RP/running"
echo "$$" > "$FAKE/run_holder"
expect "the run copy in use, for the shell" 1 -- prepare-run --add-component foo_jl_shell
output_has "held" "holds the run copy's lock"
expect "the run copy in use, for a layout" 1 -- prepare-run --layout "$LAYOUTS/shell-typed.txt"
clear_flags
rm -f "$RP/running"

mv "$SHELL_SRC" "$FAKE/shell-aside"
expect "the shell not installed" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "not installed in the daily profile"
mv "$FAKE/shell-aside" "$SHELL_SRC"
mv "$SHELL_SRC" "$FAKE/shell-aside"
ln -s "$FAKE/shell-aside" "$SHELL_SRC"
expect "the daily shell folder a symlink" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "not installed in the daily profile, or not a plain folder"
absent "nothing came of it" "$SHELL_RUN"
rm "$SHELL_SRC"
mv "$FAKE/shell-aside" "$SHELL_SRC"
mv "$SHELL_SRC/foo_jl_shell.component/Contents/Info.plist" "$FAKE/Info.plist.aside"
expect "a bundle with no Info.plist" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "no foo_jl_shell.component with an Info.plist"
mv "$FAKE/Info.plist.aside" "$SHELL_SRC/foo_jl_shell.component/Contents/Info.plist"
ln -s "$OUTSIDE" "$SHELL_SRC/foo_jl_shell.component/Contents/out"
expect "a link out of the component" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "absolute symlink"
rm "$SHELL_SRC/foo_jl_shell.component/Contents/out"
mv "$SHELL_BIN" "$FAKE/shell-bin.aside"
expect "no binary: the copy goes again" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "foo_jl_shell has no binary"
absent "the copy is gone" "$SHELL_RUN"
mv "$FAKE/shell-bin.aside" "$SHELL_BIN"
# The bundle's Info.plist read from the copy, each refusal taking the copy out again. The daily file goes aside and comes
# back as it was, its time included.
SHELL_PLIST="$SHELL_SRC/foo_jl_shell.component/Contents/Info.plist"
mv "$SHELL_PLIST" "$FAKE/Info.plist.aside"
/bin/cp "$FAKE/Info.plist.aside" "$SHELL_PLIST"
plutil -remove CFBundleShortVersionString "$SHELL_PLIST"
expect "an Info.plist with no version: the copy goes again" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "foo_jl_shell's Info.plist has no version"
absent "the copy is gone" "$SHELL_RUN"
/bin/cp "$FAKE/Info.plist.aside" "$SHELL_PLIST"
plutil -remove CFBundleExecutable "$SHELL_PLIST"
expect "an Info.plist naming no binary: the copy goes again" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "foo_jl_shell's Info.plist names no binary"
absent "the copy is gone" "$SHELL_RUN"
mv "$FAKE/Info.plist.aside" "$SHELL_PLIST"
/bin/cp -p "$SHELL_BIN" "$FAKE/shell-bin.ref"
echo touch_shell > "$FAKE/cp_mode"
expect "a file of it changing during the copy" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "changed during the copy"
absent "the copy is gone" "$SHELL_RUN"
touch -r "$FAKE/shell-bin.ref" "$SHELL_BIN"
echo alter_copy > "$FAKE/cp_mode"
expect "a copy that doesn't match" 1 -- prepare-run --add-component foo_jl_shell
output_has "says so" "doesn't match the daily files"
absent "the copy is gone" "$SHELL_RUN"
echo fail > "$FAKE/cp_mode"
expect "cp -c failing" 1 -- prepare-run --add-component foo_jl_shell --layout "$LAYOUTS/shell-tabs.txt"
output_has "says so" "cp -c failed"
absent "nothing of it is left" "$SHELL_RUN"
clear_flags
same "the refused ones changed nothing in the run copy" "$(sums_of "$ROOT/run")" "$RUN_SUMS"
absent "and recorded nothing" "$EXTRA"
same "the daily files are unchanged" "$(daily_fingerprint)" "$FINGERPRINT"
xattr -d com.apple.quarantine "$SHELL_BIN"

# W2: a bound layout's placeholders need base's fixtures, which this base hasn't got yet (promote-fixtures comes below).
RUN_SUMS="$(sums_of "$ROOT/run")"
expect "a bound layout with no fixtures in base" 1 -- prepare-run --layout "$LAYOUTS/bound-pair.txt"
output_has "says which" "base has no 'probe 10k' fixture"
expect "bound-one, the same" 1 -- prepare-run --layout "$LAYOUTS/bound-one.txt" --no-art-store
printf 'splitter vertical style=thin\n simplaylist\n simplaylist jl_bind=guid:{@SOMEONE@}\n' > "$FAKE/layout-placeholder.txt"
expect "a placeholder this script doesn't fill in" 1 -- prepare-run --layout "$FAKE/layout-placeholder.txt"
output_has "says which" "a placeholder left that this script doesn't fill in: @SOMEONE@"
same "the refused ones changed nothing in the run copy, and left no file" "$(sums_of "$ROOT/run")" "$RUN_SUMS"
absent "no filled-in layout" "$ROOT/run/.layout.txt"

touch "$FAKE/cmp_fail"
expect "a layout that doesn't read back" 2 -- prepare-run --layout "$LAYOUTS/shell-typed.txt"
output_has "says so" "doesn't read back"
clear_flags

reset_outside
expect "a run copy outside the root, for the shell" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- prepare-run --add-component foo_jl_shell
output_has "outside" "outside"
expect "and for a layout" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- prepare-run --layout "$LAYOUTS/shell-typed.txt"
canary_check "prepare-run, a shell run copy"

section "launch --plan-file"
expect "reset" 0 -- reset
prepare p1
cat > "$FAKE/plan-input.json" <<'EOF'
{"sandbox": "/somewhere/else", "out": "/elsewhere", "row": "10k-deep", "trials": [{"kind": "smoke"}]}
EOF
expect "takes the plan" 0 -- launch p1 --plan-file "$FAKE/plan-input.json"
expect "wait" 0 -- wait p1 --timeout 30
same "the sandbox is the run copy, whatever the file says" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["sandbox"])' "$ROOT/out/p1/plan.json")" "$ROOT/run"
same "the out folder too" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["out"])' "$ROOT/out/p1/plan.json")" "$ROOT/out/p1"
same "it keeps the rest" \
    "$(python3 -I -c 'import json, sys; plan = json.load(open(sys.argv[1])); print(plan["row"], plan["then"])' "$ROOT/out/p1/plan.json")" "10k-deep quit"
expect "prefs-diff" 0 -- prefs-diff p1

prepare p2
expect "not with --trials" 1 -- launch p2 --trials smoke --plan-file "$FAKE/plan-input.json"
printf 'not json' > "$FAKE/bad.json"
expect "bad JSON" 1 -- launch p2 --plan-file "$FAKE/bad.json"
output_has "bad JSON" "can't read the plan file"
printf '{"trials": []}' > "$FAKE/empty.json"
expect "no trials" 1 -- launch p2 --plan-file "$FAKE/empty.json"
output_has "no trials" "no trials"
printf '{"trials": [{"label": "x"}]}' > "$FAKE/nokind.json"
expect "a trial without a kind" 1 -- launch p2 --plan-file "$FAKE/nokind.json"
expect "a missing file" 1 -- launch p2 --plan-file "$FAKE/nowhere.json"
absent "a refused plan starts nothing" "$ROOT/out/p2/launch.pid"

section "promote-fixtures"
BASE_LISTS="$ROOT/base/Library/foobar2000-v2/playlists-v2.0"
RUN_LISTS="$ROOT/run/Library/foobar2000-v2/playlists-v2.0"
# As the host writes it: a byte order mark, CRLF, and a GUID and a name per line.
GUID_LINES="$(printf '%s\r\n' \
    "11111111-0000-0000-0000-000000000001:one" "11111111-0000-0000-0000-000000000002:two" \
    "11111111-0000-0000-0000-000000000003:three" "11111111-0000-0000-0000-000000000004:four" \
    "11111111-0000-0000-0000-000000000005:five" "11111111-0000-0000-0000-000000000006:six")"
printf '\xef\xbb\xbf%s\r\n' "$GUID_LINES" > "$BASE_LISTS/index.txt"
FIX_A="AAAAAAAA-0000-0000-0000-000000000000"
FIX_B="AAAAAAAA-0000-0000-0000-000000000001"
add_fixture_files() {
    echo fplite > "$RUN_LISTS/playlist-$FIX_A.fplite"
    echo fplite > "$RUN_LISTS/playlist-$FIX_B.fplite"
    make_db "$RUN_LISTS/playlist-$FIX_A-props.sqlite"
}
BEFORE="$(shasum "$BASE_LISTS/index.txt")"

expect "reset" 0 -- reset
add_fixture_files
expect "no fixtures in the run copy" 1 -- promote-fixtures
output_has "none" "0 of the 2 fixtures"
printf '%s:probe 10k\r\n' "$FIX_A" >> "$RUN_LISTS/index.txt"
expect "one fixture of two" 1 -- promote-fixtures
output_has "one" "1 of the 2 fixtures"
printf '%s:probe 50k\r\n%s:personal\r\n' "$FIX_B" "$FIX_A" >> "$RUN_LISTS/index.txt"
expect "another new playlist" 1 -- promote-fixtures
output_has "another" "not just the fixtures"
if grep -q personal <<< "$OUTPUT"; then bad "the refusal printed a playlist's name"; else ok; fi

expect "reset" 0 -- reset
add_fixture_files
sed -i '' '1d' "$RUN_LISTS/index.txt"
printf '%s:probe 10k\r\n%s:probe 50k\r\n' "$FIX_A" "$FIX_B" >> "$RUN_LISTS/index.txt"
expect "base's playlists changed" 1 -- promote-fixtures
output_has "changed" "aren't base's"
same "the refusals left base's index alone" "$(shasum "$BASE_LISTS/index.txt")" "$BEFORE"
absent "and its playlists" "$BASE_LISTS/playlist-$FIX_A.fplite"

expect "reset" 0 -- reset
add_fixture_files
printf '%s:probe 10k\r\n%s:probe 50k\r\n' "$FIX_A" "$FIX_B" >> "$RUN_LISTS/index.txt"
: > "$ROOT/run/Library/foobar2000-v2/running"
echo "$$" > "$FAKE/run_holder"
expect "the run copy in use" 1 -- promote-fixtures
clear_flags
reset_outside
expect "refuses a base outside the root" 1 "SPL_PROBE_TEST_BASE=$OUTSIDE/canary" -- promote-fixtures
canary_check "promote-fixtures"
expect "moves them" 0 -- promote-fixtures
same "base's index is the run copy's" "$(shasum < "$BASE_LISTS/index.txt")" "$(shasum < "$RUN_LISTS/index.txt")"
exists "the first playlist" "$BASE_LISTS/playlist-$FIX_A.fplite"
exists "the second playlist" "$BASE_LISTS/playlist-$FIX_B.fplite"
exists "the props" "$BASE_LISTS/playlist-$FIX_A-props.sqlite"
absent "no left-over index" "$BASE_LISTS/index.txt.new"
expect "not twice" 1 -- promote-fixtures
output_has "twice" "already has the fixtures"
expect "status says so" 0 -- status
output_has "status" "fixtures in base: yes"
expect "a new run copy has them" 0 -- reset
exists "in the run copy" "$RUN_LISTS/playlist-$FIX_B.fplite"

section "prepare-run: bound layouts (W2)"
LAYOUTS="$(dirname "$DRIVER")/layouts"
RP="$ROOT/run/Library/foobar2000-v2"
filled() { sed -e "s/@F10K@/$FIX_A/g" -e "s/@F50K@/$FIX_B/g" "$1"; }
for name in bound-pair bound-mixed bound-one; do
    TEMPLATE_SUM="$(shasum < "$LAYOUTS/$name.txt")"
    expect "$name" 0 -- prepare-run --layout "$LAYOUTS/$name.txt"
    output_has "$name: filled in" "layout placeholders filled in from base's fixtures: $name.txt"
    output_has "$name: written, by the template's name" "layout written: $name.txt"
    same "$name: the run copy's layout is the template with base's GUIDs" "$(cat "$RP/UI-Layout.txt")" "$(filled "$LAYOUTS/$name.txt")"
    same "$name: no placeholder left in it" "$(grep -c '@' "$RP/UI-Layout.txt")" "0"
    same "$name: the filled-in file under the run root is what went in" "$(shasum < "$ROOT/run/.layout.txt")" "$(shasum < "$RP/UI-Layout.txt")"
    same "$name: the template is as it was" "$(shasum < "$LAYOUTS/$name.txt")" "$TEMPLATE_SUM"
done
same "the pair names both fixtures" "$(grep -c "jl_bind=guid:{$FIX_A}" "$RP/UI-Layout.txt") $(grep -c "jl_bind=guid:{$FIX_B}" "$RP/UI-Layout.txt")" "1 0"
expect "the pair again" 0 -- prepare-run --layout "$LAYOUTS/bound-pair.txt"
same "both fixtures, each once" "$(grep -c "jl_bind=guid:{$FIX_A}" "$RP/UI-Layout.txt") $(grep -c "jl_bind=guid:{$FIX_B}" "$RP/UI-Layout.txt")" "1 1"
# Refused, and nothing changes: a placeholder left over, beside the fixtures' ones, and a layout the GUIDs take over the limit.
RUN_SUMS="$(sums_of "$ROOT/run")"
printf 'splitter vertical style=thin\n simplaylist jl_bind=guid:{@F10K@}\n simplaylist jl_bind=guid:{@F20K@}\n' > "$FAKE/layout-leftover.txt"
expect "a placeholder left beside the fixtures' ones" 1 -- prepare-run --layout "$FAKE/layout-leftover.txt"
output_has "says which" "a placeholder left that this script doesn't fill in: @F20K@"
{ printf 'splitter horizontal style=thin\n simplaylist jl_bind=guid:{@F10K@}\n'; head -c $((65536 - 64)) /dev/zero | tr '\0' ' '; } > "$FAKE/layout-bound-limit.txt"
expect "a layout the GUIDs take over the limit" 1 -- prepare-run --layout "$FAKE/layout-bound-limit.txt"
output_has "says so" "over 65536"
same "the refused ones changed nothing in the run copy" "$(sums_of "$ROOT/run")" "$RUN_SUMS"
same "and the layout is the pair's still" "$(cat "$RP/UI-Layout.txt")" "$(filled "$LAYOUTS/bound-pair.txt")"
expect "a plain layout after a bound one" 0 -- prepare-run --layout "$LAYOUTS/shell-typed.txt"
if /usr/bin/cmp -s "$LAYOUTS/shell-typed.txt" "$RP/UI-Layout.txt"; then ok; else bad "the plain layout isn't the template"; fi
if grep -q 'placeholders filled in' <<< "$OUTPUT"; then bad "a plain layout has nothing to fill in"; else ok; fi
expect "reset" 0 -- reset
absent "a reset takes the filled-in file" "$ROOT/run/.layout.txt"

section "census"
# What the copy has now: base's six playlists and the two fixtures, FIX_A with a props file of one table. The first user
# playlist gets one as the host writes it: a property and the focus marker.
USER_1="11111111-0000-0000-0000-000000000001"
USER_PROPS="$RUN_LISTS/playlist-$USER_1-props.sqlite"
/usr/bin/sqlite3 "$USER_PROPS" "PRAGMA journal_mode=DELETE;
    CREATE TABLE props (key TEXT UNIQUE PRIMARY KEY NOT NULL, data BLOB);
    CREATE TABLE markers (key TEXT UNIQUE PRIMARY KEY NOT NULL, value INTEGER NOT NULL);
    INSERT INTO props VALUES ('{DDDDDDDD-0000-0000-0000-000000000002}', x'0102');
    INSERT INTO markers VALUES ('focus', 3);" > /dev/null
run_files() { (cd "$ROOT/run" && find . -print0 | xargs -0 stat -f '%Fm %z %N' | sort; find . -type f -print0 | xargs -0 shasum | sort -k2); }
# census_launch <name>: a launch that has ended, as census after wants it, and the probe's census at its plan's end with
# every playlist of the census before unlocked and the jl.browsing keys given, by default 0.
census_launch() {
    local folder="$ROOT/out/$1" pid
    ( exit 0 ) &
    pid=$!
    wait "$pid"
    echo "$pid" > "$folder/launch.pid"
    {
        printf '# spl_probe\t1\n'
        awk -v keys="${2:-0}" '$1 == "pl" { for (i = 2; i <= NF; i++) if ($i ~ /^gh=/) printf "# census_pl\t1\ti=%d %s lock=0 mask=0x0 lockname_hash=-\n", n++, $i }
            END { printf "# census_cfg\t1\tjl_browsing=%s playlists=%d us=1\n", keys, n }' "$folder/census-before.txt"
        printf '# plan_done\t1\ttrials=1 then=quit\n'
    } > "$folder/events-$pid.tsv"
}
census_verdict() { python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --census-verdict "$ROOT/out/$1" --host-deltas "$FAKE/no_deltas" --spl-allow "$FAKE/no_deltas"; }
: > "$FAKE/no_deltas"
# Z1: SimPlaylist's own keys in the run copy, as a profile from before 2.0 has them: two fixed names, a scroll anchor by GUID,
# a v1 anchor and a group cache row under a playlist's name, and a key nothing names.
RUN_CONFIG="$ROOT/run/Library/foobar2000-v2/config.sqlite"
SPL_ANCHOR="foo_simplaylist_mac.scroll_anchor.g.11111111-0000-0000-0000-000000000001"
/usr/bin/sqlite3 "$RUN_CONFIG" "INSERT INTO configInts VALUES ('foo_simplaylist_mac.display_size', 1);
    INSERT INTO configStrings VALUES ('foo_simplaylist_mac.columns', '{\"columns\":[]}');
    INSERT INTO configStrings VALUES ('$SPL_ANCHOR', '{\"index\":3,\"offset\":0.0}');
    INSERT INTO configStrings VALUES ('foo_simplaylist_mac.scroll_anchor.three', '{\"index\":1,\"offset\":0.0}');
    INSERT INTO configStrings VALUES ('foo_simplaylist_mac.group_cache.four', 'x');
    INSERT INTO configInts VALUES ('foo_simplaylist_mac.nobody_names_me', 7);"
SPL_FIXED="$(sed -n '/^readonly SPL_CENSUS_KEYS="/,/"$/p' "$DRIVER" | tr -d '"' | sed 's/^readonly SPL_CENSUS_KEYS=//' | wc -w | tr -d ' ')"
vh_of() { printf '%s' "$1" | /usr/bin/shasum -a 256 | cut -d' ' -f1; }

expect "no when" 1 -- census cn1
expect "a when it doesn't know" 1 -- census cn1 during
expect "one more argument" 1 -- census cn1 before now
expect "a name that won't do" 1 -- census "a/b" before
expect "after with none before" 1 -- census cn1 after
output_has "says so" "no census before"
RUN_FILES="$(run_files)"
expect "before" 0 -- census cn1 before
output_has "says what it read" "census before: 8 playlists, 2 props files, jl.browsing rows 0, SimPlaylist keys 6,"
same "the run copy as it was, times and all, and nothing new in it" "$(run_files)" "$RUN_FILES"
CENSUS="$ROOT/out/cn1/census-before.txt"
same "a line per playlist" "$(grep -c '^pl ' "$CENSUS")" "8"
same "the GUID's hash is the probe's census key (OpenPathProbeCoreTests)" "$(grep -c '^pl .* gh=88892aa2cc21bd66 ' "$CENSUS")" "1"
same "with its property read" "$(grep '^pl .* gh=88892aa2cc21bd66 ' "$CENSUS" | grep -c ' nkeys=1 ')" "1"
same "the fixtures marked as the probe's" "$(grep -c ' fixture=1 ' "$CENSUS")" "2"
same "a playlist with no props file" "$(grep -c ' dump=none ' "$CENSUS")" "6"
same "no GUID and no name in it" "$(grep -ciE '[0-9a-f]{8}-[0-9a-f]{4}-|probe 10k|:one|[[:space:]=](one|two|three|four|five|six)([[:space:]]|$)' "$CENSUS")" "0"
same "the config's rows" "$(grep '^config ' "$CENSUS")" "config jl_browsing=0 configInts=0 configStrings=0 configBlobs=0 configReals=- config=-"
# W2d: the playlist active at launch, base's: the one at base's index 0, USER_1.
same "the playlist active at launch, base's" "$(grep '^active ' "$CENSUS")" "active index=0 gh=88892aa2cc21bd66 from=base base=0 config=0"
# Z1: a line per fixed name, the families by counts and hashes, the jl.browsing keys by name; version 5 from P9-9.
same "version 5" "$(head -1 "$CENSUS")" "census version=5 when=before"
same "a line per fixed name" "$(grep -c '^spl key=' "$CENSUS")" "$SPL_FIXED"
same "with its table and the hash of its row" "$(grep '^spl key=display_size ' "$CENSUS")" \
    "spl key=display_size table=configInts vh=$(vh_of "$(printf 'configInts\t1')")"
same "a string's" "$(grep '^spl key=columns ' "$CENSUS")" \
    "spl key=columns table=configStrings vh=$(vh_of "$(printf 'configStrings\t%s' "'{\"columns\":[]}'")")"
same "one that isn't there" "$(grep '^spl key=display_style ' "$CENSUS")" "spl key=display_style table=- vh=none"
same "the welcome sheet's key is one" "$(grep -c '^spl key=welcome_seen table=- vh=none$' "$CENSUS")" "1"
same "the families, by count" "$(grep '^spl family=' "$CENSUS" | awk '{ print $2, $3 }' | xargs)" \
    "family=anchors count=1 family=v1anchors count=1 family=v1cache count=1 family=other count=1"
same "an empty family's hashes" "$(grep '^jl family=other ' "$CENSUS")" "jl family=other count=0 set=$(vh_of "") values=$(vh_of "")"
same "the anchors' names by hash" "$(grep '^spl family=anchors ' "$CENSUS" | sed 's/.* set=\([0-9a-f]*\) .*/\1/')" \
    "$(vh_of "scroll_anchor.g.11111111-0000-0000-0000-000000000001")"
same "the jl.browsing keys by name, none there" "$(grep '^jl key=' "$CENSUS" | awk '{ print $2, $4 }' | xargs)" \
    "key=enabled vh=none key=owner.browser vh=none key=owner.nowplaying vh=none key=owner.copies vh=none"
same "no family's name in it" "$(grep -ciE 'three|four|nobody_names_me|scroll_anchor|group_cache' "$CENSUS")" "0"
output_has "says which" "active at launch index 0 from base"
output_has "and the layout and the shell trial's folder (P9-9)" "shell trial folder none"
expect "not twice" 1 -- census cn1 before
mkdir -p "$ROOT/out/cn1y"
echo 1 > "$ROOT/out/cn1y/launch.pid"
expect "nor before, once launched" 1 -- census cn1y before
output_has "says so" "already has a launch"
sleep 30 &
LIVE=$!
echo "$LIVE" > "$ROOT/out/cn1/launch.pid"
expect "not with the process up" 1 -- census cn1 after
output_has "says so" "still running"
/bin/kill "$LIVE" 2>/dev/null
wait "$LIVE" 2>/dev/null
census_launch cn1
: > "$ROOT/run/Library/foobar2000-v2/running"
echo "$$" > "$FAKE/run_holder"
expect "nor while a process holds the copy" 1 -- census cn1 after
clear_flags
/bin/rm -f "$ROOT/run/Library/foobar2000-v2/running"
absent "and no census after from any of that" "$ROOT/out/cn1/census-after.txt"
RUN_FILES="$(run_files)"
expect "after" 0 -- census cn1 after
same "the copy still as it was" "$(run_files)" "$RUN_FILES"
same "the same as before, but for when" "$(diff "$CENSUS" "$ROOT/out/cn1/census-after.txt" | grep -c '^[<>]')" "2"
same "so the report finds it untouched" "$(census_verdict cn1)" "untouched"
census_launch cn1 1
same "but not with a jl.browsing key in the store at the plan's end" "$(census_verdict cn1)" \
    "changed: jl_browsing_live (keys in the store at the plan's end 1, rows before 0)"

# What a write would leave, one at a time, each against a census before it.
census_after_change() {
    expect "$1: before" 0 -- census "$1" before
    eval "$2"
    census_launch "$1"
    expect "$1: after" 0 -- census "$1" after
}
census_after_change cn2 "/usr/bin/sqlite3 '$USER_PROPS' \"INSERT INTO props VALUES ('{DDDDDDDD-0000-0000-0000-000000000003}', x'03');\""
same "a property added to a user playlist" "$(census_verdict cn2)" "changed: keys:user on 1 playlist"
census_after_change cn3 "/usr/bin/sqlite3 '$USER_PROPS' \"UPDATE markers SET value = 4;\""
same "the focus moved in it, the playlist active at launch here (W2d)" "$(census_verdict cn3)" "changed: markers:active on 1 playlist"
census_after_change cn4 "/usr/bin/sqlite3 '$ROOT/run/Library/foobar2000-v2/config.sqlite' \"INSERT INTO configInts VALUES ('jl.browsing.enabled', 1);\""
same "a jl.browsing row" "$(census_verdict cn4)" "changed: jl_browsing (rows in config.sqlite, 0 before, 1 after); jl:enabled (added)"
census_verdict_spl() { python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --census-verdict "$ROOT/out/$1" --host-deltas "$FAKE/no_deltas" --spl-allow "$2"; }
printf '* jl:enabled\n' > "$FAKE/spl_jl"
same "which no allowance lets through" "$(census_verdict_spl cn4 "$FAKE/spl_jl")" \
    "changed: jl_browsing (rows in config.sqlite, 0 before, 1 after); jl:enabled (added); not read: the SimPlaylist allowances file's line 1: jl:enabled is a jl.browsing key, which nothing may write with Browsing off"
/usr/bin/sqlite3 "$ROOT/run/Library/foobar2000-v2/config.sqlite" "DELETE FROM configInts WHERE name = 'jl.browsing.enabled';"
# Z1: SimPlaylist's own keys, each a delta of its own, and what census_spl_allow.txt's form lets through.
census_after_change cn27 "/usr/bin/sqlite3 '$RUN_CONFIG' \"INSERT INTO configInts VALUES ('foo_simplaylist_mac.display_style', 1);\""
same "an unallowed display_style write" "$(census_verdict cn27)" "changed: spl:display_style (added)"
printf '* spl:display_style  the test writes it\n' > "$FAKE/spl_style"
same "allowed by its line" "$(census_verdict_spl cn27 "$FAKE/spl_style")" "untouched (SimPlaylist's own writes allowed: spl:display_style (added))"
same "the repo's file doesn't, as it stands" "$(grep -c '^[^#]*spl:display_style' "$(dirname "$DRIVER")/census_spl_allow.txt")" "0"
census_after_change cn28 "/usr/bin/sqlite3 '$RUN_CONFIG' \"UPDATE configInts SET value = 2 WHERE name = 'foo_simplaylist_mac.display_style';\""
same "its value changed" "$(census_verdict cn28)" "changed: spl:display_style (changed)"
census_after_change cn29 "/usr/bin/sqlite3 '$RUN_CONFIG' \"UPDATE configStrings SET value = 'moved' WHERE name = '$SPL_ANCHOR';\""
same "a scroll anchor moved" "$(census_verdict cn29)" "changed: spl:anchors (the same names, other values)"
census_after_change cn30 "/usr/bin/sqlite3 '$RUN_CONFIG' \"DELETE FROM configStrings WHERE name = 'foo_simplaylist_mac.group_cache.four';\""
same "1.6.x's group cache row gone" "$(census_verdict cn30)" "changed: spl:v1cache (count 1 before, 0 after)"
same "which the repo's file lets through, the sweep's own (Z8)" \
    "$(census_verdict_spl cn30 "$(dirname "$DRIVER")/census_spl_allow.txt")" \
    "untouched (SimPlaylist's own writes allowed: spl:v1cache (count 1 before, 0 after))"
/usr/bin/sqlite3 "$RUN_CONFIG" "DELETE FROM configInts WHERE name = 'foo_simplaylist_mac.display_style';"
: > "$RUN_CONFIG-journal"
expect "census before, a journal beside the run copy's config.sqlite" 0 -- census cn31 before
output_has "says so" "jl.browsing rows journal, SimPlaylist keys unread,"
same "and has no spl or jl line" "$(grep -cE '^(spl|jl) ' "$ROOT/out/cn31/census-before.txt")" "0"
/bin/rm -f "$RUN_CONFIG-journal"
census_after_change cn5 "printf '%s:a new one\r\n' 'CCCCCCCC-0000-0000-0000-000000000001' >> '$RUN_LISTS/index.txt'"
same "a new playlist" "$(census_verdict cn5)" "changed: added: 1 playlist"
census_after_change cn6 "echo fplite > '$RUN_LISTS/playlist-CCCCCCCC-0000-0000-0000-000000000009.fplite'"
same "a file index.txt doesn't name" "$(census_verdict cn6)" "changed: orphans (0 before, 1 after)"
# K11 (W2): the playlist file itself, for each playlist.
census_after_change cn10 "echo tracks > '$RUN_LISTS/playlist-$USER_1.fplite'"
same "its playlist file written" "$(census_verdict cn10)" "changed: content:active on 1 playlist"
census_after_change cn11 "echo more >> '$RUN_LISTS/playlist-$FIX_A.fplite'"
same "a fixture's, with no plan naming it" "$(census_verdict cn11)" "changed: content:fixture on 1 playlist"
same "the census says content for each playlist" "$(grep -c '^pl .* content=' "$ROOT/out/cn11/census-before.txt")" \
    "$(grep -c '^pl ' "$ROOT/out/cn11/census-before.txt")"
same "a fixture's as the hash of its bytes" "$(grep -c " content=$(printf 'fplite\n' | shasum -a 256 | awk '{ print $1 }')$" "$ROOT/out/cn11/census-before.txt")" "2"
census_after_change cn7 ": > '$USER_PROPS-journal'"
same "a journal beside a props file: not read" "$(census_verdict cn7)" "incomplete: a user playlist's props file: read before, journal after"
/bin/rm -f "$USER_PROPS-journal"
census_after_change cn8 "mv '$USER_PROPS' '$FAKE/props.aside' && ln -s '$FAKE/props.aside' '$USER_PROPS'"
same "a link isn't opened" "$(census_verdict cn8)" "incomplete: a user playlist's props file: read before, error after"
/bin/rm -f "$USER_PROPS"
mv "$FAKE/props.aside" "$USER_PROPS"
# P9-9 (census version 5): the copy's UI-Layout.txt and the shell trial's folder, by hash and size, never their text.
RUN_PROFILE="$ROOT/run/Library/foobar2000-v2"
TRIAL_DIR="$RUN_PROFILE/simplaylist_shell"
cp -p "$RUN_PROFILE/UI-Layout.txt" "$FAKE/layout.aside"
same "the copy's layout by hash and size" "$(grep '^layout ' "$CENSUS")" \
    "layout vh=$(/usr/bin/shasum -a 256 "$RUN_PROFILE/UI-Layout.txt" | cut -d' ' -f1) bytes=$(stat -f %z "$RUN_PROFILE/UI-Layout.txt")"
same "no trial folder: its lines say none" "$(grep '^shell_trial ' "$CENSUS" | tr '\n' '|')" \
    "shell_trial folder=none entries=-|shell_trial file=saved vh=none bytes=-|shell_trial file=state vh=none bytes=-|shell_trial file=edited vh=none bytes=-|"
census_after_change cn32 "printf 'jl_shell mode=window' > '$RUN_PROFILE/UI-Layout.txt'"
same "a layout written over" "$(census_verdict cn32)" "changed: layout (UI-Layout.txt changed)"
same "its hash and size" "$(grep '^layout ' "$ROOT/out/cn32/census-after.txt")" "layout vh=$(vh_of 'jl_shell mode=window') bytes=20"
census_after_change cn33 "mkdir '$TRIAL_DIR' && printf 'saved' > '$TRIAL_DIR/UI-Layout.saved.txt' && printf 'version=1\n' > '$TRIAL_DIR/state.txt'"
same "the trial's folder made" "$(census_verdict cn33)" "changed: shell_trial (the folder made; saved added; state added)"
same "with its entries" "$(grep '^shell_trial folder=' "$ROOT/out/cn33/census-after.txt")" "shell_trial folder=present entries=2"
same "the saved copy by hash and size" "$(grep '^shell_trial file=saved ' "$ROOT/out/cn33/census-after.txt")" \
    "shell_trial file=saved vh=$(vh_of saved) bytes=5"
same "no text of a file in it" "$(grep -c 'version=1\|mode=window' "$ROOT/out/cn33/census-after.txt")" "0"
printf '{"trials": [{"kind": "shell_trial"}]}\n' > "$ROOT/out/cn33/plan.json"
same "in a shell_trial launch they are the trial's own files" "$(census_verdict cn33)" \
    "untouched (the shell trial's own files: shell_trial (the folder made; saved added; state added))"
printf '* shell_trial\n' > "$FAKE/trial_deltas"
same "which no control file can allow elsewhere" \
    "$(python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --census-verdict "$ROOT/out/cn32" --host-deltas "$FAKE/trial_deltas" --spl-allow "$FAKE/no_deltas")" \
    "changed: layout (UI-Layout.txt changed); not read: the host deltas file's line 1: shell_trial isn't a delta a control may allow"
census_after_change cn34 "printf 'edited' > '$TRIAL_DIR/UI-Layout.shell-edited.txt' && printf 'x' > '$TRIAL_DIR/.UI-Layout.txt.simplaylist-tmp'"
same "an edited copy and a temp file left over" "$(census_verdict cn34)" \
    "changed: shell_trial (the folder's entries, 2 before, 4 after; edited added)"
census_after_change cn35 "mv '$TRIAL_DIR' '$FAKE/trial.aside' && ln -s '$FAKE/trial.aside' '$TRIAL_DIR'"
same "a folder that's a link isn't read" "$(census_verdict cn35)" "incomplete: the shell trial's folder: present before, error after"
same "nor its files" "$(grep '^shell_trial file=saved ' "$ROOT/out/cn35/census-after.txt")" "shell_trial file=saved vh=error bytes=-"
/bin/rm -f "$TRIAL_DIR"
/bin/rm -rf "${FAKE:?}/trial.aside"
census_after_change cn36 "/bin/rm '$RUN_PROFILE/UI-Layout.txt' && ln -s '$FAKE/layout.aside' '$RUN_PROFILE/UI-Layout.txt'"
same "a layout that's a link isn't read" "$(census_verdict cn36)" "incomplete: UI-Layout.txt: read before, unread after"
/bin/rm -f "$RUN_PROFILE/UI-Layout.txt"
cp -p "$FAKE/layout.aside" "$RUN_PROFILE/UI-Layout.txt"

# W2d: the playlist active at launch is base's, the one at the index base's config.sqlite holds, found by its GUID in the
# run copy's index.txt, whatever the run copy's config.sqlite holds: prepare-run --active's seed, or what the host saved
# there at a launch before on the same copy. Its markers and playlist file are their own class, which an active line allows
# alone.
RUN_CONFIG="$ROOT/run/Library/foobar2000-v2/config.sqlite"
BASE_CONFIG="$ROOT/base/Library/foobar2000-v2/config.sqlite"
census_active() { grep '^active ' "$ROOT/out/$1/census-before.txt"; }
census_verdict_with() { python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --census-verdict "$ROOT/out/$1" --host-deltas "$2"; }
printf '* markers:active\n* content:active\n* orphans\n' > "$FAKE/active_deltas"
BASE_ACTIVE="active index=0 gh=88892aa2cc21bd66 from=base base=0"
expect "a seed" 0 -- prepare-run --active 2
absent "prepare-run leaves no note for the census" "$ROOT/run/.active_seed"
expect "census before, seeded" 0 -- census cn12 before
output_has "says so" "active at launch index 0 from base"
same "base's playlist, not the seed" "$(census_active cn12)" "$BASE_ACTIVE config=2"
/usr/bin/sqlite3 "$USER_PROPS" "UPDATE markers SET value = 7;"
census_launch cn12
expect "census after, seeded" 0 -- census cn12 after
same "the focus moved in the playlist active at launch" "$(census_verdict cn12)" "changed: markers:active on 1 playlist"
same "which its line allows" "$(census_verdict_with cn12 "$FAKE/active_deltas")" "untouched (host deltas allowed: markers:active on 1 playlist)"
census_after_change cn13 "echo again >> '$RUN_LISTS/playlist-$USER_1.fplite'"
same "its playlist file, allowed" "$(census_verdict_with cn13 "$FAKE/active_deltas")" "untouched (host deltas allowed: content:active on 1 playlist)"
census_after_change cn14 "echo other > '$RUN_LISTS/playlist-11111111-0000-0000-0000-000000000002.fplite'"
same "another user playlist's file fails, with the allowance" "$(census_verdict_with cn14 "$FAKE/active_deltas")" "changed: content:user on 1 playlist"
USER_2_PROPS="$RUN_LISTS/playlist-11111111-0000-0000-0000-000000000002-props.sqlite"
/usr/bin/sqlite3 "$USER_2_PROPS" "PRAGMA journal_mode=DELETE;
    CREATE TABLE props (key TEXT UNIQUE PRIMARY KEY NOT NULL, data BLOB);
    CREATE TABLE markers (key TEXT UNIQUE PRIMARY KEY NOT NULL, value INTEGER NOT NULL);
    INSERT INTO markers VALUES ('focus', 1);" > /dev/null
census_after_change cn23 "/usr/bin/sqlite3 '$USER_2_PROPS' \"UPDATE markers SET value = 2;\""
same "and its focus" "$(census_verdict_with cn23 "$FAKE/active_deltas")" "changed: markers:user on 1 playlist"
# A copy a launch has used: the host has written config.sqlite, with a fixture's index in it, as K1's run copy holds after
# --edits --bound. Then another seed, and the host's write at quit lands on base's playlist again, as in K1's styles launches.
/usr/bin/sqlite3 "$RUN_CONFIG" "UPDATE configInts SET value = 7 WHERE name = 'core.activePlaylistIndex';
    INSERT INTO configInts VALUES ('core.hostWrote', 1);"
expect "a seed on a copy a launch has used" 0 -- prepare-run --active 6
census_after_change cn15 "echo saved >> '$RUN_LISTS/playlist-$USER_1.fplite'"
same "still base's playlist: not the seed, nor the index the host saved" "$(census_active cn15)" "$BASE_ACTIVE config=6"
same "so the host's write on it is allowed" "$(census_verdict_with cn15 "$FAKE/active_deltas")" \
    "untouched (host deltas allowed: content:active on 1 playlist)"
/usr/bin/sqlite3 "$RUN_CONFIG" "DELETE FROM configInts WHERE name = 'core.activePlaylistIndex';"
expect "census before, no row in the run copy's config.sqlite" 0 -- census cn16 before
same "base's all the same" "$(census_active cn16)" "$BASE_ACTIVE config=-"
/usr/bin/sqlite3 "$RUN_CONFIG" "INSERT INTO configInts VALUES ('core.activePlaylistIndex', 0); DELETE FROM configInts WHERE name = 'core.hostWrote';"
# By its GUID: base's playlist moved in the run copy's index.txt, then not in it, then a GUID twice there.
cp -p "$RUN_LISTS/index.txt" "$FAKE/index.aside"
move_lines() {
    python3 -I -c 'import sys
p, keep = sys.argv[1], sys.argv[2]
lines = open(p, encoding="utf-8-sig", newline="").read().splitlines()
lines = lines[1:] + (lines[:1] if keep == "last" else [])
open(p, "w", encoding="utf-8-sig", newline="").write("".join(line + "\r\n" for line in lines))' "$RUN_LISTS/index.txt" "$1"
}
move_lines last
expect "census before, base's playlist last in the run copy's index.txt" 0 -- census cn17 before
same "found where it is" "$(census_active cn17)" \
    "active index=$(($(grep -c . "$FAKE/index.aside") - 1)) gh=88892aa2cc21bd66 from=base base=0 config=0"
cp -p "$FAKE/index.aside" "$RUN_LISTS/index.txt"
move_lines none
expect "census before, base's playlist not in the run copy's index.txt" 0 -- census cn18 before
output_has "says so" "active at launch unknown, not_listed"
same "not listed" "$(census_active cn18)" "active index=- gh=- from=not_listed base=0 config=0"
census_launch cn18
expect "census after" 0 -- census cn18 after
same "not known: incomplete, with every allowance" "$(census_verdict_with cn18 "$FAKE/active_deltas")" \
    "incomplete: the playlist active at launch isn't known (from=not_listed)"
cp -p "$FAKE/index.aside" "$RUN_LISTS/index.txt"
printf '%s:seven\r\n' '11111111-0000-0000-0000-000000000001' >> "$RUN_LISTS/index.txt"
expect "census before, a GUID twice in the run copy's index.txt" 0 -- census cn19 before
same "positions aren't sure" "$(census_active cn19)" "active index=- gh=- from=bad_index base=0 config=0"
cp -p "$FAKE/index.aside" "$RUN_LISTS/index.txt"
# Base's side, each put back as it was.
BASE_INDEX="$BASE_LISTS/index.txt"
cp -p "$BASE_CONFIG" "$FAKE/base-config.aside"
cp -p "$BASE_INDEX" "$FAKE/base-index.aside"
BASE_SUMS="$(shasum "$BASE_CONFIG" "$BASE_INDEX")"
/usr/bin/sqlite3 "$BASE_CONFIG" "UPDATE configInts SET value = 99 WHERE name = 'core.activePlaylistIndex';"
expect "census before, base's index past its list" 0 -- census cn20 before
output_has "says so" "active at launch unknown, out_of_range"
same "out of range" "$(census_active cn20)" "active index=- gh=- from=out_of_range base=99 config=0"
/usr/bin/sqlite3 "$BASE_CONFIG" "DELETE FROM configInts WHERE name = 'core.activePlaylistIndex';"
expect "census before, no row in base's config.sqlite" 0 -- census cn21 before
same "no row" "$(census_active cn21)" "active index=- gh=- from=no_row base=- config=0"
cp -p "$FAKE/base-config.aside" "$BASE_CONFIG"
: > "$BASE_CONFIG-journal"
expect "census before, a journal beside base's config.sqlite" 0 -- census cn22 before
same "isn't opened" "$(census_active cn22)" "active index=- gh=- from=base_unread base=- config=0"
/bin/rm -f "$BASE_CONFIG-journal"
mv "$BASE_INDEX" "$FAKE/base-index.moved"
ln -s "$FAKE/base-index.moved" "$BASE_INDEX"
expect "census before, base's index.txt a link" 0 -- census cn24 before
same "isn't followed" "$(census_active cn24)" "active index=- gh=- from=base_unread base=0 config=0"
/bin/rm -f "$BASE_INDEX"
{ cat "$FAKE/base-index.aside"; printf 'not a GUID and a name\r\n'; } > "$BASE_INDEX"
expect "census before, a line in base's index.txt that isn't one" 0 -- census cn25 before
same "positions aren't sure there either" "$(census_active cn25)" "active index=- gh=- from=bad_index base=0 config=0"
cp -p "$FAKE/base-index.aside" "$BASE_INDEX"
same "base as it was" "$(shasum "$BASE_CONFIG" "$BASE_INDEX")" "$BASE_SUMS"
expect "census before, and back" 0 -- census cn26 before
same "base's playlist again" "$(census_active cn26)" "$BASE_ACTIVE config=0"
expect "reset" 0 -- reset
reset_outside
expect "refuses a run copy outside the root" 1 "SPL_PROBE_TEST_RUN=$OUTSIDE/canary" -- census cn9 before
expect "and a base outside it, which it reads (W2d)" 1 "SPL_PROBE_TEST_BASE=$OUTSIDE/canary" -- census cn9b before
output_has "says so" "outside"
canary_check "census"

section "measure_open_path.sh: refusals and the dry run"
MEASURE="$(dirname "$DRIVER")/measure_open_path.sh"
MEASURE_BODY="$(grep -v '^[[:space:]]*#' "$MEASURE")"
same "it deletes nothing itself" "$(grep -cE 'rm -|mv |killall|pkill|osascript|xcodebuild' <<< "$MEASURE_BODY")" "0"
same "its SQL only reads (D46)" "$(grep 'sqlite3' <<< "$MEASURE_BODY" | grep -vcE '/usr/bin/sqlite3 -readonly "[^"]+" "SELECT ')" "0"
same "it starts nothing itself" "$(grep -cE '(^|[^-])open -|Contents/MacOS' <<< "$MEASURE_BODY")" "0"

# How the refusal of --reuse-run after a trial's launch ends, whichever trials it names before: a new one is added here.
REUSE_TAIL="--search-host, --search-flow, --search-stream, --kinds, --fileinfo, --tag-edit, --tag-links or --notes): no timing runs on its layout or with its keys"

# Runs the measure driver. Like drive.
measure() {
    local -a assignments=()
    while [ "$1" != "--" ]; do
        assignments+=("$1")
        shift
    done
    shift
    OUTPUT="$(env HOME="$FAKE_HOME" PATH="$STUBS:$REAL_PATH" SPL_PROBE_SELF_TEST=1 SPL_PROBE_STUBS="$STUBS" \
        SPL_FAKE="$FAKE" SPL_PROBE_TEST_APP="$APP_DIR" SPL_PROBE_TEST_COMPONENT="$COMPONENT" \
        ${assignments[@]+"${assignments[@]}"} "$MEASURE" "$@" 2>&1)"
    STATUS=$?
}

expect_measure() {
    local label="$1" want="$2"
    shift 2
    measure "$@"
    if [ "$STATUS" = "$want" ]; then
        ok
    else
        bad "$label: exit $STATUS, wanted $want"
        printf '%s\n' "$OUTPUT" | sed 's/^/    /'
    fi
}

launch_folders() { find "$ROOT/out" -maxdepth 1 -type d -name "$1.*" | wc -l | tr -d ' '; }
resets_in() { grep -c '^run copy: ' "$ROOT/out/$1.log"; }

expect_measure "--help" 0 -- --help
output_has "--help" "Usage:"
expect_measure "no matrix" 1 -- --label x
expect_measure "no such matrix" 1 -- --matrix huge --label x
expect_measure "no label" 1 -- --matrix full
expect_measure "a label that won't do" 1 -- --matrix full --label "a/b"
expect_measure "a label with a dot" 1 -- --matrix full --label "a.b"
expect_measure "an unknown option" 1 -- --matrix full --label x --nope
expect_measure "a row the matrix hasn't got" 1 -- --matrix hit --label x --rows 10k-none
expect_measure "--fixtures takes no label" 1 -- --fixtures --label x

expect_measure "no local.conf" 1 -- --matrix full --label x
output_has "the keys" "guid_p1 is not set"
GOOD_CONF="$(printf '%s\n' guid_p1=11111111-0000-0000-0000-000000000001 guid_p2=11111111-0000-0000-0000-000000000002 \
    guid_p3=11111111-0000-0000-0000-000000000003 guid_p4=11111111-0000-0000-0000-000000000004 \
    guid_fill=11111111-0000-0000-0000-000000000005 guid_cached=11111111-0000-0000-0000-000000000006)"
printf '%s\nguid_p1=not-a-guid\n' "$(sed 1d <<< "$GOOD_CONF")" > "$ROOT/local.conf"
expect_measure "a key that isn't a GUID" 1 -- --matrix full --label x
output_has "not a GUID" "guid_p1 isn't a GUID"
printf '%s\nguid_p1=------------------------------------\n' "$(sed 1d <<< "$GOOD_CONF")" > "$ROOT/local.conf"
expect_measure "nor is the right length in dashes" 1 -- --matrix full --label x
output_has "dashes" "guid_p1 isn't a GUID"
printf '%s\nguid_p1=22222222-0000-0000-0000-000000000001\n' "$(sed 1d <<< "$GOOD_CONF")" > "$ROOT/local.conf"
expect_measure "a GUID base hasn't got" 1 -- --matrix full --label x
output_has "not in base" "isn't in base's index.txt"
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE/no-such-mount" > "$ROOT/local.conf"
expect_measure "the music mount missing" 1 -- --matrix full --label x
output_has "no mount" "isn't there"
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE" > "$ROOT/local.conf"

FOLDERS_BEFORE="$(find "$ROOT/out" -maxdepth 1 | wc -l | tr -d ' ')"
rm -f "$FAKE/open.log"
expect_measure "a dry run" 0 -- --matrix full --label dry --dry-run
output_has "launch count" "54 launches to run, of 54"
output_has "the plan" "cold 10k deep cold, switch 50k deep first, switch 10k deep revisit, switch 50k deep revisit, switch 10k deep revisit"
output_has "the seed" "prepare-run --active 7 --anchor $GUID_10K 8000 0.0 --anchor $GUID_50K 40000 0.0"
output_has "the seed for none" "--no-anchor $GUID_10K --no-anchor $GUID_50K --no-v1-anchor probe_10k --no-v1-anchor probe_50k"
output_has "a control" "prepare-run --active 3"
output_has "D24" "prefs-diff dry.10k-none.r1.os.a1 --restore"
same "reset per sample" "$(grep -c 'probe_sandbox.sh reset' <<< "$OUTPUT")" "27"
same "54 launches" "$(grep -c 'probe_sandbox.sh launch ' <<< "$OUTPUT")" "54"
same "a census before each" "$(grep -c 'probe_sandbox.sh census [^ ]* before$' <<< "$OUTPUT")" "54"
same "and after each" "$(grep -c 'probe_sandbox.sh census [^ ]* after$' <<< "$OUTPUT")" "54"
same "the census once prepare-run is done, and after the launch's checks" \
    "$(awk '$1 == "probe_sandbox.sh" && $2 != "reset" { printf "%s ", $2 ($2 == "census" ? ":" $4 : "") }' <<< "$OUTPUT" | cut -d' ' -f1-9)" \
    "prepare-run manifest-before prefs-before census:before launch wait prefs-diff manifest-diff census:after"
absent "a dry run opens nothing" "$FAKE/open.log"
same "a dry run writes nothing" "$(find "$ROOT/out" -maxdepth 1 | wc -l | tr -d ' ')" "$FOLDERS_BEFORE"
expect_measure "hit, dry" 0 -- --matrix hit --label dry --dry-run
output_has "hit count" "10 launches to run, of 10, one of them the first visiting launch"
same "hit: one reset" "$(grep -c 'probe_sandbox.sh reset' <<< "$OUTPUT")" "1"
expect_measure "hit, reusing, dry" 0 -- --matrix hit --label dry --reuse-run --dry-run
output_has "reuse count" "9 launches to run, of 9"
same "reuse: no reset" "$(grep -c 'probe_sandbox.sh reset' <<< "$OUTPUT")" "0"
expect_measure "reduced, dry" 0 -- --matrix reduced --label dry --dry-run
output_has "reduced count" "14 launches to run, of 14, 2 of them first visiting launches"
output_has "one per fixture anchor" "dry.prime.none.a1"
output_has "the first at its anchor" "prepare-run --active 7 --anchor $GUID_10K 8000 0.0 --anchor $GUID_50K 40000 0.0"
expect_measure "the miss row, dry" 0 -- --matrix miss --label dry --dry-run
output_has "three per fixture and a launch to warm the OS cache" "7 launches to run, of 7, one of them the first visiting launch"
same "the samples lose their layouts" "$(grep -c 'probe_sandbox.sh prepare-run .*--no-layouts' <<< "$OUTPUT")" "6"
same "and only after that launch" "$(grep -n 'dry.prime.a1\|--no-layouts' <<< "$OUTPUT" | head -1 | grep -c 'dry.prime.a1')" "1"
same "one reset, for the warming launch" "$(grep -c 'probe_sandbox.sh reset' <<< "$OUTPUT")" "1"
output_has "at the deep anchor" "dry.50k-deep.r3.app.a1: cold 50k deep cold, switch 10k deep first"
expect_measure "reusing a warm copy, dry" 0 -- --matrix miss --label dry --reuse-run --dry-run
output_has "with no warming launch" "6 launches to run, of 6"
expect_measure "only fixtures' deep rows" 1 -- --matrix miss --label dry --rows cached-saved --dry-run
output_has "says so" "no row 'cached-saved' in the miss matrix"
expect_measure "the OS-cold hit rows, dry" 0 -- --matrix cold-hit --label dry --dry-run
output_has "a first visit, OS-cold and app-cold per sample" "27 launches to run, of 27, 9 of them first visiting launches"
same "a fresh copy per sample" "$(grep -c 'probe_sandbox.sh reset' <<< "$OUTPUT")" "9"
same "and a clone of it" "$(grep -c 'probe_sandbox.sh reclone' <<< "$OUTPUT")" "9"
same "27 launches" "$(grep -c 'probe_sandbox.sh launch ' <<< "$OUTPUT")" "27"
same "the clone after the first visit, then OS-cold and app-cold on it" \
    "$(awk '$1 == "probe_sandbox.sh" && ($2 == "reset" || $2 == "reclone" || $2 == "launch") { printf "%s%s ", $2, ($2 == "launch" ? ":" $3 : "") }' <<< "$OUTPUT" | cut -d' ' -f1-6)" \
    "reset launch:dry.prime.10k-deep.r1.a1 reclone launch:dry.10k-deep.r1.os.a1 launch:dry.10k-deep.r1.app.a1 reset"
same "a seed before each launch, the clone's too" "$(grep -c 'probe_sandbox.sh prepare-run' <<< "$OUTPUT")" "27"
output_has "the first visit: the hit matrix's, for the row" "dry.prime.10k-deep.r1.a1: quiet 10k prime prime, switch 10k prime prime, switch 50k prime prime, switch 10k prime prime"
output_has "and away to a fixture from the cached playlist" "dry.prime.cached-saved.r3.a1: quiet cached prime prime, switch cached prime prime, switch 10k prime prime, switch cached prime prime"
same "OS-cold: the cold trial alone" "$(grep -c 'dry.50k-deep.r2.os.a1: cold 50k deep cold$' <<< "$OUTPUT")" "1"
same "and app-cold the same" "$(grep -c 'dry.50k-deep.r2.app.a1: cold 50k deep cold$' <<< "$OUTPUT")" "1"
output_has "says the clones aren't in the estimate" "The clones aren't in the estimate"
expect_measure "a sample's copy is primed, so no --reuse-run" 1 -- --matrix cold-hit --label dry --reuse-run --dry-run
output_has "says why" "each sample primes a fresh copy and clones it"
expect_measure "nor a trial after the cold one" 1 -- --matrix cold-hit --label dry --edits --dry-run
output_has "says which" "times the cold trial alone"
expect_measure "nor a copy changed before a sample" 1 -- --matrix cold-hit --label dry --no-art-store --dry-run
expect_measure "nor the volume cut" 1 -- --matrix cold-hit --label dry --no-volume --dry-run
expect_measure "only its rows" 1 -- --matrix cold-hit --label dry --rows 10k-none --dry-run
output_has "says so" "no row '10k-none' in the cold-hit matrix"
expect_measure "a store-empty row, dry" 0 -- --matrix hit --label dry --no-art-store --dry-run
same "on every sample" "$(grep -c 'probe_sandbox.sh prepare-run .*--no-art-store' <<< "$OUTPUT")" "9"
expect_measure "a bad fault" 1 -- --matrix hit --label dry --art-fault answer=maybe --dry-run
output_has "says which" "answer is io, noart or hang"
expect_measure "a bad delay" 1 -- --matrix hit --label dry --art-fault delay_ms=soon --dry-run
expect_measure "a key that isn't one" 1 -- --matrix hit --label dry --art-fault speed=5 --dry-run
expect_measure "recheck only goes off" 1 -- --matrix hit --label dry --art-fault recheck=true --dry-run
# G1's --art-slots: <loads>,<background>, 1 <= background <= loads <= 16, with a matrix or --styles.
for slots in 4 4, ,4 4,a a,4 0,0 4,0 4,5 17,4 -1,1 4,4,4; do
    expect_measure "--art-slots $slots is refused" 1 -- --matrix hit --label dry --art-slots "$slots" --dry-run
done
output_has "says what it takes" "--art-slots is <loads>,<background>, two whole numbers"
expect_measure "background past loads" 1 -- --matrix hit --label dry --art-slots 4,5 --dry-run
output_has "says so" "--art-slots: 1 <= background <= loads <= 16"
expect_measure "a matrix takes it" 0 -- --matrix hit --label dry --art-slots 8,4 --dry-run
output_has "and says so" "Art load slots: 8 at once, overscan held back at 4 background, in every launch's plan as art_slots."
expect_measure "as many as it may" 0 -- --matrix hit --label dry --art-slots 16,16 --dry-run
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --art-slots 8,4
expect_measure "nor a mode of its own but --styles" 1 -- --knob --label k0 --art-slots 8,4
output_has "says so" "only --styles takes --no-art-store or --art-slots"
expect_measure "nor --no-art-store there" 1 -- --knob --label k0 --no-art-store
expect_measure "nor the panels" 1 -- --panels --layout "$(dirname "$DRIVER")/layouts/shell-tabs.txt" --label p0 --art-slots 8,4
expect_measure "nor the bound edits" 1 -- --edits --bound --label b0 --art-slots 8,4
expect_measure "full, reusing, dry" 0 -- --matrix full --label dry --reuse-run --dry-run
output_has "full reuse count" "27 launches to run, of 27"
expect_measure "fixtures already there" 0 -- --fixtures --dry-run
output_has "fixtures there" "already has the fixtures"

section "measure_open_path.sh: fixtures"
printf '\xef\xbb\xbf%s\r\n' "$GUID_LINES" > "$BASE_LISTS/index.txt"
rm -f "$BASE_LISTS"/playlist-AAAAAAAA-*
expect_measure "needs fixtures first" 1 -- --matrix full --label x
output_has "fixtures first" "run: measure_open_path.sh --fixtures"
expect_measure "--fixtures" 0 -- --fixtures
output_has "done" "Fixtures are in base."
exists "promoted" "$BASE_LISTS/playlist-$FIX_B.fplite"
exists "its folder" "$ROOT/out/fixtures.a1/measure.done"
same "the sources go with their index" \
    "$(python3 -I -c 'import json, sys; plan = json.load(open(sys.argv[1])); print([s["index"] for s in plan["trials"][0]["fixtures"][1]["sources"]])' "$ROOT/out/fixtures.a1/plan.json")" \
    "[0, 1, 2, 3, 4]"
same "the 10k fixture's sources" \
    "$(python3 -I -c 'import json, sys; fixture = json.load(open(sys.argv[1]))["trials"][0]["fixtures"][0]; print(fixture["items"], [s["guid"][-1] for s in fixture["sources"]])' "$ROOT/out/fixtures.a1/plan.json")" \
    "10000 ['2', '4']"
expect_measure "--fixtures again" 0 -- --fixtures
output_has "again" "already has the fixtures"
same "no second launch" "$(launch_folders fixtures)" "1"

section "measure_open_path.sh: a full row"
expect_measure "one row of the full matrix" 0 -- --matrix full --label t1 --rows 10k-deep
same "six launches" "$(launch_folders t1)" "6"
for rep in 1 2 3; do
    exists "os r$rep" "$ROOT/out/t1.10k-deep.r$rep.os.a1/measure.done"
    exists "app r$rep" "$ROOT/out/t1.10k-deep.r$rep.app.a1/measure.done"
done
same "one fresh copy per sample" "$(resets_in t1)" "3"
output_has "a progress line" "[6/6] t1.10k-deep.r3.app.a1: ok"
output_has "the report" "t1.report.md"
exists "the report" "$ROOT/out/t1.report.md"
if grep -q "$FAKE" "$ROOT/out/t1.report.md"; then bad "a path in the report"; else ok; fi
same "the report's samples" "$(grep -m1 '^| Samples' "$ROOT/out/t1.report.md")" "| Samples | 3 | 3 | - | 6 |"
same "OS-cold: the cold trial alone" \
    "$(python3 -I -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["trials"]))' "$ROOT/out/t1.10k-deep.r1.os.a1/plan.json")" "1"
same "app-cold: and the switches" \
    "$(python3 -I -c 'import json, sys; print([t["visit"] for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/t1.10k-deep.r1.app.a1/plan.json")" \
    "['cold', 'first', 'revisit', 'revisit', 'revisit']"
same "the seed the probe checks" \
    "$(python3 -I -c 'import json, sys; print([t.get("anchor_seed") for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/t1.10k-deep.r1.app.a1/plan.json")" \
    "[8000, 40000, None, None, None]"
same "the active playlist in the run copy" "$(config_int)" "6"
same "the anchors in the run copy" "$(config_string "g.$GUID_50K")" '{"index":40000,"offset":0.0}'
same "the run copy's owner" "$(cat "$ROOT/run/.measure_owner")" "t1.10k-deep.r3"
exists "the mount stat" "$ROOT/out/t1.10k-deep.r3.app.a1/measure.done"
if grep -Eq '^stat_ms=[0-9.]+$' "$ROOT/out/t1.10k-deep.r3.app.a1/measure.done"; then ok; else bad "no stat latency in measure.done"; fi
if grep -Eq '^loadavg_before=[0-9.]+ [0-9.]+ [0-9.]+$' "$ROOT/out/t1.10k-deep.r3.app.a1/measure.done"; then ok; else bad "no load in measure.done"; fi

section "measure_open_path.sh: resuming"
expect_measure "a rerun with nothing missing" 0 -- --matrix full --label t1 --rows 10k-deep
output_has "nothing" "Nothing to run."
same "no new launches" "$(launch_folders t1)" "6"
same "no reset" "$(resets_in t1)" "3"

rm "$ROOT/out/t1.10k-deep.r3.app.a1/measure.done"
expect_measure "only the app-cold launch is missing, on the sample's copy" 0 -- --matrix full --label t1 --rows 10k-deep
output_has "one to run" "1 launches to run, of 6"
exists "a new attempt" "$ROOT/out/t1.10k-deep.r3.app.a2/measure.done"
same "no reset for it" "$(resets_in t1)" "3"
same "one launch" "$(launch_folders t1)" "7"

rm "$ROOT/out/t1.10k-deep.r1.app.a1/measure.done"
expect_measure "the app-cold launch is missing, and the copy has gone on" 0 -- --matrix full --label t1 --rows 10k-deep
output_has "two to run" "2 launches to run, of 6"
exists "a new OS-cold attempt" "$ROOT/out/t1.10k-deep.r1.os.a2/measure.done"
exists "a new app-cold attempt" "$ROOT/out/t1.10k-deep.r1.app.a2/measure.done"
same "a reset for it" "$(resets_in t1)" "4"
same "the latest attempts count" "$(grep -m1 '^Matrix' "$ROOT/out/t1.report.md")" "Matrix: full. Launches used: 6. Attempts left out: 3."

section "measure_open_path.sh: hit, and reusing the run copy"
expect_measure "hit, one row" 0 -- --matrix hit --label t2 --rows cached-saved
exists "the first visiting launch" "$ROOT/out/t2.prime.a1/measure.done"
same "four launches" "$(launch_folders t2)" "4"
same "one reset" "$(resets_in t2)" "1"
same "no OS-cold launch" "$(find "$ROOT/out" -maxdepth 1 -name 't2.*.os.*' | wc -l | tr -d ' ')" "0"
same "the label says hit" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["expect"])' "$ROOT/out/t2.cached-saved.r1.app.a1/plan.json")" "hit"
same "for the art store too" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["expect_art"])' "$ROOT/out/t2.cached-saved.r1.app.a1/plan.json")" "hit"
same "the first visit expects nothing of it" \
    "$(python3 -I -c 'import json, sys; print({t["expect_art"] for t in json.load(open(sys.argv[1]))["trials"]})' "$ROOT/out/t2.prime.a1/plan.json")" "{'any'}"
same "waits out the host's switch, visits the target and comes back to it" \
    "$(python3 -I -c 'import json, sys; print([(t["kind"], t["label"]) for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/t2.prime.a1/plan.json")" \
    "[('quiet', 'cached'), ('switch', 'cached'), ('switch', '10k'), ('switch', 'cached')]"
if grep -q 'FLAG' "$ROOT/out/t2.report.md"; then ok; else bad "a miss against a hit label wasn't flagged"; fi
if grep -q 'prime' "$ROOT/out/t2.report.md"; then bad "the first visiting launch is in the report"; else ok; fi
rm "$ROOT/out/t2.cached-saved.r2.app.a1/measure.done"
expect_measure "a sample missing: the primed copy is still there" 0 -- --matrix hit --label t2 --rows cached-saved
same "no second first visit" "$(resets_in t2)" "1"
same "one launch more" "$(launch_folders t2)" "5"

expect_measure "--reuse-run" 0 -- --matrix hit --label t3 --rows cached-saved --reuse-run
same "three launches" "$(launch_folders t3)" "3"
same "no reset" "$(grep -c '^run copy: ' "$ROOT/out/t3.log")" "0"
same "no first visit" "$(find "$ROOT/out" -maxdepth 1 -name 't3.prime*' | wc -l | tr -d ' ')" "0"
same "the plan says so" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["reuse_run"])' "$ROOT/out/t3.cached-saved.r1.app.a1/plan.json")" "True"
same "a copy primed before should hit" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["expect_art"])' "$ROOT/out/t3.cached-saved.r1.app.a1/plan.json")" "hit"
expect_measure "a fault" 0 -- --matrix hit --label t3f --rows cached-saved --reuse-run --art-fault delay_ms=5000,answer=hang,recheck=false
same "goes in the plan" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["art_fault"])' "$ROOT/out/t3f.cached-saved.r1.app.a1/plan.json")" \
    "{'delay_ms': 5000, 'answer': 'hang', 'recheck': False}"
expect_measure "the slots" 0 -- --matrix hit --label t3s --rows cached-saved --reuse-run --art-slots 8,4
same "go in every plan" "$(for f in "$ROOT"/out/t3s.*/plan.json; do python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["art_slots"])' "$f"; done | sort -u)" \
    "{'loads': 8, 'background': 4}"
same "and the mount census in measure.done" "$(sed -n 's/^mounts=//p' "$ROOT/out/t3s.cached-saved.r1.app.a1/measure.done")" "same"
if grep -q 'mounts=' <<< "$OUTPUT"; then bad "no new mount, and a launch line says mounts="; else ok; fi
expect_measure "the store-empty rows" 0 -- --matrix hit --label t3e --rows cached-saved --reuse-run --no-art-store
same "say miss" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["expect_art"])' "$ROOT/out/t3e.cached-saved.r1.app.a1/plan.json")" "miss"
expect_measure "the miss rows" 0 -- --matrix miss --label t3m --rows 10k-deep
same "miss, on what it took out" \
    "$(python3 -I -c 'import json, sys; print(" ".join(t["expect"] for t in json.load(open(sys.argv[1]))["trials"]))' "$ROOT/out/t3m.10k-deep.r1.app.a1/plan.json")" \
    "miss miss any hit hit"
same "and the art store's still there to hit" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["expect_art"])' "$ROOT/out/t3m.10k-deep.r1.app.a1/plan.json")" "hit"
same "one reset, for the warming launch" "$(resets_in t3m)" "1"
same "and one launch per sample after it" "$(launch_folders t3m)" "4"
expect_measure "a first visit with the slots" 0 -- --matrix hit --label t3q --rows cached-saved --art-slots 6,2
same "has them too" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["art_slots"])' "$ROOT/out/t3q.prime.a1/plan.json")" \
    "{'loads': 6, 'background': 2}"
expect_measure "a first visit with a fault" 0 -- --matrix hit --label t3p --rows cached-saved --art-fault answer=noart
same "has none" \
    "$(python3 -I -c 'import json, sys; print("art_fault" in json.load(open(sys.argv[1])))' "$ROOT/out/t3p.prime.a1/plan.json")" "False"
same "and the samples do" \
    "$(python3 -I -c 'import json, sys; print("art_fault" in json.load(open(sys.argv[1])))' "$ROOT/out/t3p.cached-saved.r1.app.a1/plan.json")" "True"
/bin/rm -rf "$ROOT/run"
expect_measure "--reuse-run with no run copy" 1 -- --matrix hit --label t4 --rows cached-saved --reuse-run
output_has "no copy" "with no run copy"

section "measure_open_path.sh: an OS-cold hit"
plan_trials() { python3 -I -c 'import json, sys; print([(t["kind"], t["label"], t["expect"], t["expect_art"], t.get("anchor_seed")) for t in json.load(open(sys.argv[1]))["trials"]])' "$1"; }
reclones_in() { grep -c '^run copy recloned: ' "$ROOT/out/$1.log"; }
rm -f "$FAKE/inodes"
expect_measure "one row of the cold-hit matrix" 0 -- --matrix cold-hit --label ch --rows 10k-deep
same "nine launches" "$(launch_folders ch)" "9"
for rep in 1 2 3; do
    exists "first visit r$rep" "$ROOT/out/ch.prime.10k-deep.r$rep.a1/measure.done"
    exists "os r$rep" "$ROOT/out/ch.10k-deep.r$rep.os.a1/measure.done"
    exists "app r$rep" "$ROOT/out/ch.10k-deep.r$rep.app.a1/measure.done"
done
same "a fresh copy per sample" "$(resets_in ch)" "3"
same "and a clone of it" "$(reclones_in ch)" "3"
same "the first visit waits out the host's switch, visits, goes away and comes back" \
    "$(plan_trials "$ROOT/out/ch.prime.10k-deep.r1.a1/plan.json")" \
    "[('quiet', '10k', 'any', 'any', None), ('switch', '10k', 'any', 'any', None), ('switch', '50k', 'any', 'any', None), ('switch', '10k', 'any', 'any', None)]"
same "OS-cold: the cold trial alone at the anchor, expecting a hit, and the art it saved" \
    "$(plan_trials "$ROOT/out/ch.10k-deep.r1.os.a1/plan.json")" "[('cold', '10k', 'hit', 'hit', 8000)]"
same "app-cold: the same" "$(plan_trials "$ROOT/out/ch.10k-deep.r1.app.a1/plan.json")" "[('cold', '10k', 'hit', 'hit', 8000)]"
same "the OS-cold launch on new files, the app-cold launch on those" \
    "$(awk 'NR % 3 == 1 { p = $1 } NR % 3 == 2 { o = $1 } NR % 3 == 0 { printf "%s %s ", (o != p ? "new" : "same"), (o == $1 ? "same" : "new") }' "$FAKE/inodes")" \
    "new same new same new same "
same "the seed again on the clone" "$(config_string "g.$GUID_10K")" '{"index":8000,"offset":0.0}'
same "the copy's owner after the sample" "$(cat "$ROOT/run/.measure_owner")" "ch.10k-deep.r3"
same "the first visits aren't in the report" "$(grep -m1 '^Matrix' "$ROOT/out/ch.report.md")" "Matrix: cold-hit. Launches used: 6. Attempts left out: 0."
if grep -q "^## OS-cold hit, N2's condition$" "$ROOT/out/ch.report.md"; then ok; else bad "no OS-cold hit section"; fi
if grep -q "$FAKE" "$ROOT/out/ch.report.md"; then bad "a path in the report"; else ok; fi

rm "$ROOT/out/ch.10k-deep.r3.app.a1/measure.done"
expect_measure "only the app-cold launch missing, on the sample's copy" 0 -- --matrix cold-hit --label ch --rows 10k-deep
output_has "one to run" "1 launches to run, of 9."
same "no reset" "$(resets_in ch)" "3"
same "no clone" "$(reclones_in ch)" "3"
rm "$ROOT/out/ch.10k-deep.r1.os.a1/measure.done"
expect_measure "an OS-cold launch missing, its copy gone on: a first visit again" 0 -- --matrix cold-hit --label ch --rows 10k-deep
output_has "three to run" "3 launches to run, of 9, one of them the first visiting launch"
same "a reset for it" "$(resets_in ch)" "4"
same "and a clone" "$(reclones_in ch)" "4"
exists "the OS-cold launch again" "$ROOT/out/ch.10k-deep.r1.os.a2/measure.done"
exists "and app-cold on its copy" "$ROOT/out/ch.10k-deep.r1.app.a2/measure.done"

echo host_first_cold_once > "$FAKE/app_mode"
expect_measure "the host's switch first in an OS-cold launch: a fresh clone of the same first visit" 0 -- --matrix cold-hit --label ch2 --rows cached-saved
output_has "says why" "the host's own switch came before the panel's first rebuild"
absent "the first attempt isn't done" "$ROOT/out/ch2.cached-saved.r1.os.a1/measure.done"
exists "the second is" "$ROOT/out/ch2.cached-saved.r1.os.a2/measure.done"
same "no second first visit" "$(resets_in ch2)" "3"
same "a second clone" "$(reclones_in ch2)" "4"
clear_flags

echo crash_cold_once > "$FAKE/app_mode"
expect_measure "a crash in an OS-cold launch: its retry visits a fresh copy first" 0 -- --matrix cold-hit --label ch3 --rows cached-saved
exists "the second attempt counts" "$ROOT/out/ch3.cached-saved.r1.os.a2/measure.done"
same "a fresh copy for it" "$(resets_in ch3)" "4"
exists "and a first visit again" "$ROOT/out/ch3.prime.cached-saved.r1.a2/measure.done"
clear_flags

section "measure_open_path.sh: the screen"
# X1: each launch notes its screen, and the report says which and flags a label that mixed them.
if grep -q '^Load average before a launch: .*\. Refresh rate: 120 fps in 6 launches\.$' "$ROOT/out/t1.report.md"; then ok; else bad "no refresh rate beside the load average"; fi
if grep -q '^Screens, at each launch.s first draw: Built-in Display, 1512 x 982 pt, 2x, 120 fps, built-in in 6 launches\.$' "$ROOT/out/t1.report.md"; then ok; else bad "no screens line"; fi
same "one screen: no Screen row" "$(grep -c '^| Screen |' "$ROOT/out/t1.report.md")" "0"
# A probe from before X1 writes no screen line, and nothing in the driver asks for one.
same "the driver doesn't look for the screen" "$(grep -c '# screen' "$MEASURE")" "0"
echo none > "$FAKE/screen_mode"
expect_measure "a probe that notes no screen" 0 -- --matrix full --label sc0 --rows 10k-deep
if grep -q '^Screens: not recorded in 6 launches' "$ROOT/out/sc0.report.md" && grep -q 'Refresh rate: not recorded\.' "$ROOT/out/sc0.report.md"; then ok; else bad "an old probe's label doesn't say the screen wasn't recorded"; fi
if grep -q 'refresh rates\|recorded no screen' "$ROOT/out/sc0.report.md"; then bad "an old probe's label is flagged for its screens"; else ok; fi
# The last sample's app-cold launch again, on its own copy, on a 60 fps screen. Then a whole sample, on a fresh copy,
# on the built-in one.
rm "$ROOT/out/sc0.10k-deep.r3.app.a1/measure.done"
echo external > "$FAKE/screen_mode"
expect_measure "a sample again, on a 60 fps screen" 0 -- --matrix full --label sc0 --rows 10k-deep
rm -f "$FAKE/screen_mode"
if grep -q '^- 5 of 6 launches recorded no screen, so whether this label mixed screens isn.t known$' "$ROOT/out/sc0.report.md"; then ok; else bad "a label partly recorded isn't flagged"; fi
if grep -q 'refresh rates' "$ROOT/out/sc0.report.md"; then bad "one screen recorded is flagged as mixed"; else ok; fi
rm "$ROOT/out/sc0.10k-deep.r2.app.a1/measure.done"
expect_measure "and another on the built-in one" 0 -- --matrix full --label sc0 --rows 10k-deep
if grep -q '^- this label.s launches were at 2 refresh rates (60 fps in 1 launch, 120 fps in 2 launches): a draw waits' "$ROOT/out/sc0.report.md"; then ok; else bad "a label on two refresh rates isn't flagged"; fi
if grep -q '^Load average before a launch: .*\. Refresh rate: 60 fps in 1 launch, 120 fps in 2 launches, not recorded in 3 launches\.$' "$ROOT/out/sc0.report.md"; then ok; else bad "the refresh rates aren't beside the load average"; fi
if grep -m1 '^| Screen |' "$ROOT/out/sc0.report.md" | grep -q 'Built-in Display 120 fps (1); External Display 60 fps (1); not recorded (1) |'; then ok; else bad "no Screen row in a mixed label's table"; fi

section "measure_open_path.sh: the flick"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --flick
output_has "says so" "--fixtures takes no"
expect_measure "a fixture row" 0 -- --matrix hit --label f1 --rows 10k-deep --flick
same "it follows the last revisit, on the target, at its anchor" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][-1]; print(t["kind"], t["label"], t["anchor"], t["expect"])' "$ROOT/out/f1.10k-deep.r1.app.a1/plan.json")" \
    "flick 10k deep any"
expect_measure "a real playlist's row" 0 -- --matrix hit --label f2 --rows cached-saved --flick
same "has none: it has no other fixture to come back from" \
    "$(python3 -I -c 'import json, sys; print([t["kind"] for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/f2.cached-saved.r1.app.a1/plan.json")" \
    "['cold']"
same "the first visiting launch has none" \
    "$(python3 -I -c 'import json, sys; print(sum(t["kind"] == "flick" for t in json.load(open(sys.argv[1]))["trials"]))' "$ROOT/out/f1.prime.a1/plan.json")" "0"
if grep -q '^## Flick' "$ROOT/out/f1.report.md"; then ok; else bad "no flick table in the report"; fi
same "and three samples in it" "$(grep -m1 '^| 10k | ' "$ROOT/out/f1.report.md" | cut -d'|' -f3 | tr -d ' ')" "3"
same "it isn't one of the timing columns" "$(grep -m1 '^| Samples' "$ROOT/out/f1.report.md")" "| Samples | - | 3 | - | 6 |"
/bin/rm -rf "$ROOT/run"

section "measure_open_path.sh: the edits"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --edits
output_has "says so" "--return, --edits,"
expect_measure "a fixture row" 0 -- --matrix hit --label ed1 --rows 10k-deep --edits
same "it follows the last revisit, on the target, at its anchor" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][-1]; print(t["kind"], t["label"], t["anchor"], t["expect"])' "$ROOT/out/ed1.10k-deep.r1.app.a1/plan.json")" \
    "edits 10k deep any"
same "the first visiting launch has none" \
    "$(python3 -I -c 'import json, sys; print(sum(t["kind"] == "edits" for t in json.load(open(sys.argv[1]))["trials"]))' "$ROOT/out/ed1.prime.a1/plan.json")" "0"
if grep -q '^## Edits on a large list' "$ROOT/out/ed1.report.md"; then ok; else bad "no edits table in the report"; fi
same "a row per step, three samples each" "$(grep -c '^| 10k | [a-z ,]* | 3 | [0-9.]* / ' "$ROOT/out/ed1.report.md")" "7"
same "none read the whole list but the full replace, which must" "$(sed -n '/^## Edits on a large list/,/^## /p' "$ROOT/out/ed1.report.md" | grep -c 'FLAG')" "0"
same "the full replace asks for the other fixture's tracks" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][-1]["replace_with"])' "$ROOT/out/ed1.10k-deep.r1.app.a1/plan.json")" \
    "{'name': 'probe 50k'}"
same "its row, under 50 ms, landed at the top and still" \
    "$(grep -c '^| 10k | replace the whole list | 3 | 100 to 200 | .* | 0 | 0 / 0.00 | .* | 3 of 3 |$' "$ROOT/out/ed1.report.md")" "1"
same "and its put back's, not judged" "$(grep -c '^| 10k | put it back | 3 | 200 to 100 | .* | not judged |$' "$ROOT/out/ed1.report.md")" "1"
if grep -q '^Put back as it was, track for track: 3 of 3 trials\. The view back where the replace found it: 3 of 3\.$' "$ROOT/out/ed1.report.md"; then ok; else bad "no put back line"; fi
same "the wait covers the seven steps and the put back" "$(grep -c '^EDITS_WAIT_SECONDS=480$' "$MEASURE")" "1"
echo putback_bad > "$FAKE/app_mode"
expect_measure "a list not put back stops the run" 2 -- --matrix hit --label ed2 --rows 10k-deep --edits
output_has "says so" "didn't put its list back as it was after the full replace"
echo edits_old > "$FAKE/app_mode"
expect_measure "a probe from before X1 runs the rest" 0 -- --matrix hit --label ed3 --rows 10k-deep --edits
rm -f "$FAKE/app_mode"
same "five steps a sample" "$(grep -c '^| 10k | [a-z ,]* | 3 | [0-9.]* / ' "$ROOT/out/ed3.report.md")" "5"
same "and each flagged for the replace it hasn't got" \
    "$(grep -c 'the plan asked for a full replace, and the probe has no such step: a build from before X1' "$ROOT/out/ed3.report.md")" "3"
same "it isn't one of the timing columns" "$(grep -m1 '^| Samples' "$ROOT/out/ed1.report.md")" "| Samples | - | 3 | - | 6 |"
expect_measure "not with a flick" 1 -- --matrix hit --label ed0 --rows 10k-deep --edits --flick
output_has "says so" "--edits with --flick or --return"
/bin/rm -rf "$ROOT/run"

section "measure_open_path.sh: the return"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --return
output_has "says so" "--flick, --return,"
expect_measure "it needs an art store that starts empty" 1 -- --matrix hit --label r0 --rows 10k-deep --return
output_has "says so" "--return needs --no-art-store"
expect_measure "and it isn't for a flick's label" 1 -- --matrix hit --label r0 --rows 10k-deep --no-art-store --flick --return
output_has "says so" "--return and --flick"
expect_measure "or a cut one" 1 -- --matrix hit --label r0 --rows 10k-deep --no-art-store --no-volume --return
output_has "says so" "--return with --no-volume"
expect_measure "a fixture row" 0 -- --matrix hit --label r1 --rows 10k-deep --no-art-store --return
same "it follows the last revisit, on the target, at its anchor" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][-1]; print(t["kind"], t["label"], t["anchor"], t["expect"], t["expect_art"])' "$ROOT/out/r1.10k-deep.r1.app.a1/plan.json")" \
    "return 10k deep any miss"
same "a flick that goes nowhere comes first, for what's left of overscan" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][-2]; print(t["kind"], t["visit"], t["steps"], t["step_ms"], t["step_points"])' "$ROOT/out/r1.10k-deep.r1.app.a1/plan.json")" \
    "flick settle 1 15000 0"
if grep -q '^## Flick' "$ROOT/out/r1.report.md"; then bad "that wait is in the flick table"; else ok; fi
same "its fetches are slower than leaving" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["art_fault"])' "$ROOT/out/r1.10k-deep.r1.app.a1/plan.json")" \
    "{'delay_ms': 1000}"
same "the first visiting launch has none, and no delay" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); print(sum(t["kind"] == "return" for t in p["trials"]), "art_fault" in p)' "$ROOT/out/r1.prime.a1/plan.json")" "0 False"
if grep -q '^## Art after a return' "$ROOT/out/r1.report.md"; then ok; else bad "no return table in the report"; fi
expect_measure "a delay of its own stays" 0 -- --matrix hit --label r2 --rows 10k-deep --no-art-store --return --art-fault delay_ms=200,answer=noart --dry-run
expect_measure "a real playlist's row" 0 -- --matrix hit --label r3 --rows cached-saved --no-art-store --return
same "has none: it has no other fixture to come back from" \
    "$(python3 -I -c 'import json, sys; print([t["kind"] for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/r3.cached-saved.r1.app.a1/plan.json")" \
    "['cold']"
/bin/rm -rf "$ROOT/run"

section "measure_open_path.sh: the shadow check"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --shadow
output_has "says so" "--shadow, --inflight, --estimated, --knob, --listops, --background-builder, --builder-switch, --builder-inflight or --panels"
expect_measure "it needs a label" 1 -- --shadow
output_has "says so" "--label is required"
expect_measure "and no matrix" 1 -- --shadow --label s0 --matrix hit
output_has "says so" "take a label and no matrix"
expect_measure "and it's one or the other" 1 -- --shadow --inflight --label s0
output_has "says so" "not both"
expect_measure "a dry run" 0 -- --shadow --label sdry --dry-run
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "the report" "probe_report.py"
same "it writes nothing" "$(launch_folders sdry)" "0"
expect_measure "the launch" 0 -- --shadow --label s1
same "one launch" "$(launch_folders s1)" "1"
same "waits out the host's switch, then every target" \
    "$(python3 -I -c 'import json, sys; print([(t["kind"], t["label"]) for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/s1.shadow.r1.app.a1/plan.json")" \
    "[('quiet', '10k'), ('shadow', '50k'), ('shadow', '10k'), ('shadow', 'p4'), ('shadow', 'p2'), ('shadow', 'cached')]"
same "a real playlist by GUID, no name" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][3]; print("name" in t, t["guid"])' "$ROOT/out/s1.shadow.r1.app.a1/plan.json")" \
    "False 11111111-0000-0000-0000-000000000004"
if grep -q '^## Shadow check' "$ROOT/out/s1.report.md"; then ok; else bad "no shadow table in the report"; fi
if grep -q 'S18 can read through metadb_v2' "$ROOT/out/s1.report.md"; then ok; else bad "the report doesn't say what S18 can do"; fi
same "a row per target and patterns" "$(grep -c '^| [a-z0-9]* | [a-z]* | 116 |' "$ROOT/out/s1.report.md")" "10"
same "and the matrix line" "$(sed -n 3p "$ROOT/out/s1.report.md" | cut -d. -f1)" "Matrix: shadow"
expect_measure "a rerun has nothing to do" 0 -- --shadow --label s1
output_has "says so" "Nothing to run."
same "no second launch" "$(launch_folders s1)" "1"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the in-flight shutdown trial"
report_of() { cat "$ROOT/out/$1.report.md"; }
inflight_status() { sed -n 's/^quit=//p' "$ROOT/out/$1/measure.done"; }
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --inflight
expect_measure "it takes no rows" 1 -- --inflight --label i0 --rows 50k-none
expect_measure "a dry run" 0 -- --inflight --label idry --dry-run
output_has "the reset before a try" "probe_sandbox.sh reset"
output_has "no layout file and no anchor, on the other fixture" "probe_sandbox.sh prepare-run --active"
output_has "no anchor" "--no-anchor"
output_has "the check of the quit" "probe_sandbox.sh quit-check idry.inflight.r1.app.a1"
output_has "what it may take" "up to 3"
same "it writes nothing" "$(launch_folders idry)" "0"

expect_measure "an overlap on the first try" 0 -- --inflight --label i1
same "one launch" "$(launch_folders i1)" "1"
same "a quit in its query takes no in-process census, so measure.done says incomplete" \
    "$(sed -n 's/^census=//p' "$ROOT/out/i1.inflight.r1.app.a1/measure.done")" "incomplete"
output_has "and its line says why" "census: incomplete: no in-process census: the in-flight trial quits in its query"
same "with no census line from the probe" "$(cat "$ROOT"/out/i1.inflight.r1.app.a1/events-*.tsv | grep -c '^# census_')" "0"
same "waits out the host's switch, then opens the fixture" \
    "$(python3 -I -c 'import json, sys; print([(t["kind"], t["label"]) for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/i1.inflight.r1.app.a1/plan.json")" \
    "[('quiet', '10k'), ('inflight', '50k')]"
same "it counts as quit clean" "$(inflight_status i1.inflight.r1.app.a1)" "clean"
output_has "says so" "the quit overlapped a query"
if report_of i1 | grep -q '^## In-flight shutdown'; then ok; else bad "no in-flight table in the report"; fi
if report_of i1 | grep -q '^Pass on try 1:'; then ok; else bad "the report doesn't say it passed"; fi
expect_measure "a rerun has nothing to do" 0 -- --inflight --label i1
same "no second launch" "$(launch_folders i1)" "1"
same "no second reset" "$(resets_in i1)" "1"

echo inflight_no_overlap_once > "$FAKE/app_mode"
/bin/rm -f "${FAKE:?}/inflight_seen"
expect_measure "no overlap, then one" 0 -- --inflight --label i2
same "two launches" "$(launch_folders i2)" "2"
same "each on a fresh copy" "$(resets_in i2)" "2"
output_has "the first says so" "Try 1: its query had come back"
if report_of i2 | grep -q '^Pass on try 2:'; then ok; else bad "the report doesn't say which try passed"; fi

echo inflight_no_overlap > "$FAKE/app_mode"
expect_measure "no overlap in three tries is a failure" 2 -- --inflight --label i3
same "three launches" "$(launch_folders i3)" "3"
output_has "says so" "no overlap in 3 tries"
if report_of i3 | grep -q '^FLAG: no try showed'; then ok; else bad "the report doesn't flag it"; fi

# The guard: no mark and no error, which the probe doesn't write. What it does write is the next one.
echo inflight_no_quit > "$FAKE/app_mode"
expect_measure "no quit asked for" 2 -- --inflight --label i4
output_has "says so" "no quit_requested"

echo inflight_no_query > "$FAKE/app_mode"
expect_measure "no query at all stops it" 2 -- --inflight --label i4q
same "with no second go" "$(launch_folders i4q)" "1"
output_has "says which" "reason=no_query_in_flight"
output_has "and that it couldn't run" "a trial couldn't run"

echo inflight_crash > "$FAKE/app_mode"
expect_measure "a crash report twice is a failure" 2 -- --inflight --label i5
same "two attempts" "$(launch_folders i5)" "2"
same "neither counts" "$(find "$ROOT/out" -path "$ROOT/out/i5.*" -name measure.done | wc -l | tr -d ' ')" "0"
output_has "under the rule" "failed twice"
/bin/rm -f "${FAKE_HOME:?}"/Library/Logs/DiagnosticReports/foobar2000-*

echo inflight_crash_once > "$FAKE/app_mode"
expect_measure "a crash report once gets a second go" 0 -- --inflight --label i6
same "two attempts" "$(launch_folders i6)" "2"
same "the second counts" "$(inflight_status i6.inflight.r1.app.a2)" "clean"
/bin/rm -f "${FAKE_HOME:?}"/Library/Logs/DiagnosticReports/foobar2000-*

echo inflight_other_crash > "$FAKE/app_mode"
expect_measure "another process's report is no one's fault here" 0 -- --inflight --label i7
/bin/rm -f "${FAKE_HOME:?}"/Library/Logs/DiagnosticReports/foobar2000-*

echo inflight_no_on_quit > "$FAKE/app_mode"
expect_measure "no on_quit is a failure" 2 -- --inflight --label i8
output_has "under the rule" "failed twice"
if grep -q 'never reached its on_quit' "$ROOT/out/i8.log"; then ok; else bad "the log doesn't say what quit-check found"; fi
/bin/rm -f "${FAKE:?}/app_mode" "${FAKE:?}/inflight_seen"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the estimated state, held"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --estimated
expect_measure "it takes no rows" 1 -- --estimated --label e0 --rows 50k-none
output_has "says so" "take a label and no matrix"
expect_measure "it's one or another" 1 -- --estimated --inflight --label e0
output_has "says so" "not both"
expect_measure "a dry run" 0 -- --estimated --label edry --dry-run
output_has "two launches" "Two launches"
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "the deep anchors, on the other fixture" "--anchor"
output_has "its provider" "--decorator"
output_has "the second launch's check of the quit" "probe_sandbox.sh quit-check edry.estimated.r2.app.a1"
output_has "where the images land" "edry.estimated.r1.app.a<n>/estimated-*.png"
if printf '%s\n' "$OUTPUT" | grep -q 'quit-check edry.estimated.r1'; then bad "the first launch doesn't quit with work out"; else ok; fi
same "it writes nothing" "$(launch_folders edry)" "0"

expect_measure "both launches" 0 -- --estimated --label e1
same "two" "$(launch_folders e1)" "2"
same "each on a fresh copy" "$(resets_in e1)" "2"
same "the first waits out the host's switch, then opens the fixture at each style" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"]; print([(x["kind"], x["label"]) for x in t], t[1]["styles"], t[1]["anchor_seed"], t[1]["settings"], "quit_held" in t[1])' "$ROOT/out/e1.estimated.r1.app.a1/plan.json")" \
    "[('quiet', '10k'), ('estimated', '50k')] [0, 1, 2, 3] 40000 {'glass_background': 0} False"
same "the second quits where it's held" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][1]["quit_held"])' "$ROOT/out/e1.estimated.r2.app.a1/plan.json")" "True"
same "with the provider asked for" "$(cat "$FAKE/estimated_env")" "1"
same "and no other launch has it" "$(grep -c 'SPL_PROBE_DECORATOR=1' "$FAKE/open.log")" "2"
same "only the second counts as a quit" "$(inflight_status e1.estimated.r1.app.a1)|$(inflight_status e1.estimated.r2.app.a1)" "|clean"
exists "the first launch's shots" "$ROOT/out/e1.estimated.r1.app.a1/estimated-1-style3-below.png"
output_has "it says where they are" "e1.estimated.r1.app.a1/estimated-*.png"
output_has "and that both passed" "Launch 2: pass"
if report_of e1 | grep -q '^## Estimated groups, held'; then ok; else bad "no section in the report"; fi
if report_of e1 | grep -q 'An estimated header draws as a blank band with no text, time, badge, line or art | pass'; then ok; else bad "the report doesn't pass the band"; fi
same "and the matrix line" "$(sed -n 3p "$ROOT/out/e1.report.md" | cut -d. -f1)" "Matrix: estimated"
expect_measure "a rerun has nothing to do" 0 -- --estimated --label e1
same "no third launch" "$(launch_folders e1)" "2"

echo estimated_bad > "$FAKE/app_mode"
expect_measure "a check that fails is a failure" 2 -- --estimated --label e2
same "with both launches kept" "$(launch_folders e2)" "2"
output_has "says which" "Launch 1: fail: An estimated header draws as a blank band"
output_has "and where to look" "Estimated groups, held"
if report_of e2 | grep -q 'An estimated header draws as a blank band with no text, time, badge, line or art | FAIL'; then ok; else bad "the report doesn't fail the band"; fi

echo estimated_stuck > "$FAKE/app_mode"
expect_measure "a held worker the quit waited out is a failure" 2 -- --estimated --label e3
output_has "says which" "Launch 2: fail: A quit with the worker held"
/bin/rm -f "${FAKE:?}/app_mode" "${FAKE:?}/estimated_env"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the knob held"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --knob
output_has "says so" "--estimated, --knob,"
expect_measure "it takes no rows" 1 -- --knob --label k0 --rows 50k-none
output_has "says so" "take a label and no matrix"
expect_measure "it's one or another" 1 -- --knob --estimated --label k0
output_has "says so" "not both"
expect_measure "a dry run" 0 -- --knob --label kdry --dry-run
output_has "one launch" "One launch"
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "the deep anchors, on the other fixture" "--anchor"
if printf '%s\n' "$OUTPUT" | grep -q -- '--decorator'; then bad "no provider: nothing here looks at one"; else ok; fi
if printf '%s\n' "$OUTPUT" | grep -q 'quit-check kdry'; then bad "the launch doesn't quit with work out"; else ok; fi
same "it writes nothing" "$(launch_folders kdry)" "0"

expect_measure "the launch" 0 -- --knob --label k1
same "one" "$(launch_folders k1)" "1"
same "on a fresh copy" "$(resets_in k1)" "1"
same "it waits out the host's switch, then opens the other fixture at its deep anchor, with no file" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"]; print([(x["kind"], x["label"]) for x in t], t[1]["anchor_seed"], t[1]["expect"])' "$ROOT/out/k1.knob.r1.app.a1/plan.json")" \
    "[('quiet', '10k'), ('knob', '50k')] 40000 miss"
same "and doesn't count as a quit" "$(inflight_status k1.knob.r1.app.a1)" ""
output_has "it passed" "Knob held: pass"
if report_of k1 | grep -q '^## Knob held'; then ok; else bad "no section in the report"; fi
if report_of k1 | grep -q 'Nothing committed while it was held | pass'; then ok; else bad "the report doesn't pass the hold"; fi
if report_of k1 | grep -q 'Anchor drift at that commit is 0.00 | pass'; then ok; else bad "the report doesn't pass the drift"; fi
same "and the matrix line" "$(sed -n 3p "$ROOT/out/k1.report.md" | cut -d. -f1)" "Matrix: knob"
expect_measure "a rerun has nothing to do" 0 -- --knob --label k1
same "no second launch" "$(launch_folders k1)" "1"

echo knob_bad > "$FAKE/app_mode"
expect_measure "a check that fails is a failure" 2 -- --knob --label k2
same "with the launch kept" "$(launch_folders k2)" "1"
output_has "says which" "Knob held: fail: The correction came back while the knob was held, and waited"
output_has "and where to look" "\"Knob held\""
if report_of k2 | grep -q 'Nothing committed while it was held | FAIL'; then ok; else bad "the report doesn't fail the hold"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: list operations"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --listops
output_has "says so" "--knob, --listops,"
expect_measure "it takes no rows" 1 -- --listops --label l0 --rows 50k-none
output_has "says so" "take a label and no matrix"
expect_measure "nor a reused copy" 1 -- --listops --label l0 --reuse-run
output_has "says so" "--listops with --reuse-run: it always runs on a fresh copy"
expect_measure "it's one or another" 1 -- --listops --knob --label l0
output_has "says so" "not both"
expect_measure "a dry run" 0 -- --listops --label ldry --dry-run
output_has "one launch" "One launch on a fresh run copy"
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "the 10k fixture made active" "probe_sandbox.sh prepare-run --active"
if printf '%s\n' "$OUTPUT" | grep -q -- '--anchor'; then bad "no anchor: nothing here opens at one"; else ok; fi
if printf '%s\n' "$OUTPUT" | grep -q -- '--decorator'; then bad "no provider: nothing here looks at one"; else ok; fi
output_has "the report" "probe_report.py"
same "it writes nothing" "$(launch_folders ldry)" "0"

expect_measure "the launch" 0 -- --listops --label l1
same "one" "$(launch_folders l1)" "1"
same "on a fresh copy" "$(resets_in l1)" "1"
same "a census before it and after" "$(ls "$ROOT/out/l1.listops.r1.app.a1" | grep -cE '^census-(before|after)[.]txt$')" "2"
same "untouched, in measure.done" "$(sed -n 's/^census=//p' "$ROOT/out/l1.listops.r1.app.a1/measure.done")" "untouched"
output_has "and on its line" "census untouched"
same "the census takes base's playlist over the 10k fixture's seed (W2d)" \
    "$(awk '$1 == "active" { print $2, $4, $5, $6 }' "$ROOT/out/l1.listops.r1.app.a1/census-before.txt")" "index=0 from=base base=0 config=6"
if report_of l1 | grep -q '^## Profile census'; then ok; else bad "no census section in the report"; fi
same "it waits out the host's switch, then works from the 10k fixture" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"]; print([(x["kind"], x["label"]) for x in t], t[1]["name"])' "$ROOT/out/l1.listops.r1.app.a1/plan.json")" \
    "[('quiet', '10k'), ('listops', '10k')] probe 10k"
output_has "its summary" "List operations: 33 steps, 33 driven, 0 not driven; checks 6 of 6 pass; playlist_insert_items gave the first index: yes; ended ok"
output_has "and how to hold it against another label" "--label l1 --compare <label>"
if report_of l1 | grep -q '^## List operations'; then ok; else bad "no section in the report"; fi
same "and the matrix line" "$(sed -n 3p "$ROOT/out/l1.report.md" | cut -d. -f1)" "Matrix: listops"
expect_measure "a rerun has nothing to do" 0 -- --listops --label l1
same "no second launch" "$(launch_folders l1)" "1"

expect_measure "another label" 0 -- --listops --label l2
same "on a fresh copy of its own" "$(resets_in l2)" "1"
COMPARED="$(python3 -I -B "$(dirname "$DRIVER")/probe_report.py" "$ROOT/out" --label l2 --compare l1 2>&1)"
same "the two compare the same, field for field: exit 0" "$?" "0"
if grep -q 'List operations: the same as l1, field for field.' <<< "$COMPARED"; then ok; else bad "the comparison says: $COMPARED"; fi
if report_of l2 | grep -q '^### Compared with l1'; then ok; else bad "no comparison in the report"; fi

echo listops_error > "$FAKE/app_mode"
expect_measure "a step that doesn't settle is a failure" 2 -- --listops --label l3
output_has "says so" "a trial couldn't run"
output_has "which" "reason=not_settled"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

touch "$FAKE/app_guard"
expect_measure "a guard stop fails a launch with no verdict of its own (K2)" 2 -- --listops --label l4
output_has "says so" "the playback guard stopped playback in the sandbox: l4.listops.r1.app.a1"
output_has "with its line" "stop why=starting"
same "and the launch doesn't count" "$(ls "$ROOT/out/l4.listops.r1.app.a1" | grep -c '^measure[.]done$')" "0"
same "no second try" "$(launch_folders l4)" "1"
/bin/rm -f "${FAKE:?}/app_guard"
/bin/rm -rf "${ROOT:?}/run"

echo guard_crash_once > "$FAKE/app_mode"
expect_measure "a guard stop in a launch that then failed ends the run, no retry (K2, BC-F)" 2 -- --listops --label l4c
output_has "the failed launch's line" "l4c.listops.r1.app.a1: FAILED with exit"
output_has "then the guard" "the playback guard stopped playback in the sandbox: l4c.listops.r1.app.a1"
output_has "with its line" "stop why=starting"
if grep -q "Retrying once" <<< "$OUTPUT"; then bad "a failed launch with a guard line was retried"; else ok; fi
same "one attempt" "$(launch_folders l4c)" "1"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the census"
census_done() { sed -n 's/^census=//p' "$ROOT/out/$1.listops.r1.app.a1/measure.done"; }
echo census_prop > "$FAKE/app_mode"
expect_measure "a write the census sees fails no launch" 0 -- --listops --label cs1
same "but measure.done says so" "$(census_done cs1)" "changed"
output_has "and its line, with what" "census: changed: keys:user on 1 playlist"
if report_of cs1 | grep -qF -- '- listops r1 app: profile census changed: keys:user on 1 playlist'; then ok; else bad "the report doesn't flag the census"; fi
echo census_browsing > "$FAKE/app_mode"
expect_measure "a jl.browsing key" 0 -- --listops --label cs2
output_has "says what" "census: changed: jl_browsing (rows in config.sqlite, 0 before, 1 after); jl:enabled (added); jl_browsing_live (keys in the store at the plan's end 1, rows before 0)"
echo census_lock > "$FAKE/app_mode"
expect_measure "a lock at the plan's end" 0 -- --listops --label cs3
output_has "says what" "census: changed: lock:5b3ff6d18de242a6:0x40 on 1 playlist (a user playlist)"
echo census_old > "$FAKE/app_mode"
expect_measure "a probe build from before W1" 0 -- --listops --label cs4
same "is incomplete in process" "$(census_done cs4)" "incomplete"
# W2d, with the repo's host deltas file: the host's write at quit on the playlist active at launch, not the seed's.
echo census_host > "$FAKE/app_mode"
expect_measure "the host saves the playlist active at launch" 0 -- --listops --label cs5
same "untouched" "$(census_done cs5)" "untouched"
output_has "and its line names what was allowed" "census untouched"
same "the verdict says what" "$(python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --census-verdict "$ROOT/out/cs5.listops.r1.app.a1")" \
    "untouched (host deltas allowed: content:active on 1 playlist)"
echo census_other > "$FAKE/app_mode"
expect_measure "the same on another user playlist" 0 -- --listops --label cs6
same "changed" "$(census_done cs6)" "changed"
output_has "says what" "census: changed: content:user on 1 playlist"
# On a copy a launch has used: styles' second and third launches run on the one its first visiting launch left, whose
# config.sqlite the host wrote with a fixture's index in it, and the host's write still lands on base's playlist.
echo census_host > "$FAKE/app_mode"
expect_measure "the host's write on a copy a launch has used" 0 -- --styles --label cs7
same "three launches on one copy" "$(launch_folders cs7) $(resets_in cs7)" "3 1"
same "each untouched" "$(for name in prime.a1 styles-10k.r1.app.a1 styles-50k.r1.app.a1; do sed -n 's/^census=//p' "$ROOT/out/cs7.$name/measure.done"; done | xargs)" \
    "untouched untouched untouched"
same "the second takes base's playlist, not the seed nor what the first saved" \
    "$(awk '$1 == "active" { print $2, $4, $5, $6 }' "$ROOT/out/cs7.styles-10k.r1.app.a1/census-before.txt")" "index=0 from=base base=0 config=7"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the mount census (K19)"
printf '%s\n' '//probeuser@probehost.local/music on /Volumes/fakemusic (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/mount_smb"
printf '%s\n' '//probeuser@10.9.8.7/music on /Volumes/fakemusic-1 (smbfs, nodev, nosuid, quarantine, mounted by probeuser)' > "$FAKE/app_add_mount"
expect_measure "a mount the launch left fails nothing" 0 -- --listops --label mo1
output_has "the launch's line says so" ", mounts=new:/Volumes/fakemusic-1"
same "and measure.done" "$(sed -n 's/^mounts=//p' "$ROOT/out/mo1.listops.r1.app.a1/measure.done")" "new:/Volumes/fakemusic-1"
if report_of mo1 | grep -qF -- '- listops r1 app: mounts=new:/Volumes/fakemusic-1, a mount of the music share that wasn'"'"'t there before the launch'; then
    ok
else
    bad "the report doesn't flag the new mount"
fi
if grep -rqE 'probehost|probeuser|10\.9\.8\.7' "$ROOT/out/mo1.listops.r1.app.a1" "$ROOT/out/mo1.report.md" "$ROOT/out/mo1.log" || grep -qE 'probehost|probeuser|10\.9\.8\.7' <<< "$OUTPUT"; then
    bad "a host or the user reached a file or a line"
else
    ok
fi
grep -q '/Volumes/fakemusic-1' "$FAKE/mount_smb" && ok || bad "something unmounted the new mount"
/bin/rm -f "${FAKE:?}/app_add_mount" "${FAKE:?}/mount_smb"
/bin/rm -rf "${ROOT:?}/run"

# A launch check_trials rejects (the host's switch first) and runs again still says it left a new mount: on its line and in
# the report, which leaves the attempt out (BC-F).
printf '%s\n' '//probeuser@probehost.local/music on /Volumes/fakemusic (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/mount_smb"
printf '%s\n' '//probeuser@10.9.8.7/music on /Volumes/fakemusic-1 (smbfs, nodev, nosuid, quarantine, mounted by probeuser)' > "$FAKE/app_add_mount"
echo host_first_once > "$FAKE/app_mode"
expect_measure "a rejected launch's new mount" 0 -- --matrix full --label mo2 --rows p4-saved
output_has "the rejected launch's line" "mo2.p4-saved.r1.os.a1: doesn't count, after"
if grep "mo2.p4-saved.r1.os.a1: doesn't count" <<< "$OUTPUT" | grep -qF ", mounts=new:/Volumes/fakemusic-1. See"; then ok; else bad "the rejected launch's line lacks its new mount"; fi
absent "it isn't done" "$ROOT/out/mo2.p4-saved.r1.os.a1/measure.done"
if report_of mo2 | grep -qF -- '- p4-saved r1 os, attempt 1 (left out): mounts=new:/Volumes/fakemusic-1, a mount of the music share that wasn'"'"'t there before the launch'; then
    ok
else
    bad "the report doesn't flag the rejected attempt's new mount"
fi
/bin/rm -f "${FAKE:?}/app_add_mount" "${FAKE:?}/mount_smb" "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the panels"
PL="$(dirname "$DRIVER")/layouts"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --panels
output_has "says so" "--builder-inflight or --panels"
expect_measure "it needs a layout" 1 -- --panels --label p0
output_has "says so" "--panels needs --layout"
expect_measure "a layout with no --panels" 1 -- --matrix hit --label p0 --layout "$PL/shell-typed.txt"
output_has "says so" "go with --panels"
expect_measure "nor a hold" 1 -- --knob --label p0 --hold 5
expect_measure "nor a component" 1 -- --listops --label p0 --add-component foo_jl_shell
expect_measure "a hold that isn't seconds" 1 -- --panels --label p0 --layout "$PL/shell-typed.txt" --hold soon
output_has "says so" "--hold takes whole seconds"
expect_measure "a hold past the limit" 1 -- --panels --label p0 --layout "$PL/shell-typed.txt" --hold 601
output_has "says so" "at most 600 s"
expect_measure "it takes no rows" 1 -- --panels --label p0 --layout "$PL/shell-typed.txt" --rows 10k-deep
output_has "says so" "--panels takes a label"
expect_measure "nor a reused copy" 1 -- --panels --label p0 --layout "$PL/shell-typed.txt" --reuse-run
expect_measure "nor the volume cut" 1 -- --panels --label p0 --layout "$PL/shell-typed.txt" --no-volume
expect_measure "it's one or another" 1 -- --panels --knob --label p0 --layout "$PL/shell-typed.txt"
output_has "says so" "not both"
expect_measure "one component" 1 -- --panels --label p0 --layout "$PL/shell-tabs.txt" --add-component foo_jl_shell --add-component foo_jl_shell
output_has "says so" "one --add-component"
expect_measure "a dry run" 0 -- --panels --label pdry --layout "$PL/shell-tabs.txt" --add-component foo_jl_shell --no-art-store --hold 15 --dry-run
output_has "one launch" "One launch on a fresh run copy with the layout shell-tabs.txt and foo_jl_shell"
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "the copy's layout, component and store" "probe_sandbox.sh prepare-run --layout $PL/shell-tabs.txt --add-component foo_jl_shell --no-art-store"
output_has "the launch" "pdry.panels.r1.app.a1: panels, held 15 s"
output_has "D24" "prefs-diff pdry.panels.r1.app.a1 --restore"
output_has "the daily files" "manifest-diff pdry.panels.r1.app.a1"
output_has "its quit checked" "probe_sandbox.sh quit-check pdry.panels.r1.app.a1"
output_has "where the images land" "pdry.panels.r1.app.a<n>/panels-<step>.png"
if printf '%s\n' "$OUTPUT" | grep -q -- '--decorator'; then bad "no provider: nothing here looks at one"; else ok; fi
if printf '%s\n' "$OUTPUT" | grep -q -- '--anchor'; then bad "no anchor: it opens what base opens"; else ok; fi
same "it writes nothing" "$(launch_folders pdry)" "0"

expect_measure "the launch" 0 -- --panels --label p1 --layout "$PL/shell-tabs.txt" --add-component foo_jl_shell --no-art-store --hold 3
same "one" "$(launch_folders p1)" "1"
same "on a fresh copy" "$(resets_in p1)" "1"
same "the plan: the panels trial alone, with its hold" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); print([(x["kind"], x["hold_s"]) for x in p["trials"]], p["matrix"])' "$ROOT/out/p1.panels.r1.app.a1/plan.json")" \
    "[('panels', 3)] panels"
same "its quit checked" "$(inflight_status p1.panels.r1.app.a1)" "clean"
if /usr/bin/cmp -s "$PL/shell-tabs.txt" "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt"; then ok; else bad "the run copy's layout isn't the template"; fi
exists "the shell in the run copy" "$ROOT/run/Library/foobar2000-v2/user-components/foo_jl_shell/foo_jl_shell.component/Contents/MacOS/foo_jl_shell"
exists "the window's images" "$ROOT/out/p1.panels.r1.app.a1/panels-resize.png"
output_has "its summary" "Panels: 2 panels (0 host=0, 1 host=1); 4 of 4 steps settled; 4 window captures; resize: panel 1, column 0"
output_has "where the images are" "p1.panels.r1.app.a1/panels-*.png"
if report_of p1 | grep -q '^## Panels'; then ok; else bad "no section in the report"; fi
if report_of p1 | grep -q '^Held 3 s after the last step, window 77.$'; then ok; else bad "the report doesn't say the hold"; fi
same "and the matrix line" "$(sed -n 3p "$ROOT/out/p1.report.md" | cut -d. -f1)" "Matrix: panels"
same "the copy is the label's" "$(cat "$ROOT/run/.measure_owner")" "p1.panels"
expect_measure "a rerun has nothing to do" 0 -- --panels --label p1 --layout "$PL/shell-tabs.txt" --add-component foo_jl_shell
same "no second launch" "$(launch_folders p1)" "1"
expect_measure "no timing on that copy" 1 -- --matrix hit --label p1x --reuse-run
output_has "says so" "a run copy a --panels launch had"
expect_measure "a dry run says so too" 0 -- --matrix hit --label p1x --reuse-run --dry-run
output_has "and goes on with blanks" "a run copy a --panels launch had"

echo panels_timeout > "$FAKE/app_mode"
expect_measure "a step that ran out of time is in the record, not a failed launch" 0 -- --panels --label p2 --layout "$PL/shell-typed.txt"
output_has "the summary says it" "failed: step header didn't settle in 30 s"
if report_of p2 | grep -q "the panels trial, panels r1 app: step header didn't settle in 30 s"; then ok; else bad "the report doesn't flag it"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: bound panels (W2)"
BOUND_10K="AAAAAAAA-0000-0000-0000-000000000000"
plan_bound() { python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][0]; print(t.get("bound_steps"), t.get("bound_layout"), t["f10k"], t["f50k"])' "$1"; }
expect_measure "a dry run of the pair" 0 -- --panels --label pbdry --layout "$PL/bound-pair.txt" --dry-run
output_has "the bound steps in its line" "pbdry.panels.r1.app.a1: panels, held 0 s, then the bound steps"
output_has "the template to prepare-run, which fills it in" "probe_sandbox.sh prepare-run --layout $PL/bound-pair.txt"
same "it writes nothing" "$(launch_folders pbdry)" "0"
cp "$PL/bound-pair.txt" "$FAKE/bound-other.txt"
expect_measure "a layout with placeholders under another name" 1 -- --panels --label pb0 --layout "$FAKE/bound-other.txt"
output_has "says so" "bound-pair.txt, bound-mixed.txt or bound-one.txt"
expect_measure "the pair" 0 -- --panels --label pb1 --layout "$PL/bound-pair.txt"
same "the plan asks for the bound steps, and names the fixtures" "$(plan_bound "$ROOT/out/pb1.panels.r1.app.a1/plan.json")" \
    "1 pair {'name': 'probe 10k'} {'name': 'probe 50k'}"
same "the run copy's layout has base's GUIDs" "$(grep -c "jl_bind=guid:{$BOUND_10K}" "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "1"
output_has "its verdict" "Bound panels, the bound verdict: pass"
output_has "the binds in the summary" "binds: 0 guid/braces/f10k, 1 guid/braces/f50k"
if report_of pb1 | grep -q '^The bound verdict: pass\.$'; then ok; else bad "no bound verdict in the report"; fi
expect_measure "the mixed one" 0 -- --panels --label pb2 --layout "$PL/bound-mixed.txt"
output_has "its verdict" "Bound panels, the mixed verdict: pass"
expect_measure "bound-one as a panels launch: the steps, no verdict" 0 -- --panels --label pb3 --layout "$PL/bound-one.txt"
same "the plan says one" "$(plan_bound "$ROOT/out/pb3.panels.r1.app.a1/plan.json" | cut -d' ' -f1-2)" "1 one"
if grep -q 'Bound panels, the' <<< "$OUTPUT"; then bad "bound-one has no verdict"; else ok; fi
expect_measure "a plain layout asks for no bound steps, and names the fixtures for ref" 0 -- --panels --label pb4 --layout "$PL/shell-typed.txt"
same "its plan" "$(plan_bound "$ROOT/out/pb4.panels.r1.app.a1/plan.json")" "None None {'name': 'probe 10k'} {'name': 'probe 50k'}"
echo bound_follow > "$FAKE/app_mode"
expect_measure "panels that show the active playlist fail the pair (the negative control's shape)" 2 -- --panels --label pb5 --layout "$PL/bound-pair.txt"
output_has "on what they show" "Bound panels, the bound verdict: fail: Each panel shows the playlist its jl_bind names, with text_ok 1, at every bound step"
output_has "and exits" "a check of the bound verdict failed"
expect_measure "and the mixed one" 2 -- --panels --label pb6 --layout "$PL/bound-mixed.txt"
output_has "on what they show" "Each panel shows its own playlist, with text_ok 1, at every bound step"
if report_of pb5 | grep -q '^- the bound verdict, panels r1 app: '; then ok; else bad "the report doesn't flag the failed verdict"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the bound edits (W2)"
expect_measure "--bound alone" 1 -- --bound --label be0
output_has "says so" "--bound goes with --edits"
expect_measure "not with a matrix" 1 -- --edits --bound --matrix hit --label be0
output_has "says so" "--edits --bound takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the panels" 1 -- --edits --bound --panels --layout "$PL/bound-one.txt" --label be0
expect_measure "it needs a label" 1 -- --edits --bound
expect_measure "a dry run" 0 -- --edits --bound --label bedry --dry-run
output_has "one launch" "One launch on a fresh run copy with bound-one.txt and the 50k fixture active"
output_has "bound-one's layout, the 50k fixture active, both at their deep anchors" \
    "probe_sandbox.sh prepare-run --layout $PL/bound-one.txt --active 7 --anchor $GUID_10K 8000 0.0 --anchor $GUID_50K 40000 0.0"
output_has "the launch" "bedry.bound-10k.r1.app.a1: quiet 50k, edits bound-10k"
output_has "the verdict to come" "probe_report.py --bound-edits-verdict"
same "it writes nothing" "$(launch_folders bedry)" "0"
expect_measure "the launch" 0 -- --edits --bound --label be1
same "the plan: a quiet trial, then the bound edits on the 10k fixture with the 50k one active" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print([x["kind"] for x in t], t[1]["name"], t[1]["bound"], t[1]["active"], t[1]["replace_with"], p["matrix"])' "$ROOT/out/be1.bound-10k.r1.app.a1/plan.json")" \
    "['quiet', 'edits'] probe 10k 1 {'name': 'probe 50k'} {'name': 'probe 50k'} bound-edits"
output_has "its verdict" "Bound edits: pass"
same "the run copy's layout has base's GUIDs" "$(grep -c "jl_bind=guid:{$BOUND_10K}" "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "1"
if report_of be1 | grep -q '^The bound edits verdict: pass\.$'; then ok; else bad "no bound edits verdict in the report"; fi
same "the other replaces shown, not judged" "$(report_of be1 | grep -cE '^\| bound-10k \| replace (through playlist_update_content|with as many tracks) \| 1 \| .* \| not judged \|$')" "2"
expect_measure "a rerun has nothing to do" 0 -- --edits --bound --label be1
same "no second launch" "$(launch_folders be1)" "1"
expect_measure "no timing on that copy, which holds bound-one's layout" 1 -- --matrix hit --label be1x --reuse-run
output_has "says so" "a run copy a --panels launch had (or --edits --bound, --router, --roles, --browser, --welcome, --browsing-hidden, --prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo bound_follow > "$FAKE/app_mode"
expect_measure "a panel that shows the active playlist fails it" 2 -- --edits --bound --label be2
output_has "says which" "Bound edits: fail: The trial ran to its end, every step settled; The panel showed the 10k fixture, and all of it, with the 50k fixture active throughout; The full replace held X1's rule (D11)"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the router (W12)"
expect_measure "not with a matrix" 1 -- --router --matrix hit --label ro0
output_has "says so" "--router takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the bound edits" 1 -- --router --edits --bound --label ro0
expect_measure "nor the panels" 1 -- --router --panels --layout "$PL/bound-one.txt" --label ro0
expect_measure "nor a reused copy" 1 -- --router --reuse-run --label ro0
expect_measure "nor a style" 1 -- --router --style grid --label ro0
expect_measure "it needs a label" 1 -- --router
expect_measure "a dry run" 0 -- --router --label rodry --dry-run
output_has "launch 1" "Launch 1 on a fresh run copy with the 10k fixture active and Browsing pinned on"
output_has "launch 2 (W15)" "Launch 2 on a fresh run copy with role-trio.txt, the 10k fixture active and Browsing pinned on"
output_has "launch 1: the 10k fixture made active, and nothing else prepared" "probe_sandbox.sh prepare-run --active"
output_has "launch 2 with role-trio.txt (W15, S21)" "probe_sandbox.sh prepare-run --layout $PL/role-trio.txt --active"
same "role-trio.txt: browsing-hidden.txt's plain panel and role-pair's two" "$(cat "$PL/role-trio.txt")" "$(cat "$PL/browsing-hidden.txt")"
if printf '%s\n' "$OUTPUT" | grep -q -e '--anchor'; then bad "no anchor for the router"; else ok; fi
same "one layout, launch 2's" "$(printf '%s\n' "$OUTPUT" | grep -c -e '--layout')" "1"
output_has "the launch" "rodry.router.r1.app.a1: router: ensure, show, forks through the lock"
output_has "launch 1's Option+Return (S21)" "Option+Return with no Browser panel in view"
output_has "the second launch" "rodry.router.r2.app.a1: router with role-trio.txt: the panels' playlists, Return and Space"
output_has "the verdict to come" "probe_report.py --router-verdict"
output_has "on each" "rodry.router.r2.app.a<n>"
same "it writes nothing" "$(launch_folders rodry)" "0"
expect_measure "the launches" 0 -- --router --label ro1
same "the plan: the router trial with the fixtures by name, Browsing pinned on and nothing else pinned" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print([x["kind"] for x in t], t[0].get("panels"), t[0]["f10k"], t[0]["f50k"], p["pin_settings"], p["matrix"])' "$ROOT/out/ro1.router.r1.app.a1/plan.json")" \
    "['router'] None {'name': 'probe 10k'} {'name': 'probe 50k'} {'jl.browsing.enabled': 1} router"
same "launch 2's plan: the router trial with its panels (W15)" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print([x["kind"] for x in t], t[0].get("panels"), t[0]["f10k"], t[0]["f50k"], p["pin_settings"], p["matrix"])' "$ROOT/out/ro1.router.r2.app.a1/plan.json")" \
    "['router'] 1 {'name': 'probe 10k'} {'name': 'probe 50k'} {'jl.browsing.enabled': 1} router"
output_has "its verdict, the Finder step gated (W13)" "Router: pass"
output_has "launch 2's verdict (W15)" "Router with role-trio.txt: pass"
same "both launches' verdicts in the report" "$(report_of ro1 | grep -c '^The router verdict: pass\.$')" "2"
same "launch 2 named as the panels' launch" "$(report_of ro1 | grep -c "(with role-trio.txt's panels)")" "1"
same "nothing left ungated (W13)" "$(report_of ro1 | grep -c 'not gated yet')" "0"
expect_measure "a rerun has nothing to do" 0 -- --router --label ro1
same "no third launch" "$(launch_folders ro1)" "2"
expect_measure "no timing on that copy, which holds the router's keys" 1 -- --matrix hit --label ro1x --reuse-run
output_has "says so" "--welcome, --browsing-hidden, --prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo router_bad > "$FAKE/app_mode"
expect_measure "a fork that fails fails it" 2 -- --router --label ro2
output_has "says which" "Router: fail: The lock's default action forked a hop later"
output_has "and exits" "a check of the router trial failed"
echo router_finder > "$FAKE/app_mode"
expect_measure "W12's Finder step, the policy acting on a role playlist, fails it (W13)" 2 -- --router --label ro3
output_has "says which" "Router: fail: The Finder-open policy left the role playlists alone"
echo router_panels_bad > "$FAKE/app_mode"
expect_measure "Return in the Browser panel reaching the default action fails it (W15)" 2 -- --router --label ro4
output_has "launch 1 passes" "Router: pass"
output_has "says which" "Router with role-trio.txt: fail: Every Play the router made was recorded, never started, and at Now Playing; No default action or play/pause of SimPlaylist's own reached the host"
output_has "and exits" "a check of the router trial failed"
echo router_menu_keys > "$FAKE/app_mode"
expect_measure "a main-menu item on Option+Return fails key_show (W16)" 2 -- --router --label ro5
output_has "says which" "Router: fail: Option+Return in a panel showing the fixture"
output_has "launch 2 fails it too (S21)" "Router with role-trio.txt: fail: Option+Return in the plain panel showing the fixture"
output_has "and exits" "a check of the router trial failed"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the roles trial (W13, W14)"
expect_measure "not with a matrix" 1 -- --roles --matrix hit --label rl0
output_has "says so" "--roles takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the router" 1 -- --roles --router --label rl0
expect_measure "nor a reused copy" 1 -- --roles --reuse-run --label rl0
expect_measure "nor a style" 1 -- --roles --style grid --label rl0
expect_measure "it needs a label" 1 -- --roles
expect_measure "a dry run" 0 -- --roles --label rldry --dry-run
output_has "two launches" "Two launches on one run copy, the first fresh, each with the 10k fixture active and Browsing pinned on"
output_has "then a third" "Launch 3 on a fresh run copy with role-pair.txt and Browsing off"
output_has "part 1: the 10k fixture made active, and nothing else prepared" "probe_sandbox.sh prepare-run --active"
output_has "part 2 and launch 3 with role-pair.txt (W14)" "probe_sandbox.sh prepare-run --layout $PL/role-pair.txt"
if printf '%s\n' "$OUTPUT" | grep -q -e '--anchor'; then bad "no anchor for the roles trial"; else ok; fi
same "role-pair.txt twice: part 2's and launch 3's" "$(printf '%s\n' "$OUTPUT" | grep -c "prepare-run --layout $PL/role-pair.txt")" "2"
output_has "part 1" "rldry.roles.r1.app.a1: roles, part 1: ensure, show, a copy of the Browser"
output_has "part 2" "rldry.roles.r2.app.a1: roles, part 2 with role-pair.txt: the startup scan"
output_has "launch 3" "rldry.roles.r3.app.a1: roles, launch 3: a fresh copy with role-pair.txt and Browsing off"
output_has "the verdict to come, on the three" "rldry.roles.r3.app.a<n>"
same "it writes nothing" "$(launch_folders rldry)" "0"
expect_measure "the three launches" 0 -- --roles --label rl1
same "the plans: each the roles trial with its part, the fixtures by name, Browsing pinned on and nothing else pinned" \
    "$(for part in 1 2; do python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print([x["kind"] for x in t], t[0]["part"], t[0]["f10k"], t[0]["f50k"], p["pin_settings"], p["matrix"])' "$ROOT/out/rl1.roles.r$part.app.a1/plan.json"; done)" \
    "$(printf "%s\n%s" "['roles'] 1 {'name': 'probe 10k'} {'name': 'probe 50k'} {'jl.browsing.enabled': 1} roles" "['roles'] 2 {'name': 'probe 10k'} {'name': 'probe 50k'} {'jl.browsing.enabled': 1} roles")"
same "launch 3's plan: the panels trial with role panels, nothing pinned" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print([x["kind"] for x in t], t[0].get("role_panels"), t[0].get("role_steps"), p.get("pin_settings"), p["matrix"])' "$ROOT/out/rl1.roles.r3.app.a1/plan.json")" \
    "['panels'] 1 None None roles"
output_has "its verdict" "Roles: pass"
same "launch 3 checked in the report" "$(report_of rl1 | grep -c '| Launch 3: The census: profile untouched, so nothing made, no property, no lock, no jl.browsing key (3.12) | pass |')" "1"
same "and the scan's panels" "$(report_of rl1 | grep -c "| Part 2: role-pair's panels show what the startup scan found")" "1"
if report_of rl1 | grep -q '^The roles verdict: pass\.$'; then ok; else bad "no roles verdict in the report"; fi
same "the census between them saw part 1's three playlists" \
    "$(report_of rl1 | grep -c '| Between the launches: index.txt has 3 new GUIDs, the Browser.s, Now Playing.s and the copy.s, each with its props file | pass |')" "1"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "rl1.roles"
expect_measure "a rerun has nothing to do" 0 -- --roles --label rl1
same "no fourth launch" "$(launch_folders rl1)" "3"
expect_measure "no timing on that copy, which holds the router's keys" 1 -- --matrix hit --label rl1x --reuse-run
echo roles_bad > "$FAKE/app_mode"
expect_measure "K3 re-linking fails it" 2 -- --roles --label rl2
output_has "says which" "Roles: fail: Part 2: Browsing on again re-linked nothing"
output_has "and exits" "a check of the roles trial failed"
echo role_band_bad > "$FAKE/app_mode"
expect_measure "a role panel in launch 3 that isn't the placeholder fails it (W14)" 2 -- --roles --label rl3
output_has "says which" "Launch 3: At each of the four steps both role panels say Browsing is off over an empty list (D226)"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the Browser's replace and a 200k Browser (W18)"
expect_measure "not with a matrix" 1 -- --browser --matrix hit --label br0
output_has "says so" "--browser takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the router" 1 -- --browser --router --label br0
expect_measure "nor the roles trial" 1 -- --browser --roles --label br0
expect_measure "nor the edits" 1 -- --browser --edits --label br0
expect_measure "nor the panels" 1 -- --browser --panels --layout "$PL/roles-browser.txt" --label br0
expect_measure "nor a reused copy" 1 -- --browser --reuse-run --label br0
expect_measure "nor a style" 1 -- --browser --style grid --label br0
expect_measure "it needs a label" 1 -- --browser
same "roles-browser.txt: one panel, the Browser's" "$(grep -c '^ [^ ]' "$PL/roles-browser.txt") $(grep -c '^ simplaylist jl_bind=role:browser$' "$PL/roles-browser.txt")" "1 1"
expect_measure "a dry run" 0 -- --browser --label brdry --dry-run
output_has "three launches" "Launch 3 of 3 on a fresh run copy with roles-browser.txt, the 10k fixture active and Browsing pinned on"
output_has "roles-browser.txt and the 10k fixture active" "probe_sandbox.sh prepare-run --layout $PL/roles-browser.txt --active"
same "its layout in each" "$(printf '%s\n' "$OUTPUT" | grep -c "prepare-run --layout $PL/roles-browser.txt")" "3"
if printf '%s\n' "$OUTPUT" | grep -q -e '--anchor'; then bad "no anchor for the browser trial"; else ok; fi
output_has "the launch" "brdry.browser.r1.app.a1: browser with roles-browser.txt: Shows cold 50k, 10k, same count (its undo and redo), 50k, 200k"
output_has "the verdict to come" "probe_report.py --browser-verdict"
same "it writes nothing" "$(launch_folders brdry)" "0"
expect_measure "the launches" 0 -- --browser --label br1
same "the plan: the Shows, the flick on the Browser and the fork, Browsing pinned on and nothing else pinned" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print([x["kind"] for x in t], t[0]["browser"], t[1]["browser"], t[0]["f10k"], t[0]["f50k"], t[1]["steps"], t[1]["step_ms"], t[1]["step_points"], p["pin_settings"], p["matrix"])' "$ROOT/out/br1.browser.r1.app.a1/plan.json")" \
    "['edits', 'flick', 'browser'] 1 1 {'name': 'probe 10k'} {'name': 'probe 50k'} 40 16 400 {'jl.browsing.enabled': 1} browser"
output_has "each launch's verdict" "Browser r1: pass"
output_has "the third's" "Browser r3: pass"
same "the three verdicts in the report" "$(report_of br1 | grep -c '^The browser verdict: pass\.$')" "3"
same "section 6's targets over the three" "$(report_of br1 | grep -c "^p7-design section 6's targets over the label's 3 launches")" "1"
same "the 200k flick met" "$(report_of br1 | grep -c '^| 4 | 200k flick: the longest draw | 1.0 / 1.0 | under 16.7 ms | met |$')" "1"
same "the run copy's layout is roles-browser.txt's" "$(grep -c 'jl_bind=role:browser' "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "1"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "br1.browser"
expect_measure "a rerun has nothing to do" 0 -- --browser --label br1
same "no fourth launch" "$(launch_folders br1)" "3"
expect_measure "no timing on that copy, which holds the router's keys" 1 -- --matrix hit --label br1x --reuse-run
output_has "says so" "--welcome, --browsing-hidden, --prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo browser_bad > "$FAKE/app_mode"
expect_measure "a 10k Show grouped too late fails it" 2 -- --browser --label br2
output_has "says which" "Browser r1: fail: Show 50k to 10k held X1's rule (D11)"
output_has "and exits" "a check of the browser trial failed"
if report_of br2 | grep -q '^- browser r1 app: the browser verdict fails: '; then ok; else bad "the report doesn't flag the failed verdict"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the welcome sheet (Z6)"
welcome_plan_of() {
    python3 -I -c 'import json, sys
p = json.load(open(sys.argv[1]))
t = p["trials"]
w = [x for x in t if x["kind"] == "welcome"]
print([x["kind"] for x in t], p.get("pin_settings"), p.get("welcome_fault"), w[0]["run"] if w else "-", w[0]["action"] if w else "-", w[0].get("via") if w else "-", w[0]["expect"]["writes"] if w else "-")' "$ROOT/out/$1/plan.json"
}
welcome_db() { /usr/bin/sqlite3 "$ROOT/run/Library/foobar2000-v2/config.sqlite" "SELECT name || '=' || value FROM configInts WHERE (name LIKE 'foo_simplaylist_mac.%' OR name LIKE 'jl.browsing.%') AND name != 'foo_simplaylist_mac.schema' ORDER BY name" | tr '\n' ' '; }
expect_measure "it needs a run" 1 -- --welcome
expect_measure "a run it hasn't got" 1 -- --welcome new --label w0
output_has "says which" "--welcome takes one of: skip done style quit pair mode-one. 'new' isn't one"
expect_measure "classic is done now (P9-2)" 1 -- --welcome classic --label w0
output_has "says which" "--welcome takes one of: skip done style quit pair mode-one. 'classic' isn't one"
for gone in browsing browsing-role browsing-preset; do
    expect_measure "no $gone run: the sheet has no Browsing choice (P9-2)" 1 -- --welcome "$gone" --label w0
done
expect_measure "it needs a label" 1 -- --welcome skip
expect_measure "not with a matrix" 1 -- --welcome skip --matrix hit --label w0
output_has "says so" "--welcome takes a run, a label, --welcome-fault, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the router" 1 -- --welcome skip --router --label w0
expect_measure "nor the panels" 1 -- --welcome skip --panels --layout "$PL/welcome-pair.txt" --label w0
expect_measure "nor a reused copy" 1 -- --welcome skip --reuse-run --label w0
expect_measure "nor a style" 1 -- --welcome skip --style grid --label w0
expect_measure "a fault with no run" 1 -- --welcome-fault pinned --label w0
output_has "says so" "--welcome-fault goes with --welcome skip"
expect_measure "a fault on another run" 1 -- --welcome done --welcome-fault pinned --label w0
output_has "says why" "--welcome-fault goes with --welcome skip, whose verdict it must fail"
expect_measure "a fault it hasn't got" 1 -- --welcome skip --welcome-fault crash --label w0
same "welcome-pair.txt: two plain panels" "$(grep -c '^ simplaylist$' "$PL/welcome-pair.txt") $(grep -c '^ [^ ]' "$PL/welcome-pair.txt")" "2 2"
same "welcome-role.txt went with the browsing-role run (P9-2)" "$([ -e "$PL/welcome-role.txt" ] && echo kept || echo gone)" "gone"
expect_measure "a dry run" 0 -- --welcome skip --label wdry --dry-run
output_has "three launches" "The welcome run skip: three launches on one fresh run copy"
output_has "launch 0 primes it" "wdry.welcome.r0.app.a1: welcome, launch 0: smoke, the sheet pinned answered (L3)"
output_has "its smoke-check" "probe_sandbox.sh smoke-check wdry.welcome.r0.app.a<n>"
output_has "the copy made unanswered before launch 1" "probe_sandbox.sh prepare-run --unanswered"
output_has "launch 1: a choice previewed, then Escape (D310)" "wdry.welcome.r1.app.a1: welcome, launch 1: another style and row size (Rows and Large on base) previewed on the panel with nothing written, then Escape on the sheet: Skip, the panel back as it was"
output_has "launch 2 with listops on the 10k fixture" "wdry.welcome.r2.app.a1: welcome, launch 2: quiet 10k listops listops, listops 10k listops listops, then smoke"
output_has "the verdict to come" "probe_report.py --welcome-verdict"
same "it writes nothing" "$(launch_folders wdry)" "0"
expect_measure "a dry run with a layout" 0 -- --welcome pair --label wdry --dry-run
output_has "welcome-pair.txt before launch 0" "probe_sandbox.sh prepare-run --layout $PL/welcome-pair.txt"
expect_measure "mode-one seeds the switch before launch 0" 0 -- --welcome mode-one --label wdry --dry-run
output_has "says so" "The welcome run mode-one: three launches on one fresh run copy, jl.browsing.enabled seeded at 1"
output_has "the seed before launch 0" "probe_sandbox.sh prepare-run --seed-browsing 1"
output_has "launch 1" "wdry.welcome.r1.app.a1: welcome, launch 1: jl.browsing.enabled seeded at 1 and unpinned"
same "a smoke-check after launches 0 and 2" "$(printf '%s\n' "$OUTPUT" | grep -c 'smoke-check')" "2"

expect_measure "skip" 0 -- --welcome skip --label wsk
output_has "its verdict" "Welcome (skip): pass"
output_has "the listops comparison to run, against a run of the same shape (D292)" "--label wsk --compare <that label>"
output_has "and why not p4-base" "(not p4-base: each launch adds the host's file://YES to the playlist active at launch"
same "Escape has no Return check (D292)" "$(report_of wsk | grep -c '^| Return reached Done')" "0"
same "the choice previewed before Escape, nothing written (D310)" \
    "$(report_of wsk | grep -c '^| The panels previewed the choice before the answer, with nothing written (D310) | pass | settle=ok style=1 want_style=1 size=2 want_size=2 panels=1 previewing=1 matching=1 writes=-; from the choice: 2 look steps, classes 2,3, the change wants 3; 0 settings_applied with classes; 0 job_compile_b, 0 rebuild_b |$')" "1"
same "and Skip put it back (D310)" \
    "$(report_of wsk | grep -c '^| The panels drew what the sheet preselected again: the preview reverted, nothing applied as settings, no detection job (D310) | pass | settle=ok style=0 want_style=0 size=1 want_size=1 panels=1 previewing=0 matching=1; from the answer: 0 keep steps, 1 revert steps with classes 3 (the change brought 3), 0 other steps with classes, 0 settings_applied with classes; 0 job_compile_b, 0 rebuild_b |$')" "1"
same "the answer noted right before it (D310)" "$(grep -h -c '^# welcome_answer' "$ROOT/out/wsk.welcome.r1.app.a1"/events-*.tsv)" "1"
same "launch 0: smoke, the default pin" "$(welcome_plan_of wsk.welcome.r0.app.a1)" "['smoke'] None None - - - -"
same "launch 1: the welcome trial, welcome_seen unpinned" "$(welcome_plan_of wsk.welcome.r1.app.a1)" \
    "['welcome'] {'welcome_seen': None} None skip skip key ['welcome_seen']"
same "launch 2: listops, then smoke, still unpinned" "$(welcome_plan_of wsk.welcome.r2.app.a1)" "['quiet', 'listops', 'smoke'] {'welcome_seen': None} None - - - -"
same "the copy holds the answer" "$(welcome_db)" "foo_simplaylist_mac.welcome_seen=1 "
same "the sheet's image" "$(ls "$ROOT/out/wsk.welcome.r1.app.a1/" | grep -c '^welcome-skip.png$')" "1"
same "the report's section" "$(report_of wsk | grep -c '^The welcome trial (Z6.*Run skip: pass\.$')" "1"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "wsk.welcome"
expect_measure "a rerun has nothing to do" 0 -- --welcome skip --label wsk
output_has "says so" "Nothing to run."
same "no fourth launch" "$(launch_folders wsk)" "3"
expect_measure "no timing on that copy, which holds the answer" 1 -- --matrix hit --label wskx --reuse-run
output_has "says so" "--welcome, --browsing-hidden, --prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
expect_measure "done" 0 -- --welcome done --label wdo
output_has "its verdict" "Welcome (done): pass"
output_has "the listops comparison to run, against a run of the same shape (D292)" "--label wdo --compare <that label>"
same "Return's note in launch 1 (D292)" "$(grep -h -c '^# welcome_return' "$ROOT/out/wdo.welcome.r1.app.a1"/events-*.tsv)" "1"
same "the report's Return check: AppKit's key step, then the key event (D303)" \
    "$(report_of wdo | grep -c '^| Return reached Done: the sheet ended (D292) | pass | key_window=0 unparked=1 event=1 .* pressed=0 ended=1: the window wasn.t key, and AppKit.s key step gave back Done.s Return, parked while it isn.t (D303); the key event ended it |$')" "1"
same "Return, nothing changed" "$(welcome_plan_of wdo.welcome.r1.app.a1)" "['welcome'] {'welcome_seen': None} None done done key ['welcome_seen']"
same "nothing changed, nothing previewed (D310)" \
    "$(report_of wdo | grep -c '^| Nothing changed, nothing previewed (D310) | pass | 0 welcome_preview lines; 0 style_preview from the show to the end |$')" "1"
same "only the answer written" "$(welcome_db)" "foo_simplaylist_mac.welcome_seen=1 "
expect_measure "style" 0 -- --welcome style --label wst
output_has "its verdict" "Welcome (style): pass"
same "its settings_applied before welcome_end, posted inside the coordinator's writes (D306), finds the preview showing it (D310)" \
    "$(awk -F'\t' '$2 == "settings_applied" { s = $1; a = $4 } $1 == "# welcome_end" { e = $2 } END { print (s != "" && e != "" && s + 0 < e + 0) ? "before " a : "not" }' "$ROOT/out/wst.welcome.r1.app.a1"/events-*.tsv)" "before 0"
same "the style and the size previewed before the answer (D310)" \
    "$(report_of wst | grep -c '^| The panels previewed the choice before the answer, with nothing written (D310) | pass | settle=ok style=1 want_style=1 size=2 want_size=2 panels=1 previewing=1 matching=1 writes=-; from the choice: 2 look steps, classes 2,3, the change wants 3; 0 settings_applied with classes; 0 job_compile_b, 0 rebuild_b |$')" "1"
same "and kept after Done's writes, nothing drawn again (D310)" \
    "$(report_of wst | grep -c '^| The panels kept the preview after Done.s writes: nothing applied or drawn again, no revert, no detection job (D310) | pass | settle=ok style=1 want_style=1 size=2 want_size=2 panels=1 previewing=0 matching=1; from the answer: 1 keep steps, 0 revert steps with classes - (the change brought 3), 0 other steps with classes, 0 settings_applied with classes; 0 job_compile_b, 0 rebuild_b |$')" "1"
same "Rows and Large, then the answer" "$(welcome_db)" "foo_simplaylist_mac.display_size=2 foo_simplaylist_mac.display_style=1 foo_simplaylist_mac.welcome_seen=1 "
expect_measure "quit" 0 -- --welcome quit --label wqu
output_has "its verdict" "Welcome (quit): pass"
same "launch 2 waits for the sheet again" "$(welcome_plan_of wqu.welcome.r2.app.a1)" "['smoke', 'welcome'] {'welcome_seen': None} None quit quit key []"
same "the quit reverted the preview before the sheet closed (D310)" \
    "$(report_of wqu | grep -c '^| The quit reverted the preview before the sheet closed (D310) | pass | 1 revert steps with classes 2 between the preview and the end |$')" "1"
same "nothing written" "$(welcome_db)" ""
expect_measure "pair" 0 -- --welcome pair --label wpa
output_has "its verdict" "Welcome (pair): pass"
same "the run copy's layout is welcome-pair.txt's" "$(grep -c '^ simplaylist$' "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "2"
same "both panels previewed the style (D310)" \
    "$(report_of wpa | grep -c '^| The panels previewed the choice before the answer, with nothing written (D310) | pass | settle=ok style=1 want_style=1 size=1 want_size=1 panels=2 previewing=2 matching=2 writes=-;')" "1"
same "and both went back (D310)" \
    "$(report_of wpa | grep -c '^| The panels drew what the sheet preselected again: .* | pass | settle=ok style=0 want_style=0 size=1 want_size=1 panels=2 previewing=0 matching=2;')" "1"
expect_measure "mode-one" 0 -- --welcome mode-one --label wmo
output_has "its verdict" "Welcome (mode-one): pass"
same "the switch unpinned, another style, Return" "$(welcome_plan_of wmo.welcome.r1.app.a1)" \
    "['welcome'] {'welcome_seen': None, 'display_style': None, 'jl.browsing.enabled': None} None mode-one done key ['display_style', 'welcome_seen']"
same "the style and the answer written, the switch still 1" "$(welcome_db)" \
    "foo_simplaylist_mac.display_style=1 foo_simplaylist_mac.welcome_seen=1 jl.browsing.enabled=1 "
same "the trial saw it at 1 before and after, and the router off" \
    "$(grep -h -o -E 'real_mode=[^ ]+|jl_browsing_mode=[^ ]+|router_on=[^ ]+' "$ROOT/out/wmo.welcome.r1.app.a1"/events-*.tsv | tr '\n' ' ')" \
    "real_mode=1 jl_browsing_mode=1 router_on=0 "
same "the report's section" "$(report_of wmo | grep -c '^| Browsing.s switch as the store held it, and no jl: census delta (P9-2) | pass |')" "1"
expect_measure "the default pin fails it (L5)" 2 -- --welcome skip --welcome-fault pinned --label wnp
output_has "says which" "Welcome (skip): fail: Launch 1 read the real store for welcome_seen, on a copy with none (L4); The welcome trial ran to its end; Exactly one sheet"
output_has "and exits" "a check of the welcome trial failed"
output_has "its listops is the welcome runs' reference (D292)" "Launch 2's listops is the reference for the welcome runs' (D292): hold skip's and done's against it with"
output_has "by this label" "--label <that run's label> --compare wnp"
same "launch 1 kept the default pin" "$(welcome_plan_of wnp.welcome.r1.app.a1)" "['welcome'] None None skip skip key ['welcome_seen']"
expect_measure "the probe's welcome_fault fails it (L5)" 2 -- --welcome skip --welcome-fault extra_write --label wxw
output_has "says which" "Welcome (skip): fail: Its writes, as the coordinator names them, are welcome_seen; The writes the hooks saw from the show to the end are the same (L5); The real store after the answer holds what it wrote and nothing else changed; Launch 1's census: exactly those writes' deltas, with no migration allowance (L3)"
same "launch 1's plan has the fault, display_size unpinned" "$(welcome_plan_of wxw.welcome.r1.app.a1)" \
    "['welcome'] {'welcome_seen': None, 'display_size': None} extra_write skip skip key ['welcome_seen']"
same "launch 2's hasn't" "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("welcome_fault"))' "$ROOT/out/wxw.welcome.r2.app.a1/plan.json")" "None"
if report_of wxw | grep -q '^- the welcome run: '; then ok; else bad "the report doesn't flag the failed welcome run"; fi
# D292: Done's key equivalent cleared before the sheet showed, so AppKit's key step gave nothing back (D303) and nothing
# pressed it; the sheet stays up until the quit closes it.
echo welcome_return_cleared > "$FAKE/app_mode"
expect_measure "Return with Done's key cleared fails it (D292)" 2 -- --welcome done --label wrc
rm -f "$FAKE/app_mode"
output_has "says which, Return's check among them" "Welcome (done): fail: The welcome trial ran to its end; It ended done via key; Return reached Done: the sheet ended (D292); Its writes"
same "the report says what Return saw" \
    "$(report_of wrc | grep -c '^| Return reached Done: the sheet ended (D292) | FAIL | key_window=0 unparked=0 event=0 default_before=none default_after=none key_before=none key_after=none enabled=1 pressed=0 ended=0: .*AppKit.s key step gave nothing back), so the probe didn.t click it |$')" "1"
# D310: a build from before the live preview. The choice isn't previewed (no look step, # welcome_preview times out with
# nothing previewing) and Done's writes apply as settings, drawn again, with no keep step.
echo welcome_no_preview > "$FAKE/app_mode"
expect_measure "a build with no live preview fails it (D310)" 2 -- --welcome style --label wnv
rm -f "$FAKE/app_mode"
output_has "says which" "Welcome (style): fail: The panels previewed the choice before the answer, with nothing written (D310); The panels kept the preview after Done's writes: nothing applied or drawn again, no revert, no detection job (D310)"
same "the report says nothing previewed" \
    "$(report_of wnv | grep -c '^| The panels previewed the choice before the answer, with nothing written (D310) | FAIL | settle=timeout style=0 want_style=1 size=1 want_size=2 panels=1 previewing=0 matching=0 writes=-; from the choice: 0 look steps, classes -, the change wants 3;')" "1"
echo welcome_no_preview > "$FAKE/app_mode"
expect_measure "nor does Skip put anything back there (D310)" 2 -- --welcome skip --label wnk
rm -f "$FAKE/app_mode"
output_has "says which" "Welcome (skip): fail: The panels previewed the choice before the answer, with nothing written (D310); The panels drew what the sheet preselected again: the preview reverted, nothing applied as settings, no detection job (D310)"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: Browsing hidden (P9-1)"
bh_plan_of() {
    python3 -I -c 'import json, sys
p = json.load(open(sys.argv[1]))
t = p["trials"]
print([x["kind"] for x in t], p.get("pin_settings"), p.get("browsing_offered"), t[0].get("run"), t[0].get("seeded"), t[0].get("value"))' "$ROOT/out/$1/plan.json"
}
expect_measure "it needs a run" 1 -- --browsing-hidden
expect_measure "a run it hasn't got" 1 -- --browsing-hidden old --label bh0
output_has "says which" "--browsing-hidden takes one of: legacy new offered-legacy offered-new. 'old' isn't one"
expect_measure "it needs a label" 1 -- --browsing-hidden new
expect_measure "not with the router" 1 -- --browsing-hidden new --router --label bh0
output_has "says so" "--browsing-hidden takes a run, a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the welcome sheet" 1 -- --browsing-hidden new --welcome skip --label bh0
expect_measure "nor a reused copy" 1 -- --browsing-hidden new --reuse-run --label bh0
expect_measure "nor a style" 1 -- --browsing-hidden new --style grid --label bh0
expect_measure "a dry run" 0 -- --browsing-hidden new --label bhdry --dry-run
output_has "its layout, the fixture active and the switch seeded" "probe_sandbox.sh prepare-run --layout $PL/browsing-hidden.txt --active"
output_has "the seed" "--seed-browsing 1"
output_has "the verdict to come" "probe_report.py --browsing-hidden-verdict"
same "it writes nothing" "$(launch_folders bhdry)" "0"
expect_measure "a dry run of the old key" 0 -- --browsing-hidden offered-legacy --label bhdry --dry-run
output_has "the old key's seed" "--seed-legacy-browsing 1"
same "browsing-hidden.txt: a plain panel and role-pair's two" \
    "$(grep -c '^ simplaylist$' "$PL/browsing-hidden.txt") $(grep -c '^ [^ ]' "$PL/browsing-hidden.txt") $(grep '^ simplaylist jl_bind=' "$PL/browsing-hidden.txt" | tr '\n' '|')" \
    "1 3  simplaylist jl_bind=role:browser| simplaylist jl_bind=role:nowplaying|"
expect_measure "the switch at 1" 0 -- --browsing-hidden new --label bhn
output_has "its verdict" "Browsing hidden (new): pass"
same "the plan: the trial, the switch unpinned, nothing offered" "$(bh_plan_of bhn.browsing_hidden.r1.app.a1)" \
    "['browsing_hidden'] {'jl.browsing.enabled': None} None new new 1"
same "the copy holds the switch" "$(seed_of "$ROOT/run/Library/foobar2000-v2/config.sqlite")" "jl.browsing.enabled=1"
same_file "the run copy's layout is browsing-hidden.txt" "$PL/browsing-hidden.txt" "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt"
if report_of bhn | grep -q '^## Browsing hidden'; then ok; else bad "the report has no Browsing hidden section"; fi
expect_measure "a rerun has nothing to do" 0 -- --browsing-hidden new --label bhn
output_has "says so" "Nothing to run."
expect_measure "only the old key at 1" 0 -- --browsing-hidden legacy --label bhl
output_has "its verdict" "Browsing hidden (legacy): pass"
same "the copy holds only the old key" "$(seed_of "$ROOT/run/Library/foobar2000-v2/config.sqlite")" "jl.browsing.mode=1"
expect_measure "the old key with browsing_offered" 0 -- --browsing-hidden offered-legacy --label bhol
output_has "its verdict" "Browsing hidden (offered-legacy): pass"
same "the plan offers Browsing" "$(bh_plan_of bhol.browsing_hidden.r1.app.a1)" \
    "['browsing_hidden'] {'jl.browsing.enabled': None} True offered-legacy legacy 1"
expect_measure "the negative control fails" 2 -- --browsing-hidden offered-new --label bhon
output_has "says which" "Browsing hidden (offered-new): fail: Browsing reads off: read 0, the router off, its start hop run (D250)"
output_has "says it must" "offered-new is the negative control: its verdict must fail."
output_has "and exits" "a check of the browsing_hidden trial failed"
if report_of bhon | grep -q '^- browsing hidden'; then bad "the report flags the negative control"; else ok; fi
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: Preferences (P9-4)"
expect_measure "it needs a label" 1 -- --prefs
expect_measure "not with the router" 1 -- --prefs --router --label pf0
output_has "says so" "--prefs takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor Browsing hidden" 1 -- --prefs --browsing-hidden new --label pf0
expect_measure "nor the welcome sheet" 1 -- --prefs --welcome skip --label pf0
expect_measure "nor a reused copy" 1 -- --prefs --reuse-run --label pf0
expect_measure "nor a style" 1 -- --prefs --style grid --label pf0
expect_measure "nor a matrix" 1 -- --prefs --matrix hit --label pf0
expect_measure "a dry run" 0 -- --prefs --label pfdry --dry-run
output_has "the fixture active" "probe_sandbox.sh prepare-run --active"
output_has "the launch" "pfdry.prefs.r1.app.a1: prefs: the four pages opened, the header field and the library sort field focused and let go, rendered, Try JL Shell in every mode, the page widened to 3 and 4 columns and back with a field being edited, every control driven"
output_has "the verdict to come" "probe_report.py --prefs-verdict"
same "it writes nothing" "$(launch_folders pfdry)" "0"
expect_measure "the launch" 0 -- --prefs --label pf1
output_has "its verdict" "Preferences: pass"
same "the plan: the trial, driving, nothing pinned" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); print([t["kind"] for t in p["trials"]], p["trials"][0].get("drive"), p.get("pin_settings"), p["matrix"])' "$ROOT/out/pf1.prefs.r1.app.a1/plan.json")" \
    "['prefs'] True None prefs"
same "the renders in the launch's folder: the pages, Try JL Shell's cases light and dark (P9-10), 3 and 4 columns (P10-2)" \
    "$(ls "$ROOT/out/pf1.prefs.r1.app.a1" | grep -c '^prefs-.*\.png$')" "43"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "pf1.prefs"
if report_of pf1 | grep -q '^## Preferences'; then ok; else bad "the report has no Preferences section"; fi
expect_measure "a rerun has nothing to do" 0 -- --prefs --label pf1
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label pf1x --reuse-run
output_has "says so" "--welcome, --browsing-hidden, --prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo prefs_bad > "$FAKE/app_mode"
expect_measure "an open that writes fails it" 2 -- --prefs --label pf2
output_has "says which" "Preferences: fail: Opening the four pages writes nothing, the header field's and the library sort field's end of editing included (P9-D8)"
output_has "and exits" "a check of the prefs trial failed"
if report_of pf2 | grep -q '^- preferences, prefs r1 app: '; then ok; else bad "the report doesn't flag the failed prefs launch"; fi
echo prefs_shell_cut > "$FAKE/app_mode"
expect_measure "Try JL Shell cutting a text in one mode fails it (P9-10)" 2 -- --prefs --label pf3
output_has "says which" "Preferences: fail: Try JL Shell in every mode and after each of the page's own actions: no overlap, nothing outside, no text cut, its row and gate as its inputs give, rendered light and dark (P9-10)"
output_has "and exits" "a check of the prefs trial failed"
if report_of pf3 | grep -q 'layout_changed: cut=1'; then ok; else bad "the report doesn't say which mode cut a text"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: decorated rows (p9s-design S7, C9)"
plan_decorated() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print([x["kind"] for x in p["trials"]], [(s["name"], s["settings"], s.get("groups")) for s in t["steps"]], p.get("pin_settings"), p["matrix"])' "$1"; }
expect_measure "it needs a label" 1 -- --decorated
expect_measure "not with the status line" 1 -- --decorated --status --label dec0
output_has "says so" "--decorated takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor Preferences" 1 -- --decorated --prefs --label dec0
expect_measure "nor the estimated trial" 1 -- --decorated --estimated --label dec0
expect_measure "nor a reused copy" 1 -- --decorated --reuse-run --label dec0
expect_measure "nor a style" 1 -- --decorated --style rows --label dec0
expect_measure "nor a layout" 1 -- --decorated --layout "$PL/bound-mixed.txt" --label dec0
expect_measure "nor a matrix" 1 -- --decorated --matrix hit --label dec0
expect_measure "a dry run" 0 -- --decorated --label decdry --dry-run
output_has "the fixture active" "probe_sandbox.sh prepare-run --active"
output_has "the provider registered" "--plan-file $ROOT/out/decdry.decorated.r1.app.a1/plan-input.json --decorator"
output_has "the launch" "decdry.decorated.r1.app.a1: decorated: the probe's decorator, then List (the control), Rows and List with header style 3 through the config overlay, each step's icons and groups in view read from a render"
output_has "the quit's check" "probe_sandbox.sh quit-check decdry.decorated.r1.app.a1"
output_has "where the renders land" "decdry.decorated.r1.app.a<n>/decorated-*.png"
output_has "the verdict to come" "probe_report.py --decorated-verdict"
same "it writes nothing" "$(launch_folders decdry)" "0"
expect_measure "the launch" 0 -- --decorated --label dec1
output_has "its verdict" "Decorated rows: pass"
same "the plan: the trial, List, Rows and List with header style 3 through the overlay, nothing pinned" "$(plan_decorated "$ROOT/out/dec1.decorated.r1.app.a1/plan.json")" \
    "['decorated'] [('list', {'display_style': 0}, None), ('rows', {'display_style': 1, 'rows_group_headers': 1}, None), ('list3', {'display_style': 0, 'header_display_style': 3}, 1)] None decorated"
same "with the provider asked for" "$(cat "$FAKE/decorated_env")" "1"
same "the renders in the launch's folder" "$(ls "$ROOT/out/dec1.decorated.r1.app.a1" | grep -c '^decorated-.*\.png$')" "3"
if report_of dec1 | grep -q '^| List, header style 3: groups asked for only where visible, every one in reach, each badge in view answered (G2) | pass |'; then ok; else bad "the report has no passing group row for header style 3"; fi
same "its quit checked" "$(inflight_status dec1.decorated.r1.app.a1)" "clean"
if report_of dec1 | grep -q '^## Decorated rows'; then ok; else bad "the report has no Decorated rows section"; fi
expect_measure "a rerun has nothing to do" 0 -- --decorated --label dec1
output_has "says so" "Nothing to run."
echo decorated_rows_blank > "$FAKE/app_mode"
expect_measure "Rows with no icon in its slot fails it (G1)" 2 -- --decorated --label dec2
output_has "says which" "Decorated rows: fail: Rows: every track row in view draws the decorator's icon in its slot left of the length (G1)"
output_has "and exits" "a check of the decorated trial failed"
if report_of dec2 | grep -q '^- decorated rows, decorated r1 app: Rows: every track row in view'; then ok; else bad "the report doesn't flag the failed decorated launch"; fi
echo decorated_groups_none > "$FAKE/app_mode"
expect_measure "header style 3 asking for no group fails it (G2)" 2 -- --decorated --label dec3
output_has "says which" "Decorated rows: fail: List, header style 3: groups asked for only where visible, every one in reach, each badge in view answered (G2)"
if report_of dec3 | grep -q '^- decorated rows, decorated r1 app: List, header style 3: groups asked for only where visible'; then ok; else bad "the report doesn't flag the decorated launch whose style 3 asked for no group"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the status line (p9s-design S6)"
plan_status() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print([x["kind"] for x in p["trials"]], t.get("provider"), t.get("rule"), sorted(t), p.get("status_fault"), p["matrix"])' "$1"; }
expect_measure "it needs a label" 1 -- --status
expect_measure "not with the router" 1 -- --status --router --label stl0
output_has "says so" "--status takes a label, --layout, --status-fault, --no-provider, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor Preferences" 1 -- --status --prefs --label stl0
expect_measure "nor the panels trial" 1 -- --status --panels --layout "$PL/bound-mixed.txt" --label stl0
expect_measure "nor a reused copy" 1 -- --status --reuse-run --label stl0
expect_measure "nor a style" 1 -- --status --style grid --label stl0
expect_measure "a fault alone" 1 -- --status-fault noguard --label stl0
output_has "says so" "--status-fault goes with --status"
expect_measure "no provider alone" 1 -- --no-provider --label stl0
output_has "says so" "--no-provider goes with --status"
expect_measure "an unknown fault" 1 -- --status --status-fault other --label stl0
output_has "says so" "--status-fault takes nocoalesce or noguard: 'other'"
expect_measure "another layout" 1 -- --status --layout "$PL/bound-pair.txt" --label stl0
output_has "says so" "--status takes --layout Scripts/layouts/status-panels.txt or bound-mixed.txt"
expect_measure "nocoalesce needs the storm" 1 -- --status --status-fault nocoalesce --layout "$PL/status-panels.txt" --label stl0
output_has "says so" "--status-fault nocoalesce needs the storm, which runs without --layout"
expect_measure "no provider with a fault" 1 -- --status --no-provider --status-fault noguard --label stl0
output_has "says so" "--no-provider takes no --layout and no --status-fault"
expect_measure "a dry run" 0 -- --status --label stldry --dry-run
output_has "the fixture active" "probe_sandbox.sh prepare-run --active"
output_has "the provider registered" "--plan-file $ROOT/out/stldry.status.r1.app.a1/plan-input.json --status"
output_has "the launch" "stldry.status.r1.app.a1: status: the line shown, a 50 Hz storm, hit tests, the popover, hidden, the images, the hooks, the quit check"
output_has "the quit's check" "probe_sandbox.sh quit-check stldry.status.r1.app.a1"
output_has "where the images land" "stldry.status.r1.app.a<n>/status-*.png"
output_has "the verdict to come" "probe_report.py --status-verdict"
same "it writes nothing" "$(launch_folders stldry)" "0"
expect_measure "the launch" 0 -- --status --label stl1
output_has "its verdict" "Status line: pass"
same "the plan: the trial, a provider, the fixtures, no rule, no fault" "$(plan_status "$ROOT/out/stl1.status.r1.app.a1/plan.json")" \
    "['status'] True None ['f10k', 'f50k', 'kind', 'provider'] None status"
same "with the provider asked for" "$(cat "$FAKE/status_env")" "1"
same "the images in the launch's folder" "$(ls "$ROOT/out/stl1.status.r1.app.a1" | grep -c '^status-.*\.png$')" "4"
same "its quit checked" "$(inflight_status stl1.status.r1.app.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "stl1.status"
if report_of stl1 | grep -q '^## Status line'; then ok; else bad "the report has no Status line section"; fi
expect_measure "a rerun has nothing to do" 0 -- --status --label stl1
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label stl1x --reuse-run
output_has "says so" "--sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
expect_measure "no provider" 0 -- --status --no-provider --label stl2
output_has "its verdict" "Status line (no provider): pass"
same "none asked for" "$(cat "$FAKE/status_env")" "0"
same "the plan says so" "$(plan_status "$ROOT/out/stl2.status.r1.app.a1/plan.json")" \
    "['status'] False None ['f10k', 'f50k', 'kind', 'provider'] None status"
# A negative control passes when it fails exactly its own checks (D324: probe_report.py's STATUS_FAULT_FAILS), and fails on
# any other set: one missing, or one more.
expect_measure "the nocoalesce control fails its storm, and only that: a pass of the control" 0 -- --status --status-fault nocoalesce --label stl3
output_has "says so" "Status line (fault nocoalesce): control ok, failed as expected: The storm: reads at most one per 250 ms and one more"
same "naming the storm alone" "$(grep -F "Status line (fault nocoalesce)" <<< "$OUTPUT")" \
    "Status line (fault nocoalesce): control ok, failed as expected: The storm: reads at most one per 250 ms and one more, pill draws at most the reads and one more, no list draw under the pill, no provider call off main (D4, D5, C8)"
if grep -Fq "FAILED" <<< "$OUTPUT"; then bad "a control that failed as expected says FAILED"; else ok; fi
same "the plan's fault" "$(plan_status "$ROOT/out/stl3.status.r1.app.a1/plan.json" | awk '{ print $(NF - 1) }')" "nocoalesce"
if report_of stl3 | grep -q '^- status line'; then bad "the report flags the negative control"; else ok; fi
if report_of stl3 | grep -Fq 'status_fault nocoalesce (a negative control: it must fail exactly the checks marked expected): control ok'; then ok; else bad "the report doesn't say the control is ok"; fi
expect_measure "the noguard control fails the stop and the exit, and only those: a pass of the control" 0 -- --status --status-fault noguard --label stl4
output_has "says so" "Status line (fault noguard): control ok, failed as expected: The stop while the run loop runs (C4)"
output_has "with the real quit's second unregister" "; At exit, after the real quit: one unregister in all"
if grep -Fq "The real quit stopped the host too" <<< "$OUTPUT"; then bad "the noguard control fails the real quit's own stop"; else ok; fi
echo status_noquitstop > "$FAKE/app_mode"
expect_measure "a real quit that never stops the host fails it (C4)" 2 -- --status --label stl9
output_has "says which" "Status line: fail: The real quit stopped the host too (C4)"
expect_measure "and with no provider" 2 -- --status --no-provider --label stl10
output_has "says which" "Status line (no provider): fail: The real quit stopped the host too (C4)"
expect_measure "a noguard control that also fails the real quit's stop is wrong" 2 -- --status --status-fault noguard --label stl11
output_has "says which" "Status line (fault noguard): fail: control wrong: also failed: The real quit stopped the host too (C4)"
output_has "and exits" "the --status-fault noguard negative control didn't fail exactly its own checks"
if report_of stl11 | grep -q '^- status line, status r1 app: the noguard control, control wrong: also failed: The real quit stopped the host too (C4)'; then ok; else bad "the report doesn't flag the wrong control"; fi
expect_measure "and a nocoalesce control with a check more is wrong too" 2 -- --status --status-fault nocoalesce --label stl12
output_has "says which" "Status line (fault nocoalesce): fail: control wrong: also failed: The real quit stopped the host too (C4)"
output_has "and exits" "the --status-fault nocoalesce negative control didn't fail exactly its own checks"
echo status_displayoff > "$FAKE/app_mode"
expect_measure "with the display off the scroll isn't judged, the wheel's reaching the list is (P9S-G)" 0 -- --status --label stl13
output_has "its verdict" "Status line: pass"
if report_of stl13 | grep -Fq 'display off: scroll not judged (scroll_moved=0)'; then ok; else bad "the report doesn't say the scroll wasn't judged"; fi
if report_of stl13 | grep -Fq 'drawn again from the root, display off: status-aqua.png, status-dark.png, status-glass.png'; then ok; else bad "the report doesn't say the images were drawn again"; fi
echo status_listdraw > "$FAKE/app_mode"
expect_measure "a list draw under the pill fails it (C8)" 2 -- --status --label stl5
output_has "says which" "Status line: fail: The storm: reads at most one per 250 ms and one more"
if report_of stl5 | grep -q '^- status line, status r1 app: '; then ok; else bad "the report doesn't flag the failed status launch"; fi
/bin/rm -f "${FAKE:?}/app_mode"
expect_measure "the panel rule on status-panels.txt" 0 -- --status --layout "$PL/status-panels.txt" --label stl6
output_has "its verdict" "Status line (the panel rule, status-panels.txt): pass"
same "the plan's rule" "$(plan_status "$ROOT/out/stl6.status.r1.app.a1/plan.json")" \
    "['status'] True panels ['f10k', 'f50k', 'kind', 'provider', 'rule'] None status"
same "the run copy's layout has base's GUIDs" "$(grep -c "jl_bind=guid:{$BOUND_10K}" "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "1"
if [ -n "$(ls "$ROOT/out/stl6.status.r1.app.a1" | grep '^status-.*\.png$')" ]; then bad "the rule's run takes no images"; else ok; fi
expect_measure "and on bound-mixed.txt (C3)" 0 -- --status --layout "$PL/bound-mixed.txt" --label stl7
output_has "its verdict" "Status line (the panel rule, bound-mixed.txt): pass"
same "its rule" "$(plan_status "$ROOT/out/stl7.status.r1.app.a1/plan.json" | awk '{ print $3 }')" "mixed"
expect_measure "noguard with a rule fails its set too: a pass of the control" 0 -- --status --status-fault noguard --layout "$PL/bound-mixed.txt" --label stl8
output_has "says so" "Status line (the panel rule, bound-mixed.txt) (fault noguard): control ok, failed as expected: The stop while the run loop runs (C4)"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: fields refresh (P9S-F)"
plan_fields() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print([x["kind"] for x in p["trials"]], sorted(t), [(r.get("k"), r["layout"]) for r in t["rounds"]], t["storm"], t["gap_ms"], p.get("pin_settings"), p["matrix"])' "$1"; }
expect_measure "it needs a label" 1 -- --fields
expect_measure "not with the status line" 1 -- --fields --status --label fl0
output_has "says so" "--fields takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the decorated trial" 1 -- --fields --decorated --label fl0
output_has "says so" "--fields takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the edits trial" 1 -- --fields --edits --label fl0
expect_measure "nor a reused copy" 1 -- --fields --reuse-run --label fl0
expect_measure "nor a style" 1 -- --fields --style rows --label fl0
expect_measure "nor a layout" 1 -- --fields --layout "$PL/bound-mixed.txt" --label fl0
expect_measure "nor a matrix" 1 -- --fields --matrix hit --label fl0
expect_measure "a dry run" 0 -- --fields --label fldry --dry-run
output_has "the fixture active" "probe_sandbox.sh prepare-run --active"
output_has "the provider registered" "--plan-file $ROOT/out/fldry.fields.r1.app.a1/plan-input.json --fields"
output_has "the launch" "fldry.fields.r1.app.a1: fields: the probe's field provider, a header with its field, 10 refresh rounds 1 s apart (K 1 to all, contiguous and scattered), a storm of 10, C10's switch back"
output_has "the quit's check" "probe_sandbox.sh quit-check fldry.fields.r1.app.a1"
output_has "the verdict to come" "probe_report.py --fields-verdict"
same "it writes nothing" "$(launch_folders fldry)" "0"
expect_measure "the launch" 0 -- --fields --label fl1
output_has "its verdict" "Fields refresh: pass"
output_has "where the numbers are" "The numbers: the report's \"Fields refresh\" section"
same "the plan: the trial, its fixtures, the rounds, the storm, the gap, nothing pinned" "$(plan_fields "$ROOT/out/fl1.fields.r1.app.a1/plan.json")" \
    "['fields'] ['f10k', 'f50k', 'gap_ms', 'kind', 'rounds', 'storm'] [(1, 'contiguous'), (50, 'contiguous'), (50, 'scattered'), (256, 'contiguous'), (256, 'scattered'), (257, 'contiguous'), (257, 'scattered'), (2000, 'contiguous'), (2000, 'scattered'), (None, 'all')] {'rounds': 10, 'k': 100, 'gap_ms': 1000} 1000 None fields"
same "with the provider asked for" "$(cat "$FAKE/fields_env")" "1"
same "and no other launch has it" "$(grep -c 'SPL_PROBE_FIELDS=1' "$FAKE/open.log")" "1"
same "its quit checked" "$(inflight_status fl1.fields.r1.app.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "fl1.fields"
if report_of fl1 | grep -q '^## Fields refresh'; then ok; else bad "the report has no Fields refresh section"; fi
if report_of fl1 | grep -q '^Storm over 10 rounds: main ms p50 1.20, max 1.20'; then ok; else bad "the report has no storm line"; fi
expect_measure "a rerun has nothing to do" 0 -- --fields --label fl1
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label fl1x --reuse-run
output_has "says so" "--shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo fields_stale > "$FAKE/app_mode"
expect_measure "a round whose headers never showed its value fails it" 2 -- --fields --label fl2
output_has "says which" "Fields refresh: fail: Every round's headers showed its new value within the cap"
output_has "and exits" "a check of the fields trial failed"
if report_of fl2 | grep -q "^- fields refresh, fields r1 app: Every round's headers showed its new value within the cap"; then ok; else bad "the report doesn't flag the failed fields launch"; fi
echo fields_c10stale > "$FAKE/app_mode"
expect_measure "a switch back whose headers never showed the value fails it (C10)" 2 -- --fields --label fl3
output_has "says which" "Fields refresh: fail: C10: refreshed while another list was on screen, the switch back's headers showed the new value"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: search (U1-0)"
plan_search() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); print([(t["kind"], t.get("cold"), sorted(t)) for t in p["trials"]], p.get("pin_settings"), p["matrix"], p["phase"])' "$1"; }
expect_measure "it needs a label" 1 -- --search
expect_measure "not with the fields trial" 1 -- --search --fields --label se0
output_has "says so" "--search takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the decorated trial" 1 -- --search --decorated --label se0
output_has "says so" "--search takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the edits trial" 1 -- --search --edits --label se0
expect_measure "nor a reused copy" 1 -- --search --reuse-run --label se0
expect_measure "nor a style" 1 -- --search --style rows --label se0
expect_measure "nor a matrix" 1 -- --search --matrix hit --label se0
expect_measure "a dry run" 0 -- --search --label sedry --dry-run
output_has "four launches" "The search run: 4 launches on one run copy with the 10k fixture active"
output_has "the quiet first launch" "sedry.search.r1.prime.a1: quiet: the copy's first launch, nothing timed"
output_has "a fresh clone of it" "probe_sandbox.sh reclone"
output_has "the OS-cold launch" "sedry.search.r1.os.a1: search, os-cold: the census"
output_has "Shape U built on main, in one go and in slices" "Shape U's index built on main in one go and in slices of 4096 a run-loop turn"
output_has "the app-cold launch" "sedry.search.r1.app.a1: search, app-cold: the census"
output_has "the quit's check" "probe_sandbox.sh quit-check sedry.search.r1.app.a1"
output_has "the off-main launch, last" "[4/4] sedry.search.r1.offmain.a1: search_offmain: create_index over no tracks on main, add_tracks off main 4096 tracks a step"
output_has "its wait takes a crash as its answer" "probe_sandbox.sh wait sedry.search.r1.offmain.a1 --timeout"
output_has "with --crash-ok" "--crash-ok"
output_has "the report to come" "probe_report.py --search-report $ROOT/out/sedry.search.r1.os.a<n> $ROOT/out/sedry.search.r1.app.a<n> --search-offmain $ROOT/out/sedry.search.r1.offmain.a<n>"
same "it writes nothing" "$(launch_folders sedry)" "0"
expect_measure "the launches" 0 -- --search --label se1
output_has "the exit's verdicts" "| Corpus shape | Shape U |"
output_has "the off-main launch's own" "| add_tracks off main | ok |"
output_has "said when it ran" "The off-main launch ran its plan: kind=search_offmain status=ok, last step release, end."
output_has "where the report is" "The search report: $ROOT/out/se1.search.md"
same "the prime's plan: quiet, nothing pinned" "$(plan_search "$ROOT/out/se1.search.r1.prime.a1/plan.json")" \
    "[('quiet', None, ['kind'])] None search prime"
same "the OS-cold plan: the trial, its fixtures" "$(plan_search "$ROOT/out/se1.search.r1.os.a1/plan.json")" \
    "[('search', 'os', ['cold', 'f10k', 'f50k', 'kind'])] None search os"
same "the app-cold plan" "$(plan_search "$ROOT/out/se1.search.r1.app.a1/plan.json")" \
    "[('search', 'app', ['cold', 'f10k', 'f50k', 'kind'])] None search app"
same "the copy is barred before the OS-cold launch starts" "$(cat "$FAKE/search_owner_os")" "se1.search.spent"
same "and the label's before the app-cold one" "$(cat "$FAKE/search_owner_app")" "se1.search"
same "the off-main plan: its kind alone" "$(plan_search "$ROOT/out/se1.search.r1.offmain.a1/plan.json")" \
    "[('search_offmain', None, ['kind'])] None search offmain"
same "on the search launches' copy" "$(cat "$FAKE/search_owner_offmain")" "se1.search"
same "the OS-cold launch's quit checked" "$(inflight_status se1.search.r1.os.a1)" "clean"
same "and the app-cold one's" "$(inflight_status se1.search.r1.app.a1)" "clean"
same "and the off-main one's" "$(inflight_status se1.search.r1.offmain.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "se1.search"
if grep -q '^## Exit' "$ROOT/out/se1.search.md"; then ok; else bad "the search report has no Exit section"; fi
if report_of se1 | grep -q '^## Search'; then ok; else bad "the label report has no Search section"; fi
if report_of se1 | grep -q '^- search r1 offmain, the off-main launch: ok'; then ok; else bad "the label report has no line for the off-main launch"; fi
expect_measure "a rerun has nothing to do" 0 -- --search --label se1
output_has "says so" "Nothing to run."
echo offmain_crash > "$FAKE/app_mode"
expect_measure "an off-main launch that crashes is the answer: the run doesn't fail" 0 -- --search --label se3
output_has "it names the step and the crash report" "The off-main launch ended early, in step add_tracks, chunk 1 of 2, begun and never ended: that is its answer, not retried. Crash report: $FAKE_HOME/Library/Logs/DiagnosticReports/foobar2000-"
same "never retried" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'se3.search.r1.offmain.*' | wc -l | tr -d ' ')" "1"
same "its crash noted, by pid" "$(sed -n 's/^report=//p' "$ROOT/out/se3.search.r1.offmain.a1/crashed.txt" | grep -c "foobar2000-$(cat "$ROOT/out/se3.search.r1.offmain.a1/launch.pid").ips")" "1"
same "its quit not checked, as there was none" "$(inflight_status se3.search.r1.offmain.a1) $(grep -c '^crashed=1$' "$ROOT/out/se3.search.r1.offmain.a1/measure.done")" "crashed 1"
output_has "the search report still written, the crash in it" "| add_tracks off main | crashed | crashed in step add_tracks, chunk 1 of 2, begun and never ended; crash report: $FAKE_HOME/Library/Logs/DiagnosticReports/foobar2000-"
output_has "and the shape judged without it" "| Corpus shape | Shape U |"
if report_of se3 | grep -q '^- search r1 offmain, the off-main launch: crashed, last step add_tracks, chunk 1 of 2, begun and never ended\.$'; then ok; else bad "the label report doesn't say where the off-main launch crashed"; fi
/bin/rm -f "${FAKE:?}/app_mode"
expect_measure "a rerun after the crash has nothing to do" 0 -- --search --label se3
output_has "says so" "Nothing to run."
/bin/rm -f "${FAKE_HOME:?}"/Library/Logs/DiagnosticReports/foobar2000-*
expect_measure "no timing on that copy" 1 -- --matrix hit --label se1x --reuse-run
output_has "says so" "--shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo search_nofilter > "$FAKE/app_mode"
expect_measure "a core with no filter manager ends the trial early, and the run fails" 2 -- --search --label se2
output_has "says so" "a search launch's trial didn't end ok"
if report_of se2 | grep -q "^- search, search r1 os: the trial no_filter"; then ok; else bad "the report doesn't flag the search launch that didn't end ok"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "launch: --fake-source (U1-4, U3-2)"
expect "it needs a spec" 1 -- launch fs1 --fake-source
output_has "says so" "--fake-source needs 1 or stream"
expect "one of the two, nothing else" 1 -- launch fs1 --fake-source 2
output_has "says so" "--fake-source takes 1 or stream: '2'"
expect "nor the next option" 1 -- launch fs1 --fake-source --status
output_has "says so" "--fake-source takes 1 or stream: '--status'"

section "measure_open_path.sh: search host (U1-4)"
plan_search_host() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print([x["kind"] for x in p["trials"]], sorted(t), t.get("engine"), p.get("pin_settings"), p["matrix"], p["phase"])' "$1"; }
expect_measure "it needs a label" 1 -- --search-host
expect_measure "not with the search census" 1 -- --search-host --search --label sh0
output_has "says so" "--search-host takes a label, --engine, --split-local, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the fields trial" 1 -- --search-host --fields --label sh0
output_has "says so" "--search-host takes a label, --engine, --split-local, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "--engine goes with it alone" 1 -- --search-flow --engine core --label sh0
output_has "says so" "--engine goes with --search-host"
expect_measure "own or core, nothing else" 1 -- --search-host --engine fast --label sh0
output_has "says so" "--engine takes own or core: 'fast'"
expect_measure "and it needs a value" 1 -- --search-host --engine
output_has "says so" "--engine needs own or core"
expect_measure "nor a reused copy" 1 -- --search-host --reuse-run --label sh0
expect_measure "nor a style" 1 -- --search-host --style rows --label sh0
expect_measure "nor a matrix" 1 -- --search-host --matrix hit --label sh0
expect_measure "a dry run" 0 -- --search-host --label shdry --dry-run
output_has "the fixture active" "probe_sandbox.sh prepare-run --active"
output_has "the fake sources registered" "--plan-file $ROOT/out/shdry.search_host.r1.app.a1/plan-input.json --fake-source 1"
output_has "the launch" "shdry.search_host.r1.app.a1: search_host: one host session over Local (own engine) and the three fake sources"
output_has "the quit's check" "probe_sandbox.sh quit-check shdry.search_host.r1.app.a1"
output_has "the verdict to come" "probe_report.py --search-host-verdict"
same "it writes nothing" "$(launch_folders shdry)" "0"
expect_measure "the launch" 0 -- --search-host --label sh1
output_has "its verdict" "Search host: pass"
output_has "where the numbers are" "The numbers: $ROOT/out/sh1.search_host.md"
same "the plan: the trial, its fixture, the own engine pinned" "$(plan_search_host "$ROOT/out/sh1.search_host.r1.app.a1/plan.json")" \
    "['search_host'] ['engine', 'f10k', 'kind'] 1 {'search_engine': 1} search_host app"
same "with the fake sources asked for" "$(cat "$FAKE/fake_source_env")" "1"
same "and no other launch has them" "$(grep -c 'SPL_PROBE_FAKE_SOURCE=1' "$FAKE/open.log")" "1"
same "its quit checked" "$(inflight_status sh1.search_host.r1.app.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "sh1.search_host"
if grep -q '^| Throw: isolated, logged once | pass |' "$ROOT/out/sh1.search_host.md"; then ok; else bad "the numbers have no throw row"; fi
if report_of sh1 | grep -q '^- search_host r1 app: pass\.$'; then ok; else bad "the label report has no search host line"; fi
expect_measure "a rerun has nothing to do" 0 -- --search-host --label sh1
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label sh1x --reuse-run
output_has "says so" "--shell-trial, --status, --fields, --search, $REUSE_TAIL"
# U3-1 P0: the core engine through the host, pinned in the overlay and the trial's plan, judged by its last keys.
expect_measure "a core dry run" 0 -- --search-host --engine core --label shcdry --dry-run
output_has "the core engine pinned" "the core engine pinned and the probe's fake sources"
output_has "the launch" "shcdry.search_host.r1.app.a1: search_host: one host session over Local (core engine) and the three fake sources"
same "it writes nothing" "$(launch_folders shcdry)" "0"
expect_measure "the core launch" 0 -- --search-host --engine core --label sh3
output_has "its verdict" "Search host: pass"
same "the plan: the core engine pinned, in the overlay and the trial" \
    "$(plan_search_host "$ROOT/out/sh3.search_host.r1.app.a1/plan.json")" \
    "['search_host'] ['engine', 'f10k', 'kind'] 0 {'search_engine': 0} search_host app"
if grep -q "^| Local through the host: each pick's last key p95 < 600 ms at N (core) | pass |" "$ROOT/out/sh3.search_host.md"; then ok; else bad "the core launch's numbers have no core row"; fi
if cat "$ROOT/out/sh3.search_host.r1.app.a1"/events-*.tsv | grep -q "engine_pinned=0"; then ok; else bad "the core launch's trial didn't echo its engine"; fi
# U3-1 P6: Local's split, pinned in the overlay and the trial's plan; each of Library's and Elsewhere's keys judged.
expect_measure "--split-local goes with --search-host alone" 1 -- --search-flow --split-local --label sh0
output_has "says so" "--split-local goes with --search-host"
expect_measure "a split dry run" 0 -- --search-host --split-local --label shsdry --dry-run
output_has "the split pinned" "the own engine pinned, Local split and the probe's fake sources"
output_has "the launch" "shsdry.search_host.r1.app.a1: search_host: one host session over Local (own engine, split into Library and Elsewhere) and the three fake sources"
same "it writes nothing" "$(launch_folders shsdry)" "0"
expect_measure "the split launch" 0 -- --search-host --split-local --label sh4
output_has "its verdict" "Search host: pass"
same "the plan: the split pinned, in the overlay and the trial" \
    "$(plan_search_host "$ROOT/out/sh4.search_host.r1.app.a1/plan.json")" \
    "['search_host'] ['engine', 'f10k', 'kind', 'split_local'] 1 {'search_engine': 1, 'search_split_local': 1} search_host app"
if grep -q "^| Local through the host: p95 < 30 ms at N and at 100k (own), Library (source 0) | pass |" "$ROOT/out/sh4.search_host.md" &&
    grep -q "^| Local through the host: p95 < 30 ms at N and at 100k (own), Elsewhere (source 1) | pass |" "$ROOT/out/sh4.search_host.md"; then ok; else bad "the split launch's numbers don't have a Local row for each source"; fi
if cat "$ROOT/out/sh4.search_host.r1.app.a1"/events-*.tsv | grep -q "split=1 split_pinned=1"; then ok; else bad "the split launch's trial didn't echo its split"; fi
echo host_late > "$FAKE/app_mode"
expect_measure "a late page the session took fails it" 2 -- --search-host --label sh2
output_has "says which" "Search host: fail: Cancel storm: 0 late pages, one on_done per task"
output_has "and exits" "a check of the search host trial failed"
if report_of sh2 | grep -q '^- search_host r1 app: FAIL: Cancel storm: 0 late pages, one on_done per task\.$'; then ok; else bad "the label report doesn't flag the failed search host launch"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: search flow (U2-1)"
plan_search_flow() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print([x["kind"] for x in p["trials"]], sorted(t), json.dumps(p.get("pin_settings"), sort_keys=True), p["matrix"], p["phase"])' "$1"; }
expect_measure "it needs a label" 1 -- --search-flow
expect_measure "not with the search host" 1 -- --search-flow --search-host --label sf0
output_has "says so" "--search-flow takes a label, --rows, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor a launch it hasn't got" 1 -- --search-flow --rows search_flow_plain,cached-top --label sf0
output_has "names it" "no launch 'cached-top' in the search flow"
expect_measure "two of the launches alone, in a dry run" 0 -- --search-flow --rows search_flow_instant,search_flow_plain --label sfrows --dry-run
output_has "counts them" "The search flow run: 2 launches"
output_has "the first" "sfrows.search_flow_instant.r1.app.a1:"
output_has "the second" "sfrows.search_flow_plain.r1.app.a1:"
if grep -Fq "sfrows.search_flow.r1.app.a1:" <<< "$OUTPUT"; then bad "a launch --rows didn't name is in the plan"; else ok; fi
expect_measure "nor a reused copy" 1 -- --search-flow --reuse-run --label sf0
expect_measure "nor a style" 1 -- --search-flow --style rows --label sf0
expect_measure "a dry run" 0 -- --search-flow --label sfdry --dry-run
output_has "launch 1's layout" "prepare-run --layout $(dirname "$DRIVER")/layouts/search-browser.txt --active"
output_has "launch 3's" "prepare-run --layout $(dirname "$DRIVER")/layouts/search-split.txt --active"
output_has "launch 1" "sfdry.search_flow.r1.app.a1: search_flow with search-browser.txt, Browsing on"
output_has "launch 2" "sfdry.search_flow_off.r1.app.a1: search_flow with search-browser.txt, Browsing off"
output_has "launch 2's seed: the old key only" "--seed-legacy-browsing 1"
output_has "launch 3" "sfdry.search_flow_split.r1.app.a1: search_flow with search-split.txt, Browsing on"
output_has "launch 4" "sfdry.search_flow_splitlocal.r1.app.a1: search_flow with search-browser.txt, Browsing on, Local split"
output_has "launch 5" "sfdry.search_flow_instant.r1.app.a1: search_flow with search-browser.txt, Browsing on, the search mode Instant"
output_has "launch 6's layout" "prepare-run --layout $(dirname "$DRIVER")/layouts/search-plain.txt --active"
output_has "launch 6" "sfdry.search_flow_plain.r1.app.a1: search_flow with search-plain.txt, Browsing on, a plain panel on the 10k fixture"
output_has "launch 7's layout and the shell" "prepare-run --add-component foo_jl_shell --layout $(dirname "$DRIVER")/layouts/search-shell.txt --active"
output_has "Browsing on in the store, for the shell" "--seed-browsing 1"
output_has "launch 7" "sfdry.search_flow_shell.r1.app.a1: search_flow with search-shell.txt, JL Shell added, Browsing on"
output_has "the quit's check" "probe_sandbox.sh quit-check sfdry.search_flow.r1.app.a1"
output_has "the verdicts to come" "probe_report.py --search-flow-verdict"
same "it writes nothing" "$(launch_folders sfdry)" "0"
expect_measure "the launches" 0 -- --search-flow --label sf1
output_has "launch 1's verdict" "Search flow, search_flow: pass"
output_has "launch 2's" "Search flow, search_flow_off: pass"
output_has "launch 3's" "Search flow, search_flow_split: pass"
output_has "launch 4's" "Search flow, search_flow_splitlocal: pass"
output_has "launch 5's" "Search flow, search_flow_instant: pass"
output_has "launch 6's" "Search flow, search_flow_plain: pass"
output_has "launch 7's" "Search flow, search_flow_shell: pass"
output_has "where the numbers are" "The numbers: $ROOT/out/sf1.search_flow.md"
same "launch 1's plan: the trial, its fixture, the own engine and Browsing on" \
    "$(plan_search_flow "$ROOT/out/sf1.search_flow.r1.app.a1/plan.json")" \
    "['search_flow'] ['f10k', 'kind'] {\"jl.browsing.enabled\": 1, \"search_engine\": 1} search_flow app"
same "launch 2's: Browsing off" "$(plan_search_flow "$ROOT/out/sf1.search_flow_off.r1.app.a1/plan.json")" \
    "['search_flow'] ['f10k', 'kind'] {\"jl.browsing.enabled\": null, \"search_engine\": 1} search_flow app"
same "launch 4's: Local split, pinned in the overlay and the trial" "$(plan_search_flow "$ROOT/out/sf1.search_flow_splitlocal.r1.app.a1/plan.json")" \
    "['search_flow'] ['f10k', 'kind', 'split_local'] {\"jl.browsing.enabled\": 1, \"search_engine\": 1, \"search_split_local\": 1} search_flow app"
same "launch 5's: Instant, pinned in the overlay and said in the trial" "$(plan_search_flow "$ROOT/out/sf1.search_flow_instant.r1.app.a1/plan.json")" \
    "['search_flow'] ['f10k', 'instant', 'kind'] {\"jl.browsing.enabled\": 1, \"search_engine\": 1, \"search_mode\": 1} search_flow app"
same "launch 6's: the plain panel, said in the trial" "$(plan_search_flow "$ROOT/out/sf1.search_flow_plain.r1.app.a1/plan.json")" \
    "['search_flow'] ['f10k', 'kind', 'plain'] {\"jl.browsing.enabled\": 1, \"search_engine\": 1} search_flow app"
same "launch 7's: the shell" "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0].get("shell"))' "$ROOT/out/sf1.search_flow_shell.r1.app.a1/plan.json")" "1"
same "its quit checked" "$(inflight_status sf1.search_flow.r1.app.a1)" "clean"
same "the run copy is the label's, the last launch's layout" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "sf1.search_flow_shell"
if grep -q 'pages=jl_search' "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt" 2>/dev/null; then ok; else bad "the last run copy doesn't have search-shell.txt"; fi
if [ -d "$ROOT/run/Library/foobar2000-v2/user-components/foo_jl_shell" ]; then ok; else bad "the last run copy has no JL Shell"; fi
if [ "$(grep -c '^## Search flow (U2-1)$' "$ROOT/out/sf1.search_flow.md")" = 7 ]; then ok; else bad "the numbers don't have the seven launches"; fi
if [ "$(grep -c '^| Instant: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 6 ]; then ok; else bad "the numbers don't have the Instant launch's six rows"; fi
if grep -q '^| near | 1 | 14000 |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers don't have the Instant launch's settles"; fi
if grep -q '^| Split lines: .* | pass |' "$ROOT/out/sf1.search_flow.md" && grep -q '^| Show all under Library and Elsewhere: .* | pass |' "$ROOT/out/sf1.search_flow.md" &&
    grep -q '^| The strip.s menu: .* | pass |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers don't have the split launch's rows"; fi
if [ "$(grep -c '^| Sections while typing: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 3 ]; then ok; else bad "the numbers don't have the sections row in each Browsing-on launch"; fi
if [ "$(grep -c '^| Cover follows focus: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have the focus row in launches 1 and 3"; fi
if [ "$(grep -c '^| Glass shot: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have the Glass row in launches 1 and 3"; fi
if [ "$(grep -c '^| Field and strip drawn in every shot: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 3 ]; then ok; else bad "the numbers don't have the field and strip row in launches 1, 3 and 7"; fi
if [ "$(grep -c '^| Return uncovers: every Show and a no-match Return | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have the uncover row in launches 1 and 3"; fi
if grep -q '^| Return with Browsing off shows the prompt and writes nothing | pass |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers have no prompt row"; fi
if [ "$(grep -c '^| Row verbs: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have the row verbs in launches 1 and 3"; fi
if grep -q '^| Row verb with Browsing off shows the prompt and writes nothing | pass |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers have no row verb with Browsing off"; fi
if [ "$(grep -c '^| A result-row drag: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have the row drag in launches 1 and 3"; fi
if [ "$(grep -c '^| Back to the results: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have Back to the results in launches 1 and 3"; fi
if [ "$(grep -c '^| Album and artist links in the Browser: .* | pass |' "$ROOT/out/sf1.search_flow.md")" = 2 ]; then ok; else bad "the numbers don't have the links in launches 1 and 3"; fi
if grep -q '^| With Local split a navigation shows .* | pass |' "$ROOT/out/sf1.search_flow.md" && grep -q '^| Album and artist links in a plain panel: .* | pass |' "$ROOT/out/sf1.search_flow.md" &&
    grep -q '^| A link from the shell.s Playlist page .* | pass |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers don't have the split, plain and shell launches' links"; fi
if [ "$(grep -c '^| Album and artist counts: the index.s within Local.s 2,000-hit window, "+" past it | pass |' "$ROOT/out/sf1.search_flow.md")" = 3 ]; then ok; else bad "the numbers don't have the album and artist row in each launch"; fi
if grep -q '^| Turn On Browsing writes the switch alone; the Browser appears and the Return shows | pass |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers have no turn-on row"; fi
if grep -q '^| The first Play makes Now Playing (recorded, nothing plays) | pass |' "$ROOT/out/sf1.search_flow.md"; then ok; else bad "the numbers have no first-play row"; fi
if report_of sf1 | grep -q '^- search_flow_split r1 app: pass\.$'; then ok; else bad "the label report has no search flow line"; fi
same "and no search idle flag for its launches" "$(report_of sf1 | grep -c 'with no jl_search')" "0"
expect_measure "a rerun has nothing to do" 0 -- --search-flow --label sf1
output_has "says so" "search_flow_shell: nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label sf1x --reuse-run
output_has "says so" "$REUSE_TAIL"
echo flow_slow > "$FAKE/app_mode"
expect_measure "slow grouped draws fail the Browsing-on launches" 2 -- --search-flow --label sf2
output_has "says which" "Search flow, search_flow: fail: Return to the first grouped draw: p95 < 100 ms near 10k hits, warm"
output_has "the off launch has no Shows to time" "Search flow, search_flow_off: pass"
output_has "and exits" "a check of the search flow trial failed"
echo flow_instant_slow > "$FAKE/app_mode"
expect_measure "slow Shows near the ceiling fail the Instant launch" 2 -- --search-flow --label sf3
output_has "says which" "Search flow, search_flow_instant: fail: Instant: at 15,000 hits a Show and the panel's refresh take under 8 ms, from the texts near it"
output_has "the launch in Preview has none of them" "Search flow, search_flow: pass"
echo flow_links_bad > "$FAKE/app_mode"
expect_measure "a double-click on a link that navigates fails the launches with links in a panel" 2 -- --search-flow --label sf4
output_has "says which" "Search flow, search_flow: fail: Album and artist links in the Browser: "
output_has "the plain panel's too" "Search flow, search_flow_plain: fail: Album and artist links in a plain panel: "
output_has "the shell launch has no double-click" "Search flow, search_flow_shell: pass"
output_has "a split launch with nothing in both sources says what it didn't test" "Search flow, search_flow_splitlocal: pass; not tested: With Local split a navigation shows"
if grep -q '^| With Local split a navigation shows .* | not tested | NOT TESTED: ' "$ROOT/out/sf4.search_flow.md"; then ok; else bad "the numbers call the split's link a pass"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: search stream (U3-2)"
expect_measure "it needs a label" 1 -- --search-stream
expect_measure "not with the search flow" 1 -- --search-stream --search-flow --label ss0
output_has "says so" "--search-stream takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the search host" 1 -- --search-host --search-stream --label ss0
output_has "says so" "--search-stream takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor File Info" 1 -- --fileinfo --search-stream --label ss0
output_has "says so" "--search-stream takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "--engine doesn't go with it" 1 -- --search-stream --engine own --label ss0
expect_measure "nor rows" 1 -- --search-stream --rows search_flow --label ss0
expect_measure "nor a reused copy" 1 -- --search-stream --reuse-run --label ss0
expect_measure "nor a style" 1 -- --search-stream --style rows --label ss0
expect_measure "a dry run" 0 -- --search-stream --label ssdry --dry-run
output_has "its layout" "probe_sandbox.sh prepare-run --layout $(dirname "$DRIVER")/layouts/search-browser.txt --active"
output_has "the stream fakes registered" "--plan-file $ROOT/out/ssdry.search_stream.r1.app.a1/plan-input.json --fake-source stream"
output_has "the launch" "ssdry.search_stream.r1.app.a1: search_flow with search-browser.txt, Browsing on, the three fake sources of the stream spec"
output_has "the quit's check" "probe_sandbox.sh quit-check ssdry.search_stream.r1.app.a1"
output_has "the verdict to come" "probe_report.py --search-stream-verdict"
same "it writes nothing" "$(launch_folders ssdry)" "0"
expect_measure "the launch" 0 -- --search-stream --label ss1
output_has "its verdict" "Search stream: pass"
output_has "where the numbers are" "The numbers: $ROOT/out/ss1.search_stream.md"
same "the plan: the stream, its fixture, the own engine and Preview pinned" "$(plan_search_flow "$ROOT/out/ss1.search_stream.r1.app.a1/plan.json")" \
    "['search_flow'] ['f10k', 'kind', 'stream'] {\"jl.browsing.enabled\": 1, \"search_engine\": 1, \"search_mode\": 0} search_stream app"
same "with the stream fakes asked for" "$(cat "$FAKE/fake_source_env")" "stream"
same "and no other launch has them" "$(grep -c 'SPL_PROBE_FAKE_SOURCE=stream' "$FAKE/open.log")" "1"
same "its quit checked" "$(inflight_status ss1.search_stream.r1.app.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "ss1.search_stream"
if grep -q '^| No filled row moves | pass |' "$ROOT/out/ss1.search_stream.md"; then ok; else bad "the numbers have no row for the rows' places"; fi
if [ "$(grep -cE "^\| (A Single source plays one track|A fake's album shows its tracks|A fake's track row plays its section) \| pass \|" "$ROOT/out/ss1.search_stream.md")" = 3 ]; then ok; else bad "the numbers don't have the verbs' three rows"; fi
if grep -q '^| 28 | 96 | 3600.0 | 5100.0 |' "$ROOT/out/ss1.search_stream.md"; then ok; else bad "the numbers don't say what a refresh costs"; fi
if report_of ss1 | grep -q '^- search_stream r1 app: pass\.$'; then ok; else bad "the label report has no search stream line"; fi
same "and not as a search flow launch" "$(report_of ss1 | grep -c '^## Search flow')" "0"
same "and no search idle flag for it" "$(report_of ss1 | grep -c 'with no jl_search')" "0"
expect_measure "a rerun has nothing to do" 0 -- --search-stream --label ss1
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label ss1x --reuse-run
output_has "says so" "$REUSE_TAIL"
echo stream_moved > "$FAKE/app_mode"
expect_measure "a filled row that moved fails it" 2 -- --search-stream --label ss2
output_has "says which" "Search stream: fail: No filled row moves"
output_has "and exits" "a check of the search stream trial failed"
echo stream_slow > "$FAKE/app_mode"
expect_measure "a pass over the CPU rule is noted, not failed" 0 -- --search-stream --label ss3
output_has "says so" "Search stream: pass; noted: Sections while streaming"
echo stream_plain > "$FAKE/app_mode"
expect_measure "a fake the host read as another than the spec's fails it" 2 -- --search-stream --label ss4
output_has "says which" "Search stream: fail: The stream trial ran"
if grep -q 'the host read Fake B with enter 0, not 1' "$ROOT/out/ss4.search_stream.md"; then ok; else bad "the numbers don't say what the host read"; fi
/bin/rm -f "${FAKE:?}/app_mode"
mkdir -p "$ROOT/out/ss5.search_stream.md"
expect_measure "numbers that can't be written fail it, whatever the verdict" 2 -- --search-stream --label ss5
output_has "the verdict was a pass" "Search stream: pass"
output_has "says so" "the numbers couldn't be written to $ROOT/out/ss5.search_stream.md"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: tag editing (S47)"
# These launches have no volume bookmarks, so a file open on the mount fails them: a mount without the run copy in it.
mkdir -p "$FAKE/mount"
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE/mount" > "$ROOT/local.conf"
TAG_FIXTURE_SCRIPT="$(cd "$(dirname "$DRIVER")" && pwd)/fixtures/make_tag_fixture.py"
printf '%s\n' "$(cd "$(dirname "$DRIVER")/../Tests" && pwd)/fake_tag_edit.py" > "$FAKE/tag_edit_module"
expect_measure "it needs a label" 1 -- --tag-edit
expect_measure "not with File Info" 1 -- --tag-edit --fileinfo --label te0
output_has "says so" "--tag-edit takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the search stream" 1 -- --search-stream --tag-edit --label te0
output_has "says so" "--tag-edit takes a label"
expect_measure "nor a reused copy" 1 -- --tag-edit --reuse-run --label te0
expect_measure "nor a style, as it has both" 1 -- --tag-edit --style rows --label te0
expect_measure "a dry run" 0 -- --tag-edit --label tedry --dry-run
output_has "the fixture to make, under the probe root" "fixtures/make_tag_fixture.py --root $ROOT"
output_has "no volume to reach" "--no-volume-bookmarks"
output_has "the launch's own copies" "fixtures/make_tag_fixture.py --root $ROOT --launch $ROOT/out/tedry.tag_edit.r1.app.a1"
output_has "the field provider" "--plan-file $ROOT/out/tedry.tag_edit.r1.app.a1/plan-input.json --fields"
output_has "the verdict to come" "probe_report.py --tag-edit-verdict"
same "it writes nothing" "$(launch_folders tedry)" "0"
same "nor the fixture" "$([ -e "$ROOT/fixtures" ] && echo there || echo none)" "none"
expect_measure "the launch" 0 -- --tag-edit --label te1
output_has "its verdict" "Tag editing: pass"
same "the fixture is under the probe root" "$(ls "$ROOT/fixtures/tag-edit" | tr '\n' ' ')" "bare.flac bare.mp3 full.flac full.mp3 keys.mp3 readonly.flac sheet.cue sheet.wav "
same "its copies are in the launch's folder" "$(ls -d "$ROOT/out/te1.tag_edit.r1.app.a1/tags/list_title/full.flac")" "$ROOT/out/te1.tag_edit.r1.app.a1/tags/list_title/full.flac"
same "with the field provider" "$(cat "$FAKE/tag_env")" "1"
same "no volume bookmark in its copy" "$(grep '^volume_bookmarks=' "$ROOT/out/te1.tag_edit.r1.app.a1/measure.done")" "volume_bookmarks=0"
same "its quit checked" "$(inflight_status te1.tag_edit.r1.app.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "te1.tag_edit"
same "the label report's section, every check passed" "$(report_of te1 | grep -c '^| .* | pass | ')" "9"
expect_measure "a rerun has nothing to do" 0 -- --tag-edit --label te1
output_has "says so" "tag_edit: nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label te1x --reuse-run
output_has "says so" "$REUSE_TAIL"
python3 -I "$TAG_FIXTURE_SCRIPT" --root "$ROOT" --launch "$ROOT/out/te1.tag_edit.r1.app.a1" > /dev/null 2>&1
same "copies are made once" "$?" "2"
python3 -I "$TAG_FIXTURE_SCRIPT" --root "$ROOT" --launch "$ROOT/run" > /dev/null 2>&1
same "and only in a folder under out" "$?" "2"
echo tag_lost > "$FAKE/app_mode"
expect_measure "an edit that lost another field fails it" 2 -- --tag-edit --label te2
output_has "says which check" "Tag editing: fail: Each file written has the wanted values, and every other field, block and audio byte as before"
if report_of te2 | grep -q 'rows_bpm_mp3: COMMENT is none, not Fixture comment'; then ok; else bad "the report doesn't name the lost field"; fi
/bin/rm -f "${FAKE:?}/app_mode"
printf 'x' >> "$ROOT/fixtures/tag-edit/sheet.cue"
expect_measure "a fixture that differs stops it before a launch" 1 -- --tag-edit --label te3
same "with none" "$(launch_folders te3)" "0"
python3 -I "$TAG_FIXTURE_SCRIPT" --root "$(dirname "$DRIVER")" > /dev/null 2>&1
same "a root in the repo is refused" "$?" "2"
/bin/rm -rf "${ROOT:?}/fixtures" "${ROOT:?}/run"

section "measure_open_path.sh: tag links (S48)"
printf '%s\n' "$(cd "$(dirname "$DRIVER")/../Tests" && pwd)/fake_tag_links.py" > "$FAKE/tag_links_module"
expect_measure "it needs a label" 1 -- --tag-links
expect_measure "not with tag editing" 1 -- --tag-links --tag-edit --label tl0
output_has "says so" "--tag-links takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the search flow" 1 -- --search-flow --tag-links --label tl0
output_has "says so" "--tag-links takes a label"
expect_measure "nor a reused copy" 1 -- --tag-links --reuse-run --label tl0
expect_measure "a dry run" 0 -- --tag-links --label tldry --dry-run
output_has "its layout" "prepare-run --layout $(dirname "$DRIVER")/layouts/search-plain.txt --active"
output_has "no volume to reach" "--no-volume-bookmarks"
output_has "the launch's own files" "fixtures/make_link_fixture.py --root $ROOT --launch $ROOT/out/tldry.tag_links.r1.app.a1"
output_has "the verdict to come" "probe_report.py --tag-links-verdict"
same "it writes nothing" "$(launch_folders tldry)" "0"
expect_measure "the launch" 0 -- --tag-links --label tl1
output_has "its verdict" "Tag links: pass"
same "no volume bookmark in its copy" "$(grep '^volume_bookmarks=' "$ROOT/out/tl1.tag_links.r1.app.a1/measure.done")" "volume_bookmarks=0"
same "its quit checked" "$(inflight_status tl1.tag_links.r1.app.a1)" "clean"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "tl1.tag_links"
same "the label report's section, every check passed" "$(report_of tl1 | grep -c '^| .* | pass | ')" "8"
expect_measure "a rerun has nothing to do" 0 -- --tag-links --label tl1
output_has "says so" "tag_links: nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label tl1x --reuse-run
output_has "says so" "$REUSE_TAIL"
echo links_differ > "$FAKE/app_mode"
expect_measure "engines that find different tracks fail it" 2 -- --tag-links --label tl2
output_has "says which check" "Tag links: fail: Each link and typed text finds the reference's tracks, the same ones on both engines"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE" > "$ROOT/local.conf"

section "measure_open_path.sh: notes"
printf '%s\n' "$(dirname "$DRIVER")/probe_report.py" > "$FAKE/notes_module"
expect_measure "it needs a label" 1 -- --notes
expect_measure "not with the sort" 1 -- --notes --sort --label nt0
output_has "says so" "--notes takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "a dry run" 0 -- --notes --label ntdry --dry-run
output_has "launch 2" "ntdry.notes.r2.app.a1: notes part 2: what the quit saved"
same "it writes nothing" "$(launch_folders ntdry)" "0"
expect_measure "the pair" 0 -- --notes --label nt1
output_has "its verdict" "Notes: pass"
same "both quits checked" "$(cat "$ROOT"/out/nt1.notes.r?.app.a1/measure.done | grep -c '^quit=clean$')" "2"
expect_measure "a rerun has nothing to do" 0 -- --notes --label nt1
output_has "says so" "notes: nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label nt1x --reuse-run
output_has "says so" "$REUSE_TAIL"
echo notes_lost > "$FAKE/app_mode"
expect_measure "a note the second launch finds elsewhere fails it" 2 -- --notes --label nt2
output_has "says which check" "Notes: fail: found: why=misplaced at=0,10,40"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: group pattern (P9-5)"
expect_measure "it needs a label" 1 -- --group-pattern
expect_measure "not with the router" 1 -- --group-pattern --router --label gp0
output_has "says so" "--group-pattern takes a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor the edits trial, which it runs itself" 1 -- --group-pattern --edits --label gp0
expect_measure "nor Preferences" 1 -- --group-pattern --prefs --label gp0
expect_measure "nor a reused copy" 1 -- --group-pattern --reuse-run --label gp0
expect_measure "nor a style" 1 -- --group-pattern --style grid --label gp0
expect_measure "a dry run" 0 -- --group-pattern --label gpdry --dry-run
output_has "the fixture to make, under the probe root" "fixtures/make_group_fixture.py --root $ROOT"
output_has "launch 1" "gpdry.group_pattern.r1.app.a1: group_pattern: the fixture off and on in List, Rows and Grid"
output_has "launch 2, under B" "gpdry.group_pattern.r2.app.a1: group_preset invariant: cold 10k top cold"
output_has "the verdict to come" "probe_report.py --group-pattern-verdict"
same "it writes nothing" "$(launch_folders gpdry)" "0"
same "nor the fixture" "$([ -e "$ROOT/fixtures" ] && echo there || echo none)" "none"
GROUP_FIXTURE_SCRIPT="$(dirname "$DRIVER")/fixtures/make_group_fixture.py"
same "the fixture: made under the probe root" "$(python3 -I "$GROUP_FIXTURE_SCRIPT" --root "$ROOT")" "$ROOT/fixtures/group"
same "its files" "$(ls "$ROOT/fixtures/group" | tr '\n' ' ')" "fixture.wav next.cue split.cue tagged.cue "
same "made again: already there, nothing written" "$(python3 -I "$GROUP_FIXTURE_SCRIPT" --root "$ROOT")" "$ROOT/fixtures/group"
printf 'x' >> "$ROOT/fixtures/group/next.cue"
python3 -I "$GROUP_FIXTURE_SCRIPT" --root "$ROOT" > /dev/null 2>&1
same "a fixture that differs is refused, never written after it's made" "$?" "2"
python3 -I "$GROUP_FIXTURE_SCRIPT" --root "$(dirname "$DRIVER")" > /dev/null 2>&1
same "a root in the repo is refused" "$?" "2"
/bin/rm -rf "${ROOT:?}/fixtures"

section "measure_open_path.sh: the header sort (P9-7)"
expect_measure "it needs a label" 1 -- --sort
expect_measure "not with the router" 1 -- --sort --router --label so0
output_has "says so" "--sort takes a label, --bound or --quit, --own-window, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor Preferences" 1 -- --sort --prefs --label so0
expect_measure "nor a reused copy" 1 -- --sort --reuse-run --label so0
expect_measure "nor both variants" 1 -- --sort --bound --quit --label so0
output_has "says so" "--sort takes --bound or --quit, not both"
expect_measure "--quit alone" 1 -- --quit --label so0
output_has "says so" "--quit goes with --sort"
expect_measure "--own-window alone (P9-8)" 1 -- --own-window on --label so0
output_has "says so" "--own-window goes with --sort"
expect_measure "--own-window takes on or off" 1 -- --sort --own-window maybe --label so0
output_has "says so" "--own-window takes on or off: 'maybe'"
expect_measure "--own-window needs a value" 1 -- --sort --label so0 --own-window
output_has "says so" "--own-window needs on or off"
expect_measure "a dry run" 0 -- --sort --label sodry --dry-run
output_has "the fixture active" "probe_sandbox.sh prepare-run --active"
output_has "the launch" "sodry.sort.r1.app.a1: sort main: 10k and 50k by a header click"
output_has "the verdict to come" "probe_report.py --sort-verdict"
same "it writes nothing" "$(launch_folders sodry)" "0"
expect_measure "a dry run of an A/B arm (P9-8)" 0 -- --sort --own-window off --label sodry --dry-run
output_has "the arm on the launch's line" "own_window off (P9-8's A/B)"
same "it writes nothing" "$(launch_folders sodry)" "0"
expect_measure "a dry run of the quit pair" 0 -- --sort --quit --label sodry --dry-run
output_has "launch 1, checked as an in-flight quit" "probe_sandbox.sh quit-check sodry.sort_quit.r1.app.a1"
output_has "launch 2" "sodry.sort_quit.r2.app.a1: smoke, then sort quit_check"
output_has "the pair's verdict to come" "probe_report.py --sort-quit-verdict"
expect_measure "the launch" 0 -- --sort --label so1
output_has "its verdict" "Header sort (main): pass"
same "the plan: the main variant, both fixtures, nothing pinned" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print([x["kind"] for x in p["trials"]], t.get("variant"), sorted(k for k in t if k.startswith("f")), p.get("pin_settings"), p["matrix"])' "$ROOT/out/so1.sort.r1.app.a1/plan.json")" \
    "['sort'] main ['f10k', 'f50k'] None sort"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "so1.sort"
if report_of so1 | grep -q '^## Header sort'; then ok; else bad "the report has no Header sort section"; fi
same "no arm: the plan has no own_window" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("own_window", "absent"))' "$ROOT/out/so1.sort.r1.app.a1/plan.json")" "absent"
expect_measure "an A/B arm, off (P9-8)" 0 -- --sort --own-window off --label so5
output_has "its verdict" "Header sort (main): pass"
expect_measure "and on" 0 -- --sort --own-window on --label so6
same "the plans' own_window" \
    "$(for l in so5 so6; do python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["own_window"])' "$ROOT/out/$l.sort.r1.app.a1/plan.json"; done | tr '\n' ' ')" \
    "False True "
if report_of so6 | grep -q '^sort r1 app, main, own_window on: pass\.$'; then ok; else bad "the report doesn't name the arm"; fi
same "the A/B: the on arm drew no stale header" \
    "$(python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --sort-ab "$ROOT/out/so5.sort.r1.app.a1" "$ROOT/out/so6.sort.r1.app.a1" | tail -1)" "result: gain"
same "and with the arms the wrong way round, no gain" \
    "$(python3 -I -B "$(dirname "$DRIVER")/probe_report.py" --sort-ab "$ROOT/out/so1.sort.r1.app.a1" "$ROOT/out/so5.sort.r1.app.a1" | tail -1)" \
    "result: no gain: so1.sort.r1.app.a1 has no own_window in its plan; no launch with own_window on"
expect_measure "a rerun has nothing to do" 0 -- --sort --label so1
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label so1x --reuse-run
output_has "says so" "--prefs, --group-pattern, --sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
echo sort_bad > "$FAKE/app_mode"
expect_measure "an unverified sort fails it" 2 -- --sort --label so2
output_has "says which" "Header sort (main): fail: 10k: a click sorts ascending, verified by the host's own sort; the mark and the chevron on its column"
output_has "and exits" "a check of the sort trial failed"
if report_of so2 | grep -q '^- header sort, sort r1 app: '; then ok; else bad "the report doesn't flag the failed sort launch"; fi
/bin/rm -f "${FAKE:?}/app_mode"
expect_measure "the bound launch" 0 -- --sort --bound --label so3
output_has "its verdict" "Header sort (bound): pass"
same "the run copy's layout is bound-pair's" "$(grep -c 'jl_bind=guid:' "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "2"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "so3.sort_bound"
expect_measure "the quit pair" 0 -- --sort --quit --label so4
output_has "its verdict" "Header sort (quit): pass: the sort's work aborted by the quit"
same "launch 1 checked as an in-flight quit" "$(grep -c '^quit=clean$' "$ROOT/out/so4.sort_quit.r1.app.a1/measure.done")" "1"
same "launch 2's plan: smoke, then quit_check" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); print([(x["kind"], x.get("variant")) for x in p["trials"]])' "$ROOT/out/so4.sort_quit.r2.app.a1/plan.json")" \
    "[('smoke', None), ('sort', 'quit_check')]"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the shell trial (P9-9)"
st_plan_of() {
    python3 -I -c 'import json, sys
p = json.load(open(sys.argv[1]))
t = p["trials"]
s = [x for x in t if x["kind"] == "shell_trial"][0]
print([x["kind"] for x in t], s.get("run"), s.get("action"), s.get("fault", "-"))' "$ROOT/out/$1/plan.json"
}
RUN_SHELL="$ROOT/run/Library/foobar2000-v2"
expect_measure "it needs a run" 1 -- --shell-trial
expect_measure "a run it hasn't got" 1 -- --shell-trial restart --label st0
output_has "says which" "--shell-trial takes one of: main edited after_saved after_state after_layout corrupt_saved back_after_edited_copy back_after_restore skip_restore. 'restart' isn't one"
expect_measure "it needs a label" 1 -- --shell-trial main
expect_measure "not with the panels" 1 -- --shell-trial main --panels --layout "$PL/shell-tabs.txt" --label st0
output_has "says so" "--shell-trial takes a run, a label, --component, --dry-run and --no-daily-ok, and nothing else"
expect_measure "nor a component added by hand" 1 -- --shell-trial main --add-component foo_jl_shell --label st0
expect_measure "nor the sort" 1 -- --shell-trial main --sort --label st0
expect_measure "nor the welcome sheet" 1 -- --shell-trial main --welcome skip --label st0
expect_measure "nor a reused copy" 1 -- --shell-trial main --reuse-run --label st0
expect_measure "nor a style" 1 -- --shell-trial main --style grid --label st0
same "shell-trial-edited.txt: one JL Shell line that no switch writes" "$(cat "$PL/shell-trial-edited.txt")" "jl_shell mode=tabs pages=simplaylist"
expect_measure "a dry run" 0 -- --shell-trial main --label stdry --dry-run
output_has "three launches" "The shell trial run main: 3 launches on one fresh run copy with JL Shell added (switch back mode)"
output_has "the shell into the copy" "probe_sandbox.sh prepare-run --add-component foo_jl_shell"
output_has "launch 1" "stdry.shell_trial.r1.app.a1: shell_trial switch"
output_has "launch 2" "stdry.shell_trial.r2.app.a1: shell_trial back"
output_has "launch 3, then listops and smoke" "stdry.shell_trial.r3.app.a1: shell_trial mode, then quiet 10k listops listops, listops 10k listops listops, then smoke"
output_has "prefs-diff takes tabs and fails on a removed key (N14)" "probe_sandbox.sh prefs-diff stdry.shell_trial.r1.app.a1 --restore --allow-added-tabs --fail-removed"
output_has "launch 3's smoke-check" "probe_sandbox.sh smoke-check stdry.shell_trial.r3.app.a<n>"
output_has "the verdict to come" "probe_report.py --shell-trial-verdict"
output_has "and what it says of R2" "probe_report.py --shell-trial-r2 on the same launches"
same "no wait takes a fault exit" "$(printf '%s\n' "$OUTPUT" | grep -c -- '--fault-exit')" "0"
same "it writes nothing" "$(launch_folders stdry)" "0"
expect_measure "a dry run of a step fault" 0 -- --shell-trial after_state --label stdry --dry-run
output_has "two launches" "The shell trial run after_state: 2 launches on one fresh run copy with JL Shell added (switch mode)"
output_has "the fault's launch" "stdry.shell_trial.r1.app.a1: shell_trial switch with the fault after_state, which exits there (70) as a crash would"
output_has "its wait takes the fault exit" "probe_sandbox.sh wait stdry.shell_trial.r1.app.a1 --timeout 720 --fault-exit"
same "and only its" "$(printf '%s\n' "$OUTPUT" | grep -c -- '--fault-exit')" "1"
same "a switch stopped at its fault takes no R2" "$(printf '%s\n' "$OUTPUT" | grep -c -- '--shell-trial-r2')" "0"
expect_measure "a dry run of the edit" 0 -- --shell-trial edited --label stdry --dry-run
output_has "the edit between launches 1 and 2" "probe_sandbox.sh prepare-run --layout $PL/shell-trial-edited.txt"
expect_measure "a dry run of back_after_edited_copy (N7)" 0 -- --shell-trial back_after_edited_copy --label stdry --dry-run
output_has "three launches, the last a Back" "The shell trial run back_after_edited_copy: 3 launches on one fresh run copy with JL Shell added (switch back back)"
output_has "the edit between launches 1 and 2" "probe_sandbox.sh prepare-run --layout $PL/shell-trial-edited.txt"
output_has "launch 2's Back stops at the fault" "stdry.shell_trial.r2.app.a1: shell_trial back with the fault back_after_edited_copy, which exits there (70) as a crash would"
output_has "launch 3's Back has none" "stdry.shell_trial.r3.app.a1: shell_trial back"
same "only launch 2's wait takes a fault exit" "$(printf '%s\n' "$OUTPUT" | grep -c -- '--fault-exit')" "1"
expect_measure "a dry run of the negative control" 0 -- --shell-trial skip_restore --label stdry --dry-run
output_has "its Back" "stdry.shell_trial.r2.app.a1: shell_trial back with the fault skip_restore"

expect_measure "main" 0 -- --shell-trial main --label stm
output_has "its verdict" "Shell trial (main): pass"
same "launch 1: the switch" "$(st_plan_of stm.shell_trial.r1.app.a1)" "['shell_trial'] main switch -"
same "launch 2: back" "$(st_plan_of stm.shell_trial.r2.app.a1)" "['shell_trial'] main back -"
same "launch 3: mode, listops, smoke" "$(st_plan_of stm.shell_trial.r3.app.a1)" "['shell_trial', 'quiet', 'listops', 'smoke'] main mode -"
same_file "the copy's layout as base's again" "$ROOT/base/Library/foobar2000-v2/UI-Layout.txt" "$RUN_SHELL/UI-Layout.txt"
same "the saved copy kept, state.txt gone" "$(ls "$RUN_SHELL/simplaylist_shell" | tr '\n' ' ')" "UI-Layout.saved.txt "
same "JL Shell in the copy" "$(ls "$RUN_SHELL/user-components" | grep -c '^foo_jl_shell$')" "1"
same "and never in base" "$(ls "$ROOT/base/Library/foobar2000-v2/user-components" | grep -c '^foo_jl_shell$')" "0"
same "launch 1's census: the trial's own files" "$(sed -n 's/^census=//p' "$ROOT/out/stm.shell_trial.r1.app.a1/measure.done")" "untouched"
same "its census after has the switch's line" "$(grep -c '^layout vh=' "$ROOT/out/stm.shell_trial.r1.app.a1/census-after.txt")" "1"
same "the run copy is the label's" "$(cut -d' ' -f1 "$ROOT/run/.measure_owner")" "stm.shell_trial"
if report_of stm | grep -q '^## Shell trial'; then ok; else bad "the report has no Shell trial section"; fi
if report_of stm | grep -q '^- the shell trial run'; then bad "the report flags a passing shell trial"; else ok; fi
expect_measure "a rerun has nothing to do" 0 -- --shell-trial main --label stm
output_has "says so" "Nothing to run."
expect_measure "no timing on that copy" 1 -- --matrix hit --label stmx --reuse-run
output_has "says so" "--sort, --shell-trial, --status, --fields, --search, $REUSE_TAIL"
expect_measure "edited" 0 -- --shell-trial edited --label ste
output_has "its verdict" "Shell trial (edited): pass"
same_file "the edit kept as UI-Layout.shell-edited.txt" "$PL/shell-trial-edited.txt" "$RUN_SHELL/simplaylist_shell/UI-Layout.shell-edited.txt"
expect_measure "after_layout" 0 -- --shell-trial after_layout --label stal
output_has "its verdict" "Shell trial (after_layout): pass"
same "launch 1 ended at its fault, with no plan_done" \
    "$(cat "$ROOT/out/stal.shell_trial.r1.app.a1"/events-*.tsv | grep -c '^# plan_done') $(cat "$ROOT/out/stal.shell_trial.r1.app.a1"/events-*.tsv | grep -c '^# fault_exit')" "0 1"
same "the copy left in the shell" "$(cat "$RUN_SHELL/UI-Layout.txt" | cut -d' ' -f1)" "jl_shell"
for fault in after_saved after_state corrupt_saved back_after_restore; do
    expect_measure "$fault" 0 -- --shell-trial "$fault" --label "st_$fault"
    output_has "its verdict" "Shell trial ($fault): pass"
done
# N7's back_after_edited_copy state: the edit's copy written, the layout not yet restored. Launch 3's Back from there ends.
expect_measure "back_after_edited_copy" 0 -- --shell-trial back_after_edited_copy --label st_back_after_edited_copy
output_has "its verdict" "Shell trial (back_after_edited_copy): pass"
same "launch 2: back, stopped at the fault" "$(st_plan_of st_back_after_edited_copy.shell_trial.r2.app.a1)" \
    "['shell_trial'] back_after_edited_copy back back_after_edited_copy"
same "launch 3: back" "$(st_plan_of st_back_after_edited_copy.shell_trial.r3.app.a1)" "['shell_trial'] back_after_edited_copy back -"
same "launch 2's line: stopped from in_shell_edited with the edit kept" \
    "$(cat "$ROOT/out/st_back_after_edited_copy.shell_trial.r2.app.a1"/events-*.tsv | grep '^# shell_trial	' | grep -o 'step=[a-z_]* result=[a-z]* mode_before=[a-z_]* mode=[a-z_]*\|kept_edited=[01]' | tr '\n' ' ')" \
    "step=back_after_edited_copy result=stopped mode_before=in_shell_edited mode=in_shell_edited kept_edited=1 "
same "launch 3 read in_shell_edited and ended ready" \
    "$(cat "$ROOT/out/st_back_after_edited_copy.shell_trial.r3.app.a1"/events-*.tsv | grep '^# shell_trial	' | grep -o 'result=[a-z]* mode_before=[a-z_]* mode=[a-z_]*')" \
    "result=done mode_before=in_shell_edited mode=ready"
same_file "the copy's layout as base's again" "$ROOT/base/Library/foobar2000-v2/UI-Layout.txt" "$RUN_SHELL/UI-Layout.txt"
same_file "the edit kept as UI-Layout.shell-edited.txt" "$PL/shell-trial-edited.txt" "$RUN_SHELL/simplaylist_shell/UI-Layout.shell-edited.txt"
same "state.txt gone" "$(ls "$RUN_SHELL/simplaylist_shell" | tr '\n' ' ')" "UI-Layout.saved.txt UI-Layout.shell-edited.txt "
expect_measure "the negative control fails" 2 -- --shell-trial skip_restore --label stsk
output_has "says which" "Shell trial (skip_restore): fail: Launch 2's Back ran to its end from in_shell and put the saved bytes back: the mode reads ready"
output_has "and the file check" "Launch 3: UI-Layout.txt is the layout as it was before the run, byte for byte"
output_has "says it must" "skip_restore is the negative control: its verdict must fail."
output_has "and exits" "a check of the shell trial failed"
if report_of stsk | grep -q '^- the shell trial run'; then bad "the report flags the negative control"; else ok; fi
echo shell_rewrite > "$FAKE/app_mode"
expect_measure "R2 not holding fails, and says the stop condition" 2 -- --shell-trial main --label str2
output_has "the R2 check" "R2: after launch 1's quit UI-Layout.txt still holds the line the switch wrote"
output_has "the stop condition" "R2 doesn't hold: the host rewrote UI-Layout.txt at launch 1's quit ("
output_has "and P9-10 waits" "P9-10 doesn't start; report to the user"
if report_of str2 | grep -q "^- the shell trial run: R2"; then ok; else bad "the report doesn't flag R2"; fi
# A switch that never wrote the line measures nothing of R2: a plain failure, not the stop condition.
echo shell_switch_fails > "$FAKE/app_mode"
expect_measure "R2 not measured fails, without the stop condition" 2 -- --shell-trial main --label str2n
output_has "the check" "R2 was measured: launch 1's switch is shown to have written the line"
output_has "says R2 wasn't measured, and why" "R2 was not measured: launch 1's switch didn't run to its end: action=switch step=end result=failed"
if printf '%s\n' "$OUTPUT" | grep -q "R2 doesn't hold"; then bad "a switch that never wrote said the stop condition"; else ok; fi
output_has "and exits as a plain failure" "a check of the shell trial failed"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: role panels (W14)"
plan_role() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print(t.get("role_panels"), t.get("role_steps"), t.get("bound_steps"), p.get("pin_settings"))' "$1"; }
expect_measure "--role-steps alone" 1 -- --role-steps --label pr0
output_has "says so" "--layout, --add-component, --hold, --menu-preview and --role-steps go with --panels"
expect_measure "--role-steps with a layout that has no role panel" 1 -- --panels --role-steps --label pr0 --layout "$PL/shell-typed.txt"
output_has "says so" "--role-steps goes with a role layout"
expect_measure "nor with the menu preview" 1 -- --panels --role-steps --menu-preview --label pr0 --layout "$PL/role-pair.txt"
expect_measure "nor with the roles trial" 1 -- --roles --role-steps --label pr0
cp "$PL/role-pair.txt" "$FAKE/role-other.txt"
expect_measure "a layout with role binds under another name" 1 -- --panels --label pr0 --layout "$FAKE/role-other.txt"
output_has "says so" "a layout with role binds is role-pair.txt"
expect_measure "a dry run of the role steps" 0 -- --panels --role-steps --label prdry --layout "$PL/role-pair.txt" --dry-run
output_has "the role steps in its line" "prdry.panels.r1.app.a1: panels, held 0 s, role panels with Browsing off, then the role steps (mode 1, 0, 1)"
output_has "the verdict to come" "probe_report.py --role-panels-verdict"
same "it writes nothing" "$(launch_folders prdry)" "0"
expect_measure "role-pair with Browsing off" 0 -- --panels --label pr1 --layout "$PL/role-pair.txt"
same "the plan: role panels, no role steps, nothing pinned" "$(plan_role "$ROOT/out/pr1.panels.r1.app.a1/plan.json")" "1 None None None"
same "the run copy's layout is role-pair's" "$(grep -c 'jl_bind=role:' "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt")" "2"
output_has "its verdict" "Role panels: pass"
if report_of pr1 | grep -q '^panels r1 app, Browsing off: pass\.$'; then ok; else bad "no role panels verdict in the report"; fi
echo role_band_bad > "$FAKE/app_mode"
expect_measure "a role panel that isn't the placeholder fails it" 2 -- --panels --label pr2 --layout "$PL/role-pair.txt"
output_has "says which" "Role panels: fail: At each of the four steps both role panels say Browsing is off over an empty list (D226)"
output_has "and exits" "a check of the role panels failed"
if report_of pr2 | grep -q '^- the role panels, panels r1 app: '; then ok; else bad "the report doesn't flag the failed role panels"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: a pinned style (W8)"
plan_pinned() { python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][0]; print(t.get("global_rows"), t.get("bound_steps"), t.get("role_panels"), t.get("menu_preview"))' "$1"; }
same "the layout: jl_style=grid beside a plain panel" "$(cat "$PL/styles-pinned.txt")" "$(printf 'splitter vertical style=thin\n simplaylist jl_style=grid\n simplaylist')"
cp "$PL/styles-pinned.txt" "$FAKE/pinned-other.txt"
expect_measure "a layout with jl_style under another name" 1 -- --panels --label py0 --layout "$FAKE/pinned-other.txt"
output_has "says so" "a layout with jl_style is styles-pinned.txt"
expect_measure "nor with the menu preview" 1 -- --panels --menu-preview --label py0 --layout "$PL/styles-pinned.txt"
output_has "says so" "--menu-preview with styles-pinned.txt"
expect_measure "a dry run" 0 -- --panels --label pydry --layout "$PL/styles-pinned.txt" --dry-run
output_has "global_rows in its line" "pydry.panels.r1.app.a1: panels, held 0 s, then global_rows (display_style 1)"
output_has "the layout to prepare-run" "probe_sandbox.sh prepare-run --layout $PL/styles-pinned.txt"
output_has "the verdict to come" "probe_report.py --styles-pinned-verdict"
same "it writes nothing" "$(launch_folders pydry)" "0"
expect_measure "the launch" 0 -- --panels --label py1 --layout "$PL/styles-pinned.txt"
same "the plan asks for global_rows alone" "$(plan_pinned "$ROOT/out/py1.panels.r1.app.a1/plan.json")" "1 None None None"
if /usr/bin/cmp -s "$PL/styles-pinned.txt" "$ROOT/run/Library/foobar2000-v2/UI-Layout.txt"; then ok; else bad "the run copy's layout isn't the template"; fi
output_has "five steps in its summary" "Panels: 2 panels (0 host=0, 1 host=0); 5 of 5 steps settled; 5 window captures"
output_has "its verdict" "Pinned style: pass"
if report_of py1 | grep -q '^panels r1 app: pass\.$'; then ok; else bad "no pinned style verdict in the report"; fi
exists "global_rows's image" "$ROOT/out/py1.panels.r1.app.a1/panels-global_rows.png"
expect_measure "a plain layout asks for no global_rows" 0 -- --panels --label py2 --layout "$PL/shell-typed.txt"
same "its plan" "$(plan_pinned "$ROOT/out/py2.panels.r1.app.a1/plan.json")" "None None None None"
if grep -q 'Pinned style' <<< "$OUTPUT"; then bad "a plain layout has no pinned style verdict"; else ok; fi
echo pinned_ignored > "$FAKE/app_mode"
expect_measure "a build that ignores jl_style fails it (the negative control's shape)" 2 -- --panels --label py3 --layout "$PL/styles-pinned.txt"
output_has "on what the panels show" "Pinned style: fail: Two visible panels: one with jl_style=grid, one with none; The pinned panel shows Grid with no column header at every step, global_rows included (D221)"
output_has "and exits" "a check of the pinned style failed"
if report_of py3 | grep -q '^- the pinned style, panels r1 app: '; then ok; else bad "the report doesn't flag the failed pinned style"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the styles trial"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --styles
output_has "says so" "and no --styles"
expect_measure "--first-visit alone" 1 -- --first-visit --label y0
output_has "says so" "--first-visit goes with --styles"
expect_measure "nor with a matrix" 1 -- --matrix hit --label y0 --first-visit
expect_measure "it takes no rows" 1 -- --styles --label y0 --rows 10k-deep
output_has "says so" "take a label and no matrix"
expect_measure "nor a reused copy" 1 -- --styles --label y0 --reuse-run
expect_measure "it's one or another" 1 -- --styles --knob --label y0
output_has "says so" "not both"
expect_measure "it needs a label" 1 -- --styles
output_has "says so" "--label is required"
expect_measure "a dry run" 0 -- --styles --label ydry --dry-run
output_has "three launches" "3 launches to run"
output_has "the steps" "Steps: list (header_display_style=0,display_style=0,rows_group_headers=1,grid_tile_size=1), preview (preview=4,7,3), preview-commit (preview=7,commit=0), header2 (header_display_style=2), header0 (header_display_style=0), rows-light (display_style=1,rows_group_headers=1), rows-none (display_style=1,rows_group_headers=0), list (header_display_style=0,display_style=0,rows_group_headers=1), grid-m (display_style=2,grid_tile_size=1), grid-m-narrower (width=-200), grid-m-wider (width=200), grid-l (grid_tile_size=2), rows-light (display_style=1,rows_group_headers=1), grid-s (display_style=2,grid_tile_size=0), grid-s-open (grid_open=1), list-open (display_style=0), grid-s-back (display_style=2), list (header_display_style=0,display_style=0,rows_group_headers=1,grid_tile_size=1)."
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "a first visiting launch" "ydry.prime.a1: quiet 10k prime prime, switch 10k prime prime, switch 50k prime prime"
output_has "each fixture after a quiet trial on the other" "ydry.styles-10k.r1.app.a1: quiet 50k deep quiet, styles 10k deep styles, steps list preview preview-commit header2 header0 rows-light rows-none list grid-m grid-m-narrower grid-m-wider grid-l rows-light grid-s grid-s-open list-open grid-s-back list"
output_has "and the other" "ydry.styles-50k.r1.app.a1: quiet 10k deep quiet, styles 50k deep styles, steps list preview preview-commit header2 header0 rows-light rows-none list grid-m grid-m-narrower grid-m-wider grid-l rows-light grid-s grid-s-open list-open grid-s-back list"
same "the first visit and the 50k launch with the 10k fixture active, the 10k launch with the 50k one, both deep each time" \
    "$(sed -n "s/^ *probe_sandbox.sh prepare-run --active \([0-9]*\) --anchor $GUID_10K 8000 0.0 --anchor $GUID_50K 40000 0.0 .*/\1/p" <<< "$OUTPUT" | tr '\n' ' ')" \
    "$(for guid in "$GUID_10K" "$GUID_50K" "$GUID_10K"; do grep -n -F "$guid:" "$BASE_LISTS/index.txt" | head -1 | awk -F: '{ printf "%d ", $1 - 1 }'; done)"
output_has "the wait grows by a minute a step, 18 of them" "wait ydry.styles-10k.r1.app.a1 --timeout 1800"
output_has "the verdict" "probe_report.py --styles-verdict"
same "with its layout files" "$(grep -c -- '--no-layouts' <<< "$OUTPUT")" "0"
if printf '%s\n' "$OUTPUT" | grep -q -- '--decorator'; then bad "no provider: nothing here looks at one"; else ok; fi
same "it writes nothing" "$(launch_folders ydry)" "0"
expect_measure "the covers fetched again, dry (G1)" 0 -- --styles --label ydryn --no-art-store --art-slots 8,4 --dry-run
same "each styles launch's copy loses the art store" "$(grep -c 'probe_sandbox.sh prepare-run .*--no-art-store' <<< "$OUTPUT")" "2"
same "and the first visiting launch's keeps it" "$(grep -B1 'ydryn.prime.a1' <<< "$OUTPUT" | grep -c -- '--no-art-store')" "0"
output_has "the slots" "Art load slots: 8 at once, overscan held back at 4 background"
expect_measure "a first visit, dry" 0 -- --styles --first-visit --label ydryf --dry-run
output_has "says so" "each after its copy has lost its layout files"
output_has "its rows" "ydryf.first-50k.r1.app.a1: quiet 10k deep quiet, styles 50k deep first, steps list preview preview-commit header2 header0 rows-light rows-none list grid-m grid-m-narrower grid-m-wider grid-l rows-light grid-s grid-s-open list-open grid-s-back list"
same "both launches lose their layout files, the first visiting one doesn't" "$(grep -c 'prepare-run .*--no-layouts' <<< "$OUTPUT")" "2"

expect_measure "the launches" 0 -- --styles --label y1
same "a first visiting launch and one per fixture" "$(launch_folders y1)" "3"
same "on one fresh copy" "$(resets_in y1)" "1"
exists "the first visiting launch" "$ROOT/out/y1.prime.a1/measure.done"
same "a quiet trial on the other fixture, then the styles trial on this one, with its steps" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"]; print(p["matrix"], [(x["kind"], x["label"]) for x in t], t[1]["visit"], t[1]["expect"], t[1]["anchor_seed"], [(s["name"], s.get("settings", s.get("width", s.get("grid_open", (s.get("preview"), s.get("commit")))))) for s in t[1]["steps"]])' "$ROOT/out/y1.styles-50k.r1.app.a1/plan.json")" \
    "styles [('quiet', '10k'), ('styles', '50k')] styles hit 40000 [('list', {'header_display_style': 0, 'display_style': 0, 'rows_group_headers': 1, 'grid_tile_size': 1}), ('preview', ([4, 7, 3], None)), ('preview-commit', ([7], 0)), ('header2', {'header_display_style': 2}), ('header0', {'header_display_style': 0}), ('rows-light', {'display_style': 1, 'rows_group_headers': 1}), ('rows-none', {'display_style': 1, 'rows_group_headers': 0}), ('list', {'header_display_style': 0, 'display_style': 0, 'rows_group_headers': 1}), ('grid-m', {'display_style': 2, 'grid_tile_size': 1}), ('grid-m-narrower', -200), ('grid-m-wider', 200), ('grid-l', {'grid_tile_size': 2}), ('rows-light', {'display_style': 1, 'rows_group_headers': 1}), ('grid-s', {'display_style': 2, 'grid_tile_size': 0}), ('grid-s-open', 1), ('list-open', {'display_style': 0}), ('grid-s-back', {'display_style': 2}), ('list', {'header_display_style': 0, 'display_style': 0, 'rows_group_headers': 1, 'grid_tile_size': 1})]"
same "a width step has a width and no settings" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][1]; print([sorted(s) for s in t["steps"] if "width" in s])' "$ROOT/out/y1.styles-50k.r1.app.a1/plan.json")" \
    "[['name', 'width'], ['name', 'width']]"
same "an open step has grid_open 1 and no settings" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][1]; print([(sorted(s), s["grid_open"]) for s in t["steps"] if "grid_open" in s])' "$ROOT/out/y1.styles-50k.r1.app.a1/plan.json")" \
    "[(['grid_open', 'name'], 1)]"
same "a preview step has its choices, a commit maybe, and no settings" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][1]; print([(sorted(s), s["preview"], s.get("commit")) for s in t["steps"] if "preview" in s])' "$ROOT/out/y1.styles-50k.r1.app.a1/plan.json")" \
    "[(['name', 'preview'], [4, 7, 3], None), (['commit', 'name', 'preview'], [7], 0)]"
# S44: what a preview mustn't write is owed in every styles launch: Rows' stored columns, one of them unreadable, a document
# of each launch's own.
same "Rows' stored columns: Duration and an entry that can't be read" \
    "$(for row in 10k 50k; do python3 -I -c 'import json, sys; print([c["id"] if isinstance(c, dict) else c for c in json.loads(json.load(open(sys.argv[1]))["rows_columns"])["columns"]])' "$ROOT/out/y1.styles-$row.r1.app.a1/plan.json"; done)" \
    "['builtin.duration', 'not a column, styles-10k']
['builtin.duration', 'not a column, styles-50k']"
same "and none for the first visiting launch" "$(grep -c rows_columns "$ROOT/out/y1.prime.a1/plan.json")" "0"
exists "the renders" "$ROOT/out/y1.styles-10k.r1.app.a1/styles-3-header2.png"
exists "and each preview's" "$ROOT/out/y1.styles-10k.r1.app.a1/styles-1-preview-c7.png"
output_has "the 10k verdict" "Styles styles-10k: pass"
output_has "the 50k verdict" "Styles styles-50k: pass"
if report_of y1 | grep -q '^## Styles'; then ok; else bad "no section in the report"; fi
if report_of y1 | grep -q 'No step opened the list again or started a detection job | pass'; then ok; else bad "the report doesn't pass the rebuilds"; fi
if report_of y1 | grep -q "The first and last steps' documents are the same height | pass"; then ok; else bad "the report doesn't pass the document's height"; fi
for check in "Each width step changed Grid's column count" "Each width step kept its anchor's tile row where it was" \
    "No width step applied settings, derived the rows or opened the list" "Every step drew in the style its settings asked for" \
    "Each open step opened a group in Grid" "Each open step kept its anchor where it was" \
    "No open step applied settings, derived the rows or opened the list" \
    "The open group stayed open across another style and back to Grid, at the same anchor track" \
    "Every step's line has the fields its kind needs" "Each preview step came back as it was, with nothing stored" \
    "Each committed preview stored its choice once and applied nothing more"; do
    if report_of y1 | grep -qF "$check | pass"; then ok; else bad "the report doesn't pass: $check"; fi
done
if report_of y1 | grep -qF "| 9 | grid-m-narrower | -200.00 | 1013.00 to 813.00 | 5 to 4 | 40000 | 28.00 | 28.00 | 0 | 0 | 0 |"; then ok; else bad "no width step's row in the report"; fi
if report_of y1 | grep -qF "Wanted bytes: at most 17.6 MiB, within the 48.0 MiB cap."; then ok; else bad "no wanted bytes in the report"; fi
if report_of y1 | grep -qF "| 14 | grid-s-open | 40012 | -1 to 40012 | 1218344.00 to 1218652.00 | 40000 | 28.00 | 28.00 | 0 | 0 | 0 |"; then ok; else bad "no open step's row in the report"; fi
same "and the matrix line" "$(sed -n 3p "$ROOT/out/y1.report.md" | cut -d. -f1)" "Matrix: styles"
expect_measure "a rerun has nothing to do" 0 -- --styles --label y1
same "no fourth launch" "$(launch_folders y1)" "3"

expect_measure "a first visit on the same copy" 0 -- --styles --first-visit --label y1
same "no first visiting launch again, its two" "$(launch_folders y1)" "5"
same "with no layout file" "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][1]; print(t["visit"], t["expect"])' "$ROOT/out/y1.first-10k.r1.app.a1/plan.json")" "first miss"
output_has "its verdict holds it to one job" "Styles first-10k: pass"
if report_of y1 | grep -q "One detection job in the whole trial, the first visit's | pass"; then ok; else bad "the report doesn't hold the first visit to one job"; fi

echo styles_bad > "$FAKE/app_mode"
expect_measure "a check that fails is a failure" 2 -- --styles --label y2
same "with the launches kept" "$(launch_folders y2)" "3"
output_has "says which" "Styles styles-10k: fail: No step's change is outside kLayout"
output_has "and where to look" "\"Styles\""
if report_of y2 | grep -q 'No step opened the list again or started a detection job | FAIL'; then ok; else bad "the report doesn't fail the rebuilds"; fi
if report_of y2 | grep -q "The first and last steps' documents are the same height | FAIL | .*22.00 pt apart"; then ok; else bad "the report doesn't fail the document's height"; fi
echo styles_width_bad > "$FAKE/app_mode"
expect_measure "a width step that left Grid's columns as they were is a failure" 2 -- --styles --label y4
output_has "says which" "Styles styles-10k: fail: Each width step changed Grid's column count"
if report_of y4 | grep -qF "Each width step changed Grid's column count | FAIL | grid-m-narrower (-200.00 pt): 5 to 5 columns"; then ok; else bad "the report doesn't fail the columns"; fi
echo styles_open_bad > "$FAKE/app_mode"
expect_measure "an open group closed back in Grid is a failure" 2 -- --styles --label y5
output_has "says which" "Styles styles-10k: fail: The open group stayed open across another style and back to Grid, at the same anchor track"
if report_of y5 | grep -qF "back in Grid at 16 (grid-s-back): open group -1"; then ok; else bad "the report doesn't say it closed"; fi
echo styles_cut > "$FAKE/app_mode"
expect_measure "a step's line cut short is a failure" 2 -- --styles --label y6
output_has "says which, first" "Styles styles-10k: fail: Every step's line has the fields its kind needs; Each width step kept its anchor's tile row where it was; Each open step kept its anchor where it was"
if report_of y6 | grep -qF "Every step's line has the fields its kind needs | FAIL | 8 (grid-m, settings): grid_wanted_bytes 18, under its 25 tiles in view x 296 px^2 x 4, 8761600; 9 (grid-m-narrower, width): no anchor_index, anchor_y_before, anchor_y_after; grid_wanted_bytes 14"; then ok; else bad "the report doesn't fail the cut lines"; fi
echo styles_cache > "$FAKE/app_mode"
expect_measure "an open that wasn't the cache case its plan says is a failure" 2 -- --styles --label y3
output_has "says which" "Styles styles-10k: fail: The switch's open was the cache case its plan says"
if report_of y3 | grep -q "The switch's open was the cache case its plan says | FAIL | cache miss, label hit"; then ok; else bad "the report doesn't fail the cache case"; fi
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: --style"
# Every launch of a run in one display style (Y7), through the plans' pin_settings, the probe's pin (D183).
pin_of() { python3 -I -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1])).get("pin_settings"), sort_keys=True))' "$1"; }
expect_measure "it needs a value" 1 -- --matrix hit --label st0 --style
output_has "says so" "--style needs list, rows or grid"
expect_measure "a style there isn't" 1 -- --matrix hit --label st0 --style tiles
output_has "says so" "--style is list, rows or grid: 'tiles'"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --style rows
output_has "says so" "--fixtures takes no --style"
expect_measure "nor --styles, whose steps set the style" 1 -- --styles --label st0 --style rows
output_has "says so" "--styles takes no --style"
expect_measure "a dry run" 0 -- --matrix hit --label stdry --rows 10k-deep --flick --style rows --dry-run
output_has "says the pin" 'Display style: rows, in every launch'"'"'s plan as pin_settings {"display_style": 1, "rows_group_headers": 1}.'
same "it writes nothing" "$(launch_folders stdry)" "0"
expect_measure "a flick in Rows" 0 -- --matrix hit --label st1 --rows 10k-deep --flick --style rows
same "every plan pins it, the first visiting launch's too" \
    "$(for plan in "$ROOT"/out/st1.*/plan.json; do pin_of "$plan"; done | sort | uniq -c | sed 's/^ *//')" \
    '4 {"display_style": 1, "rows_group_headers": 1}'
same "and the trials are what they are without it" \
    "$(python3 -I -c 'import json, sys; a, b = (json.load(open(p))["trials"] for p in sys.argv[1:3]); print(a == b)' "$ROOT/out/f1.10k-deep.r1.app.a1/plan.json" "$ROOT/out/st1.10k-deep.r1.app.a1/plan.json")" "True"
same "the report names it under the matrix line" "$(sed -n 4p "$ROOT/out/st1.report.md")" \
    "Display style, pinned by the plans (--style): rows, light group headers in 3 launches."
if report_of st1 | grep -q 'display style'; then bad "one style, pinned and noted in every launch, is flagged: $(report_of st1 | grep 'display style')"; else ok; fi
if report_of st1 | grep -q '^## Flick'; then ok; else bad "no flick table in a Rows report"; fi
same "a run with no --style has no pin, as before it" "$(pin_of "$ROOT/out/f1.10k-deep.r1.app.a1/plan.json")" "null"
if grep -q '^Display style' "$ROOT/out/f1.report.md"; then bad "a report with no --style names a style"; else ok; fi
/bin/rm -rf "${ROOT:?}/run"
# K3: the same with five columns in Rows, the plans' rows_columns. Without it a plan names none.
expect_measure "Rows' columns go with Rows" 1 -- --matrix hit --label st0 --rows 10k-deep --flick --rows-columns
output_has "says so" "--rows-columns goes with --style rows"
expect_measure "not with Grid" 1 -- --matrix hit --label st0 --rows 10k-deep --flick --style grid --rows-columns
expect_measure "nor in a mode that takes no style" 1 -- --prefs --rows-columns --label st0
expect_measure "a dry run with them" 0 -- --matrix hit --label st7dry --rows 10k-deep --flick --style rows --rows-columns --dry-run
output_has "says so" "Rows' columns: five, in every launch's plan as rows_columns."
expect_measure "a flick in Rows with five columns" 0 -- --matrix hit --label st7 --rows 10k-deep --flick --style rows --rows-columns
same "every plan names the five, as the string the key would hold" \
    "$(for plan in "$ROOT"/out/st7.*/plan.json; do python3 -I -c 'import json, sys; print(" ".join(c["name"] for c in json.loads(json.load(open(sys.argv[1]))["rows_columns"])["columns"]))' "$plan"; done | sort | uniq -c | sed 's/^ *//')" \
    "4 Album Date Codec BPM Duration"
same "the rest of the plan is the one without them" \
    "$(python3 -I -c 'import json, sys; a, b = (json.load(open(p)) for p in sys.argv[1:3]); print(a["trials"] == b["trials"], a["pin_settings"] == b["pin_settings"], "rows_columns" in a)' "$ROOT/out/st1.10k-deep.r1.app.a1/plan.json" "$ROOT/out/st7.10k-deep.r1.app.a1/plan.json")" "True True False"
if report_of st7 | grep -q '^- Rows, 10k, 5 columns drawn: longest draw [0-9.]* ms in 3 samples, under 8\.3 ms (S44)$'; then
    ok
else
    bad "the report doesn't hold the Rows flick's five columns to 8.3 ms"
fi
/bin/rm -rf "${ROOT:?}/run"
expect_measure "grid" 0 -- --matrix hit --label st2 --rows 10k-deep --style grid
same "pins display_style 2, medium tiles" "$(pin_of "$ROOT/out/st2.10k-deep.r1.app.a1/plan.json")" '{"display_style": 2, "grid_tile_size": 1, "rows_group_headers": 1}'
same "and says grid" "$(sed -n 4p "$ROOT/out/st2.report.md")" "Display style, pinned by the plans (--style): grid, medium tiles in 3 launches."
/bin/rm -rf "${ROOT:?}/run"
# Y10: Grid's flick and return per style, as Rows' (Y7): every plan pinned, the same trials as with no pin.
expect_measure "a flick in Grid" 0 -- --matrix hit --label st5 --rows 10k-deep --flick --style grid
same "every plan pins Grid, the first visiting launch's too" \
    "$(for plan in "$ROOT"/out/st5.*/plan.json; do pin_of "$plan"; done | sort | uniq -c | sed 's/^ *//')" \
    '4 {"display_style": 2, "grid_tile_size": 1, "rows_group_headers": 1}'
same "and the trials are what they are without it" \
    "$(python3 -I -c 'import json, sys; a, b = (json.load(open(p))["trials"] for p in sys.argv[1:3]); print(a == b)' "$ROOT/out/f1.10k-deep.r1.app.a1/plan.json" "$ROOT/out/st5.10k-deep.r1.app.a1/plan.json")" "True"
same "the report names Grid" "$(sed -n 4p "$ROOT/out/st5.report.md")" \
    "Display style, pinned by the plans (--style): grid, medium tiles in 3 launches."
if report_of st5 | grep -q '^## Flick'; then ok; else bad "no flick table in a Grid report"; fi
if report_of st5 | grep -q 'display style'; then bad "one style, pinned and noted in every launch, is flagged: $(report_of st5 | grep 'display style')"; else ok; fi
/bin/rm -rf "${ROOT:?}/run"
expect_measure "a return in Grid" 0 -- --matrix hit --label st6 --rows 10k-deep --no-art-store --return --style grid
same "every plan pins Grid" "$(for plan in "$ROOT"/out/st6.*/plan.json; do pin_of "$plan"; done | sort -u)" \
    '{"display_style": 2, "grid_tile_size": 1, "rows_group_headers": 1}'
same "and the trials are a return's without it" \
    "$(python3 -I -c 'import json, sys; a, b = (json.load(open(p))["trials"] for p in sys.argv[1:3]); print(a == b)' "$ROOT/out/r1.10k-deep.r1.app.a1/plan.json" "$ROOT/out/st6.10k-deep.r1.app.a1/plan.json")" "True"
if report_of st6 | grep -q '^## Art after a return'; then ok; else bad "no return table in a Grid report"; fi
same "the report names Grid" "$(sed -n 4p "$ROOT/out/st6.report.md")" \
    "Display style, pinned by the plans (--style): grid, medium tiles in 3 launches."
/bin/rm -rf "${ROOT:?}/run"
expect_measure "list, said out loud" 0 -- --knob --label st3 --style list
same "pins List's values" "$(pin_of "$ROOT/out/st3.knob.r1.app.a1/plan.json")" '{"display_style": 0, "rows_group_headers": 1}'
/bin/rm -rf "${ROOT:?}/run"
expect_measure "the panels in Rows" 0 -- --panels --label st4 --layout "$PL/shell-typed.txt" --style rows
same "pins it" "$(pin_of "$ROOT/out/st4.panels.r1.app.a1/plan.json")" '{"display_style": 1, "rows_group_headers": 1}'
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: the background builder"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --background-builder
expect_measure "it needs a label" 1 -- --background-builder
output_has "says so" "--label is required"
expect_measure "and no matrix" 1 -- --background-builder --label b0 --matrix hit
output_has "says so" "take a label and no matrix"
expect_measure "one mode at a time" 1 -- --background-builder --builder-switch --label b0
output_has "says so" "not both"
expect_measure "a dry run" 0 -- --background-builder --label bdry --dry-run
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "no layout file" "probe_sandbox.sh prepare-run --no-layouts"
output_has "two launches" "Two launches"
output_has "the report" "probe_report.py"
same "it writes nothing" "$(launch_folders bdry)" "0"
/bin/rm -f "${FAKE:?}/builder_plans"
expect_measure "the launches" 0 -- --background-builder --label b1
same "two" "$(launch_folders b1)" "2"
same "the second on the first's copy" "$(resets_in b1)" "1"
exists "a first read" "$ROOT/out/b1.builder.r1.os.a1/measure.done"
exists "then a warm one" "$ROOT/out/b1.builder.r2.app.a1/measure.done"
same "waits out the host's switch, then the pass" \
    "$(python3 -I -c 'import json, sys; print([t["kind"] for t in json.load(open(sys.argv[1]))["trials"]])' "$ROOT/out/b1.builder.r1.os.a1/plan.json")" \
    "['quiet', 'builder']"
same "each plan turns the builder on" "$(sort -u "$FAKE/builder_plans")" "true"
if report_of b1 | grep -q '^## Background builder'; then ok; else bad "no builder section in the report"; fi
same "and the matrix line" "$(sed -n 3p "$ROOT/out/b1.report.md" | cut -d. -f1)" "Matrix: builder"
expect_measure "a rerun has nothing to do" 0 -- --background-builder --label b1
same "no third launch" "$(launch_folders b1)" "2"
echo builder_timeout > "$FAKE/app_mode"
expect_measure "a pass that doesn't end is in the report's flags, not a failed launch" 0 -- --background-builder --label b2
if report_of b2 | grep -q 'the builder trial ended timeout'; then ok; else bad "the report doesn't flag the timeout"; fi
/bin/rm -f "${FAKE:?}/app_mode" "${FAKE:?}/builder_plans"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: an open during a build"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --builder-switch
expect_measure "it takes no rows" 1 -- --builder-switch --label bs0 --rows 50k-deep
expect_measure "a dry run" 0 -- --builder-switch --label bsdry --dry-run
output_has "a warming launch on a fresh copy" "probe_sandbox.sh reset"
output_has "the cached playlist opening, no layout file" "--no-layouts"
output_has "seven launches" "7 launches"
same "it writes nothing" "$(launch_folders bsdry)" "0"
/bin/rm -f "${FAKE:?}/builder_plans"
expect_measure "the pairs" 0 -- --builder-switch --label bs1
same "three with the builder" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'bs1.build.r*' | wc -l | tr -d ' ')" "3"
same "three without" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'bs1.nobuild.r*' | wc -l | tr -d ' ')" "3"
same "one copy for all of them" "$(resets_in bs1)" "1"
same "with: the 50k fixture opened in a build, the 10k fixture first" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][1]; print(t["kind"], t["label"], t["anchor"], t["anchor_seed"], t["during_build"], p["background_builder"])' "$ROOT/out/bs1.build.r1.app.a1/plan.json")" \
    "switch 50k deep-build 40000 True {'first': 'probe 10k'}"
same "without: the same open, no builder" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][1]; print(t["kind"], t["label"], t["anchor"], t["anchor_seed"], "during_build" in t, "background_builder" in p)' "$ROOT/out/bs1.nobuild.r1.app.a1/plan.json")" \
    "switch 50k deep 40000 False False"
same "the warming launch has no builder" \
    "$(python3 -I -c 'import json, sys; print("background_builder" in json.load(open(sys.argv[1])))' "$ROOT/out/bs1.prime.a1/plan.json")" "False"
if report_of bs1 | grep -q '^## An open during a build'; then ok; else bad "no section for an open during a build"; fi
if report_of bs1 | grep -q '| 50k | A build reading at the switch | 3 of 3 | - |'; then ok; else bad "the report doesn't count the builds at the switch"; fi
expect_measure "a rerun has nothing to do" 0 -- --builder-switch --label bs1
same "no more launches" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'bs1.*' | wc -l | tr -d ' ')" "7"
echo builder_never > "$FAKE/app_mode"
expect_measure "no build to land in stops it, after its trial_begin as the probe writes it now" 2 -- --builder-switch --label bs2
output_has "says which" "reason=no_build_in_flight"
/bin/rm -f "${FAKE:?}/app_mode" "${FAKE:?}/builder_plans"
/bin/rm -rf "${ROOT:?}/run"
# FX4: a switch whose chunk ended before switch_req goes back to waiting, and notes the builder again at its next try.
echo builder_retry > "$FAKE/app_mode"
expect_measure "a switch that tried twice" 0 -- --builder-switch --label bs3
same "two notes for each open with the builder" \
    "$(cat "$ROOT"/out/bs3.build.r*/events-*.tsv 2>/dev/null | grep -c '^# builder_at_switch')" "6"
if report_of bs3 | grep -q '| 50k | A chunk of it out at the switch | 3 of 3 | - |'; then ok; else bad "a second try's note counts the open twice"; fi
if report_of bs3 | grep -q '| 50k | Samples | 3 | 3 |'; then ok; else bad "the opens aren't three a side"; fi
/bin/rm -f "${FAKE:?}/app_mode" "${FAKE:?}/builder_plans"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: a quit during a build"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --builder-inflight
expect_measure "a dry run" 0 -- --builder-inflight --label bidry --dry-run
output_has "a fresh copy" "probe_sandbox.sh reset"
output_has "no layout file" "probe_sandbox.sh prepare-run --no-layouts"
output_has "the check of the quit" "probe_sandbox.sh quit-check bidry.inflight.r1.app.a1"
same "it writes nothing" "$(launch_folders bidry)" "0"
expect_measure "an overlap on the first try" 0 -- --builder-inflight --label bi1
same "one launch" "$(launch_folders bi1)" "1"
same "nothing opened: the builder's reads" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); print([(t["kind"], t.get("reads")) for t in p["trials"]], p["background_builder"])' "$ROOT/out/bi1.inflight.r1.app.a1/plan.json")" \
    "[('quiet', None), ('inflight', 'builder')] True"
same "it counts as quit clean" "$(inflight_status bi1.inflight.r1.app.a1)" "clean"
output_has "says so" "the quit overlapped one of the builder's reads"
if report_of bi1 | grep -q '^## In-flight shutdown, the background builder'; then ok; else bad "no builder in-flight table"; fi
echo builder_no_overlap > "$FAKE/app_mode"
expect_measure "no overlap in three tries is a failure" 2 -- --builder-inflight --label bi2
same "three launches" "$(launch_folders bi2)" "3"
output_has "says so" "no overlap with the builder's reads in 3 tries"
/bin/rm -f "${FAKE:?}/app_mode"
/bin/rm -rf "${ROOT:?}/run"

section "measure_open_path.sh: a launch sampled from loadView"
expect_measure "--fixtures doesn't take it" 1 -- --fixtures --sample-load-view
output_has "says so" "--sample-load-view"
expect_measure "a dry run says what it costs" 0 -- --matrix hit --label dry --rows cached-saved --sample-load-view --dry-run
output_has "says so" "the report uses none of its timings"
expect_measure "a sampled row" 0 -- --matrix hit --label sl1 --rows cached-saved --sample-load-view
same "the samples ask for it" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["sample_load_view"])' "$ROOT/out/sl1.cached-saved.r1.app.a1/plan.json")" "True"
same "the first visiting launch doesn't" \
    "$(python3 -I -c 'import json, sys; print("sample_load_view" in json.load(open(sys.argv[1])))' "$ROOT/out/sl1.prime.a1/plan.json")" "False"
same "the report uses none of them" "$(grep -c 'Launches used: 0\.' "$ROOT/out/sl1.report.md")" "1"
same "and says which" "$(grep -c 'sampled from loadView on, so no timing of it is used' "$ROOT/out/sl1.report.md")" "3"
same "no table holds them" "$(grep -c '^| Samples' "$ROOT/out/sl1.report.md")" "0"
expect_measure "a row with no sampling" 0 -- --matrix hit --label sl2 --rows cached-saved
same "doesn't ask for it" \
    "$(python3 -I -c 'import json, sys; print("sample_load_view" in json.load(open(sys.argv[1])))' "$ROOT/out/sl2.cached-saved.r1.app.a1/plan.json")" "False"
same "and has its samples" "$(grep -c '^| Samples | - | 3 |' "$ROOT/out/sl2.report.md")" "1"
/bin/rm -rf "$ROOT/run"

section "measure_open_path.sh: the volume cut"
bookmarks_of() { sed -n 's/^volume_bookmarks=//p' "$ROOT/out/$1/measure.done"; }
mkdir -p "$FAKE/mount"
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE/mount" > "$ROOT/local.conf"

expect_measure "--fixtures doesn't take it" 1 -- --fixtures --no-volume
output_has "says so" "--fixtures takes no"
expect_measure "a dry run" 0 -- --matrix full --label dry --rows p4-saved --no-volume --dry-run
output_has "says what it does" "Volume cut:"
same "on every prepare-run" "$(grep -c 'probe_sandbox.sh prepare-run .*--no-volume-bookmarks' <<< "$OUTPUT")" "6"
same "and there are only those" "$(grep -c 'probe_sandbox.sh prepare-run' <<< "$OUTPUT")" "6"
expect_measure "a dry run with a first visiting launch" 0 -- --matrix hit --label dry --rows cached-saved --no-volume --dry-run
same "that launch too" "$(grep -c 'probe_sandbox.sh prepare-run .*--no-volume-bookmarks' <<< "$OUTPUT")" "4"
expect_measure "a dry run without it" 0 -- --matrix hit --label dry --rows cached-saved --dry-run
same "none of it" "$(grep -c 'no-volume' <<< "$OUTPUT")" "0"
printf '%s\n' "$GOOD_CONF" > "$ROOT/local.conf"
expect_measure "nothing to check the cut by" 1 -- --matrix hit --label c0 --rows cached-saved --no-volume
output_has "says so" "--no-volume with no music_mount"
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE/mount" > "$ROOT/local.conf"

BASE_SUM="$(shasum "$BASE_DB")"
expect_measure "a full row" 0 -- --matrix full --label c1 --rows p4-saved --no-volume
same "six launches" "$(launch_folders c1)" "6"
same "OS-cold is cut" "$(bookmarks_of c1.p4-saved.r1.os.a1)" "0"
same "app-cold is cut" "$(bookmarks_of c1.p4-saved.r3.app.a1)" "0"
output_has "the progress line says so" "c1.p4-saved.r1.os.a1: ok"
output_has "the progress line says so" ", volume cut"
same "the report's title" "$(head -1 "$ROOT/out/c1.report.md")" "# Open-path timings: c1, volume cut"
if grep -q '^Volume cut: the run copy had no volume bookmarks in 6 of 6 launches' "$ROOT/out/c1.report.md"; then ok; else bad "no volume cut line in the report"; fi
if grep -q 'mixes' "$ROOT/out/c1.report.md"; then bad "a whole cut label flagged as mixed"; else ok; fi
same "the run copy has none" "$(config_count configBlobs 'mac.volume.%.bookmark')" "0"
same "base keeps its rows" "$(shasum "$BASE_DB")" "$BASE_SUM"
same "base still has them" "$(/usr/bin/sqlite3 -readonly "$BASE_DB" "SELECT count(*) FROM configBlobs WHERE name LIKE 'mac.volume.%.bookmark';")" "2"

expect_measure "a first visiting launch" 0 -- --matrix hit --label c2 --rows cached-saved --no-volume
same "it's cut too" "$(bookmarks_of c2.prime.a1)" "0"
same "and the samples" "$(bookmarks_of c2.cached-saved.r3.app.a1)" "0"

expect_measure "--reuse-run on a cut copy, without asking" 0 -- --matrix hit --label c3 --rows cached-saved --reuse-run
same "the state of the copy is what counts" "$(bookmarks_of c3.cached-saved.r1.app.a1)" "0"
same "and the report says so" "$(head -1 "$ROOT/out/c3.report.md")" "# Open-path timings: c3, volume cut"

expect_measure "a normal label after a cut one" 0 -- --matrix hit --label c4 --rows cached-saved
same "a fresh copy has its rows" "$(bookmarks_of c4.prime.a1)" "2"
same "and keeps them" "$(bookmarks_of c4.cached-saved.r3.app.a1)" "2"
same "the report's title" "$(head -1 "$ROOT/out/c4.report.md")" "# Open-path timings: c4"
if grep -q 'Volume cut' "$ROOT/out/c4.report.md"; then bad "a normal label says volume cut"; else ok; fi

rm "$ROOT/out/c4.cached-saved.r3.app.a1/measure.done"
expect_measure "the flag on a rerun of a normal label" 0 -- --matrix hit --label c4 --rows cached-saved --no-volume
if grep -q 'this label mixes 1 launches with the volume cut and 2 without' "$ROOT/out/c4.report.md"; then ok; else bad "a mixed label isn't flagged"; fi

echo mount_read > "$FAKE/lsof_mode"
expect_measure "a file open on the mount with no bookmarks" 2 -- --matrix full --label c5 --rows p4-saved --no-volume
output_has "says so" "the cut didn't hold"
same "one launch, no retry" "$(launch_folders c5)" "1"
absent "it isn't done" "$ROOT/out/c5.p4-saved.r1.os.a1/measure.done"
expect_measure "which is nothing special on a normal label" 0 -- --matrix hit --label c6 --rows cached-saved
same "it counted" "$(bookmarks_of c6.cached-saved.r1.app.a1)" "2"
clear_flags

# A real stat can't be made to hang here, so mount_hang puts a sleep ahead of the look, in the same process. What this
# shows is that nothing waits for that process, stderr included, as this script's capture would then wait too.
section "measure_open_path.sh: a mount that stops answering"
same "the driver doesn't look at the mount from its own process" "$(grep -cE '\[ (! )?-[de] "\$(mount_path|value)"' <<< "$MEASURE_BODY")" "0"
done_value() { sed -n "s/^$2=//p" "$ROOT/out/$1/measure.done"; }
echo 30 > "$FAKE/mount_hang"
STARTED="$SECONDS"
expect_measure "not answering at the start: a refusal, with no wait" 1 SPL_PROBE_TEST_MOUNT_STAT_SECONDS=1 -- --matrix hit --label h0 --rows cached-saved
output_has "says so" "didn't answer in 1 s"
if [ $((SECONDS - STARTED)) -lt 30 ]; then ok; else bad "the refusal waited for the mount: $((SECONDS - STARTED)) s"; fi
same "no launch" "$(launch_folders h0)" "0"
rm "$FAKE/mount_hang"

echo stop_mount > "$FAKE/app_mode"
STARTED="$SECONDS"
expect_measure "stops after the first launch, on a cut label: the rest go on" 0 SPL_PROBE_TEST_MOUNT_STAT_SECONDS=1 -- --matrix hit --label h1 --rows cached-saved --no-volume
if [ $((SECONDS - STARTED)) -lt 30 ]; then ok; else bad "a launch waited for the mount: $((SECONDS - STARTED)) s"; fi
same "all of them" "$(launch_folders h1)" "4"
case "$(done_value h1.prime.a1 stat_ms)" in [0-9]*) ok ;; *) bad "the first launch's stat should have a number: $(done_value h1.prime.a1 stat_ms)" ;; esac
same "a timeout is the result" "$(done_value h1.cached-saved.r1.app.a1 stat_ms)" "timeout"
same "and on the last" "$(done_value h1.cached-saved.r3.app.a1 stat_ms)" "timeout"
same "the launch says the same" "$(sed -n 's/^music_mount //p' "$ROOT/out/h1.cached-saved.r1.app.a1/launch.log")" "no answer in 1 s"
output_has "the progress line" "mount stat timeout, prefs"
if grep -q "The music mount didn't answer a stat in time before 3 launches" "$ROOT/out/h1.report.md"; then ok; else bad "no line on the timeouts in the report"; fi
clear_flags
printf '%s\nmusic_mount=%s\n' "$GOOD_CONF" "$FAKE" > "$ROOT/local.conf"

section "measure_open_path.sh: stops and retries"
echo leak > "$FAKE/app_mode"
expect_measure "exit 3 from prefs-diff stops at once" 3 -- --matrix full --label t5 --rows p4-saved
output_has "stop" "said to stop launches"
same "one launch, no retry" "$(launch_folders t5)" "1"
absent "it isn't done" "$ROOT/out/t5.p4-saved.r1.os.a1/measure.done"
plutil -remove spl_leak "$FAKE/prefs.plist"
clear_flags

cp -p "$DAILY/version.txt" "$FAKE/version.saved"
echo touch_daily > "$FAKE/app_mode"
expect_measure "exit 3 from manifest-diff stops at once" 3 -- --matrix full --label t6 --rows p4-saved
same "one launch, no retry" "$(launch_folders t6)" "1"
touch -r "$FAKE/version.saved" "$DAILY/version.txt"
clear_flags

# Exit 2 from the launch, then a stop from the checks after it. The daily profile changed, so no second launch.
echo hang_touch_daily > "$FAKE/app_mode"
expect_measure "a timeout, then exit 3 from manifest-diff, stops" 3 SPL_PROBE_TEST_WAIT_SECONDS=2 -- --matrix full --label t6b --rows p4-saved
output_has "stop" "said to stop launches"
same "no second launch" "$(launch_folders t6b)" "1"
same "it did time out first" "$(grep -c 'timed out after 2 s' "$ROOT/out/t6b.log")" "1"
touch -r "$FAKE/version.saved" "$DAILY/version.txt"
clear_flags

echo crash_touch_daily > "$FAKE/app_mode"
expect_measure "a crash, then exit 3 from manifest-diff, stops" 3 -- --matrix full --label t6c --rows p4-saved
same "no second launch" "$(launch_folders t6c)" "1"
touch -r "$FAKE/version.saved" "$DAILY/version.txt"
clear_flags

echo crash_leak > "$FAKE/app_mode"
expect_measure "a crash, then exit 3 from prefs-diff, stops" 3 -- --matrix full --label t6d --rows p4-saved
same "no second launch" "$(launch_folders t6d)" "1"
plutil -remove spl_leak "$FAKE/prefs.plist"
clear_flags

echo crash > "$FAKE/app_mode"
expect_measure "a crash twice is a failed test" 2 -- --matrix full --label t7 --rows p4-saved
output_has "the rule" "failed twice"
same "two attempts" "$(launch_folders t7)" "2"
same "each on a fresh copy" "$(resets_in t7)" "2"
clear_flags

echo crash_once > "$FAKE/app_mode"
expect_measure "a crash once gets a retry" 0 -- --matrix full --label t8 --rows p4-saved
exists "the second attempt counts" "$ROOT/out/t8.p4-saved.r1.os.a2/measure.done"
absent "the first doesn't" "$ROOT/out/t8.p4-saved.r1.os.a1/measure.done"
clear_flags

echo wrong_first_rebuild > "$FAKE/app_mode"
expect_measure "the host ignoring the edit stops, no retry" 2 -- --matrix full --label t9 --rows p4-saved
output_has "active" "another playlist than the config edit said"
same "one launch" "$(launch_folders t9)" "1"
absent "it isn't done" "$ROOT/out/t9.p4-saved.r1.os.a1/measure.done"
clear_flags

echo switch_wrong > "$FAKE/app_mode"
expect_measure "a switch trial ending on another playlist stops, no retry" 2 -- --matrix full --label t13 --rows 10k-deep
output_has "the switch trial" "a switch trial ended on another playlist"
exists "the OS-cold launch, with no switch trial, counted" "$ROOT/out/t13.10k-deep.r1.os.a1/measure.done"
absent "the app-cold one didn't" "$ROOT/out/t13.10k-deep.r1.app.a1/measure.done"
same "two launches" "$(launch_folders t13)" "2"
clear_flags

echo stale_probe > "$FAKE/app_mode"
expect_measure "a probe build older than the script stops" 2 -- --matrix full --label t14 --rows p4-saved
output_has "stale" "older than this script"
clear_flags

echo host_first_once > "$FAKE/app_mode"
expect_measure "the host's switch first: that launch doesn't count, and it runs again" 0 -- --matrix full --label t15 --rows p4-saved
output_has "says why" "the host's own switch came before the panel's first rebuild"
absent "the first attempt isn't done" "$ROOT/out/t15.p4-saved.r1.os.a1/measure.done"
exists "the second is" "$ROOT/out/t15.p4-saved.r1.os.a2/measure.done"
same "a fresh copy for it" "$(resets_in t15)" "4"
same "a later rep isn't touched" "$(launch_folders t15)" "7"
same "the first attempt is left out" "$(grep -m1 '^Matrix' "$ROOT/out/t15.report.md")" "Matrix: full. Launches used: 6. Attempts left out: 1."
clear_flags

echo host_first > "$FAKE/app_mode"
expect_measure "the host's switch first, every time: it stops at the limit" 2 -- --matrix full --label t16 --rows p4-saved
output_has "the limit" "12 times on one sample"
output_has "what to do" "A rerun with the same label carries on."
same "twelve launches" "$(launch_folders t16)" "12"
clear_flags

echo wrong_anchor > "$FAKE/app_mode"
expect_measure "the anchor not arriving stops, no retry" 2 -- --matrix full --label t10 --rows p4-saved
output_has "anchor" "didn't get the seeded anchor"
same "one launch" "$(launch_folders t10)" "1"
clear_flags

rm -f "$FAKE/daily_pid"
expect_measure "no daily instance is a refusal" 1 -- --matrix full --label t11 --rows p4-saved
same "one try" "$(resets_in t11)" "1"
expect_measure "unless allowed" 0 -- --matrix full --label t12 --rows p4-saved --no-daily-ok
echo "$$" > "$FAKE/daily_pid"
clear_flags

section "reset --component"
mkdir -p "$ROOT/components" "$FAKE/elsewhere.component/Contents/MacOS"
echo "SPL_PROBE_PLAN" > "$FAKE/elsewhere.component/Contents/MacOS/foo_jl_simplaylist"
expect "an archived build from outside components/: refused" 1 -- reset --component "$FAKE/elsewhere.component"
output_has "outside" "an archived build is a .component in"
expect "not a .component: refused" 1 -- reset --component "$ROOT/components/x"
expect "with .. in it: refused" 1 -- reset --component "$ROOT/components/../base.component"
expect "no value: refused" 1 -- reset --component
expect "an unknown option: refused" 1 -- reset --nope
expect "not there: refused" 1 -- reset --component "$ROOT/components/none.component"
output_has "not there" "no probe build at"
mkdir -p "$ROOT/components/plain.component/Contents/MacOS"
echo normal > "$ROOT/components/plain.component/Contents/MacOS/foo_jl_simplaylist"
expect "not a probe build: refused" 1 -- reset --component "$ROOT/components/plain.component"
output_has "not a probe build" "not a probe build"
mkdir -p "$ROOT/components/probe.component/Contents/MacOS"
printf 'SPL_PROBE_PLAN\nvariant=7\n' > "$ROOT/components/probe.component/Contents/MacOS/foo_jl_simplaylist"
expect "an archived build" 0 -- reset --component "$ROOT/components/probe.component"
same "it is the one in the run copy" \
    "$(tail -1 "$ROOT/run/Library/foobar2000-v2/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist")" "variant=7"
same "and the copy notes it by name" "$(cat "$ROOT/run/.probe_component")" "probe.component"
expect "without it, the default again" 0 -- reset
same "the default build" \
    "$(cat "$ROOT/run/Library/foobar2000-v2/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist")" "SPL_PROBE_PLAN"
same "noted as the tree's" "$(cat "$ROOT/run/.probe_component")" "build"

section "measure_open_path.sh: an archived build"
# --component: every reset of the run puts that build in, for an old build against the tip, label against label.
expect_measure "--component from outside components/" 1 -- --matrix full --label ac0 --rows 10k-deep --component "$FAKE/elsewhere.component"
output_has "says where" "a .component in"
expect_measure "--component with --reuse-run" 1 -- --matrix hit --label ac0 --rows 10k-deep --reuse-run --component "$ROOT/components/probe.component"
output_has "says why" "a reused copy keeps the build it has"
expect_measure "--component that isn't there" 1 -- --matrix full --label ac0 --rows 10k-deep --component "$ROOT/components/none.component"
output_has "says so" "no archived build at"
expect_measure "--component with --fixtures" 1 -- --fixtures --component "$ROOT/components/probe.component"
expect_measure "a dry run" 0 -- --matrix full --label ac0 --rows 10k-deep --component "$ROOT/components/probe.component" --dry-run
same "every reset takes it" "$(grep -c "probe_sandbox.sh reset --component $ROOT/components/probe.component\$" <<< "$OUTPUT")" "3"
same "and none goes without" "$(grep -c 'probe_sandbox.sh reset$' <<< "$OUTPUT")" "0"
output_has "the v1 rows beside the GUID rows, which a build from before S10 reads" \
    "--anchor $GUID_50K 40000 0.0 --v1-anchor probe_10k 8000 0.0 --v1-anchor probe_50k 40000 0.0"
expect_measure "a hit row's first visiting launch takes it too" 0 -- --matrix hit --label ac0 --rows 10k-deep --component "$ROOT/components/probe.component" --dry-run
same "its one reset" "$(grep -c "probe_sandbox.sh reset --component $ROOT/components/probe.component\$" <<< "$OUTPUT")" "1"
expect_measure "a row on it" 0 -- --matrix full --label ac1 --rows 10k-deep --component "$ROOT/components/probe.component"
same "it's the build in the run copy" \
    "$(tail -1 "$ROOT/run/Library/foobar2000-v2/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist")" "variant=7"
same "measure.done says which" "$(grep '^component=' "$ROOT/out/ac1.10k-deep.r1.os.a1/measure.done")" "component=probe.component"
same "the copy's owner says so too" "$(cat "$ROOT/run/.measure_owner")" "ac1.10k-deep.r3 probe.component"
same "the v1 row in the run copy" "$(config_string probe_50k)" '{"index":40000,"offset":0.0}'
same "and the GUID row" "$(config_string "g.$GUID_50K")" '{"index":40000,"offset":0.0}'
if grep -q '^Probe build: archived probe.component in 6 launches\.$' "$ROOT/out/ac1.report.md"; then ok; else bad "the report doesn't say which build"; fi
# The last sample's app-cold launch again, with no --component: its copy holds the archived build, so it isn't this run's.
rm "$ROOT/out/ac1.10k-deep.r3.app.a1/measure.done"
expect_measure "a rerun with the tree's build" 0 -- --matrix full --label ac1 --rows 10k-deep
output_has "a fresh copy for it, so both launches" "2 launches to run, of 6"
same "the tree's build in the run copy" \
    "$(cat "$ROOT/run/Library/foobar2000-v2/user-components/foo_jl_simplaylist/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist")" "SPL_PROBE_PLAN"
same "and its owner has no build beside it" "$(cat "$ROOT/run/.measure_owner")" "ac1.10k-deep.r3"
if grep -q '^Probe build: archived probe.component in 4 launches; the tree.s build/probe in 2 launches\.$' "$ROOT/out/ac1.report.md"; then ok; else bad "the report doesn't count each build"; fi
if grep -q '^- this label ran 2 probe builds, so its medians mix them' "$ROOT/out/ac1.report.md"; then ok; else bad "a label with two builds isn't flagged"; fi
# --reuse-run resets nothing, so its launches record the build the copy's last reset noted, an archived one too.
expect "a copy with the archived build, from a reset of its own" 0 -- reset --component "$ROOT/components/probe.component"
expect_measure "a reused copy with an archived build" 0 -- --matrix hit --label ac2 --rows cached-saved --reuse-run
same "every measure.done says which" "$(cat "$ROOT"/out/ac2.*/measure.done | grep '^component=' | sort -u)" "component=probe.component"
if grep -q '^Probe build: archived probe.component in 3 launches\.$' "$ROOT/out/ac2.report.md"; then ok; else bad "a reused copy's archived build is reported as another"; fi
rm "$ROOT/run/.probe_component"
expect_measure "a reused copy from a reset before the note" 0 -- --matrix hit --label ac3 --rows cached-saved --reuse-run
same "is unknown, not the tree's" "$(cat "$ROOT"/out/ac3.*/measure.done | grep '^component=' | sort -u)" "component=unknown"

section "compare_shots.sh"
COMPARE_SCRIPT="$(dirname "$DRIVER")/compare_shots.sh"
OUTPUT="$("$COMPARE_SCRIPT" --self-test "$FAKE" 2>&1)"
STATUS=$?
if [ "$STATUS" = 0 ]; then ok; else bad "compare_shots.sh --self-test: exit $STATUS"; printf '%s\n' "$OUTPUT" | sed 's/^/    /'; fi

section "capture_refshots.sh: refusals and the dry run"
CAPTURE="$(dirname "$DRIVER")/capture_refshots.sh"
CAPTURE_BODY="$(grep -v '^[[:space:]]*#' "$CAPTURE")"
same "it deletes nothing itself" "$(grep -cE 'rm -|killall|pkill|osascript|xcodebuild' <<< "$CAPTURE_BODY")" "0"
same "it has no SQL of its own" "$(grep -c 'sqlite3' <<< "$CAPTURE_BODY")" "0"
same "it starts nothing itself" "$(grep -cE '(^|[^-])open -|Contents/MacOS/foobar' <<< "$CAPTURE_BODY")" "0"
same "it doesn't look at the mount from its own process" "$(grep -cE '\[ (! )?-[de] "\$(mount_path|value)"' <<< "$CAPTURE_BODY")" "0"

capture() {
    local -a assignments=()
    while [ "$1" != "--" ]; do
        assignments+=("$1")
        shift
    done
    shift
    OUTPUT="$(env HOME="$FAKE_HOME" PATH="$STUBS:$REAL_PATH" SPL_PROBE_SELF_TEST=1 SPL_PROBE_STUBS="$STUBS" \
        SPL_FAKE="$FAKE" SPL_PROBE_TEST_APP="$APP_DIR" SPL_PROBE_TEST_COMPONENT="$COMPONENT" \
        ${assignments[@]+"${assignments[@]}"} "$CAPTURE" "$@" 2>&1)"
    STATUS=$?
}

expect_capture() {
    local label="$1" want="$2"
    shift 2
    capture "$@"
    if [ "$STATUS" = "$want" ]; then
        ok
    else
        bad "$label: exit $STATUS, wanted $want"
        printf '%s\n' "$OUTPUT" | sed 's/^/    /'
    fi
}

shot_launches() { find "$ROOT/out" -maxdepth 1 -type d -name "shots.$1.*" | wc -l | tr -d ' '; }
SETS_DIR="$ROOT/refshots"
ONE_SHOT=cached-top-style0

expect_capture "--help" 0 -- --help
output_has "--help" "Usage:"
expect_capture "--list" 0 -- --list
same "29 shots" "$(grep -c . <<< "$OUTPUT")" "29"
output_has "D26's in it" "cached-saved-queue"
same "no duplicate name" "$(sort -u <<< "$OUTPUT" | grep -c .)" "29"
expect_capture "no arguments" 1 --
expect_capture "no label" 1 -- --only "$ONE_SHOT"
expect_capture "a label that won't do" 1 -- --label "a/b"
expect_capture "a label with a dot" 1 -- --label "a.b"
expect_capture "an unknown option" 1 -- --label x --nope
expect_capture "a shot there isn't" 1 -- --label x --only nope
output_has "the shot" "no such shot: nope"

SAVED_CONF="$(cat "$ROOT/local.conf")"
: > "$ROOT/local.conf"
expect_capture "no local.conf" 1 -- --label x
output_has "the keys" "guid_cached is not set"
printf '%s\nguid_cached=not-a-guid\n' "$(grep -v '^guid_cached=' <<< "$SAVED_CONF")" > "$ROOT/local.conf"
expect_capture "a key that isn't a GUID" 1 -- --label x
output_has "not a GUID" "guid_cached isn't a GUID"
printf '%s\nguid_cached=------------------------------------\n' "$(grep -v '^guid_cached=' <<< "$SAVED_CONF")" > "$ROOT/local.conf"
expect_capture "nor is the right length in dashes" 1 -- --label x
output_has "dashes" "guid_cached isn't a GUID"
printf '%s\nguid_subgroups=22222222-0000-0000-0000-000000000001\n' "$SAVED_CONF" > "$ROOT/local.conf"
expect_capture "a subgroups key base hasn't got" 1 -- --label x
output_has "not in base" "guid_subgroups isn't in base's index.txt"
printf '%s\nmusic_mount=%s\n' "$(grep -v '^music_mount=' <<< "$SAVED_CONF")" "$FAKE/no-such-mount" > "$ROOT/local.conf"
expect_capture "the music mount missing" 1 -- --label x
output_has "no mount" "isn't there"
mkdir -p "$FAKE/mount"
printf '%s\nmusic_mount=%s\n' "$(grep -v '^music_mount=' <<< "$SAVED_CONF")" "$FAKE/mount" > "$ROOT/local.conf"
absent "a refusal stores nothing" "$SETS_DIR/x"
# As with measure_open_path.sh's rows: a sleep stands in for a look that doesn't come back.
echo 30 > "$FAKE/mount_hang"
STARTED="$SECONDS"
expect_capture "the music mount not answering: a refusal, with no wait" 1 SPL_PROBE_TEST_MOUNT_STAT_SECONDS=1 -- --label x
output_has "says so" "didn't answer in 1 s"
if [ $((SECONDS - STARTED)) -lt 30 ]; then ok; else bad "the refusal waited for the mount: $((SECONDS - STARTED)) s"; fi
absent "and stores nothing" "$SETS_DIR/x"
rm "$FAKE/mount_hang"

rm -f "$FAKE/open.log"
FOLDERS_BEFORE="$(find "$ROOT/out" -maxdepth 1 | wc -l | tr -d ' ')"
expect_capture "a dry run" 0 -- --label dry --dry-run
output_has "the count" "29 shots, one launch"
output_has "the reset" "probe_sandbox.sh reset"
output_has "the check after" "prefs-diff shots.dry.a1 --restore"
absent "a dry run opens nothing" "$FAKE/open.log"
same "a dry run writes nothing" "$(find "$ROOT/out" -maxdepth 1 | wc -l | tr -d ' ')" "$FOLDERS_BEFORE"
absent "and no set" "$SETS_DIR/dry"
expect_capture "the gate, dry" 0 -- --label dry --stability --dry-run
same "two launches" "$(grep -c 'probe_sandbox.sh launch ' <<< "$OUTPUT")" "2"

# Layout params (F1): a shell set is the classic shots with panel_params in the trial.
SHELL_PARAMS=jl_host=shell,jl_slot=main
expect_capture "a dry run with params" 0 -- --label dryp --dry-run --params "$SHELL_PARAMS" --only "$ONE_SHOT,cached-saved-queue"
output_has "the plan carries panel_params" 'panel_params: {"jl_host":"shell","jl_slot":"main"}'
output_has "the classic shots' names" "cached-saved-queue"
absent "and writes nothing" "$SETS_DIR/dryp"
expect_capture "a dry run without" 0 -- --label dry --dry-run --only "$ONE_SHOT"
if grep -q panel_params <<< "$OUTPUT"; then bad "panel_params with no --params: $OUTPUT"; else ok; fi
for malformed in "" "jl_host" "jl_host=" "=shell" "host=shell" "jl_Host=shell" "jl_1=shell" "jl_host=sh ell" \
    "jl_host=shell;x" 'jl_host=$(x)' "jl_host=a/b" "jl_host=*" "jl_host='x'" "jl_host=shell," ",jl_host=shell" \
    "jl_host=shell,,jl_slot=main" "jl_host=shell,jl_host=shell" "jl_host=shell"$'\n'"jl_slot=main"; do
    expect_capture "malformed params are refused: '$malformed'" 1 -- --label badp --params "$malformed" --only "$ONE_SHOT"
    output_has "says so" "REFUSED: --params"
done
expect_capture "--params with no value" 1 -- --label badp --params
absent "a refusal stores nothing" "$SETS_DIR/badp"

# The styles set (Y7, Y10): Rows' own shots, then Grid's, with their own names and identity.
ROWS_SHOTS="cached-saved-rows-light cached-saved-rows-none cached-top-rows-light p4-saved-rows-light cached-saved-rows-ungrouped cached-saved-rows-selection cached-saved-rows-playing cached-saved-rows-aqua cached-saved-rows-glass"
GRID_SHOTS="cached-saved-grid-m cached-top-grid-m cached-saved-grid-s cached-saved-grid-l p4-saved-grid-m cached-saved-grid-ungrouped cached-saved-grid-selection cached-saved-grid-playing cached-saved-grid-aqua cached-saved-grid-open"
STYLES_SHOTS="$ROWS_SHOTS $GRID_SHOTS"
expect_capture "--list --set styles" 0 -- --list --set styles
same "Rows' 9, then Grid's 10, by name" "$(tr '\n' ' ' <<< "$OUTPUT")" "$STYLES_SHOTS "
expect_capture "--list --set classic" 0 -- --list --set classic
same "the 29" "$(grep -c . <<< "$OUTPUT")" "29"
expect_capture "a set there isn't" 1 -- --label x --set tiles
output_has "says so" "--set: a set is classic, styles, roles or columns: 'tiles'"
expect_capture "--set with no value" 1 -- --label x --set
expect_capture "--list takes only --set" 1 -- --list --label x
output_has "says so" "--list takes only --set"
expect_capture "a styles dry run" 0 -- --label drys --set styles --stability --prime --dry-run
output_has "the count" "19 shots, one launch"
output_has "the set" "Set: styles."
same "three launches" "$(grep -c 'probe_sandbox.sh launch ' <<< "$OUTPUT")" "3"
absent "and no set" "$SETS_DIR/drys"

# The roles set (W17): the band's states and the echo, one panel bound to guid_cached, with its own names and identity.
ROLES_SHOTS="cached-saved-band-name cached-saved-band-browser cached-saved-band-browser-plain cached-saved-band-nowplaying cached-saved-band-playing-from cached-saved-band-saved cached-saved-band-not-found cached-saved-band-browsing-off cached-saved-band-browser-removed cached-saved-band-aqua cached-saved-echo cached-saved-echo-aqua cached-saved-rows-echo cached-saved-grid-echo"
expect_capture "--list --set roles" 0 -- --list --set roles
same "14, by name" "$(tr '\n' ' ' <<< "$OUTPUT")" "$ROLES_SHOTS "
expect_capture "--set roles takes no --params" 1 -- --label x --set roles --params jl_host=shell
output_has "says so" "--set roles takes no --params"
absent "and stores nothing" "$SETS_DIR/x"
expect_capture "nor does its identity" 1 -- --identity --set roles --params jl_host=shell
expect_capture "a roles dry run" 0 -- --label dryr --set roles --stability --dry-run
output_has "the count" "14 shots, one launch"
output_has "the set" "Set: roles."
same "two launches" "$(grep -c 'probe_sandbox.sh launch ' <<< "$OUTPUT")" "2"
absent "and no set" "$SETS_DIR/dryr"

# The columns set (K3): Rows with five columns, one shot to look at, with its own name and identity.
expect_capture "--list --set columns" 0 -- --list --set columns
same "one shot" "$OUTPUT" "cached-saved-rows-columns"
expect_capture "its capture" 0 -- --label cols1 --set columns
same "the plan: the set as the stored string, and how many its rows must draw" \
    "$(python3 -I -c 'import json, sys; s = json.load(open(sys.argv[1]))["trials"][0]["shots"][0]; print(s["settings"]["display_style"], len(json.loads(s["settings"]["rows_columns"])["columns"]), s["rows_drawn"])' "$ROOT/out/shots.cols1.a1/plan.json")" "1 5 5"
same "its provenance says the set" "$(grep '^set ' "$SETS_DIR/cols1/provenance.txt")" "set columns"
echo "cached-saved-rows-columns rows_columns" > "$FAKE/shots_status"
expect_capture "fewer drawn than that" 2 -- --label cols2 --set columns
output_has "isn't ok" "1 shots aren't ok"
/bin/rm -f "${FAKE:?}/shots_status"

expect_capture "the identity" 0 -- --identity
DEFAULT_ID="$OUTPUT"
same "is a 12-digit hash" "$(grep -cE '^[0-9a-f]{12}$' <<< "$DEFAULT_ID")" "1"
expect_capture "the identity of the classic set, by name" 0 -- --identity --set classic
same "is the same" "$OUTPUT" "$DEFAULT_ID"
expect_capture "the styles set's identity" 0 -- --identity --set styles
STYLES_ID="$OUTPUT"
same "is a hash too" "$(grep -cE '^[0-9a-f]{12}$' <<< "$STYLES_ID")" "1"
if [ "$STYLES_ID" != "$DEFAULT_ID" ]; then ok; else bad "the styles identity is the classic one: $STYLES_ID"; fi
expect_capture "with params" 0 -- --identity --set styles --params jl_host=shell,jl_slot=main
if [ "$OUTPUT" != "$STYLES_ID" ] && [ "$OUTPUT" != "$DEFAULT_ID" ]; then ok; else bad "the styles identity with params is another's: $OUTPUT"; fi
# Grid's shots come after Rows' and change none of them: Rows' alone have the identity a styles set had before Y10.
expect_capture "the roles set's identity" 0 -- --identity --set roles
ROLES_ID="$OUTPUT"
same "is a hash too" "$(grep -cE '^[0-9a-f]{12}$' <<< "$ROLES_ID")" "1"
if [ "$ROLES_ID" != "$DEFAULT_ID" ] && [ "$ROLES_ID" != "$STYLES_ID" ]; then ok; else bad "the roles identity is another set's: $ROLES_ID"; fi
expect_capture "the identity of Rows' shots alone" 0 -- --identity --set styles --only "$(tr ' ' ',' <<< "$ROWS_SHOTS")"
ROWS_ID="$OUTPUT"
if [ "$ROWS_ID" != "$STYLES_ID" ]; then ok; else bad "Rows' shots alone have the whole set's identity: $ROWS_ID"; fi
expect_capture "the identity with params" 0 -- --identity --params "$SHELL_PARAMS"
PARAMS_ID="$OUTPUT"
same "is a hash too" "$(grep -cE '^[0-9a-f]{12}$' <<< "$PARAMS_ID")" "1"
if [ "$PARAMS_ID" != "$DEFAULT_ID" ]; then ok; else bad "the identity with params is the one without: $PARAMS_ID"; fi
expect_capture "the same params in another order" 0 -- --identity --params jl_slot=main,jl_host=shell
same "are the same identity" "$OUTPUT" "$PARAMS_ID"
expect_capture "other params" 0 -- --identity --params jl_host=shell,jl_slot=page
if [ "$OUTPUT" != "$PARAMS_ID" ]; then ok; else bad "other params, the same identity: $OUTPUT"; fi
expect_capture "the identity of two shots" 0 -- --identity --only "$ONE_SHOT,cached-saved-queue"
TWO_ID="$OUTPUT"
expect_capture "in the other order" 0 -- --identity --only "cached-saved-queue,$ONE_SHOT"
same "is the same" "$OUTPUT" "$TWO_ID"
expect_capture "--identity refuses malformed params" 1 -- --identity --params "jl_host=a b"
expect_capture "--identity takes nothing else" 1 -- --identity --label x

section "capture_refshots.sh: a set"
expect_capture "a capture" 0 -- --label s1
same "29 PNGs" "$(find "$SETS_DIR/s1" -name '*.png' | wc -l | tr -d ' ')" "29"
same "29 rect files" "$(find "$SETS_DIR/s1" -name '*.art.tsv' | wc -l | tr -d ' ')" "29"
same "a line per shot" "$(($(wc -l < "$SETS_DIR/s1/manifest.tsv") - 1))" "29"
same "the shot line's classes, rebuilds and style (Y1) and Grid's open group (Y11), appended last" \
    "$(head -1 "$SETS_DIR/s1/manifest.tsv" | awk -F'\t' '{ print $(NF-3), $(NF-2), $(NF-1), $NF }')|$(sed -n 2p "$SETS_DIR/s1/manifest.tsv" | awk -F'\t' '{ print $(NF-3), $(NF-2), $(NF-1), $NF }')" \
    "classes rebuilds style grid_open|2 0 0 -1"
# A set from before Y1 has none of the four: compare_shots.sh reads by the header's names, so it compares as it did.
/bin/cp -R "$SETS_DIR/s1" "$FAKE/s1-before-y1"
awk -F'\t' -v OFS='\t' '{ NF -= 4; print }' "$SETS_DIR/s1/manifest.tsv" > "$FAKE/s1-before-y1/manifest.tsv"
OUTPUT="$("$COMPARE_SCRIPT" "$FAKE/s1-before-y1" "$SETS_DIR/s1" "$FAKE/s1-before-y1-diff" 2>&1)"
same "a manifest from before the four columns compares with one after them" "$?|$(head -1 "$FAKE/s1-before-y1/manifest.tsv" | awk -F'\t' '{ print $NF }')" "0|elapsed_ms"
exists "where it came from" "$SETS_DIR/s1/provenance.txt"
same "the plan's own path" "$(python3 -I -c 'import json, sys; plan = json.load(open(sys.argv[1])); print(plan["sandbox"] == sys.argv[2], plan["trials"][0]["kind"], plan["trials"][0]["base_settings"]["glass_background"])' "$ROOT/out/shots.s1.a1/plan.json" "$ROOT/run")" "True shots 0"
same "the classic shots are List's (D183)" "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["base_settings"].get("display_style"))' "$ROOT/out/shots.s1.a1/plan.json")" "0"
same "by GUID, with the index as a fallback" "$(python3 -I -c 'import json, sys; shot = json.load(open(sys.argv[1]))["trials"][0]["shots"][0]; print(shot["name"], shot["guid"][-1], shot["index"] >= 0)' "$ROOT/out/shots.s1.a1/plan.json")" "cached-top-ungrouped 6 True"
same "the shots have moved out of the run's folder" "$(find "$ROOT/out/shots.s1.a1" -name '*.png' | wc -l | tr -d ' ')" "0"
expect_capture "a set isn't overwritten" 1 -- --label s1
output_has "overwritten" "sets aren't overwritten"
same "no second launch" "$(shot_launches s1)" "1"
same "a classic plan has no panel_params" "$(python3 -I -c 'import json, sys; print("panel_params" in json.load(open(sys.argv[1]))["trials"][0])' "$ROOT/out/shots.s1.a1/plan.json")" "False"
same "nor its provenance params" "$(grep -c '^params ' "$SETS_DIR/s1/provenance.txt")" "0"
expect_capture "the default identity" 0 -- --identity
same "is unchanged: the hash of the 29 shots alone, as it was" "$OUTPUT" \
    "$(python3 -I -c 'import hashlib, json, sys; shots = json.load(open(sys.argv[1]))["trials"][0]["shots"]; print(len(shots), hashlib.sha256(json.dumps(shots, sort_keys=True).encode("utf-8")).hexdigest()[:12])' "$ROOT/out/shots.s1.a1/plan.json" | sed -n 's/^29 //p')"
same "and the one the refusals section saw" "$OUTPUT" "$DEFAULT_ID"

expect_capture "--only" 0 -- --label s2 --only "$ONE_SHOT,cached-saved-queue"
same "two shots" "$(find "$SETS_DIR/s2" -name '*.png' | wc -l | tr -d ' ')" "2"
if grep -q 'mounts=' <<< "$OUTPUT"; then bad "no new mount, and the capture's line says mounts="; else ok; fi
# K19: a mount of the music share the launch left is on the capture's line, and fails nothing.
printf '%s\n' '//probeuser@10.9.8.7/music on /Volumes/fakemusic-9 (smbfs, nodev, nosuid, mounted by probeuser)' > "$FAKE/app_add_mount"
expect_capture "a mount the launch left (K19)" 0 -- --label s2m --only "$ONE_SHOT"
output_has "is on the capture's line" ", mounts=new:/Volumes/fakemusic-9"
if grep -qE 'probeuser|10\.9\.8\.7' <<< "$OUTPUT"; then bad "a host or the user on the capture's lines"; else ok; fi
/bin/rm -f "${FAKE:?}/app_add_mount" "${FAKE:?}/mount_smb"

expect_capture "a styles set" 0 -- --label ss1 --set styles
same "19 PNGs" "$(find "$SETS_DIR/ss1" -name '*.png' | wc -l | tr -d ' ')" "19"
same "by Rows' names, then Grid's" "$(cut -f1 "$SETS_DIR/ss1/manifest.tsv" | tail -n +2 | tr '\n' ' ')" "$STYLES_SHOTS "
same "the classic base settings, each shot's style in its own settings, and no plan pin" \
    "$(python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); t = p["trials"][0]; print(t["base_settings"], sorted({(s["settings"]["display_style"], s["settings"]["rows_group_headers"], s["settings"]["header_display_style"]) for s in t["shots"]}), "pin_settings" in p)' "$ROOT/out/shots.ss1.a1/plan.json")" \
    "{'glass_background': 0, 'display_style': 0} [(1, 0, 0), (1, 1, 0), (2, 1, 0)] False"
same "the classic shots' states, by the same playlists and positions" \
    "$(python3 -I -c 'import json, sys; print([(s["name"], s["position"], sorted(k for k in s if k in ("select", "playing", "appearance")), s["settings"].get("glass_background", 0), "group_presets" in s["settings"]) for s in json.load(open(sys.argv[1]))["trials"][0]["shots"]][4:9])' "$ROOT/out/shots.ss1.a1/plan.json")" \
    "[('cached-saved-rows-ungrouped', 'saved', [], 0, True), ('cached-saved-rows-selection', 'saved', ['select'], 0, False), ('cached-saved-rows-playing', 'saved', ['playing'], 0, False), ('cached-saved-rows-aqua', 'saved', ['appearance'], 0, False), ('cached-saved-rows-glass', 'saved', [], 1, False)]"
same "Grid's: every style key, the tile size by the name, the states as Rows' but glass, then the open group (Y11)" \
    "$(python3 -I -c 'import json, sys; print([(s["name"], s["position"], s["settings"].get("grid_tile_size"), sorted(k for k in s if k in ("select", "playing", "appearance", "grid_open")), "group_presets" in s["settings"]) for s in json.load(open(sys.argv[1]))["trials"][0]["shots"]][9:])' "$ROOT/out/shots.ss1.a1/plan.json")" \
    "[('cached-saved-grid-m', 'saved', 1, [], False), ('cached-top-grid-m', 'top', 1, [], False), ('cached-saved-grid-s', 'saved', 0, [], False), ('cached-saved-grid-l', 'saved', 2, [], False), ('p4-saved-grid-m', 'saved', 1, [], False), ('cached-saved-grid-ungrouped', 'saved', 1, [], True), ('cached-saved-grid-selection', 'saved', 1, ['select'], False), ('cached-saved-grid-playing', 'saved', 1, ['playing'], False), ('cached-saved-grid-aqua', 'saved', 1, ['appearance'], False), ('cached-saved-grid-open', 'saved', 1, ['grid_open'], False)]"
same "the open group at the first track in view" \
    "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["shots"][-1]["grid_open"])' "$ROOT/out/shots.ss1.a1/plan.json")" "{'offset': 0}"
same "the manifest's grid_open column: the open shot's group, none in the others" \
    "$(awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "grid_open") c = i; next } { print $c }' "$SETS_DIR/ss1/manifest.tsv" | uniq -c | sed 's/^ *//' | tr '\n' ' ')" "18 -1 1 0 "
expect_capture "the identity of the 18 from before Y11's shot" 0 -- --identity --set styles --only "$(tr ' ' ',' <<< "$ROWS_SHOTS ${GRID_SHOTS% *}")"
same "the first 18 in it hash to it: the open shot changed none of them" "$OUTPUT" \
    "$(python3 -I -c 'import hashlib, json, sys; shots = json.load(open(sys.argv[1]))["trials"][0]["shots"][:18]; print(hashlib.sha256(json.dumps({"set": "styles", "shots": shots}, sort_keys=True).encode("utf-8")).hexdigest()[:12])' "$ROOT/out/shots.ss1.a1/plan.json")"
if [ "$OUTPUT" != "$STYLES_ID" ]; then ok; else bad "the 18 alone have the whole set's identity: $OUTPUT"; fi
same "the manifest's style column says Rows, then Grid" \
    "$(awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "style") c = i; next } { print $c }' "$SETS_DIR/ss1/manifest.tsv" | uniq -c | sed 's/^ *//' | tr '\n' ' ')" "9 1 10 2 "
same "Rows' shots in it hash to Rows' identity: Grid's changed none of them" "$ROWS_ID" \
    "$(python3 -I -c 'import hashlib, json, sys; shots = json.load(open(sys.argv[1]))["trials"][0]["shots"][:9]; print(hashlib.sha256(json.dumps({"set": "styles", "shots": shots}, sort_keys=True).encode("utf-8")).hexdigest()[:12])' "$ROOT/out/shots.ss1.a1/plan.json")"
same "provenance names the set" "$(sed -n 's/^set //p' "$SETS_DIR/ss1/provenance.txt")" "styles"
same "and a classic set's has no set line" "$(grep -c '^set ' "$SETS_DIR/s1/provenance.txt")" "0"
same "its identity is the hash of the set's name and its shots" "$STYLES_ID" \
    "$(python3 -I -c 'import hashlib, json, sys; shots = json.load(open(sys.argv[1]))["trials"][0]["shots"]; print(hashlib.sha256(json.dumps({"set": "styles", "shots": shots}, sort_keys=True).encode("utf-8")).hexdigest()[:12])' "$ROOT/out/shots.ss1.a1/plan.json")"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/s1" "$SETS_DIR/ss1" "$FAKE/s1-ss1" 2>&1)"
same "a styles set doesn't compare with a classic one: none of its names are there" "$?|$(grep -c 'missing 29, extra 19' <<< "$OUTPUT")" "2|1"
# A styles set from before Y10 (Rows' 9) against one from Y10 on (18): Grid's are extra unless --only names the reference's.
expect_capture "a styles set of Rows' shots alone, as before Y10" 0 -- --label ssr --set styles --only "$(tr ' ' ',' <<< "$ROWS_SHOTS")"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/ssr" "$SETS_DIR/ss1" "$FAKE/ssr-ss1" 2>&1)"
same "against the 19, Grid's 10 are extra" "$?|$(grep -c 'missing 0, extra 10' <<< "$OUTPUT")" "2|1"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/ssr" "$SETS_DIR/ss1" "$FAKE/ssr-ss1-only" --only "$(awk -F'\t' 'NR > 1 { print $1 }' "$SETS_DIR/ssr/manifest.tsv" | paste -sd, -)" 2>&1)"
same "--only the reference's names: Rows' 9 compared, Grid's left out" "$?|$(grep -c 'COMPARE: same 9, differs 0, retry 0, skipped 0, missing 0, extra 0, errors 0' <<< "$OUTPUT")" "0|1"

expect_capture "a roles set" 0 -- --label sr1 --set roles
same "14 PNGs" "$(find "$SETS_DIR/sr1" -name '*.png' | wc -l | tr -d ' ')" "14"
same "by name" "$(cut -f1 "$SETS_DIR/sr1/manifest.tsv" | tail -n +2 | tr '\n' ' ')" "$ROLES_SHOTS "
same "one panel bound by jl_bind=guid to the cached playlist, every shot on it, the classic base settings" \
    "$(python3 -I -c 'import json, sys; t = json.load(open(sys.argv[1]))["trials"][0]; g = t["shots"][0]["guid"]; print(t["panel_params"] == {"jl_bind": "guid:{%s}" % g}, {s["guid"] for s in t["shots"]} == {g}, {s["position"] for s in t["shots"]}, t["base_settings"])' "$ROOT/out/shots.sr1.a1/plan.json")" \
    "True True {'saved'} {'glass_background': 0, 'display_style': 0}"
same "each shot's band state, echo, style and appearance" \
    "$(python3 -I -c 'import json, sys; print(" ".join("%s:%s:%d:%d:%s" % (s["name"].replace("cached-saved-", ""), s.get("band", {}).get("state", "-"), "echo" in s, s["settings"]["display_style"], s.get("appearance", "dark")) for s in json.load(open(sys.argv[1]))["trials"][0]["shots"]))' "$ROOT/out/shots.sr1.a1/plan.json")" \
    "band-name:-:0:0:dark band-browser:browser:0:0:dark band-browser-plain:browser:0:0:dark band-nowplaying:nowplaying:0:0:dark band-playing-from:playing_from:0:0:dark band-saved:saved:0:0:dark band-not-found:not_found:0:0:dark band-browsing-off:browsing_off:0:0:dark band-browser-removed:browser_removed:0:0:dark band-aqua:browser:0:0:aqua echo:browser:1:0:dark echo-aqua:browser:1:0:aqua rows-echo:browser:1:1:dark grid-echo:browser:1:2:dark"
same "the echo where the playing shots put the playing row, a placeholder label" \
    "$(python3 -I -c 'import json, sys; shots = json.load(open(sys.argv[1]))["trials"][0]["shots"]; print({json.dumps(s["echo"]) for s in shots if "echo" in s}, sorted({s["band"]["text"] for s in shots if "band" in s}))' "$ROOT/out/shots.sr1.a1/plan.json")" \
    "{'{\"offset\": 8}'} ['', 'Test Album']"
same "provenance names the set, and no params" "$(sed -n 's/^set //p' "$SETS_DIR/sr1/provenance.txt")|$(grep -c '^params ' "$SETS_DIR/sr1/provenance.txt")" "roles|0"
same "its identity is the hash of the set's name, its panel_params and its shots" "$ROLES_ID" \
    "$(python3 -I -c 'import hashlib, json, sys; t = json.load(open(sys.argv[1]))["trials"][0]; print(hashlib.sha256(json.dumps({"set": "roles", "panel_params": t["panel_params"], "shots": t["shots"]}, sort_keys=True).encode("utf-8")).hexdigest()[:12])' "$ROOT/out/shots.sr1.a1/plan.json")"

expect_capture "a capture with params" 0 -- --label sp1 --params "$SHELL_PARAMS" --only "$ONE_SHOT,cached-saved-queue"
same "the classic shots' names" "$(cut -f1 "$SETS_DIR/sp1/manifest.tsv" | tail -n +2 | sort | tr '\n' ' ')" "cached-saved-queue $ONE_SHOT "
same "the plan carries them" "$(python3 -I -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))["trials"][0]["panel_params"], sort_keys=True))' "$ROOT/out/shots.sp1.a1/plan.json")" '{"jl_host": "shell", "jl_slot": "main"}'
same "the shots are the classic set's" "$(python3 -I -c 'import json, sys; a, b = (json.load(open(p))["trials"][0]["shots"] for p in sys.argv[1:3]); print(a == b)' "$ROOT/out/shots.s2.a1/plan.json" "$ROOT/out/shots.sp1.a1/plan.json")" "True"
same "provenance records them" "$(sed -n 's/^params //p' "$SETS_DIR/sp1/provenance.txt")" "$SHELL_PARAMS"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/s2" "$SETS_DIR/sp1" "$FAKE/sp1diff" --subset 2>&1)"
same "compare_shots.sh --subset takes it against the classic set" "$?" "0"

printf '%s\nguid_subgroups=11111111-0000-0000-0000-000000000002\n' "$(cat "$ROOT/local.conf")" > "$ROOT/local.conf.new"
mv "$ROOT/local.conf.new" "$ROOT/local.conf"
expect_capture "--list with a subgroups playlist of its own" 0 -- --list
output_has "its label" "subgroups-subgroup-hidesingleoff"
expect_capture "its shot" 0 -- --label s3 --only subgroups-subgroup-hidesingleoff
same "it goes to that playlist" "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["trials"][0]["shots"][0]["guid"][-1])' "$ROOT/out/shots.s3.a1/plan.json")" "2"
printf '%s\nmusic_mount=%s\n' "$(grep -v '^music_mount=' <<< "$SAVED_CONF")" "$FAKE/mount" > "$ROOT/local.conf"

section "capture_refshots.sh: the primed pass"
expect_capture "a dry run" 0 -- --label dry --prime --dry-run
same "two launches" "$(grep -c 'probe_sandbox.sh launch ' <<< "$OUTPUT")" "2"
same "two resets" "$(grep -c 'probe_sandbox.sh reset' <<< "$OUTPUT")" "2"
same "the second keeps the store" "$(grep -c 'probe_sandbox.sh reset .*--keep-art-store' <<< "$OUTPUT")" "1"
output_has "the comparison" "dry.primed/diff"
expect_capture "the two passes" 0 -- --label pr1 --prime --only "$ONE_SHOT"
output_has "they match" "PRIMED: PASSED"
exists "the first" "$SETS_DIR/pr1/manifest.tsv"
exists "the second" "$SETS_DIR/pr1.primed/manifest.tsv"
same "a reset each" "$(grep -c '^run copy: ' "$ROOT/out/shots.pr1.log")" "2"
expect_capture "with the gate" 0 -- --label pr2 --stability --prime --only "$ONE_SHOT"
exists "the gate's set" "$SETS_DIR/pr2/STABLE"
exists "and the primed one" "$SETS_DIR/pr2.primed/manifest.tsv"
same "three resets" "$(grep -c '^run copy: ' "$ROOT/out/shots.pr2.log")" "3"

expect_capture "a styles set through the gate and the primed pass" 0 -- --label sg1 --set styles --stability --prime
output_has "stable" "STABILITY: PASSED"
output_has "primed" "PRIMED: PASSED"
exists "marked" "$SETS_DIR/sg1/STABLE"
same "each pass a styles set" "$(cat "$SETS_DIR/sg1/provenance.txt" "$SETS_DIR/sg1.check/provenance.txt" "$SETS_DIR/sg1.primed/provenance.txt" | grep -c '^set styles$')" "3"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/sg1" "$SETS_DIR/ss1" "$FAKE/sg1-ss1" 2>&1)"
same "compare_shots.sh holds one styles set against another, by name and the manifest's fields" "$?" "0"
output_has "all of them" "COMPARE: same 19, differs 0, retry 0, skipped 0, missing 0, extra 0, errors 0"

section "capture_refshots.sh: what can go wrong"
printf '%s blank\n' "$ONE_SHOT" > "$FAKE/shots_status"
expect_capture "a shot that isn't ok" 2 -- --label s4 --only "$ONE_SHOT"
output_has "says which" "$ONE_SHOT: blank"
exists "the set is kept to look at" "$SETS_DIR/s4/$ONE_SHOT.png"
clear_flags

touch "$FAKE/app_guard"
expect_capture "a guard stop fails the capture (K2)" 2 -- --label s4g --only "$ONE_SHOT"
output_has "says so" "the playback guard stopped playback in the sandbox: shots.s4g.a1"
output_has "with its line" "stop why=starting"
same "no retry" "$(shot_launches s4g)" "1"
absent "nothing stored" "$SETS_DIR/s4g"
clear_flags

echo guard_crash_once > "$FAKE/app_mode"
expect_capture "a guard stop in an attempt that then failed fails the capture, no retry (K2, BC-F)" 2 -- --label s4c --only "$ONE_SHOT"
output_has "the failed attempt's line" "shots.s4c.a1: FAILED with exit"
output_has "then the guard" "the playback guard stopped playback in the sandbox: shots.s4c.a1"
if grep -q "Retrying once" <<< "$OUTPUT"; then bad "a failed attempt with a guard line was retried"; else ok; fi
same "one attempt" "$(shot_launches s4c)" "1"
absent "nothing stored" "$SETS_DIR/s4c"
clear_flags

echo crash > "$FAKE/app_mode"
expect_capture "a crash twice is a failed test" 2 -- --label s5 --only "$ONE_SHOT"
output_has "the rule" "failed twice"
same "two attempts" "$(shot_launches s5)" "2"
absent "nothing stored" "$SETS_DIR/s5"
clear_flags

echo crash_once > "$FAKE/app_mode"
expect_capture "a crash once gets a retry" 0 -- --label s6 --only "$ONE_SHOT"
same "two attempts" "$(shot_launches s6)" "2"
exists "the second counts" "$SETS_DIR/s6/$ONE_SHOT.png"
clear_flags

echo leak > "$FAKE/app_mode"
expect_capture "exit 3 stops at once" 3 -- --label s7 --only "$ONE_SHOT"
output_has "stop" "said to stop launches"
same "one launch, no retry" "$(shot_launches s7)" "1"
absent "nothing stored" "$SETS_DIR/s7"
plutil -remove spl_leak "$FAKE/prefs.plist"
clear_flags

# Exit 2 from the launch, then a stop from the checks after it. The daily profile changed, so no second launch.
echo hang_touch_daily > "$FAKE/app_mode"
expect_capture "a timeout, then exit 3 from manifest-diff, stops" 3 SPL_PROBE_TEST_WAIT_SECONDS=2 -- --label s7b --only "$ONE_SHOT"
output_has "stop" "said to stop launches"
same "no second launch" "$(shot_launches s7b)" "1"
same "it did time out first" "$(grep -c 'timed out after 2 s' "$ROOT/out/shots.s7b.log")" "1"
absent "nothing stored" "$SETS_DIR/s7b"
touch -r "$FAKE/version.saved" "$DAILY/version.txt"
clear_flags

echo crash_touch_daily > "$FAKE/app_mode"
expect_capture "a crash, then exit 3 from manifest-diff, stops" 3 -- --label s7c --only "$ONE_SHOT"
same "no second launch" "$(shot_launches s7c)" "1"
touch -r "$FAKE/version.saved" "$DAILY/version.txt"
clear_flags

echo crash_leak > "$FAKE/app_mode"
expect_capture "a crash, then exit 3 from prefs-diff, stops" 3 -- --label s7d --only "$ONE_SHOT"
same "no second launch" "$(shot_launches s7d)" "1"
plutil -remove spl_leak "$FAKE/prefs.plist"
clear_flags

echo loads_timeout > "$FAKE/app_mode"
expect_capture "art loads out at the plan's end: a warning, and the set stands" 0 -- --label s7e --only "$ONE_SHOT"
output_has "says so" "WARNING: shots.s7e.a1: art loads were still out 60 s after the plan's end"
exists "the set" "$SETS_DIR/s7e/$ONE_SHOT.png"
clear_flags

echo recheck_timeout > "$FAKE/app_mode"
expect_capture "a recheck out at the plan's end: the same" 0 -- --label s7f --only "$ONE_SHOT"
output_has "says so" "WARNING: shots.s7f.a1: a recheck was still out 3 s after its abort"
clear_flags

expect_capture "and with both back, no warning" 0 -- --label s7g --only "$ONE_SHOT"
if grep -q WARNING <<< "$OUTPUT"; then bad "a warning with both back: $OUTPUT"; else ok; fi

echo shots_old > "$FAKE/app_mode"
expect_capture "a probe build older than the script" 2 -- --label s8 --only "$ONE_SHOT"
output_has "says so" "older than this script"
same "no retry" "$(shot_launches s8)" "1"
clear_flags

echo shots_short > "$FAKE/app_mode"
expect_capture "fewer shots than planned" 2 -- --label s9 --only "$ONE_SHOT"
output_has "says so" "aren't what the plan asked for"
absent "nothing stored" "$SETS_DIR/s9"
clear_flags

echo lose_mount > "$FAKE/app_mode"
expect_capture "the mount going during the capture" 2 -- --label s10 --only "$ONE_SHOT"
output_has "says so" "the music mount went"
absent "nothing stored" "$SETS_DIR/s10"
mkdir -p "$FAKE/mount"
clear_flags

echo stop_mount > "$FAKE/app_mode"
STARTED="$SECONDS"
expect_capture "the mount no longer answering after the capture" 2 SPL_PROBE_TEST_MOUNT_STAT_SECONDS=1 -- --label s10b --only "$ONE_SHOT"
output_has "says so" "the music mount stopped answering"
if [ $((SECONDS - STARTED)) -lt 30 ]; then ok; else bad "the check after the capture waited for the mount: $((SECONDS - STARTED)) s"; fi
absent "nothing stored" "$SETS_DIR/s10b"
clear_flags

rm -f "$FAKE/daily_pid"
expect_capture "no daily instance is a refusal" 1 -- --label s11 --only "$ONE_SHOT"
expect_capture "unless allowed" 0 -- --label s12 --only "$ONE_SHOT" --no-daily-ok
echo "$$" > "$FAKE/daily_pid"
clear_flags

section "capture_refshots.sh: the stability gate"
expect_capture "two captures alike" 0 -- --label g1 --stability --only "$ONE_SHOT,cached-saved-queue"
output_has "says so" "STABILITY: PASSED"
exists "marked" "$SETS_DIR/g1/STABLE"
absent "nothing unstable" "$SETS_DIR/g1/unstable.txt"
exists "the second capture" "$SETS_DIR/g1.check/$ONE_SHOT.png"

echo second_differs > "$FAKE/app_mode"
expect_capture "a shot that differs between them" 2 -- --label g2 --stability --only "$ONE_SHOT,cached-saved-queue"
output_has "says so" "STABILITY: FAILED"
absent "not marked" "$SETS_DIR/g2/STABLE"
same "it names the shot" "$(cat "$SETS_DIR/g2/unstable.txt")" "$ONE_SHOT"
clear_flags
rm -f "$FAKE/second_seen"
expect_capture "for comparing with it" 0 -- --label g2new --only "$ONE_SHOT,cached-saved-queue"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/g2" "$SETS_DIR/g2new" "$FAKE/g2diff" 2>&1)"
same "comparisons skip that shot" "$?" "0"
output_has "says so" "skipped 1"

printf 'cached-saved-queue unstable\n' > "$FAKE/shots_status"
expect_capture "a shot marked unstable by the probe" 2 -- --label g3 --stability --only "$ONE_SHOT,cached-saved-queue"
same "it is listed" "$(cat "$SETS_DIR/g3/unstable.txt")" "cached-saved-queue"
clear_flags

printf '%s 3\n' "$ONE_SHOT" > "$FAKE/shots_no_image"
expect_capture "the same no_image twice isn't instability" 0 -- --label g4 --stability --only "$ONE_SHOT"
output_has "says so" "no_image: 3 groups across 1 shots"
clear_flags

echo second_no_image > "$FAKE/app_mode"
expect_capture "art gone from one of the two: no result, not a failure" 4 -- --label g5 --stability --only "$ONE_SHOT,cached-saved-queue"
output_has "says so" "STABILITY: NO RESULT"
absent "not marked" "$SETS_DIR/g5/STABLE"
absent "and no shot is blamed" "$SETS_DIR/g5/unstable.txt"
clear_flags

section "capture_refshots.sh: --component and bisect"
expect_capture "no such commit" 1 -- --label b0 --component nope --only "$ONE_SHOT"
output_has "no such commit" "no such commit: nope"
REPO_DIR="$(dirname "$DRIVER")"
HEAD_COMMIT="$(git -C "$REPO_DIR" rev-parse HEAD)"
expect_capture "a commit with no archive" 1 -- --label b0 --component "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "no archive" "no archived build of"

COMMITS=()
while IFS= read -r commit; do COMMITS+=("$commit"); done < <(git -C "$REPO_DIR" rev-list --reverse --first-parent --max-count=4 HEAD)
GOOD_COMMIT="$(git -C "$REPO_DIR" rev-parse "${COMMITS[0]}^")"
archive_as() {
    mkdir -p "$ROOT/components/$1.component/Contents/MacOS"
    printf 'SPL_PROBE_PLAN\nvariant=%s\n' "$2" > "$ROOT/components/$1.component/Contents/MacOS/foo_jl_simplaylist"
}
archive_as "${COMMITS[0]}" 0
archive_as "${COMMITS[1]}" 0
archive_as "${COMMITS[2]}" 1
archive_as "${COMMITS[3]}" 1

expect_capture "the reference" 0 -- --label bref --only "$ONE_SHOT"
expect_capture "--component takes the archived build" 0 -- --label b1 --component "${COMMITS[2]}" --only "$ONE_SHOT"
output_has "it shows" "1 shots in"
same "its commit is noted" "$(sed -n 's/^commit //p' "$SETS_DIR/b1/provenance.txt")" "${COMMITS[2]}"
OUTPUT="$("$COMPARE_SCRIPT" "$SETS_DIR/bref" "$SETS_DIR/b1" "$FAKE/b1diff" 2>&1)"
same "and it does differ" "$?" "1"

expect_capture "bisect needs its arguments" 1 -- bisect --ref bref
expect_capture "bisect: no such set" 1 -- bisect --ref nope --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
expect_capture "bisect: backwards" 1 -- bisect --ref bref --good "$HEAD_COMMIT" --bad "$GOOD_COMMIT" --only "$ONE_SHOT"
output_has "backwards" "isn't an ancestor"
BEFORE_BISECT="$(find "$ROOT/out" -maxdepth 1 -type d -name 'shots.bisect-*' | wc -l | tr -d ' ')"
expect_capture "bisect: a dry run" 0 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT" --dry-run
output_has "the count" "4 commits, 4 archived"
same "a dry run launches nothing" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'shots.bisect-*' | wc -l | tr -d ' ')" "$BEFORE_BISECT"
expect_capture "bisect finds the commit" 0 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
output_has "the one before" "last one that matches:              ${COMMITS[1]}"
output_has "nothing in between" "not archived, so either may hold it: 0"
same "two captures" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'shots.bisect-*' | wc -l | tr -d ' ')" "2"
expect_capture "again: the sets are reused" 0 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "reused" "already captured"
same "no new captures" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'shots.bisect-*' | wc -l | tr -d ' ')" "2"
# A reference with fewer shots than the set (one from before shots were added): without --only, the ones it has. The same
# shots as --only gave, so the same sets, reused; the whole set would have compared the rest as extra.
expect_capture "without --only: the reference's shots alone" 0 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT"
output_has "says so" "Shots from bref's manifest: 1 of the set's 29. Left out, as bref hasn't them:"
output_has "names one it left out" "cached-saved-queue"
output_has "the same shots: reused" "already captured"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
same "no new captures" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'shots.bisect-*' | wc -l | tr -d ' ')" "2"
expect_capture "--only naming a shot the reference hasn't" 1 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT,cached-saved-queue"
output_has "is refused" "--only: bref has no cached-saved-queue, which the comparison would count as extra"
same "before any capture" "$(find "$ROOT/out" -maxdepth 1 -type d -name 'shots.bisect-*' | wc -l | tr -d ' ')" "2"

# A shell set's bisect captures with the set's own params, and names its sets by them.
expect_capture "bisect takes no --params" 1 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT" --params "$SHELL_PARAMS"
output_has "says where they come from" "from --ref's provenance.txt"
expect_capture "a shell reference" 0 -- --label brefp --params "$SHELL_PARAMS" --only "$ONE_SHOT"
expect_capture "bisect of it" 0 -- bisect --ref brefp --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "takes its params" "Layout params from brefp's provenance: $SHELL_PARAMS"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
expect_capture "the identity of that shot with those params" 0 -- --identity --only "$ONE_SHOT" --params "$SHELL_PARAMS"
SHELL_ONE_ID="$OUTPUT"
same "names its two sets" "$(find "$SETS_DIR" -maxdepth 1 -type d -name "bisect-brefp-*-$SHELL_ONE_ID" | wc -l | tr -d ' ')" "2"
BISECT_PLAN="$(find "$ROOT/out" -maxdepth 2 -path "*/shots.bisect-brefp-*/plan.json" | head -1)"
same "its captures carry them" "$(python3 -I -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))["trials"][0]["panel_params"], sort_keys=True))' "$BISECT_PLAN")" '{"jl_host": "shell", "jl_slot": "main"}'
same "and record them" "$(cat "$SETS_DIR"/bisect-brefp-*/provenance.txt | grep -c "^params $SHELL_PARAMS\$")" "2"
mkdir -p "$SETS_DIR/brefq"
cp "$SETS_DIR/brefp/"* "$SETS_DIR/brefq/"
sed 's/^params .*/params jl_host=a b/' "$SETS_DIR/brefp/provenance.txt" > "$SETS_DIR/brefq/provenance.txt"
expect_capture "a provenance params line --params wouldn't take" 1 -- bisect --ref brefq --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "is refused" "brefq's provenance.txt: layout params are"
same "and captures nothing" "$(find "$SETS_DIR" -maxdepth 1 -type d -name 'bisect-brefq-*' | wc -l | tr -d ' ')" "0"

# A styles set's bisect captures the styles shots, and names its sets by the styles identity.
STYLES_ONE=cached-saved-rows-light
expect_capture "bisect takes no --set" 1 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT" --set styles
output_has "says where it comes from" "takes the set from --ref's provenance.txt"
expect_capture "a styles reference" 0 -- --label brefs --set styles --only "$STYLES_ONE"
expect_capture "bisect of it" 0 -- bisect --ref brefs --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$STYLES_ONE"
output_has "takes its set" "Set from brefs's provenance: styles"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
expect_capture "the identity of that shot in that set" 0 -- --identity --set styles --only "$STYLES_ONE"
same "names its two sets" "$(find "$SETS_DIR" -maxdepth 1 -type d -name "bisect-brefs-*-$OUTPUT" | wc -l | tr -d ' ')" "2"
same "and records the set" "$(cat "$SETS_DIR"/bisect-brefs-*/provenance.txt | grep -c '^set styles$')" "2"
expect_capture "a classic shot's name in a styles bisect" 1 -- bisect --ref brefs --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "isn't one" "no such shot: $ONE_SHOT"
# A styles reference from before Grid's shots, as P6-B's: its Rows shot alone, and the commit found.
expect_capture "a styles reference with fewer shots, no --only" 0 -- bisect --ref brefs --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT"
output_has "takes its shots" "Shots from brefs's manifest: 1 of the set's 19."
output_has "leaves Grid's out" "cached-saved-grid-open"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
output_has "the same sets as --only" "already captured"

# Now a commit changes only the other shot, so one's set says "same" about every commit, and that's right
# for it. Reused for the other, it would say the same, and name the wrong commit.
OTHER_SHOT=cached-saved-queue
/bin/rm -rf "$SETS_DIR"/bisect-*
printf '%s x\n' "$OTHER_SHOT" > "$FAKE/variant_shots"
expect_capture "a reference with both shots" 0 -- --label bref2 --only "$ONE_SHOT,$OTHER_SHOT"
expect_capture "bisect of the shot that doesn't change" 0 -- bisect --ref bref2 --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
BISECT_SETS="$(find "$SETS_DIR" -maxdepth 1 -type d -name 'bisect-*' | wc -l | tr -d ' ')"
expect_capture "bisect of the one that does, on the same commits" 0 -- bisect --ref bref2 --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$OTHER_SHOT"
if grep -q "already captured" <<< "$OUTPUT"; then bad "another selection's capture was reused: $OUTPUT"; else ok; fi
output_has "the commit that changes it" "first archived commit that differs: ${COMMITS[2]}"
output_has "the one before" "last one that matches:              ${COMMITS[1]}"
if [ "$(find "$SETS_DIR" -maxdepth 1 -type d -name 'bisect-*' | wc -l | tr -d ' ')" -gt "$BISECT_SETS" ]; then ok; else bad "the second selection captured nothing of its own"; fi
expect_capture "the same selection again" 0 -- bisect --ref bref2 --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$OTHER_SHOT"
output_has "is reused" "already captured"
expect_capture "two shots" 0 -- bisect --ref bref2 --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT,$OTHER_SHOT"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
expect_capture "the same two the other way round" 0 -- bisect --ref bref2 --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$OTHER_SHOT,$ONE_SHOT"
output_has "are the same capture" "already captured"
clear_flags

/bin/rm -rf "$ROOT/components/${COMMITS[1]}.component"
/bin/rm -rf "$SETS_DIR"/bisect-*
expect_capture "a commit with no archive is passed over" 0 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "the count" "4 commits, 3 archived"
output_has "the commit" "first archived commit that differs: ${COMMITS[2]}"
output_has "the gap" "not archived, so either may hold it: 1"

archive_as "${COMMITS[1]}" 2
/bin/rm -rf "$SETS_DIR"/bisect-*
printf '%s 1\n' "$ONE_SHOT" > "$FAKE/shots_no_image_variant2"
expect_capture "no result twice for a commit is a failure" 2 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "says so" "twice no result"
clear_flags

/bin/rm -rf "$ROOT/components/${COMMITS[3]}.component"
expect_capture "--bad with no archive" 1 -- bisect --ref bref --good "$GOOD_COMMIT" --bad "$HEAD_COMMIT" --only "$ONE_SHOT"
output_has "says so" "--bad has no archived build"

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
